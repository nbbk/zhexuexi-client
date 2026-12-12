import '../l10n/l10n.dart';
/// 出口优先（0.1.46，P2-5：抄 Hiddify/Loon 的命名；0.1.47：四档）。
///
/// 全局开关，改两层，不碰已钉死的节点选择：
/// - 默认 DNS 策略（见 [SingboxConfigBuilder.dnsStrategyForSelection]）；
/// - TUN 的 v6 路由是否启用（见 [SingboxConfigBuilder.build] 的
///   `hostHasGlobalIPv6` 与 TUN `route_address`）。
///
/// 四档含义（0.1.47：默认档从“IPv4 优先”改成“跟随节点”，开关从
/// “只改默认”改成“真覆盖”——选中了节点时手动档也生效）：
/// - [ipv4Only]（关闭，仅 IPv4）：DNS 一律 `ipv4_only`（AAAA 空答），
///   TUN 不下发 v6 路由，且 v6 连接在握手前就被 reject——应用直接走
///   v4。TUN 地址仍保留 v6 段（不删地址，只断路由）：删地址会让 v6
///   流量绕过隧道走物理网卡直连、漏真实 IP（Nyanpasu 教训）。
/// - [followNode]（跟随节点，默认）：策略跟选中入站的族走——选 v6
///   入站是 `prefer_ipv6`；选 v4 入站时再看探测结果（0.1.61 Bug 1，
///   fail-closed）：探明有 v6 是 `prefer_ipv4`，没测过是 `ipv4_only`
///   （没证明有 v6 之前不发 AAAA）；没选中节点时默认 `prefer_ipv4`。
///   0.1.46 的默认“IPv4 优先”实际效果就是跟节点走（选中节点时节点族
///   优先于开关），所以 0.1.46 存的默认档迁移到这一档后行为不变（见
///   [SettingsNotifier] 的一次性迁移）。
/// - [preferIPv4]（IPv4 优先，显式覆盖）：哪怕选中了 v6 入站，DNS
///   也是 `prefer_ipv4`（双栈目标先试 v4）。0.1.46 里这档选了节点
///   后不起作用（节点族优先于开关），0.1.47 起它是真覆盖。
/// - [preferIPv6]（IPv6 优先，显式覆盖）：哪怕选中了 v4 入站，DNS
///   也是 `prefer_ipv6`（双栈目标先试 v6）。同上，0.1.46 里选了
///   节点后不起作用，0.1.47 起真覆盖。
///
/// 硬保护与开关无关（见 `dnsStrategyForSelection` 的顺序）：选中
/// 节点已被探测标成无 v6 出口时，DNS 仍是 `ipv4_only`——哪怕开关
/// 拨到“IPv6 优先”也不放行（防 0.1.43 复发：v6 流量撞上无 v6 的
/// 节点，服务器侧报 `network is unreachable`）。
enum EgressPreference {
  ipv4Only('ipv4_only', '关闭（仅 IPv4）'),
  followNode('follow_node', '跟随节点'),
  preferIPv4('prefer_ipv4', 'IPv4 优先'),
  preferIPv6('prefer_ipv6', 'IPv6 优先');

  const EgressPreference(this.key, this._label);

  /// 持久化用的键。
  final String key;

  final String _label;

  /// 设置页显示名（随界面语言）。
  String get label => tr(_label);

  /// 设置页开关的副文案（一句话说明这档改什么）。
  String get description => switch (this) {
        EgressPreference.ipv4Only => tr('不解析 IPv6，只走 IPv4'),
        EgressPreference.followNode => tr('跟选中入站的族走（默认）'),
        EgressPreference.preferIPv4 => tr('显式覆盖：双栈目标先试 IPv4'),
        EgressPreference.preferIPv6 => tr('显式覆盖：双栈目标先试 IPv6'),
      };

  /// 0.1.47 迁移注意：0.1.46 存的默认档键也是 `prefer_ipv4`，
  /// 与本版显式“IPv4 优先”档的键相同——只靠键分不清“0.1.46 的
  /// 默认”与“0.1.47 显式点的 IPv4 优先”。所以不要在这里把
  /// `prefer_ipv4` 映射成 [followNode]（那样会把 0.1.47 显式选
  /// 的档在下次启动时悄悄改回跟随节点）。一次性迁移在
  /// [SettingsNotifier] 里做（读到旧值时改写存储并立一次性标记），
  /// 这里只做纯解码：认得的键按档解，不认得/空回默认 [followNode]。
  static EgressPreference fromKey(String? key) =>
      EgressPreference.values.firstWhere(
        (p) => p.key == key,
        orElse: () => EgressPreference.followNode,
      );
}

/// 本次 DNS 解析策略的决策来源（0.1.47）。
///
/// 设置页“当前解析策略”那行要写明来源，不只给一个 `prefer_ipv4`
/// 让人猜；与 [SingboxConfigBuilder.dnsStrategyForSelection] 返回
/// 的策略是同一次决策的一体两面，不另算。
enum DnsStrategySource {
  /// 跟随节点（默认档）：策略跟选中入站的族走。
  followNode,

  /// 开关覆盖：手动点的 IPv4/IPv6 优先档（选中了节点时仍生效）。
  preference,

  /// 已探明无 v6 强制 v4：选中节点被逐节点探测标成无 v6 出口。
  forcedNoIPv6,

  /// 入站出口版本档位（0.1.60）：选中节点的 `egress_ip_version`
  /// 档位定的策略（v4／auto 未确认 → `ipv4_only`；v6 → `ipv6_only`；
  /// auto 已探明有 v6 → `prefer_ipv6`）。
  egressIpVersion,

  /// 关闭（仅 IPv4）：出口优先拨到“关闭”，一律 `ipv4_only`。
  disabled,
}
