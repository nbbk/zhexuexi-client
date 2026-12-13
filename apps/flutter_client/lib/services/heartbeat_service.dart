import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../brand/remote_config.dart';
import 'auth_notifier.dart';
import 'auth_service.dart';
import 'remote_config_notifier.dart';

/// 登录会话保活上报（0.1.81，内部功能，无界面）。
///
/// 口径：登录用户且代理运行中时每 60 秒向面板报一次，代理开启时
/// 立即报一次；未登录（免登录粘贴模式）不报；代理关停即停。
/// 任何失败（网络、401、超时、存储读失败）一律静默，下个周期
/// 再试，绝不弹窗、绝不影响代理开关/测速/订阅刷新。令牌过期
/// 走现有登录失效流程，这里不单独处理。
class HeartbeatService {
  HeartbeatService({
    Dio? dio,
    required Future<String?> Function() readToken,
    required Future<String?> Function() readDomain,
    required Future<int?> Function() readPort,
    String? platform,
    String appVersionValue = appVersion,
    Duration period = const Duration(seconds: 60),
    Future<SharedPreferences> Function()? loadPrefs,
    Random? rng,
  }) : _dio = dio ?? Dio(),
       _tokenReader = readToken,
       _domainReader = readDomain,
       _portReader = readPort,
       _platform = platform ?? currentPlatformName(),
       _version = appVersionValue,
       _interval = period,
       _prefsLoader = loadPrefs ?? SharedPreferences.getInstance,
       _random = rng ?? Random.secure();

  final Dio _dio;
  final Future<String?> Function() _tokenReader;
  final Future<String?> Function() _domainReader;
  final Future<int?> Function() _portReader;
  final String _platform;
  final String _version;
  final Duration _interval;
  final Future<SharedPreferences> Function() _prefsLoader;
  final Random _random;

  /// 本机设备标识的存储键（随机生成，不取硬件标识）。
  static const String deviceIdKey = 'client_device_id';

  /// 单次请求超时：短超时，失败不立即重试（下个周期再试）。
  static const Duration _timeout = Duration(seconds: 5);

  Timer? _timer;
  bool _running = false;
  bool _sending = false;

  /// 当前是否处于上报周期中（代理运行中）。
  bool get active => _running;

  /// 平板判定阈值：屏幕最小宽度 ≥600dp 算平板（安卓/iOS 同口径）。
  static const double tabletMinShortestSideDp = 600;

  /// 按系统与屏幕最小宽度（dp）归类平台名（面板契约口径）：
  /// android_phone / android_tablet / windows / macos /
  /// ios_phone / ios_tablet / android_tv（预留）/ linux。
  /// 纯函数，测试直接测它。
  static String platformNameFor({
    required String os,
    required double shortestSideDp,
  }) {
    final tablet = shortestSideDp >= tabletMinShortestSideDp;
    return switch (os) {
      'android' => tablet ? 'android_tablet' : 'android_phone',
      'ios' => tablet ? 'ios_tablet' : 'ios_phone',
      'windows' => 'windows',
      'macos' => 'macos',
      'linux' => 'linux',
      _ => 'other',
    };
  }

  /// 当前运行平台名：系统取 dart:io，屏幕最小宽度取主视图
  /// 逻辑尺寸短边；取不到视图时按手机口径（短边 0）。
  static String currentPlatformName() {
    final os = Platform.isAndroid
        ? 'android'
        : Platform.isWindows
        ? 'windows'
        : Platform.isMacOS
        ? 'macos'
        : Platform.isIOS
        ? 'ios'
        : Platform.isLinux
        ? 'linux'
        : 'other';
    var shortestSideDp = 0.0;
    try {
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      final logical = view.physicalSize / view.devicePixelRatio;
      shortestSideDp = logical.shortestSide;
    } catch (_) {
      // 无视图（测试等）按手机口径。
    }
    return platformNameFor(os: os, shortestSideDp: shortestSideDp);
  }

  /// 代理状态变化时调用：运行中启动周期（并立即报一次），
  /// 停下/出错即停。重复调用同状态不重复建定时器。
  void setProxyRunning(bool running) {
    if (running == _running) return;
    _running = running;
    _timer?.cancel();
    _timer = null;
    if (!running) return;
    unawaited(sendOnce());
    _timer = Timer.periodic(_interval, (_) => unawaited(sendOnce()));
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _running = false;
  }

  /// 读或生成本机设备标识：首次生成随机标识存本地，之后复用；
  /// 卸载重装本地存储清空，自然换新。格式满足面板契约
  /// （8-64 位字母数字与 -/_）。
  Future<String> deviceId() async {
    final prefs = await _prefsLoader();
    final existing = prefs.getString(deviceIdKey);
    if (existing != null && _isValidDeviceId(existing)) return existing;
    final generated = _generateDeviceId();
    await prefs.setString(deviceIdKey, generated);
    return generated;
  }

  static bool _isValidDeviceId(String value) =>
      RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(value);

  String _generateDeviceId() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final buffer = StringBuffer('dev-');
    for (var i = 0; i < 24; i++) {
      buffer.write(chars[_random.nextInt(chars.length)]);
    }
    return buffer.toString();
  }

  /// 报一次。未登录（无会话令牌）或面板域名未知时直接跳过；
  /// 任何异常静默吞掉，绝不向上抛。并发调用只发一份。
  Future<void> sendOnce() async {
    if (_sending) return;
    _sending = true;
    try {
      final token = await _tokenReader();
      if (token == null || token.isEmpty) return;
      final rawDomain = await _domainReader();
      final domain = AuthService.normalizePanelDomain(rawDomain ?? '');
      if (domain.isEmpty) return;
      final port = await _portReader() ?? AuthService.defaultLoginPort;
      final id = await deviceId();
      await _dio.post<dynamic>(
        'https://$domain:$port/api/v1/client/heartbeat',
        data: {
          'device_id': id,
          'platform': _platform,
          'app_version': _version,
        },
        options: Options(
          headers: {
            'Authorization': 'Bearer $token',
            'User-Agent': 'Zhexuexi/0.1.0',
          },
          connectTimeout: _timeout,
          sendTimeout: _timeout,
          receiveTimeout: _timeout,
          // 非 2xx 也算失败静默处理，不让 Dio 抛错走异常路。
          validateStatus: (_) => true,
        ),
      );
    } catch (_) {
      // 静默：下个周期再试，不影响任何现有功能。
    } finally {
      _sending = false;
    }
  }
}

/// 全项目共用的心跳服务：复用现有登录态存储与面板域名解析
/// （上次登录域名优先，远程配置 panelDomain 兜底）。
final heartbeatServiceProvider = Provider<HeartbeatService>((ref) {
  final auth = ref.read(authServiceProvider);
  final service = HeartbeatService(
    readToken: auth.readSessionToken,
    readDomain: () async {
      final last = await auth.readLastPanelDomain();
      if (last != null && last.isNotEmpty) return last;
      return ref.read(remoteConfigProvider).config.panelDomain;
    },
    readPort: auth.readRememberedPort,
  );
  ref.onDispose(service.dispose);
  return service;
});
