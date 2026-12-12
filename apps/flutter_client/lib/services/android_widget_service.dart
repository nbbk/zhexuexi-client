import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/singbox_core.dart';
import '../l10n/l10n.dart';

/// 安卓桌面小组件要显示/使用的状态快照（0.1.75）。
///
/// 原生侧把这份快照存进 SharedPreferences：app 进程不在时小组件
/// 仍能显示节点名，并据 [canStart] 判断能否直接启动核心。
/// [canStart] 为 false 的典型情况：没有节点、TUN 被关掉、远程配置
/// 要求强制更新。此时点小组件不直接起核心，而是打开 app 并自动
/// 走首页大开关逻辑，让既有提示/校验接管。
class AndroidWidgetState {
  const AndroidWidgetState({
    required this.status,
    required this.nodeName,
    required this.canStart,
  });

  final CoreStatus status;
  final String nodeName;
  final bool canStart;

  bool get running => status == CoreStatus.started;

  String get statusText => switch (status) {
    CoreStatus.started => tr('运行中'),
    CoreStatus.starting => tr('正在连接'),
    CoreStatus.stopping => tr('正在断开'),
    CoreStatus.error => tr('连接失败'),
    CoreStatus.stopped => tr('未连接'),
  };

  Map<String, Object> toChannelMap({required bool includeStatus}) => {
    if (includeStatus) 'status': status.name,
    if (includeStatus) 'statusText': statusText,
    'nodeName': nodeName.trim().isEmpty ? tr('未选择节点') : nodeName.trim(),
    'canStart': canStart,
  };
}

/// 从当前核心状态与界面状态推导小组件快照（纯函数，可单测）。
AndroidWidgetState deriveAndroidWidgetState({
  required CoreStatus status,
  required String? selectedNodeName,
  required bool hasNodes,
  required bool tunEnabled,
  required bool forceUpdateRequired,
}) {
  return AndroidWidgetState(
    status: status,
    nodeName: selectedNodeName?.trim().isNotEmpty == true
        ? selectedNodeName!.trim()
        : tr('未选择节点'),
    canStart: hasNodes && tunEnabled && !forceUpdateRequired,
  );
}

/// Dart ↔ 安卓桌面小组件的同步通道（0.1.75）。
///
/// - [update]：把状态/节点名/可直启标志写给原生侧并刷新小组件；
/// - 原生侧在需要打开 app 才能开关时，经 `widgetToggleRequested`
///   回调 Dart；冷启动时先记 pending，首页就绪后 [consumePendingToggle]
///   取走并走既有大开关逻辑。
class AndroidWidgetService {
  AndroidWidgetService({MethodChannel? channel, bool? isAndroid})
    : _channel =
          channel ??
          const MethodChannel('com.zhexuexi.client/home_widget'),
      _isAndroid = isAndroid ?? Platform.isAndroid {
    if (_isAndroid) {
      _channel.setMethodCallHandler(_handleNativeCall);
    }
  }

  final MethodChannel _channel;
  final bool _isAndroid;

  void Function()? _toggleCallback;
  bool _pendingToggle = false;
  AndroidWidgetState? _lastSent;
  bool _lastSentIncludedStatus = false;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'widgetToggleRequested') {
      requestToggle();
    }
    return null;
  }

  /// 首页注册自动开关回调；注册前到达的请求先记 pending。
  void setToggleCallback(void Function()? callback) {
    _toggleCallback = callback;
    if (callback != null && _pendingToggle) {
      _pendingToggle = false;
      callback();
    }
  }

  void requestToggle() {
    final callback = _toggleCallback;
    if (callback == null) {
      _pendingToggle = true;
    } else {
      callback();
    }
  }

  /// 冷启动时原生侧暂存的自动开关请求（取走即清）。
  Future<bool> consumePendingToggle() async {
    if (!_isAndroid) return false;
    if (_pendingToggle) {
      _pendingToggle = false;
      return true;
    }
    try {
      return await _channel.invokeMethod<bool>('consumePendingToggle') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 同步小组件状态。非安卓直接返回；通道失败不影响主流程。
  ///
  /// [includeStatus] 为 false 时只更新节点名与可直启标志，不覆盖
  /// 原生侧已知的核心状态——冷启动核心 init 完成前，Dart 侧默认
  /// stopped 不能把正在运行的小组件误刷成未连接。
  Future<void> update(
    AndroidWidgetState state, {
    bool includeStatus = true,
  }) async {
    if (!_isAndroid) return;
    final last = _lastSent;
    if (last != null &&
        last.status == state.status &&
        last.nodeName == state.nodeName &&
        last.canStart == state.canStart &&
        (!includeStatus || _lastSentIncludedStatus)) {
      return;
    }
    try {
      await _channel.invokeMethod<void>(
        'updateWidget',
        state.toChannelMap(includeStatus: includeStatus),
      );
      _lastSent = state;
      _lastSentIncludedStatus = includeStatus || _lastSentIncludedStatus;
    } catch (_) {
      // 小组件同步失败不能拖垮开关/切节点主流程。
    }
  }
}

final androidWidgetServiceProvider = Provider<AndroidWidgetService>((ref) {
  return AndroidWidgetService();
});
