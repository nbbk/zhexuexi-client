import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 出口自检（0.1.46，P2-5）：同时请求一个 v4 与一个 v6 的查 IP 接口，
/// 分别显示两族出口或“无”。
///
/// 用 [api4.ipify.org] 与 [api6.ipify.org]（ipify 的 v4/v6 专属主机名，
/// 与调研报告里的建议一致）：api4 只解析 A、api6 只解析 AAAA——
/// 哪个通了就说明哪族出口真的通了。
///
/// TUN 开着时 App 自身流量走隧道（当前节点）；TUN 关着时走直连——
/// 结果要按这个口径标（见 [EgressCheckResult.viaTunnel]），不然
/// “查到 v6”会被误读成“节点有 v6”。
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

  /// 本次检测是否经隧道（TUN 开着时为 true）。
  final bool viaTunnel;
}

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
  Future<EgressCheckResult> check({required bool tunEnabled}) async {
    final results = await Future.wait([
      _fetch(ipv4Url),
      _fetch(ipv6Url),
    ]);
    return EgressCheckResult(
      ipv4: results[0],
      ipv6: results[1],
      viaTunnel: tunEnabled,
    );
  }

  Future<String?> _fetch(String url) async {
    final client = _httpClientFactory();
    try {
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
