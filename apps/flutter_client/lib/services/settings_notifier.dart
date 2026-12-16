import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/egress_preference.dart';
import '../l10n/l10n.dart';

/// 更新通道（0.1.37：三通道更新源，设置里可固定选一个，默认自动）。
/// - [auto]：按顺序试阿里云 OSS → GitHub → 自家服务器，前面失败
///   自动换下一个；
/// - 其余三项：只走固定那一个通道，失败不换通道、如实报错，
///   方便定位是哪条通道出了问题。
enum UpdateChannel {
  auto('auto', '自动'),
  oss('oss', '阿里云 OSS'),
  github('github', 'GitHub'),
  selfHosted('selfhosted', '自家服务器');

  const UpdateChannel(this.key, this._label);

  /// 持久化用的键。
  final String key;

  final String _label;

  /// 设置页显示名（随界面语言）。
  String get label => tr(_label);

  static UpdateChannel fromKey(String? key) =>
      UpdateChannel.values.firstWhere(
        (c) => c.key == key,
        orElse: () => UpdateChannel.auto,
      );
}

/// 设置页各项开关的状态（切片 6）。
///
/// 全部存在 shared_preferences（只存布尔值，不含订阅与令牌）。
/// 开机自启（Windows）与后台保活（Android）只存偏好：系统级接线
/// （Windows 注册表 / 开机启动项、Android 前台服务保活）随平台适配
/// 做，MVP 先记偏好、界面只在对应平台上显示该行；通知开关同样只存
/// 偏好，通知推送本身后续版本接入。
class SettingsState {
  const SettingsState({
    this.autoUpdate = true,
    this.notifications = true,
    this.autoStart = false,
    this.keepAlive = false,
    this.tun = true,
    this.systemProxy = true,
    this.updateChannel = UpdateChannel.auto,
    this.egressPreference = EgressPreference.followNode,
    this.locale = AppLocale.zh,
  });

  /// 订阅自动更新（切片 5）：每天一次、仅 Wi-Fi；关掉后 App 启动
  /// 与我的页打开时都不再自动拉订阅，手动刷新不受影响。
  final bool autoUpdate;

  /// 通知（偏好已存，推送功能后续版本接入）。
  final bool notifications;

  /// 开机自启（Windows，偏好已存，系统级接线随平台适配做）。
  final bool autoStart;

  /// 后台保活（Android，偏好已存，系统级接线随平台适配做）。
  final bool keepAlive;

  /// TUN 模式：开启后配置里加一条 tun 入站（见
  /// [SingboxConfigBuilder.build] 的 `tunEnabled`），下次生成配置
  /// 时生效；核心在跑时切换会立即重载配置。
  ///
  /// 默认开启（2026-11-26 问题 6）：TUN 是系统级流量接管的唯一
  /// 入口，关掉时配置里只有 127.0.0.1:2080 的 mixed 入站，没有任何
  /// 流量进核心，但核心照样报 Started、首页照样显示“运行中”
  /// （假运行、无 VPN 标识）。从未改过该开关的用户默认开；
  /// 明确关过的用户保持关（不强行改回）。
  final bool tun;

  /// Windows 系统代理（0.1.88）：核心启动时把系统代理指向本机
  /// mixed 入站，浏览器等认系统代理的应用走代理；与 TUN 独立
  /// 开关，可单开、双开、都关（都关核心照跑但不接管流量）。
  /// 默认开；仅 Windows 显示/生效，macOS 本来就是系统代理模式
  /// （恒开、无此开关），安卓走 VPN/TUN 不受影响。
  final bool systemProxy;

  /// 应用内更新的通道选择（0.1.37）：默认自动（三通道按顺序兜底）；
  /// 固定到某一通道后只走它。只存选择本身，通道地址走远程配置。
  final UpdateChannel updateChannel;

  /// 出口优先（0.1.46，P2-5；0.1.47 四档，默认“跟随节点”）：
  /// 跟选中入站的族走（默认）；手动优先档是显式覆盖；关闭一律
  /// ipv4_only。只改默认 DNS 策略与 TUN v6 路由，不碰已钉死的节点
  /// 选择；生效逻辑见 [SingboxConfigBuilder.dnsStrategyForSelection]。
  final EgressPreference egressPreference;

  /// 界面语言（0.1.76）：简体中文 / English，默认简体中文
  /// （老用户升级不变）；切换立即生效，见 l10n/l10n.dart。
  final AppLocale locale;

  SettingsState copyWith({
    bool? autoUpdate,
    bool? notifications,
    bool? autoStart,
    bool? keepAlive,
    bool? tun,
    bool? systemProxy,
    UpdateChannel? updateChannel,
    EgressPreference? egressPreference,
    AppLocale? locale,
  }) {
    return SettingsState(
      autoUpdate: autoUpdate ?? this.autoUpdate,
      notifications: notifications ?? this.notifications,
      autoStart: autoStart ?? this.autoStart,
      keepAlive: keepAlive ?? this.keepAlive,
      tun: tun ?? this.tun,
      systemProxy: systemProxy ?? this.systemProxy,
      updateChannel: updateChannel ?? this.updateChannel,
      egressPreference: egressPreference ?? this.egressPreference,
      locale: locale ?? this.locale,
    );
  }
}

/// 设置页开关的状态管理（切片 6）。
///
/// 读持久化是异步的：先给默认值，再把存过的值读回来覆盖。调用方
/// 读到的默认值与“用户没改过”一致（自动更新、通知与 TUN 默认开），不会
/// 因为读回时机晚了一步就把开关闪成反的。
class SettingsNotifier extends Notifier<SettingsState> {
  static const String _autoUpdateKey = 'settings_auto_update';
  static const String _notificationsKey = 'settings_notifications';
  static const String _autoStartKey = 'settings_auto_start';
  static const String _keepAliveKey = 'settings_keep_alive';
  static const String _tunKey = 'settings_tun';
  static const String _systemProxyKey = 'settings_system_proxy';
  static const String _updateChannelKey = 'settings_update_channel';
  static const String _egressPreferenceKey = 'settings_egress_preference';
  static const String _localeKey = 'app_locale';
  // 0.1.47 一次性迁移标记：0.1.46 存的默认档键也是 `prefer_ipv4`，
  // 与本版显式“IPv4 优先”档的键相同。第一次启动时把旧的默认档改写
  // 成 `follow_node`（0.1.46 默认实际效果就是跟节点走，行为不变），
  // 之后再存 `prefer_ipv4` 就是用户显式点的档，不再迁移。
  static const String _egressPreferenceMigratedKey =
      'settings_egress_preference_migrated_047';

  /// 读出口优先的存值并做 0.1.47 一次性迁移（见上）。
  ///
  /// 只有“存的是 `prefer_ipv4` 且还没迁过”才改写：0.1.46 的默认档
  /// 就是这个键（用户没动过开关也存它），改成 `follow_node` 后行
  /// 为不变；0.1.47 里用户显式点的“IPv4 优先”同样存这个键，但那
  /// 时标记已立，不会再被改写。迁移失败（写盘抛错）也不影响本次读
  /// 值——下次启动再迁一次。
  Future<String?> _migratedEgressPreferenceKey(
    SharedPreferences prefs,
  ) async {
    final stored = prefs.getString(_egressPreferenceKey);
    if (stored != EgressPreference.preferIPv4.key) return stored;
    if (prefs.getBool(_egressPreferenceMigratedKey) ?? false) {
      return stored;
    }
    try {
      await prefs.setString(
        _egressPreferenceKey,
        EgressPreference.followNode.key,
      );
      await prefs.setBool(_egressPreferenceMigratedKey, true);
      return EgressPreference.followNode.key;
    } catch (_) {
      return stored;
    }
  }

  @override
  SettingsState build() {
    Future(() async {
      final prefs = await SharedPreferences.getInstance();
      state = SettingsState(
        autoUpdate: prefs.getBool(_autoUpdateKey) ?? true,
        notifications: prefs.getBool(_notificationsKey) ?? true,
        autoStart: prefs.getBool(_autoStartKey) ?? false,
        keepAlive: prefs.getBool(_keepAliveKey) ?? false,
        tun: prefs.getBool(_tunKey) ?? true,
        systemProxy: prefs.getBool(_systemProxyKey) ?? true,
        updateChannel:
            UpdateChannel.fromKey(prefs.getString(_updateChannelKey)),
        egressPreference: EgressPreference.fromKey(
          await _migratedEgressPreferenceKey(prefs),
        ),
        locale: AppLocale.fromKey(prefs.getString(_localeKey)),
      );
      setAppLocale(state.locale);
    });
    return const SettingsState();
  }

  Future<void> setAutoUpdate(bool value) async {
    state = state.copyWith(autoUpdate: value);
    await _save(_autoUpdateKey, value);
  }

  Future<void> setNotifications(bool value) async {
    state = state.copyWith(notifications: value);
    await _save(_notificationsKey, value);
  }

  Future<void> setAutoStart(bool value) async {
    state = state.copyWith(autoStart: value);
    await _save(_autoStartKey, value);
  }

  Future<void> setKeepAlive(bool value) async {
    state = state.copyWith(keepAlive: value);
    await _save(_keepAliveKey, value);
  }

  Future<void> setTun(bool value) async {
    state = state.copyWith(tun: value);
    await _save(_tunKey, value);
  }

  /// Windows 系统代理开关（0.1.88）：只记偏好；同步到插件与
  /// 核心在跑时立即应用/恢复由调用方经
  /// windows_system_proxy.dart 的单点函数做。
  Future<void> setSystemProxy(bool value) async {
    state = state.copyWith(systemProxy: value);
    await _save(_systemProxyKey, value);
  }

  /// 更新通道选择（0.1.37）：只存选择本身，通道地址走远程配置；
  /// 存失败不影响本次选择（下次启动回落自动）。
  Future<void> setUpdateChannel(UpdateChannel channel) async {
    state = state.copyWith(updateChannel: channel);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_updateChannelKey, channel.key);
    } catch (_) {
      // 持久化失败不影响本次操作：下次启动回落默认值。
    }
  }

  /// 出口优先（0.1.46，P2-5）：只存选择本身；改完要调用方重建配置
  /// 才生效（设置页调 `rebuildConfigWithCurrentSettings`，与 TUN
  /// 开关同一口径）。存失败不影响本次选择（下次启动回落默认值）。
  Future<void> setEgressPreference(EgressPreference preference) async {
    state = state.copyWith(egressPreference: preference);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_egressPreferenceKey, preference.key);
    } catch (_) {
      // 持久化失败不影响本次操作：下次启动回落默认值。
    }
  }

  /// 界面语言（0.1.76）：改全局语言并整树重建（根组件监听
  /// appLocaleListenable），立即生效不重启；存失败不影响本次
  /// 选择（下次启动回落简体中文）。
  Future<void> setLocale(AppLocale locale) async {
    state = state.copyWith(locale: locale);
    setAppLocale(locale);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_localeKey, locale.key);
    } catch (_) {
      // 持久化失败不影响本次操作：下次启动回落默认值。
    }
  }

  Future<void> _save(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (_) {
      // 持久化失败不影响本次操作：下次启动回落默认值。
    }
  }
}

/// 设置页开关（全项目共用这一个 provider，设置页、自动更新、配置
/// 生成都读它）。
final settingsProvider =
    NotifierProvider<SettingsNotifier, SettingsState>(
      SettingsNotifier.new,
    );

/// 启动大开关前是否强制打开 TUN（0.1.88 口径）：
/// 安卓 VPN 必须 TUN，关着自动打开（原行为不变）；Windows
/// TUN 改可选（系统代理可独立接管），不强制；macOS 无 TUN
/// 入站（applyNodes 单点压 false），不强制。
bool forceTunOnStart({required bool isAndroid, required bool tun}) =>
    isAndroid && !tun;

/// Windows 双关判定（0.1.88）：TUN 与系统代理都关时核心照跑
/// 但不接管任何流量，界面文案须说清，防假运行误解。
bool noTrafficTakeover({
  required bool isWindows,
  required bool tun,
  required bool systemProxy,
}) => isWindows && !tun && !systemProxy;
