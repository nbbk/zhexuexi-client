import 'dart:async';
import 'dart:io';

/// 解析节点服务器地址得到出口 v4/v6（0.1.48）。
///
/// 节点弹窗点哪个节点就显示哪个节点的出口：直连（A）条目解析出来
/// 的就是出口 IP，和首页自检结果是同一个；中转（B）条目解析的是
/// 同节点同入站的直连兄弟条目（-B 换 -A）的地址，出口是落地的
/// （兄弟条目的查找在调用方，见 [NodeInfoDialog]）。
///
/// - 字面 IP 直接用（v4 进 v4 行、v6 进 v6 行，不走 DNS）；
/// - 域名用 [InternetAddress.lookup] 查 A/AAAA，取每族第一条；
/// - 哪个族解析不到就是 null（界面显示“无”）；解析失败、超时
///   全是 null，不抛错。
/// [lookup] 只给测试注入 fake 用，平时不传。
Future<({String? ipv4, String? ipv6})> resolveNodeEgressIPs(
  String address, {
  Duration timeout = const Duration(seconds: 5),
  Future<List<InternetAddress>> Function(String host)? lookup,
}) async {
  final literal = InternetAddress.tryParse(address);
  if (literal != null) {
    return literal.type == InternetAddressType.IPv4
        ? (ipv4: literal.address, ipv6: null)
        : (ipv4: null, ipv6: literal.address);
  }
  try {
    final addresses =
        await (lookup ?? InternetAddress.lookup)(address).timeout(timeout);
    String? ipv4;
    String? ipv6;
    for (final a in addresses) {
      if (a.type == InternetAddressType.IPv4) {
        ipv4 ??= a.address;
      } else if (a.type == InternetAddressType.IPv6) {
        ipv6 ??= a.address;
      }
    }
    return (ipv4: ipv4, ipv6: ipv6);
  } catch (_) {
    return (ipv4: null, ipv6: null);
  }
}
