// 0.1.88 钥匙串读取失败降级登录定向测试：覆盖升级后旧条目
// ACL 拒绝曾让登录被「本机钥匙串读取失败」永久阻断。口径：
// 读失败重试→删坏条目重建/旧条目迁移找回→删也失败内存降级；
// 登录路径读失败降级为无已存会话，允许重新登录并重写条目。
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/services/auth_service.dart';
import 'package:zhexuexi_client/services/secure_storage.dart';

/// 底层钥匙串替身：可注入持续读失败/删失败。
class _FakeUnderlying extends FlutterSecureStorage {
  _FakeUnderlying([Map<String, String>? initial])
    : map = Map<String, String>.of(initial ?? const {});

  final Map<String, String> map;
  bool failReads = false;
  bool failDeletes = false;
  bool failWrites = false;

  PlatformException get _denied =>
      PlatformException(code: '-25293', message: 'auth failed');

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failReads) throw _denied;
    return map[key];
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failReads) throw _denied;
    return Map<String, String>.of(map);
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
  }) async {
    if (failWrites) throw _denied;
    if (value == null) {
      map.remove(key);
    } else {
      map[key] = value;
    }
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
  }) async {
    if (failDeletes) throw _denied;
    map.remove(key);
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (failDeletes) throw _denied;
    map.clear();
  }
}

/// 读/写都抛 PlatformException 的安全存储（登录降级测试）。
class _ThrowingStorage extends FlutterSecureStorage {
  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(code: '-25293');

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
  }) async => throw PlatformException(code: '-25293');
}

Dio _successDio() {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.resolve(
          Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode({
              'token': 'sess_new',
              'username': 'alice',
              'subscription_url': 'https://example.com/sub/abc',
            }),
          ),
        );
      },
    ),
  );
  return dio;
}

void main() {
  setUp(() {
    MacosVaultSecureStorage.resetSharedCacheForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  group('vault 读失败自愈降级', () {
    test('读持续失败但删得掉：删坏条目重建，可重新写入登录令牌', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'old': 'x'}),
      })..failReads = true;
      final storage = MacosVaultSecureStorage(underlying: fake);

      // 降级为无已存会话，不抛错。
      expect(await storage.read(key: 'client_session_token'), isNull);
      // 重新登录写令牌：重建条目成功。
      fake.failReads = false;
      await storage.write(key: 'client_session_token', value: 'sess_new');
      expect(await storage.read(key: 'client_session_token'), 'sess_new');
      expect(
        jsonDecode(fake.map[MacosVaultSecureStorage.vaultKey]!),
        {'client_session_token': 'sess_new'},
      );
    });

    test('读删都失败：内存降级可登录可写，旧数据不删', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'old': 'x'}),
      })
        ..failReads = true
        ..failDeletes = true
        ..failWrites = true;
      final storage = MacosVaultSecureStorage(underlying: fake);

      expect(await storage.read(key: 'client_session_token'), isNull);
      await storage.write(key: 'client_session_token', value: 'sess_new');
      expect(
        await storage.read(key: 'client_session_token'),
        'sess_new',
        reason: '内存降级本进程可用',
      );
      expect(
        fake.map[MacosVaultSecureStorage.vaultKey],
        jsonEncode({'old': 'x'}),
        reason: '旧数据未被删除',
      );
    });

    test('vault 读失败但旧条目可读：删 vault 后迁移找回', () async {
      final fake = _FakeUnderlying({
        'client_session_token': 'sess_old',
        'subscription_token': 'sub_old',
      });
      // 只让 vault 条目读失败：用子类模拟按 key 失败。
      final storage = MacosVaultSecureStorage(
        underlying: _VaultReadFailing(fake),
      );
      expect(await storage.read(key: 'subscription_token'), 'sub_old');
      expect(await storage.read(key: 'client_session_token'), 'sess_old');
    });
  });

  group('登录路径降级', () {
    test('安全存储读写全抛错：restoreSession 降级无会话不抛', () async {
      final service = AuthService(dio: _successDio(), storage: _ThrowingStorage());
      expect(await service.restoreSession(), isNull);
    });

    test('vault 降级后重新登录成功并重写令牌条目', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'old': 'x'}),
      })..failReads = true;
      final storage = MacosVaultSecureStorage(underlying: fake);
      final service = AuthService(dio: _successDio(), storage: storage);

      // 已存会话读不到降级为未登录。
      expect(await service.restoreSession(), isNull);
      fake.failReads = false;
      final result = await service.login(
        panelDomain: 'panel.example.com',
        username: 'alice',
        password: 'secret',
      );
      expect(result.username, 'alice');
      expect(await service.readSessionToken(), 'sess_new');
      expect(
        jsonDecode(fake.map[MacosVaultSecureStorage.vaultKey]!),
        {'client_session_token': 'sess_new'},
      );
    });
  });
}

/// 只对 vault key 读抛错、其余正常（旧条目迁移找回场景）。
class _VaultReadFailing extends FlutterSecureStorage {
  _VaultReadFailing(this.inner);
  final _FakeUnderlying inner;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (key == MacosVaultSecureStorage.vaultKey) {
      throw PlatformException(code: '-25293');
    }
    return inner.map[key];
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => Map<String, String>.of(inner.map);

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
  }) => inner.write(key: key, value: value);

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => inner.delete(key: key);
}
