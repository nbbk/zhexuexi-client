import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';

/// 分应用代理状态（Android 专属，0.1.41：白名单/黑名单两种模式）。
///
/// 模式（落盘值，见 [CsSettingsStorage]，与原生 VPNService.openTun
/// 读的是同一份 MMKV）：
/// - 0 关闭：全部应用走代理；
/// - 1 白名单：仅选中应用走代理，其余直连；
/// - 2 黑名单：选中应用不走代理，其余走代理。
/// 两份列表各存各的 key（`per_app_proxy_include_list` /
/// `per_app_proxy_exclude_list`），切模式不丢另一份列表。
/// [mode] 是选择器当前选中的模式：关着时保留上次选中的模式
/// （重开默认白名单），`enabled` 只表示开/关；`selected` 永远是
/// [mode] 对应那份列表。存取走 [CsSettingsStorage]（MMKV
/// `cs_settings` 实例）：TUN 建起来时就生效，改选择后须重启核心
/// （或等下次启动）才生效，页面里有“重启核心”操作。
class PerAppProxyState {
  const PerAppProxyState({
    required this.enabled,
    required this.mode,
    required this.selected,
  });

  /// 是否启用分应用代理（落盘 mode != 0）。
  final bool enabled;

  /// 选择器当前选中的模式：1 白名单，2 黑名单。
  final int mode;

  /// 选中的应用包名（如 `com.tencent.mm`），是 [mode] 对应那份列表。
  final Set<String> selected;

  PerAppProxyState copyWith({bool? enabled, int? mode, Set<String>? selected}) {
    return PerAppProxyState(
      enabled: enabled ?? this.enabled,
      mode: mode ?? this.mode,
      selected: selected ?? this.selected,
    );
  }
}

class PerAppProxyNotifier extends Notifier<PerAppProxyState> {
  @override
  PerAppProxyState build() {
    final storage = CsSettingsStorage.instance;
    final storedMode = storage.getPerAppProxyMode();
    // 关着时选择器默认白名单；已存的白名单列表照常读回，重开时恢复。
    // 黑名单列表存在另一把 key 下，切过去才读，不丢。
    final mode = storedMode == 2 ? 2 : 1;
    final selected = storage.getAppList(mode).toSet();
    return PerAppProxyState(
      enabled: storedMode != 0,
      mode: mode,
      selected: selected,
    );
  }

  /// 开关：开时必须已选至少一个应用（空表时原生等于全走代理，
  /// 开了也白开——白名单与黑名单同款逻辑）；关时只改模式，
  /// 两份列表都留着，下次重开恢复。
  /// 返回是否成功打开。
  bool setEnabled(bool value) {
    if (value && state.selected.isEmpty) return false;
    _persist(enabled: value);
    return true;
  }

  /// 切模式：读回目标模式那份列表（另一份不动，下次切回来还在）；
  /// 开着时立即落盘新模式，关着时只改选择器、不动落盘模式。
  void setMode(int mode) {
    assert(mode == 1 || mode == 2);
    if (mode == state.mode) return;
    final storage = CsSettingsStorage.instance;
    final selected = storage.getAppList(mode).toSet();
    if (state.enabled) {
      storage.setPerAppProxyMode(mode);
    }
    state = state.copyWith(mode: mode, selected: selected);
  }

  /// 勾选/取消一个应用，立即持久化。
  void togglePackage(String packageName) {
    final next = Set<String>.of(state.selected);
    if (next.contains(packageName)) {
      next.remove(packageName);
    } else {
      next.add(packageName);
    }
    _persist(selected: next);
  }

  void _persist({bool? enabled, Set<String>? selected}) {
    final next = state.copyWith(enabled: enabled, selected: selected);
    state = next;
    final storage = CsSettingsStorage.instance;
    // 列表写当前模式那把 key：setAppList(list, mode) 写列表的同时
    // 也会把模式写成 mode，所以写完再把落盘模式纠回“开着用当前
    // 模式、关着用 0”（0.1.14 同款两段写）；关着时勾选也不丢。
    storage.setAppList(next.selected.toList(), next.mode);
    storage.setPerAppProxyMode(next.enabled ? next.mode : 0);
  }
}

/// 当前分应用代理状态（设置页摘要与选择页共用这一个 provider）。
final perAppProxyProvider =
    NotifierProvider<PerAppProxyNotifier, PerAppProxyState>(
  PerAppProxyNotifier.new,
);
