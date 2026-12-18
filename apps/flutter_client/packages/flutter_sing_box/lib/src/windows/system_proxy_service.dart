import 'dart:convert';
import 'dart:ffi';
import 'dart:io' as io;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_sing_box/src/storage/cs_settings_storage.dart';
import 'package:win32/win32.dart';

/// 注册表一个值的类型化表示（0.1.88）。
///
/// 只覆盖系统代理四项会用到的类型：REG_SZ / REG_EXPAND_SZ 存
/// [String]，REG_DWORD 存 [int]。备份/恢复按原类型写回，不把
/// 用户的 REG_EXPAND_SZ 悄悄改成 REG_SZ。
class WinRegistryValue {
  const WinRegistryValue(this.type, this.value);

  /// REG_SZ。
  static const int typeString = 1;

  /// REG_EXPAND_SZ。
  static const int typeExpandString = 2;

  /// REG_DWORD。
  static const int typeDword = 4;

  /// 注册表类型码（见 typeString 等常量）。
  final int type;

  /// 值：字符串类型为 [String]，DWORD 为 [int]。
  final Object value;

  Map<String, dynamic> toJson() => {'t': type, 'v': value};

  factory WinRegistryValue.fromJson(Map<String, dynamic> json) =>
      WinRegistryValue((json['t'] as num).toInt(), json['v'] as Object);

  @override
  bool operator ==(Object other) =>
      other is WinRegistryValue && other.type == type && other.value == value;

  @override
  int get hashCode => Object.hash(type, value);

  @override
  String toString() => 'WinRegistryValue($type, $value)';
}

/// 注册表读写执行者（抽象出来便于注入测试，0.1.88）。
///
/// 语义：[read] 返回 null 表示值不存在（与读失败区分——失败抛
/// 错，调用方据此不置标志/保留备份）；[write]/[delete] 失败抛
/// 错，删不存在的值视为成功（幂等）；[notify] 通知系统刷新
/// 代理设置（InternetSetOption），best-effort 不抛错。
abstract class SystemProxyApplier {
  /// 读 [name] 的当前值；不存在返回 null，读失败抛错。
  Future<WinRegistryValue?> read(String name);

  /// 把 [name] 写为 [value]（含类型）；失败抛错。
  Future<void> write(String name, WinRegistryValue value);

  /// 删除 [name]；原本不存在也算成功，其余失败抛错。
  Future<void> delete(String name);

  /// 通知系统代理设置已变化（刷新 WinINet 缓存）。
  Future<void> notify();
}

/// Windows 系统代理服务（0.1.88 升级，参照 macOS 备份恢复纪律）。
///
/// enable 前把原注册表四项（ProxyEnable / ProxyServer /
/// ProxyOverride / AutoConfigURL，含「不存在」）JSON 备份进
/// [CsSettingsStorage.systemProxyBackup]，再写本应用的值
/// （指向 127.0.0.1:mixedPort、本地地址直连、删 PAC 防压过
/// 手动代理），回读校验成功才置 systemProxyActive 标志；
/// disable 按备份逐项恢复（原本不存在的删掉），无备份时仅当
/// 当前 ProxyServer 指向本机 ours 端口才清，绝不抹用户自己
/// 的代理设置。失败一律返回 false 且不假置/假清标志与备份，
/// 留给下次停止/启动自愈重试。
///
/// 注册表在 HKCU 当前用户下，读写不需要管理员权限、不弹 UAC；
/// 走 win32 FFI 直调 advapi32，不起 reg.exe 子进程（无控制台
/// 闪烁、无输出解析、无引号转义问题）。
class SystemProxyService {
  /// 构造服务；可注入 [SystemProxyApplier] 替代默认注册表实现；
  /// [portAlive] 可注入回环端口存活探测（测试替身）。
  SystemProxyService({
    SystemProxyApplier? applier,
    Future<bool> Function(int port)? portAlive,
  }) : _applier = applier ?? _WindowsRegistryApplier(),
       _portAlive = portAlive ?? _defaultPortAlive;

  final SystemProxyApplier _applier;
  final Future<bool> Function(int port) _portAlive;

  /// 回环端口是否有人监听（0.1.100）：恢复原设置前核原代理
  /// 还活着——原代理是已退出的其它客户端（或自家旧端口残留）
  /// 时原样恢复等于把系统代理指向死端口，关代理/退出后全网
  /// 无网（国内也无）。连不上即按无代理恢复直连；还活着的
  /// 其它客户端照常还它。探测只连回环、短超时。
  static Future<bool> _defaultPortAlive(int port) async {
    try {
      final socket = await io.Socket.connect(
        '127.0.0.1',
        port,
        timeout: const Duration(milliseconds: 300),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 解析 ProxyServer 里的回环端口集：支持 `127.0.0.1:7890`、
  /// `localhost:7890`、`[::1]:7890` 与协议前缀形
  /// `http=127.0.0.1:7890;https=...`。非回环返回空集。
  static Set<int> loopbackPortsOf(Object? serverValue) {
    if (serverValue is! String) return const {};
    final ports = <int>{};
    for (final part in serverValue.split(';')) {
      var hostPort = part.trim();
      final eq = hostPort.indexOf('=');
      if (eq >= 0) hostPort = hostPort.substring(eq + 1).trim();
      final m = RegExp(
        r'^(?:127\.\d+\.\d+\.\d+|localhost|\[::1\]):(\d+)$',
        caseSensitive: false,
      ).firstMatch(hostPort);
      if (m != null) ports.add(int.parse(m.group(1)!));
      // PAC URL 形 http://127.0.0.1:7890/pac 同样认。
      final uri = Uri.tryParse(hostPort);
      if (uri != null &&
          (uri.host == '127.0.0.1' ||
              uri.host == 'localhost' ||
              uri.host == '::1') &&
          uri.hasPort) {
        ports.add(uri.port);
      }
    }
    return ports;
  }

  /// [serverValue] 是不是已死的回环代理（回环端口全连不上）。
  Future<bool> _isDeadLoopback(Object? serverValue) async {
    final ports = loopbackPortsOf(serverValue);
    if (ports.isEmpty) return false;
    for (final port in ports) {
      if (await _portAlive(port)) return false;
    }
    return true;
  }

  /// 备份/恢复的四项注册表值名。
  static const List<String> valueNames = [
    'ProxyEnable',
    'ProxyServer',
    'ProxyOverride',
    'AutoConfigURL',
  ];

  /// 本地/内网直连清单（ProxyOverride）：localhost、回环与
  /// RFC1918 私网段不走代理，`<local>` 覆盖无点主机名。
  static const String localBypass =
      'localhost;127.*;10.*;'
      '172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;'
      '172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;'
      '172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>';

  /// ours 的 ProxyServer 值（指向本机 mixed 入站）。
  static String proxyServerFor(int port) => '127.0.0.1:$port';

  // 串行锁静态（0.1.95）：服务实例各调用点现建，started 的
  // 异步 enable 与 stopped 的异步 disable（核心重载/崩溃
  // 重启）此前能交错，disable 后落地会把刚启用的代理恢复
  // 掉、或 enable 把恢复中的值备份污染。全部操作排队。
  static Future<void> _chain = Future.value();
  Future<bool> _serialized(Future<bool> Function() op) {
    final run = _chain.then((_) => op());
    _chain = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// 自家写过的 ProxyServer 值集：本次/当前端口＋上次已
  /// 应用端口（改端口后旧残留也认）。其余回环端口是 Clash
  /// 等其它应用的，不动。
  static Set<String> _oursServers(int? port) => {
    if (port != null && port > 0) proxyServerFor(port),
    if (CsSettingsStorage().mixedPort > 0)
      proxyServerFor(CsSettingsStorage().mixedPort),
    if (CsSettingsStorage().systemProxyAppliedPort > 0)
      proxyServerFor(CsSettingsStorage().systemProxyAppliedPort),
  };

  /// 读备份 JSON；无备份或损坏返回 null（损坏按无备份走
  /// 残留清理口径，不再抛错卡死自愈，0.1.95）。
  Map<String, dynamic>? _readBackup() {
    final raw = CsSettingsStorage().systemProxyBackup;
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// 当前注册表是否真实指向 ours（回读判定，不看标志）：
  /// ProxyEnable=1 且 ProxyServer 是自家端口之一。读失败
  /// 按未生效返回 false。
  Future<bool> isApplied(int port) async {
    try {
      final enable = await _applier.read('ProxyEnable');
      if (enable == null || enable.value != 1) return false;
      final server = await _applier.read('ProxyServer');
      return server?.value == proxyServerFor(port);
    } catch (e) {
      debugPrint('回读系统代理失败: $e');
      return false;
    }
  }

  /// 启用系统代理指向 127.0.0.1:[port]。
  ///
  /// 已有可解析备份时不重复备份（防把 ours 的值当原设置存
  /// 进去污染恢复）；无备份/备份损坏重新备份时净化自家残留
  /// （当前已指向自家端口说明是上次残留，原设置按无代理记，
  /// 绝不把死端口备份成原设置，0.1.95；Clash 的回环其它
  /// 端口照常备份、恢复时还它）。写后回读校验，成功才置
  /// 标志与已应用端口。任一步失败返回 false、不置标志。
  Future<bool> enable(int port) => _serialized(() async {
    try {
      // 已有备份但原值是已死的回环代理（0.1.100）：备份已被
      // 污染（自家旧端口残留/已退出的其它客户端被存成原设置），
      // 净化成无代理再复用，否则 disable 永远恢复到死端口。
      final existing = _readBackup();
      if (existing != null) {
        final rawOriginal = existing['ProxyServer'];
        final originalServer = rawOriginal is Map<String, dynamic>
            ? rawOriginal['v']
            : null;
        if (await _isDeadLoopback(originalServer)) {
          existing['ProxyEnable'] = const WinRegistryValue(
            WinRegistryValue.typeDword,
            0,
          ).toJson();
          existing['ProxyServer'] = null;
          if (await _isDeadLoopback(
            (existing['AutoConfigURL'] as Map<String, dynamic>?)?['v'],
          )) {
            existing['AutoConfigURL'] = null;
          }
          CsSettingsStorage().systemProxyBackup = jsonEncode(existing);
        }
      }
      if (_readBackup() == null) {
        final ours = _oursServers(port);
        final backup = <String, dynamic>{};
        for (final name in valueNames) {
          final current = await _applier.read(name);
          backup[name] = current?.toJson();
        }
        final server = await _applier.read('ProxyServer');
        if (ours.contains(server?.value) ||
            await _isDeadLoopback(server?.value)) {
          backup['ProxyEnable'] = const WinRegistryValue(
            WinRegistryValue.typeDword,
            0,
          ).toJson();
          backup['ProxyServer'] = null;
          final override = await _applier.read('ProxyOverride');
          if (override?.value == localBypass) {
            backup['ProxyOverride'] = null;
          }
        }
        CsSettingsStorage().systemProxyBackup = jsonEncode(backup);
      }
      await _applier.write(
        'ProxyEnable',
        const WinRegistryValue(WinRegistryValue.typeDword, 1),
      );
      await _applier.write(
        'ProxyServer',
        WinRegistryValue(WinRegistryValue.typeString, proxyServerFor(port)),
      );
      await _applier.write(
        'ProxyOverride',
        const WinRegistryValue(WinRegistryValue.typeString, localBypass),
      );
      // PAC（AutoConfigURL）存在时会压过手动代理：接管期间删掉，
      // 原值已在备份里，disable 时恢复。
      await _applier.delete('AutoConfigURL');
      await _applier.notify();
      if (!await isApplied(port)) {
        debugPrint('系统代理写入后回读校验不过（端口 $port）');
        return false;
      }
      CsSettingsStorage().systemProxyActive = true;
      CsSettingsStorage().systemProxyAppliedPort = port;
      return true;
    } catch (e) {
      debugPrint('启用系统代理失败: $e');
      return false;
    }
  });

  /// 关闭系统代理并恢复原设置（0.1.95 共存口径）。
  ///
  /// 恢复前核当前 ProxyServer：已是别人新写的（Clash 接管，
  /// 非自家端口、非备份原值）就不动注册表，只清备份与标志
  /// 返回 true，不覆盖对方设置。有备份且当前是自家/原值/
  /// 空：逐项恢复（备份里为 null 的删掉），成功清备份与
  /// 标志；失败保留两者返回 false 待重试。无备份/备份损坏：
  /// 仅当当前指向自家端口才清 ProxyEnable（自家残留），
  /// 否则不动用户设置。
  Future<bool> disable({int? port}) => _serialized(() async {
    final storage = CsSettingsStorage();
    try {
      final backup = _readBackup();
      final ours = _oursServers(port);
      final server = await _applier.read('ProxyServer');
      final serverValue = server?.value;
      if (backup != null) {
        final rawOriginal = backup['ProxyServer'];
        final originalServer = rawOriginal is Map<String, dynamic>
            ? rawOriginal['v']
            : null;
        final foreign =
            serverValue is String &&
            serverValue.isNotEmpty &&
            !ours.contains(serverValue) &&
            serverValue != originalServer;
        if (foreign) {
          // 别人新写的是已死的回环代理（0.1.100）：留着就是
          // 全网无网，清 ProxyEnable 回直连；还活着的（Clash
          // 在跑）不动对方设置。
          if (await _isDeadLoopback(serverValue)) {
            final enable = await _applier.read('ProxyEnable');
            if (enable?.value == 1) {
              await _applier.write(
                'ProxyEnable',
                const WinRegistryValue(WinRegistryValue.typeDword, 0),
              );
              await _applier.notify();
            }
          }
          storage.systemProxyBackup = null;
          storage.systemProxyActive = false;
          storage.systemProxyAppliedPort = 0;
          return true;
        }
        // 原值是已死的回环代理（0.1.100）：不原样恢复（指向
        // 死端口全网无网），按无代理恢复直连；还活着的其它
        // 客户端照常还它。
        if (await _isDeadLoopback(originalServer)) {
          backup['ProxyEnable'] = const WinRegistryValue(
            WinRegistryValue.typeDword,
            0,
          ).toJson();
          backup['ProxyServer'] = null;
          if (await _isDeadLoopback(
            (backup['AutoConfigURL'] as Map<String, dynamic>?)?['v'],
          )) {
            backup['AutoConfigURL'] = null;
          }
        }
        for (final name in valueNames) {
          final raw = backup[name];
          if (raw == null) {
            await _applier.delete(name);
          } else {
            await _applier.write(
              name,
              WinRegistryValue.fromJson(raw as Map<String, dynamic>),
            );
          }
        }
        await _applier.notify();
        storage.systemProxyBackup = null;
        storage.systemProxyActive = false;
        storage.systemProxyAppliedPort = 0;
        return true;
      }
      if (ours.contains(serverValue) || await _isDeadLoopback(serverValue)) {
        // 自家残留、或任意已死的回环代理（旧端口残留/已退出
        // 的其它客户端，0.1.100）：清 ProxyEnable 回直连。
        // 还活着的其它客户端不动。
        await _applier.write(
          'ProxyEnable',
          const WinRegistryValue(WinRegistryValue.typeDword, 0),
        );
        await _applier.notify();
      }
      // 损坏备份一并清掉，自愈不循环卡在同一份坏备份上。
      storage.systemProxyBackup = null;
      storage.systemProxyActive = false;
      storage.systemProxyAppliedPort = 0;
      return true;
    } catch (e) {
      debugPrint('清除系统代理失败: $e');
      return false;
    }
  });

  /// 残留自愈（核心未跑时调用）：标志还在、备份还在、或注册表
  /// 仍指向 ours 时执行 [disable] 恢复原设置；三者皆无不动
  /// 任何东西返回 true。覆盖「标志丢了但注册表指向死端口」
  /// 的崩溃残留（旧版只看标志）。
  Future<bool> healResidual(int port) async {
    final appliedPort = CsSettingsStorage().systemProxyAppliedPort;
    if (!CsSettingsStorage().systemProxyActive &&
        CsSettingsStorage().systemProxyBackup == null &&
        !await isApplied(port) &&
        !(appliedPort > 0 && await isApplied(appliedPort))) {
      // 标志/备份都丢、注册表指向任意已死的回环端口（旧端口
      // 残留，0.1.100）：同样自愈清回直连，不留死代理。
      try {
        final enable = await _applier.read('ProxyEnable');
        final server = await _applier.read('ProxyServer');
        if (enable?.value != 1 || !await _isDeadLoopback(server?.value)) {
          return true;
        }
      } catch (_) {
        return true;
      }
    }
    return disable(port: port);
  }
}

/// 默认实现：win32 FFI 直调 advapi32 读写
/// `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`
/// ＋ InternetSetOption 刷新。仅 Windows 执行；其它平台读返回
/// null、写/删/通知为空操作（应用层已按平台 gate，这里兜底）。
///
/// API 签名对照 package:win32 6.x（强类型包装：HKEY / PCWSTR /
/// REG_SAM_FLAGS / REG_VALUE_TYPE / WIN32_ERROR 均为 extension
/// type implements int）。
class _WindowsRegistryApplier implements SystemProxyApplier {
  static const _subKey =
      'SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Internet Settings';

  /// 打开 Internet Settings 键执行 [body]，用完关句柄。
  /// 打开失败抛错（调用方据此判失败，不假成功）。
  T _withKey<T>(T Function(HKEY hKey, Arena arena) body) {
    return using((arena) {
      final handle = arena<Pointer>();
      final subKey = arena.pcwstr(_subKey);
      final rc = RegOpenKeyEx(
        HKEY_CURRENT_USER,
        subKey,
        0,
        KEY_QUERY_VALUE | KEY_SET_VALUE,
        handle,
      );
      if (rc != ERROR_SUCCESS) {
        throw StateError('RegOpenKeyEx 失败: $rc');
      }
      final hKey = HKEY(handle.value);
      try {
        return body(hKey, arena);
      } finally {
        RegCloseKey(hKey);
      }
    });
  }

  @override
  Future<WinRegistryValue?> read(String name) async {
    if (!io.Platform.isWindows) return null;
    return _withKey((hKey, arena) {
      final namePtr = arena.pcwstr(name);
      final typePtr = arena<Uint32>();
      final sizePtr = arena<Uint32>();
      // 先探类型与字节数（lpData 传 null），不存在回
      // ERROR_FILE_NOT_FOUND，与真失败区分。
      var rc = RegQueryValueEx(hKey, namePtr, typePtr, null, sizePtr);
      if (rc == ERROR_FILE_NOT_FOUND) return null;
      if (rc != ERROR_SUCCESS) {
        throw StateError('RegQueryValueEx($name) 探大小失败: $rc');
      }
      final type = typePtr.value;
      final size = sizePtr.value;
      if (size == 0) {
        return WinRegistryValue(
          type,
          type == WinRegistryValue.typeDword ? 0 : '',
        );
      }
      final data = arena<Uint8>(size);
      rc = RegQueryValueEx(hKey, namePtr, typePtr, data, sizePtr);
      if (rc != ERROR_SUCCESS) {
        throw StateError('RegQueryValueEx($name) 读取失败: $rc');
      }
      if (type == WinRegistryValue.typeDword) {
        return WinRegistryValue(type, data.cast<Uint32>().value);
      }
      // 字符串按 UTF-16 解；末尾 NUL 不计入（注册表字符串可能
      // 不带 NUL，按字节数算 code unit 数再去尾 NUL）。
      final units = data.cast<Uint16>().asTypedList(size ~/ 2);
      var end = units.length;
      while (end > 0 && units[end - 1] == 0) {
        end--;
      }
      return WinRegistryValue(type, String.fromCharCodes(units, 0, end));
    });
  }

  @override
  Future<void> write(String name, WinRegistryValue value) async {
    if (!io.Platform.isWindows) return;
    _withKey((hKey, arena) {
      final namePtr = arena.pcwstr(name);
      final WIN32_ERROR rc;
      if (value.type == WinRegistryValue.typeDword) {
        final data = arena<Uint32>()..value = value.value as int;
        rc = RegSetValueEx(
          hKey,
          namePtr,
          REG_DWORD,
          data.cast<Uint8>(),
          sizeOf<Uint32>(),
        );
      } else {
        final text = value.value as String;
        final valuePtr = arena.pcwstr(text);
        // 含末尾 NUL 的字节数（UTF-16，每 code unit 2 字节）。
        final bytes = (text.length + 1) * sizeOf<Uint16>();
        rc = RegSetValueEx(
          hKey,
          namePtr,
          REG_VALUE_TYPE(value.type),
          valuePtr.cast<Uint8>(),
          bytes,
        );
      }
      if (rc != ERROR_SUCCESS) {
        throw StateError('RegSetValueEx($name) 失败: $rc');
      }
    });
  }

  @override
  Future<void> delete(String name) async {
    if (!io.Platform.isWindows) return;
    _withKey((hKey, arena) {
      final rc = RegDeleteValue(hKey, arena.pcwstr(name));
      // 原本不存在视为成功（幂等删）。
      if (rc != ERROR_SUCCESS && rc != ERROR_FILE_NOT_FOUND) {
        throw StateError('RegDeleteValue($name) 失败: $rc');
      }
    });
  }

  @override
  Future<void> notify() async {
    if (!io.Platform.isWindows) return;
    try {
      // INTERNET_OPTION_SETTINGS_CHANGED = 39,
      // INTERNET_OPTION_REFRESH = 37
      final wininet = DynamicLibrary.open('wininet.dll');
      final internetSetOption = wininet
          .lookupFunction<
            Int32 Function(IntPtr, Uint32, Pointer<Void>, Uint32),
            int Function(int, int, Pointer<Void>, int)
          >('InternetSetOptionW');
      internetSetOption(0, 39, nullptr, 0);
      internetSetOption(0, 37, nullptr, 0);
    } catch (e) {
      // 通知失败不判整批失败：注册表已落地，新开的应用读新值。
      debugPrint('InternetSetOption 刷新失败: $e');
    }
  }
}
