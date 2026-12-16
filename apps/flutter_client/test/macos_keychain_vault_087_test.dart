// 0.1.87 macOS 钥匙串单条目 vault 定向测试：全部安全存储合并为
// 一个钥匙串条目＋进程内缓存，升级后最多弹一次钥匙串授权。
// 覆盖：多 key 只读底层一次、跨实例共享缓存、旧条目迁移并删旧
// key、写后读一致、delete/deleteAll、迁移失败保留旧数据重试。
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/services/secure_storage.dart';

/// 内存版底层存储：记录每次访问次数，可注入失败。
class _FakeUnderlying extends FlutterSecureStorage {
  _FakeUnderlying([Map<String, String>? initial])
    : map = Map<String, String>.of(initial ?? const {});

  final Map<String, String> map;
  int readCount = 0;
  int readAllCount = 0;
  int writeCount = 0;
  int deleteCount = 0;
  int deleteAllCount = 0;

  /// 下一次 read 抛 PlatformException（模拟用户点「拒绝」）。
  bool failNextRead = false;

  /// 写这些 key 时抛 PlatformException。
  final Set<String> failWriteKeys = <String>{};

  /// 删这些 key 时抛一次 PlatformException，之后恢复正常。
  final Set<String> failDeleteOnceKeys = <String>{};

  /// 最近一次底层访问收到的 mOptions 口径。
  String? lastUsesDataProtectionKeychain;

  void _recordOptions(AppleOptions? mOptions) {
    lastUsesDataProtectionKeychain = mOptions
        ?.toMap()['usesDataProtectionKeychain'];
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
  }) async {
    readCount++;
    _recordOptions(mOptions);
    if (failNextRead) {
      failNextRead = false;
      throw PlatformException(code: '-128', message: 'user canceled');
    }
    return map[key];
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
    writeCount++;
    _recordOptions(mOptions);
    if (failWriteKeys.contains(key)) {
      throw PlatformException(code: '-25293', message: 'write failed');
    }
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
    deleteCount++;
    _recordOptions(mOptions);
    if (failDeleteOnceKeys.remove(key)) {
      throw PlatformException(code: '-25293', message: 'delete failed');
    }
    map.remove(key);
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
    readAllCount++;
    _recordOptions(mOptions);
    return Map<String, String>.of(map);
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
    deleteAllCount++;
    _recordOptions(mOptions);
    map.clear();
  }
}

Map<String, String> _decodeVault(_FakeUnderlying fake) {
  final raw = fake.map[MacosVaultSecureStorage.vaultKey];
  expect(raw, isNotNull, reason: 'vault 条目应存在');
  return Map<String, String>.from(jsonDecode(raw!) as Map);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(MacosVaultSecureStorage.resetSharedCacheForTesting);

  group('createSecureStorage 口径', () {
    test('macOS 返回 vault 实例且走 legacy keychain，其它平台不变', () {
      final mac = createSecureStorage(isMacOS: true);
      expect(mac, isA<MacosVaultSecureStorage>());
      expect(mac.mOptions.toMap()['usesDataProtectionKeychain'], 'false');
      final other = createSecureStorage(isMacOS: false);
      expect(other, isNot(isA<MacosVaultSecureStorage>()));
      expect(other.mOptions.toMap()['usesDataProtectionKeychain'], 'true');
    });
  });

  group('单条目＋进程内缓存', () {
    test('多 key 只读底层一次，之后读走缓存零钥匙串访问', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({
          'client_session_token': 'sess_1',
          'subscription_token': 'sub_1',
          'custom_subscriptions': '[]',
        }),
      });
      final storage = MacosVaultSecureStorage(underlying: fake);

      expect(await storage.read(key: 'client_session_token'), 'sess_1');
      expect(await storage.read(key: 'subscription_token'), 'sub_1');
      expect(await storage.read(key: 'custom_subscriptions'), '[]');
      expect(await storage.read(key: '不存在'), isNull);
      expect(await storage.containsKey(key: 'subscription_token'), isTrue);
      expect(await storage.containsKey(key: '不存在'), isFalse);
      expect(await storage.readAll(), {
        'client_session_token': 'sess_1',
        'subscription_token': 'sub_1',
        'custom_subscriptions': '[]',
      });

      expect(fake.readCount, 1, reason: '首次加载只读 vault 一次');
      expect(fake.readAllCount, 0);
      expect(fake.lastUsesDataProtectionKeychain, 'false');
    });

    test('跨实例共享缓存：各 store 各建实例仍只读底层一次', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'a': '1', 'b': '2'}),
      });
      final storeA = MacosVaultSecureStorage(underlying: fake);
      final storeB = MacosVaultSecureStorage(underlying: fake);

      // 并发首次读也只触发一次底层读。
      final values = await Future.wait([
        storeA.read(key: 'a'),
        storeB.read(key: 'b'),
        storeA.read(key: 'b'),
        storeB.read(key: 'a'),
      ]);
      expect(values, ['1', '2', '2', '1']);
      expect(fake.readCount, 1);

      // 一个实例写，另一个实例立刻读到新值，且只回写 vault 一次。
      await storeA.write(key: 'c', value: '3');
      expect(await storeB.read(key: 'c'), '3');
      expect(fake.writeCount, 1);
      expect(fake.readCount, 1);
    });

    test('不同底层互不串扰', () async {
      final fakeA = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'k': 'A'}),
      });
      final fakeB = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'k': 'B'}),
      });
      expect(
        await MacosVaultSecureStorage(underlying: fakeA).read(key: 'k'),
        'A',
      );
      expect(
        await MacosVaultSecureStorage(underlying: fakeB).read(key: 'k'),
        'B',
      );
    });

    test('readAll 返回副本，改它不污染缓存', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'a': '1'}),
      });
      final storage = MacosVaultSecureStorage(underlying: fake);
      final all = await storage.readAll();
      all['a'] = '被改';
      all['b'] = '新增';
      expect(await storage.read(key: 'a'), '1');
      expect(await storage.read(key: 'b'), isNull);
    });
  });

  group('旧条目迁移', () {
    test('vault 不存在时迁移全部旧条目进 vault 并删旧 key', () async {
      final fake = _FakeUnderlying({
        'client_session_token': 'sess_1',
        'subscription_token': 'sub_1',
        'node_overrides': '{}',
      });
      final storage = MacosVaultSecureStorage(underlying: fake);

      expect(await storage.read(key: 'subscription_token'), 'sub_1');
      expect(fake.readCount, 1);
      expect(fake.readAllCount, 1);
      expect(fake.map.keys, [MacosVaultSecureStorage.vaultKey]);
      expect(_decodeVault(fake), {
        'client_session_token': 'sess_1',
        'subscription_token': 'sub_1',
        'node_overrides': '{}',
      });

      // 迁移后继续读走缓存，不再碰底层。
      expect(await storage.read(key: 'client_session_token'), 'sess_1');
      expect(fake.readCount, 1);
      expect(fake.readAllCount, 1);

      // 模拟进程重启：清缓存后只读 vault 一次，数据完整。
      MacosVaultSecureStorage.resetSharedCacheForTesting();
      final restarted = MacosVaultSecureStorage(underlying: fake);
      expect(await restarted.read(key: 'node_overrides'), '{}');
      expect(fake.readCount, 2);
      expect(fake.readAllCount, 1, reason: '重启后不再走迁移');
    });

    test('无旧数据不预写空 vault，首次写入才创建条目', () async {
      final fake = _FakeUnderlying();
      final storage = MacosVaultSecureStorage(underlying: fake);

      expect(await storage.read(key: 'a'), isNull);
      expect(fake.map, isEmpty, reason: '没数据不占钥匙串条目');
      expect(fake.writeCount, 0);

      await storage.write(key: 'a', value: '1');
      expect(_decodeVault(fake), {'a': '1'});
      expect(await storage.read(key: 'a'), '1');
    });

    test('迁移写 vault 失败：降级内存可用、旧条目保留、后续写落盘后删旧', () async {
      // 0.1.88 新口径：写失败不抛错阻断，缓存先用旧数据。
      final fake = _FakeUnderlying({'a': '1', 'b': '2'});
      fake.failWriteKeys.add(MacosVaultSecureStorage.vaultKey);
      final storage = MacosVaultSecureStorage(underlying: fake);

      expect(await storage.read(key: 'a'), '1', reason: '降级后旧数据可读');
      expect(fake.map, {'a': '1', 'b': '2'}, reason: '旧数据原样保留');

      fake.failWriteKeys.clear();
      await storage.write(key: 'c', value: '3');
      expect(fake.map.keys, [MacosVaultSecureStorage.vaultKey],
          reason: '落盘成功后删旧条目');
      expect(_decodeVault(fake), {'a': '1', 'b': '2', 'c': '3'});
    });

    test('迁移删旧 key 失败：vault 已落盘不丢数据，不抛错、后续重试清理', () async {
      final fake = _FakeUnderlying({'a': '1', 'b': '2'});
      fake.failDeleteOnceKeys.add('b');
      final storage = MacosVaultSecureStorage(underlying: fake);

      expect(await storage.read(key: 'a'), '1');
      expect(_decodeVault(fake), {'a': '1', 'b': '2'}, reason: '数据已进 vault');
      // 同一次操作内已重试清理：删失败的旧 key 也已清掉。
      expect(fake.map.keys, [MacosVaultSecureStorage.vaultKey]);
      expect(await storage.read(key: 'b'), '2');
    });

    test('底层读失败一次：自动重试读成功，不阻断', () async {
      // 0.1.88：授权弹窗拒绝后重试一次（第二次授权机会）。
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'a': '1'}),
      });
      fake.failNextRead = true;
      final storage = MacosVaultSecureStorage(underlying: fake);

      expect(await storage.read(key: 'a'), '1');
    });
  });

  group('写与删', () {
    test('写后读一致，单次回写 vault，同值不回写', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'a': '1'}),
      });
      final storage = MacosVaultSecureStorage(underlying: fake);

      await storage.write(key: 'b', value: '2');
      expect(await storage.read(key: 'b'), '2');
      expect(_decodeVault(fake), {'a': '1', 'b': '2'});
      expect(fake.writeCount, 1);

      await storage.write(key: 'b', value: '2');
      expect(fake.writeCount, 1, reason: '同值写不回写 vault');

      await storage.write(key: 'a', value: '新值');
      expect(await storage.read(key: 'a'), '新值');
      expect(_decodeVault(fake), {'a': '新值', 'b': '2'});
      expect(fake.readCount, 1, reason: '全程只在首次加载读过底层');
    });

    test('写失败降级内存提交，后续写重试落盘', () async {
      // 0.1.88：写失败不抛错（登录令牌先存内存可用）。
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'a': '1'}),
      });
      final storage = MacosVaultSecureStorage(underlying: fake);
      expect(await storage.read(key: 'a'), '1');

      fake.failWriteKeys.add(MacosVaultSecureStorage.vaultKey);
      await storage.write(key: 'a', value: '2');
      expect(await storage.read(key: 'a'), '2', reason: '内存降级已提交');
      expect(_decodeVault(fake), {'a': '1'}, reason: '钥匙串仍是旧值');

      fake.failWriteKeys.clear();
      await storage.write(key: 'b', value: '3');
      expect(_decodeVault(fake), {'a': '2', 'b': '3'}, reason: '重试落盘成功');
    });

    test('delete / write null / deleteAll', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'a': '1', 'b': '2'}),
      });
      final storage = MacosVaultSecureStorage(underlying: fake);

      await storage.delete(key: 'a');
      expect(await storage.read(key: 'a'), isNull);
      expect(_decodeVault(fake), {'b': '2'});

      final writesAfterDelete = fake.writeCount;
      await storage.delete(key: '不存在');
      expect(fake.writeCount, writesAfterDelete, reason: '删不存在的 key 不回写');

      await storage.write(key: 'b', value: null);
      expect(await storage.containsKey(key: 'b'), isFalse);
      expect(_decodeVault(fake), <String, String>{});

      await storage.write(key: 'c', value: '3');
      await storage.deleteAll();
      expect(fake.map, isEmpty);
      expect(await storage.read(key: 'c'), isNull);
      expect(await storage.readAll(), isEmpty);

      // deleteAll 后仍可正常写。
      await storage.write(key: 'd', value: '4');
      expect(await storage.read(key: 'd'), '4');
      expect(_decodeVault(fake), {'d': '4'});
    });

    test('deleteAll 不先加载，且连残留旧条目一起清', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: jsonEncode({'a': '1'}),
        'legacy_leftover': '旧',
      });
      final storage = MacosVaultSecureStorage(underlying: fake);

      await storage.deleteAll();
      expect(fake.deleteAllCount, 1);
      expect(fake.readCount, 0, reason: 'deleteAll 不触发首次加载');
      expect(fake.map, isEmpty);
      expect(await storage.read(key: 'a'), isNull);
      expect(await storage.read(key: 'legacy_leftover'), isNull);
      expect(fake.readCount, 0, reason: 'deleteAll 后缓存为空表，不回读底层');
    });
  });

  group('vault 内容损坏', () {
    test('非 JSON 坏条目删除重建，可重新写入', () async {
      // 0.1.88：坏条目自愈，不再永久阻断登录。
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: '不是 JSON',
      });
      final storage = MacosVaultSecureStorage(underlying: fake);

      expect(await storage.read(key: 'a'), isNull);
      expect(fake.map.containsKey(MacosVaultSecureStorage.vaultKey), isFalse,
          reason: '坏条目已删除');
      await storage.write(key: 'a', value: '1');
      expect(_decodeVault(fake), {'a': '1'});
    });

    test('vault 损坏但旧条目还在：删坏条目后迁移找回', () async {
      final fake = _FakeUnderlying({
        MacosVaultSecureStorage.vaultKey: '不是 JSON',
        'client_session_token': 'sess_1',
      });
      final storage = MacosVaultSecureStorage(underlying: fake);
      expect(await storage.read(key: 'client_session_token'), 'sess_1');
      expect(_decodeVault(fake), {'client_session_token': 'sess_1'});
    });
  });
}
