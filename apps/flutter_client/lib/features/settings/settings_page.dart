import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart' show MacosProxyResult;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../brand/remote_config.dart';
import '../../core/app_motion.dart';
import '../../services/app_version.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/liquid_glass.dart';
import '../../core/app_tokens.dart';

import '../../core/app_theme.dart';
import '../../core/core_provider.dart';
import '../../core/custom_rule.dart';
import '../../core/egress_preference.dart';
import '../../core/routing_mode.dart';
import '../../core/singbox_config.dart';
import '../../core/singbox_core.dart';
import '../../features/update/app_update_dialog.dart';
import '../../features/per_app_proxy/per_app_proxy_page.dart';
import 'core_log_page.dart';
import '../../services/app_update/app_update_provider.dart';
import '../../services/app_update/app_updater.dart';
import '../../services/app_update/oss_update_source.dart';
import '../../services/app_update/self_hosted_update_source.dart';
import '../../services/config_rebuild.dart';
import '../../services/data_backup.dart';
import '../../services/single_node_store.dart';
import '../../services/subscriptions_notifier.dart';
import '../../services/custom_rules_notifier.dart';
import '../../services/diagnostics_service.dart';
import '../../services/lan_address.dart';
import '../../services/lan_proxy_notifier.dart';
import '../../services/macos_system_proxy.dart';
import '../../services/favorite_store.dart';
import '../../services/installed_apps_service.dart';
import '../../services/nodes_notifier.dart';
import '../../services/per_app_proxy_notifier.dart';
import '../../services/remote_config_notifier.dart';
import '../../services/remote_config_service.dart';
import '../../services/routing_mode_notifier.dart';
import '../../services/settings_notifier.dart';
import '../../services/theme_notifier.dart';
import '../../services/windows_system_proxy.dart';
import '../../l10n/l10n.dart';

/// 设置页（0.1.72 按用户参照图分区）：分区标题小字在上、下面一组
/// 玻璃卡装该区所有行，区与区之间留白；原来「常用＋高级折叠」两层
/// 摊平进分区（分区本身就是整理，不再套折叠）。
///
/// - 外观：界面主题（点行从底部滑出选择框，圆圈网格一行四个）、
///   语言（暂只简体中文，置灰）；
/// - 代理：分流模式（三段式，与首页同一套 [RoutingModeNotifier]）、
///   局域网代理（开关＋端口＋鉴权＋风险提示，与首页格子同一份状态）；
/// - 通用：订阅自动更新、通知、开机自启（Windows 才显示）/ 后台保活
///   （Android 才显示）、TUN 开关；
/// - 应用：分应用代理、桌面小组件说明（Android 专属；非安卓整区
///   不显示）；
/// - 高级：DNS 配置（防泄漏已开启、不可关闭，出口优先与解析策略
///   摊平排）、自定义规则、运行日志、诊断（导出诊断包、连接检测）、
///   清除缓存；
/// - 关于：客户端版本、sing-box 核心版本、面板版本要求、远程配置版本、
///   检查更新（切片 7 接远程配置中心：拉到新版就换品牌与订阅地址）。
///
/// 开关只记本地状态的是两处（通知、开机自启 / 后台保活）：偏好已
/// 存 shared_preferences，推送功能本身后续版本接入。其余开关都
/// 真实生效。
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, required this.appName});

  /// 品牌名（窄屏 SliverAppBar 的标题；宽屏时顶栏由 AppShell 提供）。
  final String appName;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  String _coreVersion = '—';

  /// 真实安装版本（PackageInfo 读到的 versionName，与 pubspec 同步；
  /// 读不到时回退到 appVersion 常量）。0.1.10–0.1.13 的教训：
  /// 关于页直接用常量，pubspec 升了常量没升，装上的明明是 0.1.13，
  /// 显示的却是 0.1.10。
  String _appVersion = appVersion;

  /// 密码行是否明文显示密码（默认打码）。
  bool _showLanPassword = false;
  bool _tunSwitching = false;
  bool _systemProxySwitching = false;

  @override
  void initState() {
    super.initState();
    _loadCoreVersion();
    _loadAppVersion();
    // 待安装状态：打开设置页就刷新一次，有已下载没装的版本时
    // “检查应用更新”那行直接显示“已下载 vX.Y.Z，点击安装”。
    unawaited(ref.read(appUpdateProvider.notifier).refreshPending());
  }

  Future<void> _loadAppVersion() async {
    final version = await resolveAppVersion();
    if (mounted) setState(() => _appVersion = version);
  }

  Future<void> _loadCoreVersion() async {
    try {
      final version = await ref.read(coreServiceProvider).coreVersion();
      if (mounted) setState(() => _coreVersion = version);
    } catch (_) {
      // 插件未初始化时读不到版本号，显示“—”即可。
    }
  }

  /// 模式切换：失败时 [RoutingModeNotifier.setMode] 已回滚旧模式，
  /// 这里只提示一句，不再动状态。
  Future<void> _onModeChanged(Set<String> selected) async {
    if (selected.isEmpty) return;
    final next = RoutingMode.fromStorage(selected.first);
    final ok = await ref.read(routingModeProvider.notifier).setMode(next);
    if (!ok && mounted) _showSnack(tr('切换失败，已保持原模式'));
  }

  /// TUN 开关：先记偏好，再把新值写进配置（有节点时；没节点时只记
  /// 偏好，下次生成配置时生效）。核心在跑时换配置会重载（短暂断开，
  /// 与模式切换同一行为）。写配置失败时把开关拨回去，不留“界面
  /// 开着、配置没开”的两张皮。
  Future<void> _onTunChanged(bool value) async {
    if (_tunSwitching) return;
    _tunSwitching = true;
    try {
      await _onTunChangedInner(value);
    } finally {
      _tunSwitching = false;
    }
  }

  Future<void> _onTunChangedInner(bool value) async {
    // macOS TUN（0.1.89）：独立偏好 macosTun，记偏好后
    // 重建配置（核心在跑时重载，root 核心随之启停）；
    // 失败回滚，不留界面与配置两张皮。
    if (Platform.isMacOS) {
      final settings = ref.read(settingsProvider.notifier);
      final prev = ref.read(settingsProvider).macosTun;
      if (value == prev) return;
      await settings.setMacosTun(value);
      final ok = await rebuildConfigWithCurrentSettings(ref);
      if (!mounted) return;
      if (!ok) {
        await settings.setMacosTun(prev);
        _showSnack(tr('TUN 切换失败，已保持原设置'));
      } else if (ref.read(coreServiceProvider).status != CoreStatus.started) {
        _showSnack(value ? tr('TUN 已开启，下次启动核心时生效') : tr('TUN 已关闭，下次启动核心时生效'));
      }
      return;
    }
    final settings = ref.read(settingsProvider.notifier);
    final prev = ref.read(settingsProvider).tun;
    if (value == prev) return;
    await settings.setTun(value);
    final nodesState = ref.read(nodesProvider);
    if (nodesState.nodes.isEmpty) {
      if (mounted) {
        _showSnack(value ? tr('TUN 已开启，下次启动核心时生效') : tr('TUN 已关闭，下次启动核心时生效'));
      }
      return;
    }
    final core = ref.read(coreServiceProvider);
    final result = await core.applyNodes(
      nodesState.nodes,
      mode: ref.read(routingModeProvider).mode,
      selectedNodeName: nodesState.selectedNodeName,
      selectedSubscriptionId: nodesState.selectedSubscriptionId,
      selectedNodeKey: nodesState.selectedNodeKey,
      // 自动选择状态照常带上（0.1.45 follow-up：策略跟选中节点走，
      // autoSelect 只保留透传）。
      autoSelect: nodesState.autoSelectEnabled,
      // 出口优先同样带上（0.1.46，P2-5）：不带就回落默认
      // `IPv4 优先`，等于悄悄改了用户的开关。
      egressPreference: ref.read(settingsProvider).egressPreference,
      customRules: ref.read(customRulesProvider.notifier).activeRules,
      tunEnabled: value,
      // 局域网代理跟着 TUN 一起进配置：切 TUN 不能悄悄关了它。
      lanProxy: ref.read(lanProxyProvider).enabled,
      lanProxyPort: ref.read(lanProxyProvider).port,
      lanProxyUsername: ref.read(lanProxyProvider).authCredentials?.username,
      lanProxyPassword: ref.read(lanProxyProvider).authCredentials?.password,
    );
    if (!result.ok && mounted) {
      await settings.setTun(prev);
      _showSnack(tr('TUN 切换失败，已保持原设置'));
    }
  }

  /// 桌面系统代理开关（Windows 0.1.88、macOS 0.1.89）：
  /// 记偏好＋同步插件，核心在跑立即应用/恢复；失败开关
  /// 回滚并提示，不假勾。核心没跑只记偏好，下次启动生效。
  Future<void> _onSystemProxyChanged(bool value) async {
    if (_systemProxySwitching) return;
    _systemProxySwitching = true;
    try {
      await _onSystemProxyChangedInner(value);
    } finally {
      _systemProxySwitching = false;
    }
  }

  Future<void> _onSystemProxyChangedInner(bool value) async {
    final prev = ref.read(settingsProvider).systemProxy;
    if (value == prev) return;
    // macOS 与 Windows 同口径（0.1.89）：核心在跑立即
    // 应用/恢复，失败回滚。
    final ok = Platform.isMacOS
        ? await setMacosSystemProxy(ref, value)
        : await setWindowsSystemProxy(ref, value);
    if (!mounted) return;
    if (!ok) {
      _showSnack(tr('系统代理切换失败，已保持原设置'));
    } else if (ref.read(coreServiceProvider).status != CoreStatus.started) {
      _showSnack(value ? tr('系统代理已开启，下次启动核心时生效') : tr('系统代理已关闭，下次启动核心时生效'));
    }
  }

  /// 卸载特权助手（0.1.89，macOS）：二次确认讲清后果，
  /// 确认后停核心、恢复系统代理与 DNS、授权删除助手；
  /// 结果按型提示，不假报成功。
  Future<void> _onUninstallHelper() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('卸载特权助手')),
        content: Text(
          tr('卸载后代理会先停止、系统代理与 DNS 恢复原设置，特权助手被删除。下次开启代理时会重新弹窗授权安装。'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('卸载')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final result = await uninstallMacosHelper(ref);
    if (!mounted) return;
    _showSnack(switch (result) {
      MacosProxyResult.ok => tr('特权助手已卸载'),
      MacosProxyResult.cancelled => tr('已取消管理员授权，特权助手未卸载'),
      MacosProxyResult.authFailed => tr('管理员授权失败，特权助手未卸载'),
      _ => tr('特权助手卸载失败，原始错误已记在日志页'),
    });
  }

  /// 出口优先开关（0.1.46，P2-5；0.1.47 改真覆盖）：先记偏好，再重建
  /// 配置（有节点时；没节点时只记偏好，下次生成配置时生效）。四档：
  /// 关闭一律 ipv4_only；跟随节点按选中入站的族走；手动优先档是显
  /// 式覆盖（选中了节点也生效）；选中节点已探明无 v6 时仍是
  /// ipv4_only（硬保护，与开关无关）。写配置失败时把开关拨回去，
  /// 不留“界面拨了、配置没变”的两张皮。
  Future<void> _onEgressPreferenceChanged(EgressPreference value) async {
    final settings = ref.read(settingsProvider.notifier);
    final prev = ref.read(settingsProvider).egressPreference;
    if (value == prev) return;
    await settings.setEgressPreference(value);
    final ok = await rebuildConfigWithCurrentSettings(ref);
    if (!mounted) return;
    if (!ok) {
      await settings.setEgressPreference(prev);
      _showSnack(tr('出口优先切换失败，已保持原设置'));
    }
  }

  /// 局域网代理开关：先记偏好，再把新值写进配置（有节点时；没节点时
  /// 只记偏好，下次生成配置时生效）。核心在跑时换配置会重载（短暂断开，
  /// 与 TUN 切换同一行为）。写配置失败时把开关拨回去。
  Future<void> _onLanProxyChanged(bool value) async {
    final notifier = ref.read(lanProxyProvider.notifier);
    final prev = ref.read(lanProxyProvider).enabled;
    if (value == prev) return;
    await notifier.setEnabled(value);
    final ok = await rebuildConfigWithCurrentSettings(ref);
    if (!mounted) return;
    if (!ok) {
      await notifier.setEnabled(prev);
      _showSnack(tr('局域网代理切换失败，已保持原设置'));
      return;
    }
    if (ref.read(nodesProvider).nodes.isEmpty) {
      _showSnack(value ? tr('局域网代理已开启，下次启动核心时生效') : tr('局域网代理已关闭，下次启动核心时生效'));
    }
  }

  /// 局域网代理的端口/鉴权/账号改动：先记偏好（[persist] 返回 false
  /// 表示没存上，直接停）；代理开着时重建配置让它生效，关着时只记
  /// 偏好（下次开开关时生效，不为此断一次网）。写配置失败时把改动
  /// 拨回去（[revert]）。
  Future<void> _onLanFieldChanged({
    required Future<bool> Function() persist,
    required Future<void> Function() revert,
  }) async {
    final saved = await persist();
    if (!saved) return;
    if (!ref.read(lanProxyProvider).enabled) return;
    final ok = await rebuildConfigWithCurrentSettings(ref);
    if (!ok && mounted) {
      await revert();
      _showSnack(tr('保存失败，已保持原设置'));
    }
  }

  Future<void> _onLanAuthChanged(bool value) async {
    final prev = ref.read(lanProxyProvider).authEnabled;
    await _onLanFieldChanged(
      persist: () async {
        await ref.read(lanProxyProvider.notifier).setAuthEnabled(value);
        return true;
      },
      revert: () => ref.read(lanProxyProvider.notifier).setAuthEnabled(prev),
    );
  }

  Future<void> _saveLanPort(int port) async {
    final prev = ref.read(lanProxyProvider).port;
    await _onLanFieldChanged(
      persist: () async {
        await ref.read(lanProxyProvider.notifier).setPort(port);
        return true;
      },
      revert: () => ref.read(lanProxyProvider.notifier).setPort(prev),
    );
  }

  Future<void> _saveLanUsername(String username) async {
    final prev = ref.read(lanProxyProvider).username;
    await _onLanFieldChanged(
      persist: () => ref.read(lanProxyProvider.notifier).setUsername(username),
      revert: () => ref.read(lanProxyProvider.notifier).setUsername(prev),
    );
  }

  Future<void> _saveLanPassword(String password) async {
    final prev = ref.read(lanProxyProvider).password;
    await _onLanFieldChanged(
      persist: () => ref.read(lanProxyProvider.notifier).setPassword(password),
      revert: () => ref.read(lanProxyProvider.notifier).setPassword(prev),
    );
  }

  /// 局域网代理的文本编辑弹窗（端口/用户名/密码共用）：输入框＋保存；
  /// 校验不过在弹窗里提示，不关弹窗。密码弹窗多一个“随机生成”按钮。
  Future<void> _showLanEditDialog({
    required String title,
    required String initialValue,
    required TextInputType keyboardType,
    bool showGenerate = false,
    String? Function(String value)? validator,
    required Future<void> Function(String value) onSave,
  }) async {
    final controller = TextEditingController(text: initialValue);
    final formKey = GlobalKey<FormState>();
    // 0.1.62：走液态玻璃弹窗（showAppDialog），不用裸 showDialog。
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            keyboardType: keyboardType,
            autofocus: true,
            validator: (value) => validator?.call(value ?? ''),
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
        ),
        actions: [
          if (showGenerate)
            TextButton(
              onPressed: () {
                controller.text = LanProxyNotifier.generatePassword();
              },
              child: Text(tr('随机生成')),
            ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () async {
              if (!(formKey.currentState?.validate() ?? false)) return;
              await onSave(controller.text);
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
            },
            child: Text(tr('保存')),
          ),
        ],
      ),
    );
  }

  /// 局域网代理使用教程（0.1.28）：标题旁感叹号按钮点开的帮助弹窗。
  /// 地址与用户名每次打开都取当前值（与首页统计格同一来源
  /// lanIpProvider，绝不写死）；密码不印在弹窗里，指到下方的密码栏。
  Future<void> _showLanHelpDialog() async {
    final lan = ref.read(lanProxyProvider);
    final lanIp = ref.read(lanIpProvider).valueOrNull;
    // 地址没拿到时步骤里用“本机局域网地址”占位，仍能照着走。
    final host = lanIp ?? tr('本机局域网地址');
    // 0.1.62：走液态玻璃弹窗（showAppDialog），不用裸 showDialog。
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('局域网代理怎么用')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                lanIp == null
                    ? tr('当前地址：还没拿到局域网地址，请确认已连 Wi-Fi')
                    : trf('当前地址：{0}:{1}', [lanIp, lan.port]),
              ),
              Text(trf('用户名：{0}', [lan.username])),
              Text(tr('密码：见下方局域网代理设置里的密码栏，可以改。')),
              SizedBox(height: 12),
              Text('iPhone', style: TextStyle(fontWeight: FontWeight.bold)),
              Text(
                trf('设置 → 无线局域网 → 点当前 Wi-Fi 后的 ⓘ → 配置代理 → 手动 → 服务器填 {0}，端口填 {1} → 打开“鉴定”，填用户名和密码。',
                  [host, lan.port],
                ),
              ),
              SizedBox(height: 8),
              Text(tr('安卓'), style: TextStyle(fontWeight: FontWeight.bold)),
              Text(
                trf('设置 → WLAN → 长按当前网络 → 修改网络 → 高级选项 → 代理 → 手动 → 主机名填 {0}，端口填 {1}；有的系统没有鉴权输入框。',
                  [host, lan.port],
                ),
              ),
              SizedBox(height: 8),
              Text('Windows', style: TextStyle(fontWeight: FontWeight.bold)),
              Text(
                trf('设置 → 网络和 Internet → 代理 → 手动设置代理 → 开 → 地址填 {0}，端口填 {1}。', [
                  host,
                  lan.port,
                ]),
              ),
              SizedBox(height: 8),
              Text('macOS', style: TextStyle(fontWeight: FontWeight.bold)),
              Text(
                trf('系统设置 → Wi-Fi → 详情 → 代理 → 手动配置代理 → 网页代理(HTTP)与安全网页代理(HTTPS)都填“{0}:{1}”，勾选“代理服务器要求密码”，填用户名和密码。',
                  [host, lan.port],
                ),
              ),
              SizedBox(height: 12),
              Text(tr('注意：地址是本机当前局域网地址，换 Wi-Fi 或重连后变了，要按首页显示的新地址改。')),
              Text(tr('主开关必须开着（已连接）才有流量；刚开局域网代理要重启一次核心才生效（主开关关一下再开）。')),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }

  /// 分应用代理的副标题（0.1.41）：按三态显示——关闭：全部应用走
  /// 代理；白名单：仅 N 个应用走代理；黑名单：除 N 个应用外走代理。
  String _perAppProxySubtitleText(PerAppProxyState proxy) {
    if (!proxy.enabled) return tr('全部应用走代理');
    if (proxy.mode == 2) return trf('除 {0} 个应用外走代理', [proxy.selected.length]);
    return trf('仅 {0} 个应用走代理', [proxy.selected.length]);
  }

  /// 更新通道的副标题（0.1.40）：只显示通道名与配置状态，不显示任何
  /// URL/域名（用户 2026-12-04 拍板）；自动无配置项，副标题仍是三
  /// 通道顺序；GitHub 不需要配置，恒“可用”。
  ///
  /// 状态判定直接构造更新源、读它自己的 `enabled`，不另发明一套
  /// 条件（远程配置 v4 的教训：v3 缺 `version_path`，自托管报
  /// notEnabled——条件必须以更新源代码为准）：
  /// - 阿里云 OSS：`OssUpdateSource` 里 versionPath 为空默认
  ///   `/version.json`，所以只看 baseUrl；
  /// - 自家服务器：`VersionJsonUpdateSource.enabled` 的原条件，
  ///   baseUrl 与 versionPath 同时非空。
  String _updateChannelSubtitleText(UpdateChannel channel) {
    final config = ref.read(remoteConfigProvider).config;
    switch (channel) {
      case UpdateChannel.auto:
        return tr('阿里云 OSS → GitHub → 自家服务器');
      case UpdateChannel.oss:
        final source = OssUpdateSource(
          baseUrl: config.updateOssBaseUrl,
          versionPath: config.updateOssVersionPath,
        );
        return source.enabled ? tr('已配置') : tr('未配置');
      case UpdateChannel.github:
        return tr('可用');
      case UpdateChannel.selfHosted:
        final source = SelfHostedUpdateSource(
          baseUrl: config.updateServerBaseUrl,
          versionPath: config.updateVersionPath,
        );
        return source.enabled ? tr('已配置') : tr('未配置');
    }
  }

  /// 更新通道选择弹窗（0.1.37；0.1.40 只显示通道名＋配置状态，不显示
  /// URL/域名）：固定到某一通道后只走它（失败不换通道、如实报错，方便
  /// 定位是哪条通道出了问题）；自动是默认，按 OSS → GitHub → 自家
  /// 服务器兜底。
  Future<void> _showUpdateChannelDialog() async {
    final current = ref.read(settingsProvider).updateChannel;
    final picked = await showAppDialog<UpdateChannel>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('更新通道')),
        content: SingleChildScrollView(
          child: RadioGroup<UpdateChannel>(
            groupValue: current,
            onChanged: (value) => Navigator.of(dialogContext).pop(value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: UpdateChannel.values
                  .map(
                    (channel) => RadioListTile<UpdateChannel>(
                      title: Text(channel.label),
                      subtitle: Text(_updateChannelSubtitleText(channel)),
                      value: channel,
                    ),
                  )
                  .toList(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('取消')),
          ),
        ],
      ),
    );
    if (picked != null && picked != current) {
      await ref.read(settingsProvider.notifier).setUpdateChannel(picked);
    }
  }

  /// 更新通道帮助弹窗（0.1.37）：标题旁感叹号按钮点开的教程。
  /// 地址走远程配置（管理员改 client-config.json 重签发布，下次启动
  /// 生效），用户这里只选通道、不填地址；三通道的配法见仓库 TUTORIAL.md。
  Future<void> _showUpdateChannelHelpDialog() async {
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('更新通道怎么用')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('检查应用更新时按通道找新版本，默认“自动”，按顺序试三条通道：')),
              SizedBox(height: 8),
              Text(tr('1. 阿里云 OSS：最快，国内直连。地址由远程配置给，没配就跳过这条。')),
              Text(tr('2. GitHub：官方 Release。国内直连 GitHub 有时慢，自动兜底时会等它超时再换下一条。')),
              Text(tr('3. 自家服务器：运营方自己的服务器，前两条都拿不到时才试。')),
              SizedBox(height: 12),
              Text(
                tr('固定选一个通道后只走它，失败不换通道、如实报错——更新查不到时用它定位是哪条通道出了问题，平时用默认的自动就行。'),
              ),
              SizedBox(height: 12),
              Text(
                tr('通道地址不用在这里填：地址走远程配置，由管理员在 client-config.json 里配好重签发布，下次启动生效；换通道不用发新版。',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }

  Future<void> _showLanPortDialog() async {
    final lan = ref.read(lanProxyProvider);
    await _showLanEditDialog(
      title: tr('端口'),
      initialValue: '${lan.port}',
      keyboardType: TextInputType.number,
      validator: (value) {
        final port = int.tryParse(value.trim());
        if (port == null || port < 1 || port > 65535) return tr('端口须是 1–65535');
        return null;
      },
      onSave: (value) => _saveLanPort(int.parse(value.trim())),
    );
  }

  Future<void> _showLanUsernameDialog() async {
    final lan = ref.read(lanProxyProvider);
    await _showLanEditDialog(
      title: tr('用户名'),
      initialValue: lan.username,
      keyboardType: TextInputType.text,
      validator: (value) => value.trim().isEmpty ? tr('用户名不能为空') : null,
      onSave: _saveLanUsername,
    );
  }

  Future<void> _showLanPasswordDialog() async {
    final lan = ref.read(lanProxyProvider);
    await _showLanEditDialog(
      title: tr('密码'),
      initialValue: lan.password,
      keyboardType: TextInputType.text,
      showGenerate: true,
      validator: (value) => value.isEmpty ? tr('密码不能为空') : null,
      onSave: _saveLanPassword,
    );
  }

  /// 桌面小组件添加说明（0.1.75，仅安卓应用区显示）。
  Future<void> _showHomeWidgetHelpDialog() async {
    await showAppDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(tr('添加桌面小组件')),
        content: Text(
          tr('回到桌面，长按空白处，选择“小组件”，找到“哲学系”后拖到桌面。\n\n小组件会显示当前节点与连接状态，点一下即可开关代理。首次使用或需要系统授权时，会打开应用并自动继续开关。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }

  /// 导出数据备份（0.1.89，桌面）：先警告文件含订阅
  /// 链接等敏感信息，确认后写 JSON 到数据目录 backups/
  /// 并打开所在目录。不含登录令牌/密码与局域网代理密码
  /// （口径见 data_backup.dart）。
  Future<void> _exportDataBackup() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('导出数据备份')),
        content: Text(
          tr('备份文件包含订阅链接与手动节点链接，拿到文件的人就能用你的订阅，请妥善保管、不要发给别人。登录令牌与密码不在备份里，换机后需重新登录。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('导出')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(subscriptionsProvider.notifier).load();
      final backup = buildDataBackup(
        exportedAt: DateTime.now(),
        appVersion: _appVersion,
        settings: ref.read(settingsProvider),
        lanProxy: ref.read(lanProxyProvider),
        mode: ref.read(routingModeProvider).mode,
        subscriptions: ref.read(subscriptionsProvider),
        singleNodeTexts: await SingleNodeStore().listRawTexts(),
        customRules: ref.read(customRulesProvider),
        selectedNodeName: ref.read(nodesProvider).selectedNodeName,
        themeId: ref.read(appThemeProvider),
        favorites: ref.read(favoritesProvider),
      );
      final path = await writeDataBackup(backup);
      if (!mounted) return;
      _showSnack(trf('备份已导出：{0}', [path]));
      await _openDataDir();
    } catch (e) {
      if (mounted) _showSnack(trf('备份导出失败：{0}', [e]));
    }
  }

  /// 打开数据目录（0.1.89，桌面）：与托盘「打开目录」
  /// 同一目录。
  Future<void> _openDataDir() async {
    final dir = await getApplicationSupportDirectory();
    await Process.run(Platform.isMacOS ? 'open' : 'explorer', [dir.path]);
  }

  /// 导出诊断包：生成报告文本，放弹窗里给用户看与复制。
  /// 报告里没有订阅链接、令牌与节点地址（见 diagnostics_service.dart）。
  Future<void> _exportDiagnostics() async {
    final core = ref.read(coreServiceProvider);
    final nodesState = ref.read(nodesProvider);
    final modeState = ref.read(routingModeProvider);
    final settings = ref.read(settingsProvider);
    final rules = ref.read(customRulesProvider);
    final current = nodesState.selectedNode;
    // P0-4 诊断可见性（2026-11-26 0.1.2）：诊断包里带当前生成配置的
    // route/dns 段快照＋实时连接 chain 列表；核心没跑时连接列表
    // 为空，不阻塞导出。
    // 诊断快照要忠实于当前生成配置：库已落盘就带上路径（线上配置
    // 也是这么生成的），没落盘（从没生成过配置）就按没路径的
    // fail-closed 形态出快照；这里只读路径、不写盘。读不到（支持
    // 目录不可用）时也不让诊断导出本身失败，按没路径出快照。
    // 用 CoreService 里同一个库实例（不是新 new 一个）：与 applyNodes
    // 确保的是同一份库，快照与线上配置一致；测试里拿到的是注入的
    // fake，不走 path_provider 与真实文件 IO（测试体是 fake-async
    // 区，裸 await 真实 IO 会死锁、弹窗出不来）。
    String? geoipDbPath;
    String? geositeDbPath;
    try {
      geoipDbPath = await core.geoipDatabase.existingPath();
    } catch (_) {
      geoipDbPath = null;
    }
    try {
      geositeDbPath = await core.geoipDatabase.existingGeositePath();
    } catch (_) {
      geositeDbPath = null;
    }
    final effectiveTun = effectiveTunEnabled(
      isMacOS: Platform.isMacOS,
      settings: settings,
    );
    var configSnapshot = await core.diagnosticConfigSnapshot();
    String? expectedSelectorTag = core.lastSelectedTag;
    if (configSnapshot == null) {
      final configResult = SingboxConfigBuilder.build(
        nodesState.nodes,
        mode: modeState.mode,
        selectedNodeName: nodesState.selectedNodeName,
        selectedSubscriptionId: nodesState.selectedSubscriptionId,
        selectedNodeKey: nodesState.selectedNodeKey,
        autoSelect: nodesState.autoSelectEnabled,
        egressPreference: settings.egressPreference,
        nodeIPv6Egress: {
          for (final node in nodesState.nodes) node.dedupKey: node.ipv6Egress,
        },
        customRules: ref.read(customRulesProvider.notifier).activeRules,
        geoipDbPath: geoipDbPath,
        geositeDbPath: geositeDbPath,
        tunEnabled: effectiveTun,
        macosTun: Platform.isMacOS && settings.macosTun,
        androidTun: Platform.isAndroid && effectiveTun,
        lanProxy: ref.read(lanProxyProvider).enabled,
        lanProxyPort: ref.read(lanProxyProvider).port,
      );
      expectedSelectorTag = configResult.selectedTag;
      Object? tunInbound;
      final inbounds = configResult.config['inbounds'];
      if (inbounds is List) {
        for (final inbound in inbounds) {
          if (inbound is Map && inbound['type'] == 'tun') {
            tunInbound = inbound;
            break;
          }
        }
      }
      configSnapshot = jsonEncode({
        'tun': tunInbound,
        'route': configResult.config['route'],
        'dns': configResult.config['dns'],
      });
    }
    final clashApi = ref.read(clashApiClientProvider);
    final connectionEntries = await clashApi.getConnectionEntries();
    final connectionChains = connectionEntries
        .map((entry) => entry.chains.join(' → '))
        .toList();
    final actualSelectorTag = await clashApi.selectedProxy('Proxy');
    final selectorSummary = trf('期望 {0}；实际 {1}；{2}', [
      expectedSelectorTag ?? tr('未知'),
      actualSelectorTag ?? tr('未知'),
      expectedSelectorTag != null &&
              expectedSelectorTag == actualSelectorTag
          ? tr('一致')
          : tr('不一致或未知'),
    ]);
    String? perAppProxySummary;
    String? androidPrivateDnsMode;
    if (Platform.isAndroid) {
      final perApp = ref.read(perAppProxyProvider);
      perAppProxySummary = !perApp.enabled
          ? trf('关闭（选中 {0} 个）', [perApp.selected.length])
          : trf('{0}（选中 {1} 个）', [
              perApp.mode == 1 ? tr('白名单') : tr('黑名单'),
              perApp.selected.length,
            ]);
      androidPrivateDnsMode = await ref
          .read(installedAppsServiceProvider)
          .privateDnsMode();
    }
    final report = buildDiagnosticsReport(
      DiagnosticsReportInput(
        appVersion: _appVersion,
        coreVersion: _coreVersion,
        coreStatusText: _coreStatusText(core),
        modeLabel: modeState.mode.label,
        hasBinding: nodesState.status != NodesStatus.initial,
        nodeCount: nodesState.nodes.length,
        currentNodeName: current?.name,
        currentLatencyMs: current?.latencyMs,
        lastSpeedTestAt: nodesState.speedTestAt,
        lastUpdated: nodesState.lastUpdated,
        tunEnabled: effectiveTunEnabled(
          isMacOS: Platform.isMacOS,
          settings: settings,
        ),
        customRulesCount: rules.length,
        autoUpdateEnabled: settings.autoUpdate,
        coreLastError: core.lastError,
        // 0.1.3 D 路修复 2：探活状态进诊断包（core.probeState；
        // 失败只写探活位、不翻状态，状态仍显示“运行中”）。
        probeFailed: core.probeState.failed,
        probeError: core.probeState.error,
        probeAt: core.probeState.at,
        nodesErrorMessage: nodesState.errorMessage,
        // 0.1.51：最近一次测速失败的原因进诊断包（见
        // [DiagnosticsReportInput.speedTestError]）。
        speedTestError: nodesState.speedTestError,
        configSnapshot: configSnapshot,
        connectionChains: connectionChains,
        connectionSummary: summarizeDiagnosticConnections(connectionEntries),
        selectorSummary: selectorSummary,
        perAppProxySummary: perAppProxySummary,
        androidPrivateDnsMode: androidPrivateDnsMode,
        // 0.1.9 采样时序＋黑断时刻＋核心日志尾巴（CoreService 的
        // 内存环形缓冲；核心停即清空，导出时没跑就是空，不编造）。
        timeline: core.samplingTimeline,
        blackoutAt: core.blackoutAt,
        coreLogTail: core.coreLogTail,
      ),
    );
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('诊断包')),
        content: SingleChildScrollView(child: SelectableText(report)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('关闭')),
          ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: report));
              if (context.mounted) Navigator.of(context).pop();
              _showSnack(tr('诊断包已复制'));
            },
            child: Text(tr('复制')),
          ),
        ],
      ),
    );
  }

  /// 连接检测：只查本机核心与 Clash API，不发外网请求。
  Future<void> _checkConnectivity() async {
    final core = ref.read(coreServiceProvider);
    final result = await ref
        .read(diagnosticsServiceProvider)
        .checkConnectivity(coreRunning: core.status == CoreStatus.started);
    if (!mounted) return;
    await showAppDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('连接检测')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(tr('核心')),
              trailing: Text(result.coreRunning ? tr('在跑') : tr('未启动')),
            ),
            ListTile(
              title: Text('Clash API'),
              trailing: Text(result.clashApiReachable ? tr('连通') : tr('不通')),
            ),
            Text(result.detail),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('关闭')),
          ),
        ],
      ),
    );
  }

  /// 清除缓存：只清已测的节点延迟结果（节点列表与配置不动）。
  Future<void> _clearCache() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('清除缓存')),
        content: Text(tr('清除已测的节点延迟结果？节点列表与配置不受影响。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('清除')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    ref.read(nodesProvider.notifier).clearSpeedResults();
    _showSnack(tr('已清除测速缓存'));
  }

  /// 检查更新（切片 7）：拉一次远程配置，按结果给提示。
  /// - 有新版：品牌已同步，订阅地址下次更新时生效；
  /// - 已是最新：报当前配置版本；
  /// - 拉不到：用上次的配置，不报错、不静默。
  Future<void> _checkUpdate() async {
    final result = await ref.read(remoteConfigProvider.notifier).refresh();
    if (!mounted) return;
    // failed 时先一句定性、再逐条列原因（与 _checkAppUpdate 的
    // failureMessage 模式一致）。0.1.4 C 路 P0-3：删掉 0.1.2 的过时
    // 尾注“检查走手机直连，不走代理，开关开了也帮不上”——0.1.3
    // 已加代理轮，那句与失败行里的“（经代理）”标记直接矛盾；
    // 改按实际写：直连失败后开关已开且核心已连接时会经代理再试
    // 一轮，开关没开时代理轮不跑（失败行里会有一行“代理轮未跑”）。
    final failedDetail = result.failures.isEmpty
        ? tr('检查失败，请检查网络后重试。')
        : trf('检查失败，请检查网络后重试。\n{0}', [result.failureMessage]);
    final message = switch (result.status) {
      RemoteConfigRefreshStatus.updated => trf('已更新到配置 v{0}。品牌已同步，订阅地址下次更新时生效。',
        [result.config.configVersion],
      ),
      RemoteConfigRefreshStatus.upToDate => trf('已是最新配置（v{0}）。', [
        result.config.configVersion,
      ]),
      RemoteConfigRefreshStatus.offlineCached => trf('配置中心暂时连不上，正在用上次的配置（v{0}）。',
        [result.config.configVersion],
      ),
      RemoteConfigRefreshStatus.failed => trf('{0}\n直连失败后，开关已开且核心已连接时会经代理再试一轮；开关没开时代理轮不跑，开着开关再点一次会经代理再试。',
        [failedDetail],
      ),
      RemoteConfigRefreshStatus.notPublished => tr('远程配置暂未发布（配置中心还未上线），请稍后再试。'),
    };
    await showAppDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('检查更新')),
        content: Text(trf('当前版本 {0}。\n{1}', [_appVersion, message])),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tr('知道了')),
          ),
        ],
      ),
    );
  }

  /// 主题选择框（0.1.72 按用户参照图改底部滑出）：点「界面主题」
  /// 行，框从屏幕底部滑出（[showAppBottomSheet]，玻璃实面与弹窗
  /// 同一套），标题「界面主题」，十套主题圆形色块网格一行四个
  /// （4+4+2），圆圈下是主题名，选中项描边框圈住。
  ///
  /// - 点一套立即切换并持久化，框不自动关——方便连着点十套对比
  ///   观感（0.1.65 居中弹窗是点选即关，本版按参照图改不关）；
  ///   切换时框本身颜色跟新主题走（玻璃面与选中框都读当前 token）；
  /// - 关法：右上角关闭按钮、点框外、下滑拖拽、返回键；
  /// - 注册表与持久化键（`app_theme_id`）一字不动，只改呈现与交互。
  Future<void> _showThemeSheet(BuildContext context) {
    return showAppBottomSheet<void>(
      context: context,
      builder: (sheetContext) => Consumer(
        builder: (context, ref, _) {
          final currentId = ref.watch(appThemeProvider);
          final content = Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      tr('界面主题'),
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Spacer(),
                    IconButton(
                      icon: AppIcon(icon: AppIcons.x, size: AppIconSize.sm),
                      tooltip: tr('关闭'),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                for (var row = 0; row * 4 < AppThemes.all.length; row++)
                  Row(
                    children: [
                      for (var col = 0; col < 4; col++)
                        Expanded(
                          child: row * 4 + col < AppThemes.all.length
                              ? _ThemeSheetCell(
                                  theme: AppThemes.all[row * 4 + col],
                                  selected:
                                      currentId ==
                                      AppThemes.all[row * 4 + col].id,
                                  onTap: () => ref
                                      .read(appThemeProvider.notifier)
                                      .setTheme(
                                        AppThemes.all[row * 4 + col].id,
                                      ),
                                )
                              : const SizedBox.shrink(),
                        ),
                    ],
                  ),
              ],
            ),
          );
          // 内容高度约 596（标题行＋五行圆圈网格＋上下边距，二十套
          // 一行四个）：屏够高就直接排（下滑拖拽关框在整块面上都
          // 灵）；矮屏（横屏等）内容超高时改滚动，不溢出。
          // 阈值留 24 余量给大字号。
          return LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxHeight >= 620) return content;
              return SingleChildScrollView(child: content);
            },
          );
        },
      ),
    );
  }

  /// 语言选择框（0.1.76）：点「语言」行底部滑出，简体中文 /
  /// English 两行，选中项打勾；点选立即切换并持久化，框不自动
  /// 关（与主题框同一口径，方便来回对比）。语言名用各自语言的
  /// 名字显示，不翻译。
  Future<void> _showLanguageSheet(BuildContext context) {
    return showAppBottomSheet<void>(
      context: context,
      builder: (sheetContext) => Consumer(
        builder: (context, ref, _) {
          final current = ref.watch(settingsProvider).locale;
          final tokens = appThemeTokensOf(context);
          return Padding(
            padding: EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      tr('语言'),
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Spacer(),
                    IconButton(
                      icon: AppIcon(icon: AppIcons.x, size: AppIconSize.sm),
                      tooltip: tr('关闭'),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
                SizedBox(height: 8),
                for (final locale in AppLocale.values)
                  ListTile(
                    title: Text(locale.label),
                    trailing: locale == current
                        ? AppIcon(
                            icon: AppIcons.circleCheck,
                            size: AppIconSize.sm,
                            color: tokens.gold,
                          )
                        : null,
                    onTap: () =>
                        ref.read(settingsProvider.notifier).setLocale(locale),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 检查应用更新：按设置里的更新通道查最新版本（0.1.37：默认自动，
  /// 阿里云 OSS → GitHub → 自家服务器顺序兜底；固定到某一通道后只走
  /// 它，失败不换通道、如实报原因）。
  /// - 安卓：有新版弹更新弹窗（版本号＋Release 说明，点“立即更新”
  ///   下载安装）；同一版本已下载好时弹窗直接给“安装”入口，
  ///   不用重新下载；
  /// - Windows（0.1.26）：有新版弹更新弹窗，点“立即更新”下载 zip
  ///   后自动替换并重启应用；同一版本已下载好时弹窗直接给
  ///   “更新并重启”入口，不用重新下载；
  /// - 已是最新：报当前版本号；
  /// - 查不到：报每条通道的原因，不说“已是最新”，不静默。
  /// 与上面那个“检查更新”（拉远程配置、换品牌与订阅地址）是两回事，
  /// 入口分开写，不共用。
  Future<void> _checkAppUpdate() async {
    final result = await ref.read(appUpdateProvider.notifier).checkManual();
    if (!mounted) return;
    switch (result.status) {
      case AppUpdateCheckStatus.available:
        await showAppUpdateDialog(
          context: context,
          updater: ref.read(appUpdaterProvider),
          info: result.latest!,
          alreadyDownloaded: ref.read(appUpdateProvider.notifier).pendingApk,
        );
      case AppUpdateCheckStatus.upToDate:
        await showAppDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('检查应用更新')),
            content: Text(trf('已是最新版本（v{0}）。', [result.currentVersion])),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(tr('知道了')),
              ),
            ],
          ),
        );
      case AppUpdateCheckStatus.failed:
        await showAppDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('检查应用更新')),
            content: Text(
              trf('检查失败，请检查网络后重试。\n{0}\n核心开着时先走本机代理，代理不通回落直连；核心没开时直接直连。', [
                result.failureMessage,
              ]),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(tr('知道了')),
              ),
            ],
          ),
        );
    }
  }

  String _coreStatusText(CoreService core) {
    return switch (core.status) {
      CoreStatus.stopped => tr('未连接'),
      CoreStatus.starting => tr('连接中…'),
      CoreStatus.started => tr('已连接'),
      CoreStatus.stopping => tr('断开中…'),
      CoreStatus.error => trf('连接失败{0}', [
        core.lastError == null ? '' : '：${core.lastError}',
      ]),
    };
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 局域网代理账号／密码一键复制（0.1.69）：复制传入的实际值
  ///（密码行传的是真实密码，不是界面上的掩码），成功弹提示。
  Future<void> _copyLanCredential(String value, String doneMessage) async {
    await Clipboard.setData(ClipboardData(text: value));
    _showSnack(doneMessage);
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final modeState = ref.watch(routingModeProvider);
    final rules = ref.watch(customRulesProvider);
    final remoteState = ref.watch(remoteConfigProvider);
    final lan = ref.watch(lanProxyProvider);
    final lanIp = ref.watch(lanIpProvider).valueOrNull;
    final updateState = ref.watch(appUpdateProvider);
    final nodesState = ref.watch(nodesProvider);

    // 当前解析策略（0.1.46，P2-5；0.1.47 写明来源）：按选中节点＋
    // 出口优先＋探测结果实时算，与线上配置里的 strategy 是同一套
    // 输入、同一套算法（[SingboxConfigBuilder.dnsStrategyForSelection]）
    // ——设置页显示的值就是配置里实际用的值，不另写一份文案。来源
    // 不只给一个 prefer_ipv4 让人猜：跟随节点 / 开关覆盖 / 已探明
    // 无 v6 强制 v4 / 关闭。
    final effectiveDecision = SingboxConfigBuilder.dnsStrategyForSelection(
      nodesState.nodes,
      nodesState.selectedNodeName,
      selectedSubscriptionId: nodesState.selectedSubscriptionId,
      selectedNodeKey: nodesState.selectedNodeKey,
      autoSelect: nodesState.autoSelectEnabled,
      egressPreference: settings.egressPreference,
      nodeIPv6Egress: {
        for (final n in nodesState.nodes) n.dedupKey: n.ipv6Egress,
      },
    );
    final effectiveStrategy = effectiveDecision.strategy;
    final effectiveStrategyLabel = switch (effectiveStrategy) {
      'ipv4_only' => tr('仅 IPv4（ipv4_only）'),
      'ipv6_only' => tr('仅 IPv6（ipv6_only）'),
      'prefer_ipv6' => tr('IPv6 优先（prefer_ipv6）'),
      _ => tr('IPv4 优先（prefer_ipv4）'),
    };
    final effectiveSourceLabel = switch (effectiveDecision.source) {
      DnsStrategySource.followNode => tr('跟随节点'),
      DnsStrategySource.preference => tr('开关覆盖'),
      DnsStrategySource.forcedNoIPv6 => tr('已探明无 v6，强制 v4'),
      DnsStrategySource.egressIpVersion => tr('入站出口版本档位'),
      DnsStrategySource.disabled => tr('已关闭，仅 IPv4'),
    };
    final effectiveStrategyDetail = nodesState.selectedNodeName == null
        ? trf('{0} · {1} · 未选节点', [
            effectiveStrategyLabel,
            effectiveSourceLabel,
          ])
        : trf('{0} · {1} · 当前节点 {2}', [
            effectiveStrategyLabel,
            effectiveSourceLabel,
            nodesState.selectedNodeName,
          ]);

    // 夜晚模式（0.1.2）：渐变底（#070F1C→#082E63→#0B3D84）由导航壳
    // （AppShell）的 GlassBackground 统一画，不再露 Scaffold 纯色底。
    // 0.1.27：背景收到导航壳统一画一次，这里不再自己包
    // GlassBackground——四个 tab 共用一层背景，不可能再不一致。
    // 0.1.63：顶栏是 pinned 玻璃 SliverAppBar（窄屏时页面自己画，
    // 宽屏时顶栏由 AppShell 的标准 AppBar 提供），内容在视口里从栏下
    // 滑过、被模糊；初始布局与 0.1.61 一致（首卡在栏下 16）。
    // 0.1.62 的 extendBodyBehindAppBar＋顶部/底部内边距已撤。
    final narrow = liquidGlassPageOwnsAppBar(context);
    return CustomScrollView(
      slivers: [
        if (narrow) LiquidGlassSliverAppBar(title: Text(widget.appName)),
        SliverPadding(
          padding: EdgeInsets.all(AppTokens.spacingMd),
          sliver: SliverList(
            delegate: SliverChildListDelegate([
              _SettingsSection(
                title: tr('外观'),
                children: [
                  // 外观主题：可切换的注册表（加风格主题时只在 AppThemes 里
                  // 加定义，不用改页面）；切换后全端生效，存在本地偏好里，
                  // 重启后还保持。0.1.72 按用户参照图：行右侧显示当前主题名
                  // ＋右箭头，点行从底部滑出选择框（圆圈网格一行四个，
                  // 见 [_showThemeSheet]）。
                  ListTile(
                    title: Text(tr('界面主题')),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tr(AppThemes.byId(ref.watch(appThemeProvider)).name),
                          style: TextStyle(
                            color: appThemeTokensOf(context).secondaryText,
                          ),
                        ),
                        SizedBox(width: 4),
                        AppIcon(
                          icon: AppIcons.chevronRight,
                          size: AppIconSize.sm,
                          color: appThemeTokensOf(context).secondaryText,
                        ),
                      ],
                    ),
                    onTap: () => _showThemeSheet(context),
                  ),
                  // 语言（0.1.76）：简体中文 / English，点行底部滑出
                  // 选择框；切换立即生效不重启，默认简体中文。
                  ListTile(
                    title: Text(tr('语言')),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          ref.watch(settingsProvider).locale.label,
                          style: TextStyle(
                            color: appThemeTokensOf(context).secondaryText,
                          ),
                        ),
                        SizedBox(width: 4),
                        AppIcon(
                          icon: AppIcons.chevronRight,
                          size: AppIconSize.sm,
                          color: appThemeTokensOf(context).secondaryText,
                        ),
                      ],
                    ),
                    onTap: () => _showLanguageSheet(context),
                  ),
                ],
              ),
              SizedBox(height: 24),
              _SettingsSection(
                title: tr('代理'),
                children: [
                  // 分流模式：与首页同一套 provider，改一处两处都变。
                  // 0.1.62：液态玻璃分段控件（白片 thumb .55s 主弹簧滑动）；
                  // 行为与旧 SegmentedButton 一致（_onModeChanged 仍收
                  // Set<String>，这里包一层）。
                  // 0.1.64：总高回 0.1.61 的 48（内层高 40，总高 40＋内边距 6＋边框 2）。
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 10, 16, 6),
                    child: LiquidGlassSegmented<String>(
                      segments: [
                        (value: 'rule', label: tr('规则模式')),
                        (value: 'global', label: tr('全局模式')),
                        (value: 'direct', label: tr('直连模式')),
                      ],
                      selected: modeState.mode.storageValue,
                      onChanged: (value) => _onModeChanged({value}),
                    ),
                  ),
                  // 局域网代理（0.1.14）：开关＋端口＋鉴权＋风险提示。
                  // 与首页统计格里的格子是同一份状态（lanProxyProvider），
                  // 两处互相实时同步。
                  SwitchListTile(
                    title: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr('局域网代理')),
                        IconButton(
                          icon: AppIcon(
                            icon: AppIcons.help,
                            size: AppIconSize.sm,
                          ),
                          tooltip: tr('局域网代理使用教程'),
                          padding: EdgeInsets.zero,
                          constraints: BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: _showLanHelpDialog,
                        ),
                      ],
                    ),
                    subtitle: Text(
                      !lan.enabled
                          ? tr('同一 Wi-Fi 下的其他设备可用手机做代理')
                          : lanIp == null
                          ? tr('已开启')
                          : trf('已开启 · {0}:{1}', [lanIp, lan.port]),
                    ),
                    value: lan.enabled,
                    onChanged: lan.switching ? null : _onLanProxyChanged,
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text(
                      tr('家里 Wi-Fi 可用，公共 Wi-Fi 有风险：同一 Wi-Fi 下任何人都能连这个代理、走你的流量；建议保持鉴权开启。',
                      ),
                    ),
                  ),
                  ListTile(
                    title: Text(tr('端口')),
                    subtitle: Text(tr('混合代理（HTTP+SOCKS5）监听端口')),
                    trailing: Text('${lan.port}'),
                    onTap: _showLanPortDialog,
                  ),
                  SwitchListTile(
                    title: Text(tr('用户名密码鉴权')),
                    subtitle: Text(tr('开启后连接代理须输用户名和密码')),
                    value: lan.authEnabled,
                    onChanged: _onLanAuthChanged,
                  ),
                  ListTile(
                    title: Text(tr('用户名')),
                    // 0.1.69：一键复制（点图标复制用户名，不用先进编辑弹窗再选）。
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(lan.username),
                        IconButton(
                          icon: AppIcon(
                            icon: AppIcons.copy,
                            size: AppIconSize.sm,
                          ),
                          tooltip: tr('复制用户名'),
                          onPressed: () =>
                              _copyLanCredential(lan.username, tr('用户名已复制')),
                        ),
                      ],
                    ),
                    onTap: _showLanUsernameDialog,
                  ),
                  ListTile(
                    title: Text(tr('密码')),
                    subtitle: Text(tr('连接代理时用，点一下查看或修改')),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_showLanPassword ? lan.password : '••••••••'),
                        // 0.1.69：一键复制（复制的是密码实际值，不是掩码）。
                        IconButton(
                          icon: AppIcon(
                            icon: AppIcons.copy,
                            size: AppIconSize.sm,
                          ),
                          tooltip: tr('复制密码'),
                          onPressed: () =>
                              _copyLanCredential(lan.password, tr('密码已复制')),
                        ),
                        IconButton(
                          icon: AppIcon(
                            icon: _showLanPassword
                                ? AppIcons.eyeOff
                                : AppIcons.eye,
                          ),
                          tooltip: _showLanPassword ? tr('隐藏密码') : tr('显示密码'),
                          onPressed: () => setState(
                            () => _showLanPassword = !_showLanPassword,
                          ),
                        ),
                      ],
                    ),
                    onTap: _showLanPasswordDialog,
                  ),
                ],
              ),
              SizedBox(height: 24),
              _SettingsSection(
                title: tr('通用'),
                children: [
                  SwitchListTile(
                    title: Text(tr('订阅自动更新')),
                    subtitle: Text(tr('每天自动拉一次订阅，仅 Wi-Fi 下')),
                    value: settings.autoUpdate,
                    onChanged: (value) => ref
                        .read(settingsProvider.notifier)
                        .setAutoUpdate(value),
                  ),
                  SwitchListTile(
                    title: Text(tr('通知')),
                    subtitle: Text(tr('新版本提醒')),
                    value: settings.notifications,
                    onChanged: (value) => ref
                        .read(settingsProvider.notifier)
                        .setNotifications(value),
                  ),
                  if (Platform.isWindows)
                    SwitchListTile(
                      title: Text(tr('开机自启')),
                      subtitle: Text(tr('偏好已保存，系统级接线随平台适配做')),
                      value: settings.autoStart,
                      onChanged: (value) => ref
                          .read(settingsProvider.notifier)
                          .setAutoStart(value),
                    ),
                  if (Platform.isAndroid)
                    SwitchListTile(
                      title: Text(tr('后台保活')),
                      subtitle: Text(tr('偏好已保存，系统级接线随平台适配做')),
                      value: settings.keepAlive,
                      onChanged: (value) => ref
                          .read(settingsProvider.notifier)
                          .setKeepAlive(value),
                    ),
                  if (Platform.isWindows || Platform.isMacOS) ...[
                    SwitchListTile(
                      title: Text(tr('系统代理')),
                      subtitle: Text(
                        Platform.isMacOS
                            ? tr('浏览器等认系统代理的应用走代理，不认系统代理的应用直连；首次需要输入管理员密码授权并安装特权助手，之后自动设置，关开关自动恢复原设置',
                              )
                            : tr('浏览器等认系统代理的应用走代理，不认系统代理的应用直连；关开关自动恢复原设置'),
                      ),
                      value: settings.systemProxy,
                      onChanged: _onSystemProxyChanged,
                    ),
                    SwitchListTile(
                      title: Text(tr('TUN 模式')),
                      subtitle: Text(
                        Platform.isMacOS
                            ? tr('虚拟网卡接管全部流量，不认系统代理的应用也走代理；与系统代理独立开关，首次开启需要管理员授权，切换后重载配置',
                              )
                            : tr('虚拟网卡接管全部流量，可与系统代理独立开关；切换后重载配置'),
                      ),
                      value: Platform.isMacOS
                          ? settings.macosTun
                          : settings.tun,
                      onChanged: _onTunChanged,
                    ),
                    if (noTrafficTakeover(
                      isDesktop: true,
                      tun: effectiveTunEnabled(
                        isMacOS: Platform.isMacOS,
                        settings: settings,
                      ),
                      systemProxy: settings.systemProxy,
                    ))
                      ListTile(
                        title: Text(tr('未接管流量')),
                        subtitle: Text(tr('TUN 与系统代理都关着：核心运行也不会接管流量，打开任意一个即可')),
                      ),
                    if (Platform.isMacOS) ...[
                      SwitchListTile(
                        title: Text(tr('关窗后隐藏 Dock 图标')),
                        subtitle: Text(tr('关闭窗口挂后台时只留状态栏图标，打开面板后 Dock 图标恢复')),
                        value: settings.hideDockWhenHidden,
                        onChanged: (value) => ref
                            .read(settingsProvider.notifier)
                            .setHideDockWhenHidden(value),
                      ),
                      SwitchListTile(
                        title: Text(tr('状态栏显示网速')),
                        subtitle: Text(tr('核心运行时在状态栏图标旁显示上下行速率')),
                        value: settings.statusBarSpeed,
                        onChanged: (value) => ref
                            .read(settingsProvider.notifier)
                            .setStatusBarSpeed(value),
                      ),
                      ListTile(
                        title: Text(tr('卸载特权助手')),
                        subtitle: Text(
                          tr('删除负责设置系统代理与 TUN 的特权助手；卸载前会先停止代理并恢复原设置'),
                        ),
                        onTap: _onUninstallHelper,
                      ),
                    ],
                  ] else
                    SwitchListTile(
                      title: Text(tr('TUN 模式')),
                      subtitle: Text(tr('系统级 TUN 接管流量，不开就没有代理；切换后重载配置')),
                      value: settings.tun,
                      onChanged: _onTunChanged,
                    ),
                ],
              ),
              SizedBox(height: 24),
              if (Platform.isAndroid)
                _SettingsSection(
                  title: tr('应用'),
                  children: [
                    ListTile(
                      title: Text(tr('桌面小组件')),
                      subtitle: Text(tr('长按桌面空白处添加，点一下开关代理')),
                      leading: AppIcon(icon: AppIcons.layoutGrid),
                      onTap: _showHomeWidgetHelpDialog,
                    ),
                    ListTile(
                      title: Text(tr('分应用代理')),
                      subtitle: Text(
                        _perAppProxySubtitleText(
                          ref.watch(perAppProxyProvider),
                        ),
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => PerAppProxyPage()),
                      ),
                    ),
                  ],
                ),
              if (Platform.isAndroid) SizedBox(height: 24),
              _SettingsSection(
                title: tr('高级'),
                children: [
                  // DNS 配置（0.1.72 摊平进高级区：原两层 ExpansionTile
                  // 的标题与副标题保留成一行，下面直接排出口优先与摘要）。
                  ListTile(
                    title: Text(tr('DNS 配置')),
                    subtitle: Text(tr('防泄漏已开启，不可关闭')),
                  ),
                  // 出口优先（0.1.46，P2-5；0.1.47 改真覆盖）：四档开关——
                  // 关闭一律 ipv4_only；跟随节点按选中入站的族走；手动
                  // 优先档是显式覆盖（选中了节点也生效）；选中节点已探
                  // 明无 v6 时仍是 ipv4_only（硬保护，与开关无关）。0.1.60
                  // 起选中节点带入站“出口 IP 版本”档位时，档位比开关更
                  // 具体、优先于手动优先档（但压不过“关闭”与已探明无 v6）。
                  // 见 [SingboxConfigBuilder.dnsStrategyForSelection]。
                  ListTile(
                    title: Text(tr('出口优先')),
                    subtitle: Text(
                      tr('四档：关闭 / 跟随节点 / IPv4 优先 / IPv6 优先，手动档选中节点也生效'),
                    ),
                  ),
                  RadioGroup<EgressPreference>(
                    groupValue: settings.egressPreference,
                    onChanged: (value) {
                      if (value != null) _onEgressPreferenceChanged(value);
                    },
                    child: Column(
                      children: [
                        for (final option in EgressPreference.values)
                          RadioListTile<EgressPreference>(
                            title: Text(option.label),
                            subtitle: Text(option.description),
                            value: option,
                          ),
                      ],
                    ),
                  ),
                  // 当前解析策略（0.1.46，P2-5）：实时算出来的生效值，
                  // 替换 0.1.45 那句静态文案“优先 IPv6（prefer_ipv6）”
                  //（静态文案与钉死后的实际策略对不上）。
                  ListTile(
                    title: Text(tr('当前解析策略')),
                    subtitle: Text(effectiveStrategyDetail),
                  ),
                  for (final entry in SingboxConfigBuilder.dnsSummary)
                    ListTile(
                      title: Text(entry.label),
                      subtitle: Text(entry.value),
                    ),
                  ListTile(
                    title: Text(tr('防泄漏不可关闭')),
                    subtitle: Text(tr('DNS 查询只走 DoH / DoT，不回落明文 UDP 53。')),
                  ),
                  ListTile(
                    title: Text(tr('自定义规则')),
                    subtitle: Text(
                      rules.isEmpty
                          ? tr('暂无自定义规则，默认按内置规则分流')
                          : trf('{0} 条规则（优先于内置规则）', [rules.length]),
                    ),
                  ),
                  for (final rule in rules)
                    ListTile(
                      title: Text(rule.domain),
                      subtitle: Text(rule.action.label),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: rule.enabled,
                            onChanged: (value) => ref
                                .read(customRulesProvider.notifier)
                                .setEnabled(rule.id, value),
                          ),
                          IconButton(
                            icon: AppIcon(icon: AppIcons.trash),
                            tooltip: tr('删除规则'),
                            onPressed: () => ref
                                .read(customRulesProvider.notifier)
                                .removeRule(rule.id),
                          ),
                        ],
                      ),
                    ),
                  ListTile(
                    title: Text(tr('添加规则')),
                    leading: AppIcon(icon: AppIcons.plus),
                    onTap: () => _showAddRuleDialog(),
                  ),
                  ListTile(
                    title: Text(tr('运行日志')),
                    subtitle: Text(tr('实时查看核心日志，可暂停、筛选与复制')),
                    leading: AppIcon(icon: AppIcons.scrollText),
                    onTap: () => Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => CoreLogPage())),
                  ),
                  ListTile(
                    title: Text(tr('导出诊断包')),
                    subtitle: Text(tr('版本号、状态、节点名、DNS 配置与最近错误；不含订阅链接、令牌与节点地址')),
                    leading: AppIcon(icon: AppIcons.bug),
                    onTap: _exportDiagnostics,
                  ),
                  ListTile(
                    title: Text(tr('连接检测')),
                    subtitle: Text(tr('只查本机核心与 Clash API，不发外网请求')),
                    leading: AppIcon(icon: AppIcons.network),
                    onTap: _checkConnectivity,
                  ),
                  ListTile(
                    title: Text(tr('清除缓存')),
                    subtitle: Text(tr('清除已测的节点延迟结果')),
                    leading: AppIcon(icon: AppIcons.trash),
                    onTap: _clearCache,
                  ),
                  if (Platform.isWindows || Platform.isMacOS) ...[
                    ListTile(
                      title: Text(tr('导出数据备份')),
                      subtitle: Text(
                        tr('订阅、手动节点与设置导出为 JSON 文件，换机迁移用；不含登录令牌与密码'),
                      ),
                      leading: AppIcon(icon: AppIcons.scrollText),
                      onTap: _exportDataBackup,
                    ),
                    ListTile(
                      title: Text(tr('打开数据目录')),
                      subtitle: Text(tr('订阅缓存、配置与备份文件所在目录')),
                      leading: AppIcon(icon: AppIcons.scrollText),
                      onTap: _openDataDir,
                    ),
                  ],
                ],
              ),
              SizedBox(height: 24),
              _SettingsSection(
                title: tr('关于'),
                children: [
                  ListTile(
                    title: Text(tr('客户端版本')),
                    trailing: Text(_appVersion),
                  ),
                  ListTile(
                    title: Text(tr('sing-box 核心版本')),
                    trailing: Text(_coreVersion),
                  ),
                  ListTile(
                    title: Text(tr('面板版本要求')),
                    trailing: Text('≥ 1.3.29'),
                  ),
                  ListTile(
                    title: Text(tr('远程配置版本')),
                    trailing: Text(
                      trf('v{0}{1}', [
                        remoteState.config.configVersion,
                        remoteState.offline ? tr('（上次的配置）') : '',
                      ]),
                    ),
                  ),
                  ListTile(
                    title: Text(tr('检查更新')),
                    subtitle: Text(tr('拉一次远程配置，品牌与订阅地址跟着换')),
                    // 0.1.4 C 路 P0-3：拉取最坏要几十秒，检查中给进度提示
                    // （RemoteConfigState.checking），避免用户以为没反应而
                    // 重复点；检查中再点也不开第二轮（notifier 等同一轮）。
                    trailing: remoteState.checking
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                    onTap: remoteState.checking ? null : _checkUpdate,
                  ),
                  ListTile(
                    title: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(tr('更新通道')),
                        IconButton(
                          icon: AppIcon(
                            icon: AppIcons.help,
                            size: AppIconSize.sm,
                          ),
                          tooltip: tr('更新通道使用教程'),
                          padding: EdgeInsets.zero,
                          constraints: BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: _showUpdateChannelHelpDialog,
                        ),
                      ],
                    ),
                    subtitle: Text(
                      '${settings.updateChannel.label}：${_updateChannelSubtitleText(settings.updateChannel)}',
                    ),
                    onTap: _showUpdateChannelDialog,
                  ),
                  ListTile(
                    title: Text(tr('检查应用更新')),
                    subtitle: Text(
                      updateState.pendingReady &&
                              updateState.pendingVersion != null
                          // Windows 上已下载的是 zip：副标题按 Windows 口径写
                          //（0.1.26；安卓那行还是“点击安装”）。
                          ? (Platform.isWindows || Platform.isMacOS)
                                ? trf('已下载 v{0}，点击更新并重启', [
                                    updateState.pendingVersion,
                                  ])
                                : trf('已下载 v{0}，点击安装', [
                                    updateState.pendingVersion,
                                  ])
                          : settings.updateChannel == UpdateChannel.auto
                          ? Platform.isMacOS
                                ? tr('按更新通道检查 macOS 新版本（阿里云 OSS → GitHub → 自家服务器），有新版下载后自动替换重启',
                                  )
                                : Platform.isWindows
                                ? tr('按更新通道检查 Windows 新版本（阿里云 OSS → GitHub → 自家服务器），有新版下载后自动替换重启',
                                  )
                                : tr('按更新通道检查新版本（阿里云 OSS → GitHub → 自家服务器）')
                          : Platform.isWindows
                          ? trf('从{0}检查 Windows 新版本，有新版下载后自动替换重启', [
                              settings.updateChannel.label,
                            ])
                          : Platform.isMacOS
                          ? trf('从{0}检查 macOS 新版本，有新版下载后自动替换重启', [
                              settings.updateChannel.label,
                            ])
                          : trf('从{0}检查新版本', [settings.updateChannel.label]),
                    ),
                    // 0.1.29：点后检查中给进度提示（与上面“检查更新”同一套
                    // 做法：行尾转圈＋检查中行不可点），避免用户以为没反应
                    // 而重复点；检查中再点也不开第二轮。
                    // 转圈只给手动检查：启动时的安静检查（checkQuiet）也走
                    // checking 状态，但它是“安静”的——不亮转圈、不弹东西；
                    // 而且冒烟测试泵真 App 时安静检查在沙箱里迟迟不结束，
                    // 转圈一直转会让 pumpAndSettle 永远等不到头。行不可点
                    // 倒是两种检查都一样（堵住检查中重复点弹旧结果的口子）。
                    trailing:
                        updateState.checking && updateState.fromManualCheck
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                    onTap: updateState.checking ? null : _checkAppUpdate,
                  ),
                ],
              ),
            ]),
          ),
        ),
      ],
    );
  }

  /// 添加自定义规则的弹窗：域名 + 动作；域名不合格或已存在时
  /// 提示原因、不关弹窗、不写规则。
  Future<void> _showAddRuleDialog() async {
    final domainController = TextEditingController();
    var action = CustomRuleAction.proxy;
    final saved = await showAppDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(tr('添加规则')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: domainController,
                decoration: InputDecoration(
                  labelText: tr('域名后缀'),
                  hintText: tr('例如 example.com'),
                ),
              ),
              SizedBox(height: AppTokens.spacingSm),
              // 0.1.62：液态玻璃分段控件（白片 thumb .55s 主弹簧滑动）；
              // 行为与旧 SegmentedButton 一致（选空时忽略）。
              // 0.1.64：总高回 0.1.61 的 48（内层高 40）。
              LiquidGlassSegmented<CustomRuleAction>(
                segments: [
                  (value: CustomRuleAction.proxy, label: tr('走代理')),
                  (value: CustomRuleAction.direct, label: tr('直连')),
                ],
                selected: action,
                onChanged: (selected) {
                  setDialogState(() => action = selected);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(tr('取消')),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(tr('保存')),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    final ok = await ref
        .read(customRulesProvider.notifier)
        .addRule(domainController.text, action);
    if (!ok && mounted) {
      _showSnack(tr('域名不合格或已存在，未添加'));
    }
  }
}

/// 设置页分区（0.1.72 按用户参照图）：分区标题小字（次要文字色）
/// 在上，下面一组玻璃卡装该区所有行；区与区之间由列表里的
/// SizedBox 留白。行组件沿用现有 ListTile/SwitchListTile，
/// 玻璃卡样式与首页卡片同一套（[GlassCard]），颜色全走 token，
/// 十套主题下都成立。
class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          // 标题在玻璃卡外、没有 Material 祖先时 debug 会给文字加黄
          // 下划线（072 Impeller 截图发现），包一层透明 Material。
          child: Material(
            type: MaterialType.transparency,
            child: Text(
              title,
              style: TextStyle(fontSize: 13, color: tokens.secondaryText),
            ),
          ),
        ),
        GlassCard(
          flat: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(mainAxisSize: MainAxisSize.min, children: children),
          ),
        ),
      ],
    );
  }
}

/// 主题选择框里的一格（0.1.72 参照图做法）：圆形色块＋主题名，
/// 选中项描边框圈住（点缀色边框＋淡淡的点缀底、名字加粗）。
///
/// 暗色主题圆圈用开关渐变（[AppThemeTokens.powerGradient]，主色→
/// 主色亮档）填充——暗色底色渐变都是深色、单看分不清，开关渐变
/// 亮一档；右下角再压一个点缀色小点（0.1.71 色点做法的延续），
/// 墨绿/薄荷/青色这类近色靠点缀点一眼分清。亮色主题（0.1.73）
/// 圆圈改用底色渐变（浅色渐变，一眼分清亮暗；云白与墨蓝开关
/// 渐变相同，靠这个分开）＋主色小点，边框走深色细边。
/// 点按反馈就是整端立即换色，不再叠墨水波纹。
class _ThemeSheetCell extends StatelessWidget {
  const _ThemeSheetCell({
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  final AppThemeDefinition theme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    final lightTheme = theme.brightness == Brightness.light;
    return Padding(
      padding: const EdgeInsets.all(4),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          key: ValueKey('theme-cell-${theme.id}'),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: selected
                ? tokens.gold.withValues(alpha: 0.08)
                : Colors.transparent,
            border: Border.all(
              color: selected ? tokens.gold : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: lightTheme
                            ? theme.tokens.backgroundGradient
                            : theme.tokens.powerGradient,
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      border: Border.all(
                        color: lightTheme
                            ? theme.tokens.primaryText.withValues(alpha: 0.18)
                            : Colors.white.withValues(alpha: 0.28),
                        width: 1,
                      ),
                    ),
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 15,
                      height: 15,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: lightTheme
                            ? theme.tokens.deepBlue
                            : theme.tokens.gold,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.65),
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  tr(theme.name),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                    color: selected ? null : tokens.secondaryText,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
