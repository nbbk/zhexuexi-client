/// 入站“出口 IP 版本”档位（0.1.60）。
///
/// 面板 1.4.99 起随订阅下发、逐入站一个值（字段 `egress_ip_version`，
/// 见 [Node.egressIpVersion]）：管理员在面板上给入站定档，客户端
/// 按档换该入站的 DNS 策略（见 [SingboxConfigBuilder
/// .dnsStrategyForSelection] 的决议顺序）。
///
/// 三档含义（契约，面板→客户端共用，见 `031-invest/060-changes.md`）：
/// - [v4]（只用 IPv4）：DNS 一律 `ipv4_only`（AAAA 空答），字面量
///   v6 目标也在握手前 reject——应用直接走 v4。
/// - [v6]（只用 IPv6）：DNS 一律 `ipv6_only`（只回 AAAA）。
/// - [auto]（自动，跟随能力）：探明出口有 v6 才用 v6（`prefer_ipv6`），
///   否则只用 IPv4（`ipv4_only`）；v6 未确认（没测过）时按只用 IPv4
///   ——fail-closed：没证明有 v6 之前不发 AAAA，不让应用去撞一条
///   不支持 v6 的上游（2026-12-10 实测：美国01 reality-443／hy2-443
///   配了上游 SOCKS5，上游 IPv6 CONNECT 不通，客户端优先走 IPv6，
///   YouTube、谷歌全打不开；根因就是没测过时默认发了 AAAA）。
///
/// 缺字段时是 null（没有档位），不是 [auto]：老面板与第三方订阅
/// 不带这个字段，必须走 0.1.45–0.1.47 的老行为（跟节点族／开关／
/// 探测），不能悄悄收紧成“未确认就 ipv4_only”——那样全部没测过的
/// 节点一夜之间都不解析 AAAA。同样，不认得的值也解成 null（面板
/// 以后加新档时老客户端不猜含义、不丢节点）。
enum EgressIpVersion {
  auto('auto'),
  v4('v4'),
  v6('v6');

  const EgressIpVersion(this.key);

  /// 订阅字段里的原始值（面板下发的就是这个字符串）。
  final String key;

  /// 解码订阅值：认得的三个值按档解，其余（null／空／未知）一律
  /// 回 null——没有档位，不回落成 [auto]（见上）。
  static EgressIpVersion? fromKey(String? key) {
    if (key == null) return null;
    for (final v in EgressIpVersion.values) {
      if (v.key == key) return v;
    }
    return null;
  }
}
