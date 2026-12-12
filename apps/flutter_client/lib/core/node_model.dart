import 'egress_ip_version.dart';
import 'hop_ports.dart';
import 'node_ipv6_egress.dart';
import '../l10n/l10n.dart';

/// 统一节点模型。
///
/// 不管订阅是 sing-box JSON、Clash YAML 还是 base64，也不管面板是 relay、
/// Xboard 还是 V2board，解析后都变成同一个 [Node]。界面、测速、核心配置
/// 生成只认这个模型，面板差异只留在适配层（见客户端方案 §5.2）。
/// 阶段 0 只定模型与解析入口，解析器在阶段 1 按格式逐个实现。
enum NodeProtocol {
  vless,
  vmess,
  trojan,
  shadowsocks,
  hysteria2,
  tuic,
  anytls,
  socks5,
  unknown,
}

extension NodeProtocolLabel on NodeProtocol {
  String get label => switch (this) {
        NodeProtocol.vless => 'VLESS',
        NodeProtocol.vmess => 'VMess',
        NodeProtocol.trojan => 'Trojan',
        NodeProtocol.shadowsocks => 'SS',
        NodeProtocol.hysteria2 => 'Hysteria2',
        NodeProtocol.tuic => 'TUIC',
        NodeProtocol.anytls => 'AnyTLS',
        NodeProtocol.socks5 => 'SOCKS5',
        NodeProtocol.unknown => tr('未知'),
      };

  /// 圆圈里的协议简称：最多 3 个字符，放得进 44px 圆圈、不折行、
  /// 不溢出（全名太长，Hysteria2/SOCKS5 会溢出圆圈）。全名在
  /// 详情页里显示（见 node_detail_page.dart）。
  String get shortLabel => switch (this) {
        NodeProtocol.vless => 'VL',
        NodeProtocol.vmess => 'VM',
        NodeProtocol.trojan => 'TR',
        NodeProtocol.shadowsocks => 'SS',
        NodeProtocol.hysteria2 => 'HY2',
        NodeProtocol.tuic => 'TU',
        NodeProtocol.anytls => 'AT',
        NodeProtocol.socks5 => 'SK',
        NodeProtocol.unknown => '?',
      };

  static NodeProtocol fromString(String value) => switch (value
      .toLowerCase()) {
        'vless' => NodeProtocol.vless,
        'vmess' => NodeProtocol.vmess,
        'trojan' => NodeProtocol.trojan,
        'ss' || 'shadowsocks' => NodeProtocol.shadowsocks,
        'hysteria2' || 'hy2' => NodeProtocol.hysteria2,
        'tuic' => NodeProtocol.tuic,
        'anytls' => NodeProtocol.anytls,
        'socks' || 'socks5' => NodeProtocol.socks5,
        _ => NodeProtocol.unknown,
      };
}

/// 节点来源：中转节点走中转机，直连节点直连落地。
enum NodeSource { relay, direct }

/// 测速延迟的口径（0.1.31）。
enum LatencyKind {
  /// 代理延迟：走核心的真实端到端拨测（Clash API delay）。
  proxy,

  /// 直连延迟：开关关着时移动端直连 TCP 握手量的，
  /// 仅供参考、不落盘。
  direct,
}

extension LatencyKindLabel on LatencyKind {
  /// 界面上显示的口径名。
  String get label => switch (this) {
    LatencyKind.proxy => tr('代理延迟'),
    LatencyKind.direct => tr('直连延迟'),
  };
}

class Node {
  Node({
    required this.name,
    required this.protocol,
    required this.address,
    required this.port,
    required this.source,
    this.uuidOrPassword,
    this.transport = 'tcp',
    this.tls = false,
    this.sni,
    this.wsPath,
    this.wsHost,
    this.method,
    this.group,
    this.isPlainText = false,
    this.username,
    this.realityPublicKey,
    this.realityShortId,
    this.fingerprint,
    this.flow,
    this.alpn,
    this.congestionControl,
    this.hopPorts,
    this.subscriptionId,
    this.subscriptionName,
    this.originDedupKey,
    this.egressIpVersion,
  });

  /// 显示名（订阅里的节点名；旧后缀 -中转/-直连，面板 1.4.25 起
  /// twin 双链接用 -A（直连）/-B（中转）后缀区分）。
  final String name;

  final NodeProtocol protocol;

  /// 落地或中转地址（不含协议与端口）。
  final String address;

  final int port;

  final NodeSource source;

  /// UUID（VLESS/VMess/Trojan）或密码（SS/HY2/TUIC）；界面上默认打码。
  final String? uuidOrPassword;

  /// 传输方式：ws / tcp / grpc / h2 等。
  final String transport;

  /// 是否 TLS。
  final bool tls;

  /// TLS SNI（证书域名）。
  final String? sni;

  /// WebSocket 路径。
  final String? wsPath;

  /// WebSocket Host 头（面板 sing-box JSON 的 transport.headers.Host、
  /// Clash 的 ws-opts.headers.Host、链接的 host 参数；没有时不写）。
  final String? wsHost;

  /// Shadowsocks 加密方式（如 aes-256-gcm；VLESS/VMess/Trojan 不用）。
  final String? method;

  /// 分组名（面板分组只决定包含哪些落地，订阅正文里没有分组名）。
  final String? group;

  /// 明文节点（无 TLS）：详情页显示“明文”，节点行上不再标角标。
  final bool isPlainText;

  /// SOCKS5 用户名（uuidOrPassword 存密码；其余协议不用）。
  final String? username;

  /// REALITY 公钥（链接 `pbk` 参数 / sing-box `tls.reality.public_key` /
  /// Clash `reality-opts.public-key`）；非空即该 VLESS 节点走 REALITY。
  final String? realityPublicKey;

  /// REALITY short id（链接 `sid` 参数 / `tls.reality.short_id` /
  /// Clash `reality-opts.short-id`）。
  final String? realityShortId;

  /// TLS 指纹（链接 `fp` 参数 / sing-box `tls.utls.fingerprint` /
  /// Clash `fingerprint`；缺省时配置生成按 `chrome` 写）。
  final String? fingerprint;

  /// VLESS flow（链接 `flow` 参数，如 `xtls-rprx-vision`；没有时不写）。
  final String? flow;

  /// TLS ALPN（如 `h3`，HY2/TUIC 链接的 `alpn` 参数 / sing-box
  /// `tls.alpn` / Clash `alpn`）；配置生成时写回 `tls.alpn`。
  final String? alpn;

  /// 拥塞控制（如 `bbr`，TUIC 链接的 `congestion_control` 参数 /
  /// sing-box `congestion_control` / Clash `congestion-controller`）；
  /// 配置生成时写回 TUIC 出站的 `congestion_control`。
  final String? congestionControl;

  /// 端口跳跃段（0.1.42，②）：面板下发的 `hop_ports`（如
  /// `21000-30000`），只 HY2/TUIC 有；其余协议解析时不读。
  /// 原始字符串（解析时已按面板口径归一化过，不合规的为 null）。
  /// 注意：不参与 [dedupKey] 计算——管理员改段不该让节点变成另一条，
  /// 否则测速历史与本地改动全丢；落盘的当前选中端口也按 [dedupKey]
  /// 认，段变了、落盘端口落在新段外时按主端口处理（见
  /// [SingboxConfigBuilder] 的生效端口守卫）。
  final String? hopPorts;

  /// 解析后的跳跃段（合规时 `(lo, hi)`，否则 null）。
  (int, int)? get hopRange => parseHopPorts(hopPorts);

  /// 多订阅：这条节点来自哪个订阅（合并时赋值；单订阅的老数据为 null）。
  final String? subscriptionId;

  /// 多订阅：来源订阅的显示名（节点页来源小标签用）。
  final String? subscriptionName;

  /// 本地改动所基于的原始去重键（见 node_override_store.dart）：
  /// 有本地改动时是改动前节点的 [dedupKey]，刷新后凭它找回覆盖；
  /// 没改动时为 null。不参与 [dedupKey] 计算。
  final String? originDedupKey;

  /// 入站“出口 IP 版本”档位（0.1.60）：面板随订阅下发的
  /// `egress_ip_version`（auto／v4／v6），见 [EgressIpVersion]。
  /// null 表示订阅没带这个字段（老面板／第三方订阅），按 0.1.45–
  /// 0.1.47 的老行为走，不当成 auto。
  /// 注意：不参与 [dedupKey] 计算——与 [hopPorts] 同款理由，
  /// 管理员改档不该让节点变成另一条，否则测速历史与本地改动全丢。
  final EgressIpVersion? egressIpVersion;

  /// 去重键：节点内容相同即同一条（名字不同也算同一条，去重只看内容，
  /// 不看名字与订阅来源）。多订阅合并时内容相同的只留第一条。
  String get dedupKey => [
        protocol.name,
        address,
        port.toString(),
        uuidOrPassword ?? '',
        sni ?? '',
        transport,
        wsPath ?? '',
        method ?? '',
        realityPublicKey ?? '',
        flow ?? '',
        username ?? '',
        alpn ?? '',
        congestionControl ?? '',
      ].join('|');

  /// 测速延迟（毫秒）；null 表示未测速。
  ///
  /// 口径见 [latencyKind]：代理延迟（0.1.29 起走核心的真实端到端
  /// 拨测）或直连延迟（0.1.31：开关关着时移动端直连 TCP 握手量）。
  int? latencyMs;

  /// 这次延迟的口径（默认代理延迟；直连测到时改 direct）。
  LatencyKind latencyKind = LatencyKind.proxy;

  /// 测速失败（核心里没有该出站、超时、目标不可达等）；
  /// 与 [latencyMs] 为 null 的“未测速”区分开：失败的节点标灰、
  /// 不自动选，未测速的只显示“未测速”。
  bool latencyFailed = false;

  /// 测速失败的原因（给用户看的短句，如“超时不可达”“连接失败”，
  /// 节点行 tooltip 与测速汇总用）；未失败、或失败原因未知
  /// （走代理测速只回成功/失败、不分原因）时为 null。
  String? latencyFailureReason;

  /// 上次测到延迟的时间（测速成功时写；重启后从落盘结果恢复）。
  /// null 表示没测过（或只有失败记录）。
  DateTime? latencyAt;

  /// 这次延迟是不是复用核心 urltest 组扫测的结果（0.1.53 方案 A）：
  /// true 表示没现拨，是核心后台每 5 分钟扫一次留下的成绩（口径是
  /// http，比现拨的 https 系统性低约一个 RTT）；false 表示现拨测出
  /// 的。新拨测／清空结果时复位为 false。界面 tooltip 与横幅按它
  /// 写明测量时间与口径，不拿旧数充新数。
  bool latencyFromGroupHistory = false;

  /// 该节点出口有没有 IPv6（0.1.46，P1-4：逐节点探测的结果）。
  ///
  /// 测的是出口能力（服务器能不能连 IPv6 目标），不是入站地址族；
  /// 默认未知（没测过）。测速通过后顺带探测一次写这里，重启后从
  /// 落盘的探测结果恢复（见 [NodesNotifier]）。节点列表的出口徽标
  /// 与配置生成的 DNS 策略都认这个字段。
  NodeIPv6Egress ipv6Egress = NodeIPv6Egress.unknown;

  /// 上次探测出口 v6 的时间（与 [ipv6Egress] 同写同恢复；null
  /// 表示没测过）。超过 24 小时下次测速时复测。
  DateTime? ipv6EgressAt;

  @override
  String toString() =>
      'Node($name, ${protocol.label}, $address:$port, ${source.name})';
}
