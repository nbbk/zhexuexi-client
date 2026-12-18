import 'dart:ui' show AppLifecycleState;

/// 窗口是否还看得见、该不该继续实时刷新（0.1.99）。
///
/// 桌面端失焦（点到别的窗口）时 Flutter 给的是
/// [AppLifecycleState.inactive]，窗口仍在屏幕上看得见；
/// 最小化/关窗挂后台才是 [AppLifecycleState.hidden]。
/// 0.1.94 性能优化把非 resumed 一律当不可见，Windows 首页
/// 实时速率一切走窗口就冻住（样本照收、只是不重建），
/// 大开关呼吸与公告滚动同症。
///
/// 口径：resumed 与 inactive 都算可见，实时速率、连接时长
/// 与动画照常；hidden/paused/detached 才停渲染省电，
/// 恢复可见时由各处监听立即刷新，不冻旧值。
/// [state] 为 null（启动初期还没投递过）按可见处理。
bool lifecycleAllowsRealtime(AppLifecycleState? state) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    state == AppLifecycleState.inactive;
