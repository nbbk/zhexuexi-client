import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../l10n/l10n.dart';

/// 一帧实时流量：`up` / `down` 是字节/秒（Clash API `/traffic` 的口径）。
class TrafficSample {
  const TrafficSample({required this.up, required this.down});

  final int up;
  final int down;

  @override
  String toString() => 'TrafficSample(up=$up, down=$down)';
}

/// urltest 组扫测的一条成员历史（0.1.53 方案 A）：`GET /proxies` 里
/// 每个出站的 `history` 最新一条——核心后台每 5 分钟扫测一次写下的
/// 延迟与测量时间，批量测速复用它，省掉对每个节点现做冷拨测。
class GroupHistoryEntry {
  const GroupHistoryEntry({required this.delayMs, required this.measuredAt});

  /// 组扫测量的延迟（毫秒）。
  final int delayMs;

  /// 这条成绩是什么时候测的（核心写下的时间戳）。
  final DateTime measuredAt;
}

/// 切换 selector 出站失败的原因（不要一律报“核心没有响应”：
/// 连不上与名字不在组里是两回事，界面提示要分清）。
enum ProxySelectFailure {
  /// 连不上 Clash API（核心没起、端口没监听、请求超时）。
  apiUnreachable,

  /// 组里没有这个出站（sing-box 回 400/404，如成组节点用了自身 tag）。
  notInGroup,

  /// 其他非 2xx（状态码见 [ProxySelectResult.statusCode]）。
  rejected,
}

/// 一次切换的结果。
class ProxySelectResult {
  const ProxySelectResult({required this.ok, this.failure, this.statusCode});

  /// 是否切过去了。
  final bool ok;

  /// 失败原因；成功时为 null。
  final ProxySelectFailure? failure;

  /// Clash API 回的状态码；连不上时为 null。
  final int? statusCode;
}

/// 一条实时连接的完整条目（`GET /connections` 的原始字段）。
///
/// `chains` 是路由追踪的出站链（叶子出站在首位，如
/// `['测试机-hy2-443-A', '测试机', 'Proxy']`）；`upload` /
/// `download` 是该连接累计的上下行字节（不是速率）。
class ConnectionEntry {
  const ConnectionEntry({
    required this.chains,
    required this.upload,
    required this.download,
    // 0.1.10 TUN 证据：`GET /connections` 原始条目 `metadata`
    // 里的 `network`（tcp/udp）与 `type`（入站类型，如 tun /
    // mixed）。不填时为 null（旧调用点与无 metadata 的条目），
    // 采样器把 null 当“未知”——不算 TUN、也不算 TCP/UDP。
    this.network,
    this.inboundType,
    this.destinationPort,
    this.destinationIpVersion,
    this.destinationIsPrivate,
    this.hasHost = false,
    this.ruleKind,
  });

  /// 出站链（叶子在前）；空链的条目由 [ClashApiClient.getConnectionEntries]
  /// 直接丢掉，不进采样聚合。
  final List<String> chains;

  /// 该连接累计上行字节。
  final int upload;

  /// 该连接累计下行字节。
  final int download;

  /// 网络类型（`metadata.network`：tcp / udp；无 metadata 时 null）。
  final String? network;

  /// 入站类型（`metadata.type` 的首段：上游写成 `"<type>/<tag>"`，
  /// 如 "tun/tun-in"，解析时已取首段归一化为 "tun" / "mixed" 等；
  /// 无 metadata 时 null）。
  final String? inboundType;

  /// 目的端口（0.1.102 诊断聚合用；只保留端口，不保留目的 IP）。
  final int? destinationPort;

  /// 目的 IP 版本：4、6 或未知 null（不保留目的 IP 本身）。
  final int? destinationIpVersion;

  /// 目的地址是否为私网/回环/链路本地/CGNAT；未知时 null。
  final bool? destinationIsPrivate;

  /// 核心是否已识别出域名（只保留布尔值，不保留域名本身）。
  final bool hasHost;

  /// 命中规则的粗分类（final/geosite-cn/geoip-cn/private/domain/
  /// dns/ipv6-reject/other），不保留规则原文，避免带出自定义域名。
  final String? ruleKind;
}

bool _isPrivateAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal) return true;
  final raw = address.rawAddress;
  if (address.type == InternetAddressType.IPv4 && raw.length == 4) {
    return raw[0] == 10 ||
        (raw[0] == 172 && raw[1] >= 16 && raw[1] <= 31) ||
        (raw[0] == 192 && raw[1] == 168) ||
        (raw[0] == 100 && raw[1] >= 64 && raw[1] <= 127) ||
        raw[0] == 0;
  }
  if (address.type == InternetAddressType.IPv6 && raw.length == 16) {
    return (raw[0] & 0xfe) == 0xfc;
  }
  return false;
}

String? _classifyRule(String? rule) {
  if (rule == null || rule.trim().isEmpty) return null;
  final value = rule.toLowerCase();
  if (value == 'final') return 'final';
  if (value.contains('geosite-cn')) return 'geosite-cn';
  if (value.contains('geoip-cn')) return 'geoip-cn';
  if (value.contains('hijack-dns') || value.contains('protocol=dns')) {
    return 'dns';
  }
  if (value.contains('ip_version=6') && value.contains('reject')) {
    return 'ipv6-reject';
  }
  if (value.contains('ip_is_private')) return 'private';
  if (value.contains('domain')) return 'domain';
  return 'other';
}

/// 一次 DNS 探针的结果（Clash API `GET /dns/query`）。
class DnsQueryResult {
  const DnsQueryResult({required this.ok, this.latencyMs, this.error});

  /// 是否查到（HTTP 200 且 DNS Rcode 为 0）。
  final bool ok;

  /// 往返耗时（毫秒）；失败时为 null。
  final int? latencyMs;

  /// 失败原因（人话，采样行直接用）；成功时为 null。
  final String? error;
}

enum ProxyDelayFailure {
  /// 连不上 Clash API（核心没起、端口没监听、连接被拒/重置）：
  /// 接口已死。
  apiUnreachable,

  /// Dart 侧等响应超时（0.1.51）：接口接了请求，但在预算＋5 秒
  /// 内没回——接口活着但没回音，不是接口已死；诊断里一眼分得清。
  apiTimeout,

  /// 往返里其他异常（0.1.51）：HttpException、响应体不是 JSON
  /// 等——接口有响应但不正常，也不是拨号失败。
  apiError,

  /// 404：核心里没有这个出站。
  notFound,

  /// 408/504：规定时间内没测出延迟。
  timeout,

  /// 503/其他：出站存在但拨号或请求失败。
  failed,
}

/// 一次测速的结果。
class ProxyDelayResult {
  const ProxyDelayResult({this.delay, this.failure});

  /// 测到的延迟（毫秒）；测不到时为 null。
  final int? delay;

  /// 失败原因；测到时为 null。
  final ProxyDelayFailure? failure;

  /// 是否测到了延迟。
  bool get ok => delay != null;
}

///
/// 只读 `/traffic`（流式，每秒推一帧）；测速与选出站在切片 4。
/// 实现按阶段 0 的验证脚本 `docs/validation/stage0/clash_client.dart`：
/// `/traffic` 是流式接口、永不关闭，只能逐行读，不能等流结束；
/// 核心没启动时 127.0.0.1:9090 连不上，流直接以错误结束，调用方
/// 把速率显示回“—”即可。
/// 注意：这是**本机核心**的实时速率，不是面板 userinfo 的用量——
/// 两者口径不同，对不上时以面板为准（见客户端方案 §7）。
class ClashApiClient {
  ClashApiClient({
    this._baseUrl = 'http://127.0.0.1:9090',
    HttpClient Function()? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final String _baseUrl;
  final HttpClient Function() _httpClientFactory;

  /// 实时流量流：每秒一帧，核心停止或连接断开时流结束（可能带错误）。
  /// 坏行（空行、非法 JSON、缺字段）直接跳过，不中断流。
  Stream<TrafficSample> trafficStream() async* {
    final client = _httpClientFactory();
    try {
      final request = await client.getUrl(Uri.parse('$_baseUrl/traffic'));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          trf('Clash API /traffic 返回 {0}', [response.statusCode]),
        );
      }
      await for (final line
          in response.transform(utf8.decoder).transform(const LineSplitter())) {
        final sample = _parseLine(line);
        if (sample != null) yield sample;
      }
    } finally {
      client.close();
    }
  }

  /// 单个出站的延迟（毫秒）；测不到返回 null（调用方当“测速失败”标灰，
  /// 不抛异常——一键测速要的是一张完整的表，不是第一个失败就炸掉）。
  /// 要失败原因时用 [proxyDelayDetailed]。
  ///
  /// 走 Clash API `GET /proxies/{name}/delay?url=...&timeout=...`。
  /// 两个实测出来的坑（真 sing-box 1.14.4 验过，不要按直觉改回）：
  /// - 测速地址必须是 **https**：sing-box 1.14.4 的 delay 处理里
  ///   `http://` 开头的 url 会被直接清空（见上游
  ///   experimental/clashapi/proxies.go `getProxyDelay`），http 测速
  ///   永远 503；所以这里固定用 https://www.gstatic.com/generate_204，
  ///   与配置里 urltest 组的 http 地址不是同一个（组里用 http 没问题，
  ///   只有 delay 接口有这个限制）；
  /// - 超时是毫秒整数，sing-box 按 16 位解析，超过 32767 会 400，
  ///   调用方不要传更大的 timeout。
  /// 200 且 `delay` 为非负整数时返回延迟；404（没有这个出站）、408
  /// （超时）、503（测速失败）与任何网络异常都返回 null。
  ///
  /// v4 测速主地址（0.1.29 起）：Google 的 `generate_204`（204 空响应，
  /// 全球 CDN、快且稳）。备用池 [speedTestUrls] 的第一位——测速时先
  /// 试它，通了就一次过，不多花一毫秒。
  static const String speedTestUrl = 'https://www.gstatic.com/generate_204';

  /// v4 测速备用池（0.1.47）：按顺序试，哪个通就用哪个。
  ///
  /// 单个地址一死就全灭（v6 的 `ipv6.gstatic.com` 就是这么死的），
  /// 所以 v4 也改成池子，与 v6 池同一套机制（见 [proxyDelayPool]）。
  /// 测速只量延迟、不需要 v4 专属地址，池子只要可靠、快——四个都
  /// 是 2026-12-06 在美国01 上实测过的（curl，0.02–0.05 秒）：
  /// 1. `www.gstatic.com/generate_204`（主用，现行地址，204，0.024s）
  /// 2. `api4.ipify.org`（独立服务商，200，0.052s）
  /// 3. `www.google.com/generate_204`（Google 另一主机名，204，0.024s）
  /// 4. `connectivitycheck.gstatic.com/generate_204`（Android 连通性
  ///    检查同款地址，204，0.023s）
  static const List<String> speedTestUrls = [
    speedTestUrl,
    'https://api4.ipify.org',
    'https://www.google.com/generate_204',
    'https://connectivitycheck.gstatic.com/generate_204',
  ];

  /// 出口 v6 探测主地址（0.1.46，P1-4；0.1.47 进池子）：
  /// `https://api6.ipify.org`——只解析 AAAA、不解析 A 的 v6 专属
  /// 主机名，所以这次拨测只走 IPv6——通了（delay 接口 2xx）说明
  /// 该节点出口有 v6，不通（503 拨号失败）说明没有。必须是 https
  /// （与 [speedTestUrl] 同一限制）。备用池 [ipv6SpeedTestUrls]
  /// 的第一位。
  ///
  /// 0.1.46 用的 `ipv6.gstatic.com` 已死：2026-12-06 实测从
  /// 美国01 直接问 8.8.8.8，A 与 AAAA 均为 0 条记录
  /// （www.gstatic.com 正常 8 条），沙箱与美国01 系统 DNS 同样
  /// 解析失败——v6 探测对所有节点必失败，测过的 v6 节点全被误标
  /// 无 v6 出口。`api6.ipify.org` 同日验过：AAAA 1 条、A 0 条；
  /// v4 对照是 `api4.ipify.org`（AAAA 0 条、A 3 条，首页自检用）。
  static const String ipv6SpeedTestUrl = 'https://api6.ipify.org';

  /// 出口 v6 探测备用池（0.1.47）：按顺序试，哪个通就用哪个。
  ///
  /// 五个地址都是 2026-12-06 在美国01 上 `curl -6` 实测通的
  /// （见 [NodesNotifier._probeIPv6Egress] 与改动记录）：
  /// 1. `api6.ipify.org`（主用，标准查 IP 服务，200，0.18s）
  /// 2. `ipv6.google.com/generate_204`（最快，204，0.03s）
  /// 3. `ipv6.icanhazip.com`（200，0.03s）
  /// 4. `v6.ident.me`（200，0.37s）
  /// 5. `ipv6.google.com/`（与第 2 条同主机，200，0.10s，末位兜底；
  ///    同主机意味着第 2 条挂时它大概率也挂，放最后只防“端点没了
  ///    但主机还在”的情况）
  /// 全部五个都是纯 v6（只有 AAAA、没有 A 记录，2026-12-06 问
  /// 8.8.8.8 核过），拨测只走 IPv6。
  static const List<String> ipv6SpeedTestUrls = [
    ipv6SpeedTestUrl,
    'https://ipv6.google.com/generate_204',
    'https://ipv6.icanhazip.com',
    'https://v6.ident.me',
    'https://ipv6.google.com/',
  ];

  /// 活检（0.1.50）：核心控制接口通不通。GET /version，200 即通，
  /// 其余状态码、超时、连接失败都算不通；只返回 bool，不抛错。
  /// 调用方（测速批、[SpeedTestCore]）拿它在发 delay 调用前先
  /// 确认接口还活着，避免把死的接口当成“核心没有响应”逐个标节点。
  Future<bool> ping({Duration timeout = const Duration(seconds: 2)}) async {
    final client = _httpClientFactory();
    try {
      final request = await client
          .getUrl(Uri.parse('$_baseUrl/version'))
          .timeout(timeout);
      final response = await request.close().timeout(timeout);
      // body 不用读：状态码就是结论；读不读都不影响连接复用（短连接）。
      await response.drain<void>();
      return response.statusCode == HttpStatus.ok;
    } on Object {
      return false;
    } finally {
      client.close();
    }
  }

  /// 备用池拨测（0.1.47）：按顺序试 [urls]，第一个测出延迟就返回，
  /// 不再试后面的；某个地址 503/超时就试下一个。
  ///
  /// [timeout] 是第 2 次起单个地址的超时（3 秒——死地址不等它拖满；
  /// 原来单地址是 10 秒，池子串起来最坏几十秒太慢）。[firstTimeout]
  /// 是第 1 次的超时（0.1.52：5 秒——批量里每个节点的第一次拨号
  /// 都是冷的，DNS＋握手现做，3 秒偏紧，3–5 秒的拨号直接超时成
  /// “超时不可达”；第 1 次多给 2 秒，后面几次保持 3 秒）。
  /// 首选地址通了就一次过，不多花一毫秒；只有失败才试下一个。
  ///
  /// [maxAttempts]（0.1.103）是最多试几个地址：null＝整个池子都试
  /// （单点测速与 v6 探测）；批量测速传 2（主地址＋一个独立服务商
  /// 备用），不通节点最坏 5＋3 秒就判定，不再逐个烧满整个池子。
  /// 超出池子长度按池子长度算，小于 1 按 1 算。
  ///
  /// 返回第一个成功的结果；全部失败时返回最后一次的结果，并把
  /// [allFailed] 置 true 当且仅当试过的每一次都是 503（拨号失败）——
  /// v6 池靠它区分“节点真的没 v6”（全 503）与“说不清”（混着超时/
  /// 不可达，不写缓存）；v6 池不传 [maxAttempts]，全池语义不变。
  /// 404（没有这个出站）与核心接口层失败
  /// （apiUnreachable／apiTimeout／apiError，0.1.51）不是
  /// 单个地址的问题，重试别的地址也没用，直接返回，不多试。
  Future<({ProxyDelayResult result, bool allFailed, int attempts})>
  proxyDelayPool(
    String proxyName,
    List<String> urls, {
    Duration timeout = const Duration(seconds: 3),
    Duration firstTimeout = const Duration(seconds: 5),
    int? maxAttempts,
  }) async {
    var limit = urls.length;
    if (maxAttempts != null && maxAttempts < limit) {
      limit = maxAttempts < 1 ? 1 : maxAttempts;
    }
    var allFailed = true;
    var attempts = 0;
    ProxyDelayResult? last;
    for (var i = 0; i < limit; i++) {
      attempts++;
      final r = await proxyDelayDetailed(
        proxyName,
        url: urls[i],
        timeout: i == 0 ? firstTimeout : timeout,
      );
      if (r.ok) {
        return (result: r, allFailed: false, attempts: attempts);
      }
      last = r;
      if (r.failure == ProxyDelayFailure.notFound ||
          r.failure == ProxyDelayFailure.apiUnreachable ||
          r.failure == ProxyDelayFailure.apiTimeout ||
          r.failure == ProxyDelayFailure.apiError) {
        // 出站不存在 / 核心接口层失败：换地址也没用，直接回，不多试；
        // 这不是“拨号失败”，不算进 allFailed。
        return (result: r, allFailed: false, attempts: attempts);
      }
      if (r.failure != ProxyDelayFailure.failed) {
        // 超时：说不清，记下来，试下一个。
        allFailed = false;
      }
      // 503（拨号失败）：这个地址说没 v6 / 不通，试下一个确认——
      // 单个地址死过，不能凭它一个就判死刑。
    }
    return (result: last!, allFailed: allFailed, attempts: attempts);
  }

  /// 整表读 history 的单段超时（0.1.103）：建连／等响应／读体三段
  /// 各 3 秒（原各 10 秒）。这是本机控制接口，正常毫秒级回；3 秒
  /// 回不来基本等于接口挂了，按读不到处理、全部现拨，不在开批前
  /// 干等最坏 30 秒。
  static const Duration proxiesHistoryTimeout = Duration(seconds: 3);

  /// 一次读回全部出站的 urltest 历史（0.1.53 方案 A）：`GET /proxies`。
  ///
  /// 返回 tag → 该出站 history 最新一条（延迟＋测量时间）；读不到／
  /// 非 200／结构不对时返回 null——调用方当“没有组扫测结果”处理，
  /// 全部走补拨（即今天的行为，不更差），不炸。
  /// 上游 sing-box 1.14.4：每个出站的 `history` 是 0–1 条的数组
  /// （`experimental/clashapi/proxies.go` 的 `proxyInfo`：有记录时
  /// 放最新一条，没有时放空数组）；条目是 `{"time": RFC3339,
  /// "delay": ms}`。`delay` 为 0 是 sing-box 的错误信号（与
  /// /delay 的 error 口径一致），当无记录；时间戳解析失败的条目
  /// 也丢掉——没有时间戳就没法判断新不新鲜。
  Future<Map<String, GroupHistoryEntry>?> getProxiesHistory() async {
    final client = _httpClientFactory();
    try {
      final uri = Uri.parse('$_baseUrl/proxies');
      final request = await client.getUrl(uri).timeout(proxiesHistoryTimeout);
      final response = await request.close().timeout(proxiesHistoryTimeout);
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(proxiesHistoryTimeout);
      if (response.statusCode != HttpStatus.ok) return null;
      final parsed = jsonDecode(body);
      if (parsed is! Map<String, dynamic>) return null;
      final proxies = parsed['proxies'];
      if (proxies is! Map<String, dynamic>) return null;
      final out = <String, GroupHistoryEntry>{};
      for (final entry in proxies.entries) {
        final value = entry.value;
        if (value is! Map<String, dynamic>) continue;
        final history = value['history'];
        if (history is! List || history.isEmpty) continue;
        // 上游只放最新一条；取 last 兜底。
        final latest = history.last;
        if (latest is! Map<String, dynamic>) continue;
        final delay = latest['delay'];
        if (delay is! num || delay <= 0) continue;
        final measuredAt = _parseHistoryTime(latest['time']);
        if (measuredAt == null) continue;
        out[entry.key] = GroupHistoryEntry(
          delayMs: delay.toInt(),
          measuredAt: measuredAt,
        );
      }
      return out;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// 组扫测 history 条目的时间戳：上游写 RFC3339 字符串；数字兜底
  /// （>1e12 当毫秒时间戳，否则当秒时间戳）。解析失败回 null。
  static DateTime? _parseHistoryTime(Object? value) {
    if (value is String) return DateTime.tryParse(value);
    if (value is num) {
      final ms = value > 1000000000000 ? value.toInt() : (value * 1000).toInt();
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
    }
    return null;
  }

  Future<int?> proxyDelay(
    String proxyName, {
    Duration timeout = const Duration(seconds: 5),
    String url = speedTestUrl,
  }) async {
    final result = await proxyDelayDetailed(
      proxyName,
      timeout: timeout,
      url: url,
    );
    return result.delay;
  }

  /// [proxyDelay] 的带原因版：测不到时 [ProxyDelayResult.failure]
  /// 说明是哪种失败（404 没有这个出站、408/504 超时、503 拨号失败、
  /// 连不上是核心没有响应、Dart 侧等响应超时是核心响应超时、其他
  /// 往返异常是核心接口异常），调用方据此写失败原因。
  ///
  /// Dart 侧的 getUrl / 等响应超时必须是拨测预算＋5 秒，大于服务端
  /// 预算：服务端预算一到就回 408/504，Dart 必须等到那个响应；
  /// Dart 先超时会误报成 apiUnreachable（2026-11-26 启动拨测
  /// 预算放到 10 秒后这里跟着变成 15 秒，节点页手动测速仍是 5 秒
  /// 预算、这里仍是 10 秒，各走各的预算）。0.1.51：读响应体也加
  /// 同一个超时——服务端只发响应头不发体时，`join()` 不能无限等，
  /// 超时同样记 apiTimeout，不让就绪门被一个半截响应挂住。
  Future<ProxyDelayResult> proxyDelayDetailed(
    String proxyName, {
    Duration timeout = const Duration(seconds: 5),
    String url = speedTestUrl,
  }) async {
    final client = _httpClientFactory();
    try {
      final uri = Uri.parse(
        '$_baseUrl/proxies/${Uri.encodeComponent(proxyName)}/delay'
        '?url=${Uri.encodeQueryComponent(url)}'
        '&timeout=${timeout.inMilliseconds}',
      );
      final httpTimeout = timeout + const Duration(seconds: 5);
      final request = await client.getUrl(uri).timeout(httpTimeout);
      final response = await request.close().timeout(httpTimeout);
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(httpTimeout);
      if (response.statusCode == HttpStatus.notFound) {
        return const ProxyDelayResult(failure: ProxyDelayFailure.notFound);
      }
      if (response.statusCode == HttpStatus.requestTimeout ||
          response.statusCode == HttpStatus.gatewayTimeout) {
        return const ProxyDelayResult(failure: ProxyDelayFailure.timeout);
      }
      if (response.statusCode != HttpStatus.ok) {
        return const ProxyDelayResult(failure: ProxyDelayFailure.failed);
      }
      final parsed = jsonDecode(body);
      if (parsed is! Map<String, dynamic>) {
        return const ProxyDelayResult(failure: ProxyDelayFailure.failed);
      }
      final delay = parsed['delay'];
      // delay 为 0 不是“0 毫秒”，是 sing-box 的错误信号（上游
      // delay==0 时直接回 503，这里只是兜底）；负数同理。
      if (delay is! num || delay <= 0) {
        return const ProxyDelayResult(failure: ProxyDelayFailure.failed);
      }
      return ProxyDelayResult(delay: delay.toInt());
    } on SocketException {
      // 连不上：端口没监听、连接被拒/重置——接口已死。
      return const ProxyDelayResult(failure: ProxyDelayFailure.apiUnreachable);
    } on TimeoutException {
      // Dart 侧超时：接口接了请求但在预算内没回——接口活着但没回音。
      return const ProxyDelayResult(failure: ProxyDelayFailure.apiTimeout);
    } on Object {
      // 其他往返异常（HttpException、响应体不是 JSON 等）：
      // 接口有响应但不正常，不是拨号失败。
      return const ProxyDelayResult(failure: ProxyDelayFailure.apiError);
    } finally {
      client.close();
    }
  }

  /// 把 selector 组 [groupName] 的当前出站切到 [proxyName]。
  ///
  /// 走 Clash API `PUT /proxies/{group}`，body `{"name": ...}`；
  /// 204（sing-box 1.14.4 实测）或 200 返回 true，其余状态码与
  /// 网络异常返回 false。切换只改运行时选择，不改磁盘配置——
  /// 要落盘见 [CoreService.updateSelectorDefault]。
  /// 要失败原因时用 [selectProxyDetailed]。
  Future<bool> selectProxy(String groupName, String proxyName) async {
    final result = await selectProxyDetailed(groupName, proxyName);
    return result.ok;
  }

  /// [selectProxy] 的带原因版：失败时区分“核心没有响应”
  /// （[ProxySelectFailure.apiUnreachable]，连不上）与“节点不在
  /// 运行配置里”（[ProxySelectFailure.notInGroup]，sing-box 回
  /// 400/404），不要一律报“核心没有响应”。
  Future<ProxySelectResult> selectProxyDetailed(
    String groupName,
    String proxyName,
  ) async {
    final client = _httpClientFactory();
    try {
      final uri = Uri.parse(
        '$_baseUrl/proxies/${Uri.encodeComponent(groupName)}',
      );
      final request = await client
          .putUrl(uri)
          .timeout(const Duration(seconds: 10));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode({'name': proxyName}));
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      await response.drain<void>();
      final statusCode = response.statusCode;
      if (statusCode == HttpStatus.noContent || statusCode == HttpStatus.ok) {
        return ProxySelectResult(ok: true, statusCode: statusCode);
      }
      if (statusCode == HttpStatus.badRequest ||
          statusCode == HttpStatus.notFound) {
        return ProxySelectResult(
          ok: false,
          failure: ProxySelectFailure.notInGroup,
          statusCode: statusCode,
        );
      }
      return ProxySelectResult(
        ok: false,
        failure: ProxySelectFailure.rejected,
        statusCode: statusCode,
      );
    } catch (_) {
      return const ProxySelectResult(
        ok: false,
        failure: ProxySelectFailure.apiUnreachable,
      );
    } finally {
      client.close();
    }
  }

  /// 实时连接的完整条目（`GET /connections`，2026-11-27 0.1.9
  /// 采样时序）：每条含 chain、累计上下行字节；核心没跑、接口不通或
  /// 回包解析失败时返回空列表，不抛异常。空 chain 的条目直接丢掉。
  /// 0.1.10：同时解析 `metadata.network`（tcp/udp）与
  /// `metadata.type`（入站类型 tun/mixed，供采样器分 TUN 流与
  /// mixed 探针流）；没有 metadata 时两字段为 null，不丢条目。
  /// 0.1.11：`metadata.type` 实为 `"<type>/<tag>"`（如 "tun/tun-in"），
  /// 解析时取 `/` 前首段归一化为裸类型，否则采样器 `== 'tun'` 全跳过。
  Future<List<ConnectionEntry>> getConnectionEntries() async {
    final client = _httpClientFactory();
    try {
      final uri = Uri.parse('$_baseUrl/connections');
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) return const [];
      final parsed = jsonDecode(body);
      if (parsed is! Map<String, dynamic>) return const [];
      final connections = parsed['connections'];
      if (connections is! List) return const [];
      final entries = <ConnectionEntry>[];
      for (final entry in connections) {
        if (entry is! Map<String, dynamic>) continue;
        final chain = entry['chains'];
        if (chain is! List || chain.isEmpty) continue;
        final metadata = entry['metadata'];
        final network = metadata is Map<String, dynamic>
            ? metadata['network']?.toString()
            : null;
        // 0.1.11：上游 `type` 是 `"<inboundType>/<tag>"`（tag 非空时，
        // 如 TUN 入站 "tun/tun-in"），不是裸类型；取 `/` 前首段归一化
        // 为裸入站类型（"tun"/"mixed"），采样器 `== 'tun'` 才能命中。
        // 无 `/` 的裸值不变；空串当无 metadata。
        final rawType = metadata is Map<String, dynamic>
            ? metadata['type']?.toString()
            : null;
        final inboundType = rawType == null || rawType.isEmpty
            ? null
            : rawType.split('/').first;
        final metadataMap = metadata is Map<String, dynamic>
            ? metadata
            : const <String, dynamic>{};
        final destinationIp = InternetAddress.tryParse(
          metadataMap['destinationIP']?.toString() ?? '',
        );
        entries.add(
          ConnectionEntry(
            chains: chain.map((e) => e.toString()).toList(),
            upload: (entry['upload'] as num?)?.toInt() ?? 0,
            download: (entry['download'] as num?)?.toInt() ?? 0,
            network: network,
            inboundType: inboundType,
            destinationPort: int.tryParse(
              metadataMap['destinationPort']?.toString() ?? '',
            ),
            destinationIpVersion: destinationIp == null
                ? null
                : destinationIp.type == InternetAddressType.IPv6
                ? 6
                : 4,
            destinationIsPrivate: destinationIp == null
                ? null
                : _isPrivateAddress(destinationIp),
            hasHost:
                (metadataMap['host']?.toString().trim().isNotEmpty ?? false),
            ruleKind: _classifyRule(entry['rule']?.toString()),
          ),
        );
      }
      return entries;
    } catch (_) {
      return const [];
    } finally {
      client.close();
    }
  }

  /// 关闭全部现有连接（0.1.89，托盘/状态栏菜单）：
  /// `DELETE /connections`（sing-box Clash API 支持）。
  /// 成功回 true；核心没跑/接口不通回 false，不抛异常。
  Future<bool> closeAllConnections() async {
    final client = _httpClientFactory();
    try {
      final request = await client
          .deleteUrl(Uri.parse('$_baseUrl/connections'))
          .timeout(const Duration(seconds: 5));
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      await response.drain<void>();
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  /// DNS 探针（2026-11-27 0.1.9 采样时序）：`GET /dns/query?name=…&type=A`，
  /// 走核心的 DNS 规则选服务器（不经过 Dart 侧 DNS）。
  ///
  /// Dart 侧超时 15 秒，大于服务端 `DNSTimeout = 10s`
  ///（`constant/timeout.go:11`）：服务端预算一到先回 500，Dart 必须
  /// 等到那个响应；Dart 先超时会把“服务端已判失败”误报成“连不上”。
  /// 成功只认 HTTP 200 且回包 `Status`（DNS Rcode）为 0；其余一律
  /// 失败（原因写进 [DnsQueryResult.error]），不抛异常。
  Future<DnsQueryResult> queryDns(String name, {String type = 'A'}) async {
    final stopwatch = Stopwatch()..start();
    final client = _httpClientFactory();
    try {
      final uri = Uri.parse(
        '$_baseUrl/dns/query?name=${Uri.encodeQueryComponent(name)}'
        '&type=${Uri.encodeQueryComponent(type)}',
      );
      const timeout = Duration(seconds: 15);
      final request = await client.getUrl(uri).timeout(timeout);
      final response = await request.close().timeout(timeout);
      final body = await response.transform(utf8.decoder).join();
      stopwatch.stop();
      if (response.statusCode != HttpStatus.ok) {
        return DnsQueryResult(ok: false, error: 'HTTP ${response.statusCode}');
      }
      final parsed = jsonDecode(body);
      if (parsed is! Map<String, dynamic>) {
        return DnsQueryResult(ok: false, error: tr('回包不是 JSON'));
      }
      final status = parsed['Status'];
      if (status is num && status != 0) {
        return DnsQueryResult(ok: false, error: 'DNS Rcode $status');
      }
      if (status is! num) {
        return DnsQueryResult(ok: false, error: tr('回包无 Status 字段'));
      }
      return DnsQueryResult(ok: true, latencyMs: stopwatch.elapsedMilliseconds);
    } catch (e) {
      stopwatch.stop();
      if (e is TimeoutException) {
        return DnsQueryResult(ok: false, error: tr('15 秒超时'));
      }
      return DnsQueryResult(ok: false, error: tr('控制接口无响应'));
    } finally {
      client.close();
    }
  }

  /// 实时连接的 chain 列表（`GET /connections`，2026-11-26 0.1.2
  /// P0-4 诊断可见性）：每条连接一条字符串，chain 用 ` → ` 拼起来
  ///（如 `Proxy → 直连节点 → direct`）；核心没跑、接口不通或
  /// 回包解析失败时返回空列表，不抛异常。
  Future<List<String>> getConnections() async {
    final entries = await getConnectionEntries();
    return entries.map((e) => e.chains.join(' → ')).toList();
  }

  /// 读 selector 组 [groupName] 当前选中的出站名（`now` 字段）；
  /// 读不到返回 null。供界面确认切换结果用。
  Future<String?> selectedProxy(String groupName) async {
    final client = _httpClientFactory();
    try {
      final uri = Uri.parse(
        '$_baseUrl/proxies/${Uri.encodeComponent(groupName)}',
      );
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 10));
      final response = await request.close().timeout(
        const Duration(seconds: 10),
      );
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) return null;
      final parsed = jsonDecode(body);
      if (parsed is! Map<String, dynamic>) return null;
      final now = parsed['now'];
      return now is String && now.isNotEmpty ? now : null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  ///
  /// 注意：不能用 `Stream.timeout`——它对 async* 源流不触发超时
  /// （实测：源流永不推帧时 `.timeout().first` 一直挂住，见
  /// /tmp/dbg_timeout2.dart）；这里用手动 [Timer] 实现超时。
  Future<TrafficSample> trafficSample({
    Duration timeout = const Duration(seconds: 5),
  }) {
    final completer = Completer<TrafficSample>();
    late final StreamSubscription<TrafficSample> sub;
    final timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.completeError(
          TimeoutException(tr('Clash API /traffic 超时无帧'), timeout),
        );
        unawaited(sub.cancel());
      }
    });
    sub = trafficStream().listen(
      (sample) {
        if (!completer.isCompleted) completer.complete(sample);
        timer.cancel();
        unawaited(sub.cancel());
      },
      onError: (Object e) {
        if (!completer.isCompleted) completer.completeError(e);
        timer.cancel();
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.completeError(StateError(tr('Clash API /traffic 未推帧就断开')));
        }
        timer.cancel();
      },
      cancelOnError: true,
    );
    return completer.future;
  }

  static TrafficSample? _parseLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return null;
    try {
      final parsed = jsonDecode(trimmed);
      if (parsed is! Map<String, dynamic>) return null;
      return TrafficSample(
        up: (parsed['up'] as num?)?.toInt() ?? 0,
        down: (parsed['down'] as num?)?.toInt() ?? 0,
      );
    } on FormatException {
      return null;
    }
  }
}
