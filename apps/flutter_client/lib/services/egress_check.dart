import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 出口自检（0.1.46，P2-5；0.1.47 改走核心）：同时请求一个 v4 与
/// 一个 v6 的查 IP 接口，分别显示两族出口或“无”。
///
/// 用 [api4.ipify.org] 与 [api6.ipify.org]（ipify 的 v4/v6 专属主机名，
/// 与调研报告里的建议一致）：api4 只解析 A、api6 只解析 AAAA——
/// 哪个通了就说明哪族出口真的通了。
///
/// 0.1.47 的口径（0.1.46 是错的，见下）：核心在跑时请求走本地
/// mixed 入站（`PROXY 127.0.0.1:<port>`），即走核心的已选出站，
/// 查到的是当前节点的出口 IP；核心没跑时才直连，查到的是本机直连
/// 网络的出口。结果按这个口径标（见 [EgressCheckResult.viaTunnel]）。
///
/// 0.1.46 的错误：用 Dart 原生 HttpClient 直发。安卓上 App 自身
/// 流量不走隧道（防环路，`addDisallowedApplication` 自家包名），
/// 所以自检量的是手机卡直连网络，不是节点——用户手机卡纯 v6
/// （NAT64）时直连 v4 直接失败（“IPv4 无”）、v6 显示手机卡自己
/// 的 240a 地址，卡片全程在误导人。0.1.47 起检测与“当前出口”卡片
/// 都走核心，验收标准是用户 2026-12-06 定的规则：选 v4 入站显示
/// 该入站的 v4 出口 IP，选 v6 入站显示该入站的 v6 出口 IP，v4-only
/// 节点（如 9929）的 v6 那路显示“无”。
class EgressCheckResult {
  const EgressCheckResult({
    required this.ipv4,
    required this.ipv6,
    required this.viaTunnel,
  });

  /// v4 出口 IP；没有 v4 出口时为 null（界面显示“无”）。
  final String? ipv4;

  /// v6 出口 IP；没有 v6 出口时为 null（界面显示“无”）。
  final String? ipv6;

  /// 本次检测是否经核心（mixed 入站 → 已选出站）。
  ///
  /// 核心在跑时为 true；核心没跑、直连检测时为 false。只在真正
  /// 经核心时才标“经隧道”——直连查到的 IP 绝不能标成节点出口。
  final bool viaTunnel;
}

/// 自检结果的共享状态（0.1.48）：首页“当前出口”卡片与节点弹窗
/// 都读它。`nodeKey` 是测出这份结果时选中节点的去重键
/// （null＝没选节点时直连测的）；切节点后旧结果不再复用，
/// 见 [egressResultValid]。
class EgressCheckState {
  const EgressCheckState({this.result, this.nodeKey, this.checking = false});

  /// 上次自检的结果；null＝还没测过。
  final EgressCheckResult? result;

  /// 测出 [result] 时选中节点的去重键。
  final String? nodeKey;

  /// 正在检测中。
  final bool checking;
}

/// 自检结果对当前选中节点是否有效：结果必须是当时选中节点测的。
/// 切节点后旧结果不复用——界面显示“还没检测”，而不是上一个节点的 IP。
bool egressResultValid(EgressCheckState state, String? currentNodeKey) =>
    state.result != null && state.nodeKey == currentNodeKey;

/// 出口自检的共享状态机（0.1.48）。
///
/// 之前结果只放在首页 State 里，节点弹窗读不到；现在放 provider：
/// 首页“检测”按钮写它，首页卡片与节点弹窗读它。检测本身还是
/// [EgressCheckService]，这里只管状态与“结果属于哪个节点”的标记。
class EgressCheckNotifier extends Notifier<EgressCheckState> {
  @override
  EgressCheckState build() => const EgressCheckState();

  /// 跑一次自检并把结果写进 state（带上当时选中节点的 [nodeKey]）。
  ///
  /// 检测中先清掉旧结果（不等它跑完，不让旧节点的 IP 继续摆着）；
  /// 跑完写新结果；异常（理论上到不了，service 内部已吞掉单路
  /// 失败）时只清检测中标记。重复调用直接返回，不并行跑两轮。
  /// [service] 只给测试注入 fake 用，平时不传。
  ///
  /// [selectedNodeTag]／[alignSelector]（0.1.51）：检测前把选择器
  /// 运行时选中同步回界面选中节点——自检走 mixed 入站，跟的是
  /// Proxy 选择器当前实际选中的出站；选择器可能与界面选中脱节
  /// （16:32 诊断包：界面选 9929-reality，选择器当前停在美国01-
  /// hy2-443-v6-A，自检就显示了美国01 的 v6；9929 本来没 v6，
  /// 正确结果是 v6 显示“无”）。选择器本就该跟随选中，对齐本身
  /// 不算改路由。对齐失败也不阻塞检测：fetch 会按实际走的出站
  /// 出结果。核心没跑时不同步（没有选择器可同步，直连检测）。
  Future<void> check({
    required bool coreRunning,
    required String? nodeKey,
    int mixedPort = 2080,
    ({String username, String password})? proxyCredentials,
    EgressCheckService? service,
    String? selectedNodeTag,
    Future<bool> Function(String tag)? alignSelector,
  }) async {
    if (state.checking) return;
    state = EgressCheckState(nodeKey: nodeKey, checking: true);
    try {
      if (coreRunning && selectedNodeTag != null && alignSelector != null) {
        try {
          await alignSelector(selectedNodeTag);
        } catch (_) {
          // 尽力对齐，不阻塞检测。
        }
      }
      final result = await (service ?? EgressCheckService()).check(
        coreRunning: coreRunning,
        mixedPort: mixedPort,
        proxyCredentials: proxyCredentials,
      );
      state = EgressCheckState(result: result, nodeKey: nodeKey);
    } catch (_) {
      state = EgressCheckState(nodeKey: nodeKey);
    }
  }
}

/// 全项目共用的出口自检状态（首页卡片、首页出口弹窗、节点弹窗）。
final egressCheckProvider =
    NotifierProvider<EgressCheckNotifier, EgressCheckState>(
  EgressCheckNotifier.new,
);

/// 出口自检服务（可注入 fake HttpClient 做测试）。
class EgressCheckService {
  EgressCheckService({HttpClient Function()? httpClientFactory})
      : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final HttpClient Function() _httpClientFactory;

  static const Duration _timeout = Duration(seconds: 5);

  static const String ipv4Url = 'https://api4.ipify.org';
  static const String ipv6Url = 'https://api6.ipify.org';

  /// 两路并行查（各 5 秒超时）：一路超时/失败不拖另一路——
  /// 只有 v4 的节点上 v6 那路必然失败，不能让它把 v4 结果也拖没。
  ///
  /// [coreRunning] 为 true 时两路都走本地 mixed 入站（端口
  /// [mixedPort]，默认 2080——调用方应传局域网代理设置的实际端口，
  /// 不要硬编码；启动探活 `_probeRealTraffic` 硬编码 2080 是旧
  /// 毛病，别学它）；局域网代理鉴权开着时传 [proxyCredentials]
  /// （mixed 入站要鉴权，不给就 407）。[coreRunning] 为 false 时
  /// 直连检测，[viaTunnel] 为 false。
  ///
  /// 核心在跑但代理那路失败时不回落直连：回落会把手机卡直连的 IP
  /// 摆上“当前出口”，哪怕标了“直连”也容易被误读成节点出口；失败
  /// 的那族直接显示“无”，才是节点的真实状态。
  Future<EgressCheckResult> check({
    required bool coreRunning,
    int mixedPort = 2080,
    ({String username, String password})? proxyCredentials,
  }) async {
    final results = await Future.wait([
      _fetch(
        ipv4Url,
        coreRunning: coreRunning,
        mixedPort: mixedPort,
        proxyCredentials: proxyCredentials,
      ),
      _fetch(
        ipv6Url,
        coreRunning: coreRunning,
        mixedPort: mixedPort,
        proxyCredentials: proxyCredentials,
      ),
    ]);
    return EgressCheckResult(
      ipv4: results[0],
      ipv6: results[1],
      viaTunnel: coreRunning,
    );
  }

  Future<String?> _fetch(
    String url, {
    required bool coreRunning,
    required int mixedPort,
    required ({String username, String password})? proxyCredentials,
  }) async {
    final client = _httpClientFactory();
    try {
      if (coreRunning) {
        // 经核心：本地 mixed 入站是配置里一直有的入站
        // （127.0.0.1:<port>），请求走它即走已选出站；局域网代理
        // 鉴权开着时 mixed 入站要鉴权（见 `UpdateHttp.createProxyDio`
        // 同款写法），不给就 407。
        client.findProxy = (_) => 'PROXY 127.0.0.1:$mixedPort';
        final creds = proxyCredentials;
        if (creds != null) {
          client.authenticateProxy = (host, port, scheme, realm) async {
            client.addProxyCredentials(
              host,
              port,
              realm ?? '',
              HttpClientBasicCredentials(creds.username, creds.password),
            );
            return true;
          };
        }
      }
      final request = await client.getUrl(Uri.parse(url)).timeout(_timeout);
      final response = await request.close().timeout(_timeout);
      if (response.statusCode != HttpStatus.ok) return null;
      final body =
          await response.transform(utf8.decoder).join().timeout(_timeout);
      final ip = body.trim();
      return ip.isEmpty ? null : ip;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
