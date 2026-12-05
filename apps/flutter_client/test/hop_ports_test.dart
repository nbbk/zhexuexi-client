// 0.1.42，②：端口跳跃段解析、随机选端口、落盘存储的单元测试。
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zhexuexi_client/core/hop_ports.dart';

void main() {
  group('parseHopPorts（与面板 config.go:272 同口径）', () {
    test('合规：21000-30000', () {
      expect(parseHopPorts('21000-30000'), (21000, 30000));
    });

    test('首尾空格与段内空格都容忍', () {
      expect(parseHopPorts(' 21000 - 30000 '), (21000, 30000));
    });

    test('边界：1-2 合规、1-65535 跨度超限不合规', () {
      expect(parseHopPorts('1-2'), (1, 2));
      expect(parseHopPorts('1-65535'), isNull);
    });

    test('跨度正好 10000 合规、10001 不合规', () {
      expect(parseHopPorts('20000-30000'), (20000, 30000));
      expect(parseHopPorts('20000-30001'), isNull);
    });

    test('不合规：空、非数字、起止反了、相等、越界、缺一半', () {
      for (final bad in [
        null,
        '',
        'abc',
        '21000',
        '21000-',
        '-30000',
        '21000-30000-40000',
        '30000-21000',
        '21000-21000',
        '0-100',
        '21000-70000',
        '21000-0',
      ]) {
        expect(parseHopPorts(bad), isNull, reason: '$bad');
      }
    });
  });

  group('normalizeHopPorts', () {
    test('合规归一化成 lo-hi，不合规为 null', () {
      expect(normalizeHopPorts(' 21000 - 30000 '), '21000-30000');
      expect(normalizeHopPorts('abc'), isNull);
      expect(normalizeHopPorts(null), isNull);
    });
  });

  group('pickHopPort', () {
    test('随机端口落在段内（100 次都不越界）', () {
      for (var i = 0; i < 100; i++) {
        final port = pickHopPort((21000, 30000));
        expect(port, isNotNull);
        expect(port!, greaterThanOrEqualTo(21000));
        expect(port, lessThanOrEqualTo(30000));
      }
    });

    test('排除集里的端口不挑', () {
      for (var i = 0; i < 50; i++) {
        final port = pickHopPort(
          (21000, 21002),
          exclude: {21000, 21001},
        );
        expect(port, 21002);
      }
    });

    test('段内端口全被排除时返回 null', () {
      expect(
        pickHopPort((443, 444), exclude: {443, 444}),
        isNull,
      );
    });

    test('固定种子可复现（同一种子同一结果）', () {
      final a = pickHopPort((21000, 30000), random: Random(42));
      final b = pickHopPort((21000, 30000), random: Random(42));
      expect(a, b);
    });
  });

  group('HopPortStore（SharedPreferences）', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('写读清一轮', () async {
      final store = HopPortStore();
      expect(await store.readPort('key-1'), isNull);
      await store.writePort('key-1', 21234);
      expect(await store.readPort('key-1'), 21234);
      expect(await store.readAll(), {'key-1': 21234});
      await store.writePort('key-2', 25678);
      expect(await store.readAll(), {'key-1': 21234, 'key-2': 25678});
      await store.clearPort('key-1');
      expect(await store.readPort('key-1'), isNull);
      expect(await store.readAll(), {'key-2': 25678});
    });

    test('读坏的 JSON 当空表（不抛）', () async {
      SharedPreferences.setMockInitialValues({
        'hop_ports_v1': 'not-json{{{',
      });
      final store = HopPortStore();
      expect(await store.readAll(), isEmpty);
      expect(await store.readPort('key-1'), isNull);
    });
  });
}
