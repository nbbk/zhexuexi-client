// 切片 6：诊断包（不含令牌明文）与连接检测的回归测试。
import 'package:flutter_test/flutter_test.dart';
import 'package:zhexuexi_client/services/diagnostics_service.dart';

DiagnosticsReportInput _input({
  String? currentNodeName,
  String? coreLastError,
  String? nodesErrorMessage,
  String? speedTestError,
  DateTime? probeAt,
}) {
  return DiagnosticsReportInput(
    appVersion: '0.1.0',
    coreVersion: '1.14.4',
    coreStatusText: '已连接',
    modeLabel: '规则模式',
    hasBinding: true,
    nodeCount: 3,
    currentNodeName: currentNodeName ?? '日本-直连',
    currentLatencyMs: 123,
    lastSpeedTestAt: DateTime(2026, 11, 23, 1, 0, 0),
    lastUpdated: DateTime(2026, 11, 23, 0, 30, 0),
    tunEnabled: false,
    customRulesCount: 2,
    autoUpdateEnabled: true,
    coreLastError: coreLastError,
    nodesErrorMessage: nodesErrorMessage,
    speedTestError: speedTestError,
    probeAt: probeAt,
  );
}

void main() {
  group('诊断包内容', () {
    test('含版本号、状态、节点名、延迟、DNS 摘要与最近错误', () {
      final report = buildDiagnosticsReport(
        _input(coreLastError: '核心异常停止'),
      );
      expect(report, contains('客户端版本：0.1.0'));
      expect(report, contains('sing-box 核心版本：1.14.4'));
      expect(report, contains('核心状态：已连接'));
      expect(report, contains('分流模式：规则模式'));
      expect(report, contains('订阅：已绑定'));
      expect(report, contains('节点数：3'));
      expect(report, contains('当前节点：日本-直连'));
      expect(report, contains('当前节点延迟：123ms'));
      expect(report, contains('自定义规则：2 条'));
      expect(report, contains('DNS 防泄漏：已开启，不可关闭'));
      expect(report, contains('223.5.5.5'));
      expect(report, contains('8.8.8.8/dns-query'));
      expect(report, contains('最近错误：核心：核心异常停止'));
    });

    test('0.1.2：有值时报告含配置 route/dns 快照与实时连接 chain', () {
      final report = buildDiagnosticsReport(
        DiagnosticsReportInput(
          appVersion: '0.1.2',
          coreVersion: '1.14.4',
          coreStatusText: '已连接',
          modeLabel: '规则模式',
          hasBinding: true,
          nodeCount: 3,
          currentNodeName: '日本-直连',
          currentLatencyMs: 123,
          tunEnabled: true,
          customRulesCount: 0,
          autoUpdateEnabled: true,
          configSnapshot: '{"route":{"rules":[{"action":"sniff"}]}}',
          connectionChains: ['Proxy → 直连节点 → direct'],
        ),
      );
      expect(report, contains('当前配置 route/dns：'));
      expect(report, contains('sniff'));
      expect(report, contains('实时连接：Proxy → 直连节点 → direct'));
    });

    test('0.1.2：快照与 chain 为空时不出现对应行', () {
      final report = buildDiagnosticsReport(_input());
      expect(report, isNot(contains('当前配置 route/dns：')));
      expect(report, isNot(contains('实时连接：')));
    });

    test('0.1.51：测速失败原因进诊断包（有值才占行）', () {
      final report = buildDiagnosticsReport(
        _input(speedTestError: '核心重建后延迟接口无响应，请稍后重试'),
      );
      expect(report, contains('测速失败：核心重建后延迟接口无响应'));
      final clean = buildDiagnosticsReport(_input());
      expect(clean, isNot(contains('测速失败：')));
    });

    test('0.1.3：探活失败进诊断包（D 路修复 2）', () {
      // 探活失败不翻 CoreStatus.error、状态仍是“运行中”，不写
      // 这一行就看不出“运行中但流量不通”。
      final report = buildDiagnosticsReport(
        DiagnosticsReportInput(
          appVersion: '0.1.3',
          coreVersion: '1.14.4',
          coreStatusText: '已连接',
          modeLabel: '规则模式',
          hasBinding: true,
          nodeCount: 3,
          currentNodeName: '日本-直连',
          tunEnabled: true,
          customRulesCount: 0,
          autoUpdateEnabled: true,
          probeFailed: true,
          probeError: '真实流量不通：DNS 或路由可能有问题',
          probeAt: DateTime(2026, 11, 26, 20, 30, 0),
        ),
      );
      expect(
        report,
        contains('启动探活：失败（真实流量不通：DNS 或路由可能有问题'),
      );
      expect(report, contains('核心状态：已连接'));
      expect(report, contains('最近错误：无'));
    });

    test('0.1.3：探活通过时也写一行，不留“没测过”的歧义', () {
      // 探活真的跑过（probeAt 有时间）才印“通过”。
      final report = buildDiagnosticsReport(
        _input(probeAt: DateTime(2026, 11, 26, 20, 30, 0)),
      );
      expect(report, contains('启动探活：通过'));
    });

    test('0.1.4：一次也没探过（probeAt 为空）时印“未探活”，不印“通过”', () {
      // 0.1.3 诊断包的教训：核心停着时 probeFailed 默认 false，
      // 旧渲染印“启动探活：通过（最近结果：—）”，等于默认值谎言。
      final report = buildDiagnosticsReport(_input());
      expect(report, contains('启动探活：未探活'));
      expect(report, isNot(contains('启动探活：通过')));
    });

    test('没有错误时最近错误写“无”；空值显示“—”', () {
      final report = buildDiagnosticsReport(
        const DiagnosticsReportInput(
          appVersion: '0.1.0',
          coreVersion: '—',
          coreStatusText: '未连接',
          modeLabel: '直连模式',
          hasBinding: false,
          nodeCount: 0,
          tunEnabled: false,
          customRulesCount: 0,
          autoUpdateEnabled: false,
        ),
      );
      expect(report, contains('最近错误：无'));
      expect(report, contains('当前节点：未选择'));
      expect(report, contains('当前节点延迟：—'));
      expect(report, contains('订阅：未绑定'));
      expect(report, contains('订阅自动更新：关闭'));
    });

    test('再真的令牌、订阅链接与节点地址也不会出现在报告里', () {
      // 诊断包的输入结构里根本没有放令牌、链接与地址的地方；
      // 这个测试是护栏：以后谁往输入里加了这些字段还照原样输出，
      // 这里就会先炸。先验证当前报告确实不含这三类字符串。
      const token = '0123456789abcdef0123456789abcdef0123456789abcdef';
      const subUrl = 'https://example.com/x9f2/$token';
      const nodeAddress = '203.0.113.1';
      final report = buildDiagnosticsReport(_input());
      expect(report.contains(token), isFalse);
      expect(report.contains(subUrl), isFalse);
      expect(report.contains(nodeAddress), isFalse);
      expect(report.contains('x9f2'), isFalse);
      expect(report.contains('203.0.113'), isFalse);
      // 节点名本身可以出现（名字不是地址）。
      expect(report, contains('日本-直连'));
    });
  });

  group('连接检测', () {
    test('核心未启动时直接报未启动，不 ping Clash API', () async {
      var pingCalls = 0;
      final service = DiagnosticsService(
        clashApiPing: () async {
          pingCalls++;
          return true;
        },
      );
      final result = await service.checkConnectivity(coreRunning: false);
      expect(result.coreRunning, isFalse);
      expect(result.clashApiReachable, isFalse);
      expect(result.detail, contains('核心未启动'));
      expect(pingCalls, 0);
    });

    test('核心在跑且 Clash API 通时报连通；不通时报连不上', () async {
      final okService = DiagnosticsService(clashApiPing: () async => true);
      final ok = await okService.checkConnectivity(coreRunning: true);
      expect(ok.coreRunning, isTrue);
      expect(ok.clashApiReachable, isTrue);
      expect(ok.detail, contains('连通'));

      final badService = DiagnosticsService(clashApiPing: () async => false);
      final bad = await badService.checkConnectivity(coreRunning: true);
      expect(bad.coreRunning, isTrue);
      expect(bad.clashApiReachable, isFalse);
      expect(bad.detail, contains('连不上'));
    });
  });

  group('0.1.9：采样时序与核心日志尾巴', () {
    DiagnosticsReportInput inputWithTimeline({
      List<String>? timeline,
      DateTime? blackoutAt,
      List<String>? coreLogTail,
    }) => DiagnosticsReportInput(
      appVersion: '0.1.10',
      coreVersion: '1.14.4-patched',
      coreStatusText: '已连接',
      modeLabel: '规则模式',
      hasBinding: true,
      nodeCount: 3,
      currentNodeName: '美国01-hy2-443-A',
      tunEnabled: true,
      customRulesCount: 0,
      autoUpdateEnabled: true,
      probeAt: DateTime(2026, 11, 27, 10, 0, 0),
      timeline: timeline,
      blackoutAt: blackoutAt,
      coreLogTail: coreLogTail,
    );

    test('有采样时印行与黑断时刻；有日志尾巴时印行', () {
      final report = buildDiagnosticsReport(
        inputWithTimeline(
          timeline: [
            '+0s 直连DNS 通过 120ms | 代理DNS 通过 45ms | 连接 2条 | 美国01-hy2-443-A：2条 ↑1.0KB ↓2.7KB',
            '+20s 直连DNS 通过 130ms | 代理DNS 失败（DNS Rcode 2） | 连接 0条 | 无连接 ｜ 疑似黑断 10:00:20',
          ],
          blackoutAt: DateTime(2026, 11, 27, 10, 0, 20),
          coreLogTail: ['[Info] inbound connection to 203.0.113.1:443'],
        ),
      );
      expect(report, contains('采样时序（开开关后每 20 秒采一次）：'));
      expect(report, contains('直连DNS 通过 120ms'));
      expect(report, contains('代理DNS 失败（DNS Rcode 2）'));
      expect(report, contains('疑似黑断 10:00:20'));
      expect(report, contains('疑似黑断时刻：2026-11-27 10:00:20'));
      expect(report, contains('核心日志尾巴（最近 1 行）：'));
      expect(report, contains('inbound connection to [IP 已隐藏]'));
      expect(report, isNot(contains('203.0.113.1')));
    });

    test('无采样时印“无”，绝不编造；无日志行时如实写暂无', () {
      final report = buildDiagnosticsReport(inputWithTimeline());
      expect(report, contains('采样时序：无（核心未启动或尚未采样）'));
      expect(report, isNot(contains('疑似黑断')));
      expect(report, contains('核心日志：暂无日志行（核心未启动或尚未产生日志）'));
    });
  });
}
