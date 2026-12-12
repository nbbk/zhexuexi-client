// 0.1.75：运行日志页与安卓桌面小组件同步逻辑测试。
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:zhexuexi_client/core/app_theme.dart';
import 'package:zhexuexi_client/core/singbox_core.dart';
import 'package:zhexuexi_client/features/settings/core_log_page.dart';
import 'package:zhexuexi_client/services/android_widget_service.dart';

CoreLogEntry _entry(int sequence, int level, String message) => CoreLogEntry(
  sequence: sequence,
  level: level,
  message: message,
  at: DateTime(2026, 12, 12, 23, 40, sequence),
);

Future<void> _pumpLogPage(
  WidgetTester tester, {
  required List<CoreLogEntry> initial,
  required Stream<List<CoreLogEntry>> stream,
  CoreStatus status = CoreStatus.started,
  String themeId = 'night',
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppThemes.byId(themeId).themeData,
        home: CoreLogPage(
          initialEntries: initial,
          logStream: stream,
          initialStatus: status,
          statusStream: const Stream<CoreStatus>.empty(),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('运行日志页（0.1.75）', () {
    testWidgets('渲染初始日志并实时追加新行', (tester) async {
      final controller = StreamController<List<CoreLogEntry>>.broadcast();
      addTearDown(controller.close);
      await _pumpLogPage(
        tester,
        initial: [_entry(0, 4, 'inbound connection')],
        stream: controller.stream,
      );
      expect(find.text('运行日志'), findsOneWidget);
      expect(find.textContaining('[Info] inbound connection'), findsOneWidget);
      expect(find.textContaining('核心运行中'), findsOneWidget);

      controller.add([_entry(1, 3, 'dns timeout')]);
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('[Warn] dns timeout'), findsOneWidget);
    });

    testWidgets('暂停时新行不显示，继续后合并显示', (tester) async {
      final controller = StreamController<List<CoreLogEntry>>.broadcast();
      addTearDown(controller.close);
      await _pumpLogPage(
        tester,
        initial: [_entry(0, 4, 'before pause')],
        stream: controller.stream,
      );
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      controller.add([_entry(1, 4, 'while paused')]);
      await tester.pump();
      expect(find.textContaining('while paused'), findsNothing);
      expect(find.textContaining('1 条新日志'), findsOneWidget);

      await tester.tap(find.byTooltip('继续'));
      await tester.pump();
      expect(find.textContaining('while paused'), findsOneWidget);
    });

    testWidgets('清空只清显示，之后新行仍出现', (tester) async {
      final controller = StreamController<List<CoreLogEntry>>.broadcast();
      addTearDown(controller.close);
      await _pumpLogPage(
        tester,
        initial: [_entry(0, 4, 'old line')],
        stream: controller.stream,
      );
      await tester.tap(find.byTooltip('清空显示'));
      await tester.pump();
      expect(find.textContaining('old line'), findsNothing);
      expect(find.text('核心运行中，暂无日志'), findsOneWidget);

      controller.add([_entry(1, 4, 'new line')]);
      await tester.pump();
      expect(find.textContaining('new line'), findsOneWidget);
    });

    testWidgets('警告/错误过滤与复制可见内容', (tester) async {
      final controller = StreamController<List<CoreLogEntry>>.broadcast();
      addTearDown(controller.close);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _pumpLogPage(
        tester,
        initial: [
          _entry(0, 4, 'info line'),
          _entry(1, 3, 'warn line'),
          _entry(2, 2, 'error line'),
        ],
        stream: controller.stream,
      );

      await tester.tap(find.text('警告'));
      await tester.pump();
      expect(find.textContaining('info line'), findsNothing);
      expect(find.textContaining('warn line'), findsOneWidget);
      expect(find.textContaining('error line'), findsOneWidget);

      await tester.tap(find.text('错误'));
      await tester.pump();
      expect(find.textContaining('warn line'), findsNothing);
      expect(find.textContaining('error line'), findsOneWidget);

      await tester.tap(find.byTooltip('复制全部'));
      await tester.pump();
      expect(copied, contains('[Error] error line'));
      expect(copied, isNot(contains('warn line')));
    });

    testWidgets('核心未运行且无日志时显示空态，亮色主题可读', (tester) async {
      await _pumpLogPage(
        tester,
        initial: const [],
        stream: const Stream<List<CoreLogEntry>>.empty(),
        status: CoreStatus.stopped,
        themeId: 'cloud-white',
      );
      expect(
        find.text('核心未运行，打开首页开关后这里会实时显示日志'),
        findsOneWidget,
      );
      final text = tester.widget<Text>(
        find.text('核心未运行，打开首页开关后这里会实时显示日志'),
      );
      expect(text.style?.color, isNot(Colors.white));
    });
  });

  group('安卓桌面小组件同步逻辑（0.1.75）', () {
    test('状态派生：节点名、状态文案与可直启门槛', () {
      final ready = deriveAndroidWidgetState(
        status: CoreStatus.started,
        selectedNodeName: ' 美国01-A ',
        hasNodes: true,
        tunEnabled: true,
        forceUpdateRequired: false,
      );
      expect(ready.nodeName, '美国01-A');
      expect(ready.statusText, '运行中');
      expect(ready.running, isTrue);
      expect(ready.canStart, isTrue);

      for (final blocked in [
        deriveAndroidWidgetState(
          status: CoreStatus.stopped,
          selectedNodeName: null,
          hasNodes: false,
          tunEnabled: true,
          forceUpdateRequired: false,
        ),
        deriveAndroidWidgetState(
          status: CoreStatus.stopped,
          selectedNodeName: '美国01-A',
          hasNodes: true,
          tunEnabled: false,
          forceUpdateRequired: false,
        ),
        deriveAndroidWidgetState(
          status: CoreStatus.stopped,
          selectedNodeName: '美国01-A',
          hasNodes: true,
          tunEnabled: true,
          forceUpdateRequired: true,
        ),
      ]) {
        expect(blocked.canStart, isFalse);
        expect(blocked.statusText, '未连接');
      }
    });

    test('通道同步去重；不含状态时不覆盖原生运行状态', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('test/home_widget');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final service = AndroidWidgetService(channel: channel, isAndroid: true);
      final state = deriveAndroidWidgetState(
        status: CoreStatus.stopped,
        selectedNodeName: '美国01-A',
        hasNodes: true,
        tunEnabled: true,
        forceUpdateRequired: false,
      );
      await service.update(state, includeStatus: false);
      await service.update(state, includeStatus: false);
      expect(calls.length, 1);
      expect((calls.single.arguments as Map).containsKey('status'), isFalse);

      await service.update(state);
      expect(calls.length, 2);
      expect((calls.last.arguments as Map)['status'], 'stopped');
    });

    test('小组件自动开关请求：无回调先 pending，注册后立即消费', () {
      final service = AndroidWidgetService(isAndroid: false);
      var toggles = 0;
      service.requestToggle();
      service.setToggleCallback(() => toggles++);
      expect(toggles, 1);
      service.requestToggle();
      expect(toggles, 2);
    });
  });
}
