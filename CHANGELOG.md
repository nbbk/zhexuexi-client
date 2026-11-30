# 更新日志

哲学系客户端与节点侧 agent 的版本更新记录（按版本从旧到新）。

### v0.0.1 建仓（2026-11-21）

- 新仓 `nbbk/zhexuexi-client` 建仓首版：只推方案与 Logo，不写应用代码、不打包。
- 首版内容：`README.md`、`DEV-PLAN.md`（完整开发流程与方案，950 行）、`docs/zhexuexi-client-plan.md`（客户端落地方案复制件）、`assets/logo.png`（Logo v1 定稿）+ `assets/logo-v2.png`（负空间版备选）。
- 两条线定稿：A 线节点侧按人计量（方案 2，所有节点都能限流）先行 / 并行，B 线哲学系客户端（Flutter + sing-box，Win + Android）随后，汇合点是客户端首页流量同时含中转和直连、超量停用在直连节点上真实生效。
- 未做：应用代码、打包、真机验证。

### v0.0.2 平台分期与补充项（2026-11-22）

- DEV-PLAN.md 新增 §9 平台分期与补充项（2026-11-22 用户定）：第一期只做 Win + Android（MVP 与发布都只做这两个端）；第二期按需再做，先后顺序建议 macOS → Linux → iOS，并写清每端的额外代价（macOS 需 Mac + Xcode、DMG 官网直发 + 签名公证；iOS 需 Mac + Xcode、苹果开发者账号每年 99 美元、TestFlight / App Store 审核、不能官网直发；Linux 需 Flutter Linux 桌面适配、发行版差异测试）；用户确认“服务器版”就是 Linux 客户端。
- §9 补充项清单 10 项，每项写清“是什么、为什么要、什么时候做、谁决定”：账号与证书前置、分发与更新、用户体系、测速与智能选节点 / 故障自动切换、客服 / 公告 / 反馈通道、安全、隐私、换手机迁移、费用清单、多语言（第一版只中文）。
- 同步改 DEV-PLAN.md §0 与 §8：平台范围从“Win + Android”改成“第一期 Win + Android，第二期 iOS / macOS / Linux 按需”；工期 9–13 周是第一期，两期合计另计，第二期立项时再排工期。
- 未做：应用代码、打包、真机验证。

### v0.0.4 品牌自动发布（2026-11-22）

- DEV-PLAN.md 新增 §11 品牌自动发布（2026-11-22 用户定）：面板“品牌发布”页填表（应用名、Logo、主色、订阅地址、面板域名、公告/客服链接，版本号留空自动+1）→ 点发布 → 自动构建 → 自动签名（§10 助手保管的 Windows OV 证书与 Android keystore，密钥绝不进仓、不进日志）→ 自动生成下载页与更新配置；换品牌不改代码、不手动打包。表单字段表（必填/选填、格式、默认值、校验）、构建触发（点发布 / 推 tag / 手动重跑）与流水线 8 步及每步失败处理、构建机二选一（A 用户 Windows 电脑挂构建器 0 成本但关机不能构建 / B 单独 Windows 构建服务器最低 2 核/4GB/40GB SSD 长期在线，Android 同机编）、发布与回滚（下载页留最近 3 版、一键回滚、灰度衔接、发布后 24 小时观察清单）、安全（仅管理员操作、记审计、输入校验、日志脱敏）、待拍板 D11-1~D11-3（构建机 A/B、下载页三选一、发布频率限制）。
- 硬约束：GitHub Actions 免费额度用户此前已定没有，不能走公有 CI，构建机必须自己解决。
- 未做：应用代码、打包、真机验证。

### v0.0.3 用户拍板定稿（2026-11-22）

- DEV-PLAN.md 新增 §10 用户拍板定稿（2026-11-22）：证书与密钥全由助手负责（Windows OV 代码签名证书代办、Android keystore 生成并备份两份、配置中心 Ed25519 私钥离线保管，费用明细记账给用户看，用户不用提供任何证书）；登录共存（MVP 免登录默认 + 账号密码登录可选，同一面板用户、同一份流量与到期，切换/登出/令牌撤销流程写死）；安全与隐私决策清单 8 条（助手定，逐条写明）；防报毒与安装顺畅专项（安全让路于安装，OV 签名 + SmartScreen 信誉积累，Android 只申请 VPN + 网络权限）；苹果费用第一期不产生（不做 iOS/macOS，不采购 99 美元账号）；服务器配置表（面板机/中转机/落地机，最低与建议两档，数字是估算、Phase 0 实测后修正）。
- 同步改 §9 相关项：D12/D14 改为助手负责，9.2.1/9.2.3/9.2.7/9.2.9、§4.4 SmartScreen、§6 检查清单、§8 第 7 周同步改成本节口径。
- 未做：应用代码、打包、真机验证。

### v0.0.5 GitHub 免费 CI 与 Windows 一键构建器（2026-11-22）

- DEV-PLAN.md 新增 §12 GitHub 免费 CI 与 Windows 一键构建器（2026-11-22 用户定）：公开仓 GitHub Actions 不计分钟数、免费，默认用 GitHub 托管 runner（windows-latest）编 Win + Android，不用先租服务器；之前 §11.3“没 CI 额度、不能走公有 CI”是错的，那个约束来自私有仓 lottery-4d-quant，不适用于本公开仓，§11.3 与 D11-1 已按 §12 修正，自建构建机降为备选。工作流 `.github/workflows/build.yml`（手动触发 + 推 v* tag 触发，build-windows 与 build-android 并行，6 个 Secrets 签名，产物 upload-artifact）；换仓三步（fork/克隆 → 新仓填 Secrets → 点 Run workflow），工作流与代码绝不写死账号、仓库名、域名、订阅地址。Windows 一键构建器 `windows/setup-builder.ps1` + `setup-builder.bat` + `windows/README.md`：下载后右键以管理员身份运行，自动装 Git、Flutter、JDK 17、Android SDK（自动接受 license）、设环境变量、flutter doctor 校验、可选注册自托管 runner、开机自启（任务计划程序），装完显示“构建器已就绪”并给验证清单；Android SDK 全程助手/脚本搞定，用户不用手动装。
- 本版文件状态：build.yml 与 setup-builder 脚本只做静态核对，未真机跑过；Flutter 工程还没建，build.yml 里的构建命令是标准占位，阶段 0 建工程后接线；CI 未真跑过。
- 未做：应用代码、打包、真机验证。

### v0.1.0-stage0 阶段 0：环境 + 插件最小验证 + 工程架子（2026-11-22）

- 环境搭建（本机 Linux VM 实测）：Flutter **3.50.1**（Dart 3.14.0）、Temurin JDK **17.0.21.1+2**、Android SDK **36**（cmdline tools 13114758，build-tools 36.0.0，platform-tools 37.0.3）已装好，`flutter --version` 与 `flutter doctor` 通过；`sdkmanager` 因本机 MITM 代理的 Java 隧道问题不可用，改 curl 直下 SDK 包绕过；licenses 已手写。钉死版本见 `docs/versions.md`。
- 插件二选一结论：选 **`flutter_sing_box` 3.1.0**（GPL-3.0），唯一同时满足第一期 Win+Android 双端生产就绪、Windows TUN、Clash API 的候选；`sing_box` 1.0.0 不支持 Windows 一票否决，`sing_box_flutter` 0.3.1 太新太薄作备选。实测确认其内置 sing-box 核心是 **1.14.4**（Android libbox 1.14.4、Windows sing-box.exe strings 含 v1.14.4、官方 1.14.4 二进制实测）。决策记录见 `docs/api/plugin-decision.md`，对比全文见 `docs/plugin-choice.md`。
- 最小验证（本机能做的部分，全部通过）：`flutter test` **11/11**、`flutter analyze` 零问题；官方 sing-box 1.14.4 `check`（新格式 DNS 通过、legacy DNS 按预期拒绝）与 `run` 本地回环通过（mixed 入站 1080 转发到本地 HTTP 服务器）；Clash API `/version`（1.14.4）、`/proxies`（GLOBAL/direct/block）、`/traffic` 与 Dart 写的 Clash API 客户端全通过。证据在 `docs/validation/stage0/`。
- 工程架子 `apps/flutter_client/`：包名 **`com.zhexuexi.client`**（已拍板定死）；四个 tab 占位（首页大开关、节点页、我的页、设置页）；品牌变量 `assets/brand.json` 读取（包内默认值，深海蓝 `#16324F` + 琥珀金 `#E8A317`）；远程配置中心拉取占位；统一节点模型 `Node`；`subscription-userinfo` 头解析；sing-box 核心封装 `CoreService` 占位；Logo v1 已接入 `assets/logo/logo.png`。依赖：`flutter_sing_box` 3.1.0、`flutter_secure_storage` 11.2.0（9.x 与插件 win32 冲突，pub 建议升 11.x）、`shared_preferences` 2.5.6、`dio` 5.11.1、`flutter_riverpod` 2.6.1（状态管理全项目统一）、`yaml` 3.1.4。
- CI 接线：`.github/workflows/build.yml` 的 working-directory 已改成 `apps/flutter_client`，Flutter 钉死 3.50.1，品牌注入写 `assets/brand.json`，Windows 签名 `$pfx` 未定义 bug 已修，产物路径已改成工程内相对路径；YAML 解析通过。**CI 真跑留到阶段 1 前再验，不要声称跑过。**
- 本机编不出 APK（已查到根因）：沙箱 MITM 代理与 Java TLS 不兼容——curl 走代理能到 `plugins.gradle.org`（200），Java（`HttpsURLConnection` 与 Gradle 的 Apache HttpClient）握手直接超时/reset；TLS 1.2、导入沙箱 CA 进 JDK cacerts、配 Gradle 代理均无效。排查中修好的本机问题：Gradle 发行版 curl 预置（注意 Java 的 `user.home` 是 `/root` 不是 `$HOME`，哈希目录以 wrapper 实际建出的为准）、Gradle daemon 通信 Broken pipe（两侧加 `-Djava.net.preferIPv4Stack=true`，daemon 侧已写进项目 `android/gradle.properties`）、模板默认堆 8G 改 2G。详见 `docs/versions.md`。
- 未做：真实面板/节点对接（订阅解析、配置生成、核心启动在阶段 1）、Android 真机验证、Windows 真机验证、CI 真跑。
- 待用户拍板：`flutter_sing_box` 是 GPL-3.0，客户端源码公开范围须拍板，拍板前不要对外发布源码。

### MVP 切片 1：订阅拉取＋三种格式解析＋节点列表（2026-11-22）

- 切片规划见 `docs/mvp-slices.md`（共 8 片，按依赖排：1 订阅解析＋列表 → 2 配置生成＋核心接线 → 3 首页大开关＋流量三格 → 4 测速＋自动选节点 → 5 我的页 → 6 设置页＋规则＋DNS → 7 远程配置中心＋品牌替换 → 8 限流展示＋打包验收）。
- 新增 `lib/services/subscription_parser.dart`：sing-box JSON（只读 `outbounds` 节点出站，selector/urltest/direct/block 跳过不计失败）、Clash YAML（只读 `proxies`，proxy-groups/rules/dns 不读）、base64/plain 链接列表（vless/vmess/trojan/ss/hysteria2/tuic；HY2/TUIC 只在 base64/plain 里保留，面板 sing-box/Clash 里没有）。单个节点解析失败只计 `failedCount`，不丢整个订阅；整段正文无法识别抛 `FormatException`。
- `SubscriptionService` 加 `fetchNodes`：拉取回退链 singbox → base64 → clash（0 节点且有解析失败算该格式没读懂，继续回退；合法空订阅是 0 节点 0 失败）；状态码映射 404→“订阅已失效，请重新绑定”、410→“订阅已到期”、429→退避（Retry-After，默认 600 秒）、400→开发侧问题；404/410/429/400 不回退。`saveSubscriptionLink` 把完整链接拆成地址（shared_preferences）与令牌（系统密钥库）分开存。
- 新增 `lib/services/nodes_notifier.dart`（Riverpod `nodesProvider`，全项目共用）：拉取、绑定并刷新、清除；节点按名字后缀分中转/直连两组。
- 节点页改成真实列表：搜索框与两个按钮常驻；未绑定显示粘贴订阅链接入口（临时入口，切片 5 的“我的”页接管）；加载/失败/成功三种状态；失败横条“解析失败 N 个”；明文节点标“明文”角标；未测速显示“未测速”（测速在切片 4）。测速与自动选择按钮现置灰。
- 文档：`docs/api/panel-adapter.md` §6.1.1 加 1.3.37 补记（面板 DNS 已是新格式；客户端仍自己生成 DNS，不透传面板 DNS 段）。
- 测试：新增 `test/subscription_parser_test.dart`、`test/subscription_service_test.dart`（Dio 拦截器伪造响应、内存假安全存储）、`test/nodes_page_test.dart`（provider 桩覆盖）与 4 个 fixture（singbox_137.json / clash.yaml / links_base64.txt / links_plain.txt，全部脱敏数据）。基线 11/11 保持。
- 未做：配置生成与核心启动（切片 2）、首页大开关与流量三格（切片 3）、测速（切片 4）、真面板联调（等用户给测试订阅）、真机、APK、Win 构建。

### MVP 切片 3：首页大开关＋流量三格＋模式切换（2026-11-23）

- 大开关接真实核心（`lib/features/home/home_page.dart`，ConsumerStatefulWidget）：未连接时点开关先按当前模式 `applyNodes`（校验失败提示“配置生成失败，已保持上次连接”、不启动），再 `start()`；已连接时点开关停核心；无节点时不启动，提示“请先绑定订阅”并跳我的页。状态文案：未连接 / 连接中… / 已连接 / 断开中… / 连接失败：原因。当前节点＝第一个直连节点否则第一个（与配置生成默认选择同一规则），延迟格写“未测速（切片 4 接测速）”。另补了切片 2 的遗留缺口：应用内之前没有任何地方调 `CoreService.init()`（只测试调过），`main.dart` 改成 ConsumerStatefulWidget，`initState` 里 `unawaited(_initCore())`（失败吞掉，点开关时再报错）。
- 流量三格按 userinfo 口径（`lib/core/userinfo.dart` 重写）：字段改为可空 `int?`；无头（null/空串）返回 null，缺字段/非法值按该字段缺失（不按 0 兜底）；`used`/`remaining`/`usedRatio` 任一分量缺失时为 null；`total` 为 null 或 0＝不限量；`expire` 为 null 或 0＝永不过期。无头/缺字段显示“—”，不限量写“不限量”，剩余＜0 写“已超量”、＝0 写“已用完”，到期写日期＋剩 N 天/今天到期/已到期/永不过期。另有一格“流量口径：仅中转”＋说明“流量口径：仅中转（直连流量不计入，以面板用量为准）”，无头时说明为“未拉到流量数据，刷新订阅后显示；流量口径仅中转，直连流量不计入”。**来源只能是订阅响应的 `subscription-userinfo` 头**（面板无用户自查接口；upload/download/total 为字节、expire 为 Unix 秒）；直连流量不在 userinfo 里，不算进去也不显示成 0。
- 实时速率读 Clash API（`lib/core/clash_api_client.dart` 新建）：默认 `http://127.0.0.1:9090`，`trafficStream()` 逐行读流式 `/traffic`（坏行跳过，核心未启动时流以错误结束）；`trafficSample()` 用手动 `Timer` 实现超时。已启动且有帧时显示 `↑ x / ↓ y`，否则“—”。
- 模式切换三档（`lib/core/routing_mode.dart` 新建，`RoutingMode {rule, global, direct}`）：规则（TikTok/社交/流媒体/测 IP 走代理，.cn 直连，其余直连，默认）、全局（全部走代理）、直连（全部直连）。`lib/core/singbox_config.dart` 的 `build` 加 `mode` 参数（默认规则，老调用兼容）；全局＝route 无规则、final 有节点时 `Proxy`、无节点时 `direct`，DNS 规则全部走 dns-proxy；直连＝route 无规则、final direct，DNS 规则全部走 dns-direct。`RoutingModeNotifier`（`lib/services/routing_mode_notifier.dart`）：`setMode` 重新生成配置并（已运行时）重载，成功才提交＋持久化到 shared_preferences（键 `proxy_mode`）；校验失败或重载抛错时保持旧模式、把磁盘配置用旧模式重写回滚，返回 false；启动时异步读回持久化值。
- 测试：`flutter test` 93/93 全过（基线 65＋新增 28：配置生成模式组 5、Clash API 5、模式切换 7、首页 7、userinfo 更新 4），`flutter analyze` 零问题。真 1.14.4 校验：6 份配置（rule/global/direct × 有节点/空配置）`check` 全过；`run` 冒烟 4 份（rule/global/direct 有节点＋rule 空配置）均起得来，Clash API 返回 `{"meta":true,"premium":true,"version":"sing-box 1.14.4"}`，无 FATAL/ERROR；`/traffic` 真流出帧（`{"up":0,"down":0}`）。
- 测试里修了一个真坑（与切片 2 同类坑的第三处）：**testWidgets 的 fake 时间下，直接 await 真 dart:io（`File.exists()` / `readAsString()`）永远等不到完成**，开关测试因此挂 10 分钟超时；须把 tap 与所有真文件 IO 都包进 `tester.runAsync`（真实异步区）再 `pumpAndSettle`。另：停核心的 tap 也须在 runAsync 里点，否则插件流第二跳广播微任务在 fake 时间里赶不上 pumpAndSettle，界面还停在“已连接”（service.status 已是 stopped）。`runAsync<T>` 返回 `Future<T?>`，await 后须 `!` 解包。另发现本机 `/tmp`（512M tmpfs）曾被两个被杀掉的 flutter 测试残留目录占到 78%，编译拷 dill 报 No space，已清掉（`/tmp/flutter_tools.*` 是按次生成的临时目录，杀掉的残留可删）。
- 未做：测速/自动选节点（切片 4）、真面板联调（等用户给测试订阅）、真机、APK、Win 构建。

### MVP 切片 2：sing-box 配置生成＋CoreService 接线（2026-11-22）

- 新增 `lib/core/singbox_config.dart`（`SingboxConfigBuilder`）：从统一节点模型生成完整 sing-box 配置 JSON。DNS 客户端自生成新格式：DoH 双路（1.1.1.1 直连、dns.google 走代理）＋ DoT 8.8.8.8:853 兜底，只解析 IPv4（`strategy: ipv4_only`），不回落明文 UDP 53；`route.default_domain_resolver` 必填。route 规则按 panel-adapter.md §6.1.2 的域名清单：TikTok / 社交 / 流媒体 / 测 IP 走 Proxy，`.cn` 直连，其余直连。出站：节点出站＋selector `Proxy`（默认第一个直连节点）＋urltest `自动选择`＋direct＋block；重名节点加 ` (2)` 后缀；节点为空仍是合法空配置。Clash API（127.0.0.1:9090）预留给切片 3 的实时速率。
- 节点模型补两个字段（不然配置会缺东西）：`method`（SS 加密方式）、`wsHost`（WS Host 头），三个解析器都填上。
- 转不了的节点不静默丢弃也不静默降级：grpc 传输（模型没有 service_name）、缺 SS 加密方式、TUIC 账号拆不开的，都进 `skipped`（`名字：原因`），界面可提示；其余节点照常出配置。
- 新增 `lib/core/config_validator.dart`：插件内置的官方 sing-box 1.14 JSON Schema（纯离线）＋结构检查（legacy `address` 写法、tag 重复、`default_domain_resolver` 缺失、`strategy` 不是 ipv4_only 等）。
- `CoreService` 接线完成（`lib/core/singbox_core.dart`）：`applyNodes` 按“生成 → 校验 → 写盘 →（已运行时）重载”的顺序，校验失败不写文件、不调重载，旧配置继续跑；配置写插件的 `using_config.json`（原子写）；`start()` 要求先有配置（没有直接报错），首次启动自动建一个名为“哲学系”的本地档案（Android 启动要求 MMKV 里有已选档案）；`init()` 把磁盘上最后一份配置读回内存，App 重启后不用重新拉订阅也能启动。新增 `lib/core/core_provider.dart`（Riverpod 单例，切片 3 首页大开关用）。
- 插件接线结论（已核对 flutter_sing_box 3.1.0 源码，记进 `docs/api/plugin-decision.md`）：插件没有“设置配置”的 API，配置靠写 `using_config.json` 文件；`serviceReload()` 在插件里实现为重启（停＋起），换配置有短暂断开，不是无缝热重载。
- 真 1.14.4 二进制校验：生成的 4 份配置（面板 fixture 全协议、链接列表含 HY2、TUIC、空配置）`check -c` 与 `run`（3 秒启动冒烟）全部通过；legacy DNS 对照配置按预期被拒。**run 冒烟抓到两个真问题并已修**：① `detour: direct` 在 1.14.4 启动时被拒（"detour to an empty direct outbound makes no sense"），直连 DNS 与 DoT 不再写 detour；② `detour: proxy` 指向的出站 tag 不存在（面板 selector 叫 `Proxy`，大小写敏感），代理 DNS 的 detour 改成 `Proxy`；③ 节点为空时 `dns.google` 域名在启动时无人解析，空配置的代理 DNS 服务器改用 IP 8.8.8.8。**顺带发现面板 1.3.37 自身的问题**：面板下发的 sing-box JSON（detour direct＋小写 proxy）`check` 能过但 `run` 起不来，须面板侧修（见 `docs/api/panel-adapter.md` §6.1.1 补记）；客户端不受影响（客户端从不透传面板 DNS 段）。
- 测试：`flutter test` 65/65 全过（基线 38 个＋新增 27 个：配置生成 12、校验器 6、CoreService 9），`flutter analyze` 零问题。测试中抓到并修了一个真 bug：`CoreService.dispose()` 没取消插件状态流的订阅，dispose 后插件再推状态会往已关闭的控制器里写而抛错。
- 未做：首页大开关与流量三格（切片 3）、测速（切片 4）、真面板联调（等用户给测试订阅）、真机、APK、Win 构建。

### MVP 切片 4：节点页测速＋自动选节点（2026-11-23）

- 测速走 Clash API（`lib/core/clash_api_client.dart` 新增）：`GET /proxies/{name}/delay?url=<https://www.gstatic.com/generate_204>&timeout=5000`，200 且 `delay > 0` 才算成功，其余（404/503/0/连不上）一律返回 null 不抛错；切换走 `PUT /proxies/Proxy`（body `{"name": tag}`，204/200 成功）；`selectedProxy()` 读 `GET /proxies` 的 `now` 字段。**delay 接口只认 https**：上游源码 `experimental/clashapi/proxies.go` 的 `getProxyDelay` 里 `http://` 开头的 url 会被直接清空，所以测速地址必须用 `https://www.gstatic.com/generate_204`（配置里 urltest 组的 `http://` 自测不受影响）；超时按 16 位解析，超 32767 会 400，单节点超时定 5 秒。
- 节点模型加 `latencyFailed`（`lib/core/node_model.dart`）：测速失败与“未测速”区分开，失败节点标灰不丢。
- 配置生成（`lib/core/singbox_config.dart`）：`build()` 加 `selectedNodeName` 参数（指定 selector 默认；名字不在列表或节点被跳过时回落默认规则）；新增 `tagForNode()`（节点→配置 tag，重名加 ` (2)`，与 build 同一套去重；被跳过节点返回 null）与 `defaultNodeName()`（第一个直连节点，没有时第一个）。
- `CoreService` 加 `updateSelectorDefault(tag)`（`lib/core/singbox_core.dart`）：只改磁盘配置里 Proxy 的 `default` 字段，不校验、不重载；没有配置/没有 Proxy 组/tag 不在成员里返回 false 不写盘。`applyNodes()` 接 `selectedNodeName`。
- `NodesNotifier` 重写测速与选择（`lib/services/nodes_notifier.dart`）：`testAllSpeeds()`（核心未启动直接报“核心未启动，先在首页打开开关再测速”不发请求；4 路并发；被跳过节点不调接口直接标失败；逐批更新进度 `speedTestedCount/speedTestTotal`）；`autoSelect()`（没测过先测一轮，已有结果直接选；延迟相同直连优先再按列表顺序；全部失败不选、原因写清；选上后开自动选择开关）；`selectNode()`（核心在跑先调 API 切 selector，失败不切；再落盘默认选择；点一个节点＝核心切过去＋落盘，每次都走完，PUT 是幂等本地调用，不设“已是当前节点就短路”，避免配置重载后“记的是它、跑的不是它”）；后台 5 分钟重测定时器（懒启动，只在用户用过测速后才启动；仅 autoSelectEnabled＋已连接＋有节点＋不在测速中才测；新最快节点要比当前快 50ms 以上才切换；`ref.onDispose` 取消）。`refresh()` 保留仍在列表里的选中节点，不在了回落默认。
- 节点页（`lib/features/nodes/nodes_page.dart`）：一键测速（测速中显示“测速中 X/Y”且禁用）与自动选择两个按钮接线；`speedTestError` 横条与 `selectionReason` 常驻显示（不只 SnackBar）；失败节点标灰写“测速失败”；当前节点“使用中”角标且组内置顶；点一行选中该节点。
- 首页（`lib/features/home/home_page.dart`）：当前节点改认 `nodesState.selectedNode`（没选过仍按默认规则）；副标题显示测到的延迟/测速失败/未测速；大开关生成配置时带上 `selectedNodeName`。模式切换（`lib/services/routing_mode_notifier.dart`）：`setMode` 主调与回滚重写都带上 `selectedNodeName`，模式切换不把选过的节点换回默认。
- 测试里修了两个真坑：① 假服务器里对 `pathSegments`（已 percent 解码）再调 `Uri.decodeComponent`，会对 raw 中文名抛 `Illegal percent encoding in URI`（Dart 的 decodeComponent 不接受 raw 非 ASCII），导致 delay 请求挂 10 秒超时——`pathSegments` 直接用，不再二次解码（`subscription_parser.dart` 里已有同款 `_decodeComponentSafe`）；② `trafficSample` 超时测试的竞态：服务器 30 秒后才关响应，tearDown 强关时错误在测试结束后才冒出来、被算成“测试完成后失败”——改成服务器 500ms 后自己关响应、测试里等 1 秒再结束。
- 测试：`flutter test` 123/123 全过（基线 93＋新增 30：Clash API 延迟/切换组、配置生成 selector 组、CoreService `updateSelectorDefault` 组、测速 notifier 组、节点页组、首页组），`flutter analyze` 零问题。真 1.14.4 校验：生成的配置（Proxy default=日本-直连）`check` 过、`run` 冒烟起得来（Clash API 在 127.0.0.1:9090 监听）。
- 未核实：真面板联调（等用户给测试订阅）、真机、APK、Win 构建。**delay 接口成功路径在真机/真节点上尚未验过**：沙箱 MITM 拦截 sing-box 的 DoH 与对外 TLS，sing-box 内 DNS 与对外 TLS 全失败，拿不到成功的 `{"delay": N}`；但回环 204 服务器证明底层测量本身工作（urltest 组 history 出 5ms、3ms），成功路径靠 Dart 假服务器测试覆盖、行为按上游源码核对（200 返回 delay；404 未知出站；408 超时；503 测速失败；delay==0 视为失败）。一键测速要立即出数，不用 urltest 组 history 回退（只能等组内 5 分钟一轮）。
- 未做：我的页（切片 5）、设置页＋规则＋DNS 防泄漏（切片 6）、远程配置中心＋品牌替换（切片 7）、限流展示＋打包验收（切片 8）。

### MVP 切片 5：我的页（2026-11-23）

- 我的页（`lib/features/me/me_page.dart`，占位改成真实页）：账号区（已绑定显示订阅地址 host，未绑定显示“未登录（免登录模式）”）、订阅卡片（剩余流量大字 + 已用/总量 + 到期日 + “流量口径：仅中转”）、订阅更新卡（上次更新时间 + 手动刷新按钮）、公告卡、换绑订阅、退出登录。数据全部复用 `nodesProvider`，不重复拉订阅。
- 三格文案抽成公共函数（`lib/core/userinfo.dart` 新增 `usedTotalText` / `remainingText` / `expireText` / `formatDateTime`，首页改调同一套）：无头/缺字段显示“—”不显示 0，不限量写“不限量”，超量写“已超量”，直连流量不计入。
- 手动刷新：复用 `NodesNotifier.refresh()`；成功记一次时间并提示“订阅已更新”，失败原因（网络不通/订阅 404/令牌失效）在更新卡片里常驻显示，不静默失败。
- 每天自动更新一次，仅 Wi-Fi（`lib/services/subscription_auto_refresh.dart`，新增 `connectivity_plus 7.3.2` 依赖）：上次成功不到 24 小时不拉、不在 Wi-Fi 下不拉、未绑定不拉、失败不记时间；上次成功时间存 shared_preferences，重启也认；App 启动与我的页打开时各调一次（幂等）；手动刷新成功也算一次。
- 公告（`lib/services/announcement_service.dart`）：面板公开接口 `GET /api/v1/public-info` 的 `login_notice`，请求走订阅地址 origin，令牌绝不拼进去；拉不到返回上次缓存，没有缓存显示“暂无公告”。
- 换绑：弹窗粘贴新链接调 `bindAndRefresh`，错了原因显示在弹窗里、不关弹窗；退出登录：确认后调 `clear()` 清绑定与本地配置（面板侧用户不受影响）。
- 测试：`flutter test` 151/151 全过（基线 123＋新增 28：我的页 10、自动更新 7、公告 6、三格共享文案 5），`flutter analyze` 零问题。测试里修了一个真坑：ListView 下面的卡片在测试视口外不会构建，点之前要用 `scrollUntilVisible` 滚到可见（`ensureVisible` 找不到未构建的 widget）。未改 sing-box 配置生成逻辑，不用真 sing-box 冒烟。
- 未核实：真面板联调（等用户给测试订阅）、真机、APK、Win 构建；Wi-Fi 检测（connectivity_plus）在真机上尚未验过；公告接口经 Worker 域名是否通尚未验过（拉不到时回退缓存/“暂无公告”）。
- 未做：远程配置中心＋品牌替换（切片 7）、限流展示＋打包验收（切片 8）。

### MVP 切片 6：设置页＋模式与规则＋DNS 防泄漏（2026-11-23）

- 设置页（`lib/features/settings/settings_page.dart`，占位改成真实页，两层）：常用——分流模式三段式（与首页同一套 `RoutingModeNotifier`，改一处两处都变）、订阅自动更新开关（关掉后 App 启动与我的页打开时不再自动拉，手动刷新不受影响）、通知开关、语言（暂只简体中文，置灰）、开机自启（Windows 才显示）/ 后台保活（Android 才显示）；高级（默认折叠）——TUN 开关、DNS 配置查看、自定义规则、分应用代理（Android 专属，后续版本，置灰）、诊断（导出诊断包、连接检测）、清除缓存；关于——客户端版本 0.1.0、sing-box 核心版本、面板版本要求 ≥ 1.3.29、检查更新（随远程配置中心接入，切片 7；这里不假装已检查过）。
- 自定义规则（`lib/core/custom_rule.dart` + `lib/services/custom_rules_notifier.dart`）：一条规则 = 域名后缀 + 动作（走代理 / 直连）+ 开关，存 shared_preferences（JSON 列表，只含域名与动作）；域名规整（大小写、前导 `*.` / `.` 剥掉，带协议/路径/端口/空格/通配、单段顶级域拒绝）；规则插在内置规则前面（先命中先走，用户优先），DNS 映射同样在前（走代理的域名走 `dns-proxy`，直连的走 `dns-direct`），三种模式都生效（全局模式下自定义直连是唯一的例外口，直连模式下自定义代理是唯一的例外口）；没有节点时走代理的规则不进配置（没有 `Proxy` 组可指），直连的照常进；关闭的规则保留在列表里但不进配置。
- TUN 开关（`lib/services/settings_notifier.dart` 的 `tun` + `SingboxConfigBuilder.build` 的 `tunEnabled`）：开启后配置里加一条 `tun` 入站（tun0、mtu 9000、172.19.0.1/30、auto_route、strict_route、gvisor 栈）；设置页切换时有节点就立即重写配置（核心在跑时重载），写失败拨回原开关；没节点时只记偏好，下次生成配置时生效。开机自启 / 后台保活 / 通知开关只存偏好（系统级接线与推送功能后续版本接入，行内副标题写明，不让用户以为点了就有用）。
- DNS 防泄漏（设置页可查看、不可关闭）：DNS 摘要由 `SingboxConfigBuilder.dnsSummary` 一处出（DoH 1.1.1.1 直连、DoH dns.google 经代理、DoT 8.8.8.8:853 兜底、仅 IPv4、不回落明文 UDP 53、防泄漏已开启不可关闭），设置页直接渲染这份，不另写一份文案。DNS 本身沿用切片 2 的形状，没改。
- 诊断（`lib/services/diagnostics_service.dart`）：导出诊断包是纯文本（客户端版本、系统版本、核心版本与状态、模式、订阅是否绑定、节点数、当前节点名、延迟、DNS 摘要、TUN 与自定义规则数、最近错误），输入结构里根本没有订阅链接、令牌与节点地址三样，想塞也塞不进来；连接检测只查本机两件事（核心在跑没跑、Clash API 127.0.0.1:9090 通不通），不发外网请求；清除缓存只清已测的节点延迟结果（`NodesNotifier.clearSpeedResults`），节点列表与配置不动。
- 接线：`CoreService.applyNodes` 加 `customRules` 与 `tunEnabled` 参数（默认空/关，老调用不受影响）；首页大开关与模式切换（成功与回滚两路）都把设置页的规则与 TUN 带进配置；订阅自动更新入口先读设置开关。
- 测试：`flutter test` 185/185 全过（基线 151＋新增 34：自定义规则 13、诊断 5、配置生成补 4、设置页 12），`flutter analyze` 零问题。真 1.14.4 校验：6 份配置（规则/全局/直连 × 有节点/空配置，带自定义规则；另 2 份 TUN 开启）`check` 全过；`run` 冒烟 4 份（TUN 关闭的 4 份）均起得来，Clash API 返回版本、无 FATAL/ERROR；生成配置抽查：自定义规则在 route 与 DNS 规则最前面、动作映射对、DNS 三台服务器 detour 与 server 设置与 1.3.37/1.3.38 教训一致（直连 DNS 与 DoT 不写 detour，代理 DNS detour 是大写 `Proxy`）。TUN 开启的配置只做了 `check`（建 TUN 设备要权限，真机再验）。测试里修了两个真问题：① 自定义规则 id 只用毫秒时间戳时，同毫秒内建的两条规则 id 相同、删一条会把两条都删掉——改成微秒时间戳 + 自增序号；② widget 测试体是 fake-async 区，裸 `await` 真实 IO（读文件、`SharedPreferences.getInstance()`）会死锁——真实 IO 一律包进 `tester.runAsync`（首页测试的 tapSwitch 同款做法）。
- 未核实：真面板联调（等用户给测试订阅）、真机、APK、Win 构建；TUN 在真机上是否起得来尚未验过（只做了 `check`）；Wi-Fi 检测与公告经 Worker 域名同切片 5。
- 未做：远程配置中心＋品牌替换（切片 7）、限流展示＋打包验收（切片 8）。

### MVP 切片 7：远程配置中心＋品牌远程替换（2026-11-23）

- 远程配置中心（`lib/services/remote_config_service.dart`，阶段 0 占位改成真实实现；新增 `lib/brand/remote_config.dart` + `lib/brand/remote_config_keys.dart` + `lib/services/remote_config_notifier.dart`）：三地址链按顺序拉（超时 10 秒/个）——面板 `https://<panel_domain>/client-config.json`（方案 A，须面板新增公开只读接口，待拍板 D10；面板域名取自本地缓存，example.com 占位地址跳过）、Worker 直出 `https://cc.jiankong.cf/client-config.json`（方案 B，须 Worker 加路由）、GitHub Raw `https://raw.githubusercontent.com/nbbk/zhexuexi-client/main/client-config.json`（方案 C）；第一个验签通过且版本比缓存新的就用，存本地缓存（最后一份好配置，shared_preferences `remote_config_cache`，读缓存时重新验签）；全部失败用本地缓存，首页提示“配置中心暂时连不上，正在用上次的配置”；全新安装首次就失败用包内默认值，首页提示“首次启动需要联网拉取配置”并给重试按钮。
- Ed25519 验签（新增 `cryptography 2.9.0` 依赖）：信封是除 `signature` 外的全部内容做规范 JSON（key 排序、无空格，Dart `canonicalJson` 与签名工具的 Python `json.dumps(sort_keys=True, separators)` 逐字节一致）后签名；公钥编译进客户端（2026-11-23 生成，`lib/brand/remote_config_keys.dart`），私钥只在离线处保管，绝不进仓库；验签失败的配置一律不用，继续试下一个地址；只接受比本地缓存新的版本，不回退；传输层一律 HTTPS，HTTP 直接拒绝（本机回环地址除外，只给本地假服务器测试用）。
- 品牌远程替换：应用名、主色、强调色、Logo 地址、客服链接、订阅地址、面板域名、公告、功能开关走远程配置；启动时先读缓存立刻生效，后台拉到新版就换上，界面跟着变，不用重装、不用重新打包。订阅地址换了下次订阅更新生效；旧地址 404 时先拉远程配置，再按“主订阅地址 → 备用地址”重试一次（令牌不变、只换地址），重试成功节点页顶部显示“订阅地址已变，已自动切换到新地址”，新地址也拉不到才报原错、本地绑定不动。
- 接线：设置页“检查更新”接通（拉到新版报“已更新到配置 vN”，已是最新报版本，拉不到报“正在用上次的配置”，关于里加“远程配置版本”一行）；公告优先用远程配置里的 `announcement`，没有再走面板 public-info；强制更新（`force_update` + `min_app_version`，只用于旧版解析不了新订阅格式这种真断裂场景）：当前版本低于最低版本时首页大开关拦住、弹升级说明，下载地址随打包验收（切片 8）接入。
- 签名工具与文档：`tools/remote-config/sign.py`（generate-key / pubkey / sign / verify，只依赖 Python 标准库 + openssl；`--bump` 沿用上一份信封的版本号 +1）+ `tools/remote-config/README.md`（密钥保管与三地址发布步骤、换域名操作清单）；契约文档 `docs/api/remote-config.md`（信封格式、签名规则、地址链、版本规则与缓存、订阅地址换了之后的行为；面板接口与 Worker 路由今天还没接，只有 GitHub Raw 这条路是发布方现在就能走通的）。
- 测试：`flutter test` 208/208 全过（基线 185＋新增 23：远程配置 22、设置页检查更新 1），`flutter analyze` 零问题。关键覆盖：规范 JSON 与 Python 逐字节一致、临时密钥对签验往返、真密钥 fixture（`test/fixtures/remote_config_v1.json`，用 sign.py + 真私钥签、openssl 验过，Dart 用编译进客户端的公钥验签通过，改一个字就不过）、地址链顺序与验签失败跳过、版本不回退、缓存 round-trip 与坏缓存清除、404 重试成功/失败/备用地址三条、远程公告优先、强制更新判定、设置页检查更新两种结果。测试里又踩一遍老坑：testWidgets 体里裸 `await` 真实文件 IO 会死锁，读 fixture 必须包进 `tester.runAsync`。未改 sing-box 配置生成逻辑，不用真 sing-box 冒烟。
- 未核实：真面板联调（等用户给测试订阅）、真机、APK、Win 构建；远程配置中心真端（面板接口 D10 未拍板、Worker 路由未加，GitHub Raw 的 client-config.json 文件尚未发布）、品牌替换真机效果。密钥事故见切片 8：切片 7 的私钥只放 /tmp，2026-11-23 03:05 查实已被清空丢了，已在切片 8 轮换密钥对。
- 未做：限流展示＋打包验收（切片 8）。

### MVP 切片 8：流量限流展示＋打包验收（2026-11-23）

- 密钥轮换（切片 7 遗留事故）：切片 7 的 Ed25519 私钥只放在 /tmp（`/tmp/zhexuexi-remote-config-private.pem`），2026-11-23 03:05 查实 /tmp 已被清空、全盘搜不到私钥，已编译进客户端的旧公钥再也签不出能用的配置。本片用 `tools/remote-config/sign.py generate-key` 生成新密钥对：新公钥 `RR7Xm49vs+h18Ny8QLQZLjGkoqZHAoGr+oxbYQ087tE=` 编译进 `lib/brand/remote_config_keys.dart`，新私钥存 `~/workspace/user/remote-config-private-key.pem`（600 权限，持久目录，绝不进仓库）；`test/fixtures/remote_config_v1.json` 用新私钥重签（openssl 验过）；`tools/remote-config/README.md` 与 `sign.py` 里的保管路径改成持久路径并注明“不要放 /tmp，会被清掉”。用户还须自己再存一份离线备份。
- 流量限流展示（`lib/core/userinfo.dart` 新增 `trafficLimitStatus` / `trafficLimitText`，只按 userinfo 头里已有的数判断）：已用 ≥80% 且未超量显示“已用 N%，接近限额，超量后节点可能停用”；已用完 / 已超量显示“已超量：面板可能已停用该订阅，节点连不上时请联系管理员”（只说“可能”，停用状态本身客户端看不到，不写成定论）；不限量、没拉到用量、已用未知时不显示。我的页订阅卡片加进度条 + 状态文案，首页三格下方加同一状态行；口径文案写明“限流只按中转流量算，直连不限流（节点侧按人计量未上线）”——A 线 Phase 1 未通过，直连流量展示的前提不满足，界面写明“仅中转”。
- 打包验收：远程配置顶层加 `download_url` 字段（`RemoteConfig.downloadUrl`，`fromJson`/`toJson` round-trip，契约见 `docs/api/remote-config.md`）；强制更新弹窗显示成可复制的文本（不引 url_launcher），配置里没给时只说明原因、不写地址；`test/fixtures/remote_config_v1.json` 加 `download_url` 并用新私钥重签。新增 `docs/release-checklist.md`（打包前检查、打 tag 走 CI、签名 Secrets、下载页与远程配置、回滚、发布记录）与首份发布记录 `docs/releases/v0.1.0-mvp.md`（按 DEV-PLAN §6.3，发布提交 SHA 推仓后补记）。CI（`.github/workflows/build.yml`，阶段 0 已接线，打 tag `v*` 编 Windows exe + Android APK）本次未改，首次跑须验证。
- 测试：`flutter test` 225/225 全过（基线 208＋新增 17：限流状态 7、download_url 2、我的页限流展示 4、首页状态行与升级弹窗 4），`flutter analyze` 零问题。未改 sing-box 配置生成逻辑，不用真 sing-box 冒烟。
- 未核实：真面板联调（等用户给测试订阅）、真机、APK 与 Win 包的真机安装、CI 首次跑（两 job 是否都绿、产物是否可用）、远程配置中心真端、品牌替换真机效果；TUN 真机、Wi-Fi 检测真机、公告经 Worker 域名、delay 成功路径真机同前。
- MVP 8 片至此全部完成。下一件（主线顺序）：香港plus 开 HTTPS。

### MVP 切片 9：账号密码登录页（2026-11-23，MVP 补片）

- 账号密码登录（DEV-PLAN §10.2，补片：MVP 8 片只做了免登录，账号登录没进任何一片）：我的页点“账号登录”进登录页，输面板账号 + 密码，登录后自动绑定该账号名下的订阅；两种方式对应同一个面板用户、同一份流量与到期。
- 契约文档 `docs/api/client-login.md`（先行制定，面板侧照着实现）：`POST https://<面板域名>:<端口>/api/v1/client/login`，请求体 `{username, password}`，成功返回会话令牌 `token` + `username` + 该账号的订阅链接 `subscription_url`（选填）+ `expires_at`（选填）；失败按状态码映射（401 账号或密码不对、404 面板版本太旧没有登录接口、429 请求太频繁、5xx 面板出错）；端口段 9870–9880、默认 9876，探测顺序是记住的端口 → 9876 → 9870→9880 跳过已试过的，收到任何 HTTP 响应即为通并记住该端口，只有连接失败 / 超时 / 证书校验失败才换下一个端口，11 个全不通才报“面板连接不上”；会话令牌只鉴权 `/api/v1/client/*`，不放行管理接口；登录时订阅链接拉取失败回滚本次登录（删会话令牌、恢复登录前的订阅绑定，不留半登录态）。
- 客户端实现：`lib/services/auth_service.dart`（登录请求 + 端口探测 + 会话令牌存系统密钥库、用户名/记住的端口/上次填的域名存 shared_preferences，绝不存明文密码；域名归一化去协议端口路径）、`lib/services/auth_notifier.dart`（登录编排：登录成功后走现有绑定流程绑该账号的订阅，失败回滚；退出登录只清会话，订阅与节点不动）、`lib/features/auth/login_page.dart`（面板域名 + 账号 + 密码三框、密码可见切换、加载态防重复点、失败原因常驻显示在页内、域名默认填上次填过的否则填远程配置 panelDomain、占位域名时留空提示“面板地址未配置”）、我的页接线（未登录显示“账号登录”入口、已登录账号区显示账号名、“退出登录”按 §10.2 分两路）。
- 测试：`flutter test` 254/254 全过（基线 225＋新增 29：AuthService 16、登录页 7、我的页接线 4、公告测试修 2 处视口问题），`flutter analyze` 零问题。关键覆盖：探测顺序（无记住/记住 9873/记住 9876/记住段外）、9876 不通轮询到 9870、记住的端口优先、401 不再试其它端口、404/429/全不通/200 缺 token/200 非 JSON、账号下无订阅、登出清令牌留端口、登录页加载态与成功 pop、我的页两路退出。测试里又踩一遍老坑：登录入口卡片把 ListView 撑长，公告卡与退出登录卡滑出测试视口不构建，断言前要 `scrollUntilVisible`。未改订阅解析与 sing-box 配置生成逻辑，不用真 sing-box 冒烟。
- 未核实：面板侧接口不存在（面板现只监听 11111 一个端口），真面板联调、真机、APK 与 Win 包的真机安装、CI 首次跑、端口探测真机效果均未验。下一件（主线顺序）：香港plus 开 HTTPS。

### 切片 10：订阅全链路客户端适配——REALITY / AnyTLS / SOCKS5＋同节点 fallback 组（2026-11-25）

- 解析（`lib/services/subscription_parser.dart`）：VLESS 链接加 REALITY 参数（`pbk`/`sid`/`sni`/`fp`/`flow`，按查询参数解析、不依赖顺序，`encryption=none` 有无都能解；`security=reality` 缺 `pbk` 时解析失败、不静默降级成普通 TLS）、AnyTLS 链接（`anytls://<uuid>@host:port?sni=<域名>`，password 就是用户 UUID）、SOCKS5 链接（`socks5://<用户名>:<密码>@host:port`，用户名进 `Node.username`、密码进 `uuidOrPassword`，缺一半解析失败）。sing-box JSON 与 Clash YAML 两路同步补齐（REALITY 的 `tls.reality`/`reality-opts`＋`utls.fingerprint`/`fingerprint`＋`flow`、AnyTLS 的 `password`＋`sni`/`server_name`、SOCKS5 的 `username`/`password`；AnyTLS 恒为 TLS，没写 tls 字段也不标明文）。节点模型（`lib/core/node_model.dart`）新增 `anytls`/`socks5` 协议与 `username`/`realityPublicKey`/`realityShortId`/`fingerprint`/`flow` 字段。XHTTP 不生成出站（面板不下发，客户端也不处理）；HY2/TUIC 本次不动。
- 配置生成（`lib/core/singbox_config.dart`）：VLESS＋REALITY 出站按实施方案 §8.2 一字不差写 `tls.reality` 块（`server_name`＋`utls.fingerprint` 缺省 `chrome`＋`reality{public_key, short_id}`），`flow` 有就写；AnyTLS 出站（`tls{enabled, server_name}`）；SOCKS5 出站（`type: socks`、`version: "5"`、用户名＋密码，缺用户名跳过并给出原因）。同节点多入站 fallback 组：备注名 `<节点名>-<入站 tag>` 归组（入站 tag 以后端 tag 为准），≥2 个入站的组出一个 urltest 组（组名就是节点名，成员是各入站出站 tag），selector 里该节点只占组 tag 一位、默认就是组 tag，组内由 urltest 健康检查自动切入站；单个入站的节点不成组；'自动选择' 仍列全部节点自己的 tag；测速仍用节点自己的出站 tag（`tagForNode` 不变）。
- 口径文案（用户 2026-11-25 00:19 拍板，随切片 10 做）：我的页限流口径那句改成“限流按全部节点流量算”，去掉“仅中转、直连不限流”。只改这一处；首页流量口径“仅中转”三格与说明按任务范围未动（见下“已知出入”）；面板 userinfo 不动。
- 测试：`flutter test` 268/268 全过（基线 254＋新增 14：解析 7、配置生成 7、我的页口径断言随文案改 1 处），`flutter analyze` 零问题。关键覆盖：契约 base64 订阅解析 3 节点 0 失败、契约 plain 三行、REALITY 参数乱序＋无 `encryption=none`、缺 `pbk` 失败、SOCKS5 缺账号失败、sing-box JSON 与 Clash YAML 三路解析、契约三出站形状逐字比对、urltest 组名与成员、selector 只列组 tag、单入站不成组、混排顺序与 `selectedNodeName` 落组 tag、指纹缺省 `chrome`、SOCKS5 缺用户名跳过。真 sing-box 1.14.4 冒烟：契约订阅生成的配置 `check` 过、`run` 起来（Clash API 报 `sing-box 1.14.4`），urltest 对三个出站都发起了健康检查。
- 已知出入：契约文件末尾写“限流口径文案本次不改（§8.6 条件未满足）”，与任务书的用户决定（2026-11-25 00:19，随切片 10 取消）冲突，以任务书为准改了文案；首页“流量口径：仅中转”三格与说明仍是旧口径，与我的页新文案不一致，任务范围只改一处，故未动，待用户另定。§8.6 边界：口径已按用户决定取消，实际计量覆盖以后端节点为准，传统落地（非后端节点）的直连流量面板仍数不到，是 A 方案的已知缺口，不在切片 10 范围内。
- 未核实：真机解析＋连通、自动切换真机（停掉一个入站后切到同节点另一个入站并恢复上网）、APK/Win 打包、CI 首次跑、远程配置真端、面板侧订阅渲染与本客户端的联调（面板渲染须与契约逐字一致）。

### 多订阅＋整体风格重构＋主题注册表（2026-11-25）

- 多订阅（`lib/services/subscription_store.dart`、`lib/services/subscriptions_notifier.dart`、`lib/features/nodes/subscriptions_page.dart`）：订阅从单个 URL 改成列表。主订阅（自家面板）不动现有存储（base URL 仍在 SharedPreferences `subscription_base_url`，令牌仍在 flutter_secure_storage，远程配置 `updateBaseUrl` 与 404 重试一字不改）；手动加的订阅整条 JSON 存 flutter_secure_storage（键 `custom_subscriptions`，不进 SharedPreferences）；老单个订阅就是主订阅，不搬数据、不丢绑定。手动加的默认名取 host、可改名，校验只要求合法 http(s) URL、不要求令牌以 `sub_` 开头。管理入口在节点页（粘贴入口附近「管理订阅」按钮）：列表（名字、host、启用开关、节点数、流量/到期摘要、上次刷新/报错）＋添加＋删除＋改名＋启用/停用＋单个/全部刷新；删除与停用二次确认并讲清后果；主订阅只给改名/启用/刷新，不给删除（解绑走现有退出登录/换绑）。
- 拉取与合并（`lib/services/nodes_notifier.dart`）：`refresh` 并行拉全部已启用订阅（`Future.wait` 各自 try/catch），一条失败只记该条错误，有任一条成功就显示合并节点，全部失败才报错误。合并按订阅顺序拼接（主订阅在前），按节点内容去重只留第一条（`Node.dedupKey`：protocol＋address＋port＋uuidOrPassword＋sni＋transport＋wsPath＋method＋realityPublicKey＋flow＋username＋alpn＋congestionControl，不含名字）；`Node` 加 `subscriptionId`/`subscriptionName`，节点页每条显示来源小 chip，不分组，搜索与测速逻辑不动。`NodesState` 保留单个 `userinfo`（= 主订阅的，首页/我的页继续用），新增 `subscriptionSummaries`（每条含 id、名字、是否主订阅、启用、节点数、userinfo、错误、上次更新）；没有 userinfo 头的显示「—」。远程配置（subscriptionUrl＋backupUrls）仍是主订阅，404 重试只针对主订阅，手动加的不参与。
- 单个测试（`NodesNotifier.testSingleSpeed`）：节点行延迟芯片可点，点一下只测这一个节点（测速中芯片转圈、测完显示数字与颜色，失败标灰）；核心未启动时给和一键测速一样的提示；不影响其他行、不整表重排；与一键测速互斥（一键测速进行中时单个点不了）。
- 整体风格（用户 2026-11-25 定）：苹果毛玻璃卡片（`lib/widgets/glass_card.dart`：半透明＋背景模糊＋细边框＋柔和阴影）、白天/夜晚模式（设置页切换，持久化）、大电源开关圆形深蓝渐变＋呼吸动效（`lib/widgets/power_button.dart`）。配色从品牌 Logo 取（墨蓝 #0A1E36、次深蓝 #10263F、香槟金 #C2A15C、淡金 #D8C08A、白天底象牙白 #FAF7F0、夜晚底 #070F1C、次要文字蓝灰 #5C6B7A），金色只作细线点缀，不铺大面积，紫色/粉色渐变已去掉。电源按钮中心不用传统电源图标 ⏻，用 Logo 信号弧＋金色实心哲人侧脸（v1 定稿，`PowerButtonIcon`，图标由参数传入、可替换）；开是深蓝渐变＋呼吸＋光晕＋亮色图标，关是灰色＋无动效＋暗色图标，切换 200–300ms 平滑过渡。首页状态文案写死：未连接「静候连接 · 轻触开启」，已连接「运行中 · 已连接 HH:MM:SS」，连接中「正在连接…」、断开中「正在断开…」、失败「连接失败，轻触重试」。动效统一 200–300ms（`lib/core/app_motion.dart`：页面淡入滑动 250ms、按压 200ms、列表 250ms、状态 250ms）；按钮图标统一 Material Icons outlined 细线型；节点列表每条毛玻璃卡片＋来源 chip＋延迟＋清晰选中态（边框高亮/背景加深/选中图标），切换 200–300ms 平滑过渡。多端同一套组件与主题，不写 `Platform.isIOS/isAndroid/isWindows` 样式分支。
- 主题系统（用户 2026-11-25 拍板）：主题做成可切换的注册表（`lib/core/app_theme.dart`：`AppThemeTokens` 含全部颜色 token、`AppThemeDefinition`、`AppThemes` 注册表，现注册白天/夜晚两档，默认白天；`lib/services/theme_notifier.dart` 存主题 id 字符串，键 `app_theme_id`，`main.dart` 按 id 取 `themeData`）。页面代码只读当前主题的 token，不写死色值；新增主题只加一个主题定义，不用改页面。切换入口在设置页，切换后全端生效、持久化保存。后面再加更多风格主题是下一步的事。
- 客户端侧缺口（面板 1.4.23 核对时发现，顺手同批补）：sing-box/Clash 订阅解析丢 HY2/TUIC（`_nodeFromSingboxOutbound` 与 `_nodeFromClashProxy` 里 `uuidOrPassword` switch 没有这两支，走到 `_ => null` 整条被丢；两处“HY2/TUIC 在这里会被面板跳过”的注释已失效，1.4.23 起面板不再跳过）。补法：switch 加分支（HY2 凭证就是 password；TUIC 的 uuid＋password 拼回 `uuid:password`，缺一半丢掉；HY2/TUIC 恒为 TLS、走 UDP）。`Node` 加 `alpn` 与 `congestionControl` 字段：链接解析从 HY2/TUIC 链接里取（HY2 `alpn=h3`、TUIC `congestion_control=bbr`＋`alpn=h3`），sing-box/Clash 解析从 `tls.alpn` / `alpn` 与 `congestion_control` / `congestion-controller` 取；配置生成写回去（`_tlsObject` 写 `alpn: [..]`，TUIC 出站写 `congestion_control`）；去重键也含这两个字段；多订阅合并透传不丢。
- 测试：`flutter test` 314/314 全过（基线 268＋新增 46：多订阅 22、单个测试 5、风格基础 12、HY2/TUIC 解析与生成 6、设置页主题切换 1），`flutter analyze` 零问题。关键覆盖：多订阅添加/删除/改名/启用停用、老单个订阅平滑成主订阅、合并去重（主订阅优先）、来源标签、各自 userinfo、主订阅远程配置不受影响、一条订阅失败不影响其他条、延迟芯片点测与转圈、主题注册表与持久化、毛玻璃卡片与电源开关开/关态、HY2/TUIC sing-box/Clash/链接三路解析不丢、alpn 与 congestion_control 解析与生成都不丢。真 sing-box 1.14.4 冒烟：含 HY2（tls.alpn `["h3"]`）＋TUIC（`congestion_control: "bbr"`＋tls.alpn `["h3"]`）的生成配置 `check` 过、`run` 起来。测试里踩的坑：`refresh()` 改走订阅列表后，普通 `test()` 里读 SharedPreferences/安全存储要先有 binding 与 mock（speed_test 与 remote_config 的 404 组补了 `subscriptionStoreProvider` 假存储覆盖；speed_test 的假 Clash API 要走真 HTTP，`TestWidgetsFlutterBinding.ensureInitialized()` 后须把 `HttpOverrides.global` 置空，不然 binding 把 HttpClient 换成永远 400 的假实现；测速桩的五个节点原来同地址＋同 UUID，按内容去重只剩 2 条，桩节点改成不同地址）。
- 未核实：真机、APK/Win 打包、CI 首次跑、远程配置真端、哲人侧脸实心图标终稿（现为金色实心脸＋信号弧，待 UI 评审）。

### UI 优化落地：多端导航＋设计 token＋Lucide＋剩余动效＋哲人侧脸终稿（2026-11-25）

- 多端导航（`lib/widgets/app_shell.dart`，`main.dart` 改用它）：宽度断点 700（`AppTokens.navBreakpoint`）分端，窄屏手机底部导航栏、宽屏桌面左侧导航栏（`NavigationRail`，顶上放包内 Logo `assets/logo/logo.png`），四 tab（首页/节点/我的/设置）定义共用一份，页面内容同一套组件；用宽度断点、不用平台分支，桌面窗口拉窄了也能用底部栏。
- 设计 token（`lib/core/app_tokens.dart`）：圆角 10/12/16/28、间距 8/12/16、图标四档 16/20/24/32（线宽 1.5/1.75/2/2.25）、导航断点 700、节点行高 64、列表缓存 500；各页面只用 token（home/me/settings/subscriptions/login/nodes 六页共 100 余处写死数值迁完）。2/4px 微间隙与 4px chip 圆角、6/2 chip 内边距在 token 下限之下，有意保留字面量。`glass_card.dart` 默认圆角改走 `radiusLarge`。
- 图标统一 Lucide（`flutter_lucide 1.79.0`、`animations 3.0.0` 新依赖，`cupertino_ui 1.1.7` 因 Flutter 3.50 废弃 `flutter/cupertino.dart` 而补为直接依赖）：`lib/widgets/app_icon.dart`（`AppIcon`＋`AppIcons` 映射表，26 个，flutter_lucide 1.x 用 snake_case，如 `house`/`circle_check`/`eye_closed`，字体族 `lucide`）；85 处 `Icons.*`→`AppIcons.*`、`Icon(`→`AppIcon(` 迁移完，lib 里无 `Icons.` 残留；大按钮与 Logo 例外用品牌符号。弹窗全迁到 `showAppDialog`（淡入＋缩放 0.96→1，350ms），页面跳转全走 `appPageRoute`。
- 剩余动效（`lib/core/app_motion.dart`）：页面切换 300ms（淡入＋轻微右滑；iOS 走 `CupertinoPageRoute` 子类 `_FadeSlideCupertinoRoute`，转场同样 300ms、保留原生右滑返回手势）、列表入场 250ms/项间隔 80ms（只首次，行按 key 复用不重播）、节点进详情 450ms（`OpenContainer`，点箭头只进详情、不选中）、卡片展开/弹窗 350ms；跟随系统减弱动态（`MediaQuery.disableAnimations` 时 `effective()` 归零，呼吸与逐项入场都停）。节点详情页新建（`lib/features/nodes/node_detail_page.dart`：地址/协议/延迟/来源订阅/明文信息行＋“设为当前节点”＋单测，易变数据用 select 读）。
- 性能红线：节点列表 `CustomScrollView`＋`SliverFixedExtentList`（行高 64）＋`scrollCacheExtent` 500px（Flutter 3.41 起 `cacheExtent` 废弃，改 `ScrollCacheExtent.pixels(500)`）；测速逐条更新（行内 select 只重建该行，不整表重建）。`_NodeRow` 易变数据用 select 读，同 dedupKey 多节点时优先取同名那条；延迟格式沿用旧契约 `86ms`（无空格）。
- 哲人侧脸终稿（`lib/widgets/power_button.dart` 的 `SignalPhilosopherPainter` 按 Logo v1 重画，`PowerButtonIcon` 加 `isOn`/`animation` 参数）：金色实心脸剪影（眉眼 evenOdd 镂空）、三股填充胡须、月桂枝（茎＋7 片填充椭圆叶）、脸右侧三道信号弧（弧心 (0.59,0.48)、半径 0.13/0.24/0.34、起角 -1.22 扫角 2.44、比脸线细一档 0.55×）；开时弧光逐圈亮起（每道错开 1/3 呼吸周期）、关时只剩淡轮廓（脸 0.35、弧 0.25）、减弱动态时三道全亮。2026-11-26 0.1.2 由旧线条版重画为实心版（旧几何：描边单线脸＋三片叶脉线＋弧心 (0.72,0.47) 半径 0.11/0.18/0.25，作废）。渲染预览核过：120px 大图侧脸（额头—鼻尖—胡须）能认出、三道弧清晰分开；48px 真实尺寸下是抽象品牌标记＋清晰信号弧，月桂是头顶一小簇——终稿等用户在真机上看。
- 测试：`flutter test` 330/330 全过（基线 314＋新增 16：`test/ui_optimization_test.dart`：token 取值、窄屏底部栏/宽屏左侧栏＋切 tab、Lucide 字体、动效时长与减弱动态归零、appPageRoute 两档、节点详情页渲染与设为当前节点、减弱动态时行直接显示、哲人图标字段与 shouldRepaint；另 `app_style_test` 的 250ms 断言随页面时长改 300ms，`widget_test` 视口改 390 宽走手机底部栏，`login_page_test` 的眼睛图标改找 `AppIcons.eye`），`flutter analyze` 零问题。修回归 3 处（节点页重写丢的“86ms/使用中”显示：延迟格式空格、dedupKey 撞 key；登录页测试的 Material 眼睛码点）。`dart format` 只跑了本批 18 个文件。
- 未核实：真机、APK/Win 打包、CI 首次跑、远程配置真端、哲人侧脸终稿（等用户真机看）。

### v0.1.23 订阅分组组头更新＋主订阅改名＋订阅管理页编辑菜单（2026-11-29）

- 节点页每组组头加“更新订阅”按钮（用户拍板）：组头右侧“测速”按钮左边一个“更新”按钮（小尺寸、描边、金色系，与“测速”同一套样式，刷新图标＋“更新”文案），只在订阅分组组头出现（手动单节点组与未分组组没有可刷新的订阅，不显示）。点它只重拉该组对应的那一条订阅（现成 `NodesNotifier.refreshSubscription`／`SubscriptionsNotifier.refreshOne`，其余用缓存重建）；更新中按钮变“更新中…”并禁用，更新期间该组测速按钮也禁用，测速中时更新按钮也禁用（互斥）；点它不触发展开/收起；成功后节点列表自动更新、底部“上次更新”跟着变（同一份 `lastUpdated`），失败弹 SnackBar（复用订阅管理页单个刷新的提示写法）。Windows 宽屏与安卓同一套 `_GroupHeader`（`app_shell` 只分导航容器、页面内容同一套组件），不用另写，CI 的 Windows 构建覆盖。
- 主订阅默认显示名“自家面板”→“主订阅”（用户拍板）：`SubscriptionEntry.primaryDefaultName` 改成“主订阅”；已绑定的用户也跟着变——`listSubscriptions` 加载时归一化，存值为空或等于旧默认名“自家面板”时按新默认名显示（只读不写回），用户自己改过的名字一律不动；管理页空态提示“或在节点页绑定主订阅。”同步改。
- 订阅管理页编辑订阅链接＋名称（用户拍板）：每条手动导入的订阅可改链接和名字（编辑弹窗两个字段都能改；链接必填、沿用加订阅时的同一套校验——格式、与别的订阅重复时提示；名称沿用改名规则）。`SubscriptionStore.updateCustom(id, url, name)`（校验不过返回原因、没保存）＋`SubscriptionsNotifier.edit`。保存后自动重拉一次该订阅（现成 `refreshOne`），节点列表跟着更新；重拉失败弹提示说明原因，但新链接保留（不静默回滚）。主订阅只给改名、不给改链接（主订阅链接由登录绑定管理：登录成功后 `subscriptionUrl` 写进存储，下次登录会重写，手动改了会被覆盖、改令牌直接断绑定）。
- 订阅管理页每条订阅一键复制订阅链接（用户拍板）：点一下复制该条订阅的链接到剪贴板，弹 SnackBar“已复制”（照设置页诊断包的写法）；主订阅也给（只读操作，不改绑定）；编辑弹窗的链接输入框里也有复制小按钮（suffixIcon）。
- 订阅管理页操作区改成“编辑”按钮＋弹出菜单（用户拍板，最终做法）：每条订阅留两个按钮——现有的“刷新”按钮位置、样式、行为一字不动，加一个“编辑”按钮（铅笔图标＋“编辑”文案，与原来那排按钮同一套样式）；点“编辑”弹出 `PopupMenuButton` 菜单：手动加的订阅三项（编辑订阅／复制链接／删除订阅），主订阅两项（改名／复制链接，没有删除、没有编辑订阅）。删除仍弹确认框（“删除后节点不再显示，订阅链接也会一起删掉”那句保留）。节点页组头那个“更新”按钮不动（用户先要的快捷入口）。
- 升版：`pubspec.yaml` `0.1.22+23` → `0.1.23+24`（arm64 versionCode 2024）、`lib/brand/remote_config.dart` `appVersion` → `0.1.23`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **701/701 全过**（0.1.22 的 687＋本版新增 14 项：组头更新 5、主订阅改名迁移 2、改链接 1、单条刷新 1、管理页 widget 1、订阅管理页菜单／编辑／复制 5，另 home_page_test 12 处文案随改名同步；日志 `~/workspace/031-invest/flutter-test-042.log`），`flutter analyze lib test` 零问题。关键覆盖：组头更新（只订阅组有、点后只刷该组 id、不触发展开/收起、更新中“更新中…”且测速禁用、测速中更新禁用、失败弹提示）、主订阅改名迁移（存过旧默认名→“主订阅”、自定义名不动）、改链接（保存后重拉、空链接/格式错/重复/空名不保存并提示、主订阅拒改）、菜单（主订阅两项、手动加的三项、复制后剪贴板内容与提示、刷新按钮仍在原位可用）、单条刷新（只拉该条、其余用缓存、列表跟着变）。
- 未核实：真机（组头更新按钮真机手感、编辑弹窗与菜单在真机上的表现）、APK/Win 打包真机安装。

### v0.1.24 订阅拉取失败给人话提示（六项优化第 ④ 项，2026-11-30）

- 订阅拉取失败不再只显示原始报错，按失败原因给人话提示（面板 1.4.54 同版）：404/410 →「订阅链接已失效，请重新导入最新链接，或联系管理员在面板里轮换一次」（kind 不变：404 仍是 invalid，410 仍是 retired；410 旧文案“该订阅已退场，请使用订阅用户的新订阅链接”改为同一句——退场订阅的用户同样要重新导入新链接或找管理员轮换）；401 → 新增 kind `unauthorized`，提示「订阅令牌不对，请重新导入链接」（401 此前落入 default 被误报成网络问题）；网络／超时／未列出状态码 →「网络不通，稍后重试」（旧文案“网络不通，请检查网络后重试”同步改，含 `nodes_notifier.dart` 两处兜底提示与一处注释）。提示文案只改 `_mapDioError` 一处映射（`message` 字段经 `_CachedSubscriptionResult.errorMessage` 流到节点页、订阅管理页与刷新/导入的 SnackBar），刷新与导入两条路都覆盖；`fetchNodes` 只有 `network` 与 `parseFailed` 才回退重试、其余 rethrow，主订阅重试分支只认 `invalid`——新增 kind 不影响这两处。只改提示，别的不动：不碰跑马灯、主题、玻璃 token、QUIC。
- 升版：`pubspec.yaml` `0.1.23+24` → `0.1.24+25`（arm64 versionCode 2025）、`lib/brand/remote_config.dart` `appVersion` → `0.1.24`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **702/702 全过**（0.1.23 的 701＋本版新增 1 项：401 用例；另 404/410/超时/500 用例改文案、3 处旧文案同步改；日志 `~/workspace/031-invest/flutter-test-043.log`），`flutter analyze lib test` 零问题。关键覆盖：401（kind unauthorized＋「订阅令牌不对，请重新导入链接」＋不回退）、404/410（kind 不变＋同一句「订阅链接已失效，请重新导入最新链接，或联系管理员在面板里轮换一次」＋不回退）、超时与 500（network＋「网络不通，稍后重试」）。
- 未核实：真机（拉一次失效链接看提示、401/404/410 各看一句）。

### v0.1.25 测速结果持久化（六项优化第⑤项，2026-11-30）

- 测速结果落盘：测通的延迟＋测得的时间＋口径（直连/代理）存进 SharedPreferences（新 `lib/services/speed_result_store.dart`：全部结果一个键 `speed_results_v1`、一条 JSON；键是“订阅 id＋节点去重键”，同一节点在不同订阅里分开存，手动单节点走 `single` 前缀；超过 7 天的条目读出来直接丢掉）。测到就写进 `Node.latencyMs`／`latencyAt`／`latencyDirect`（`_testOneNode` 成功分支，两路并发用串行队列写，读-改-写不互相盖）；测失败不写，上次的好结果留着。重启 App、刷新订阅后节点页先显示上次存的延迟（`_rebuildFromCache` 里恢复；当次会话里刚测失败的节点不恢复，失败是新鲜状态）。
- 过期灰显：超过 30 分钟的结果灰显（节点页延迟芯片灰字、tooltip 写“X分钟前测的延迟（已过期），点一下重测”；首页节点弹窗与详情页延迟行同样灰显／标“已过期”）。定 30 分钟的依据：后台重测每 5 分钟一轮（仅自动选择＋已连接时），30 分钟＝6 轮重测的宽限——自动选择开着时结果永远在 5 分钟内，不会灰；手动测完 30 分钟内仍算新鲜；超过 30 分钟基本是上个时段或上次打开 App 的结果，该灰了。
- 自动选择只认新鲜结果：过期的不算“已测过”（否则拿几小时前的延迟直接选人、不重测），也不进候选。测速本身的机制、触发时机、后台重测逻辑一律不动。
- 设置页“清除缓存”连落盘的一起清掉（不然下次刷新又恢复回来）。
- 升版：`pubspec.yaml` `0.1.24+25` → `0.1.25+26`（arm64 versionCode 2026）、`lib/brand/remote_config.dart` `appVersion` → `0.1.25`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **711/711 全过**（0.1.24 的 702＋本版新增 9 项：落盘→重启→读回、过期恢复＋自动选择重测、新结果覆盖旧值、测失败不覆盖旧值、清除缓存连落盘一起清、键分开存、过期判定 30 分钟边界、坏 JSON／超 7 天丢掉、过期灰显 widget；另 `node_override_test` 的 applyTo 用例补断言——编辑过的节点测到的时间与口径一起带过去；日志 `~/workspace/031-invest/flutter-test-044.log`），`flutter analyze lib test` 零问题。关键覆盖见 `test/speed_test_test.dart`“测速结果持久化（0.1.25）”组。
- 未核实：真机（重启后延迟还在、过期灰显、切节点／重拉订阅后表现）。

### v0.1.26 Windows 应用内更新（六项优化第⑥项，2026-11-30）

- Windows 检查更新改走应用内下载，不再只给下载链接（0.1.22 的做法作废）：GitHub 通道取 `windows-<版本>.zip` 资产的下载地址，并拉同名 `.sha256` 资产（`windows-<版本>.zip.sha256`，发版时须挂到 Release 上，见 docs/release-checklist.md §2；没挂时下载后走“无校验值”确认，由用户决定是否继续）。下载走 0.1.16 的代理逻辑（核心开着先走本机 127.0.0.1:2080，不通回落直连，没开直接直连；查版与下载共用同一套 `UpdateHttp`）。
- 下载→验 SHA-256（对不上删文件不更新）→ PowerShell 解压到 staging → 校验包齐全（`哲学系.exe`＋`flutter_windows.dll`＋`data/flutter_assets`，exe 再与包内附带的 `哲学系.exe.sha256` 对一次）→ 写 updater 脚本（UTF-8 带 BOM，路径里有中文也不会乱码）、detached 调起后应用退出；脚本等主进程退出（最多 60 秒）后备份整个旧安装文件夹、复制新版、失败回滚旧版、拉起新版，全程写日志（`updates/update-<版本>.log`）。替换范围是整个安装文件夹，不是单个 exe；backup 只留最新一份。核心与 helper 服务不动（sing-box.exe 跑在应用缓存目录，不在安装文件夹里，替换时不会撞锁；新版核心二进制由插件 init() 下次启动时自己从新版资产里释放，已有 .old 降级机制）。
- 下载中可取消：弹窗下载相有“取消下载”按钮，取消后删掉下了一半的文件、回提示相给一行提示（不是报错）；点“更新并重启”后应用立即退出，没法再取消，文案里写明。失败都给人话提示，不静默、不假装已更新。
- 安卓流程不动（APK 下载、SHA 校验、open_filex 调系统安装、待安装记录共用同一套 `AppUpdater.download`／`pendingInstall`，只按 `.apk`／`.zip` 后缀分流；`DownloadedApk` 加 `version` 字段，待安装记录重调时版本号一起带过去）。不碰测速持久化、`_mapDioError`、跑马灯、主题、玻璃 token、QUIC。
- 升版：`pubspec.yaml` `0.1.25+26` → `0.1.26+27`（arm64 versionCode 2027；armeabi 1027、x86_64 4027 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.26`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **734/734 全过**（0.1.25 的 711＋本版新增 23 项：zip 解析 1、查版拉校验值 1、staging 校验 2、脚本生成 2、applyUpdate 全流程 5、zip 下载与取消 6、install 分支 2、弹窗 4；另 4 处旧 Windows 用例随行为改——解析精确匹配与没 zip 返回 null、查版拉校验值文本与没资产只发一次请求；0.1.22 的弹窗“去下载”用例不动；日志 `~/workspace/031-invest/flutter-test-045.log`），`flutter analyze lib test` 零问题。关键覆盖：zip 下载验 SHA（对上／对不上删文件／没校验值）、下到一半取消（慢速服务器实测，取消后文件已删）、staging 缺文件与 exe 哈希对不上都拒更新、脚本生成（等进程、备份、复制、回滚、拉起、自删、单引号转义）、applyUpdate 全流程（脚本 UTF-8 带 BOM 写盘、调起一次、安装目录不动、残留清理）、install 按后缀分流（zip 走自更新、APK 仍走安装器）、弹窗（立即更新→自更新、无校验值确认、取消回提示相、已下载“更新并重启”）。
- 未核实：真机（Windows 自替换全流程：下载→替换→重启→新版起来、失败回滚、取消；PowerShell 解压与脚本在真机上的表现；发版时 zip 的 `.sha256` 资产有没有挂上）。

### v0.1.27 Windows 竖屏默认尺寸＋背景统一＋zip 改名＋图标去白角＋托盘＋登录域名框清空（2026-11-30）

- Windows 启动默认窗口改竖屏 480×920（手机比例），不再是 1280×720 横屏：首页在 480 宽下约 800 逻辑像素高（公告卡 72＋大开关 min(480/3, powerButtonMaxSize 180)=160＋节点卡 72＋流量格 2×102＋模式切换约 48＋边距/AppBar/底部导航），920 高能在 100% 下完整显示首页、不用滚；只改启动默认尺寸，不加任何最小/最大尺寸限制，手动自由拉伸长宽的功能原样保留（runner 里本来就没有 WM_GETMINMAXINFO 限制）。
- 安卓首页/我的背景与节点/设置统一：背景收到导航壳（AppShell）统一画一次（GlassBackground 包住 IndexedStack，宽屏与窄屏两套 Scaffold 共用同一个 body），四个页各自的 GlassBackground 全部去掉，背景只此一处、四个 tab 不可能再不一致；渐变本身的颜色不动，以现在的节点/设置页为准。登录页、节点详情页、订阅管理页、公告列表页不在 tab 里，各自的背景不动。
- Windows 压缩包改名 zhexuexi-<版本>.zip（解出的文件夹直接就是 zhexuexi-<版本>，不用手动改名）：查版找包顺序改为精确 zhexuexi-<版本>.zip → 兜底 zhexuexi-*.zip → 旧版兼容兜底 windows-*.zip；0.1.27 的 Release 同时挂 windows-<版本>.zip 与同名 .sha256 各一份（只为让 0.1.26 能升上来，仅此一版），从 0.1.28 起只发 zhexuexi-*.zip。docs/release-checklist.md §2 已按新名字改，并写进过渡规则。
- Windows 快捷方式图标四个圆角不再带白色背景：根因是 logo.png 本身四个角就是不透明白（圆角方块画在白底上）；修法只动圆角透明度——按实际像素泛洪，把与角连通的近白区域 alpha 置 0（52,134 像素），金色哲人脸、信号弧、蓝底像素原样；再用 tool/regen_windows_icon.py 重编 app_icon.ico（16/32/48/256 四档）。应用内引用 logo.png 的地方只有导航栏 leading（已包 ClipRRect，透明角没影响）与 power_button.dart 的注释；安卓 mipmap 启动器图标四个角本来就是蓝底（cover 填满），系统形状遮罩还会再裁，不动。16×16 档角 alpha 为 50 是正确的抗锯齿值（蓝弧尖落进角像素覆盖区，颜色是深色不是白），不是白角。
- Windows 系统托盘：点窗口 × 不再直接退出，改成藏到右下角系统托盘继续跑（代理保持运行）；点托盘图标（左键）窗口重新显示；右键托盘菜单有“显示窗口”和“完全退出”，“完全退出”真终结进程。完全退出时代理核心按现有退出逻辑处理（今天点 × 退进程后核心本来就留在后台继续跑，下次启动恢复状态；“完全退出”只结束应用进程，不停核心；要断开代理先在窗口里点开关断开，或退出后重开 App 断开）。应用内更新走 exit(0) 真退进程，不走窗口关闭，不受拦截影响。实现是 window_manager（拦截关闭）＋ tray_manager（托盘图标与菜单），都用 0.5.x 兼容 API；关闭拦截的状态逻辑抽在 TrayClosePolicy 里（纯 Dart，可单测）；托盘就绪后才开 setPreventClose，万一托盘哪步失败，× 仍按旧行为直接退出，不会藏起窗口又没托盘可点回来。
- 登录页“使用其他面板”不再预填当前面板域名：点入口露出域名框时，如果用户还没亲手改过框，就把自动填入的域名清空、框空着露出占位提示“如 panel.example.com”，并标为用户已接管（远程配置晚到也不会又填回去；框已露出后继续显示）。远程配置没有域名时域名框默认就显示的那条路不动（首次使用时预填有用）；登录时空域名走现有兜底（手填 → 远程配置解析）不用改。
- 升版：`pubspec.yaml` `0.1.26+27` → `0.1.27+28`（arm64 versionCode 2028；armeabi 1028、x86_64 4028 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.27`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **746/746 全过**（0.1.26 的 734＋本版新增 12 项：AppShell 背景统一 1、zip 改名 2、托盘状态机＋接线 8、登录页晚到不重填 1；日志 `~/workspace/031-invest/flutter-test-046.log`），`flutter analyze lib test` 零问题。关键覆盖：AppShell 四个 tab 共用一层背景（窄屏四个 tab＋宽屏，渐变完全相同且等于夜晚 token；页内不再有 GlassBackground）；zip 改名（精确 zhexuexi 名优先、兜底 zhexuexi-*、旧名 windows-* 仍兜底、新旧名同时在时优先新名）；托盘（状态机＋接线 8 项，fake 窗口/托盘操作）；登录页（点入口后框为空、占位提示可见、远程配置晚到不重填）。
- 未核实：真机（Windows 竖屏默认尺寸 480×920 在 100% 下首页是否完整显示、自由拉伸是否还在；安卓四页背景是否一致；0.1.26 的 Windows 应用内更新能否升到 0.1.27（双份 zip 过渡）；图标白角在桌面快捷方式/任务栏上是否没了；托盘藏起/左键恢复/右键菜单/完全退出；登录页点“使用其他面板”后框是否为空）。

### v0.1.28 设置页局域网代理加帮助弹窗（2026-11-30）

- 设置页局域网代理那节标题旁加一个感叹号帮助按钮（圆圈感叹号，用应用里已有的帮助样式），点开弹窗显示使用教程，帮助不会用的人快速上手。只动设置页这一节，不动首页统计格、不动局域网代理本身的逻辑、不动其他功能。
- 弹窗内容（可滚动，带“知道了”关闭按钮，走应用现有 AlertDialog 样式）：先显示当前值——局域网地址用实时值（与首页统计格同一来源 `lanIpProvider`，每次打开都取当前值，绝不写死；IP 为 null 时显示“还没拿到局域网地址，请确认已连 Wi-Fi”，步骤里用“本机局域网地址”占位）、用户名用当前值；密码不直接印在弹窗里，写“密码见下方局域网代理设置里的密码栏，可以改”。然后四台设备的设置步骤（iPhone：设置→无线局域网→当前 Wi-Fi ⓘ→配置代理→手动→服务器＋端口→打开“鉴定”填账号密码；安卓：设置→WLAN→长按当前网络→修改网络→高级选项→代理→手动→主机名＋端口，注明有的系统没有鉴权输入框；Windows：设置→网络和 Internet→代理→手动设置代理→地址＋端口；macOS：系统设置→Wi-Fi→详情→代理→手动配置代理→网页代理与安全网页代理都填地址:端口，勾选要求密码）。最后两条注意：地址是本机当前局域网地址，换 Wi-Fi 或重连后变了要按首页显示的新地址改；刚开局域网代理要重启一次核心才生效（主开关关一下再开），主开关必须开着（已连接）才有流量。
- 实现：`lib/widgets/app_icon.dart` 新增 `AppIcons.help = LucideIcons.circle_exclamation_point`（Lucide 1.79.0 里没有 `circle_alert`/`circle_help`，圆圈感叹号叫 `circle_exclamation_point`）；`lib/features/settings/settings_page.dart` 局域网代理 `SwitchListTile` 标题改成 Row（文字＋IconButton，tooltip `局域网代理使用教程`，20px、32×32 紧凑约束），新增 `_showLanHelpDialog()`；`test/settings_page_test.dart` 新增 widget 测试“局域网代理帮助：点感叹号弹窗显示教程，含当前地址与四台设备”（`pumpSettings` 加 `lanIpProvider` override `'192.168.1.5'`，断言弹窗标题、当前地址 `192.168.1.5:2080`、用户名、四个设备小节、步骤含当前地址，点“知道了”关闭）。
- 升版：`pubspec.yaml` `0.1.27+28` → `0.1.28+29`（arm64 versionCode 2029；armeabi 1029、x86_64 4029 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.28`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **747/747 全过**（0.1.27 的 746＋本版新增 1 项：局域网代理帮助弹窗），`flutter analyze lib test` 零问题。关键覆盖：点感叹号→弹窗出现（含实时地址与用户名、四台设备小节、步骤含当前地址）、点“知道了”关闭。
- 未核实：真机（弹窗里的实时地址是否与首页统计格一致、四台设备的步骤是否照着能走通）。
