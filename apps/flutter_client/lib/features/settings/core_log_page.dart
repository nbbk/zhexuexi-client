import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/app_tokens.dart';
import '../../core/core_provider.dart';
import '../../core/singbox_core.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/liquid_glass.dart';
import '../../l10n/l10n.dart';

/// 运行日志页的级别过滤（0.1.75）。
///
/// “警告”包含警告、错误、Fatal、Panic；“错误”只含 Error 及更严重。
enum CoreLogFilter {
  all('全部'),
  warning('警告'),
  error('错误');

  const CoreLogFilter(this._label);
  final String _label;

  /// 过滤档显示名（随界面语言）。
  String get label => tr(_label);

  bool accepts(CoreLogEntry entry) => switch (this) {
    CoreLogFilter.all => true,
    CoreLogFilter.warning => entry.isWarningOrAbove,
    CoreLogFilter.error => entry.isError,
  };
}

/// 客户端内运行日志页（0.1.75）。
///
/// 数据只复用 [CoreService] 已有的插件日志流与内存环形缓冲，不另起
/// 收集、不写盘。页面打开时先取缓冲快照，再订阅增量批次；暂停时
/// 新行先攒在待显示队列，继续时一次并入。清空只清本页显示，不清
/// 核心缓冲，诊断包仍能取到最近 50 行。
///
/// 日志可能含目标地址等连接信息：本页只在本机显示；复制也只复制
/// 当前筛选下可见行到本机剪贴板，不做分享外发。诊断包的结构化字段
/// 仍不含订阅链接、令牌与节点地址，但其最近 50 行核心日志与本页
/// 同源，用户复制后发给别人前应自行确认内容。
class CoreLogPage extends ConsumerStatefulWidget {
  const CoreLogPage({
    super.key,
    this.initialEntries,
    this.logStream,
    this.initialStatus,
    this.statusStream,
  });

  /// 测试/截图注入的初始行；为空时读 [CoreService.coreLogEntries]。
  final List<CoreLogEntry>? initialEntries;

  /// 测试/截图注入的增量流；为空时订阅 [CoreService.coreLogStream]。
  final Stream<List<CoreLogEntry>>? logStream;

  /// 测试/截图注入的初始核心状态；为空时读 [CoreService.status]。
  final CoreStatus? initialStatus;

  /// 测试/截图注入的状态流；为空时订阅 [CoreService.statusStream]。
  final Stream<CoreStatus>? statusStream;

  @override
  ConsumerState<CoreLogPage> createState() => _CoreLogPageState();
}

class _CoreLogPageState extends ConsumerState<CoreLogPage> {
  static const int _maxDisplayLines = 1000;

  final ScrollController _scrollController = ScrollController();
  final List<CoreLogEntry> _entries = [];
  final List<CoreLogEntry> _pending = [];
  StreamSubscription<List<CoreLogEntry>>? _logSub;
  StreamSubscription<CoreStatus>? _statusSub;

  late CoreStatus _status;
  CoreLogFilter _filter = CoreLogFilter.all;
  bool _paused = false;
  bool _followTail = true;
  int _clearedThroughSequence = -1;

  @override
  void initState() {
    super.initState();
    final core = ref.read(coreServiceProvider);
    _status = widget.initialStatus ?? core.status;
    final initial = widget.initialEntries ?? core.coreLogEntries;
    _entries.addAll(initial);
    _trim(_entries);
    _scrollController.addListener(_onScroll);
    _logSub = (widget.logStream ?? core.coreLogStream).listen(_onBatch);
    _statusSub = (widget.statusStream ?? core.statusStream).listen((status) {
      if (mounted) setState(() => _status = status);
    });
    _jumpToBottomAfterFrame();
  }

  @override
  void dispose() {
    _logSub?.cancel();
    _statusSub?.cancel();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  List<CoreLogEntry> get _visibleEntries => _entries
      .where(
        (entry) =>
            entry.sequence > _clearedThroughSequence &&
            _filter.accepts(entry),
      )
      .toList(growable: false);

  void _trim(List<CoreLogEntry> entries) {
    if (entries.length > _maxDisplayLines) {
      entries.removeRange(0, entries.length - _maxDisplayLines);
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    _followTail = position.maxScrollExtent - position.pixels <= 80;
  }

  void _onBatch(List<CoreLogEntry> batch) {
    if (!mounted || batch.isEmpty) return;
    if (_paused) {
      setState(() {
        _pending.addAll(batch);
        _trim(_pending);
      });
      return;
    }
    setState(() {
      _entries.addAll(batch);
      _trim(_entries);
    });
    if (_followTail) _jumpToBottomAfterFrame();
  }

  void _jumpToBottomAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      _followTail = true;
    });
  }

  void _togglePaused() {
    setState(() {
      _paused = !_paused;
      if (!_paused && _pending.isNotEmpty) {
        _entries.addAll(_pending);
        _pending.clear();
        _trim(_entries);
      }
    });
    if (!_paused) _jumpToBottomAfterFrame();
  }

  void _clearDisplay() {
    final lastSequence = _entries.isEmpty
        ? _clearedThroughSequence
        : _entries.last.sequence;
    setState(() {
      _clearedThroughSequence = lastSequence;
      _pending.removeWhere((entry) => entry.sequence <= lastSequence);
      _followTail = true;
    });
  }

  Future<void> _copyVisible() async {
    final visible = _visibleEntries;
    if (visible.isEmpty) {
      _showSnack(tr('当前没有可复制的日志'));
      return;
    }
    await Clipboard.setData(
      ClipboardData(text: visible.map((entry) => entry.formatted).join('\n')),
    );
    _showSnack(trf('已复制 {0} 行日志', [visible.length]));
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  String get _statusText => switch (_status) {
    CoreStatus.started => tr('核心运行中'),
    CoreStatus.starting => tr('核心正在连接'),
    CoreStatus.stopping => tr('核心正在断开'),
    CoreStatus.error => tr('核心连接失败'),
    CoreStatus.stopped => tr('核心未运行'),
  };

  String get _emptyText {
    if (_filter != CoreLogFilter.all) {
      return tr('当前筛选下暂无日志');
    }
    return switch (_status) {
      CoreStatus.started => tr('核心运行中，暂无日志'),
      CoreStatus.starting => tr('核心正在连接，日志稍后出现'),
      CoreStatus.stopping => tr('核心正在断开，暂无日志'),
      CoreStatus.error => tr('核心连接失败，暂无日志'),
      CoreStatus.stopped => tr('核心未运行，打开首页开关后这里会实时显示日志'),
    };
  }

  Color _entryColor(BuildContext context, CoreLogEntry entry) {
    final tokens = appThemeTokensOf(context);
    if (entry.isError) return Theme.of(context).colorScheme.error;
    if (entry.level == 3) return tokens.gold;
    return tokens.primaryText;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = appThemeTokensOf(context);
    final visible = _visibleEntries;
    return Scaffold(
      body: GlassBackground(
        child: CustomScrollView(
          slivers: [
            LiquidGlassSliverAppBar(
              title: Text(tr('运行日志')),
              actions: [
                IconButton(
                  tooltip: _paused ? tr('继续') : tr('暂停'),
                  onPressed: _togglePaused,
                  icon: AppIcon(
                    icon: _paused ? AppIcons.play : AppIcons.pause,
                  ),
                ),
                IconButton(
                  tooltip: tr('清空显示'),
                  onPressed: _clearDisplay,
                  icon: AppIcon(icon: AppIcons.trash),
                ),
                IconButton(
                  tooltip: tr('复制全部'),
                  onPressed: _copyVisible,
                  icon: AppIcon(icon: AppIcons.copy),
                ),
              ],
              bottom: PreferredSize(
                preferredSize: Size.fromHeight(92),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppTokens.spacingMd,
                    0,
                    AppTokens.spacingMd,
                    AppTokens.spacingSm,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LiquidGlassSegmented<CoreLogFilter>(
                        segments: [
                          for (final filter in CoreLogFilter.values)
                            (value: filter, label: filter.label),
                        ],
                        selected: _filter,
                        onChanged: (filter) {
                          setState(() => _filter = filter);
                          _jumpToBottomAfterFrame();
                        },
                      ),
                      SizedBox(height: AppTokens.spacingXs),
                      Text(
                        _paused
                            ? trf('{0} · 已暂停{1}', [_statusText, _pending.isEmpty ? '' : trf(' · {0} 条新日志', [_pending.length])])
                            : trf('{0} · 显示 {1} 行', [_statusText, visible.length]),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: tokens.secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.all(AppTokens.spacingMd),
              sliver: SliverToBoxAdapter(
                child: GlassCard(
                  flat: true,
                  padding: EdgeInsets.symmetric(
                    horizontal: AppTokens.spacingMd,
                    vertical: AppTokens.spacingSm,
                  ),
                  child: SizedBox(
                    height: MediaQuery.sizeOf(context).height * 0.62,
                    child: visible.isEmpty
                        ? Center(
                            child: Padding(
                              padding: EdgeInsets.all(
                                AppTokens.spacingMd,
                              ),
                              child: Text(
                                _emptyText,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: tokens.secondaryText),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            padding: EdgeInsets.symmetric(vertical: 4),
                            itemCount: visible.length,
                            itemBuilder: (context, index) {
                              final entry = visible[index];
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 2,
                                ),
                                child: Text(
                                  entry.formatted,
                                  style: TextStyle(
                                    color: _entryColor(context, entry),
                                    fontFamily: 'monospace',
                                    fontSize: 11.5,
                                    height: 1.35,
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
