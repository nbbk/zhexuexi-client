// 0.1.88 macOS 覆盖升级数据保留定向测试：旧 Documents 存储
// 迁移到应用支持目录的判定与实际搬运。
// 根因回归：main 先 MMKV.initialize 建空 mmkv 目录，旧迁移见
// 目标存在整项跳过，旧 MMKV 永不迁入；改为目录逐文件合并、
// 目标已有文件不覆盖、逐项失败隔离。
import 'dart:io';

import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('迁移判定纯逻辑', () {
    test('源不存在跳过；目标不存在整项搬；目标已有文件不覆盖；目录合并', () {
      expect(
        ProfileStorage.macosMigrationActionFor(
          sourceExists: false,
          sourceIsDirectory: false,
          targetExists: false,
        ),
        MacosMigrationAction.skip,
      );
      expect(
        ProfileStorage.macosMigrationActionFor(
          sourceExists: true,
          sourceIsDirectory: false,
          targetExists: false,
        ),
        MacosMigrationAction.move,
      );
      expect(
        ProfileStorage.macosMigrationActionFor(
          sourceExists: true,
          sourceIsDirectory: true,
          targetExists: false,
        ),
        MacosMigrationAction.move,
      );
      expect(
        ProfileStorage.macosMigrationActionFor(
          sourceExists: true,
          sourceIsDirectory: false,
          targetExists: true,
        ),
        MacosMigrationAction.skip,
      );
      expect(
        ProfileStorage.macosMigrationActionFor(
          sourceExists: true,
          sourceIsDirectory: true,
          targetExists: true,
        ),
        MacosMigrationAction.mergeDirectory,
      );
    });
  });

  group('实际搬运（临时目录）', () {
    late Directory docs;
    late Directory target;

    setUp(() async {
      docs = await Directory.systemTemp.createTemp('zhexuexi-docs-');
      target = await Directory.systemTemp.createTemp('zhexuexi-support-');
    });

    tearDown(() async {
      await docs.delete(recursive: true);
      await target.delete(recursive: true);
    });

    Future<void> writeFile(String base, String rel, String content) async {
      final file = File(p.join(base, rel));
      await file.parent.create(recursive: true);
      await file.writeAsString(content);
    }

    test('目标 mmkv 空目录（initialize 已建）：旧 MMKV 文件合并搬入', () async {
      await Directory(p.join(target.path, 'mmkv')).create();
      await writeFile(docs.path, 'mmkv/cs_profile', 'old-profile');
      await writeFile(docs.path, 'mmkv/cs_settings', 'old-settings');
      await writeFile(docs.path, 'using_config.json', '{"inbounds":[]}');
      await writeFile(docs.path, 'profiles/profile_1.json', '{}');

      await ProfileStorage.migrateMacosStorageIfNeeded(
        target: target,
        docs: docs,
      );

      expect(
        await File(p.join(target.path, 'mmkv/cs_profile')).readAsString(),
        'old-profile',
      );
      expect(
        await File(p.join(target.path, 'mmkv/cs_settings')).readAsString(),
        'old-settings',
      );
      expect(
        await File(p.join(target.path, 'using_config.json')).exists(),
        isTrue,
      );
      expect(
        await File(p.join(target.path, 'profiles/profile_1.json')).exists(),
        isTrue,
      );
      // 搬走后旧目录不再留同名（rename 语义）。
      expect(await File(p.join(docs.path, 'mmkv/cs_profile')).exists(), isFalse);
    });

    test('目标已有同名文件不覆盖，缺失文件补搬', () async {
      await writeFile(target.path, 'mmkv/cs_settings', 'new-settings');
      await writeFile(docs.path, 'mmkv/cs_settings', 'old-settings');
      await writeFile(docs.path, 'mmkv/cs_profile', 'old-profile');
      await writeFile(target.path, 'using_config.json', 'new-config');
      await writeFile(docs.path, 'using_config.json', 'old-config');

      await ProfileStorage.migrateMacosStorageIfNeeded(
        target: target,
        docs: docs,
      );

      expect(
        await File(p.join(target.path, 'mmkv/cs_settings')).readAsString(),
        'new-settings',
      );
      expect(
        await File(p.join(target.path, 'mmkv/cs_profile')).readAsString(),
        'old-profile',
      );
      expect(
        await File(p.join(target.path, 'using_config.json')).readAsString(),
        'new-config',
      );
    });

    test('重复跑幂等：第二次无事发生、数据不丢', () async {
      await writeFile(docs.path, 'mmkv/cs_profile', 'old-profile');
      await ProfileStorage.migrateMacosStorageIfNeeded(
        target: target,
        docs: docs,
      );
      await ProfileStorage.migrateMacosStorageIfNeeded(
        target: target,
        docs: docs,
      );
      expect(
        await File(p.join(target.path, 'mmkv/cs_profile')).readAsString(),
        'old-profile',
      );
    });

    test('旧目录无数据：不建空壳条目、不抛错', () async {
      await ProfileStorage.migrateMacosStorageIfNeeded(
        target: target,
        docs: docs,
      );
      expect(await target.list().isEmpty, isTrue);
    });
  });
}
