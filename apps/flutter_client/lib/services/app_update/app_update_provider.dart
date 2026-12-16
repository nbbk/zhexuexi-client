import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core_provider.dart';
import '../../core/singbox_core.dart';
import '../lan_proxy_notifier.dart';
import '../remote_config_notifier.dart';
import '../settings_notifier.dart';
import 'app_updater.dart';
import 'github_update_source.dart';
import 'macos_self_update.dart';
import 'oss_update_source.dart';
import 'self_hosted_update_source.dart';
import 'update_http.dart';
import 'update_source.dart';
import 'windows_self_update.dart';
import '../../l10n/l10n.dart';

/// 更新器（可注入 fake 做测试）：三通道按顺序兜底——阿里云 OSS →
/// GitHub → 自家服务器；设置里可固定选一个（默认自动）。
/// 通道地址都走远程配置（见 `RemoteConfig` 的
/// `updateOssBaseUrl` / `updateOssVersionPath` /
/// `updateServerBaseUrl` / `updateVersionPath`）；远程配置更新后
/// 更新器跟着重建，不用重启客户端；改地址不用发版。
///
/// 更新下载走代理（0.1.16）：GitHub 查版与 APK 下载共用一个
/// [UpdateHttp]——核心开着先走本机 127.0.0.1:2080 代理，代理不通
/// 回落直连，核心没开直接直连。端口与鉴权从局域网代理设置取
/// （端口可改；鉴权开着时 mixed 入站要账号密码），设置变了更新
/// 器跟着重建。OSS 通道同款（公网地址，走代理与直连都通）；
/// 自托管通道不走这个（它的服务器地址是运营方配的，不一定在公网），
/// 仍直连。
final appUpdaterProvider = Provider<AppUpdater>((ref) {
  final config = ref.watch(remoteConfigProvider).config;
  final channel = ref.watch(settingsProvider).updateChannel;
  final lan = ref.watch(lanProxyProvider);
  final http = UpdateHttp(
    coreRunning: () =>
        ref.read(coreServiceProvider).status == CoreStatus.started,
    proxyPort: lan.port,
    proxyCredentials: lan.authCredentials,
  );
  const macosReleasePageUrl =
      'https://github.com/${GitHubUpdateSource.repoOwner}/${GitHubUpdateSource.repoName}/releases/latest';
  final macosArch = currentMacosArch();
  final oss = OssUpdateSource(
    http: http,
    baseUrl: config.updateOssBaseUrl,
    versionPath: config.updateOssVersionPath,
    windows: Platform.isWindows,
    macos: Platform.isMacOS,
    macosArch: macosArch,
    macosReleasePageUrl: macosReleasePageUrl,
  );
  // Windows 上 GitHub 通道走 Windows 分支：0.1.26 起取 Windows zip
  // 应用内下载（下载 → 解压 → 脚本替换重启），不再只给下载链接；
  // 安卓流程不动。
  final github = GitHubUpdateSource(
    http: http,
    windows: Platform.isWindows,
    macos: Platform.isMacOS,
    macosArch: macosArch,
  );
  final selfHosted = SelfHostedUpdateSource(
    baseUrl: config.updateServerBaseUrl,
    versionPath: config.updateVersionPath,
    windows: Platform.isWindows,
    macos: Platform.isMacOS,
    macosArch: macosArch,
    macosReleasePageUrl: macosReleasePageUrl,
  );
  // 固定到某一通道后只走它（失败不换通道、如实报错，方便定位问题）；
  // 自动时按 OSS → GitHub → 自托管顺序兜底。
  final sources = switch (channel) {
    UpdateChannel.oss => <UpdateSource>[oss],
    UpdateChannel.github => <UpdateSource>[github],
    UpdateChannel.selfHosted => <UpdateSource>[selfHosted],
    UpdateChannel.auto => <UpdateSource>[oss, github, selfHosted],
  };
  return AppUpdater(
    sources: sources,
    http: http,
    // Windows 自更新（0.1.26）：只在 Windows 上接；其余平台传 null，
    // zip 安装直接报不支持。
    // 更新重启前先停核心（0.1.31）：停代理＋杀残留测速核心，不留
    // 孤儿占 2080 / 锁安装文件夹（0.1.30 真机教训）。
    windowsSelfUpdater: Platform.isWindows
        ? WindowsSelfUpdater(
            beforeExit: () =>
                ref.read(coreServiceProvider).shutdownForExit(),
          )
        : null,
    // macOS 自更新（0.1.89）：只在 macOS 上接；交换 bundle 前
    // 停核心（恢复系统代理/DNS、停 TUN root 核心），数据在包
    // 外不受影响。
    macosSelfUpdater: Platform.isMacOS
        ? MacosSelfUpdater(
            beforeExit: () =>
                ref.read(coreServiceProvider).shutdownForExit(),
          )
        : null,
  );
});

/// 查版状态（启动安静查与设置页手动查共用）。
enum AppUpdateStatus { idle, checking, available, upToDate, failed }

class AppUpdateState {
  const AppUpdateState({
    this.status = AppUpdateStatus.idle,
    this.latest,
    this.currentVersion,
    this.message,
    this.lastCheckedAt,
    this.pendingReady = false,
    this.pendingVersion,
    this.fromManualCheck = false,
  });

  final AppUpdateStatus status;

  /// 是不是正在查新版（0.1.29）：从 status 推导，不另存字段——
  /// checkManual 开头把 status 置为 checking、结束时整包换成
  /// 新状态，推导值不可能与 status 脱节。设置页“检查应用更新”
  /// 行上用它显示转圈、检查中置空 onTap（与远程配置
  /// RemoteConfigState.checking 同一套做法）。
  bool get checking => status == AppUpdateStatus.checking;

  /// 有新版时才有值（弹窗用它）。
  final UpdateReleaseInfo? latest;

  /// 已是最新时本机版本号（设置页手动查的提示用）。
  final String? currentVersion;

  /// 失败时的原因 / 已是最新时的说明（设置页手动查的提示用）。
  final String? message;

  final DateTime? lastCheckedAt;

  /// 有新版且安装包已下载好、校验通过（设置页行上显示
  /// “已下载 vX.Y.Z，点击安装”，点一下直接调安装，不用重下）。
  final bool pendingReady;

  /// 待安装的版本号（pendingReady 为真时才有值）。
  final String? pendingVersion;

  /// 这次 available 是不是设置页手动查出来的（是的话由设置页
  /// 自己弹更新弹窗，main.dart 的监听不再弹，不连弹两个）。
  final bool fromManualCheck;

  AppUpdateState copyWith({
    AppUpdateStatus? status,
    UpdateReleaseInfo? latest,
    String? currentVersion,
    String? message,
    DateTime? lastCheckedAt,
    bool? pendingReady,
    String? pendingVersion,
    bool? fromManualCheck,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      latest: latest ?? this.latest,
      currentVersion: currentVersion ?? this.currentVersion,
      message: message ?? this.message,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      pendingReady: pendingReady ?? this.pendingReady,
      pendingVersion: pendingVersion ?? this.pendingVersion,
      fromManualCheck: fromManualCheck ?? this.fromManualCheck,
    );
  }
}

/// 应用内更新的状态管理。
///
/// - 启动时 [checkQuiet]：安静查一次；无网络、已是最新、全部通道
///   失败时都不弹任何东西，只有查到新版才把状态置为 available，
///   由 main.dart 的监听弹一次提示。
/// - 设置页手动查 [checkManual]：返回结果，设置页按结果给提示
///   （已是最新 / 失败原因 / 有新版弹更新弹窗）。
class AppUpdateNotifier extends Notifier<AppUpdateState> {
  @override
  AppUpdateState build() => const AppUpdateState();

  bool _checking = false;
  AppUpdateCheckResult? _lastResult;

  /// 查到新版时已下载好的安装包（校验通过的待安装包；没有时为 null）。
  /// 设置页与 main.dart 的监听用它直接调安装，不用重下。
  DownloadedApk? _pendingApk;

  /// 同上（只读）。
  DownloadedApk? get pendingApk => _pendingApk;

  /// 启动时安静查一次：绝不抛错，失败只记状态，不弹框。
  Future<void> checkQuiet() async {
    final result = await checkManual(manual: false);
    // 安静规则：只有“有新版”才留状态给界面弹提示；其余状态
    // （已是最新/失败）不留给界面，避免启动时弹错误框打扰用户。
    if (result.status != AppUpdateCheckStatus.available) {
      state = const AppUpdateState(lastCheckedAt: null);
    }
  }

  /// 只刷新待安装状态（不查版）：设置页打开时调，行上直接显示
  /// “已下载 vX.Y.Z，点击安装”。读记录失败不阻断设置页，
  /// 只是不显示“已下载”。
  Future<void> refreshPending() async {
    try {
      final updater = ref.read(appUpdaterProvider);
      final record = await updater.pendingRecord();
      if (record == null) {
        _pendingApk = null;
        if (state.pendingReady) {
          state = AppUpdateState(
            status: state.status,
            latest: state.latest,
            currentVersion: state.currentVersion,
            message: state.message,
            lastCheckedAt: state.lastCheckedAt,
            fromManualCheck: state.fromManualCheck,
          );
        }
        return;
      }
      final apk = await updater.pendingInstall();
      _pendingApk = apk;
      state = AppUpdateState(
        status: state.status,
        latest: state.latest,
        currentVersion: state.currentVersion,
        message: state.message,
        lastCheckedAt: state.lastCheckedAt,
        pendingReady: apk != null,
        pendingVersion: apk != null ? record.version : null,
        fromManualCheck: state.fromManualCheck,
      );
    } catch (_) {
      // 读记录失败不阻断设置页，只是不显示“已下载”。
    }
  }

  /// 查一次新版（手动入口与安静检查共用）：正在查时再调直接返回
  /// 上次的结果，不开第二轮。
  Future<AppUpdateCheckResult> checkManual({bool manual = true}) async {
    if (_checking) {
      // 正在查时再调直接返回上次的结果，不开第二轮。
      return _lastResult ?? const AppUpdateCheckResult.failed([]);
    }
    _checking = true;
    // 检查中就把 fromManualCheck 置上（不只在结果里写）：设置页
    // 的转圈只给手动检查（见 settings_page.dart），安静检查
    // （启动时 checkQuiet）不亮转圈、不打扰用户；同时 main.dart
    // 的新版提示监听读它跳过手动查的弹窗，结果时值已经是对的。
    state = state.copyWith(
      status: AppUpdateStatus.checking,
      fromManualCheck: manual,
    );
    try {
      final updater = ref.read(appUpdaterProvider);
      final result = await updater.checkLatest();
      _lastResult = result;
      // 先清掉旧的待安装包；available 分支有待安装包时再填。
      _pendingApk = null;
      state = switch (result.status) {
        AppUpdateCheckStatus.available => await _availableState(
            result,
            updater,
            manual,
          ),
        AppUpdateCheckStatus.upToDate => AppUpdateState(
            status: AppUpdateStatus.upToDate,
            currentVersion: result.currentVersion,
            message:
                trf('已是最新版本（v{0}，{1} 上最新也是 v{2}）。', [result.currentVersion, result.sourceName, result.latestVersion]),
            lastCheckedAt: DateTime.now(),
            fromManualCheck: manual,
          ),
        AppUpdateCheckStatus.failed => AppUpdateState(
            status: AppUpdateStatus.failed,
            message: result.failureMessage,
            lastCheckedAt: DateTime.now(),
            fromManualCheck: manual,
          ),
      };
      return result;
    } finally {
      _checking = false;
    }
  }

  /// 有新版时的状态：先看待安装记录——安装包已下载好、校验通过
  /// 时直接给安装入口，不用重下。
  Future<AppUpdateState> _availableState(
    AppUpdateCheckResult result,
    AppUpdater updater,
    bool manual,
  ) async {
    DownloadedApk? pending;
    try {
      pending = await updater.pendingInstall();
    } catch (_) {
      pending = null;
    }
    _pendingApk = pending;
    return AppUpdateState(
      status: AppUpdateStatus.available,
      latest: result.latest,
      lastCheckedAt: DateTime.now(),
      pendingReady: pending != null,
      pendingVersion: pending != null ? result.latest!.version : null,
      fromManualCheck: manual,
    );
  }
}

final appUpdateProvider =
    NotifierProvider<AppUpdateNotifier, AppUpdateState>(
  AppUpdateNotifier.new,
);
