import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 全应用统一的安全存储实例（0.1.83，0.1.87 macOS 改单条目 vault）。
///
/// macOS 未签名 DMG 没有 provisioning profile，默认的 data
/// protection keychain 要求 keychain-access-groups entitlement，
/// 缺了写入会失败或看似成功实际没存（登录令牌、订阅令牌都中招：
/// 登录报「稍后再试」、导入订阅没反应）。macOS 改走 legacy
/// keychain，不需要 entitlement 与签名；其它平台保持默认口径。
///
/// 0.1.87：macOS 未签名 ad-hoc 签名每版 cdhash 都变，legacy
/// keychain 条目的 ACL 绑着旧 cdhash，升级后每次访问条目都弹
/// 「想要使用 flutter_secure_storage_service 钥匙串」，点「允许」
/// 只放行一次访问；应用里多个 store 各读各的 key，一次启动能弹
/// 好几次。macOS 改为全部安全存储合并成单个钥匙串条目（vault，
/// 一个 key 存 JSON map）＋进程内缓存：进程内首次加载只访问一次
/// 钥匙串（升级后最多弹一次），之后所有读写走缓存，写时单次回写
/// vault。数据仍只存钥匙串，不落明文文件。
FlutterSecureStorage createSecureStorage({bool? isMacOS}) {
  final mac = isMacOS ?? Platform.isMacOS;
  return mac ? MacosVaultSecureStorage() : const FlutterSecureStorage();
}

/// macOS 单条目 vault 安全存储（0.1.87）。
///
/// 全部实例共享同一份进程内缓存与串行队列（各 store 各建一个
/// 实例，缓存必须跨实例共享，否则每个 store 仍各访问一次钥匙串）。
/// 共享状态按底层实例的 identity 区分：生产路径底层是同一个
/// const 实例，天然共享；测试注入不同的 fake 底层互不串扰。
///
/// 语义与插件一致：[write] 传 null 等于删除该 key。0.1.88 起
/// 钥匙串读取/写入失败不再向上抛阻断业务（覆盖升级后旧条目
/// ACL 拒绝曾让登录被「钥匙串读取失败」永久阻断、重启不自愈）：
/// 读失败重试一次，仍失败删坏条目重建并尝试旧条目迁移找回；
/// 删也失败则降级内存缓存（本进程可登录可写，旧数据不删）；
/// 写失败降级内存提交、后续写重试落盘。
/// 单次调用传入的平台 options 被忽略，底层访问一律走 legacy
/// keychain——vault 的存在前提就是这个口径。
///
/// 注意：插件的 registerListener 不会因 vault 读写触发（绕过了
/// 插件自身的 write/delete）；应用内没有使用监听，如需使用须先
/// 在这里补发。
class MacosVaultSecureStorage extends FlutterSecureStorage {
  MacosVaultSecureStorage({FlutterSecureStorage? underlying})
    : _underlying = underlying ?? _defaultUnderlying,
      super(mOptions: _legacyOptions);

  /// vault 条目在钥匙串里的 key。全部安全存储数据以 JSON map
  /// （key → value）存在这一个条目里。
  static const String vaultKey = '__zhexuexi_secure_vault_v1__';

  static const MacOsOptions _legacyOptions = MacOsOptions(
    usesDataProtectionKeychain: false,
  );

  /// 生产底层：const 单例，保证全部 vault 实例共享同一份缓存。
  static const FlutterSecureStorage _defaultUnderlying = FlutterSecureStorage(
    mOptions: _legacyOptions,
  );

  /// 按底层 identity 索引的共享状态（缓存＋串行队列）。
  static final Map<FlutterSecureStorage, _VaultState> _states =
      Map<FlutterSecureStorage, _VaultState>.identity();

  final FlutterSecureStorage _underlying;

  _VaultState get _state => _states.putIfAbsent(_underlying, _VaultState.new);

  /// 测试用：清掉全部共享缓存，模拟进程重启后重新加载。
  @visibleForTesting
  static void resetSharedCacheForTesting() => _states.clear();

  /// 串行执行 [op]：全部实例共用一条队列，避免并发首次加载重复
  /// 访问钥匙串、并发写互相覆盖 vault。单个 op 抛错不毒化队列。
  Future<T> _serialized<T>(Future<T> Function(_VaultState state) op) {
    final state = _state;
    final result = state.queue.then((_) => op(state));
    state.queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// 首次加载（须在串行队列内调用）：读 vault 一次；vault 不存在
  /// 时读旧条目做迁移。0.1.88 自愈降级：读失败（旧条目 ACL
  /// 拒绝等）重试一次，仍失败删 vault 条目重建并尝试旧条目
  /// 迁移找回；vault 内容损坏同样删坏条目重建；删除也失败时
  /// 降级为空内存缓存（旧数据不删、本进程可正常登录与写入，
  /// 写落盘失败只存内存）。任何路径都不抛错阻断业务。
  Future<void> _ensureLoaded(_VaultState state) async {
    if (state.cache != null) return;
    String? raw;
    try {
      raw = await _readVaultWithRetry();
    } catch (_) {
      // ACL 拒绝等读失败：删 vault 重建。删成功说明条目可处置，
      // 继续走旧条目迁移找回；删失败说明用户拒绝处置旧数据，
      // 降级内存缓存不删数据、不阻断登录。
      try {
        await _underlying.delete(key: vaultKey, mOptions: _legacyOptions);
      } catch (_) {
        state.cache = <String, String>{};
        state.degraded = true;
        return;
      }
      raw = null;
    }
    if (raw != null) {
      try {
        state.cache = _decodeVault(raw);
        return;
      } on FormatException {
        // vault 损坏：删坏条目重建，旧条目还在则迁移找回。
        try {
          await _underlying.delete(key: vaultKey, mOptions: _legacyOptions);
        } catch (_) {
          state.cache = <String, String>{};
          state.degraded = true;
          return;
        }
      }
    }
    await _migrateLegacyEntries(state);
  }

  /// 读 vault，失败重试一次（授权弹窗第二次机会）。
  Future<String?> _readVaultWithRetry() async {
    try {
      return await _underlying.read(key: vaultKey, mOptions: _legacyOptions);
    } catch (_) {
      return _underlying.read(key: vaultKey, mOptions: _legacyOptions);
    }
  }

  /// 旧条目迁移（vault 不存在/已删坏条目时）：读全部旧条目合并
  /// 进 vault。读失败尝试 deleteAll 清坏条目重建；清也失败降级
  /// 空内存缓存。写 vault 失败保留旧条目、缓存先用旧数据、
  /// 标记降级，后续写落盘成功后再删旧条目。
  Future<void> _migrateLegacyEntries(_VaultState state) async {
    Map<String, String> legacy;
    try {
      legacy = await _underlying.readAll(mOptions: _legacyOptions);
    } catch (_) {
      try {
        await _underlying.deleteAll(mOptions: _legacyOptions);
        state.cache = <String, String>{};
      } catch (_) {
        state.cache = <String, String>{};
        state.degraded = true;
      }
      return;
    }
    final entries = Map<String, String>.of(legacy)..remove(vaultKey);
    if (entries.isEmpty) {
      // 无旧数据：先只建空缓存，vault 条目等首次写入时再创建，
      // 不为没数据的安装预先在钥匙串里占一个条目。
      state.cache = <String, String>{};
      return;
    }
    state.cache = entries;
    try {
      await _underlying.write(
        key: vaultKey,
        value: jsonEncode(entries),
        mOptions: _legacyOptions,
      );
    } catch (_) {
      // vault 没落盘：旧条目绝不能删，记待清理，落盘成功后再删。
      state.degraded = true;
      state.pendingLegacyDeletes.addAll(entries.keys);
      return;
    }
    // vault 已落盘、数据安全；删旧条目失败记待清理后续重试，
    // 不抛错阻断当前操作。
    for (final key in entries.keys) {
      try {
        await _underlying.delete(key: key, mOptions: _legacyOptions);
      } catch (_) {
        state.pendingLegacyDeletes.add(key);
      }
    }
  }

  /// 尽力清理迁移时没删掉的旧条目（须在串行队列内调用）。
  /// 失败静默保留待下次再试，不影响当前操作。
  Future<void> _retryPendingLegacyDeletes(_VaultState state) async {
    // vault 未落盘（降级）时绝不删旧条目：旧条目是唯一副本，
    // 等落盘成功后 _persist 再调本函数清理。
    if (state.degraded || state.pendingLegacyDeletes.isEmpty) return;
    final pending = List<String>.of(state.pendingLegacyDeletes);
    state.pendingLegacyDeletes.clear();
    for (final key in pending) {
      try {
        await _underlying.delete(key: key, mOptions: _legacyOptions);
      } catch (_) {
        state.pendingLegacyDeletes.add(key);
      }
    }
  }

  /// 解析 vault 内容。格式不对（非 JSON / 非 map / 值非字符串）
  /// 抛 FormatException 且不动钥匙串里的数据，不静默覆盖。
  Map<String, String> _decodeVault(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('secure vault is not a JSON object');
    }
    final result = <String, String>{};
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value is! String) {
        throw const FormatException('secure vault entry is not a string');
      }
      result['${entry.key}'] = value;
    }
    return result;
  }

  /// 把 [next] 整体写回 vault。0.1.88：写失败降级内存提交
  /// （缓存先更新、标记 degraded，后续写重试落盘），不抛错
  /// 阻断登录等业务；落盘成功清降级标记并清理待删旧条目。
  Future<void> _persist(_VaultState state, Map<String, String> next) async {
    try {
      await _underlying.write(
        key: vaultKey,
        value: jsonEncode(next),
        mOptions: _legacyOptions,
      );
      state.cache = next;
      state.degraded = false;
      await _retryPendingLegacyDeletes(state);
    } catch (_) {
      state.cache = next;
      state.degraded = true;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    return _serialized((state) async {
      await _ensureLoaded(state);
      await _retryPendingLegacyDeletes(state);
      return state.cache![key];
    });
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    return _serialized((state) async {
      await _ensureLoaded(state);
      await _retryPendingLegacyDeletes(state);
      final cache = state.cache!;
      if (value == null) {
        if (!cache.containsKey(key)) return;
        await _persist(state, Map<String, String>.of(cache)..remove(key));
        return;
      }
      // 值没变就不回写 vault，省一次钥匙串访问（也就省一次弹窗）。
      if (cache[key] == value) return;
      await _persist(state, Map<String, String>.of(cache)..[key] = value);
    });
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    return _serialized((state) async {
      await _ensureLoaded(state);
      await _retryPendingLegacyDeletes(state);
      final cache = state.cache!;
      if (!cache.containsKey(key)) return;
      await _persist(state, Map<String, String>.of(cache)..remove(key));
    });
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    return _serialized((state) async {
      await _ensureLoaded(state);
      await _retryPendingLegacyDeletes(state);
      return Map<String, String>.of(state.cache!);
    });
  }

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    return _serialized((state) async {
      await _ensureLoaded(state);
      await _retryPendingLegacyDeletes(state);
      return state.cache!.containsKey(key);
    });
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) {
    return _serialized((state) async {
      // 底层 deleteAll 一次清掉 vault 与可能残留的旧条目，避免
      // 下次启动把旧条目又迁移回来；无需先加载（省一次读访问）。
      // 失败降级清内存缓存不抛错（0.1.88）。
      try {
        await _underlying.deleteAll(mOptions: _legacyOptions);
        state.degraded = false;
      } catch (_) {
        state.degraded = true;
      }
      state.cache = <String, String>{};
      state.pendingLegacyDeletes.clear();
    });
  }
}

/// 一份底层存储对应的共享状态：进程内缓存＋串行队列。
class _VaultState {
  /// 已加载的全部条目；null 表示还没从钥匙串加载过。
  Map<String, String>? cache;

  /// 串行队列尾。全部操作排队执行，错误不毒化队列。
  Future<void> queue = Future<void>.value();

  /// 迁移时没删掉的旧条目 key，后续操作时尽力重试清理。
  final List<String> pendingLegacyDeletes = <String>[];

  /// 降级状态（0.1.88）：钥匙串读/写失败时缓存只在内存，
  /// 后续写重试落盘，成功后清标记。
  bool degraded = false;
}
