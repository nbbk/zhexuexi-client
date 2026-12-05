/// 出口优先（0.1.46，P2-5：抄 Hiddify/Loon 的命名）。
///
/// 全局开关，只改两层，不碰已钉死的节点选择：
/// - 默认 DNS 策略（没选中节点时、以及选中节点的族没给出更强结论时）；
/// - TUN 的 v6 路由是否启用（见 [SingboxConfigBuilder.build] 的
///   `hostHasGlobalIPv6` 与 TUN `route_address`）。
///
/// 三档含义：
/// - [ipv4Only]（关闭，仅 IPv4）：DNS 一律 `ipv4_only`（AAAA 空答），
///   TUN 不下发 v6 路由，且 v6 连接在握手前就被 reject——应用直接走
///   v4。TUN 地址仍保留 v6 段（不删地址，只断路由）：删地址会让 v6
///   流量绕过隧道走物理网卡直连、漏真实 IP（Nyanpasu 教训）。
/// - [preferIPv4]（开启，IPv4 优先，默认）：与 Hiddify 默认关 v6
///   的保守策略一致；没选中节点时 DNS 是 `prefer_ipv4`。
/// - [preferIPv6]（开启，IPv6 优先）：没选中节点时 DNS 是
///   `prefer_ipv6`（0.1.45 的默认行为）。
///
/// 与 0.1.45 的 DNS 跟随的关系（见 `dnsStrategyForSelection` 的
/// 注释）：选中节点已知无 v6 出口时（逐节点探测，P1-4），DNS 是
/// `ipv4_only`，与本开关无关；选中节点有 v6 或未知时，DNS 跟选中
/// 节点的族走；只有没选中节点时才由本开关定。
enum EgressPreference {
  ipv4Only('ipv4_only', '关闭（仅 IPv4）'),
  preferIPv4('prefer_ipv4', '开启，IPv4 优先'),
  preferIPv6('prefer_ipv6', '开启，IPv6 优先');

  const EgressPreference(this.key, this.label);

  /// 持久化用的键。
  final String key;

  /// 设置页显示名。
  final String label;

  /// 设置页三档开关的副文案（一句话说明这档改什么）。
  String get description => switch (this) {
        EgressPreference.ipv4Only => '不解析 IPv6，只走 IPv4',
        EgressPreference.preferIPv4 => '双栈目标先试 IPv4（默认）',
        EgressPreference.preferIPv6 => '双栈目标先试 IPv6',
      };

  static EgressPreference fromKey(String? key) =>
      EgressPreference.values.firstWhere(
        (p) => p.key == key,
        orElse: () => EgressPreference.preferIPv4,
      );
}
