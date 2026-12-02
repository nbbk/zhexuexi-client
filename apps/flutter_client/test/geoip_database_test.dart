// 0.1.36：规则集 geoip-cn.srs 的落盘逻辑（纯 Dart，不碰真资产与真目录）。
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/core/geoip_database.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('geoip-test-');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  ByteData fakeAsset(List<int> bytes) =>
      ByteData.sublistView(Uint8List.fromList(bytes));

  GeoipDatabase dbWith(List<int> assetBytes) => GeoipDatabase(
    assetLoader: (_) async => fakeAsset(assetBytes),
    supportDir: () async => tmp,
  );

  test('首次 ensure：写盘并返回路径，内容与资产一致', () async {
    final db = dbWith([1, 2, 3, 4]);
    final path = await db.ensure();
    expect(path, '${tmp.path}/geoip-cn.srs');
    expect(await File(path).readAsBytes(), [1, 2, 3, 4]);
  });

  test('内容一致时不重写；被改坏后 ensure 重写回资产内容', () async {
    final db = dbWith([1, 2, 3, 4]);
    final path = await db.ensure();
    final firstStat = await File(path).stat();
    final again = await db.ensure();
    expect(again, path);
    expect((await File(path).stat()).modified, firstStat.modified);
    // 应用更新带了新库（内容变了）时重写：先改坏文件再 ensure。
    await File(path).writeAsBytes([9, 9, 9]);
    expect(await db.ensure(), path);
    expect(await File(path).readAsBytes(), [1, 2, 3, 4]);
  });

  test('existingPath：有文件给路径，没文件给 null（只读，不写盘）', () async {
    final db = dbWith([1, 2, 3, 4]);
    expect(await db.existingPath(), isNull);
    expect(await File('${tmp.path}/geoip-cn.srs').exists(), isFalse);
    await db.ensure();
    expect(await db.existingPath(), '${tmp.path}/geoip-cn.srs');
  });

  test('资产读不到时 ensure 抛错（调用方 loud 失败，不静默）', () async {
    final db = GeoipDatabase(
      assetLoader: (_) async => throw Exception('资产缺失'),
      supportDir: () async => tmp,
    );
    await expectLater(db.ensure(), throwsException);
    await expectLater(db.ensureGeosite(), throwsException);
    expect(await File('${tmp.path}/geoip-cn.srs').exists(), isFalse);
  });

  test('geosite：首次 ensureGeosite 写盘并返回路径，内容与资产一致', () async {
    final db = dbWith([5, 6, 7, 8]);
    final path = await db.ensureGeosite();
    expect(path, '${tmp.path}/geosite-cn.srs');
    expect(await File(path).readAsBytes(), [5, 6, 7, 8]);
    // geoip 与 geosite 各管各的文件，不互相覆盖。
    expect(await File('${tmp.path}/geoip-cn.srs').exists(), isFalse);
  });

  test('geosite：内容一致时不重写；被改坏后 ensureGeosite 重写回资产内容', () async {
    final db = dbWith([5, 6, 7, 8]);
    final path = await db.ensureGeosite();
    final firstStat = await File(path).stat();
    final again = await db.ensureGeosite();
    expect(again, path);
    expect((await File(path).stat()).modified, firstStat.modified);
    await File(path).writeAsBytes([9, 9, 9]);
    expect(await db.ensureGeosite(), path);
    expect(await File(path).readAsBytes(), [5, 6, 7, 8]);
  });

  test('existingGeositePath：有文件给路径，没文件给 null（只读，不写盘）', () async {
    final db = dbWith([5, 6, 7, 8]);
    expect(await db.existingGeositePath(), isNull);
    expect(await File('${tmp.path}/geosite-cn.srs').exists(), isFalse);
    await db.ensureGeosite();
    expect(await db.existingGeositePath(), '${tmp.path}/geosite-cn.srs');
  });
}
