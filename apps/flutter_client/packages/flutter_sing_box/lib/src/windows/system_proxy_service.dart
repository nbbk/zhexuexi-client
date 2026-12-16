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
  /// 构造服务；可注入 [SystemProxyApplier] 替代默认注册表实现。
  SystemProxyService({SystemProxyApplier? applier})
    : _applier = applier ?? _WindowsRegistryApplier();

  final SystemProxyApplier _applier;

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

  /// 当前注册表是否真实指向 ours（回读判定，不看标志）：
  /// ProxyEnable=1 且 ProxyServer == 127.0.0.1:[port]。
  /// 读失败按未生效返回 false。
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
  /// 已有备份时不重复备份（防把 ours 的值当原设置存进去污染
  /// 恢复）；写后回读校验，成功才置标志。任一步失败返回
  /// false、不置标志（备份若已写入则保留，disable/自愈可
  /// 据此恢复原设置）。
  Future<bool> enable(int port) async {
    try {
      if (CsSettingsStorage().systemProxyBackup == null) {
        final backup = <String, dynamic>{};
        for (final name in valueNames) {
          final current = await _applier.read(name);
          backup[name] = current?.toJson();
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
      return true;
    } catch (e) {
      debugPrint('启用系统代理失败: $e');
      return false;
    }
  }

  /// 关闭系统代理并恢复原设置。
  ///
  /// 有备份：逐项恢复（备份里为 null 的删掉），成功清备份与
  /// 标志；失败保留两者返回 false 待重试。无备份：仅当当前
  /// ProxyServer 指向本机 ours 端口（[port]，缺省取
  /// [CsSettingsStorage.mixedPort]）才清 ProxyEnable（本应用
  /// 残留），否则不动用户设置、只清标志返回 true。
  Future<bool> disable({int? port}) async {
    final storage = CsSettingsStorage();
    try {
      final rawBackup = storage.systemProxyBackup;
      if (rawBackup != null) {
        final backup = jsonDecode(rawBackup) as Map<String, dynamic>;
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
        return true;
      }
      final oursPort = port ?? storage.mixedPort;
      final server = await _applier.read('ProxyServer');
      if (server?.value == proxyServerFor(oursPort)) {
        await _applier.write(
          'ProxyEnable',
          const WinRegistryValue(WinRegistryValue.typeDword, 0),
        );
        await _applier.notify();
      }
      storage.systemProxyActive = false;
      return true;
    } catch (e) {
      debugPrint('清除系统代理失败: $e');
      return false;
    }
  }

  /// 残留自愈（核心未跑时调用）：标志还在、备份还在、或注册表
  /// 仍指向 ours 时执行 [disable] 恢复原设置；三者皆无不动
  /// 任何东西返回 true。覆盖「标志丢了但注册表指向死端口」
  /// 的崩溃残留（旧版只看标志）。
  Future<bool> healResidual(int port) async {
    if (!CsSettingsStorage().systemProxyActive &&
        CsSettingsStorage().systemProxyBackup == null &&
        !await isApplied(port)) {
      return true;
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
        return WinRegistryValue(type, type == WinRegistryValue.typeDword ? 0 : '');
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
      final internetSetOption = wininet.lookupFunction<
          Int32 Function(IntPtr, Uint32, Pointer<Void>, Uint32),
          int Function(int, int, Pointer<Void>, int)>('InternetSetOptionW');
      internetSetOption(0, 39, nullptr, 0);
      internetSetOption(0, 37, nullptr, 0);
    } catch (e) {
      // 通知失败不判整批失败：注册表已落地，新开的应用读新值。
      debugPrint('InternetSetOption 刷新失败: $e');
    }
  }
}
