import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';

import 'clash_api_client.dart';
import 'config_validator.dart';
import 'custom_rule.dart';
import 'egress_ip_version.dart';
import 'egress_preference.dart';
import 'geoip_database.dart';
import 'hop_ports.dart';
import 'ipv6_support.dart';
import 'measurement_core_tracker.dart';
import 'node_ipv6_egress.dart';
import 'node_model.dart';
import 'routing_mode.dart';
import 'singbox_config.dart';
import 'windows_port_owner.dart';
import '../l10n/l10n.dart';

/// 核心状态（界面只认这个枚举，不直接认插件的 [ProxyState]）。
enum CoreStatus { stopped, starting, started, stopping, error }

/// 剥掉 ANSI 颜色/控制转义序列（0.1.78）：核心日志带颜色码
/// （ESC[31m、ESC[38;5;84m 等），日志页显示与复制、诊断包
/// 里都是乱码。入缓冲前剥干净，下游全干净。
final _ansiEscapePattern = RegExp(
  r'\x1B(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])',
);

String stripAnsiEscapes(String text) => text.replaceAll(_ansiEscapePattern, '');

/// 一行核心日志（0.1.75 运行日志页）。
///
/// 插件 `ClientLog` 只有 level/message；Dart 侧收到时补本机时间与
/// 单调序号。序号让日志页在暂停、清空显示后仍能分清新旧行，也避免
/// 同一毫秒多行时 key 撞车。level 沿用 sing-box/libbox 口径：
/// 0 Panic、1 Fatal、2 Error、3 Warn、4 Info、5 Debug、6 Trace。
class CoreLogEntry {
  const CoreLogEntry({
    required this.sequence,
    required this.level,
    required this.message,
    required this.at,
  });

  final int sequence;
  final int level;
  final String message;
  final DateTime at;

  String get levelName => switch (level) {
    0 => 'Panic',
    1 => 'Fatal',
    2 => 'Error',
    3 => 'Warn',
    4 => 'Info',
    5 => 'Debug',
    6 => 'Trace',
    _ => 'L$level',
  };

  bool get isError => level <= 2;
  bool get isWarningOrAbove => level <= 3;

  /// 诊断包与复制共用的一行文本。诊断包仍只取最近 50 行，见
  /// [CoreService.coreLogTail]；日志页复制的是当前可见行。
  String get formatted {
    String two(int value) => value.toString().padLeft(2, '0');
    final time = '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
    return '$time [$levelName] $message';
  }
}

/// 一次启动探活的结果（独立于 [CoreStatus]，见 [CoreService]）。
///
/// 2026-11-26 二轮修复（方案 A）：拨测失败不再翻 [CoreStatus.error]——
/// 核心明明在跑，翻 error 会闩锁首页（_syncTraffic/_syncDurationTimer
/// 按 started 跑，error 一闩锁速率与计时全停），还让节点页误判成
/// “开关关着”静默切回直连探测。探活失败只写这里：首页保持“运行中”，
/// 另起一行写拨测失败；节点页据此决定测速口径。
class ProbeState {
  const ProbeState({required this.failed, this.error, this.at, this.hopStatus});

  /// 没探活过、或最近一次探活通过时为 false。
  final bool failed;

  /// 失败原因（人话，界面直接显示）；通过时为 null。
  final String? error;

  /// 最近一次探活完成的时间；没探活过时为 null。
  final DateTime? at;

  /// 正在换端口重试时的提示（0.1.42，②）：如“主端口 443 不通，
  /// 正在尝试跳跃端口 21234（第 1 次）…”；不在换端口时为 null。
  /// 换端口期间 `failed` 仍为 false（还没定论），首页副标题显示
  /// 这行而不是“已连接时长”，让用户知道正在重试（重建会闪断
  /// 1-2 秒，不吱声用户会以为断网了）。
  final String? hopStatus;
}

/// 应用一次配置的结果。
class ConfigApplyResult {
  const ConfigApplyResult({
    required this.ok,
    this.errors = const [],
    this.skipped = const [],
    this.nodeCount = 0,
  });

  /// 是否成功写入并（已运行时）重载。
  final bool ok;

  /// 校验失败时的原因（诊断与日志用，不直接展示给用户）。
  final List<String> errors;

  /// 生成时跳过的节点（`名字：原因`），界面可提示。
  final List<String> skipped;

  /// 成功写入的节点出站数。
  final int nodeCount;
}

/// sing-box 核心的封装（切片 2：配置生成＋接线完成）。
///
/// 插件接线方式（已核对 flutter_sing_box 3.1.0 源码，见
/// docs/api/plugin-decision.md“阶段 1 接线结论”）：
/// - 配置体写插件的 `using_config.json`（`ProfileStorage.getUsingConfig()`），
///   原子写（临时文件＋改名），Android 与 Windows 的原生侧都从这里读配置；
/// - Android 启动要求 MMKV 里有一个已选档案（否则报 EmptyConfiguration），
///   首次启动时建一个名为“哲学系”的本地档案（只写元数据，不动配置体）；
/// - 插件没有“设置配置”的 API：已运行时换配置调 `serviceReload()`，
///   未运行时调 `startVpn()`；`serviceReload()` 在插件里实现为重启
///   （停＋起），换配置会有短暂断开，不是无缝热重载——校验失败时不写文件、
///   不调重载，旧配置继续跑（这就是本片的保证）；
/// - 校验分两层：插件内置的官方 JSON Schema（纯离线）＋结构检查
///   （legacy 写法、tag 重复、default_domain_resolver 缺失等）。
/// 探测模式重建的结果（0.1.50）：调用方据此决定批能不能开始。
enum ProbeRebuildResult {
  /// 不用重建（已是探测模式，或核心没在跑）。
  notNeeded,

  /// 已重建，且延迟接口已就绪——可以开始测速。
  ready,

  /// 重建后延迟接口在预算内没回来——调用方须立刻恢复正常配置、
  /// 整批按失败标原因，不许发 delay 调用。
  apiNotBack,
}

class CoreService {
  CoreService({
    FlutterSingBox? plugin,
    ConfigValidator? validator,
    Future<String> Function()? usingConfigPath,
    Future<void> Function(String configPath)? ensureSelectedProfile,
    ClashApiClient? clashApiClient,
    // 启动拨测的容错参数（默认即线上值；测试可传 0 缩短等待）：
    // - probeTimeout 10 秒：冷 VLESS/REALITY 首次握手（手机→中转→落地
    //   多段 RTT）＋落地解析测速域名＋到 Google 的 TLS＋GET 串行完成，
    //   5 秒预算一次丢包重传或落地 DNS 一慢就越线；sing-box 按 16 位
    //   解析超时毫秒数，10000 合法；
    // - probeWarmup 2 秒：取到 /traffic 帧后先预热再拨，给核心与出站
    //   冷握手留时间；
    // - probeRetryDelay 2 秒：拨测失败后隔这么久重试一次，仍失败才翻
    //   error；重试期间保持 started，不闪 error。
    // - realTrafficProbe（0.1.3 D 路修复 2）：delay 通过后的真实
    //   流量复核（经本地 mixed 入站的 HTTPS GET）；默认走真实现，
    //   测试可注入 fake（测试环境没有真 mixed 入站）。
    this.probeTimeout = const Duration(seconds: 10),
    this.probeWarmup = const Duration(seconds: 2),
    this.probeRetryDelay = const Duration(seconds: 2),
    // 延迟接口就绪门预算（0.1.51）：重建后等延迟接口真正能用，
    // 默认 15 秒；测试可传短预算，不用真等 15 秒。见
    // [_waitForDelayApi]：/version 通不代表延迟接口能用。
    this.delayGateTimeout = const Duration(seconds: 15),
    // 就绪门第一段“等旧进程走开”的上限（0.1.51）：重启是异步的，
    // 旧进程可能还在占着 9090 应答；3 秒内没见它掉线，就当重启
    // 已经做完（重建闪断本来就只有 1–2 秒）；测试可传短预算。
    this.delayGateSettleCap = const Duration(seconds: 3),
    Future<bool> Function()? realTrafficProbe,
    // 0.1.9 采样时序（见 [_startSampling] 的注释）：默认每 20 秒
    // 采一次、环形缓冲只留最近 90 条（≈30 分钟），测试可传短间隔。
    this.sampleInterval = const Duration(seconds: 20),
    this.sampleMaxEntries = 90,
    // 核心日志环形缓冲：内存里只留最近 1000 行，不写盘。运行日志页
    // 用全量缓冲；诊断包仍只取最近 50 行，避免报告被日志淹没。
    this.coreLogMaxLines = 1000,
    this.operationTimeout = const Duration(seconds: 30),
    // 端口归属诊断（0.1.31：bind 失败时查谁占了端口；测试可注入 fake）。
    WindowsPortOwner? portOwner,
    // 规则模式 geoip 规则集（0.1.36）：默认走真实现（资产拷到应用支持目录）；
    // 测试可注入 fake（不碰 rootBundle 与 path_provider）。
    GeoipDatabase? geoipDatabase,
    // 端口跳跃落盘（0.1.42，②）：默认走真实现（SharedPreferences）；
    // 测试可注入 fake（内存 map，不碰平台通道）。
    HopPortStore? hopPortStore,
    // 逐节点出口 v6 探测结果落盘（0.1.46，P1-4）：默认走真实现
    // （SharedPreferences）；测试可注入 fake（内存 map）。
    NodeIPv6EgressStore? ipv6EgressStore,
  }) : _plugin = plugin ?? FlutterSingBox(),
       _validator = validator ?? SingBoxSchemaConfigValidator(),
       _portOwner = portOwner ?? WindowsPortOwner(),
       _geoipDatabase = geoipDatabase ?? GeoipDatabase(),
       _hopPortStore = hopPortStore ?? HopPortStore(),
       _ipv6EgressStore = ipv6EgressStore ?? NodeIPv6EgressStore(),
       _usingConfigPath = usingConfigPath ?? _defaultUsingConfigPath,
       _ensureSelectedProfile =
           ensureSelectedProfile ?? _defaultEnsureSelectedProfile,
       _clashApi = clashApiClient ?? ClashApiClient(),
       // ignore: prefer_initializing_formals
       _realTrafficProbe = realTrafficProbe;

  final FlutterSingBox _plugin;
  final ConfigValidator _validator;
  final Future<String> Function() _usingConfigPath;
  final Future<void> Function(String configPath) _ensureSelectedProfile;

  /// 规则模式 geoip 规则集（0.1.36，见 [GeoipDatabase]）。
  final GeoipDatabase _geoipDatabase;

  /// 诊断导出等处复用同一个库实例（0.1.35）：与 applyNodes 里 ensure()
  /// 的是同一个对象，快照里的路径与线上配置一致；测试里拿到的是注入
  /// 的 fake，不碰 path_provider 与真实文件 IO。
  GeoipDatabase get geoipDatabase => _geoipDatabase;

  /// 端口归属诊断（0.1.31：启动 bind 失败时查谁占了端口）。
  final WindowsPortOwner _portOwner;

  /// 本轮启动里 bind 回收重试已用过一次（只自动重试一次，
  /// 避免回收失败时反复重试死循环；每轮显式 start() 时清掉）。
  bool _bindRetryUsed = false;

  /// 端口跳跃落盘（0.1.42，②）：当前选中端口按节点去重键存。
  final HopPortStore _hopPortStore;

  /// 逐节点出口 v6 探测结果落盘（0.1.46，P1-4）：探测状态按节点
  /// 去重键存，配置生成时读出来决定 DNS 策略与 v6 拒绝规则。
  final NodeIPv6EgressStore _ipv6EgressStore;

  /// 本轮启动已用的跳跃重试次数（0.1.42，②）：上限
  /// [maxHopAttempts]，每轮显式 start() 时清零；诊断里的自动
  /// 重试（isRetry）不重置（与 _bindRetryUsed 同款规矩）。
  int _hopAttemptsThisStart = 0;

  /// 本轮启动已试过的跳跃端口（0.1.42，②）：挑新端口时排除，
  /// 避免重复试同一个；最终失败文案里报“已尝试 N 个端口”用
  /// （N = 1 个主端口＋这里的个数）。
  final Set<int> _triedHopPorts = {};

  /// 最近一次成功写入的配置对应的节点列表与 apply 参数（0.1.42，
  /// ②）：跳跃重试时按同一套参数重建配置（只换生效端口），不用
  /// 界面再传一遍。applyNodes 成功写入后才更新，校验失败时不动
  /// （旧配置继续跑，重试也没有意义）。
  List<Node>? _lastAppliedNodes;
  RoutingMode _lastApplyMode = RoutingMode.rule;
  String? _lastSelectedNodeName;
  String? _lastSelectedSubscriptionId;
  String? _lastSelectedNodeKey;
  String? _lastSelectedTag;
  String? get lastSelectedTag => _lastSelectedTag;

  /// 记录运行时已确认的选中节点（0.1.102）：切节点只改 selector
  /// 与磁盘 default、不重建配置时同步这里，避免 Android 启动
  /// 对齐把选择改回上次 apply 的旧节点。
  void noteRuntimeSelection({
    required String name,
    String? subscriptionId,
    String? nodeKey,
    required String tag,
  }) {
    _lastSelectedNodeName = name;
    _lastSelectedSubscriptionId = subscriptionId;
    _lastSelectedNodeKey = nodeKey;
    _lastSelectedTag = tag;
  }
  // 上次 apply 时自动选择模式是否开着（0.1.45）：端口跳跃重试按
  // 同一套参数重建配置时要带上，不然 DNS 策略会被悄悄改回默认。
  bool _lastAutoSelect = false;
  // 上次 apply 时的出口优先（0.1.46，P2-5；0.1.47 默认档改成
  // “跟随节点”）：与 _lastAutoSelect 同款规矩，重建时带上，不然
  // DNS 策略会被悄悄改回默认。
  EgressPreference _lastEgressPreference = EgressPreference.followNode;
  // 上次 apply 时选中节点的出口 v6 探测状态（0.1.46，P1-4）：
  // 测速后探测结果变了就靠它认出来、触发重建（见
  // [rebuildIfSelectedEgressChanged]）。null 表示上次 apply 时
  // 没选中节点或没测过。
  NodeIPv6Egress? _lastSelectedNodeEgress;

  /// 上次 apply 时选中节点的出口 v6 探测状态（见
  /// [_lastSelectedNodeEgress]）；测速入口用它判断探测结果变了
  /// 没有，变了才重建配置。
  NodeIPv6Egress? get lastSelectedNodeEgress => _lastSelectedNodeEgress;

  /// 上次 apply 时的选中节点名（0.1.50：批尾恢复校验用）。
  String? get lastSelectedNodeName => _lastSelectedNodeName;
  List<CustomRule> _lastCustomRules = const [];
  Map<String, NodeIPv6Egress> _lastNodeIPv6Egress = const {};
  bool _lastHostHasGlobalIPv6 = true;
  Map<String, int> _lastHopPortOverrides = const {};
  bool _lastTunEnabled = false;
  bool _lastLanProxy = false;
  int _lastLanProxyPort = SingboxConfigBuilder.mixedPort;
  String? _lastLanProxyUsername;
  String? _lastLanProxyPassword;

  /// 启动后校验用的 Clash API 客户端（可注入 fake 做测试）。
  final ClashApiClient _clashApi;

  /// 启动拨测的超时预算（默认 10 秒，见构造函数注释）。
  final Duration probeTimeout;

  /// 取到 /traffic 帧后、拨测前的预热等待（默认 2 秒）。
  final Duration probeWarmup;

  /// 拨测失败后、重试前的等待（默认 2 秒）。
  final Duration probeRetryDelay;

  /// 延迟接口就绪门预算（0.1.51，见构造函数注释）。
  final Duration delayGateTimeout;

  /// 就绪门第一段“等旧进程走开”的上限（0.1.51，见构造函数注释）。
  final Duration delayGateSettleCap;

  /// delay 通过后的真实流量复核（可注入 fake 做测试；不注入时走
  /// [_probeRealTraffic] 的真实现）。
  final Future<bool> Function()? _realTrafficProbe;

  CoreStatus _status = CoreStatus.stopped;

  /// 插件状态事件序号（0.1.97）：每次状态投递自增，启停
  /// 等待靠它区分「本次操作的新事件」与操作前旧状态。
  int _statusEventSeq = 0;
  String? _lastError;

  /// 核心操作串行队列（0.1.96）：start/stop/reload/apply/
  /// 看门狗/托盘联动全部经此排队，插件异步状态事件未落地前
  /// 下一项不进，避免 stop 未完成就 start、TUN 重建与手动
  /// 启停交错时 helper 报 `singbox is running`。
  Future<void>? _operationQueue;

  /// 显式启停代次：看门狗延迟重启带上调度时代次，用户期间
  /// 手动启停后旧看门狗任务自动作废，不把已关的代理拉起。
  int _operationGeneration = 0;
  int get operationGeneration => _operationGeneration;

  /// 最近一次真正 started 时的配置；与当前配置一致时重复
  /// start 直接成功，不再调插件 startVpn 撞 is running。
  String? _runningConfigJson;

  Future<T> _enqueueOperation<T>(Future<T> Function() operation) async {
    final previous = _operationQueue;
    final done = Completer<void>();
    _operationQueue = done.future;
    if (previous != null) await previous;
    try {
      return await operation();
    } finally {
      done.complete();
    }
  }

  /// init() 是否失败及其原因（0.1.19）：插件初始化失败（如 Windows
  /// 上资产里没有 sing-box.exe / helper，复制失败）时记下来，
  /// start() 直接抛给界面，不让按钮静默、也不让 start() 报毫不相干的
  /// “没有可用配置”。init() 成功时为 null。
  String? _initError;

  /// 最近一次插件初始化失败的原因；成功时为 null。
  String? get initError => _initError;

  /// 启动探活位（2026-11-26 二轮修复）：只反映出站拨测，不改
  /// [_status]。新一轮启动时清掉，停核心时也清掉。
  ProbeState _probe = const ProbeState(failed: false);

  /// 正在跑的启动校验（[_verifyControlApi]）——“重新拨测”与启动
  /// 校验撞上时不重开第二轮，等正在跑的那轮出结果。
  bool _verifying = false;

  /// 最后一份成功写入的配置 JSON（内存里的一份；重启后由 [init] 从磁盘读回）。
  String? _currentConfigJson;

  /// 最后一份配置里的节点出站数。
  int _appliedNodeCount = 0;

  /// 最后一份配置的写入时间。
  DateTime? _lastAppliedAt;

  final _statusController = StreamController<CoreStatus>.broadcast();
  StreamSubscription<ProxyState>? _pluginSubscription;

  /// 启动探活变化流（界面订阅它刷新“出站拨测失败”提示与重测按钮）。
  final _probeController = StreamController<ProbeState>.broadcast();

  /// 当前核心状态。
  CoreStatus get status => _status;

  /// 最近一次异常停止的原因；正常停止时为 null。
  String? get lastError => _lastError;

  /// 最近一次启动探活是否失败（核心在跑但出站不通时为 true）。
  bool get probeFailed => _probe.failed;

  /// 最近一次启动探活的失败原因（人话）；通过时为 null。
  String? get lastProbeError => _probe.error;

  /// 最近一次启动探活完成的时间；没探活过时为 null。
  DateTime? get lastProbeAt => _probe.at;

  /// 当前探活位。
  ProbeState get probeState => _probe;

  /// 探活位变化流（界面订阅它刷新拨测提示；状态流不动它）。
  Stream<ProbeState> get probeStream => _probeController.stream;

  /// 当前生效的配置 JSON（诊断与设置页“DNS 配置查看”用；没有时为 null）。
  String? get currentConfigJson => _currentConfigJson;

  /// 当前生效配置里的节点出站数。
  int get appliedNodeCount => _appliedNodeCount;

  /// 当前生效配置的写入时间。
  DateTime? get lastAppliedAt => _lastAppliedAt;

  /// 状态变化流（界面订阅它刷新大开关）。
  Stream<CoreStatus> get statusStream => _statusController.stream;

  /// 初始化插件，并把磁盘上最后一份配置读回内存（App 重启后 start 能用）。
  ///
  /// 前置条件：main() 已在 runApp 之前调过 `MMKV.initialize()`。
  /// [_usingConfigPath] 默认走 ProfileStorage（MMKV），未初始化时抛
  /// StateError（“forget initialize MMKV first?”）；这个错必须抛出去，
  /// 不能当成“磁盘上没有配置”吞掉——否则 start() 只会报一个毫不相干的
  /// “没有可用配置”，真正原因被掩盖（小米真机 2026-11-25 就是这么丢的）。
  /// 磁盘配置本身读不到（文件不存在/读失败）才不影响启动。
  ///
  /// 顺序（0.1.19）：先订阅状态流与日志流，再调 `_plugin.init()`——
  /// 0.1.18 的静默根因就是反过来的：init 抛错（Windows 上资产里没有
  /// sing-box.exe / helper，复制失败）时订阅还没建，失败原因无处可去；
  /// 点开关时 start() 只会报毫不相干的“没有可用配置”。先订阅、记下
  /// [_initError]，start() 再抛给界面。
  Future<void> init() async {
    // 0.1.9 核心日志尾巴：Dart 侧能取到核心日志——插件
    // `FlutterSingBox.logStream`（EventChannel `log_event`，原生侧
    // `SingBoxConnector.LogClient.appendLogs` 按批推，`ClientLog`
    // 含 level/message）。订阅包在 runZonedGuarded 里：平台通道
    // 未初始化/未接时，`EventChannel.receiveBroadcastStream` 的
    // listen 会在 zone 回调里抛错、逃出普通 try/catch（纯 test()
    // 里 ServicesBinding 未初始化时即如此），zone 兜底吞掉；
    // 订阅失败只记一行 debugPrint，诊断包里尾巴为空即表示
    // “没取到行”，不编造。
    runZonedGuarded(
      () {
        _logSubscription = _plugin.logStream.listen((batch) {
          if (batch.isEmpty) return;
          final now = DateTime.now();
          final entries = <CoreLogEntry>[];
          for (final log in batch) {
            final entry = CoreLogEntry(
              sequence: _nextCoreLogSequence++,
              level: log.level,
              message: stripAnsiEscapes(log.message),
              at: now,
            );
            entries.add(entry);
            _coreLogEntries.add(entry);
          }
          if (_coreLogEntries.length > coreLogMaxLines) {
            _coreLogEntries.removeRange(
              0,
              _coreLogEntries.length - coreLogMaxLines,
            );
          }
          if (!_coreLogController.isClosed) {
            _coreLogController.add(List.unmodifiable(entries));
          }
        }, onError: (_) {});
      },
      (Object e, StackTrace _) {
        debugPrint('[CoreService] 订阅核心日志流失败 $e');
      },
    );
    _pluginSubscription = _plugin.proxyStateStream.listen((state) {
      _statusEventSeq++;
      _status = switch (state) {
        ProxyStarted() => CoreStatus.started,
        ProxyStarting() => CoreStatus.starting,
        ProxyStopping() => CoreStatus.stopping,
        ProxyStopped(:final errMessage) =>
          errMessage == null ? CoreStatus.stopped : CoreStatus.error,
      };
      if (state is ProxyStopped) _lastError = state.errMessage;
      // bind 失败时诊断端口归属（0.1.31）：2080 被占时分清是自家旧
      // sing-box 残留（回收＋自动重试一次）还是别的程序（报进程名），
      // 别只甩一串英文。诊断是异步的，跑完改写 _lastError 再推一次
      // 状态、界面跟着刷新。
      if (state is ProxyStopped && state.errMessage != null) {
        final generation = _operationGeneration;
        unawaited(
          _enqueueOperation(
            () => _diagnoseBindFailure(state.errMessage!, generation),
          ),
        );
      }
      // 新一轮启动：上一轮的异常原因与探活失败都清掉（2026-11-26
      // 二轮修复：started 时清 _lastError，首页不再把上一轮的
      // “连接失败”带到新一轮；探活位也从头算，不沿用旧结论）。
      // 停核心时同样清探活位：停了就没有什么“出站拨测失败”可言。
      if (state is ProxyStarted) {
        _runningConfigJson = _currentConfigJson;
        _lastError = null;
        _setProbe(const ProbeState(failed: false));
        _startSampling();
      } else if (state is ProxyStopped) {
        _runningConfigJson = null;
        _setProbe(const ProbeState(failed: false));
        _stopSampling();
      }
      _statusController.add(_status);
      // Started 只说明 :remote 里的 commandServer 起来了，不等于代理
      // 真可用：mixed-only 配置（没有 tun 入站）时核心照样 Started、
      // 首页照样显示“运行中”，但没有任何流量进核心（假运行）。
      // 所以 Started 之后再探一次 Clash API，探不到就翻成 error，
      // 不要让“运行中”只由 AIDL 状态说了算。TUN 默认开启本身在
      // SettingsState（新装与从未改过开关的用户默认开），这里是
      // 启动后的第二道校验。
      if (state is ProxyStarted) unawaited(_verifyControlApi());
    });
    // 插件初始化放订阅之后（见本方法注释）：失败记下来再抛，
    // main() 的 _initCore 会吞掉这次抛错，但 [_initError] 留着，
    // start() 会把它抛给界面。
    try {
      await _plugin.init();
    } catch (e) {
      _initError = e.toString();
      _lastError = _initError;
      rethrow;
    }
    try {
      final path = await _usingConfigPath();
      final file = File(path);
      if (await file.exists()) {
        final content = await file.readAsString();
        if (content.trim().isNotEmpty) _currentConfigJson = content;
      }
    } on StateError {
      // MMKV 未初始化等致命错误：重新抛出，不吞。
      rethrow;
    } catch (_) {
      // 磁盘配置读不到不影响启动：start 时会因无配置而明确报错。
      _currentConfigJson = null;
    }
  }

  /// 用节点列表生成配置并应用。
  ///
  /// 顺序：生成 → 校验 → 写盘 →（已运行时）重载。校验失败时不写文件、
  /// 不调重载，旧配置继续跑，返回 [ConfigApplyResult.ok] = false 与原因。
  /// [mode] 只改 route 与 DNS 规则的解析路径（见
  /// [SingboxConfigBuilder.build]），默认规则模式。
  /// [selectedNodeName]（切片 4）：selector `Proxy` 的默认出站，
  /// 没给时按默认规则（第一个直连节点，没有时第一个）。
  /// [customRules]（切片 6）：已启用的自定义规则，插在内置规则前面。
  /// [tunEnabled]（切片 6）：为 true 时配置里加一条 tun 入站。
  /// [lanProxy]（0.1.14）：为 true 时 mixed 入站监听 0.0.0.0；
  /// [lanProxyPort] 是 mixed 入站的端口；[lanProxyUsername] /
  /// [lanProxyPassword] 非空时写鉴权 `users`（见
  /// [SingboxConfigBuilder.build]）。
  Future<ConfigApplyResult> applyNodes(
    List<Node> nodes, {
    RoutingMode mode = RoutingMode.rule,
    String? selectedNodeName,
    String? selectedSubscriptionId,
    String? selectedNodeKey,
    bool autoSelect = false,
    EgressPreference egressPreference = EgressPreference.followNode,
    Map<String, NodeIPv6Egress>? ipv6EgressOverride,
    List<CustomRule> customRules = const [],
    bool tunEnabled = false,
    bool lanProxy = false,
    int lanProxyPort = SingboxConfigBuilder.mixedPort,
    String? lanProxyUsername,
    String? lanProxyPassword,
  }) => _enqueueOperation(
    () => _applyNodesLocked(
      nodes,
      mode: mode,
      selectedNodeName: selectedNodeName,
      selectedSubscriptionId: selectedSubscriptionId,
      selectedNodeKey: selectedNodeKey,
      autoSelect: autoSelect,
      egressPreference: egressPreference,
      ipv6EgressOverride: ipv6EgressOverride,
      customRules: customRules,
      tunEnabled: tunEnabled,
      lanProxy: lanProxy,
      lanProxyPort: lanProxyPort,
      lanProxyUsername: lanProxyUsername,
      lanProxyPassword: lanProxyPassword,
    ),
  );

  Future<ConfigApplyResult> _applyNodesLocked(
    List<Node> nodes, {
    RoutingMode mode = RoutingMode.rule,
    String? selectedNodeName,
    String? selectedSubscriptionId,
    String? selectedNodeKey,
    // 自动选择模式（0.1.45）：只说明本次选择来自自动选择；DNS 策略
    // 不由它定，只跟选中的节点走（follow-up：自动选择选中节点后
    // 策略同样跟节点族走，见 [SingboxConfigBuilder]）。
    bool autoSelect = false,
    // 出口优先（0.1.46，P2-5；0.1.47 默认档改成“跟随节点”）：设置页
    // 四档开关，默认 `跟随节点`。调用点从 [SettingsNotifier] 读当前
    // 值传进来（见 config_rebuild 与各设置入口）；不传时按默认走，
    // 不静默回旧的 prefer_ipv6。
    EgressPreference egressPreference = EgressPreference.followNode,
    // 逐节点出口 v6 探测结果覆盖（0.1.47，探测模式重建）：只在
    // [rebuildConfigForProbe] 里传——测速批开始时当前策略是
    // `ipv4_only`（因为选中节点被标成无 v6，或 0.1.60 起档位 auto
    // 且还没测过），AAAA 本来就是空答，探测测了也是假阴性。覆盖后
    // 把选中节点当成 unknown（无 v6 标记时）或有 v6（auto 未测时，
    // 不然决策还是 ipv4_only），让本轮探测能发出 AAAA；批尾
    // [_rebuildIfSelectedEgressChanged] 会把配置恢复回来（覆盖重建
    // 记下的“上次状态”是 unknown／有 v6，与落盘的真实状态不一致
    // 时必然触发重建；auto 量出有 v6 时覆写值与实测一致、不重建，
    // 探测模式的配置本身就是正确的）。平时不传，读落盘。
    Map<String, NodeIPv6Egress>? ipv6EgressOverride,
    List<CustomRule> customRules = const [],
    bool tunEnabled = false,
    bool lanProxy = false,
    int lanProxyPort = SingboxConfigBuilder.mixedPort,
    String? lanProxyUsername,
    String? lanProxyPassword,
  }) async {
    // macOS TUN（0.1.89）：调用点传的是有效 TUN 值（macOS
    // 读独立偏好 macosTun、默认关，见 settings_notifier 的
    // effectiveTunEnabled），这里不再压 false；配置走
    // macOS 变体（utun 自动命名＋DNS hijack），核心由特权
    // 助手以 root 拉起（见 flutter_sing_box_macos）。
    // 规则模式有节点时先确保 geoip 与 geosite 规则集落盘（0.1.36
    // geoip、0.1.37 geosite）：任一库拷不出来就 loud 失败——返回
    // ok:false（不写文件、不重载，旧配置继续跑，界面显示原因），绝不
    // 拿缺库的降级配置去跑（那会让中国域名／IP 多走代理还不吱声，更
    // 不能静默回 direct）。没节点时不确保（用不上库）；全局／直连模式
    // 也不确保（全局 final=Proxy 已兜底一切，直连不分流，库坏了也能
    // 切过去）。两个库各自独立确保：geoip 拷出来了、geosite 失败时
    // 仍整体失败（不拿半套配置去跑）。
    String? geoipDbPath;
    String? geositeDbPath;
    if (mode == RoutingMode.rule && nodes.isNotEmpty) {
      try {
        geoipDbPath = await _geoipDatabase.ensure();
      } catch (e) {
        return ConfigApplyResult(
          ok: false,
          errors: [
            trf('规则库 geoip-cn.srs 未就绪：{0}；规则模式无法分流，已保留旧配置', [e]),
          ],
        );
      }
      try {
        geositeDbPath = await _geoipDatabase.ensureGeosite();
      } catch (e) {
        return ConfigApplyResult(
          ok: false,
          errors: [
            trf('规则库 geosite-cn.srs 未就绪：{0}；规则模式无法分流，已保留旧配置', [e]),
          ],
        );
      }
    }
    // 逐节点出口 v6 探测结果只读一次（0.1.46，P1-4）：生成配置与
    // 记“上次选中节点的探测状态”共用同一份快照，不读两遍。
    // 0.1.47：探测模式重建时传覆盖（见上），不读落盘。
    final ipv6Egress = ipv6EgressOverride ?? await _ipv6EgressMap();
    final hostHasGlobalIPv6 = await deviceHasGlobalIPv6();
    final hopPortOverrides = await _hopPortOverrides(nodes);
    final built = SingboxConfigBuilder.build(
      nodes,
      mode: mode,
      selectedNodeName: selectedNodeName,
      selectedSubscriptionId: selectedSubscriptionId,
      selectedNodeKey: selectedNodeKey,
      autoSelect: autoSelect,
      egressPreference: egressPreference,
      // 逐节点出口 v6 探测结果（0.1.46，P1-4）与本机全局 v6
      // （0.1.46，P1-3）：生成前现读现传，不靠调用点带——调用点
      // 不用知道这两份状态，applyNodes 自己是唯一读口。
      nodeIPv6Egress: ipv6Egress,
      hostHasGlobalIPv6: hostHasGlobalIPv6,
      customRules: customRules,
      geoipDbPath: geoipDbPath,
      geositeDbPath: geositeDbPath,
      tunEnabled: tunEnabled,
      macosTun: Platform.isMacOS && tunEnabled,
      androidTun: Platform.isAndroid && tunEnabled,
      lanProxy: lanProxy,
      lanProxyPort: lanProxyPort,
      lanProxyUsername: lanProxyUsername,
      lanProxyPassword: lanProxyPassword,
      // 端口跳跃生效端口（0.1.42，②）：落盘的当前选中端口按节点
      // 去重键取，生成时即用它，不用等拨测失败再换——运行时切节点
      // 走 Clash API 不重建配置，启动时就得把各节点的生效端口写对。
      hopPortOverrides: hopPortOverrides,
    );
    final errors = await _validator.validate(built.config);
    if (errors.isNotEmpty) {
      return ConfigApplyResult(
        ok: false,
        errors: errors,
        skipped: built.skipped,
      );
    }
    final json = built.toJsonString();
    final path = await _usingConfigPath();
    await _writeAtomically(path, json);
    _currentConfigJson = json;
    _appliedNodeCount = nodes.length - built.skipped.length;
    _lastAppliedAt = DateTime.now();
    // 成功写入才记下本轮 apply 参数（0.1.42，②）：跳跃重试时按
    // 同一套参数重建配置（只换生效端口），不用界面再传一遍。
    _lastAppliedNodes = nodes;
    _lastApplyMode = mode;
    _lastSelectedNodeName = selectedNodeName;
    _lastSelectedSubscriptionId = selectedSubscriptionId;
    _lastSelectedNodeKey = selectedNodeKey;
    _lastSelectedTag = built.selectedTag;
    _lastAutoSelect = autoSelect;
    _lastEgressPreference = egressPreference;
    // 记下这次生成时选中节点的探测状态（0.1.46，P1-4）：测速后
    // 探测结果变了就靠它认出来（见 [rebuildIfSelectedEgressChanged]）。
    // 用的是生成时同一份快照，不再读第二遍。
    _lastSelectedNodeEgress = selectedNodeName == null
        ? null
        : SingboxConfigBuilder.selectedNodeIPv6Egress(
            nodes,
            selectedNodeName,
            ipv6Egress,
            selectedSubscriptionId: selectedSubscriptionId,
            selectedNodeKey: selectedNodeKey,
          );
    _lastCustomRules = customRules;
    _lastNodeIPv6Egress = Map.unmodifiable(ipv6Egress);
    _lastHostHasGlobalIPv6 = hostHasGlobalIPv6;
    _lastHopPortOverrides = Map.unmodifiable(hopPortOverrides);
    _lastTunEnabled = tunEnabled;
    _lastLanProxy = lanProxy;
    _lastLanProxyPort = lanProxyPort;
    _lastLanProxyUsername = lanProxyUsername;
    _lastLanProxyPassword = lanProxyPassword;
    // 只在已运行时重载；停止状态下只写盘，等 start() 时再读。
    // 0.1.96：配置没变不重载；重载等终态，失败（含 helper
    // 报 is running）走停净再启自恢复，仍失败才报 apply 失败，
    // 调用方据此回滚 TUN/系统代理偏好，不留两张皮。
    if (_status == CoreStatus.starting || _status == CoreStatus.stopping) {
      await _waitForTerminalStatus();
    }
    if (_status == CoreStatus.started && _runningConfigJson != json) {
      final reloaded = await _reloadLocked();
      if (reloaded) await _alignAndroidSelector();
      if (!reloaded) {
        return ConfigApplyResult(
          ok: false,
          errors: [_lastError ?? tr('核心重载失败')],
          skipped: built.skipped,
          nodeCount: _appliedNodeCount,
        );
      }
    }
    return ConfigApplyResult(
      ok: true,
      skipped: built.skipped,
      nodeCount: _appliedNodeCount,
    );
  }

  /// 诊断包用的配置快照（0.1.102）：按最近一次成功 apply 的
  /// 完整输入重建，只返回 route、dns 与 TUN 入站段，不含出站、
  /// 节点地址、订阅令牌或局域网代理密码。尚未 apply 过时返回
  /// null，调用方再按当前界面状态生成预览快照。
  Future<String?> diagnosticConfigSnapshot() async {
    final nodes = _lastAppliedNodes;
    if (nodes == null) return null;
    String? geoipDbPath;
    String? geositeDbPath;
    try {
      geoipDbPath = await _geoipDatabase.existingPath();
    } catch (_) {
      geoipDbPath = null;
    }
    try {
      geositeDbPath = await _geoipDatabase.existingGeositePath();
    } catch (_) {
      geositeDbPath = null;
    }
    final built = SingboxConfigBuilder.build(
      nodes,
      mode: _lastApplyMode,
      selectedNodeName: _lastSelectedNodeName,
      selectedSubscriptionId: _lastSelectedSubscriptionId,
      selectedNodeKey: _lastSelectedNodeKey,
      autoSelect: _lastAutoSelect,
      egressPreference: _lastEgressPreference,
      nodeIPv6Egress: _lastNodeIPv6Egress,
      hostHasGlobalIPv6: _lastHostHasGlobalIPv6,
      customRules: _lastCustomRules,
      geoipDbPath: geoipDbPath,
      geositeDbPath: geositeDbPath,
      tunEnabled: _lastTunEnabled,
      macosTun: Platform.isMacOS && _lastTunEnabled,
      androidTun: Platform.isAndroid && _lastTunEnabled,
      lanProxy: _lastLanProxy,
      lanProxyPort: _lastLanProxyPort,
      hopPortOverrides: _lastHopPortOverrides,
    );
    final inbounds = built.config['inbounds'];
    Object? tunInbound;
    if (inbounds is List) {
      for (final inbound in inbounds) {
        if (inbound is Map && inbound['type'] == 'tun') {
          tunInbound = inbound;
          break;
        }
      }
    }
    return jsonEncode({
      'tun': tunInbound,
      'route': built.config['route'],
      'dns': built.config['dns'],
    });
  }

  /// 用上次 apply 的同一套参数、只换选中节点重建配置（0.1.45）。
  ///
  /// 供切节点时 DNS 策略要跟着换（v4↔v6）时调：Clash API 切
  /// selector 换不了写死在配置里的 DNS strategy。未 apply 过
  /// （本进程内还没生成过配置）时返回 false，调用方回落到只改
  /// 磁盘 selector default。重建会闪断 1-2 秒（serviceReload），
  /// 与 TUN/模式切换同一行为。
  Future<bool> rebuildWithSelection(
    String? selectedNodeName, {
    String? selectedSubscriptionId,
    String? selectedNodeKey,
    bool autoSelect = false,
  }) async {
    final nodes = _lastAppliedNodes;
    if (nodes == null) return false;
    final result = await applyNodes(
      nodes,
      mode: _lastApplyMode,
      selectedNodeName: selectedNodeName,
      selectedSubscriptionId:
          selectedSubscriptionId ?? _lastSelectedSubscriptionId,
      selectedNodeKey: selectedNodeKey ?? _lastSelectedNodeKey,
      autoSelect: autoSelect,
      egressPreference: _lastEgressPreference,
      customRules: _lastCustomRules,
      tunEnabled: _lastTunEnabled,
      lanProxy: _lastLanProxy,
      lanProxyPort: _lastLanProxyPort,
      lanProxyUsername: _lastLanProxyUsername,
      lanProxyPassword: _lastLanProxyPassword,
    );
    return result.ok;
  }

  /// 测速批开始前把配置临时重建成“探测模式”（0.1.47，P0）。
  ///
  /// 场景：选中节点上次被标成无 v6 出口，当前配置是 `ipv4_only`＋
  /// v6 拒绝规则，AAAA 本来就是空答——这时再探测 v6 测了也是假阴性
  /// （0.1.46 直接跳过探测，失败结论就永远翻不了身）。探测模式把
  /// 选中节点当成 unknown（其余节点照落盘），让本轮探测能发出
  /// AAAA、拿到真实结论；批尾 [_rebuildIfSelectedEgressChanged]
  /// 会把配置恢复回来——覆盖重建记下的“上次状态”是 unknown，与落
  /// 盘的真实状态不一致，必然触发重建（超时不写时也一样：内存里
  /// 仍是旧的 noIPv6，与 unknown 不一致，照样重建恢复）。
  ///
  /// 只在调用方确认“当前策略是 ipv4_only 且原因是选中节点的
  /// noIPv6 标记（不是出口优先‘关闭’），或选中节点档位是 auto 且
  /// 还没测过（0.1.60：未确认按只用 IPv4，同样是 ipv4_only），或
  /// 选中节点无档位且还没测过（0.1.61：fail-closed，同样是
  /// ipv4_only）”时调——“关闭”是用户显式关 v6，必须尊重，不探测；
  /// 档位 v4 同理（就是不要 v6，不探测）。没 apply 过、没选中节点、
  /// 选中节点在列表里找不到、或选中节点当前不是 noIPv6／（auto 且
  /// unknown）／（无档位且 unknown）时返回 [ProbeRebuildResult.notNeeded]；
  /// 重建成功且延迟接口就绪门通过后返回 [ProbeRebuildResult.ready]；
  /// 重建后接口在预算内没回来返回 [ProbeRebuildResult.apiNotBack]
  /// （调用方须立刻恢复正常配置、整批按失败处理，不许发 delay 调用）。
  Future<ProbeRebuildResult> rebuildConfigForProbe(
    String? selectedNodeName,
  ) async {
    if (selectedNodeName == null) return ProbeRebuildResult.notNeeded;
    final nodes = _lastAppliedNodes;
    if (nodes == null) return ProbeRebuildResult.notNeeded;
    Node? selected;
    for (final node in nodes) {
      if (_lastSelectedNodeKey != null &&
          (node.dedupKey == _lastSelectedNodeKey ||
              node.originDedupKey == _lastSelectedNodeKey) &&
          (_lastSelectedSubscriptionId == null ||
              node.subscriptionId == _lastSelectedSubscriptionId)) {
        selected = node;
        break;
      }
    }
    if (selected == null) {
      for (final node in nodes) {
        if (node.name == selectedNodeName &&
            (_lastSelectedSubscriptionId == null ||
                node.subscriptionId == _lastSelectedSubscriptionId)) {
          selected = node;
          break;
        }
      }
    }
    if (selected == null) return ProbeRebuildResult.notNeeded;
    final override = await _ipv6EgressMap();
    // 0.1.47 follow-up：只有选中节点当前被标成无 v6 才需要探测模式
    // （批开始策略是 ipv4_only 的原因就是它）。有 v6／未知时策略
    // 本来就不是“因为无 v6 才 ipv4_only”，重建是白白闪断一次。
    // 0.1.60 例外：选中节点档位是 auto 且还没测过（unknown）时，
    // 批开始策略同样是 ipv4_only（未确认按只用 IPv4，fail-closed），
    // 但把状态覆写回 unknown 改变不了决策——auto＋unknown 本来就
    // 是 ipv4_only，探测还是发不出 AAAA。探测模式改成把选中节点
    // 当成有 v6（prefer_ipv6），AAAA 才能发出去、探测才能量出真
    // 相；批尾按实测结论恢复（见 [_rebuildIfSelectedEgressChanged]：
    // 量出有 v6 时覆写值与实测一致、不重建——探测模式的配置本身就
    // 是正确的 prefer_ipv6；量出无 v6／说不清时重建回 ipv4_only）。
    // 0.1.61 例外：选中节点无档位且还没测过（unknown）时同理——
    // fail-closed 的策略也是 ipv4_only，探测模式同样把选中节点当
    // 成有 v6；档位是 v4 时不进这里（调用方 [_probeV6AllowedForBatch]
    // 已拦住：v4 档就是不要 v6，不探测）；有档位且不是 auto 时不进。
    final current = override[selected.dedupKey];
    if (current == NodeIPv6Egress.noIPv6) {
      override[selected.dedupKey] = NodeIPv6Egress.unknown;
    } else if (current == null || current == NodeIPv6Egress.unknown) {
      if (selected.egressIpVersion != EgressIpVersion.auto &&
          selected.egressIpVersion != null) {
        return ProbeRebuildResult.notNeeded;
      }
      override[selected.dedupKey] = NodeIPv6Egress.hasIPv6;
    } else {
      return ProbeRebuildResult.notNeeded;
    }
    final result = await applyNodes(
      nodes,
      mode: _lastApplyMode,
      selectedNodeName: selectedNodeName,
      selectedSubscriptionId: _lastSelectedSubscriptionId,
      selectedNodeKey: _lastSelectedNodeKey,
      autoSelect: _lastAutoSelect,
      egressPreference: _lastEgressPreference,
      customRules: _lastCustomRules,
      tunEnabled: _lastTunEnabled,
      lanProxy: _lastLanProxy,
      lanProxyPort: _lastLanProxyPort,
      lanProxyUsername: _lastLanProxyUsername,
      lanProxyPassword: _lastLanProxyPassword,
      ipv6EgressOverride: override,
    );
    if (!result.ok) return ProbeRebuildResult.notNeeded;
    // 核心没在跑时 apply 只写盘、没重启——没有接口要等，直接 ready
    //（Windows 测量核心路径下核心本身就是停着的，测速走独立测量核心
    // 的会话，等 9090 只会白白拖满预算再误判 apiNotBack）。
    if (_status != CoreStatus.started) return ProbeRebuildResult.ready;
    // 0.1.51：/version 通不代表延迟接口能用——重启是异步的，旧进程
    // 还在占着 9090 应答时 0.1.50 的轮询就返回 ready，批量 delay
    // 调用正好撞上新旧交接全被拒（0.1.50 真机 12 个“核心没有响应”
    // 的根因）。改成延迟接口就绪门：一次真实延迟拨测拿到确定性
    // 结果才算就绪（见 [_waitForDelayApi]）。
    return await _waitForDelayApi()
        ? ProbeRebuildResult.ready
        : ProbeRebuildResult.apiNotBack;
  }

  /// 重建后等延迟接口就绪（0.1.51）：一次真实延迟拨测拿到确定性
  /// 结果才算就绪，/version 通不算数。
  ///
  /// 0.1.50 的洞：serviceReload 是异步重启，旧进程还在占着 9090
  /// 应答 GET /version 时，轮询就返回 ready；批量 delay 调用随后
  /// 撞上旧进程退出、新进程还没接管，全被拒（真机 12 个“核心没有
  /// 响应”、且是直接出来的，不是慢慢超时）。所以分两段：
  /// - 第一段（等旧进程走开，上限 [delayGateSettleCap]）：轮询
  ///   /version，直到它掉线（旧进程走了）或上限到了（重启已经做完、
  ///   应答的就是新进程；重建闪断本来就只有 1–2 秒）；
  /// - 第二段：等 /version 通，再发一次真实延迟拨测（[probeTimeout]
  ///   10 秒，启动探活同款）：拿到延迟值算就绪；拿到超时／未找到／
  ///   失败这类非连接性失败也算就绪——服务器确实在服务延迟请求，
  ///   只是该出站拨不通；只有连不上／没回音（api* 三档）才继续等。
  /// 两段共用 [delayGateTimeout] 总预算；预算内始终打不开返回
  /// false，调用方恢复正常配置、整批按失败处理。
  Future<bool> _waitForDelayApi() async {
    final deadline = DateTime.now().add(delayGateTimeout);
    final tag = _delayGateTag();
    if (tag == null) return false;
    // 第一段：等旧进程走开。
    final settleDeadline = DateTime.now().add(delayGateSettleCap);
    while (DateTime.now().isBefore(settleDeadline) &&
        DateTime.now().isBefore(deadline)) {
      if (!await _clashApi.ping(timeout: const Duration(seconds: 2))) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    // 第二段：等接口通＋一次真实延迟拨测拿到确定性结果。
    while (DateTime.now().isBefore(deadline)) {
      if (await _clashApi.ping(timeout: const Duration(seconds: 2))) {
        final probe = await _clashApi.proxyDelayDetailed(
          tag,
          timeout: probeTimeout,
        );
        if (probe.failure != ProxyDelayFailure.apiUnreachable &&
            probe.failure != ProxyDelayFailure.apiTimeout &&
            probe.failure != ProxyDelayFailure.apiError) {
          return true;
        }
        debugPrint(
          '[CoreService] 延迟接口就绪门：拨测仍是连接性失败 '
          'failure=${probe.failure}，继续等',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  /// 就绪门拨测用的 tag：当前配置里 selector `Proxy` 的默认出站
  /// （见 [_egressProbeTag]）；拿不到时回落到选中节点的出站 tag。
  /// 都拿不到返回 null，调用方按接口没回来处理（不发 delay 调用）。
  String? _delayGateTag() {
    final probeTag = _egressProbeTag();
    if (probeTag != null) return probeTag;
    final nodes = _lastAppliedNodes;
    final name = _lastSelectedNodeName;
    if (nodes == null || name == null) return null;
    for (final node in nodes) {
      if (node.name == name) {
        return SingboxConfigBuilder.tagForNode(nodes, node);
      }
    }
    return null;
  }

  /// 选中节点的出口 v6 探测状态变了就重建配置（0.1.46，P1-4）。
  ///
  /// 测速入口在测速完成后调：[current] 是选中节点内存里最新的探测
  /// 状态，与上次 apply 时记下的 [_lastSelectedNodeEgress] 比，
  /// 不一样才重建（DNS 策略 / v6 拒绝规则要跟着换；闪断 1-2 秒，
  /// 与 v4↔v6 切节点同一行为）。没 apply 过、没选中节点、状态没变
  /// 时返回 false，不重建。重建失败同样返回 false，调用方不推翻
  /// 测速结果（下次重建配置时再按新状态写）。
  Future<bool> rebuildIfSelectedEgressChanged(
    String? selectedNodeName,
    NodeIPv6Egress current,
  ) async {
    if (selectedNodeName == null) return false;
    if (_lastAppliedNodes == null) return false;
    if (_lastSelectedNodeName != selectedNodeName) return false;
    if (_lastSelectedNodeEgress == current) return false;
    return rebuildWithSelection(selectedNodeName, autoSelect: _lastAutoSelect);
  }

  /// 生成配置用的逐节点出口 v6 探测表（0.1.46，P1-4）：去重键→状态。
  ///
  /// 只取落盘里有的、且仍在 24 小时内的结果（[NodeIPv6EgressStore
  /// .isFresh]）；过期的按 unknown 处理（配置生成不认旧结论，下次
  /// 测速再测）。存储读不到/读坏时返回空表（全部未知，按 0.1.45 的
  /// 逻辑走），不让存储故障影响启动。
  Future<Map<String, NodeIPv6Egress>> _ipv6EgressMap() async {
    final stored = await _ipv6EgressStore.readAll();
    if (stored.isEmpty) return {};
    final now = DateTime.now();
    return {
      for (final entry in stored.entries)
        if (NodeIPv6EgressStore.isFresh(entry.value, now))
          entry.key: entry.value.status,
    };
  }

  /// 生成配置用的跳跃生效端口表（0.1.42，②）：去重键→端口。
  ///
  /// 只取 HY2/TUIC 节点落盘的当前选中端口，且落盘端口必须落在节点
  /// 当前跳跃段内——管理员改了段、旧端口不在新段内时丢掉（回主端口），
  /// 不让脏数据进配置。存储读不到/读坏时返回空表（各节点走主端口），
  /// 不让存储故障影响启动。
  Future<Map<String, int>> _hopPortOverrides(List<Node> nodes) async {
    final stored = await _hopPortStore.readAll();
    if (stored.isEmpty) return {};
    final out = <String, int>{};
    for (final node in nodes) {
      if (node.protocol != NodeProtocol.hysteria2 &&
          node.protocol != NodeProtocol.tuic) {
        continue;
      }
      final range = node.hopRange;
      if (range == null) continue;
      final port = stored[node.dedupKey];
      if (port == null) continue;
      if (port < range.$1 || port > range.$2) continue;
      out[node.dedupKey] = port;
    }
    return out;
  }

  /// 只改已写入磁盘的配置里 selector `Proxy` 的默认出站（[tag] 是
  /// 配置里的出站 tag，见 [SingboxConfigBuilder.tagForNode]），
  /// 不校验、不重载、不动其它字段。
  ///
  /// 用途（切片 4）：节点页切换节点时，运行时选择走 Clash API
  /// 立即生效，下次启动用的默认选择要跟着落盘——不然重启后又回到
  /// 旧默认。直接改 JSON 的 `default` 字段比整份重新生成更安全：
  /// 不经过校验与重载，不会因为别的字段出问题把好端端的配置写坏；
  /// 改完仍是同一份已校验过的配置，只是换了个默认值。
  /// 没有已写入的配置、配置里没有 Proxy 组、或写盘失败时返回 false。
  Future<bool> updateSelectorDefault(String tag) async {
    final json = _currentConfigJson;
    if (json == null) return false;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) return false;
      final outbounds = decoded['outbounds'];
      if (outbounds is! List) return false;
      var found = false;
      for (final outbound in outbounds) {
        if (outbound is Map<String, dynamic> &&
            outbound['tag'] == 'Proxy' &&
            outbound['type'] == 'selector') {
          final members = outbound['outbounds'];
          if (members is List && !members.contains(tag)) return false;
          outbound['default'] = tag;
          found = true;
        }
      }
      if (!found) return false;
      final updated = jsonEncode(decoded);
      final path = await _usingConfigPath();
      await _writeAtomically(path, updated);
      _currentConfigJson = updated;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 写探活位并推流（controller 已关时只记值不推，避免 dispose 后
  /// 插件再推状态时抛错）。
  void _setProbe(ProbeState next) {
    _probe = next;
    if (!_probeController.isClosed) _probeController.add(next);
  }

  /// 启动后校验：Started 之后先去 Clash API 取一帧 `/traffic`
  /// （5 秒超时；空闲时核心也每秒推一帧 `{"up":0,"down":0}`，
  /// 真 sing-box 1.14.4 实测），预热 2 秒后对当前默认出站做一次
  /// 真实拨测，失败重试一次，仍失败才记探活失败。
  ///
  /// `/traffic` 只能证明控制接口在推帧——空闲时也是 0/0——不证明
  /// 代理能出网（2026-11-26：DNS 全死时 /traffic 照常推帧，首页
  /// 显示“运行中”，实际没网络、测速全红点）。所以取到帧后再调一次
  /// Clash API delay（与开着开关测速同一条路）。
  ///
  /// 拨测走当前默认出站，测速域名由出站（落地服务器）解析，不走
  /// 客户端本地 DNS：VLESS/VMess/Trojan/HY2/TUIC 类出站的 delay
  /// 根本不经过客户端 DNS（dns-direct/dns-proxy/final 只影响
  /// direct 出站、节点 server 地址是域名时的解析，以及 TUN 真实
  /// 流量）。所以拨测超时≠客户端 DNS 有问题，不要往 DNS 方向修。
  ///
  /// 2026-11-26 二轮修复（方案 A）：校验失败只写探活位、不翻
  /// [CoreStatus.error]——核心在跑，翻 error 会闩锁首页（速率与
  /// 计时都按 started 跑），还让节点页误判成“开关关着”静默切回
  /// 直连探测。首页保持“运行中”，另起探活失败提示＋“重新拨测”
  /// 按钮；[CoreStatus.error] 只留给插件原生 `ProxyStopped(err)`
  /// （核心真停了、真崩了）。没有已写入配置 / 没有 Proxy 组时
  /// （无节点启动）跳过拨测，只认 /traffic，不误报。
  Future<void> _verifyControlApi() async {
    if (_verifying) return;
    _verifying = true;
    try {
      await _verifyControlApiInner();
    } finally {
      _verifying = false;
    }
  }

  Future<void> _verifyControlApiInner() async {
    try {
      await _clashApi.trafficSample(timeout: const Duration(seconds: 5));
    } catch (_) {
      if (_status != CoreStatus.started) return;
      // 校验还没跑完就 dispose 了：controller 已关，不能再往里写事件。
      if (_statusController.isClosed) return;
      // 控制接口无响应：只记探活失败，不翻 error（见上）。
      _setProbe(
        ProbeState(
          failed: true,
          error: tr('核心已启动但控制接口无响应'),
          at: DateTime.now(),
        ),
      );
      return;
    }
    final probeTag = _egressProbeTag();
    if (probeTag == null) return;
    // 预热：给核心与出站冷握手留时间；等完再看一眼状态，用户可能
    // 已经点了关、或 service 已 dispose。
    await Future<void>.delayed(probeWarmup);
    if (_status != CoreStatus.started) return;
    if (_statusController.isClosed) return;
    var probe = await _probeOnce(probeTag);
    if (probe.delay != null) {
      // delay 通过 ≠ 真实流量通（0.1.3 D 路修复 2）：再经本地
      // mixed 入站复核一次 DNS＋路由＋出站整条路。
      await _probeRealTrafficAfterDelay();
      return;
    }
    // 失败重试一次（超时、503 快失败都可能是冷启动瞬态）；重试期间
    // 保持 started，不闪 error。
    await Future<void>.delayed(probeRetryDelay);
    if (_status != CoreStatus.started) return;
    if (_statusController.isClosed) return;
    probe = await _probeOnce(probeTag);
    if (probe.delay != null) {
      await _probeRealTrafficAfterDelay();
      return;
    }
    if (_status != CoreStatus.started) return;
    if (_statusController.isClosed) return;
    // 两次拨测都失败：当前默认出站若是带跳跃段的 HY2/TUIC，换段内
    // 随机端口重建配置再拨（0.1.42，②）；不是跳跃节点、或 3 次
    // 跳跃都试完仍不通时，才记探活失败。
    if (await _tryHopRetry(probeTag)) return;
    if (_status != CoreStatus.started) return;
    if (_statusController.isClosed) return;
    final tried = _triedHopPorts.length;
    _setProbe(
      ProbeState(
        failed: true,
        error: tried > 0
            ? trf('已尝试 {0} 个端口仍不通，请检查节点或稍后重试', [tried + 1])
            : trf('代理出站拨测失败：{0}', [_delayFailureText(probe.failure)]),
        at: DateTime.now(),
      ),
    );
  }

  /// 端口跳跃重试上限（0.1.42，②）：每轮启动最多换 3 次端口
  /// （主端口＋3 个跳跃端口＝最多试 4 个端口）。
  static const int maxHopAttempts = 3;

  /// 拨测失败后的端口跳跃重试（0.1.42，②）。
  ///
  /// 当前默认出站是带跳跃段的 HY2/TUIC 时：挑段内一个没试过的随机
  /// 端口，落盘，按同一套 apply 参数重建配置（serviceReload 会闪断
  /// 1-2 秒，重建前探活位先推一条换端口提示），再拨一次。通了返回
  /// true（探活位已由复核步骤写好，调用方不再动）；3 次都试完仍
  /// 不通、或当前出站不是跳跃节点时返回 false（调用方记探活失败）。
  ///
  /// 只接 delay 拨测失败这条路：真实流量复核失败（DNS/路由问题）
  /// 不触发换端口——换端口救不了 DNS。
  Future<bool> _tryHopRetry(String probeTag) async {
    final nodes = _lastAppliedNodes;
    if (nodes == null) return false;
    if (_hopAttemptsThisStart >= maxHopAttempts) return false;
    final target = _nodeForProbeTag(nodes, probeTag);
    if (target == null) return false;
    final range = target.hopRange;
    if (range == null) return false;
    while (_hopAttemptsThisStart < maxHopAttempts) {
      final stored = await _hopPortStore.readPort(target.dedupKey);
      final current = stored ?? target.port;
      final port = pickHopPort(range, exclude: {..._triedHopPorts, current});
      // 段内端口全试过（段极窄时才可能，如 443-444）→不再重试。
      if (port == null) return false;
      _hopAttemptsThisStart++;
      _triedHopPorts.add(port);
      // 提示里写正在失效的那个端口：首轮是主端口，之后几轮是上一个
      // 落盘的跳跃端口（重启后仍走落盘端口，主端口未必是当前端口）。
      final failing = stored ?? target.port;
      final failingText = stored == null
          ? trf('主端口 {0} 不通', [target.port])
          : trf('端口 {0} 不通', [failing]);
      _setProbe(
        ProbeState(
          failed: false,
          hopStatus: trf('{0}，正在尝试跳跃端口 {1}（第 {2} 次）…', [
            failingText,
            port,
            _hopAttemptsThisStart,
          ]),
          at: DateTime.now(),
        ),
      );
      await _hopPortStore.writePort(target.dedupKey, port);
      final result = await applyNodes(
        nodes,
        mode: _lastApplyMode,
        selectedNodeName: _lastSelectedNodeName,
        selectedSubscriptionId: _lastSelectedSubscriptionId,
        selectedNodeKey: _lastSelectedNodeKey,
        autoSelect: _lastAutoSelect,
        customRules: _lastCustomRules,
        tunEnabled: _lastTunEnabled,
        lanProxy: _lastLanProxy,
        lanProxyPort: _lastLanProxyPort,
        lanProxyUsername: _lastLanProxyUsername,
        lanProxyPassword: _lastLanProxyPassword,
      );
      if (!result.ok) return false;
      // 重建（serviceReload）后核心重启过，给冷握手留预热时间再拨；
      // 期间用户可能已点关、或 service 已 dispose，拨前再看一眼。
      await Future<void>.delayed(probeWarmup);
      if (_status != CoreStatus.started) return false;
      if (_statusController.isClosed) return false;
      final probe = await _probeOnce(probeTag);
      if (probe.delay != null) {
        await _probeRealTrafficAfterDelay();
        return true;
      }
    }
    return false;
  }

  /// 当前默认出站对应的节点（0.1.42，②；0.1.45 简化）。
  ///
  /// 拨测 tag 是配置里 selector `Proxy` 的 default；0.1.45 起
  /// selector 钉死入站，default 永远是某个入站自己的出站 tag，
  /// 第一轮直接命中。第二轮（组 tag 回落）已死：以前成组节点
  /// 的 default 是组名，组内找带跳跃段的 HY2/TUIC 成员；组撤掉
  /// 后 probeTag 不再可能是组名，删掉——顺带更准：以前选中的
  /// VLESS 节点也会莫名其妙触发 HY2 端口跳跃，现在不会了。
  Node? _nodeForProbeTag(List<Node> nodes, String probeTag) {
    for (final node in nodes) {
      if (SingboxConfigBuilder.tagForNode(nodes, node) == probeTag) {
        return node;
      }
    }
    return null;
  }

  /// 手动重新拨测（首页“重新拨测”按钮调）：只在核心在跑时跑，
  /// 与正在跑的启动校验撞上时等那轮出结果，不重开第二轮。
  /// 拨测通过会清探活失败，失败会刷新失败原因与时间。
  Future<void> retryProbe() async {
    if (_status != CoreStatus.started) return;
    await _verifyControlApi();
  }

  /// 一次启动拨测，并记一行日志（tag、结果、耗时毫秒），以后不用
  /// logcat 也能定位拨测是慢、是快失败、还是重试后才通。
  Future<ProxyDelayResult> _probeOnce(String tag) async {
    final stopwatch = Stopwatch()..start();
    final result = await _clashApi.proxyDelayDetailed(
      tag,
      timeout: probeTimeout,
    );
    stopwatch.stop();
    debugPrint(
      '[CoreService] 启动拨测 tag=$tag delay=${result.delay} '
      'failure=${result.failure} ${stopwatch.elapsedMilliseconds}ms',
    );
    return result;
  }

  /// delay 拨测通过后的真实流量复核（0.1.3 D 路修复 2）：经本地
  /// mixed 入站（127.0.0.1:2080）发一次 HTTPS GET，覆盖 DNS＋
  /// 路由＋出站整条路。0.1.2 的启动探活只拨 Clash API delay，直
  /// 拨出站，绕过 TUN、绕过路由规则、绕过客户端 DNS——所以 0.1.2
  /// “运行中”时真实流量可能早已死掉（DNS 全死时 /traffic 照常
  /// 推帧、delay 照常通）。失败只写探活位、不翻 CoreStatus.error
  ///（见 _verifyControlApiInner 的注释）。
  ///
  /// 注意：应用内任何探针都测不到 TUN 入口——App 自身流量因 UID
  /// 排除根本不走 TUN，mixed 入站只覆盖“核心收到流量后的路”
  /// （DNS＋路由＋出站）；TUN 入口本身只能看 Clash API
  /// /connections 的实时连接链（诊断包的“实时连接”行）。
  ///
  /// 通过时清掉上一轮的探活失败（“重新拨测”成功后首页的失败提示
  /// 要跟着消失，不留旧结论）。
  Future<void> _probeRealTrafficAfterDelay() async {
    if (_status != CoreStatus.started) return;
    if (_statusController.isClosed) return;
    final ok = await (_realTrafficProbe?.call() ?? _probeRealTraffic());
    if (ok) {
      _setProbe(ProbeState(failed: false, at: DateTime.now()));
    } else {
      _setProbe(
        ProbeState(
          failed: true,
          error: tr('真实流量不通：DNS 或路由可能有问题'),
          at: DateTime.now(),
        ),
      );
    }
  }

  /// 当前配置 mixed 入站端口（0.1.96）：探活必须走真实
  /// mixed 端口——端口被占用换过/用户改过时写死 2080 会
  /// 永远探不通、误报「真实流量不通」，而实际流量正常。
  int _mixedPortFromConfig() {
    final json = _currentConfigJson;
    if (json == null) return 2080;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) return 2080;
      final inbounds = decoded['inbounds'];
      if (inbounds is List) {
        for (final ib in inbounds) {
          if (ib is Map<String, dynamic> && ib['type'] == 'mixed') {
            final port = ib['listen_port'];
            if (port is int && port > 0) return port;
          }
        }
      }
    } catch (_) {}
    return 2080;
  }

  /// 经本地 mixed 入站的 HTTPS GET：收到任何 HTTP 响应即算通
  /// （状态码不限，204 只是约定）；多目标兜底＋各重试一次，
  /// 单目标被墙/超时不误报整条路不通。
  Future<bool> _probeRealTraffic() async {
    final port = _mixedPortFromConfig();
    const targets = [
      'https://www.gstatic.com/generate_204',
      'https://cp.cloudflare.com/generate_204',
    ];
    for (final target in targets) {
      for (var attempt = 0; attempt < 2; attempt++) {
        HttpClient? client;
        try {
          client = HttpClient();
          client.findProxy = (_) => 'PROXY 127.0.0.1:$port';
          client.connectionTimeout = const Duration(seconds: 8);
          final request = await client.getUrl(Uri.parse(target));
          final response = await request.close().timeout(
            const Duration(seconds: 8),
          );
          await response.drain<void>();
          debugPrint(
            '[CoreService] 真实流量拨测 port=$port target=$target '
            'status=${response.statusCode}',
          );
          return true;
        } catch (e) {
          debugPrint('[CoreService] 真实流量拨测失败 port=$port $target $e');
        } finally {
          client?.close(force: true);
        }
      }
    }
    return false;
  }

  /// 拨测用的出站 tag：当前配置里 selector `Proxy` 的默认出站，
  /// 是什么就拨什么。0.1.45 起默认出站就是钉死的入站自己的 tag，
  /// 拨它测的就是当前生效的路；以前默认出站可能是组 tag，拨组
  /// 返回的是组内当前选用（urltest 的 `now`）的延迟，旧写法拨
  /// `members.first` 反而不一定是组实际选用的入站。没有已写入
  /// 配置、没有 Proxy 组、或没有默认出站时返回 null（调用方跳过
  /// 拨测，不误报）。
  String? _egressProbeTag() {
    final json = _currentConfigJson;
    if (json == null) return null;
    try {
      final decoded = jsonDecode(json);
      if (decoded is! Map<String, dynamic>) return null;
      final outbounds = decoded['outbounds'];
      if (outbounds is! List) return null;
      for (final ob in outbounds) {
        if (ob is Map<String, dynamic> &&
            ob['tag'] == 'Proxy' &&
            ob['type'] == 'selector') {
          final tag = ob['default'] as String?;
          if (tag == null || tag.isEmpty) return null;
          return tag;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 采样间隔（默认 20 秒，见 [_startSampling]）。
  final Duration sampleInterval;

  /// 采样环形缓冲上限（默认 90 条 ≈ 30 分钟）。
  final int sampleMaxEntries;

  /// 核心日志环形缓冲上限（默认最近 1000 行）。
  final int coreLogMaxLines;

  /// 单次核心启停/重载等待插件终态的上限（0.1.96）。
  final Duration operationTimeout;

  /// 采样时序环形缓冲（内存，核心停即清空，不写盘）。
  final List<String> _timeline = [];

  /// 采样计时起点（自开开关起的相对秒数由此算）。
  DateTime? _sampleStartedAt;

  /// 疑似黑断时刻（代理路 DNS 探针从通过变失败的那一次采样）；
  /// 之前至少通过过一次才标，之后每次失败不再重复标。
  DateTime? _blackoutAt;

  /// 代理路 DNS 是否曾经通过过（黑断标记的前提）。
  bool _proxyDnsEverOk = false;

  /// 采样定时器（核心成功启动后起，核心停即停）。
  Timer? _sampleTimer;

  /// 本轮采样是否正在跑（上一轮没跑完时跳过本轮，不重叠、不排队）。
  bool _sampling = false;

  /// 核心日志环形缓冲（内存，不写盘；新一轮成功启动时清空上一轮）。
  final List<CoreLogEntry> _coreLogEntries = [];
  int _nextCoreLogSequence = 0;
  final _coreLogController = StreamController<List<CoreLogEntry>>.broadcast();

  /// 核心日志流的订阅（init 时建，dispose 时取消）。
  StreamSubscription<List<ClientLog>>? _logSubscription;

  /// 采样时序（格式化好的行；诊断包直接用）。
  List<String> get samplingTimeline => List.unmodifiable(_timeline);

  /// 疑似黑断时刻；没标过时为 null。
  DateTime? get blackoutAt => _blackoutAt;

  /// 核心日志全量缓冲快照（最近 [coreLogMaxLines] 行）。
  List<CoreLogEntry> get coreLogEntries => List.unmodifiable(_coreLogEntries);

  /// 核心日志增量流（每批只推新行，日志页增量追加，不全量重建）。
  Stream<List<CoreLogEntry>> get coreLogStream => _coreLogController.stream;

  /// 追加一行应用侧诊断日志（0.1.91）：与核心日志同进
  /// 环形缓冲＋增量流，日志页可见（托盘菜单点击、系统
  /// 代理/TUN 切换结果等）。level 4（Info）。调用方只
  /// 传无敏感信息的一行。
  void appendDiagnosticLog(String message) {
    final entry = CoreLogEntry(
      sequence: _nextCoreLogSequence++,
      level: 4,
      message: stripAnsiEscapes(message),
      at: DateTime.now(),
    );
    _coreLogEntries.add(entry);
    if (_coreLogEntries.length > coreLogMaxLines) {
      _coreLogEntries.removeRange(0, _coreLogEntries.length - coreLogMaxLines);
    }
    if (!_coreLogController.isClosed) {
      _coreLogController.add(List.unmodifiable([entry]));
    }
  }

  /// 诊断包用的核心日志尾巴：只取最近 50 行并格式化。
  List<String> get coreLogTail {
    final start = _coreLogEntries.length > 50 ? _coreLogEntries.length - 50 : 0;
    return List.unmodifiable(
      _coreLogEntries.skip(start).map((entry) => entry.formatted),
    );
  }

  /// 拨测失败原因的人话（界面直接显示这句）。
  ///
  /// 超时是重试都失败后的结论：写明已重试、节点响应慢或不通，并给
  /// 下一步（换节点或再点一次开关），不要只留一句“超时”。
  /// 503 类快失败与控制接口无响应保持原有区分。
  static String _delayFailureText(ProxyDelayFailure? failure) =>
      switch (failure) {
        ProxyDelayFailure.notFound => tr('节点不在运行配置里'),
        ProxyDelayFailure.timeout => tr('拨测超时（10 秒无响应，已重试一次）：节点响应慢或不通，建议换个节点或点「重新拨测」再试一次',
        ),
        ProxyDelayFailure.apiUnreachable => tr('控制接口无响应'),
        // 0.1.51：接口接了请求但没回音／回了怪东西，各给一句自己的原因。
        ProxyDelayFailure.apiTimeout => tr('控制接口响应超时'),
        ProxyDelayFailure.apiError => tr('控制接口返回异常'),
        _ => tr('拨测失败，可能是 DNS 或节点不通'),
      };

  /// 启动代理（0.1.96 串行队列）：重复 start、stop 未落地
  /// 就 start、看门狗与手动启停交错都排队；已在跑且配置
  /// 一致直接成功，配置不一致走重载，不撞插件 is running。
  /// [expectedGeneration] 供看门狗延迟重启：期间用户手动
  /// 启停过则本任务作废。
  Future<void> start({bool isRetry = false, int? expectedGeneration}) {
    if (!isRetry) _operationGeneration++;
    return _enqueueOperation(
      () => _startLocked(
        isRetry: isRetry,
        expectedGeneration: expectedGeneration,
      ),
    );
  }

  Future<void> _startLocked({
    required bool isRetry,
    int? expectedGeneration,
  }) async {
    if (expectedGeneration != null &&
        expectedGeneration != _operationGeneration) {
      return;
    }
    if (_initError != null) {
      throw StateError(trf('代理核心初始化失败：{0}', [_initError]));
    }
    if (_currentConfigJson == null) {
      throw StateError(tr('没有可用配置：请先拉取订阅生成配置再启动'));
    }
    if (!isRetry) {
      _bindRetryUsed = false;
      _hopAttemptsThisStart = 0;
      _triedHopPorts.clear();
    }
    if (_status == CoreStatus.starting || _status == CoreStatus.stopping) {
      await _waitForTerminalStatus();
    }
    if (_status == CoreStatus.started) {
      if (_runningConfigJson == _currentConfigJson) {
        // 显式再 start 同配置：不重调插件，但重新拨测一轮
        // （跳跃预算已清零，探活失败可再试换端口）。
        await _alignAndroidSelector();
        unawaited(_verifyControlApi());
        return;
      }
      if (await _reloadLocked()) return;
      throw StateError(_lastError ?? tr('核心重载失败'));
    }
    final path = await _usingConfigPath();
    await _ensureSelectedProfile(path);
    if (Platform.isWindows) await _ensureWindowsServiceReady();
    if (await _startOnceLocked()) return;
    // helper 仍有旧核心在跑（状态流已翻 error）：先重载让
    // 新配置生效并重新触发 started 副作用；重载也不行就
    // 停净再启一次，不把 is running 直接甩给用户。
    if (_isAlreadyRunningError(_lastError)) {
      appendDiagnosticLog(tr('核心已在运行，正在按当前配置恢复'));
      if (await _reloadLocked()) return;
      await _stopLocked();
      if (await _startOnceLocked()) return;
    }
    if (_bindPortOf(_lastError ?? '') != null) {
      // TUN 切换/重启时旧核心 mixed 端口未释放就启新核心：
      // 等释放后停净再启一次，不误判换端口。
      appendDiagnosticLog(tr('端口释放中，正在等待后重新启动'));
      await Future<void>.delayed(const Duration(seconds: 1));
      await _stopLocked();
      if (await _startOnceLocked()) return;
    }
    throw StateError(_lastError ?? tr('代理核心启动失败'));
  }

  /// Android 启动/重载后把运行时 selector 对齐到配置默认节点
  /// （0.1.102）。只走 Android 分支，Windows/macOS 不调用；
  /// 对齐失败只记诊断日志，不把已启动核心判失败。
  Future<void> _alignAndroidSelector() async {
    if (!Platform.isAndroid || _status != CoreStatus.started) return;
    final expected = _lastSelectedTag;
    if (expected == null || expected.isEmpty) return;
    String? actual;
    for (var attempt = 0; attempt < 5; attempt++) {
      actual = await _clashApi.selectedProxy('Proxy');
      if (actual == expected) return;
      final result = await _clashApi.selectProxyDetailed('Proxy', expected);
      if (result.ok) {
        actual = await _clashApi.selectedProxy('Proxy');
        if (actual == expected) return;
      }
      if (attempt < 4) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
    appendDiagnosticLog(
      trf('selector 对齐失败：期望 {0}，实际 {1}', [expected, actual ?? tr('未知')]),
    );
  }

  Future<bool> _startOnceLocked() async {
    // 0.1.97：安卓 VpnService 的 startVpn() 立即返回、状态
    // 事件稍后才投递。必须先订阅再发起、只认本次操作之后
    // 的 started/error 新事件；若等「任意终态」，启动前的旧
    // stopped 会被误判为本次启动结果，核心明明起来了还报
    // 「代理核心启动失败」。
    await _awaitStatusAfter(_plugin.startVpn, {
      CoreStatus.started,
      CoreStatus.error,
    });
    if (_status == CoreStatus.started) {
      await _alignAndroidSelector();
      return true;
    }
    return false;
  }

  Future<bool> _reloadLocked() async {
    await _awaitStatusAfter(_plugin.serviceReload, {
      CoreStatus.started,
      CoreStatus.error,
    });
    if (_status == CoreStatus.started) {
      await _alignAndroidSelector();
      return true;
    }
    if (_isAlreadyRunningError(_lastError) ||
        _bindPortOf(_lastError ?? '') != null) {
      await Future<void>.delayed(const Duration(seconds: 1));
      await _stopLocked();
      return _startOnceLocked();
    }
    return false;
  }

  static bool _isAlreadyRunningError(String? error) {
    if (error == null) return false;
    final lower = error.toLowerCase();
    return lower.contains('singbox is running') ||
        lower.contains('sing-box is running') ||
        lower.contains('already running');
  }

  /// 发起一次插件操作并等它之后的新状态事件（0.1.97）。
  ///
  /// 只认 [action] 之后投递的新事件（靠 [_statusEventSeq]
  /// 区分），不读操作前的旧状态：安卓 startVpn() 返回时
  /// 状态还停在旧 stopped，旧写法等「任意终态」会立刻
  /// 误判启动失败，随后 started 事件才到、界面又显示
  /// 运行中。短轮询等事件，超时按当前真实状态判定。
  Future<void> _awaitStatusAfter(
    Future<void> Function() action,
    Set<CoreStatus> targets,
  ) async {
    final seqBefore = _statusEventSeq;
    await action();
    final deadline = DateTime.now().add(operationTimeout);
    while (_statusEventSeq == seqBefore || !targets.contains(_status)) {
      if (!DateTime.now().isBefore(deadline)) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// 等插件状态落到终态（started/stopped/error）。插件
  /// start/stop 返回不等于状态事件已投递（广播流异步），
  /// 不等就放行下一操作正是竞态来源。超时不抛：状态留
  /// 给后续操作按真实状态再判定。
  Future<void> _waitForTerminalStatus() async {
    bool terminal(CoreStatus s) =>
        s == CoreStatus.started ||
        s == CoreStatus.stopped ||
        s == CoreStatus.error;
    if (terminal(_status)) {
      // 广播事件可能刚排队：让一拍再确认，避免读到旧终态。
      await Future<void>.delayed(Duration.zero);
      if (terminal(_status)) return;
    }
    try {
      await _statusController.stream
          .firstWhere(terminal)
          .timeout(operationTimeout);
    } catch (_) {}
  }

  /// Windows 启动前置：确认 `clash_sing_service` 已安装且在运行。
  ///
  /// 失败抛 [StateError]（人话原因，界面直接弹），不返回 bool——
  /// 调用方 start() 的 StateError 分支已经会弹 SnackBar。
  Future<void> _ensureWindowsServiceReady() async {
    final status = await _plugin.queryServiceStatus();
    switch (status) {
      case WindowsServiceStatus.running:
        return;
      case WindowsServiceStatus.stopped:
        if (!await _plugin.startService()) {
          throw StateError(
            tr('系统服务 Clash Sing Service 启动失败：请在弹出的窗口点“是”允许，或右键客户端选“以管理员身份运行”再试一次',
            ),
          );
        }
        return;
      case WindowsServiceStatus.notInstalled:
        if (!await _plugin.installService(
          serviceName: windowsServiceName,
          displayName: windowsServiceDisplayName,
          description: windowsServiceDescription,
        )) {
          throw StateError(
            tr('未能安装系统服务 Clash Sing Service：请在弹出的 UAC 窗口点“是”允许安装，拒绝后代理无法启动'),
          );
        }
        // 安装后服务可能仍是 stopped（install 只保证装上），再显式启动一次。
        final afterInstall = await _plugin.queryServiceStatus();
        if (afterInstall == WindowsServiceStatus.running) return;
        if (afterInstall == WindowsServiceStatus.stopped) {
          if (!await _plugin.startService()) {
            throw StateError(
              tr('系统服务 Clash Sing Service 已安装但启动失败：请在弹出的窗口点“是”允许，或右键客户端选“以管理员身份运行”再试一次',
              ),
            );
          }
          return;
        }
        throw StateError(
          trf('系统服务 Clash Sing Service 安装后状态异常（{0}），请重试或以管理员身份运行客户端', [
            afterInstall,
          ]),
        );
      default:
        throw StateError(
          trf('无法确认系统服务 Clash Sing Service 的状态（{0}），请以管理员身份运行一次客户端再试', [
            status,
          ]),
        );
    }
  }

  /// 停止代理（0.1.96 串行队列）：已停直接成功，停等终态。
  Future<void> stop() {
    _operationGeneration++;
    return _enqueueOperation(_stopLocked);
  }

  Future<void> _stopLocked() async {
    if (_status == CoreStatus.stopped) return;
    await _awaitStatusAfter(_plugin.stopVpn, {
      CoreStatus.stopped,
      CoreStatus.error,
    });
  }

  /// 原子重启核心（托盘「重启核心」）：停＋起同一队列项，
  /// 中间不插看门狗/手动操作。
  Future<void> restart() {
    _operationGeneration++;
    return _enqueueOperation(() async {
      await _stopLocked();
      await _startLocked(isRetry: true);
    });
  }

  /// 退出前收尾：停核心＋杀残留测速核心，同一队列项。
  Future<void> shutdownForExit() {
    _operationGeneration++;
    return _enqueueOperation(() async {
      try {
        await _stopLocked().timeout(const Duration(seconds: 20));
      } catch (_) {}
      await MeasurementCoreTracker.killAll();
    });
  }

  /// 启动失败里 bind 占端口的诊断与回收（0.1.31）。
  ///
  /// 触发：helper 报回来的失败含 `listen tcp 127.0.0.1:<端口>: bind`
  ///（2026-12-01 用户 0.1.30 真机：2080 被旧 sing-box 占着）。
  /// 流程：从报错里抠端口 → 查谁占着 → 是自家 sing-box 就回收
  ///（先 stopVpn 让 helper 自己停、还占着再 taskkill 该 PID），
  /// 回收成功且本轮没重试过就自动再起一次；是别的程序就把进程名
  /// 与 PID 明明白白报给用户；查不到归属时保留原报错。
  /// 改写 [_lastError] 后再推一次状态，界面跟着刷新成中文原因。
  Future<void> _diagnoseBindFailure(String rawError, int generation) async {
    if (generation != _operationGeneration) return;
    final port = _bindPortOf(rawError);
    if (port == null) return;
    final owner = await _portOwner.findOwner(port);
    if (owner == null) return;
    if (!owner.isSingBox) {
      _lastError = trf('端口 {0} 被 {1}（PID {2}）占着，代理核心起不来：请先关掉它，再点开关启动。（原始报错：{3}）',
        [port, owner.imageName, owner.pid, rawError],
      );
      _status = CoreStatus.error;
      _statusController.add(_status);
      return;
    }
    // 自家旧 sing-box 残留：先让 helper 自己停（服务子进程只能它停），
    // 还占着再按 PID 强杀；回收成功就自动再起一次（本轮只一次）。
    var freed = false;
    try {
      await _plugin.stopVpn().timeout(const Duration(seconds: 5));
    } catch (_) {}
    await Future<void>.delayed(const Duration(seconds: 1));
    if (await _portOwner.findOwner(port) == null) {
      freed = true;
    } else if (await _portOwner.killPid(owner.pid)) {
      await Future<void>.delayed(const Duration(seconds: 1));
      freed = await _portOwner.findOwner(port) == null;
    }
    if (freed && !_bindRetryUsed) {
      _bindRetryUsed = true;
      _lastError = trf('已回收占着端口 {0} 的旧 sing-box 进程，正在重新启动…', [port]);
      // stopVpn 那一下把状态翻成 stopped 了，这里钉回 error，
      // 不然这句恢复提示界面上看不见。
      _status = CoreStatus.error;
      _statusController.add(_status);
      try {
        if (generation == _operationGeneration) {
          await _startLocked(isRetry: true);
        }
      } catch (e) {
        _lastError = trf('重新启动失败：{0}', [e]);
        _status = CoreStatus.error;
        _statusController.add(_status);
      }
      return;
    }
    _lastError = freed
        ? trf('已回收占着端口 {0} 的旧 sing-box 进程，请再点一次开关启动。', [port])
        : trf('端口 {0} 被旧版 sing-box（PID {1}）占着，自动回收失败：请手动执行 taskkill /F /IM sing-box.exe 后再点开关启动。（原始报错：{2}）',
            [port, owner.pid, rawError],
          );
    _status = CoreStatus.error;
    _statusController.add(_status);
  }

  /// 从 sing-box 的 bind 报错里抠端口号（`listen tcp …:<端口>: bind`）。
  /// 不是 bind 报错时返回 null（不触发诊断）。
  static int? _bindPortOf(String error) {
    final match = RegExp(r'listen tcp [^\s:]+:(\d+): bind').firstMatch(error);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  /// 读底层 sing-box 内核版本号（“关于”页展示用）。
  Future<String> coreVersion() => _plugin.getSingBoxVersion();

  /// 释放流控制器与插件状态流的订阅（订阅不取消时，dispose 后插件再推
  /// 状态会往已关闭的控制器里写，直接抛错）。
  void dispose() {
    _sampleTimer?.cancel();
    _sampleTimer = null;
    unawaited(_logSubscription?.cancel());
    _logSubscription = null;
    _pluginSubscription?.cancel();
    _statusController.close();
    _probeController.close();
    _coreLogController.close();
  }

  /// 0.1.9 采样时序：核心成功启动后起 `Timer.periodic`，核心停即停。
  ///
  /// 每轮采三样（全部 try/catch，失败只记一行、不抛、不崩）：
  /// - 实时连接快照（`GET /connections` 完整条目，按 chain 首元＝叶子
  ///   出站聚合：每出站的连接数与累计上下行字节）；
  /// - TUN 证据（0.1.10）：入站类型 tun 的流按 tcp/udp 分上下行，
  ///   再数只发不收的流（upload>0 且 download==0），死态定罪用；
  /// - 两路 DNS 探针：直连路 `www.baidu.com`（.cn 规则→dns-direct）、
  ///   代理路 `www.youtube.com`（流媒体规则→dns-proxy），各记成败与延迟；
  /// - 黑断标记：代理路 DNS 从通过变失败的那一次采样行内标
  ///   `疑似黑断 HH:MM:SS`（之前至少通过过一次才标，之后不再重复标）。
  /// 探活在跑（`_verifying`）时跳过本轮，不与启动探活抢跑；核心没跑
  /// 时不采样。行格式：相对秒数、两路 DNS 成败与延迟、各出站连接数
  /// 与流量、黑断标记（有时才有）。
  void _startSampling() {
    _stopSampling();
    _sampleStartedAt = DateTime.now();
    _blackoutAt = null;
    _proxyDnsEverOk = false;
    _timeline.clear();
    _coreLogEntries.clear();
    _sampleTimer = Timer.periodic(sampleInterval, (_) {
      unawaited(_sampleOnce());
    });
  }

  void _stopSampling() {
    _sampleTimer?.cancel();
    _sampleTimer = null;
    _timeline.clear();
    _sampleStartedAt = null;
    _blackoutAt = null;
    _proxyDnsEverOk = false;
  }

  Future<void> _sampleOnce() async {
    if (_status != CoreStatus.started) return;
    if (_verifying) return;
    if (_sampling) return;
    if (_sampleStartedAt == null) return;
    _sampling = true;
    try {
      final rel = DateTime.now().difference(_sampleStartedAt!).inSeconds;
      final results = await Future.wait([
        _clashApi.queryDns('www.baidu.com'),
        _clashApi.queryDns('www.youtube.com'),
        _clashApi.getConnectionEntries(),
      ]);
      final directDns = results[0] as DnsQueryResult;
      final proxyDns = results[1] as DnsQueryResult;
      final entries = results[2] as List<ConnectionEntry>;
      String? blackoutMark;
      if (proxyDns.ok) {
        _proxyDnsEverOk = true;
      } else if (_proxyDnsEverOk && _blackoutAt == null) {
        _blackoutAt = DateTime.now();
        blackoutMark = trf('疑似黑断 {0}:{1}:{2}', [
          _blackoutAt!.hour.toString().padLeft(2, '0'),
          _blackoutAt!.minute.toString().padLeft(2, '0'),
          _blackoutAt!.second.toString().padLeft(2, '0'),
        ]);
      }
      // 按 chain 首元（叶子出站）聚合连接数与累计流量。
      final byOutbound = <String, _OutboundAggregate>{};
      for (final entry in entries) {
        final leaf = entry.chains.first;
        final agg = byOutbound.putIfAbsent(leaf, () => _OutboundAggregate());
        agg.count++;
        agg.upload += entry.upload;
        agg.download += entry.download;
      }
      final outboundText = byOutbound.isEmpty
          ? tr('无连接')
          : byOutbound.entries
                .map(
                  (e) => trf('{0}：{1}条 ↑{2} ↓{3}', [
                    e.key,
                    e.value.count,
                    _formatBytes(e.value.upload),
                    _formatBytes(e.value.download),
                  ]),
                )
                .join('；');
      // 0.1.10 TUN 证据：只看入站类型 tun 的流（App 经 TUN 来的
      // 流量；mixed 入站是本机探针/本地流量，不算进来），按 tcp/udp
      // 分上下行，再数“只发不收”的流（upload>0 且 download==0——
      // 包发到核心、响应没回来，正是 0.1.9 死态的特征）。下一份
      // 死态诊断包凭这三个数直接定罪：tcp 只发不收、udp 有下行
      // → TCP 回包断；两者都只发不收 → TUN 回包全断；两者都有
      // 下行 → 回包是通的，黑断在别处。
      final tunTcp = _OutboundAggregate();
      final tunUdp = _OutboundAggregate();
      var tunUploadOnly = 0;
      for (final entry in entries) {
        if (entry.inboundType != 'tun') continue;
        if (entry.network == 'tcp') {
          tunTcp.count++;
          tunTcp.upload += entry.upload;
          tunTcp.download += entry.download;
        } else if (entry.network == 'udp') {
          tunUdp.count++;
          tunUdp.upload += entry.upload;
          tunUdp.download += entry.download;
        }
        if (entry.upload > 0 && entry.download == 0) tunUploadOnly++;
      }
      final tunText = tunTcp.count + tunUdp.count == 0
          ? tr('TUN 无连接')
          : trf('TUN tcp：{0}条 ↑{1} ↓{2}；udp：{3}条 ↑{4} ↓{5}；只发不收：{6}条', [
              tunTcp.count,
              _formatBytes(tunTcp.upload),
              _formatBytes(tunTcp.download),
              tunUdp.count,
              _formatBytes(tunUdp.upload),
              _formatBytes(tunUdp.download),
              tunUploadOnly,
            ]);
      final row = trf('+{0}s 直连DNS {1} | 代理DNS {2} | 连接 {3}条 | {4}| {5}{6}', [
        rel,
        _dnsText(directDns),
        _dnsText(proxyDns),
        entries.length,
        outboundText,
        tunText,
        blackoutMark == null ? '' : ' ｜ $blackoutMark',
      ]);
      _timeline.add(row);
      while (_timeline.length > sampleMaxEntries) {
        _timeline.removeAt(0);
      }
    } catch (e) {
      final rel = _sampleStartedAt == null
          ? '?'
          : DateTime.now().difference(_sampleStartedAt!).inSeconds.toString();
      _timeline.add(trf('+{0}s 采样失败：{1}', [rel, e]));
      while (_timeline.length > sampleMaxEntries) {
        _timeline.removeAt(0);
      }
    } finally {
      _sampling = false;
    }
  }

  static String _dnsText(DnsQueryResult result) => result.ok
      ? trf('通过 {0}ms', [result.latencyMs])
      : trf('失败（{0}）', [result.error]);

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
  }

  /// 原子写盘：先写同目录临时文件，再改名覆盖（Windows 上改名覆盖会
  /// 失败，失败时删旧文件再改名）。
  static Future<void> _writeAtomically(String path, String content) async {
    final tmp = File('$path.tmp');
    await tmp.writeAsString(content);
    try {
      await tmp.rename(path);
    } on FileSystemException {
      await File(path).delete();
      await tmp.rename(path);
    }
  }

  static Future<String> _defaultUsingConfigPath() async {
    return (await ProfileStorage().getUsingConfig()).path;
  }

  /// 默认的建档案逻辑：MMKV 里没有已选档案时，建一个名为“哲学系”的
  /// 本地档案并选中（只写元数据，配置体仍是 using_config.json）。
  ///
  /// 只在 start() 里调（在 [_usingConfigPath] 之后），而 start() 只在
  /// main() 已调过 `MMKV.initialize()` 之后才可能被点到，所以这里的
  /// ProfileStorage 访问一定发生在 MMKV 初始化之后；首次启动建好档案
  /// 再调 startVpn，不会报 EmptyConfiguration。
  static Future<void> _defaultEnsureSelectedProfile(String configPath) async {
    final storage = ProfileStorage();
    if (storage.getSelectedProfile() != null) return;
    final id = storage.generateProfileId;
    final profile = Profile(
      id: id,
      order: 0,
      name: '哲学系',
      outboundsCount: null,
      typed: TypedProfile(
        type: ProfileType.local,
        path: configPath,
        lastUpdated: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    storage.updateProfile(profile);
    storage.setSelectedProfile(id);
  }
}

/// 采样聚合：一个叶子出站的连接数与累计上下行字节（0.1.9 采样时序）。
class _OutboundAggregate {
  int count = 0;
  int upload = 0;
  int download = 0;
}
