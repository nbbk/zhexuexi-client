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
/// 语义与插件一致：[write] 传 null 等于删除该 key；错误原样向上
/// 抛（PlatformException 不包装，调用方的错误分型不受影响）。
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
  /// 时读旧条目做迁移。加载成功后 [state.cache] 非空，后续操作
  /// 零钥匙串读访问。失败时缓存保持未加载、错误向上抛，下次
  /// 操作重新尝试（旧条目原样保留，不丢数据）。
  Future<void> _ensureLoaded(_VaultState state) async {
    if (state.cache != null) return;
    final raw = await _underlying.read(key: vaultKey, mOptions: _legacyOptions);
    if (raw != null) {
      state.cache = _decodeVault(raw);
      return;
    }
    // vault 不存在：可能是全新安装，也可能是旧版本的多条目数据。
    final legacy = await _underlying.readAll(mOptions: _legacyOptions);
    final entries = Map<String, String>.of(legacy)..remove(vaultKey);
    if (entries.isEmpty) {
      // 无旧数据：先只建空缓存，vault 条目等首次写入时再创建，
      // 不为没数据的安装预先在钥匙串里占一个条目。
      state.cache = <String, String>{};
      return;
    }
    // 迁移：先把旧数据整体写入 vault，写成功才删旧条目。写失败
    // 时旧条目原样保留、缓存不建立，下次操作重试迁移。
    await _underlying.write(
      key: vaultKey,
      value: jsonEncode(entries),
      mOptions: _legacyOptions,
    );
    state.cache = entries;
    // vault 已落盘、数据安全；删旧条目失败不丢数据，但错误仍
    // 向上抛（与现有口径一致），失败的 key 记下来，后续操作时
    // 尽力重试清理（重试失败不再抛，避免清理问题卡死全部存储）。
    Object? firstError;
    StackTrace? firstTrace;
    for (final key in entries.keys) {
      try {
        await _underlying.delete(key: key, mOptions: _legacyOptions);
      } catch (e, st) {
        state.pendingLegacyDeletes.add(key);
        firstError ??= e;
        firstTrace ??= st;
      }
    }
    if (firstError != null) {
      Error.throwWithStackTrace(firstError, firstTrace!);
    }
  }

  /// 尽力清理迁移时没删掉的旧条目（须在串行队列内调用）。
  /// 失败静默保留待下次再试，不影响当前操作。
  Future<void> _retryPendingLegacyDeletes(_VaultState state) async {
    if (state.pendingLegacyDeletes.isEmpty) return;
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

  /// 把 [next] 整体写回 vault，成功后才提交为缓存：写失败时缓存
  /// 与钥匙串保持一致（都是旧值），错误向上抛。
  Future<void> _persist(_VaultState state, Map<String, String> next) async {
    await _underlying.write(
      key: vaultKey,
      value: jsonEncode(next),
      mOptions: _legacyOptions,
    );
    state.cache = next;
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
      await _underlying.deleteAll(mOptions: _legacyOptions);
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
}
