import 'dart:convert';

import 'custom_rule.dart';
import 'egress_ip_version.dart';
import 'egress_preference.dart';
import 'geoip_database.dart';
import 'ipv6_support.dart';
import 'node_ipv6_egress.dart';
import 'node_model.dart';
import 'routing_mode.dart';
import '../l10n/l10n.dart';

/// 一次配置生成的结果。
class SingboxConfigResult {
  const SingboxConfigResult({
    required this.config,
    required this.skipped,
    this.selectedTag,
  });

  /// 完整 sing-box 配置（可直接喂给核心）。
  final Map<String, dynamic> config;

  /// 生成时跳过的节点（`节点名：原因`），界面可提示“ N 个节点暂不支持”，
  /// 不要静默丢节点。
  final List<String> skipped;

  /// selector Proxy 的默认出站 tag（无节点时 null）。
  final String? selectedTag;

  /// 配置 JSON 字符串。
  String toJsonString() => jsonEncode(config);
}

/// sing-box 配置生成器（切片 2）。
///
/// 约定（见 docs/api/panel-adapter.md §6、docs/mvp-slices.md 切片 2）：
/// - 只认统一节点模型 [Node]，不读面板下发的任何配置段：面板的 `dns` /
///   `route` / `inbounds` / 策略组一律不透传，DNS 与路由由客户端自己生成；
/// - DNS 自生成新格式（sing-box 1.14 已移除 legacy `address` 写法）：
///   DoH 双路（223.5.5.5 直连解析、8.8.8.8 经代理出站），解析策略
///   跟选中入站的地址族走（0.1.45：手动选 v4 入站 `prefer_ipv4`、
///   选 v6 入站 `prefer_ipv6`，自动选择选中节点后同样跟节点族走，
///   没选中时按出口优先开关（默认档“跟随节点” → `prefer_ipv4`），
///   见 [dnsStrategyForSelection]；0.1.41：域名型 v6 节点要回 AAAA
///   记录，`ipv4_only` 会把它卡住；只回 A 的域名照常用 A），不回落
///   明文 UDP 53；
///   两台服务器都必须写 IP、不能写域名：域名要先经
///   `default_domain_resolver` 解析才能建连，直连解析一死、代理
///   DNS 跟着死（2026-11-26 根因：`dns.google` 的引导解析依赖
///   直连 1.1.1.1，国内直连境外解析被拦，代理 DNS 从未成功过）；
///   直连解析不用 1.1.1.1（国内直连被拦），用阿里云 223.5.5.5；
/// - 路由规则与面板 §6.1.2 的域名清单对齐：TikTok / 社交 / 流媒体 /
///   测 IP / Google 基础域 / GitHub 基础域走 Proxy，`.cn` 与中国 IP
///   （geoip-cn 规则集，0.1.36）直连，其余境外落 final=Proxy（规则模式）；
///   全局与直连模式见 [build] 的 `mode` 参数；
/// - 节点为空时仍是合法空配置（不断核心、不引用不存在的 Proxy 组）。
class SingboxConfigBuilder {
  /// 混合入站监听端口（与面板订阅的 mixed 入站一致）。
  static const int mixedPort = 2080;

  /// Clash API 监听地址（切片 3 首页实时速率与测速用）。
  static const String clashApiAddress = '127.0.0.1:9090';

  /// TikTok 后缀组（8 个，见 panel-adapter.md §6.1.2）。
  static const List<String> tiktokSuffixes = [
    'tiktok.com',
    'tiktokv.com',
    'tiktokcdn.com',
    'tiktokcdn-us.com',
    'musical.ly',
    'byteoversea.com',
    'ibytedtos.com',
    'isnssdk.com',
  ];

  /// 社交后缀组（26 个，仅 route 规则用，不进 DNS 规则）。
  static const List<String> socialSuffixes = [
    'facebook.com',
    'fb.com',
    'fbcdn.net',
    'instagram.com',
    'cdninstagram.com',
    'x.com',
    'twitter.com',
    'twimg.com',
    'whatsapp.com',
    'whatsapp.net',
    'telegram.org',
    't.me',
    'snapchat.com',
    'scdn.co',
    'reddit.com',
    'redditmedia.com',
    'redditstatic.com',
    'pinterest.com',
    'pinimg.com',
    'linkedin.com',
    'licdn.com',
    'discord.com',
    'discordapp.com',
    'discord.gg',
    'threads.net',
    'line.me',
  ];

  /// 流媒体后缀组（25 个，仅 route 规则用，不进 DNS 规则）。
  static const List<String> streamSuffixes = [
    'youtube.com',
    'googlevideo.com',
    'ytimg.com',
    'youtu.be',
    'netflix.com',
    'nflxvideo.net',
    'nflxext.com',
    'nflxso.net',
    'disneyplus.com',
    'dssott.com',
    'hulu.com',
    'huluim.com',
    'max.com',
    'hbomax.com',
    'hbo.com',
    'primevideo.com',
    'amazonvideo.com',
    'aiv-cdn.net',
    'tv.apple.com',
    'spotify.com',
    'scdn.co',
    'spotifycdn.com',
    'twitch.tv',
    'twitchcdn.net',
    'jtvnw.net',
  ];

  /// 测 IP 后缀组（15 个，route 与 DNS 规则都用）。
  static const List<String> ipCheckSuffixes = [
    'www.cloudflare.com',
    'api.ip.sb',
    'ipinfo.io',
    'ipwho.is',
    'get.geojs.io',
    'api.country.is',
    'api.ipquery.io',
    'ident.me',
    'ipapi.co',
    'api.ipapi.is',
    'ip.api.skk.moe',
    'api.internetdata.io',
    'ifconfig.co',
    'api.myip.com',
    'ip-api.com',
  ];

  /// Google 基础域后缀组（20 个，2026-11-26 0.1.2 根因 R2 补齐：
  /// 清单里缺 Google 基础域，测速地址 www.gstatic.com 与
  /// Google 服务域名在规则模式下落到 final=direct 直连被墙；
  /// route 与 DNS 规则里与现有 4 组并列各加一条）。
  static const List<String> googleInfraSuffixes = [
    'google.com',
    'googleapis.com',
    'gstatic.com',
    'ggpht.com',
    'googleusercontent.com',
    'gvt1.com',
    'gvt2.com',
    'gvt3.com',
    'play.google.com',
    'accounts.google.com',
    'android.clients.google.com',
    'android.apis.google.com',
    'dl.google.com',
    'dl-ssl.google.com',
    'm.google.com',
    'android.com',
    'googleplay.com',
    'google-analytics.com',
    'xn--ngstr-lra8j.com',
    'youtube-nocookie.com',
  ];

  /// GitHub 基础域后缀组（2 个，0.1.33：更新下载走代理——
  /// 查版与下载走 UpdateHttp（核心开着先走本机 127.0.0.1:2080
  /// 混入站），但混入站流量还要过这里的 route 规则；GitHub 全家
  /// （github.com、api.github.com、objects.githubusercontent.com）
  /// 不在五组表里，落到 final=direct 直连出去，开着开关更新和
  /// 关着一个速度；照抄 googleInfraSuffixes 的做法，route 里与
  /// Google 组并列加一条走 Proxy。DNS 不单列：未列入规则的域名
  /// 走 DNS final，有节点时本来就是 dns-proxy。）
  static const List<String> githubInfraSuffixes = [
    'github.com',
    'githubusercontent.com',
  ];

  /// DNS 配置摘要（设置页“DNS 配置查看”直接渲染这份，不另写一份
  /// 文案：两处写同一份 DNS 说明迟早会写岔）。
  ///
  /// 防泄漏是固定行为不是开关：DNS 只走 DoH / DoT，不回落明文
  /// UDP 53；摘要最后一行写明“不可关闭”，设置页不给关掉它的入口。
  /// getter 不是 static 列表（0.1.79）：文案走 tr()，语言切换后
  /// 每次读都按当前语言现算，static 列表只在首次访问时定格。
  static List<({String label, String value})> get dnsSummary => [
    (label: tr('直连解析'), value: 'DoH https://223.5.5.5/dns-query'),
    (label: tr('代理 DNS'), value: tr('DoH https://8.8.8.8/dns-query（经代理出站）')),
    (label: tr('默认解析'), value: tr('规则模式默认走代理 DNS；.cn 始终直连解析')),
    // 0.1.46，P2-5：解析策略不再是一句死文案——跟选中节点与设置页
    // “出口优先”走（默认 IPv4 优先）；当前生效值见设置页 DNS 配置
    // 里那行动态的“当前解析策略”（0.1.45 的静态“优先 IPv6”已撤掉，
    // 它与 0.1.45 钉死后的实际策略对不上）。
    (label: tr('解析策略'), value: tr('按选中节点与“出口优先”定（默认 IPv4 优先）')),
    (label: tr('明文 UDP 53'), value: tr('不回落（无 UDP 服务器）')),
    (label: tr('防泄漏'), value: tr('已开启，不可关闭')),
  ];

  /// 从节点列表生成完整 sing-box 配置。
  ///
  /// [mode] 只改 route 段与 DNS 规则的解析路径，不改节点出站：
  /// - 规则模式：TikTok / 社交 / 流媒体 / 测 IP / Google 基础域 / GitHub 基础域 → Proxy，
  ///   `.cn` → direct，中国域名（geosite-cn 规则集，0.1.37）→ direct，中国 IP
  ///   （geoip-cn 规则集）→ direct，其余境外落
  ///   final=Proxy（0.1.35：境外默认走代理，nodeseek.com 这类没进白名单
  ///   的境外站不再直连撞墙；以前是 final=direct，漏一个域名坏一个，
  ///   Google 0.1.2、GitHub 0.1.33 都是这么补的）；DNS 规则：
  ///   `.cn` 直连解析，TikTok 与测 IP / 社交 / 流媒体 / Google 基础域
  ///   走代理 DNS（GitHub 不单列：未列入规则的域名走 DNS final，有节点时本来就是 dns-proxy），
  ///   中国域名（geosite-cn 规则集，0.1.37）走直连解析；
  /// - 全局模式：route 无规则，final = 有节点时 `Proxy`、无节点时 `direct`
  ///   （无节点时没有 Proxy 组，final 不能指不存在的出站）；DNS 规则
  ///   全部走代理 DNS（有节点时经 detour Proxy，无节点时 dns-proxy 无
  ///   detour、服务器是 IP 8.8.8.8，与空配置规则一致），final 同样走
  ///   代理 DNS（有节点时）；
  /// - 直连模式：route 无规则，final = direct；DNS 规则全部走直连解析，
  ///   不让任何 DNS 查询经代理出站（否则“全部直连”名不副实），final
  ///   同样走直连解析。
  ///
  /// DNS final 的口径（2026-11-26 根因修复）：规则都不命中时走的解析
  /// 路径。有节点且不是直连模式时走 `dns-proxy`——未列入规则的境外
  /// 域名也经代理解析，避开国内对境外解析的拦截与污染；流量本身仍按
  /// route 走直连还是代理，DNS 走代理不改变分流。之前 final 是
  /// `dns-dot`（DoT 8.8.8.8:853 直连），国内直连 8.8.8.8 被拦，所有
  /// 未列入规则的域名（包括测速地址 www.gstatic.com）都解析失败——
  /// 开关开着没网络、测速全红点的根因就在这里，不是节点不通。
  ///
  /// [selectedNodeName]（切片 4）：selector `Proxy` 的默认出站。
  /// 给了且该节点在配置里时用它；没给、名字不在列表里、或该节点
  /// 生成时被跳过时，回落到默认规则（第一个直连节点，没有时第一个）。
  /// 注意这里认的是节点名不是 tag：重名节点加 ` (2)` 后缀的去重
  /// 在生成时做，调用方不用自己算 tag。
  ///
  /// 钉死入站（0.1.45）：选中的是哪个入站条目，selector 默认就是那
  /// 条入站自己的出站 tag，不再是节点组 tag——多入站节点以前在
  /// selector 里只占组 tag 一位，组内由 urltest 按延迟自动切入站，
  /// 用户点的入站说了不算（用户 2026-12-05 真机报：选了
  /// `测试机-hy2-443-A`，流量却走了 `测试机-hy2-443-v6-A`）。
  ///
  /// [autoSelect]（0.1.45）：自动选择模式开着时为 true。此时不钉
  /// DNS 策略——自动选择没表达 v4/v6 偏好，解析策略保持默认
  /// `prefer_ipv6`；选中节点本身仍照常钉死（自动选择选中的那条
  /// 就是当前要用的那条，后台每 5 分钟重测改选时再切）。
  ///
  /// [customRules]（切片 6）：用户自定义规则（只取已启用的），按
  /// 动作插在内置规则前面（先命中先走，用户规则优先）：走代理的域
  /// 名 → `Proxy`，直连的域名 → `direct`；DNS 规则同样插在前面
  /// （走代理的域名走 `dns-proxy`，直连的域名走 `dns-direct`），
  /// 三种模式都生效（全局模式下自定义直连是唯一的例外口，直连模式
  /// 下自定义代理是唯一的例外口）。没有节点时走代理的自定义规则
  /// 不进配置（没有 `Proxy` 组可指），直连的照常进。
  ///
  /// [geoipDbPath]（0.1.36）：规则模式 geoip 规则集的磁盘绝对路径（见
  /// [GeoipDatabase.ensure] 拷出来的 `geoip-cn.srs`，二进制规则集），
  /// 写进配置的 `route.rule_set`（geoip-cn 一项，`type: local` +
  /// `format: binary` + `path`）。规则模式有节点时必须给：给了才写
  /// rule_set 段与 geoip-cn 规则（中国 IP → direct）与 final=Proxy；
  /// 没给时不写 rule_set 段与这条规则，但 final 仍是 Proxy——中国 IP
  /// 会多走代理，绝不静默回 direct（fail-closed；真正缺库时
  /// CoreService.applyNodes 那层会 loud 失败，返回 ok=false、旧配置
  /// 继续跑）。没节点时不用给（没有 Proxy 组可指，final 本来就是
  /// direct，写了也没用）。全局／直连模式不用给（全局 final=Proxy 已
  /// 兜底一切，直连 final=direct 不分流）。
  ///
  /// 注意（0.1.36）：不要再写内联 `geoip` 规则——sing-box 1.12 起
  /// `geoip`/`source_geoip` 规则字段直接作废，规则里只要带 geoip 就
  /// 报 `geoip database is deprecated in sing-box 1.8.0 and removed
  /// in sing-box 1.12.0`（0.1.35 真机 Windows 与安卓都因此起不来），
  /// 跟 `route.geoip.path` 配没配、库文件对不对都无关；1.12+ 的正途
  /// 是 rule_set。
  ///
  /// [geositeDbPath]（0.1.37）：规则模式 geosite 规则集的磁盘绝对路径（见
  /// [GeoipDatabase.ensureGeosite] 拷出来的 `geosite-cn.srs`，二进制规则集），
  /// 写进配置的 `route.rule_set`（geosite-cn 一项，`type: local` +
  /// `format: binary` + `path`）。规则模式有节点时必须给：给了才写
  /// rule_set 段与 geosite-cn 规则（中国域名 → direct）与 DNS 的
  /// geosite-cn 解析规则；没给时不写这两条，但 final 仍是 Proxy——
  /// 中国域名会多走代理，不会静默回 direct（fail-closed，与 geoip
  /// 同口径；真正缺库时 CoreService.applyNodes 那层会 loud 失败）。
  /// 没节点时不用给；全局／直连模式不用给（理由同 geoip）。
  ///
  /// geosite-cn 的位置（0.1.37）：route 规则里放在 `.cn` 规则之后、
  /// geoip-cn 规则之前——六组白名单域名先按域名走 Proxy（代理优先；
  /// geosite-cn 表里有 11 处与六组重叠，都是 geosite 条目落在代理组
  /// 后缀之下的情形，如 `dl.google.com`、`google-analytics.com`，
  /// 顺序保证它们仍走代理），`.cn` 域名先按域名直连，剩下的中国域名
  /// 再按 geosite-cn 直连，最后剩下的才按 IP（geoip-cn）分。DNS 规则
  /// 同样放在六组之后：中国域名走 dns-direct 解析，不再经代理 DNS
  /// 拿境外 CDN IP（这正是淘宝／京东慢的根因：之前 DNS 走代理拿到
  /// 境外 IP，geoip-cn 按 IP 认不出，整站绕美国一圈）。
  ///
  /// 注意（0.1.37）：不要写内联 `geosite` 规则——与内联 `geoip` 一样，
  /// sing-box 1.12 起已作废，改走本地二进制 rule_set。
  ///
  /// TUN 接管流量，gvisor 栈 + 自动路由，0.1.10 起写 `stack: gvisor`）；
  /// 为 false 时不写 tun 入站。TUN 只改入站，不改出站与规则。
  ///
  /// [lanProxy]（0.1.14）：为 true 时 mixed 入站监听 0.0.0.0（局域网
  /// 可连），否则只听 127.0.0.1；[lanProxyPort] 是 mixed 入站的端口
  /// （默认 [mixedPort]）；鉴权开着时 [lanProxyUsername] /
  /// [lanProxyPassword] 非空才写 `users`（sing-box mixed 入站支持
  /// `users` 字段，见 schema；空值不写，不留半截鉴权）。只改入站，
  /// 不改出站与规则：局域网进来的流量走同一套分流。
  ///
  /// 同节点多入站（0.1.45 已改）：备注名 `<节点名>-<入站 tag>` 的各入站
  /// 在 selector 里各占自己的一位，选哪个入站就钉死哪个（见
  /// [selectedNodeName]）；以前这里出一个 urltest 组（组名就是节点名，
  /// 组内由 urltest 健康检查自动切入站），已随 0.1.45 撤掉——自动切
  /// 入站只留在“自动选择”里（后台重测改选节点），手动选择不再被它盖掉。
  /// `自动选择` 仍列全部节点自己的 tag。
  static SingboxConfigResult build(
    List<Node> nodes, {
    RoutingMode mode = RoutingMode.rule,
    String? selectedNodeName,
    String? selectedSubscriptionId,
    String? selectedNodeKey,
    // 自动选择模式（0.1.45）：只说明本次选择来自自动选择；DNS 策略
    // 不由它定，只跟选中的节点走（见 [dnsStrategyForSelection]）——
    // follow-up：自动选择选中节点后策略同样跟节点族走，不再默认
    // prefer_ipv6。
    bool autoSelect = false,
    List<CustomRule> customRules = const [],
    String? geoipDbPath,
    String? geositeDbPath,
    bool tunEnabled = false,
    // macOS TUN 变体（0.1.89）：tunEnabled 且本机是 macOS 时
    // 调用方传 true。两处差异：①不写 interface_name（darwin
    // 接口名必须是 utun*，写 tun0 起不来；不写由 sing-box
    // 自动分配 utun 编号）；②route 最前面加 hijack-dns 规则
    // ——系统 DNS 被指到隧道地址 172.19.0.1（助手备份恢复，
    // 见 MacosSystemProxyService.tunDnsServer），查询进隧道
    // 后靠这条接进核心 DNS，不加会被私网旁路直连到隧道
    // 地址无人应答。Windows 不传，行为一字不变。
    bool macosTun = false,
    // Android TUN 变体（0.1.102）：tunEnabled 且本机是 Android 时
    // 调用方传 true。sing-box 1.14.4 在 auto_route 下 dns_mode
    // 缺省即 hijack，libbox 派生 DNS 地址也会经 VPNService
    // addDnsServer 交给系统；这里显式写 hijack 固定语义，并把
    // 应用自带解析器发往任意地址的 53 端口查询接进核心 DNS，
    // 使 DNS 分流、reverse_mapping 与 route 分流保持一致。
    // Windows/macOS 不传，配置不变。
    bool androidTun = false,
    bool lanProxy = false,
    int lanProxyPort = mixedPort,
    String? lanProxyUsername,
    String? lanProxyPassword,
    // 端口跳跃生效端口（0.1.42，②）：去重键→端口，只 HY2/TUIC 用。
    // 平时为空（各节点走主端口）；拨测失败换端口后由核心重建时传进来。
    // 守卫在 [_effectivePort]：节点没有合规跳跃段、或落盘端口落在段外
    // 时一律回主端口，不让脏数据写进配置。
    Map<String, int> hopPortOverrides = const {},
    // 出口优先（0.1.46，P2-5；0.1.47 默认档改成“跟随节点”）：设置页
    // 四档开关，默认 `跟随节点`。只定“没选中节点时”的默认 DNS 策略
    // 与 TUN v6 路由是否启用；选中节点的 DNS 策略仍按
    // [dnsStrategyForSelection] 的顺序算。
    EgressPreference egressPreference = EgressPreference.followNode,
    // 逐节点出口 v6 探测结果（0.1.46，P1-4）：去重键→探测状态，
    // 由 [CoreService.applyNodes] 从落盘结果读出来传进来；空表
    // 表示都没测过（全部未知，按 0.1.45 的逻辑走）。
    Map<String, NodeIPv6Egress> nodeIPv6Egress = const {},
    // 本机有没有全局 IPv6（0.1.46，P1-3）：由 [CoreService.applyNodes]
    // 在生成前调 [deviceHasGlobalIPv6] 测一次传进来；默认 true（沿用
    // 当前行为：TUN `route_address` 不写，默认路由 `::/0` 生效）。
    bool hostHasGlobalIPv6 = true,
  }) {
    final skipped = <String>[];
    String? selectedTag;
    final outbounds = <Map<String, dynamic>>[];
    final usedTags = <String>{};
    final nodeTags = <String>[];
    final keptNodes = <Node>[];

    for (final node in nodes) {
      final tag = _uniqueTag(node.name, usedTags);
      final outbound = _nodeOutbound(
        node,
        tag,
        hopPortOverrides: hopPortOverrides,
      );
      if (outbound == null) {
        skipped.add('${node.name}：${_skipReason(node)}');
        continue;
      }
      usedTags.add(tag);
      nodeTags.add(tag);
      keptNodes.add(node);
      outbounds.add(outbound);
    }

    if (nodeTags.isNotEmpty) {
      // selector 成员（0.1.45：钉死入站）：每个节点自己的出站 tag
      // 各占一位，不再把同节点多入站归成 urltest 组（组内自动切入站
      // 会盖掉用户的选择，见 [selectedNodeName]）。'自动选择' 仍列
      // 全部节点自己的 tag（原有行为，不动）。
      // selector 默认选第一个直连节点，没有直连节点时取第一个节点
      // （面板规则）；选中的节点默认就是它自己的出站 tag。
      final defaultTag = _defaultNodeTag(
        keptNodes,
        nodeTags,
        selectedNodeName: selectedNodeName,
        selectedSubscriptionId: selectedSubscriptionId,
        selectedNodeKey: selectedNodeKey,
      );
      selectedTag = defaultTag;
      outbounds.add({
        'type': 'selector',
        'tag': 'Proxy',
        'outbounds': nodeTags,
        'default': defaultTag,
      });
      outbounds.add({
        'type': 'urltest',
        'tag': tr('自动选择'),
        'outbounds': nodeTags,
        'url': 'http://www.gstatic.com/generate_204',
        'interval': '5m',
      });
    }
    outbounds.add({'type': 'direct', 'tag': 'direct'});
    outbounds.add({'type': 'block', 'tag': 'block'});

    // route 规则与 final 按模式走（见 build 的文档注释）。
    final routeRules = <Map<String, dynamic>>[];
    // 最前面的两条（2026-11-26 0.1.2 根因 R1，顺序即语义，
    // 三种模式都加）：
    // ① sniff：TUN 下流量只有目标 IP，没有域名就没有任何
    //    domain_suffix 规则能命中，全部落到 final=direct 直连
    //    被墙；先嗅探出域名，后面的规则才有东西可匹配；
    // ② 私网旁路：局域网地址直连，不走代理。
    // QUIC 阻断（UDP 443 全部 block）曾经是第 ① 条：0.1.2 有、
    // 0.1.4 删、0.1.5 加回、0.1.6 回滚删掉（见下文 0.1.6 段）。
    //
    // 0.1.3（D 路第 1 步，须真机验证的定罪步骤）：原来第 ③ 条
    // DNS 劫持（{'protocol': 'dns', 'action': 'hijack-dns'}）与
    // TUN 入站的 'dns_mode': 'hijack' 一起删掉——两者是同一机制
    // 的两端，必须一起开关，只去其一更差。D 路沙箱复现不出手机
    // 故障（TUN/UDP 测不到），劫持对是 0.1.2 里唯一同时满足三点
    // 的改动：全模式生效、能杀死一切域名解析、0.1.1 没有它；
    // 真机验证恢复即定罪情况 B，仍断则按 PATCH_NOTES 的预案
    // 第 2 步删 QUIC 阻断、第 3 步删 sniff（不要一次全做完）。
    //
    // 0.1.4（D 路第 2 步，须真机验证的定罪步骤）：删掉原来第 ① 条
    // QUIC 阻断（{'network': 'udp', 'port': 443, 'outbound':
    // 'block'}）——规则与全局两份配置一起删。B 路已核 sing-box
    // 源码：路由规则只对入站连接求值，不可能误伤 HY2 出站自身的
    // UDP 443；沙箱 48 次 curl 也复现不出断网，删与不删在 SOCKS
    // 路径上无差别，只能由真机 A/B 定罪。sniff 是第 3 步，这次
    // 不删（删了规则模式的域规则全部失效，退回 0.1.2 之前的状态），
    // 留待真机验证第 2 步后再定。
    //
    // 0.1.5（把 QUIC 阻断加回来，规则与全局两份配置一起加）：
    // 0.1.4 真机验证（用户 2026-11-26 22:32/22:37）：“有点网络了，
    // 但卡得几乎不能用，YouTube 页面加载不全”，几个节点都一样慢；
    // 0.1.4 诊断包（开关开着）核心 1.14.4-patched、已连接、探活带
    // 真实时间通过、无错误——核心与节点侧已排除，慢在客户端共有
    // 通路。分析员（~/workspace/015-invest/slowness-analysis.md）
    // 定性：0.1.2 的黑断与 0.1.4 的慢是两个故障，黑断元凶是劫持对
    // （微信是 TCP，QUIC 阻断拦不到它），QUIC 阻断在黑断上无辜、
    // 只在“慢”上有嫌疑；P0-1 是 QUIC 走隧道（REALITY/TCP 节点上
    // UDP QUIC 装进 TCP 流＝双重丢包恢复＋队头阻塞；HY2 上 QUIC
    // 套 QUIC＝双重拥塞控制），P0-2 是 sniff 失败→落 final=direct；
    // 加回 QUIC 阻断是唯一同时掐断这两条 YouTube 慢路径的单变量
    // 改动，QUIC 被拦后回落 TCP，而 TCP 出站已被探活验证健康。
    // 实测员（~/workspace/015-invest/sandbox-measurements.md）：
    // 沙箱里隧道不慢（经 reality-443 吞吐中位 9.27 vs 直连 8.81
    // MB/s，比值 1.05）、两路 DoH 都快、sniff 开关无可测代价、
    // QUIC 阻断开/关对 TCP 无影响——节点、REALITY、DNS、sniff
    // 全部洗脱，慢在沙箱测不到的手机侧。弱信号备查：75 次代理
    // curl 里 2 次单次 TLS stall（5.48s、6.02s），直连 15 次里
    // 0 次超 1.03s，样本太少不定罪。
    // 回滚条件：真机验证 0.1.5 后 YouTube 仍卡、微信/百度无改善
    // → 回滚这条规则，进 P1（sniff 诊断，0.1.6 再做），不要叠加
    // 其它改动。其余一切不动：sniff 300ms、私网旁路、两路 DoH、
    // MTU 1500、reverse_mapping、final 全不动；不加回 hijack-dns、
    // 不动 DNS、不动栈、不加 fake-ip。
    //
    // 0.1.6（执行 0.1.5 的回滚条件，规则与全局两份配置一起回滚）：
    // 0.1.5 真机验证结论是 V1 无效而且更差：0.1.4 是“有点网络但
    // 极慢”，0.1.5 是手机全没有网络，关开关即恢复正常。0.1.4→
    // 0.1.5 唯一的变量就是 QUIC 阻断加回——“QUIC 阻断拦不到 TCP
    // 所以黑断上无辜”的判断被推翻（见 ~/workspace/016-invest/
    // mechanism-blackout.md）。0.1.5 诊断包（开关开着，23:24）：
    // 核心 1.14.4-patched、已连接、启动探活通过（23:23:34）、
    // 最近错误无、当前节点测试机-hy2-443-A 延迟 524ms、路由首条
    // QUIC 阻断已在 live 配置里——核心自认完全正常，数据面却
    // 全断且静默无错误，与 0.1.2 的翻版（核心已连接、延迟 604ms、
    // 订阅能更新，仍全断）一致：探活与延迟测的是控制面，数据面
    // 死了核心也不报错。回滚即把本条从前缀拿掉，恢复 0.1.4 的
    // 两条前缀（sniff、私网旁路）；sniff 不动（P1 诊断见
    // ~/workspace/016-invest/p1-sniff.md，0.1.6 不叠加 sniff
    // 改动）；不加回 hijack-dns、不动 DNS、不动栈、不加 fake-ip。
    routeRules.addAll([
      // Android TUN（0.1.102）：系统 DNS 已指向 libbox 派生地址并
      // 在路由规则前进入核心 DNS；应用自带解析器或硬编码公共 DNS
      // 仍会绕过 dns.rules，形成普通 UDP/TCP 53 转发。此规则只按
      // 目的端口接管这类查询，不依赖 sniff，也不阻断 QUIC/UDP 443。
      // 放在私网旁路与自定义域名规则之前，保证银行等国内域名先按
      // geosite-cn 直连解析并写入 reverse_mapping，后续连接再按
      // 同一域名直连；境外域名则按 dns.final 经代理解析。
      if (tunEnabled && androidTun) {'port': 53, 'action': 'hijack-dns'},
      // macOS TUN 的 DNS 劫持（0.1.89，见 macosTun 参数
      // 注释）：放 sniff 之前，DNS 查询先接进核心 DNS，
      // 不被私网旁路送去隧道地址直连。
      if (tunEnabled && macosTun) {'protocol': 'dns', 'action': 'hijack-dns'},
      {'action': 'sniff', 'timeout': '300ms'},
      {'ip_is_private': true, 'outbound': 'direct'},
    ]);
    // 本次选择的 DNS 策略（0.1.45–0.1.47；0.1.60 接入站档位，见
    // [dnsStrategyForSelection]）：只算一次，路由的 v6 拒绝规则与
    // 下面 dns 段的 strategy 共用同一份决策——两者永远一致，不会
    // 出现“DNS 是 ipv4_only、拒绝规则却没写（字面量 v6 目标撞上
    // 去没 v6 的出口一直挂着不回落）”或反过来。拒绝规则当且仅当
    // 策略是 ipv4_only 时写：与 0.1.46 的条件（关闭／探明无 v6）
    // 完全等价，0.1.60 起档位 v4／auto 未确认的 ipv4_only 同样带
    // 上拒绝规则；ipv6_only／prefer_* 时不写（v6 要能流过去）。
    final dnsDecision = dnsStrategyForSelection(
      keptNodes,
      selectedNodeName,
      selectedSubscriptionId: selectedSubscriptionId,
      selectedNodeKey: selectedNodeKey,
      autoSelect: autoSelect,
      egressPreference: egressPreference,
      nodeIPv6Egress: nodeIPv6Egress,
    );
    // v6 拒绝规则（0.1.46，P1-4 / P2-5；0.1.60：条件改成“策略是
    // ipv4_only”，见上）：v6 连接在握手前就 reject，应用立即回落
    // v4。放最前面（sniff 之前）：sniff 会先读域名，读完才匹配后
    // 面的规则，v6 连接走到代理出站才死、浏览器不会回落 v4（0.1.43
    // 全断的机理）。只在有节点且不是直连模式时写：直连模式没有
    // 代理出站，v6 直连不该拦。代价：字面量 IPv6 目标也被拦——但
    // DNS 已是 ipv4_only，应用拿不到 AAAA，实际发起的 v6 连接只剩
    // 字面量 IP，极少。
    if (nodeTags.isNotEmpty &&
        mode != RoutingMode.direct &&
        dnsDecision.strategy == 'ipv4_only') {
      // Android 的 53 端口 DNS 接管必须排在 v6 拒绝之前：应用向
      // IPv6 公共解析器查询时应先进入核心 DNS 并按 ipv4_only
      // 返回 A 记录，而不是被当作普通 IPv6 连接直接拒绝。
      routeRules.insert(tunEnabled && androidTun ? 1 : 0, {
        'ip_version': 6,
        'action': 'reject',
      });
    }
    // 自定义规则插在两条之后、内置规则之前（先命中先走，
    // 用户规则优先于内置规则）；走代理的规则没有节点时不进
    // （没有 Proxy 组可指），直连的照常进。
    for (final rule in customRules) {
      if (!rule.enabled) continue;
      if (rule.action == CustomRuleAction.proxy && nodeTags.isEmpty) {
        continue;
      }
      routeRules.add({
        'domain_suffix': [rule.domain],
        'outbound': rule.action == CustomRuleAction.proxy ? 'Proxy' : 'direct',
      });
    }
    final String routeFinal;
    // 规则模式的 rule_set 段（0.1.36 geoip-cn、0.1.37 geosite-cn）：
    // 有节点且给了库路径时才写；没给路径时不写（builder 是纯函数，
    // 不读盘），final 仍按 fail-closed 走 Proxy（见规则模式分支），
    // 绝不静默回 direct。两项各自独立：只给其中一个路径时只写那一项。
    List<Map<String, dynamic>>? ruleSets;
    switch (mode) {
      case RoutingMode.rule:
        if (nodeTags.isNotEmpty) {
          routeRules.add({
            'domain_suffix': tiktokSuffixes,
            'outbound': 'Proxy',
          });
          routeRules.add({
            'domain_suffix': socialSuffixes,
            'outbound': 'Proxy',
          });
          routeRules.add({
            'domain_suffix': streamSuffixes,
            'outbound': 'Proxy',
          });
          routeRules.add({
            'domain_suffix': ipCheckSuffixes,
            'outbound': 'Proxy',
          });
          routeRules.add({
            'domain_suffix': googleInfraSuffixes,
            'outbound': 'Proxy',
          });
          routeRules.add({
            'domain_suffix': githubInfraSuffixes,
            'outbound': 'Proxy',
          });
        }
        routeRules.add({
          'domain_suffix': ['.cn'],
          'outbound': 'direct',
        });
        // geosite-cn 规则集（0.1.37）：放在 .cn 域名规则之后、
        // geoip-cn 规则之前（见 [geositeDbPath] 的注释）——.cn 域名
        // 先按域名直连，六组白名单域名也先按域名走 Proxy（代理优先，
        // 与 geosite-cn 重叠的 11 处都落在这里），剩下的中国域名再
        // 按 geosite-cn 直连。只在有节点且给了库路径时写，与 geoip
        // 各自独立。
        if (nodeTags.isNotEmpty &&
            geositeDbPath != null &&
            geositeDbPath.isNotEmpty) {
          (ruleSets ??= []).add({
            'tag': 'geosite-cn',
            'type': 'local',
            'format': 'binary',
            'path': geositeDbPath,
          });
          routeRules.add({'rule_set': 'geosite-cn', 'outbound': 'direct'});
        }
        // geoip-cn 规则集（0.1.36）：放在 geosite-cn 之后——中国域名
        // 先按域名直连（哪怕解析到境外 IP），六组白名单域名也先按域名
        // 走 Proxy（哪怕解析到国内 IP）；剩下的才按 IP 归属分：中国
        // IP → direct，其余落 final=Proxy（境外默认走代理，
        // nodeseek.com 这类没进白名单的境外站不再直连撞墙）。
        // 只在有节点且给了库路径时写：没节点时没有 Proxy 组可指、
        // final 本来就是 direct；没给路径时不写 rule_set 段与这条
        // 规则，但 final 仍是 Proxy——中国 IP 会多走代理，不会静默
        // 回直连（fail-closed：缺库的代价是多走代理，不是直连撞墙；
        // 真正缺库时 applyNodes 那层会 loud 失败，见 [GeoipDatabase]）。
        // 0.1.35 的内联 geoip 规则在 sing-box 1.12+ 已作废（见上文
        // [geoipDbPath] 的注释），改走本地二进制 rule_set。
        if (nodeTags.isNotEmpty &&
            geoipDbPath != null &&
            geoipDbPath.isNotEmpty) {
          (ruleSets ??= []).add({
            'tag': 'geoip-cn',
            'type': 'local',
            'format': 'binary',
            'path': geoipDbPath,
          });
          routeRules.add({'rule_set': 'geoip-cn', 'outbound': 'direct'});
        }
        // 有节点时 final=Proxy（境外默认走代理）；无节点时没有 Proxy
        // 组，final 回落 direct（不断核心，与全局模式同一守卫）。
        routeFinal = nodeTags.isNotEmpty ? 'Proxy' : 'direct';
      case RoutingMode.global:
        // 全部走代理：无规则，final 指 Proxy；无节点时没有 Proxy 组，
        // final 回落 direct（不断核心）。
        routeFinal = nodeTags.isNotEmpty ? 'Proxy' : 'direct';
      case RoutingMode.direct:
        // 全部直连：无规则，final = direct。
        routeFinal = 'direct';
    }

    // DNS 规则的解析路径按模式走：规则模式 `.cn` 直连解析、TikTok /
    // 社交 / 流媒体 / 测 IP / Google 基础域走代理 DNS；全局模式
    // 全部走代理 DNS；直连模式全部走直连解析。
    // `.cn` 恒走直连解析（2026-11-26 0.1.2 全局慢 P1-1：全局
    // 模式 `.cn` 也走直连解析；route final 仍为 Proxy，
    // `dns.final` 仍为 dns-proxy，变的只是 `.cn` 的解析路径）。
    final String cnDnsServer = 'dns-direct';
    final String proxyDnsServer = mode == RoutingMode.direct
        ? 'dns-direct'
        : 'dns-proxy';

    // 自定义规则的 DNS 映射插在最前面（只按动作分，不按模式分：
    // 用户明确说走代理的域名就走代理 DNS、说直连的就走直连 DNS，
    // 哪怕当前是全局或直连模式——那正是自定义规则存在的意义）。
    // 走代理的自定义规则没有节点时同样不进（dns-proxy 的 detour
    // 指不到 Proxy 组；规则写进去也不会炸，但解析路径会与 route
    // 不一致，故跳过）。
    final dnsRules = <Map<String, dynamic>>[];
    for (final rule in customRules) {
      if (!rule.enabled) continue;
      if (rule.action == CustomRuleAction.proxy && nodeTags.isEmpty) {
        continue;
      }
      dnsRules.add({
        'domain_suffix': [rule.domain],
        'server': rule.action == CustomRuleAction.proxy
            ? 'dns-proxy'
            : 'dns-direct',
      });
    }
    dnsRules.addAll([
      {
        'domain_suffix': ['.cn'],
        'server': cnDnsServer,
      },
      {'domain_suffix': tiktokSuffixes, 'server': proxyDnsServer},
      {'domain_suffix': ipCheckSuffixes, 'server': proxyDnsServer},
      // 社交与流媒体的 DNS 必须与 route 同路（都走代理）：
      // 之前 DNS 规则里没有这两组，它们落到 final 上走直连解析，
      // route 却把流量指给 Proxy——DNS 死在直连上，代理的流量
      // 拿不到地址，YouTube / Facebook 这类站开着开关也打不开。
      {'domain_suffix': socialSuffixes, 'server': proxyDnsServer},
      {'domain_suffix': streamSuffixes, 'server': proxyDnsServer},
      {'domain_suffix': googleInfraSuffixes, 'server': proxyDnsServer},
    ]);

    // geosite-cn 的 DNS 规则（0.1.37）：放在六组之后（代理组优先，
    // 与 route 同序），中国域名走 dns-direct 解析，不再经代理 DNS
    // 拿境外 CDN IP（见 [geositeDbPath] 的注释——淘宝／京东慢的根因）。
    // 只在规则模式有节点且给了库路径时写（与 route 的 geosite-cn
    // 规则同条件：rule_set 没声明时 DNS 里也不能引用它）；全局／直连
    // 模式不写（全局的 DNS final 已是 dns-proxy，直连全部 dns-direct）。
    if (mode == RoutingMode.rule &&
        nodeTags.isNotEmpty &&
        geositeDbPath != null &&
        geositeDbPath.isNotEmpty) {
      dnsRules.add({'rule_set': 'geosite-cn', 'server': 'dns-direct'});
    }

    // TUN 的 v6 路由（0.1.46，P1-3 / P2-5）：本机没有全局 IPv6、或
    // 出口优先是“关闭（仅 IPv4）”时，不下发 v6 默认路由——只写 v4
    // 两段（`0.0.0.0/1`、`128.0.0.0/1`，与文档示例同款分半写法，
    // 不替换系统默认路由）。有全局 v6 且没关 v6 时不写 route_address，
    // 沿用 sing-box 默认（`0.0.0.0/0` + `::/0`，0.1.45 的真机行为
    // 不动）。TUN 地址本身恒为双段（见 TUN 入站注释）：只断路由不删
    // 地址，v6 流量仍进隧道、由路由规则处理，不绕过隧道直连泄漏。
    final tunIPv6RoutesEnabled =
        hostHasGlobalIPv6 && egressPreference != EgressPreference.ipv4Only;

    return SingboxConfigResult(
      skipped: skipped,
      selectedTag: selectedTag,
      config: {
        'log': {'level': 'info'},
        'dns': {
          'servers': [
            {
              'tag': 'dns-direct',
              'type': 'https',
              // 直连解析走阿里云 DoH（223.5.5.5，IP 直连、无需先解析
              // 服务器域名）：之前是 1.1.1.1，国内直连境外解析被拦，
              // .cn 解析与 dns.google 的引导解析都死在这里。
              'server': '223.5.5.5',
              'server_port': 443,
              'path': '/dns-query',
              // 直连解析不写 detour：detour 指到 direct 出站时 1.14.4
              // 启动即报 "detour to an empty direct outbound makes no
              // sense"（真机 1.14.4 run 实测）；不写 detour 默认就是直连。
            },
            {
              'tag': 'dns-proxy',
              'type': 'https',
              // 服务器必须写 IP 不能写域名：之前是 dns.google，解析它
              // 本身要走 default_domain_resolver（dns-direct）；直连
              // 解析一死，代理 DNS 跟着死，TikTok / 测 IP 的 DNS 全灭。
              // 8.8.8.8 经 detour Proxy 出站建连，不需要本地先解析。
              'server': '8.8.8.8',
              'server_port': 443,
              'path': '/dns-query',
              // 代理 DNS 走 selector 出站。注意 detour 填的是出站 tag，
              // 必须与 selector 的 tag `Proxy` 逐字一致；面板 1.3.37
              // 写的是小写 `proxy`，没有这个 tag 的出站，run 时报
              // "outbound detour not found: proxy"。节点为空时没有
              // Proxy 组，detour 也不写。
              if (nodeTags.isNotEmpty) 'detour': 'Proxy',
            },
          ],
          'rules': dnsRules,
          // sing-box 没有 DNS 服务器间的自动故障转移；final 是规则都
          // 不命中时的解析路径：有节点且不是直连模式时走代理 DNS，
          // 否则走直连解析（见 build 的文档注释）。
          // 之前 final 是 DoT 8.8.8.8:853 直连——国内直连 8.8.8.8
          // 被拦，未列入规则的域名（包括测速地址 www.gstatic.com）
          // 全部解析失败：开关开着没网络、测速全红点的根因。
          'final': mode != RoutingMode.direct && nodeTags.isNotEmpty
              ? 'dns-proxy'
              : 'dns-direct',
          // 解析策略（0.1.45：跟选中入站的地址族走；0.1.46：再叠加
          // 出口优先开关与逐节点探测结果；0.1.47：开关改真覆盖，默认
          // 档改成“跟随节点”，见 [dnsStrategyForSelection]；0.1.60：
          // 再叠加入站出口 IP 版本档位）：选中节点已知无 v6 出口、
          // 或出口优先是“关闭（仅 IPv4）”、或档位是 v4／auto 未确认
          // 时 `ipv4_only`（AAAA 空答）；档位是 v6 时 `ipv6_only`
          //（只回 AAAA）；档位 auto 且探明有 v6 时 `prefer_ipv6`；
          // 显式优先档按开关覆盖；默认档跟节点族走；没选中时按开关
          //（默认档 → `prefer_ipv4`）。与路由的 v6 拒绝规则共用
          // [dnsDecision]，同一份决策，不另算。
          // 0.1.41：域名型 v6 节点要回 AAAA 记录；只回 A 的域名
          // 照常用 A，v4 节点不受影响。
          // 0.1.54：-v6 域名型出站的解析不再指望全局策略——
          // [_nodeOutbound] 只给 -v6 出站挂 ipv6_only 的
          // domain_resolver，各测各的通道；v4 出站服务器是节点
          // IP，不走 DNS；全局策略只管选中节点流量。
          'strategy': dnsDecision.strategy,
          // 反向映射（2026-11-26 0.1.2 根因 R1）：TUN 下只有目标
          // IP 时，靠反向映射把解析过的域名找回来，route 的
          // domain_suffix 规则才能命中。
          'reverse_mapping': true,
        },
        'inbounds': [
          {
            'type': 'mixed',
            'tag': 'mixed-in',
            'listen': lanProxy ? '0.0.0.0' : '127.0.0.1',
            'listen_port': lanProxyPort,
            // 鉴权（0.1.14）：账号密码都有才写 users，缺一个都不写。
            if (lanProxy &&
                lanProxyUsername != null &&
                lanProxyUsername.isNotEmpty &&
                lanProxyPassword != null &&
                lanProxyPassword.isNotEmpty)
              'users': [
                {'username': lanProxyUsername, 'password': lanProxyPassword},
              ],
          },
          // TUN 入站（切片 6，tunEnabled 时才写）：系统级 TUN 接管
          // 流量，自动路由；不写时就是原来的 mixed 入站。
          // 注意 run 冒烟只跑 tun 关闭的配置：tun 入站启动时要建
          // TUN 设备，没权限的机器上会失败，真机再验。
          //
          // 0.1.10：TUN 栈改成 `gvisor`（单变量，TUN 路径只改这一处）。
          // 0.1.9 死态诊断包已定案：核心是好的（DNS 两路通、探活通、
          // 微信/QQ 的包已到核心），死的是 TUN 到 App 的回包——App
          // 的包到了核心但响应回不来（全局与规则都整机没网、关开关
          // 马上恢复）。system 栈（默认 mixed 的 TCP 一半）的回包链
          // 是：内核 TCP 监听器发包 → 内核路由进 tun0 → sing-tun
          // NAT LookupBack 改写 → 写回 TUN fd → 内核本地投递给
          // App；这条链全程依赖内核路由与 NAT 会话，在这台小米上
          // 断了（0.1.6 同配置能跑、0.1.8/0.1.9 不能，状态相关）。
          // gvisor 栈把 TCP 全收进用户态 netstack 处理：没有内核
          // 监听器、没有 NAT 改写，响应直接由 sing-tun 写回 TUN
          // fd，整条脆弱链一次绕过。UDP 本来就走 gvisor（mixed
          // 的 UDP 一半），且 libbox 以 with_gvisor 编译（三种栈
          // 都已编进二进制，不用重编）。
          //
          // 为什么现在能写 stack（2026-11-26 的禁令已解除）：
          // 插件内置 schema 的 tun 分支本来就没有 `stack` 属性且
          // `additionalProperties: false`，写了就被 Dart 校验以
          // "Additional property stack is not allowed" 拒掉；0.1.10
          // 把上游 option/tun.go:52 的 Stack 字段（enum
          // system,gvisor,mixed）补进本地 schema 快照
          // （singbox_schema.json），再用 gen_models.dart 重生成
          // TunInbound 模型（+ build_runner 重生成 .g.dart），
          // 校验放行后 builder 才能写。只动这三件套，不动别的。
          if (tunEnabled)
            {
              'type': 'tun',
              'tag': 'tun-in',
              // macOS 不写接口名（0.1.89，见 macosTun 注释）：
              // darwin 只认 utun*，不写自动分配。
              if (!macosTun) 'interface_name': 'tun0',
              // MTU 1500（2026-11-26 二轮修复：之前是 9000，远高于
              // 手机物理 MTU 约 1500，大包分片/黑洞风险；拨测不走
              // TUN 所以它不是拨测全灭的主因，只是叠加因素，顺手修）。
              'mtu': 1500,
              // 0.1.45 follow-up：TUN 地址加回 v4＋v6 两段（0.1.43 的值）。
              // 0.1.44 回滚到只有 v4 一段后，应用的 v6 流量根本进不
              // 了隧道，浏览器查 IP 全显示 v4（0.1.44 上选 v6 入站，
              // checkmyip / whoer / ipinfo / browserleaks 四个站全
              // 是 v4；两台节点 v6 出站当场验过没问题，服务器侧没坏）。
              // 0.1.43 全断的根因不是 TUN v6 本身，而是当时 DNS 写
              // 死 prefer_ipv6、v6 流量不分节点全进隧道、撞上无 v6
              // 的节点（如 9929，服务器侧报 `network is unreachable`）；
              // 0.1.45 的 DNS 跟随就是 guard——选 v4 入站时 DNS 是
              // prefer_ipv4，应用只解析 v4，不会有 v6 流量进隧道；
              // 选 v6 入站才解析 v6。TUN 常驻双地址（全系统的门，不跟
              // 入站切换），DNS 决定每个目标先试哪个族。
              'address': ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
              'stack': 'gvisor',
              'auto_route': true,
              'strict_route': true,
              // 0.1.46，P1-3 / P2-5：本机无全局 v6、或出口优先是
              // “关闭（仅 IPv4）”时只写 v4 两段路由，不下发 v6 默认
              // 路由（见 build 开头的 `tunIPv6RoutesEnabled`）。
              if (!tunIPv6RoutesEnabled)
                'route_address': ['0.0.0.0/1', '128.0.0.0/1'],
              // Android 显式固定 dns_mode（0.1.102）：1.14.4 在
              // auto_route 下缺省已是 hijack，显式写入避免依赖
              // 缺省值；libbox 据此给出派生 DNS 地址，VPNService
              // 再经 addDnsServer 交给 Android 系统解析器。其他
              // 平台不写，保持原配置。
              if (androidTun) 'dns_mode': 'hijack',
            },
        ],
        'outbounds': outbounds,
        // route：0.1.9 只加 `auto_detect_interface: true`（单变量，
        // 其余一行不动：不加 `default_interface` /
        // `override_android_vpn` / 出站 `bind_interface`，不改
        // sniff/DNS/MTU/栈、不加回 QUIC 阻断、不动 HY2 出站）。
        //
        // 为什么加（2026-11-27，016 机制报告已证，0.1.8 真机又把
        // Brutal 与节点双双脱罪，TUN 环路黑断成头号嫌疑）：
        // - `route/network.go:73-74` 的 guard 是
        //   `options.AutoDetectInterface && !(C.IsLinux || C.IsDarwin
        //   || C.IsWindows)`，而 `constant/os.go:23` 规定
        //   `IsLinux = goos.IsLinux == 1 || goos.IsAndroid == 1`——
        //   Android 上 `C.IsLinux` 为真，guard 不触发，写了不报错。
        //   2026-11-26 二轮修复的注释把 `goos.IsLinux`（Android 上
        //   为 0）与 `constant.IsLinux`（Android 上为真）混为一谈，
        //   “Android 上开就会报错”是错的，本次一并纠正。
        // - 写上后 `NewNetworkManager` 挂载 `ProtectFunc()`：拨号走
        //   `protect(fd)` 绕过 TUN（`common/dialer/default.go:105-127`，
        //   只在 `AutoDetectInterface()` 为真时挂载；Kotlin 侧
        //   `PlatformInterfaceWrapper.usePlatformAutoDetectInterfaceControl()
        //   = true`，`VPNService.autoDetectInterfaceControl` 即
        //   `protect(fd)`）。`addDisallowedApplication` 仍保留作
        //   插件层隔离，两道隔离并存。
        //
        // 残余风险（已复核，任务书原说法有误，此处以源码为准）：
        // - libbox 侧 `platformInterfaceWrapper
        //   .UsePlatformDefaultInterfaceMonitor()` 恒为 true
        //   （`experimental/libbox/service.go:107`），所以
        //   `NewNetworkManager` 走平台监视器分支
        //   （`platformDefaultInterfaceMonitor`，`monitor.go`），
        //   不走 `tun.NewNetworkUpdateMonitor` →
        //   `NewDefaultInterfaceMonitor` 分支——任务书说的“插件侧未实现”
        //   不成立；那条分支只在非 libbox 的独立 sing-box 上才走，
        //   且 `sing-tun` 的 `NewDefaultInterfaceMonitor`
        //   （`monitor_shared.go:58`）本身恒返回成功，不会报
        //   `auto_detect_interface unsupported on current platform`。
        // - 真正的残余风险在平台分支：`platformDefaultInterfaceMonitor
        //   .Start()` 调 Kotlin 的 `StartDefaultInterfaceMonitor`，
        //   若该回调在真机上建不起来/不回调，核心启动即失败——
        //   `sing-box check` 验不到这一层（check 不启动监视器），
        //   真机启动才是最终裁决；0.1.9 的采样时序会把它记下来
        //   （核心起不来 → 无采样、诊断包印“无”）。
        // - 另：`NewNetworkUpdateMonitor` 在 Android 上若被走到，
        //   netlink 被禁会直接报 `ErrNetlinkBanned`；libbox 路径下
        //   走不到它，记在这里防以后有人换路径时踩坑。
        'route': {
          // geoip 与 geosite 的 rule_set 段（0.1.36/0.1.37）：只在规则
          // 模式有节点且给了库路径时写（见上文 ruleSets）；本地二进制
          // 规则集，不写 download_url / download_detour——库由应用自己
          // 打包与更新，核心不下载。
          'rule_set': ?ruleSets,
          'auto_detect_interface': true,
          'rules': routeRules,
          'final': routeFinal,
          'default_domain_resolver': 'dns-direct',
        },
        'experimental': {
          'clash_api': {'external_controller': clashApiAddress, 'secret': ''},
        },
      },
    );
  }

  /// 节点名去重：重名加 ` (2)` / ` (3)`……（面板订阅的同名改写规则）。
  static String _uniqueTag(String name, Set<String> used) {
    if (!used.contains(name)) return name;
    var i = 2;
    while (used.contains('$name ($i)')) {
      i++;
    }
    return '$name ($i)';
  }

  /// selector 的默认节点：[selectedNodeName] 给了且在配置里时用它；
  /// 否则第一个直连节点，没有直连节点时取第一个节点。
  /// [keptNodes] 与 [nodeTags] 一一对应（跳过的节点不在其中）。
  static Node? _selectedNode(
    List<Node> nodes,
    String? selectedNodeName, {
    String? selectedSubscriptionId,
    String? selectedNodeKey,
  }) {
    if (selectedNodeKey != null) {
      for (final node in nodes) {
        if ((node.dedupKey == selectedNodeKey ||
                node.originDedupKey == selectedNodeKey) &&
            (selectedSubscriptionId == null ||
                node.subscriptionId == selectedSubscriptionId)) {
          return node;
        }
      }
    }
    if (selectedNodeName != null) {
      if (selectedSubscriptionId != null) {
        for (final node in nodes) {
          if (node.name == selectedNodeName &&
              node.subscriptionId == selectedSubscriptionId) {
            return node;
          }
        }
      }
      for (final node in nodes) {
        if (node.name == selectedNodeName) return node;
      }
    }
    return null;
  }

  static String _defaultNodeTag(
    List<Node> keptNodes,
    List<String> nodeTags, {
    String? selectedNodeName,
    String? selectedSubscriptionId,
    String? selectedNodeKey,
  }) {
    final selected = _selectedNode(
      keptNodes,
      selectedNodeName,
      selectedSubscriptionId: selectedSubscriptionId,
      selectedNodeKey: selectedNodeKey,
    );
    if (selected != null) {
      return nodeTags[keptNodes.indexOf(selected)];
    }
    for (var i = 0; i < keptNodes.length; i++) {
      if (keptNodes[i].source == NodeSource.direct) return nodeTags[i];
    }
    return nodeTags.first;
  }

  /// 默认节点名（与 selector 默认选择同一条规则）：第一个直连节点，
  /// 没有直连节点时取第一个能生成出站的节点，都没有时返回 null。
  /// 首页“当前节点”与节点页“使用中”都认这个，不各写各的规则。
  static String? defaultNodeName(List<Node> nodes) {
    Node? first;
    for (final node in nodes) {
      if (_nodeOutbound(node, node.name) == null) continue;
      first ??= node;
      if (node.source == NodeSource.direct) return node.name;
    }
    return first?.name;
  }

  /// 选中节点的出口 v6 探测状态（0.1.46，P1-4）。
  ///
  /// 按去重键在 [nodeIPv6Egress] 里查；没选中、名字不在列表里、
  /// 或没测过时返回 [NodeIPv6Egress.unknown]。
  static NodeIPv6Egress selectedNodeIPv6Egress(
    List<Node> nodes,
    String? selectedNodeName,
    Map<String, NodeIPv6Egress> nodeIPv6Egress, {
    String? selectedSubscriptionId,
    String? selectedNodeKey,
  }) {
    final node = _selectedNode(
      nodes,
      selectedNodeName,
      selectedSubscriptionId: selectedSubscriptionId,
      selectedNodeKey: selectedNodeKey,
    );
    if (node == null) return NodeIPv6Egress.unknown;
    return nodeIPv6Egress[node.dedupKey] ?? NodeIPv6Egress.unknown;
  }

  /// 本次选择对应的 DNS 解析策略与决策来源（0.1.45：选哪个入站就走
  /// 哪个；0.1.46：再叠加出口优先开关与逐节点探测结果；0.1.47：
  /// 开关改真覆盖，默认档改成“跟随节点”，并把来源一起返回——设置
  /// 页“当前解析策略”那行要写明来源，不只给一个 `prefer_ipv4`
  /// 让人猜；测速批内判断“当前策略是不是 ipv4_only”也用同一
  /// 次决策，不另算；0.1.60：再叠加入站“出口 IP 版本”档位——
  /// 面板随订阅下发的 `egress_ip_version`（见 [Node.egressIpVersion]，
  /// 契约见 `031-invest/060-changes.md`）。
  ///
  /// 决策顺序（先命中的为准）：
  /// 1. 出口优先是“关闭（仅 IPv4）”→ `ipv4_only`（AAAA 空答），
  ///    来源 [DnsStrategySource.disabled]；
  /// 2. 选中节点已知无 v6 出口（P1-4 探测，实测结论）→ `ipv4_only`，
  ///    来源 [DnsStrategySource.forcedNoIPv6]（硬保护，防 0.1.43
  ///    复发，与开关无关——哪怕开关拨到“IPv6 优先”也不放行；0.1.60
  ///    起同样压过入站档位的 v6：档位是管理员的断言，探测是实测
  ///    结论，断言撞上实测时信实测——档位 v6＋实测无 v6 时给
  ///    `ipv4_only` 只会让 v4 经同一条上游走（不漏节点 IP），
  ///    而给 `ipv6_only` 只会全黑（只有 AAAA、v6 又连不上，
  ///    没有 A 可回落）；且 noIPv6 每次测速都重测，结论翻了就
  ///    自动回到 `ipv6_only`，不会锁死）；
  /// 3. 选中节点档位是 v4 → `ipv4_only`，来源
  ///    [DnsStrategySource.egressIpVersion]（管理员定的逐入站档位，
  ///    比全局优先档更具体，所以压过步骤 4–5；不压步骤 1–2）；
  /// 4. 选中节点档位是 v6 → `ipv6_only`（只回 AAAA），来源
  ///    [DnsStrategySource.egressIpVersion]；
  /// 5. 选中节点档位是 auto → 跟随能力：探明有 v6 时 `prefer_ipv6`
  ///   （v6 优先、v4 回落仍走同一条上游，不漏；不用 `ipv6_only`，
  ///    契约只钉了“未确认时按 ipv4_only”，有 v6 时留 v4 回落更
  ///    稳，且与全局“IPv6 优先”档同款策略值），来源
  ///    [DnsStrategySource.egressIpVersion]；未确认（没测过）时
  ///    `ipv4_only`，来源同上——fail-closed：没证明有 v6 之前
  ///    不发 AAAA（2026-12-10 的故障就是没测过时默认发了 AAAA，
  ///    应用去撞不支持 v6 的上游全灭）；
  /// 6. 没有档位（老面板／第三方订阅）→ 走 0.1.47 的老顺序：
  ///    显式“IPv4 优先”→ `prefer_ipv4`、显式“IPv6 优先”→
  ///    `prefer_ipv6`，来源 [DnsStrategySource.preference]（真覆盖）；
  ///    默认档“跟随节点”→ 跟选中入站的族走（v6 入站 `prefer_ipv6`，
  ///    没选中节点时默认 `prefer_ipv4`），来源
  ///    [DnsStrategySource.followNode]；v4 入站再看探测结果
  ///    （0.1.61 Bug 1，fail-closed）：探明有 v6 时 `prefer_ipv4`
  ///    （族决定，v6 通就先试哪个都行），没测过时 `ipv4_only`
  ///    （没证明有 v6 之前不发 AAAA——`prefer_ipv4` 仍回 AAAA，
  ///    安卓 Chrome 拿到 AAAA 先试 v6，撞上没 v6 的出口而死、不
  ///    回落 v4；探明无 v6 时步骤 2 已回 `ipv4_only`）。
  ///
  /// 注意（0.1.46 核实）：DNS 规则在 sing-box 1.14.4 里没有
  /// `strategy` 字段（本地 schema 快照），“按出站写 ipv4_only”
  /// 写不出来；这里用全局 `dns.strategy` 实现——0.1.45 起 selector
  /// 已钉死，全部代理流量只走选中节点，全局策略在效果上就是选中
  /// 节点的策略。档位只影响选中节点的策略，不改全局默认值：没选
  /// 中节点、或选中节点没有档位时，上面步骤 3–5 全跳过，老行为
  /// 一字不动——别的节点／订阅／-v6 链接不受影响。
  ///
  /// [autoSelect] 保留只为调用点兼容，不再影响结果（0.1.45 第一版
  /// 曾用它短路回 prefer_ipv6，follow-up 撤掉——自动选择本身不表达
  /// v4/v6 偏好，但选中节点本身表达了）。
  ///
  /// v6 判定复用 [isIPv6Node]（地址含 `:`，或名字含 `-v6-`）：
  /// 面板出的 v6 链接 server 是域名＋AAAA，不是字面量 v6 地址，
  /// 只认地址会漏掉全部 v6 链接。
  static ({String strategy, DnsStrategySource source}) dnsStrategyForSelection(
    List<Node> nodes,
    String? selectedNodeName, {
    String? selectedSubscriptionId,
    String? selectedNodeKey,
    bool autoSelect = false,
    EgressPreference egressPreference = EgressPreference.followNode,
    Map<String, NodeIPv6Egress> nodeIPv6Egress = const {},
  }) {
    if (egressPreference == EgressPreference.ipv4Only) {
      return (strategy: 'ipv4_only', source: DnsStrategySource.disabled);
    }
    if (selectedNodeName != null) {
      if (selectedNodeIPv6Egress(
            nodes,
            selectedNodeName,
            nodeIPv6Egress,
            selectedSubscriptionId: selectedSubscriptionId,
            selectedNodeKey: selectedNodeKey,
          ) ==
          NodeIPv6Egress.noIPv6) {
        return (strategy: 'ipv4_only', source: DnsStrategySource.forcedNoIPv6);
      }
      final egressIpVersion = selectedNodeEgressIpVersion(
        nodes,
        selectedNodeName,
        selectedSubscriptionId: selectedSubscriptionId,
        selectedNodeKey: selectedNodeKey,
      );
      if (egressIpVersion == EgressIpVersion.v4) {
        return (
          strategy: 'ipv4_only',
          source: DnsStrategySource.egressIpVersion,
        );
      }
      if (egressIpVersion == EgressIpVersion.v6) {
        return (
          strategy: 'ipv6_only',
          source: DnsStrategySource.egressIpVersion,
        );
      }
      if (egressIpVersion == EgressIpVersion.auto) {
        if (selectedNodeIPv6Egress(
              nodes,
              selectedNodeName,
              nodeIPv6Egress,
              selectedSubscriptionId: selectedSubscriptionId,
              selectedNodeKey: selectedNodeKey,
            ) ==
            NodeIPv6Egress.hasIPv6) {
          return (
            strategy: 'prefer_ipv6',
            source: DnsStrategySource.egressIpVersion,
          );
        }
        return (
          strategy: 'ipv4_only',
          source: DnsStrategySource.egressIpVersion,
        );
      }
      if (egressPreference == EgressPreference.preferIPv4) {
        return (strategy: 'prefer_ipv4', source: DnsStrategySource.preference);
      }
      if (egressPreference == EgressPreference.preferIPv6) {
        return (strategy: 'prefer_ipv6', source: DnsStrategySource.preference);
      }
      final selectedNode = _selectedNode(
        nodes,
        selectedNodeName,
        selectedSubscriptionId: selectedSubscriptionId,
        selectedNodeKey: selectedNodeKey,
      );
      if (selectedNode != null) {
        final node = selectedNode;
        {
          if (isIPv6Node(node)) {
            return (
              strategy: 'prefer_ipv6',
              source: DnsStrategySource.followNode,
            );
          }
          // v4 节点、无档位（0.1.61 Bug 1，fail-closed）：没证明
          // 有 v6 之前不发 AAAA——`prefer_ipv4` 仍回 AAAA，安卓
          // Chrome 拿到 AAAA 先试 v6，撞上没 v6 的出口（上游）而
          // 死、不回落 v4，浏览全灭；测延迟走 sing-box 自身拨号、
          // 优先 v4，能通。探明有 v6 时仍是 `prefer_ipv4`（族决定，
          // v6 通就先试哪个都行）；探明无 v6 时步骤 2 已回
          // `ipv4_only`，不到这里。
          if (selectedNodeIPv6Egress(
                nodes,
                selectedNodeName,
                nodeIPv6Egress,
                selectedSubscriptionId: selectedSubscriptionId,
                selectedNodeKey: selectedNodeKey,
              ) ==
              NodeIPv6Egress.hasIPv6) {
            return (
              strategy: 'prefer_ipv4',
              source: DnsStrategySource.followNode,
            );
          }
          return (strategy: 'ipv4_only', source: DnsStrategySource.followNode);
        }
      }
    }
    return (
      strategy: egressPreference == EgressPreference.preferIPv6
          ? 'prefer_ipv6'
          : 'prefer_ipv4',
      source: egressPreference == EgressPreference.followNode
          ? DnsStrategySource.followNode
          : DnsStrategySource.preference,
    );
  }

  /// 选中节点的“出口 IP 版本”档位（0.1.60）。
  ///
  /// 与 [selectedNodeIPv6Egress] 同款查法（按名字找节点）；没选中、
  /// 名字不在列表里、或订阅没带档位时返回 null（没有档位）。
  static EgressIpVersion? selectedNodeEgressIpVersion(
    List<Node> nodes,
    String? selectedNodeName, {
    String? selectedSubscriptionId,
    String? selectedNodeKey,
  }) {
    return _selectedNode(
      nodes,
      selectedNodeName,
      selectedSubscriptionId: selectedSubscriptionId,
      selectedNodeKey: selectedNodeKey,
    )?.egressIpVersion;
  }

  /// 节点在配置里的出站 tag（测速认这个 tag，不是节点名）；
  /// 该节点生成时会被跳过（未知协议、缺 UUID、grpc 等）时返回 null，
  /// 测速方把它当“测速失败”标灰，不要拿名字去调 delay 接口
  /// （核心里根本没有这个出站，调了也只是 404）。
  ///
  /// 去重规则与 [build] 完全一致（重名加 ` (2)` 后缀，按列表顺序），
  /// 所以同一个列表算出来的 tag 与配置里的 tag 一一对应。
  /// [target] 必须是 [nodes] 里的同一个对象（按 identity 认）。
  ///
  /// 测速调 delay 接口用节点自己的 tag。0.1.45 起它与
  /// [selectorTagForNode] 是一回事（见下）。
  static String? tagForNode(List<Node> nodes, Node target) {
    for (final entry in _nodeTagEntries(nodes)) {
      if (identical(entry.node, target)) return entry.ownTag;
    }
    return null;
  }

  /// 节点在 selector `Proxy` 里占的那一位 tag（切换节点与落盘默认
  /// 选择认这个）；该节点生成时会被跳过时返回 null。
  ///
  /// 0.1.45 起就是 [tagForNode] 的出站 tag：selector 里每条入站各占
  /// 自己的一位，不再有组 tag。以前成组节点在 selector 里只占组 tag
  /// 一位，拿自身 tag 去 PUT `/proxies/Proxy` 时 Clash API 回 400
  /// "Selector update error: not found"（真 sing-box 1.14.4 实测），
  /// 那是开着开关切节点报“核心没有响应”的旧根因；组撤掉后不再有
  /// 这回事。
  static String? selectorTagForNode(List<Node> nodes, Node target) =>
      tagForNode(nodes, target);

  /// （节点，出站 tag）二元组：与 [build] 同一套去重规则（重名加
  /// ` (2)`），[tagForNode] 与 [selectorTagForNode] 都从这里取，
  /// 算出来的 tag 不会与配置脱节。跳过的节点不在其中；
  /// [Node] 按 identity 认。
  static List<({Node node, String ownTag})> _nodeTagEntries(List<Node> nodes) {
    final usedTags = <String>{};
    final keptNodes = <Node>[];
    final nodeTags = <String>[];
    for (final node in nodes) {
      final tag = _uniqueTag(node.name, usedTags);
      if (_nodeOutbound(node, tag) == null) continue;
      usedTags.add(tag);
      keptNodes.add(node);
      nodeTags.add(tag);
    }
    return List.generate(
      keptNodes.length,
      (i) => (node: keptNodes[i], ownTag: nodeTags[i]),
    );
  }

  /// 只给 -v6 域名型出站挂解析器（0.1.54）。
  ///
  /// -v6 链接的服务器是域名（面板 backendInboundV6Link：host 用域名
  /// ＋AAAA 路线），挂 `{server: dns-direct, strategy: ipv6_only}`，
  /// 要么拨 v6、要么诚实失败，不回落 A——彻底跟全局 dns.strategy
  /// 脱钩（全局策略只跟选中节点走，测速量单点／批量／组扫测的却是
  /// 全部节点）。
  ///
  /// v4 出站不挂：v4 链接（-A）的服务器一律是节点 IP（面板
  /// backendInboundLink 用 node.Address；HY2 的 -A 链接里域名只作
  /// SNI、不解析），根本没有域名型的 v4 出站，v4 拨号不走 DNS。
  /// 字面量 IP 的出站也不解析，不用挂。
  ///
  /// 对象式 `{server: dns-direct, strategy: ipv6_only}`：复用一直
  /// 都在的直连 DoH（223.5.5.5），只给这次解析强制族策略。为什么不
  /// 用单独的 `dns-v6` 服务器：sing-box 1.14.4 的 DNS 服务器没有
  /// `strategy` 字段（schema 十四个变体全无；真机 `sing-box check`
  /// 亲测 `dns.servers[1].strategy: json: unknown field "strategy"`，
  /// rc=1）。对象式 domain_resolver 的 `strategy`（DomainStrategy，
  /// 含 ipv4_only／ipv6_only）才是 1.14.4 认的出站级解析策略；
  /// 字符串式只挂 tag、不改策略，治不了本案。
  /// TLS 的 SNI 仍是域名本身（见 [_tlsObject]），挂解析器不影响
  /// 证书校验。
  static Map<String, dynamic>? _v6DomainResolver(Node node) {
    if (!isIPv6Node(node)) return null;
    if (_isIpLiteral(node.address)) return null;
    return {'server': 'dns-direct', 'strategy': 'ipv6_only'};
  }

  /// 是不是 IP 字面量（v4 点分十进制，或含 `:` 的 v6 字面量）；
  /// 不是就是域名，须走 DNS 解析。
  static bool _isIpLiteral(String address) {
    if (address.contains(':')) return true;
    return RegExp(r'^(\d{1,3}\.){3}\d{1,3}$').hasMatch(address);
  }

  /// 单个节点转出站；转不了返回 null（原因见 [_skipReason]）。
  /// [hopPortOverrides]（0.1.42，②）：去重键→生效端口，只 HY2/TUIC
  /// 用（见 [_effectivePort] 的守卫）；其余协议即使传了也忽略。
  static Map<String, dynamic>? _nodeOutbound(
    Node node,
    String tag, {
    Map<String, int> hopPortOverrides = const {},
  }) {
    final credential = node.uuidOrPassword;
    if (credential == null || credential.isEmpty) return null;
    // VLESS/VMess/Trojan 用传输对象；grpc 暂不支持（节点模型没有
    // service_name），不要静默当成裸 TCP——直接跳过节点。
    if ((node.protocol == NodeProtocol.vless ||
            node.protocol == NodeProtocol.vmess ||
            node.protocol == NodeProtocol.trojan) &&
        !_transportSupported(node)) {
      return null;
    }
    final outbound = switch (node.protocol) {
      NodeProtocol.vless => {
        'type': 'vless',
        'tag': tag,
        'server': node.address,
        'server_port': node.port,
        'uuid': credential,
        if (node.flow != null) 'flow': node.flow,
        'tls': ?_tlsObjectOrNull(node),
        'transport': ?_transportObject(node),
      },
      NodeProtocol.vmess => {
        'type': 'vmess',
        'tag': tag,
        'server': node.address,
        'server_port': node.port,
        'uuid': credential,
        'alter_id': 0,
        'security': 'auto',
        'tls': ?_tlsObjectOrNull(node),
        'transport': ?_transportObject(node),
      },
      NodeProtocol.trojan => {
        'type': 'trojan',
        'tag': tag,
        'server': node.address,
        'server_port': node.port,
        'password': credential,
        'tls': ?_tlsObjectOrNull(node),
        'transport': ?_transportObject(node),
      },
      NodeProtocol.shadowsocks =>
        node.method == null
            ? null
            : {
                'type': 'shadowsocks',
                'tag': tag,
                'server': node.address,
                'server_port': node.port,
                'method': node.method,
                'password': credential,
              },
      NodeProtocol.hysteria2 => {
        'type': 'hysteria2',
        'tag': tag,
        'server': node.address,
        // 0.1.42，②：生效端口（落盘的跳跃端口或主端口）；sing-box
        // 1.14.4 的出站 schema 没有跳跃字段，只能写单个 server_port。
        'server_port': _effectivePort(node, hopPortOverrides),
        'password': credential,
        // HY2 强制 TLS，节点模型里 tls 恒为 true；这里不依赖 node.tls。
        'tls': _tlsObject(node),
        // 0.1.8：删掉 0.1.7 加的两行（回 BBR，单变量）。美国01那条线
        // 366ms → 804ms → 全死，3 分钟内单调爬升——Brutal 固定速率
        // pacer 按 100Mbps 硬发、链路真实容量不足时丢包爆炸的预测形态
        // （sing-quic BrutalSender：拥塞事件空实现不降速，pacer 速率 =
        // bps/ackRate 且 ackRate 下限钳 0.8，丢包反而发得更快最高 1.25
        // 倍；窗口 = bps×RTT×2/ackRate，RTT 一涨窗口跟着涨；三条正反馈
        // 串起来正是爬升曲线）。100 是按测试机那条路取的测试值（节点侧
        // 512Mbps），美国01真实容量未知、现存唯一容量信号是 015 沙箱经
        // REALITY 的 TCP 约 74Mbps < 100。删行即回 0.1.6 状态（有网但
        // 慢）；在美国01上恢复即定罪 Brutal，仍死即定罪节点。调低到 50
        // 是 0.1.9 的事，不在本版。
      },
      NodeProtocol.tuic => _tuicOutbound(
        node,
        tag,
        credential,
        hopPortOverrides: hopPortOverrides,
      ),
      // AnyTLS（切片 10，契约形状）：password 就是用户 UUID，TLS 只开
      // enabled + server_name（入站域名）。
      NodeProtocol.anytls => {
        'type': 'anytls',
        'tag': tag,
        'server': node.address,
        'server_port': node.port,
        'password': credential,
        'tls': _tlsObject(node),
      },
      // SOCKS5（切片 10，契约形状）：用户名 + 密码，version 固定 "5"。
      NodeProtocol.socks5 =>
        node.username == null
            ? null
            : {
                'type': 'socks',
                'tag': tag,
                'server': node.address,
                'server_port': node.port,
                'version': '5',
                'username': node.username,
                'password': credential,
              },
      NodeProtocol.unknown => null,
    };
    if (outbound == null) return null;
    // 0.1.54：只给 -v6 域名型出站挂 ipv6_only 解析器（见 [_v6DomainResolver]），
    // 绕过全局 dns.strategy——全局策略只跟选中节点走，测速（单点／批量／
    // 组扫测）量的却是全部节点。v4 出站服务器一律是节点 IP，不走 DNS，不挂。
    final resolver = _v6DomainResolver(node);
    if (resolver != null) outbound['domain_resolver'] = resolver;
    return outbound;
  }

  /// HY2/TUIC 的生效端口（0.1.42，②）。
  ///
  /// 覆盖表里有该节点（去重键）且端口落在节点当前跳跃段内时用覆盖值，
  /// 否则用主端口（`node.port`，443）。三道守卫，缺一不可：
  /// ①节点没有合规跳跃段（`hopRange` 为 null）→主端口；
  /// ②落盘端口落在段外（管理员改了段、旧端口不在新段内）→主端口；
  /// ③覆盖表里没有该节点→主端口。
  /// 其余协议不调这个方法（即使覆盖表里有也不认）。
  static int _effectivePort(Node node, Map<String, int> overrides) {
    final override = overrides[node.dedupKey];
    if (override == null) return node.port;
    final range = node.hopRange;
    if (range == null) return node.port;
    if (override < range.$1 || override > range.$2) return node.port;
    return override;
  }

  static Map<String, dynamic>? _tuicOutbound(
    Node node,
    String tag,
    String credential, {
    Map<String, int> hopPortOverrides = const {},
  }) {
    // TUIC 链接的 userInfo 是 `uuid:password`，拆不开的跳过。
    final colon = credential.indexOf(':');
    if (colon <= 0) return null;
    return {
      'type': 'tuic',
      'tag': tag,
      'server': node.address,
      // 0.1.42，②：生效端口（同 HY2，见 [_effectivePort]）。
      'server_port': _effectivePort(node, hopPortOverrides),
      'uuid': credential.substring(0, colon),
      'password': credential.substring(colon + 1),
      // 拥塞控制（如 `bbr`，解析时取回来的原样写回去；没有就不写）。
      if (node.congestionControl != null && node.congestionControl!.isNotEmpty)
        'congestion_control': node.congestionControl,
      'tls': _tlsObject(node),
    };
  }

  /// TLS 对象；不启用 TLS 时返回 null（配合 null-aware 入口省略该键）。
  /// REALITY 节点（realityPublicKey 非空）一定走 REALITY tls 块，
  /// 不依赖 node.tls（解析器对 security=reality 本来就会置 tls=true，
  /// 这里再兜底一次，避免手工构造的节点漏写 tls 标志就丢了 reality 块）。
  static Map<String, dynamic>? _tlsObjectOrNull(Node node) {
    if (node.realityPublicKey != null) return _realityTlsObject(node);
    return node.tls ? _tlsObject(node) : null;
  }

  /// REALITY tls 块（切片 10，实施方案 §8.2）：
  /// server_name 是 SNI 目标，utls 指纹强制 `chrome`，reality 块带
  /// 公钥与 short id。
  ///
  /// 指纹强制 chrome（2026-11-26 0.1.2 根因 A）：Xray ≥26.9.8 的
  /// REALITY 服务端要求 ClientHello 带 X25519MLKEM768 份额，
  /// sing-box 1.14.4 客户端发包前无条件删掉该份额且无配置项可改；
  /// firefox/safari 预设本身不带 MLKEM768 份额，chrome 是唯一
  /// 可能带该份额的预设（见 sing-box#4520），所以不要
  /// `node.fingerprint ?? 'chrome'`——节点自带 firefox/safari
  /// 指纹时也强制改成 chrome。注意：这只是提高握手成功率的
  /// 兜底，不是根治（1.14.4 的 chrome 预设同样可能被删份额，
  /// 见 PATCH_NOTES 0.1.2 的 REALITY 路线说明）。
  /// 不要往 reality 块加 `support_x25519mlkem768`：1.14.4 的
  /// schema 没有这个字段，会拒整份配置。
  static Map<String, dynamic> _realityTlsObject(Node node) {
    final tls = <String, dynamic>{'enabled': true};
    if (node.sni != null && node.sni!.isNotEmpty) {
      tls['server_name'] = node.sni;
    }
    tls['utls'] = {'enabled': true, 'fingerprint': 'chrome'};
    tls['reality'] = {
      'enabled': true,
      'public_key': node.realityPublicKey,
      if (node.realityShortId != null) 'short_id': node.realityShortId,
    };
    return tls;
  }

  /// TLS 对象：有 SNI 时写 server_name，没有时只开 enabled；
  /// 有 ALPN 时写 `alpn`（HY2/TUIC 的 `h3`，解析时取回来的原样写回去）。
  static Map<String, dynamic> _tlsObject(Node node) {
    final tls = <String, dynamic>{'enabled': true};
    if (node.sni != null && node.sni!.isNotEmpty) {
      tls['server_name'] = node.sni;
    }
    if (node.alpn != null && node.alpn!.isNotEmpty) {
      tls['alpn'] = [node.alpn];
    }
    return tls;
  }

  /// 传输对象：tcp 不用写；ws / h2（HTTP/2）按 sing-box 字段写。
  /// 不支持的传输（grpc 等）返回 null，调用方 [_nodeOutbound] 已提前
  /// 把这类节点跳过，不会走到这里。
  static Map<String, dynamic>? _transportObject(Node node) {
    return switch (node.transport.toLowerCase()) {
      'tcp' => null,
      'ws' => {
        'type': 'ws',
        if (node.wsPath != null) 'path': node.wsPath,
        if (node.wsHost != null) 'headers': {'Host': node.wsHost},
      },
      'h2' => {
        'type': 'http',
        if (node.wsHost != null) 'host': node.wsHost,
        if (node.wsPath != null) 'path': node.wsPath,
      },
      _ => null,
    };
  }

  /// 该节点的传输方式是否受支持（grpc 暂不支持：节点模型没有 service_name）。
  static bool _transportSupported(Node node) {
    return switch (node.transport.toLowerCase()) {
      'tcp' || 'ws' || 'h2' => true,
      _ => false,
    };
  }

  /// 同节点多入站的组名（切片 10）：备注名 `<节点名>-<入站 tag>` 里去掉
  /// 跳过原因（与 [_nodeOutbound] 的 null 分支一一对应）。
  static String _skipReason(Node node) {
    if (node.protocol == NodeProtocol.unknown) return tr('未知协议');
    if (node.uuidOrPassword == null || node.uuidOrPassword!.isEmpty) {
      return tr('缺少 UUID 或密码');
    }
    if (node.protocol == NodeProtocol.shadowsocks && node.method == null) {
      return tr('缺少加密方式');
    }
    if (node.protocol == NodeProtocol.socks5 && node.username == null) {
      return tr('缺少 SOCKS5 用户名');
    }
    if (node.protocol == NodeProtocol.tuic &&
        !node.uuidOrPassword!.contains(':')) {
      return tr('TUIC 账号格式不对');
    }
    if (!_transportSupported(node)) {
      return trf('不支持的传输方式 {0}', [node.transport]);
    }
    return tr('无法生成出站');
  }
}
