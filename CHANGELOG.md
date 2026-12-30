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

### v0.0.3 用户拍板定稿（2026-11-22）

- DEV-PLAN.md 新增 §10 用户拍板定稿（2026-11-22）：证书与密钥全由助手负责（Windows OV 代码签名证书代办、Android keystore 生成并备份两份、配置中心 Ed25519 私钥离线保管，费用明细记账给用户看，用户不用提供任何证书）；登录共存（MVP 免登录默认 + 账号密码登录可选，同一面板用户、同一份流量与到期，切换/登出/令牌撤销流程写死）；安全与隐私决策清单 8 条（助手定，逐条写明）；防报毒与安装顺畅专项（安全让路于安装，OV 签名 + SmartScreen 信誉积累，Android 只申请 VPN + 网络权限）；苹果费用第一期不产生（不做 iOS/macOS，不采购 99 美元账号）；服务器配置表（面板机/中转机/落地机，最低与建议两档，数字是估算、Phase 0 实测后修正）。
- 同步改 §9 相关项：D12/D14 改为助手负责，9.2.1/9.2.3/9.2.7/9.2.9、§4.4 SmartScreen、§6 检查清单、§8 第 7 周同步改成本节口径。
- 未做：应用代码、打包、真机验证。

### v0.0.4 品牌自动发布（2026-11-22）

- DEV-PLAN.md 新增 §11 品牌自动发布（2026-11-22 用户定）：面板“品牌发布”页填表（应用名、Logo、主色、订阅地址、面板域名、公告/客服链接，版本号留空自动+1）→ 点发布 → 自动构建 → 自动签名（§10 助手保管的 Windows OV 证书与 Android keystore，密钥绝不进仓、不进日志）→ 自动生成下载页与更新配置；换品牌不改代码、不手动打包。表单字段表（必填/选填、格式、默认值、校验）、构建触发（点发布 / 推 tag / 手动重跑）与流水线 8 步及每步失败处理、构建机二选一（A 用户 Windows 电脑挂构建器 0 成本但关机不能构建 / B 单独 Windows 构建服务器最低 2 核/4GB/40GB SSD 长期在线，Android 同机编）、发布与回滚（下载页留最近 3 版、一键回滚、灰度衔接、发布后 24 小时观察清单）、安全（仅管理员操作、记审计、输入校验、日志脱敏）、待拍板 D11-1~D11-3（构建机 A/B、下载页三选一、发布频率限制）。
- 硬约束：GitHub Actions 免费额度用户此前已定没有，不能走公有 CI，构建机必须自己解决。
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

### v0.1.29 设置页检查中提示＋Windows 压缩包改名＋托盘两件＋测速统一口径＋启动窗口居中＋白天背景调暗＋主题改弹窗（2026-11-30）

- ①设置页“检查应用更新”点后有检查中提示（用户 2026-11-30 14:15 报）：`AppUpdateState` 加 `checking`（从 status 推导）；“检查应用更新”行检查中行尾 20×20 转圈（strokeWidth 2，照抄同页“检查更新”那套）、行不可点（`onTap` 置空），检查中重复点不开第二轮、不弹错弹窗（`checkManual` 的 early return 会返回上次结果、没查过时是空失败，行上置空后这条路走不到，widget 测试定死）。转圈只给手动检查：启动时的安静检查（`checkQuiet`）也走 checking 状态，但它是“安静”的——`checkManual` 进检查状态时就把 `fromManualCheck` 置上（以前只在结果里写），行上转圈只在 `checking && fromManualCheck` 时显示；行不可点倒是两种检查都一样。起因：第一版转圈没分手动/安静，冒烟测试泵真 App 时安静检查在沙箱里迟迟不结束，转圈一直转、`pumpAndSettle` 永远等不到头（widget_test、ui_optimization_test 各 2/3 项超时），改成只手动亮转圈后全过。
- ②Windows 压缩包改名（用户 2026-11-30 14:19 定）：`zhexuexi-windows-<版本号>.zip`（windows 全拼，不是 win）。查版 `parseReleaseJsonWindows` 找包顺序改为精确 `zhexuexi-windows-<版本号>.zip` → 兜底 `zhexuexi-windows-*.zip` → 兜底 `zhexuexi-*.zip`（覆盖已改名的 0.1.28 与旧名包）→ 旧版兼容 `windows-*.zip`；SHA 资产仍按“`<zip 名>.sha256`”取，逻辑不动；文件头与函数内命名注释与 0.1.27 改名说明一起改准。0.1.28 的 Release 资产已由主代理事后改名（`zhexuexi-windows-0.1.28.zip`，59,976,531 字节，SHA-256 `28bdeba1…`，内容不变；旧名与误传的 `zhexuexi-win-0.1.28.*` 已删），0.1.28 的 Release 不再动；0.1.29 起按新格式发版（`upload-assets-029.sh` 已按新名写好，Release id 待填；CI 产物 `windows-v0.1.29.zip` 下载后改名再传）。`docs/release-checklist.md` §2 已按新名字与找包顺序改。
- ③托盘两件（用户 2026-11-30 14:27–14:29 报，0.1.27 托盘回归）：(a) 右键点不出菜单（等于没有正常退出口子）：根因是 `windows_tray_controller.dart` 只实现了 `onTrayIconMouseDown`（左键显示窗口）和 `onTrayMenuItemClick`，没实现 `onTrayIconRightMouseDown`；tray_manager 0.9.1 的 legacy API 里右键不自动弹菜单，须应用自己调 `popUpContextMenu`（官方 example 写法）。修法：`TrayIconOps` 加 `popUpContextMenu`（生产调 `trayManager.popUpContextMenu()`，测试走 fake），控制器实现 `onTrayIconRightMouseDown`（只弹菜单、不显示窗口）；“完全退出”仍走现有 `onTrayMenuItemClick` → requestQuit + destroy，不动；左键仍只显示窗口，右键只弹菜单，不互相串。(b) 点 × 藏托盘后再点启动会多开（托盘出现两个一样图标）：根因是全仓没有任何单实例机制。修法：加 `windows_single_instance` 1.2.0（要 win32 ^6，与已解析的 win32 6.4.0 及 flutter_sing_box 的 win32 ^6 一致，无冲突；`flutter pub get` 已通过），新文件 `lib/services/windows_single_instance.dart`：纯 Dart 的 `SingleInstancePolicy`（`onEnsureResult(bool)` → proceed/exit，与 TrayClosePolicy 同款）＋可注入的 `SingleInstanceOps`（生产调包，测试走 fake）＋`WindowsSingleInstanceGuard`（单例，管道名 `zhexuexi-single-instance`，只调一次，非 Windows 直接返回 true）；`lib/main.dart` 在 `WidgetsFlutterBinding.ensureInitialized()` 之后、MMKV/托盘/核心初始化之前调守卫，第二份进程在初始化核心/窗口之前就退出，并唤醒已有实例的窗口（原生 `bringWindowToFront`＋`SetForegroundWindow`，Dart 侧 `onSecondWindow` 回调再调托盘控制器 `showWindow()` 双保险；托盘控制器为此加公开 `showWindow()`）。锁是进程级命名 Mutex：进程退出（托盘“完全退出”的 destroy、应用内更新的 exit(0)、崩溃）时操作系统自动释放，更新流程与“完全退出”都不受影响；守卫失败包 try/catch、不阻断启动。
- ④测速统一口径（用户 2026-11-30 14:34 拍板）：不管代理开关开不开，测速都测同一个数——走核心的真实端到端拨测（Clash API delay）。根因已坐实：开关关着时测速是 `direct_ping.dart` 裸 TCP 握手（RST 也算可达），用户 Windows 电脑上还跑着 Clash（2026-11-30 截图任务栏里有），Clash 开 TUN 会在系统底层接掉出站 TCP、握手在本机就完成，美国01 测出 0-5ms 就是这么来的（广州直连美国握手要 150ms 以上，0-5ms 物理上不可能）；用户 2026-11-30 14:37 亲测确认（把其他代理全关了、只剩哲学系客户端后，开着关着测出来一样了）。修法：删掉“开关关着走直连”和“探活失败回落直连”两条分支，核心实在带不起来或探活失败时测速按失败标原因（复用现有失败原因口径），不许悄悄回落直连探测。新文件 `lib/services/speed_test_core.dart`：纯决策 `SpeedTestCoreReadiness`（核心在跑且探活通过→用 live API；核心没在跑→Windows 起测量核心、其他平台标失败；核心在跑但探活失败→按探活原因标失败）＋纯函数 `buildMeasurementConfig`（当前配置去掉 TUN 入站、控制器换到空闲端口，其余出站/规则/DNS/mixed 入站原样）＋可注入的 `MeasurementCoreOps`。开关关着时 Windows 起一个测量核心：另起应用自带的 `sing-box.exe` 子进程（不走 clash_sing_service、不碰主开关、不调 `CoreService.start/stop`），跑测量配置（去 TUN 入站——TUN 是唯一会接管系统流量的入站，去掉它测量就不动用户流量；mixed 入站只监听 127.0.0.1:2080，没人连就不走流量；控制器换到空闲端口），等 `/version` 就绪后测，测完杀掉进程、删临时配置；`CoreService` 已有公开 `currentConfigJson` getter，直接用。Android/iOS 是平台缺口、如实报：起核心＝起 VPN/隧道＝改流量走向，还可能弹 VPN 授权框，插件没有不走 VPN 只起控制器＋出站的入口；所以移动端开关关着时测速直接按失败标原因（“核心未启动，打开代理开关后再测速”），不回落直连。`nodes_notifier.dart`：三个入口（`testAllSpeeds`/`testGroupSpeeds`/`testSingleSpeed`）先经 `SpeedTestCore` 拿 API，拿不到时全部目标节点标 `latencyFailed`＋原因、横幅写原因，返回 true（让 `autoSelect` 走到“全部失败不选”）；删 `NodesState.speedTestDirect` / `speedTestDirectFallback`、`Node.latencyDirect`、`SpeedResult.direct`；落盘的旧直连结果口径定为丢掉（`SpeedResultStore.loadAll` 读到 `direct: true` 的条目直接丢掉并重写落盘，假数不再参与自动选择与恢复显示）；`autoSelect` 的口径文案改成只写“代理延迟”；`nodes_page.dart` 口径提示与延迟芯片 tooltip 改单口径文案（“代理延迟：走核心的真实端到端拨测”）。`direct_ping.dart` 连同 `direct_ping_test.dart` 删掉（调用方只有测速）。`pubspec.yaml` 加 `path: ^1.9.1` 直接依赖（测量核心拼路径用；锁文件里已是 1.9.1 传递依赖，这里只扶正）。
- ⑤Windows 启动窗口居中（用户 2026-11-30 14:39 报）：`windows/runner/main.cpp` 里 `Win32Window::Point origin(10, 10)` 写死的（0.1.27 改竖屏 480×920 时只改了尺寸，没动原点）。修法：先定 `Size(480, 920)`，再用 `GetDpiForSystem()/96.0` 作 scale_factor、`GetSystemMetrics(SM_CXSCREEN/SM_CYSCREEN)` 取主屏物理尺寸（manifest 是 PerMonitorV2，与 Create 的缩放口径一致），算居中 origin，x/y 负数夹到 0；多显示器只居中到主屏；尺寸不变、不加最小/最大尺寸限制，手动拉伸与拖动位置不受影响；托盘“显示窗口”只显示、不重定位；C++ 建窗口时算好，不等 Dart 起来再 center（会闪跳）。
- ⑥白天模式背景调柔和、暗一点（用户 2026-11-30 14:42 报，感觉类反馈，直接改数值让他真机看）：十二套白天档的 `background` 与 `backgroundGradient` 两端全改，渐变末端不再是纯白；文字与强调色不动；各主题色相保持（象牙白系往暖灰米色走、青瓷往深一点的青瓷色走，以此类推）；玻璃浅色也一起改。旧值→新值（背景 / 渐变末端）：白天 `#FAF7F0`→`#F3ECDB` / 纯白→`#F9F5EC`、曜石黑金·白天 `#F5F3EE`→`#EFECE4` / 纯白→`#F6F4EF`、青瓷月白·白天 `#F7F6F1`→`#E7E4D5` / 纯白→`#EFEDE4`、落樱粉·白天 `#FFF8F9`→`#FFE4E8` / 纯白→`#FFE5E9`、星野紫·白天 `#F7F5FB`→`#EEEAF7` / 纯白→`#F0EDF8`、海盐·白天 `#F2F8FD`→`#D5E9F9` / 纯白→`#E9F3FC`、青柠·白天 `#F2FAF5`→`#E1F4E8` / 纯白→`#ECF8F1`、蜜桃·白天 `#FDF6F2`→`#FBEDE5` / 纯白→`#FCF0E9`、柠檬金·白天 `#FDF9E9`→`#FDF8E7` / 纯白→`#FDF8E7`（渐变基本拉平，因正文 `#8A6D1B` 现状已是 4.65、几乎到线）、月昼银·白天 `#F5F7FA`→`#D3DCE9` / 纯白→`#E2E8F1`、彗星青·白天 `#F0FAFB`→`#C8EDF0` / 纯白→`#DAF3F5`、玻璃拟物 `#DCE8F3`→`#DAE7F2` / `#EAF1F8`→`#EBF2F8`（dialogSurface `#EAF1F8` 没动）。暗的幅度以对比度为准绳：正文与次要文字在新背景与渐变末端上都不低于 4.5:1，实测最低 4.61；干净系四套（海盐/青柠/蜜桃/柠檬金，正文色本身偏浅）只能小幅调暗；卡片是半透明白，背景暗了以后卡片与背景的层次反而更清楚。测试里写死旧色值的断言同步改到新值（`test/app_style_test.dart` 8 处：白天 token、夜晚 scaffold 测试里的白天渐变、cardTheme/dialogTheme 兜底、ThemeData 底色、四套新皮肤 token、玻璃 token/弹窗底色/GlassCard 填充）。
- ⑦主题选择改点击弹窗（用户 2026-11-30 14:44 定，14:46 最终定；中间那版“先选后点确认”作废）：`settings_page.dart` 约 708–750 行的 `ExpansionTile` 改成普通 `ListTile`（标题“主题”，副标题“十二套皮肤，各有白天 / 夜晚 · 当前：<名>”——“五套皮肤”旧文案已改准），点开调 `_showThemeDialog`：走现有 `showAppDialog`（淡入＋轻微缩放 350ms，点外面关、返回键关，弹窗不透、走现有 `dialogSurface`）；弹窗是 `AlertDialog`（标题“主题”，内容 `SizedBox(width: double.maxFinite)` ＋ `SingleChildScrollView` ＋ 12 行 `ListTile`，圆圈＋名字＋打勾照旧，`actions` 只有一个“关闭”按钮）；内容包一层 `Consumer` 监听 `appThemeProvider`，点行调 `setTheme` 后打勾实时移动。最终定（14:46）：弹窗里点某一行，立即切换到那个主题（实时生效，弹窗后面就能看到效果），打勾移到那行，弹窗不关闭；弹窗不设“确认/取消”——选就是换，关是另一回事；关闭只靠手动（弹窗里的“关闭”按钮、返回键、点外面）；弹窗打开时默认打勾落在当前主题。切换后全端生效、持久化不变（还是走 `appThemeProvider.setTheme`）。
- 升版：`pubspec.yaml` `0.1.28+29` → `0.1.29+30`（arm64 versionCode 2030；armeabi 1030、x86_64 4030 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.29`、`test/settings_page_test.dart` 4 处版本号同步改；`pubspec.lock` 同步（`path` 扶正为直接依赖、`windows_single_instance: ^1.2.0` 新增）。
- 测试：`flutter test` **769/769 全过**（0.1.28 的 747＋本版净新增 22 项：新单测 29 项——`speed_test_core_test.dart` 14 项（测量配置变换 3、来源决策 5、ensureApi 6）、`speed_test_test.dart` 4 项（非 Windows 标失败、测量核心起不来、没有可用配置、旧直连结果丢掉）、`settings_page_test.dart` 1 项（检查中转圈）、`app_update_test.dart` 2 项（过渡名兜底、0.1.29 与 0.1.28 同在时选中 0.1.29）、`windows_single_instance_test.dart` 7 项（决策 2＋守卫接线 5）、托盘右键 1 项；删 `direct_ping_test.dart` 7 项），`flutter analyze lib test` 零问题；日志 `~/workspace/031-invest/flutter-test-029.log`。关键覆盖：①点后转圈出现＋行不可点、检查中重复点不开第二轮、放行后弹结果转圈消失；②找包四档顺序、新旧名同在时优先新名、0.1.29 与 0.1.28 同在时选中 0.1.29；③右键只弹菜单不显示窗口、左键不弹菜单、单实例决策与守卫接线（唯一/已有/唤醒/非 Windows/只登记一次）；④开关关着也走 API（测量核心起停、主开关 start/stop 零调用、测量配置去 TUN＋换控制器）、核心起不来与探活失败标失败不回落、旧直连结果读出即丢；⑤C++ 未编（沙箱编不了 Windows，CI 编过即算构建通过）；⑥十二套白天背景新值＋对比度≥4.5:1（对比度机查在 `app_style_test.dart` 里按新值跑）；⑦点行弹弹窗、点哪个实时切换不自动关、点外面关掉不换主题。修测试时顺手修的三处测试侧问题（生产代码没错）：`speed_test_test.dart` 的假测量核心一开始直接记原始配置、没像真实现那样过 `buildMeasurementConfig` 变换（“去 TUN、换控制器”断言失败，已改成同款变换）；`windows_single_instance_test.dart` 四个 Windows 用例忘传 `isWindows: () => true`（跑在 Linux 上守卫直接短路，fake 零调用）；`app_update_test.dart`“新旧名同在”断言拿 `contains('windows-1.2.3.zip')` 区分新旧名——新名 `zhexuexi-windows-1.2.3.zip` 本来就含这段子串，改成带斜杠的 `contains('/windows-1.2.3.zip')`。另有一处生产侧回归是 ① 引入的（见上）：第一版转圈不分手动/安静，冒烟测试泵真 App 时安静检查在沙箱里不结束，转圈一直转、`pumpAndSettle` 超时（widget_test 2 项、ui_optimization_test 3 项），改成只手动亮转圈后全过、且全量从 21 分钟回到 2 分 42 秒。
- 未核实：真机（①检查中转圈与行不可点；②0.1.28 升 0.1.29 的应用内更新能不能找到新名 zip；③右键菜单出现、点“完全退出”进程真退、第二份进程唤醒已有窗口不多开、更新流程不受影响；④开关关着测美国01，与开着测的数同一量级、不再是 0-5ms，拨不通的节点显示失败；⑤启动窗口在屏幕中央、不是左上角；⑥白天背景柔和效果；⑦弹窗里点哪个实时切换、不自动关）。沙箱编不了 Windows（⑤的 C++、③的托盘真机行为、④的测量子进程真起），CI 编过即算构建通过。

### v0.1.30 大开关换真实 Logo＋订阅刷新卡死修复（2026-11-30）

- ①大开关中心图标换成真实 Logo（用户 2026-11-30 22:16 真机报：手绘的信号弧＋哲人脸有点丑，问能不能用 Logo 一样的、信号弧也用 Logo 的）：`lib/widgets/power_button.dart` 的 `PowerButtonIcon` 默认不再画 `SignalPhilosopherPainter`，改成真实 Logo 资产 `assets/logo/logo.png`（哲人脸＋月桂＋三道信号弧都在图里），裁成圆形放进圆形按钮；`icon` 参数口子还在，传了仍优先用传的图标，按钮实现其余不动。开/关一眼分清：开是 Logo 全彩高亮，关是去色（Rec.709 灰度矩阵）＋Opacity 0.45 变暗、只剩淡轮廓（与旧版关态“淡轮廓”同一语义）。呼吸感保留：按钮外层的三圈光晕扩散与整体 1.0→1.04 缩放不动，Logo 本身再加整体透明度轻微起伏（0.92–1.0，随呼吸控制器），不把 Logo 的弧拆开逐圈点亮（静态图拆不开）。`SignalPhilosopherPainter` 类本身保留（golden 回归测试仍直接画它），只不再是开关默认图标；`home_page.dart` 注释同步改准。
- ②订阅刷新卡死修好（用户同日 22:16 报：我的页“订阅更新”一直显示“刷新中…”，上次更新 22:08，8 分钟没动）：根因是订阅拉取的 Dio 只设了 send/receive 超时各 15 秒，没设 connectTimeout（Dio 5 不设就是不限时），TCP 建连被黑洞时 `refresh()` 永不返回，`me_page.dart` 的 `_onRefresh` 要等它回来才进 finally 复位 `_refreshing`，按钮就永远卡在“刷新中…”（全仓 grep：connectTimeout 只在 remote_config_service、auth_service、update_http 有，subscription_service 里没有；remote_config 那路 0.1.3 早就补过）。修法：`subscription_service.dart` 的两处 Dio GET（`fetch` 与 `_fetchAndParse`）都补 `connectTimeout: 15 秒`；再加两道总闸——`fetchNodes` 整条回退链限时 60 秒（可注入 `fetchNodesTimeout`，默认 60 秒），`nodes_notifier.dart` 的 `_fetchIntoCache` 整条链（拉取＋404 时的远程配置重试——那路多地址×两轮×重试串行起来最长能到 120 秒，所以光盖 fetchNodes 不够）再限时 60 秒（`NodesNotifier` 可注入 `fetchGate`，默认 60 秒），超时都按现有的“网络不通，稍后重试”记错，刷新一定能结束。订阅地址、解析、三格式回退顺序（singbox→base64→clash）一律不动。
- 升版：`pubspec.yaml` `0.1.29+30` → `0.1.30+31`（arm64 versionCode 2031；armeabi 1031、x86_64 4031 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.30`。
- 测试：`flutter test` **783/783 全过**（0.1.29 的 769＋本版净新增 14 项：新测试 `power_button_logo_image_test.dart` 8 项（默认渲染 Logo 图不是手绘、关态也是 Logo 图、整颗开关两层都是 Logo 图、48/120 开/关 golden 4 项、整颗开关 120 开态 golden 1 项）＋`subscription_refresh_timeout_test.dart` 6 项（两处 Dio options 的 connectTimeout 都是 15 秒、默认总闸 60 秒、黑洞 Dio 在注入短总闸内抛网络错、notifier 挂起时 refresh() 限时内结束记网络错、我的页挂起时点刷新按钮先转随后恢复）；旧断言同步改（`app_style_test.dart` 2 项、`ui_optimization_test.dart` 2 项：手绘改 Logo 图）；`power_button_logo_test.dart` 的手绘 golden 不动（类本身没改）。`flutter analyze lib test` 零问题。关键覆盖：开关渲染的是 Image（AssetImage `assets/logo/logo.png`）不是 CustomPaint 的 SignalPhilosopherPainter、关态去色变暗（ColorFiltered＋Opacity 0.45）、黑洞 Dio（永不返回的拦截器，真实黑洞地址的等价物，不用真等 15 秒）下 fetchNodes 与 refresh() 都在注入短总闸内结束、按钮从“刷新中…”恢复成“刷新订阅”。黑洞测试不用真实 10.255.255.1（沙箱网络不可靠、真等太慢）。
- 未核实：真机（开关 Logo 在真机上的最终效果——48px 小档脸与弧清不清晰、开/关一眼分不分得清；黑洞超时在真机网络下的表现——弱网/断网时刷新是不是 60 秒内恢复、不再无限转圈；以及 0.1.29 升 0.1.30 的应用内更新）。
- 环境插曲（沙箱 Linux 跑测试用，与代码无关）：沙箱又被重置过，`libgtk-3-dev`/`libxi-dev` 没了（`pkg-config gtk+-3.0` 失败、原生资产编不过）；按 0.1.29 的老办法修回：`libzstd1` 先降级到原版号 `1.5.5+dfsg2-2build1.1`（Hatch 定制版 `+hatch2` 装不上 `libzstd-dev`），再 `apt-get install libgtk-3-dev libxi-dev clang`（这次 apt 缓存里没有 libgtk-3-dev，`apt-get download` 从镜像拉的）。下次沙箱再重置，跑测试前先把这套开发包装回来，或等 os-intent 重放自己装完。

### v0.1.31 开关 Logo 放大＋弧动态回来＋订阅逐条刷新＋Windows 更新修静默失败＋退出杀核心＋关着也能测速（2026-12-01）

- ①开关里 Logo 放大（用户 2026-12-01 00:54 真机报：脸太小，要占开关约三分之二）：`lib/widgets/power_button.dart` 的 `_PowerButtonLogo` 在 clip 内把图 `Transform.scale` 放大 1.3 倍（实测 logo.png 脸高占图 50.2%，1.3 倍后占按钮约 65%；全部金色像素离图心 ≤0.31，1.3 倍后离钮心 ≤0.40 < 0.5，三道弧不被圆 clip 切掉）。**关键补漏（golden 肉眼验收时发现）**：只放大图不够——`PowerButtonIcon` 默认 `size = 48`，`BreathingPowerButton` 并不把按钮直径传给它，首页 120 的盘面里图标只有 48，脸实际只占盘面约 26%；修法是两层 `PowerButtonIcon` 都传 `size: widget.size`（图标＝按钮直径），修后按钮 golden 实测盘内金色框高 77px / 盘面 120px = 64% ≈ 三分之二。关态保持去色（Rec.709 灰度）＋Opacity 0.45，外层三圈光晕与 1.0→1.04 缩放不动。
- ②三道信号弧恢复动态（用户同日 00:54、00:58 两次强调要以前的逐圈亮起）：静态图上的弧本身没法变暗（叠一层只会更亮），必须拆开成层——用连通域分割从 logo.png 派生 4 张资产（脚本 `031-invest/derive-logo-arcs-031.py`，scipy 连通域＋拉普拉斯扩散 inpainting 填弧区）：`assets/logo/logo_no_arcs.png`（去弧底图，脸＋月桂）与 `assets/logo/logo_arc_0/1/2.png`（三道弧各一层透明 PNG，内→外，与底图同尺寸同位置；校验：底图弧区金像素 0 个，底图＋三层全不透明叠加与原图逐像素一致 max diff 0）。`PowerButtonIcon.arcAlpha(progress, index)`（旧手绘同式，`0.45 + 0.55 * (0.5 - 0.5*cos(2π*(progress - i/3)))`，最暗的那道按 0→1→2 轮换）；开且有呼吸控制器时每道弧跟呼吸走错开 1/3 周期，开且无控制器时全亮，关时统一压到 0.25（旧手绘关态同值）；外层整图呼吸透明度 0.92–1.0 不动。`SignalPhilosopherPainter` 类本身未动（golden 回归仍直接画它）；托盘图标与 app_shell 继续用原 `logo.png`。
- ③订阅刷新改逐条独立刷新（用户 2026-12-01 01:14 自己测出根因：一条慢的第三方订阅 susb.cccloud.cf 把整批拖住了，我们的订阅本身不慢；与代码对得上：`refresh()` 里 Future.wait 整批完才出结果）：`nodes_notifier.dart` 的 `refresh()` 改成每条拉完立即 `_rebuildIncremental`（串行链 `_rebuildChain`：重建本身异步读 store，并行重建会互相覆盖，后完成的旧快照会盖掉已含新节点的状态，所以必须串行；重建抛错不炸刷新、不中断链）。每条拉完自己的节点就显示自己的，不等别的；慢的/失败的那条只影响自己（摘要里记“网络不通，稍后重试”）。两处 Dio GET 的 connectTimeout 15 秒→5 秒（健康建连 <1 秒，5 秒是 5 倍余量；单格式卡住时 5 秒断开）；send/receive 保持 15 秒、60 秒总闸不动。服务端已实测健康（经 Worker 的 client-config.json 1.8 秒、/x9f2/ 占位 404 用 1.0 秒、/m/ 占位 404 用 1.3 秒、直连面板根页 1.0 秒，都是 1 秒量级；Worker 订阅三条路就是一次原样透传、无额外请求/缓存/重试），慢不在服务端。
- ④Windows 应用内更新修静默失败（用户 2026-12-01 01:19，两张截图：0.1.29 升 0.1.30，点“更新并重启”后应用退出、全程无报错，重开还是 0.1.29，无限循环；Flutter 侧 install() 正常返回，失败全在拉起的 updater 脚本里）：`buildUpdaterScript` 重写——`Write-UpdateLog` 改 best-effort（内部 try/catch，日志写不进不杀更新）；新增 `Write-FailedMarker`（写 `update-<版本>.failed`，含原因与日志路径）；等待循环按 PID＋exe 路径双重确认（PID 不见了、或 PID 已是别的程序，都算退了；每 10 秒记一行日志）；备份逐项搬、每项最多重试 3 次（间隔 2 秒），搬一半失败时把已搬的搬回去再报错；复制逐项、每项最多重试 3 次；外层 catch 记日志＋写失败标记＋把旧版拉起来（安装目录有 exe 就拉，目录已空就先把备份搬回来再拉）；finally 自删脚本；开头记 PowerShell 版本。新增 `UpdateFailure`（version/message/logPath/filePath）与 `WindowsSelfUpdater.readUpdateFailure()`（列 `update-*.failed`，取目标版本最高的那个；文件名不合规矩或内容为空的跳过；读不到返回 null，不抛错）／`clearUpdateFailure()`；`main.dart` 启动后 post-frame 检查（仅 Windows；标记的版本已追上本机版本时静默清掉，否则弹 AlertDialog，标题“上次更新到 vX.Y.Z 失败了”，内容含失败原因＋“已下载的安装包还在，设置页 → 检查应用更新 → 点‘更新并重启’可再试一次”＋完整日志路径，只有一个“知道了”按钮，弹过就清掉标记）。沙箱测不了自替换最后一步，真机验收：点“更新并重启”→退出→自动拉起后版本号变 0.1.30；失败时重开应弹出失败原因与日志路径。
- ⑤应用退出可靠杀掉核心子进程（用户 2026-12-01 01:34，Windows 0.1.30 两张截图：首页 `listen tcp 127.0.0.1:2080: bind`、节点页 7 个测速全失败；定性：0.1.29 的旧 sing-box 进程没退干净、残留占着 2080；与④同根——应用退出时没有可靠杀掉核心子进程）：①新文件 `lib/core/measurement_core_tracker.dart`（静态登记 `Set<Process>`，`track()` 登记并在 exitCode 后自动摘掉，`killAll()` 杀全部登记进程、等退出最多 5 秒、超时放手不拦退出）；测速核心（`speed_test_core.dart` 的 `WindowsMeasurementCoreOps.start`）起后登记。②托盘“完全退出”走 `_quit()`（先跑 `onBeforeQuit` 收尾，15 秒超时兜底，抛错不拦退出，再 `destroy()`）；`main.dart` 接 `CoreService.shutdownForExit()`（`stop()` 10 秒超时＋`MeasurementCoreTracker.killAll()`，各步 best-effort；只停代理，不停 Windows 服务本身——服务空跑不占端口，下次启动不用再弹 UAC）。③`WindowsSelfUpdater` 加 `beforeExit`／`beforeExitTimeout`（默认 15 秒），`applyUpdate` 在拉起脚本之前 best-effort 跑收尾（失败/超时不拦更新）；更新脚本等待循环后、备份前加 `taskkill /F /IM sing-box.exe`（best-effort，记日志，杀不掉也不拦更新）。④启动 bind 失败诊断（`lib/core/windows_port_owner.dart`：`netstat -ano -p TCP` 找 LISTENING 的 PID 再 `tasklist` 拿镜像名；`lib/core/singbox_core.dart`：`proxyStateStream` 监听里 `ProxyStopped` 带 errMessage 时用正则抠端口，归属是别的程序→中文报错（端口＋进程名＋PID＋“请先关掉它，再点开关启动”，附原始报错）；归属是自家 sing-box→先 `stopVpn()`（5 秒超时）→等 1 秒→复查→还占着就 `taskkill` 该 PID→等 1 秒→复查，回收成功且本轮没重试过就自动再起一次，回收失败报手动 `taskkill /F /IM sing-box.exe` 指引）。
- ⑥开关关着也能测延迟（用户 2026-12-01 01:44，小米安卓：节点页“失败 7 个（7 个核心未启动，打开代理开关后再测速）”；这是 0.1.29 测速统一口径后留下的平台缺口，测速本来就是为了挑节点再连）：首选的临时探测核心在移动端走不通——已核插件源码（flutter_sing_box 3.1.0）：Android 的 `startVpn` 走 `VpnService.prepare()`（会弹 VPN 授权框）＋`BoxService.start()`（起 VPN 隧道），iOS 的 Swift 侧根本没实现 startVpn、隧道是应用自己的 NetworkExtension；起核心＝起系统 VPN，没有无副作用拉起的路。所以退到直连拨测兜底：新文件 `lib/services/direct_latency_probe.dart`（`DirectLatencyProbe`，TCP 握手到节点地址:端口量往返，超时 10 秒、不重试；UDP 协议 HY2/TUIC 的端口本来就没有 TCP 监听，握手探的是同一主机同一端口的 TCP 监听——自家节点 TCP 443 本来就开着，量到的是到这台服务器的直连往返；本机有其他代理如 Clash TUN 在跑时握手会被本机接掉、数会偏小）。口径分开写死：`Node.latencyKind`（`LatencyKind.proxy/direct`）＋`NodesState.speedTestKind`；直连只标“直连延迟”（节点行 tooltip、节点页横幅、自动选择原因都按实际口径写），“代理延迟”只留给核心真实端到端拨测；直连结果不落盘（`SpeedResultStore` 只存代理延迟，直连数写进去会污染自动选择）；开关开着仍走核心端到端、口径不变；Windows 测量核心那路不动。
- 升版：`pubspec.yaml` `0.1.30+31` → `0.1.31+32`（arm64 versionCode 2032；armeabi 1032、x86_64 4032 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.31`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **831/831 全过**（0.1.30 的 783＋本版净新增 48 项：新文件 `direct_latency_probe_test.dart` 4 项＋`subscription_refresh_streaming_test.dart` 3 项＋`windows_port_owner_test.dart` 10 项＋`measurement_core_tracker_test.dart` 3 项；`power_button_logo_image_test.dart` ＋6（arcAlpha 错峰 3、两相位 golden 2、图标尺寸回归 1）；`speed_test_test.dart` ＋2（单节点移动端兜底、直连不落盘）；`nodes_page_test.dart` ＋3（直连/代理/未测横幅）；`app_update_test.dart` ＋8（失败标记组 5、beforeExit 3）；`windows_tray_controller_test.dart` ＋4（退出收尾）；`core_service_test.dart` ＋4（bind 诊断）），`flutter analyze lib test` 零问题。关键覆盖：底图＋三道弧层存在、arcAlpha 最暗按 0→1→2 轮换、两相位 golden（呼吸进度 0.0 与 0.5）、图标尺寸＝按钮直径；流式刷新（慢的挂起时快的先出来、整批不等慢的；我的页点刷新后快的新节点先出来、按钮仍转，走过总闸后按钮恢复、慢的记错）；更新脚本含 taskkill、失败标记读写、beforeExit 在调起前跑／抛错不拦／挂起超时后仍继续；托盘退出先收尾再 destroy；端口归属解析、登记器 killAll、bind 诊断三场景（自家回收自动再起、别家报进程名不重试、非 bind 不动）；直连探测（本机 TCP 回小毫秒、拒连回 null、挂起超时回 null）、移动端关着一键/单节点走直连兜底（出数、口径 direct、不调 Clash API、不动主开关、grpc 也能测到）、直连结果不落盘（重启/刷新后不恢复）、节点页横幅按口径写。沙箱 DNS 通配所有域名（nonexistent.invalid 也解析得出），DNS 失败那项改用注入抛错的连接器测同一条 catch 路。首轮全量 824/831：逐条重建漏了“无启用订阅”那路（只有单节点时 `Future.wait([])` 直接返回、状态卡 loading），`single_node_test.dart` 4 项＋`node_override_test.dart` 2 项失败，已补一次重建（`enabled.isEmpty` 时补 `_rebuildIncremental`）；另 1 项是新加的图标尺寸测试用 `pumpAndSettle` 撞上开着的呼吸动画（repeat 不停），改成只泵一帧；修完重跑全量 831/831。
- 未核实：真机（开关 Logo 脸大小与弧动态、弱网刷新耗时、0.1.30 升 0.1.31 的应用内更新与失败弹窗、旧版开着代理更新重启后新版能连上、手动留旧 sing-box 时新版启动能恢复、开关关着点一键测速 7 个节点出数且标直连延迟；以及 0.1.30 升 0.1.31 的应用内更新）。
- 环境插曲（沙箱 Linux 跑测试用，与代码无关）：沙箱又被重置过，`libgtk-3-dev` 没了（`pkg-config gtk+-3.0` 失败）；这次 apt 缓存里有 134 个 .deb，`dpkg -i` 全装后 `pkg-config` 通了（`libzstd-dev`/`libtiff-dev`/`libgdk-pixbuf-2.0-dev`/`libgtk-3-dev` 四个报依赖错、缺 `gir1.2-gdkpixbuf-2.0-dev` 未装上，但 .pc 文件已齐、测试能编能跑）。

### v0.1.32 开关 Logo 缩小一点点（2026-12-01）

- 用户 2026-12-01 09:35 真机报：开关里的 Logo 1.3 倍看着有些饱满，缩小一点点。改法只一处：`lib/widgets/power_button.dart` 的 `_PowerButtonLogo.logoScale` 从 1.3 改成 1.2（脸高占图 50.2%，1.2 倍后占按钮约 60%；全部金色像素离图心 ≤0.31，1.2 倍后离钮心 ≤0.37 < 0.5，三道弧不被圆 clip 切掉）。其余一律不动：关态去色（Rec.709 灰度）＋Opacity 0.45、信号弧三层＋arcAlpha 错峰逐圈亮起、PowerButtonIcon 的 size 传递（图标＝按钮直径）、外层三圈光晕与 1.0→1.04 缩放。相关注释同步改准（power_button.dart 两处、power_button_logo_image_test.dart 头注释两行；该文件 108 行“1.3 倍也修不到”是 0.1.31 历史注记，留着）。
- 升版：`pubspec.yaml` `0.1.31+32` → `0.1.32+33`（arm64 versionCode 2033；armeabi 1033、x86_64 4033 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.32`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **830/830 全过**（0.1.31 的 831 差 1 项：主代理 0.1.31 的独立复核跑也是 830，计数在 830/831 之间浮动；本次没增删任何测试——改的两个测试文件定义数不变，power_button_logo_image_test 14 项、settings_page_test 23 项；未定位到浮动的是哪一项）；`flutter analyze lib test` 零问题；日志 `~/workspace/031-invest/flutter-test-032.log`。关键覆盖：golden 7 项用 `--update-goldens` 重生成（48/120 开/关、整颗开关 120 开态、呼吸 0.0/0.5 两相位），新 golden 肉眼验收过（Logo 构图与原图一致、弧不被圆 clip 切掉、脸周围留白明显变大）；脸占比实测见下。
- 脸占比实测：120px 开态 golden（`power_button_logo_image_120_on_night.png`，盘面 120×120）里金色像素框 y 266–338、高 73px，73/120 = **60.8% ≈ 61%**（0.1.31 是 77px/120 = 64%）；几何预期 50.2% × 1.2 = 60.2%，两者吻合。整颗开关 golden 的金框全高 120px 是假象——盘面边缘上下各有 2–3 个按钮自身金色描边的像素（y 240–242、359），不是 Logo 金，量脸占比以图标 golden 为准。
- 未核实：真机（开关 Logo 缩小后的观感；以及用户 09:35 顺便让测的 Windows 应用内更新——0.1.30/0.1.31 升 0.1.32 的端到端只能 Windows 真机点，查版逻辑代码侧已核，见 032-changes.md）。

### v0.1.33 规则模式更新下载走代理＋第三方 Trojan 恒为 TLS（2026-12-01）

- ①规则模式更新下载走代理（用户 2026-12-01 11:13 报：开着开关更新和关着一样慢、还是走本地网络，其他代理软件开着代理几秒下完）：根因已核代码坐实——更新器本身走代理（`UpdateHttp`，0.1.16 设计：核心开着先走本机 127.0.0.1:2080 混入站，代理不通才回落直连），但混入站流量还要过核心路由规则；默认规则模式下走代理的域名只有 TikTok/社交/流媒体/测 IP/Google 基础设施五组，`github.com`、`api.github.com`、下载文件的 `objects.githubusercontent.com` 都不在表里，最后落到 `final=direct` 直连出去，所以开着和关着一个速度。修法照抄 `googleInfraSuffixes` 的做法：`singbox_config.dart` 新增 `githubInfraSuffixes`（`github.com`、`githubusercontent.com`，后者覆盖 `objects.`/`release-assets.`/`raw.githubusercontent.com` 三个下载与配置域名），规则模式 route 里与 Google 组并列加一条走 Proxy；DNS 不单列——未列入规则的域名走 DNS final，有节点时本来就是 `dns-proxy`（与 google 组不同：google 组 DNS 单列是历史遗留，0.1.2 之前 final 是直连解析）。全局/直连模式不动，自托管更新通道仍直连，订阅刷新不动。用户侧验证：切全局模式再更新应立即变快（与本次修法同因）。
- ②第三方机场 Trojan 节点全灭（用户 2026-12-01 11:23 报、已用他给的订阅实测确诊：40 个 trojan 全测不出延迟、切过去也没网络，34 个 vmess 能测能用）：根因是 Trojan 协议本身恒为 TLS，但三处解析都没把 trojan 当成恒 TLS——`subscription_parser.dart` 的 `_nodeFromClashProxy` 只认 anytls/hy2/tuic 或显式 `tls == true`，且 `sni` 只给 anytls/hy2/tuic 读 `proxy['sni']`；同文件 sing-box JSON 解析（`nodeTls = anytls || hy2 || tuic || tlsEnabled`）trojan 出站没写 tls 块时同样判 false；同文件 `_nodeFromUriLink` 的 trojan:// 链接没写 `security=tls` 时 tls=false。标准第三方 Clash 订阅的 trojan 条目只有 name/password/port/server/sni/type（无 tls 字段、SNI 在 sni 字段），解析出来 tls=false、sni=null；后果链已核实：tls=false → `_tlsObjectOrNull` 返回 null → 生成的 trojan 出站没有 tls 对象 → 明文 TCP 打到只认 TLS 的 Trojan 服务端 → 测延迟与实际使用全灭；VMess 条目自带 `tls: true` 所以能用。修法：三处 trojan 一律按恒 TLS 处理（与 anytls/hy2/tuic 同一做法）；Clash 解析里 trojan 也读 `proxy['sni']`；另顺手修同一函数里的 transport 缺省：`trojan://` 链接没写 `type` 时默认 TCP（之前默认 ws——VLESS 链接默认 ws 是面板约定，trojan 不是；不修的话即使 tls 对了，出站也会对明文 TCP 服务端做 WS 握手，照样不通；面板自家 trojan 链接都显式带 `type=tcp`，不受影响）。注意：git 历史已核实，MVP（67d5f510）起就是这个形状，不是某版改坏的，是从第一版就有的缺口——面板自家 trojan 链接带 `security=tls`、Clash 输出写 `tls: true`，所以自家的一直能用；测试 fixture 也是按面板形状编的 `tls: true` + `servername`，所以没拦住。
- 升版：`pubspec.yaml` `0.1.32+33` → `0.1.33+34`（arm64 versionCode 2034；armeabi 1034、x86_64 4034 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.33`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **835/835 全过**（0.1.32 的 830＋本版净新增 5 项，见下）；`flutter analyze lib test` 零问题；日志 `~/workspace/031-invest/flutter-test-033.log`。新增回归测试（先写失败测试、再修、再跑过）：`subscription_parser_test.dart` 新增“0.1.33：Trojan 恒为 TLS”组 3 项（第三方形状 trojan Clash 条目 → tls=true、sni 读到；无 tls 块的 trojan sing-box JSON 出站 → tls=true；无 security 参数的 trojan:// 链接 → tls=true 且默认 TCP）；`singbox_config_test.dart` 新增 GitHub 组测试 1 项（两域名在表里、route 恰一条走 Proxy、DNS 不单列且 final 仍是 dns-proxy）与 Trojan 出站测试 1 项（tls.enabled=true、server_name 取 sni）；规则模式 route 规则数断言 8 → 9（两处：fixture 测试与“默认不传 mode”测试；新增 GitHub 组插在 Google 组之后、.cn 之前，[0]–[6] 位置不动）。红灯已实证：三处新解析测试跑出 `Expected: true / Actual: <false>`，config 文件因 `githubInfraSuffixes` 不存在编译失败。
- 未核实：真机（规则模式开着开关更新 0.1.33 应走代理下载、与关着的速度拉开；第三方订阅的 trojan 节点能测延迟、切过去能上网；以及 0.1.32 升 0.1.33 的应用内更新端到端只能 Windows 真机点，查版逻辑与 0.1.32 同一套）。
- 环境插曲（沙箱 Linux 跑测试用，与代码无关）：沙箱又被重置过，`libgtk-3-dev`/`libxi-dev` 没了（`pkg-config gtk+-3.0` 失败、原生资产编不过）；按 0.1.29 的老办法修回：`apt-get update`（这次缓存是热的，29 秒）→ `libzstd1` 先降级到原版号 `1.5.5+dfsg2-2build1.1`（Hatch 定制版 `+hatch2` 装不上 `libzstd-dev`）→ `apt-get install libgtk-3-dev libxi-dev clang`，`pkg-config` 通了。

### v0.1.34 Windows 应用内更新换启动方式＋拉起后验日志（2026-12-01）

- 主修：应用内更新至今一次没成功过（用户 2026-12-01 15:53 总结：成功的更新都是手动在 PowerShell 里跑脚本；0.1.32、0.1.33 两次应用内更新都静默失败）。两例实证：0.1.32 应用内更新无日志、无 .failed、脚本文件还在，应用退了、什么都没发生；0.1.33 应用内更新（15:38）staging-0.1.33 与 updater-0.1.33.ps1 已生成（zip 14:50 已下好），但无 update-0.1.33.log、无 .failed、文件没换。应用侧（下载／解压／写脚本）是好的，脚本本身手动跑也能换文件。问题在 `launchUpdaterAndExit`：`await Process.start('powershell', [...], mode: ProcessStartMode.detached)` 不抛错、exit(0) 照跑，但 detached 的 PowerShell 子进程根本没执行脚本。修法：`PowerShellWindowsUpdateRunner.launchUpdaterAndExit` 改成 `cmd.exe /c start /min powershell -NoProfile -ExecutionPolicy Bypass -File <脚本绝对路径>`——`start` 起的进程不是 Dart 进程的子进程，父进程退出后照常跑；`/min` 让 PowerShell 窗口最小化起，不闪黑框。`buildLaunchCommand(scriptPath)`（纯函数）：argv 是 `['cmd.exe', '/c', 'start', '/min', '', 'powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath]`，空字符串是 `start` 的窗口标题占位（第一个带引号的参数会被 start 当成标题，不占位的话带空格的脚本路径可能被误读）。启动命令、isWindows、exitApp 均可注入（测试用；真机默认 `Process.start`／`Platform.isWindows`／`exit`）。
- 拉起后验日志（静默失败是这次最糟的部分，必须修掉）：`launchUpdaterAndExit` 接口加了 `required File logFile` 与 `logWaitTimeout`（默认 5 秒）：调起后轮询 `update-<版本>.log`（脚本第一行动作就是写日志，跑起来 1 秒内就该有；轮询间隔 250ms），出现了才 exit(0)；一直没出现就抛 `UpdateException.install`，不静默退——消息里含原因、等的秒数、日志文件名与手动跑脚本的完整命令（`powershell -NoProfile -ExecutionPolicy Bypass -File "<脚本绝对路径>"`），调用方原样显示。`applyUpdate` 里旧日志先清掉再调起（重试同一版本时上次残留的日志会让轮询立刻“看到”、直接退出，等于没验）。
- 脚本侧（`buildUpdaterScript` 生成的 updater 脚本）：“拉起新版”那步 `Start-Process` 加 `-WorkingDirectory $installDir`，`-PassThru` 拿进程对象，拉起后等 2 秒、用 `Get-Process` 验一下新进程在不在，结果写进日志（“新版已拉起（PID …）”／“新版拉起后进程不在（PID …），请手动双击 … 启动”）；回滚拉起旧版的两处也同款加 `-WorkingDirectory`。拉起失败只记日志、不抛错（文件替换本身已成功，.failed 标记是给“更新失败”准备的，这里不写，免得下次启动误弹）。**如实写清：这处是诊断手段，不是主修——拉起失败只在 0.1.32 手动跑时出现过一次（文件换了、日志写成功，但窗口没拉起来），0.1.33 手动跑（15:50）客户端自己起来了、版本号是 0.1.33，是单次偶发、不是稳定复现；工作目录解释已排除（启动那几步都不依赖工作目录），原因仍未定。脚本是运行中的版本生成的，0.1.34 里的脚本改动只在从 0.1.34 往后更新时才生效；0.1.33→0.1.34 这一跳用的是新启动方式。**
- 升版：`pubspec.yaml` `0.1.33+34` → `0.1.34+35`（arm64 versionCode 2035；armeabi 1035、x86_64 4035 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.34`、`test/settings_page_test.dart` 4 处版本号同步改。
- 测试：`flutter test` **845/845 全过**（0.1.33 的 835＋本版净新增 10 项）；`flutter analyze lib test` 零问题；日志 `~/workspace/031-invest/flutter-test-034.log`。新组 `test/app_update_test.dart`「Windows 应用内更新（0.1.34）：cmd/start 启动＋拉起后验日志」10 项：`buildLaunchCommand` 精确 argv 1 项＋带空格路径原样透传 1 项；`waitForLogFile` 3 项（已在立刻 true／中途出现 true／一直不出现超时 false）；启动器 3 项（日志出现→cmd/start 命令＋exit(0)；日志不出现→抛 install 错含手动命令、不退出；非 Windows 报不支持）；脚本生成 1 项（三处 Start-Process 都带 `-WorkingDirectory $installDir`、含 `-PassThru`／Get-Process 验进程／两句拉起日志）；applyUpdate 1 项（旧日志先清掉、调起器拿到 `update-<版本>.log` 路径）。
- 未核实：真机（0.1.33→0.1.34 的应用内更新端到端：点“更新并重启”→应用退出→脚本跑起来、日志出现→文件换掉→新版自己拉起来、版本号变 0.1.34；以及失败时弹出的原因与手动命令）；脚本侧改动（WorkingDirectory＋拉起后验进程）要到 0.1.34→下一版那跳才生效，本次真机验不到。沙箱 Linux 跑不了 cmd.exe／PowerShell：新启动方式的真实存活只能 Windows 真机验；沙箱只验到 argv 拼装、轮询逻辑与脚本生成。
- 环境插曲（沙箱 Linux 跑测试用，与代码无关）：沙箱又被重置过，`libgtk-3-dev`／`libxi-dev`／`clang` 没了，`libzstd1` 又是 Hatch 定制版 `+hatch2`；系统 os-intent 回放进程（PID 814 `apt-get update`）占着 apt lists 锁、dpkg 锁是空的，直接 `sudo dpkg -i /var/cache/apt/archives/*.deb`（133 个，rc=0）装回：gtk 3.24.41、clang、libzstd1 降级到 `1.5.5+dfsg2-2build1.1`，`pkg-config` 通了。

### v0.1.35 Windows 新增单文件安装包（Inno Setup）＋便携版 zip 不变（2026-12-01）

- 新增：Windows 每版出两个包——便携版 zip（zhexuexi-windows-<版本>.zip）保持不变，新增单文件安装文件 zhexuexi-windows-<版本>-setup.exe（Inno Setup 6，.iss 在 apps/flutter_client/tool/windows-installer/zhexuexi.iss）。
- 安装包：不提权（PrivilegesRequired=lowest），默认装到用户文件夹 {localappdata}\哲学系（用户可写，应用内更新不用管理员权限、照常工作）；安装向导“选择目标位置”页可自选路径；装的内容与便携版 zip 完全一致（哲学系.exe＋data/＋DLL）；装完建桌面快捷方式（默认勾选）与开始菜单快捷方式（含卸载快捷方式），应用和功能里能卸载，装完可勾选直接启动。AppId {{93ACA344-5FD2-4326-A486-CC6D6EE9C785}（固定不变，升级与卸载认它）。不签名（用户 2026-11-28 定先不买证书）：首次运行 SmartScreen 会拦一次，点“更多信息 → 仍要运行”。
- 应用内更新逻辑不动：它下 zhexuexi-windows-<版本>.zip、替换 exe 所在目录的文件。已核代码确认 installDir 取自运行中 exe 的路径（windows_self_update.dart：_defaultExecutablePath() => Platform.resolvedExecutable，installDir = File(...).parent），不是写死的便携版路径——安装包方式装完，更新照常走。用户数据不在安装目录里（整文件夹换版的更新跑过多次、订阅与设置都没丢），安装版与便携版用同一份数据。
- CI：windows job 现有流程不变（先产 Release 文件夹产物），随后同一 job 里装 Inno Setup（choco 装 iscc）、把 Release 文件夹原样拷到 tool\windows-installer\staging\、跑清单校验、iscc 编出 setup exe；两个产物都作为 CI 产物上传（windows-<版本> 与 windows-setup-<版本>）。版本号不写死在 .iss 里：CI 用 /DMyAppVersion 传入（tag 名或 version 输入，去 'v' 前缀；不像 x.y.z 就直接报错）。
- 打包表单示例域名（用户 2026-12-01 17:07 截图指出）：`build.yml` 里 `remote_config_domain` 的示例写着真实域名 `cc.jiankong.cf`，改成示例域名 `update.example.com`（文件头注释第 25 行、workflow_dispatch 说明第 87 行、两处校验报错文案第 205/465 行）；第 209/469 行的 `https://cc.jiankong.cf/client-config.json` 是代码里真正的默认值，不是示例，不动；顺手 grep 过 build.yml，示例、注释与报错文案里再无真实域名/IP。
- 文档示例域名收尾（与 build.yml 同款）：`docs/github-manual-build.md` 第 83/212 行的示例域名改成 `update.example.com`；顺手全仓扫过，`tools/package-apk.ps1` 第 315 行报错文案里的“比如 cc.jiankong.cf”也改成示例域名（第 35 行真正的默认值 `DefaultRemoteDomain = 'cc.jiankong.cf'` 不动）；其余命中都是操作事实或历史记录（`docs/api/remote-config.md` 的 Worker 直出地址、`tools/package-apk-README.md` 写的默认值、`PATCH_NOTES.md`、DEV-PLAN.md 的脱敏检查 grep 本身），一律不动。
- 防漂移：tool/windows-installer/check_installer_manifest.py 校验 .iss 的 [Files] 与便携版 zip 内容一致（每个文件都被覆盖、每条 [Files] 都匹配到文件、根目录有 哲学系.exe、版本号必须用 {#MyAppVersion} 且 .iss 有未定义就报错的守卫）；CI 编安装包前先跑它（--dir 指着 staging/），对不上就直接失败。配套单测 tool/windows-installer/test_check_installer_manifest.py 12 项全过；沙箱里还用真 0.1.33 zip 跑过一次校验，通过（37 个文件全覆盖）。
- 规则模式境外默认走代理（用户 2026-12-01 16:25 报：nodeseek.com 规则模式打不开，页面壳子出来、数据拉不到，论坛自己的 "Oops! Nework Error" 页；全局模式正常）：根因已核代码坐实——规则模式是纯白名单，`singbox_config.dart` 里只有六组域名后缀走 Proxy（TikTok/社交/流媒体/测 IP/Google/GitHub），`.cn` 直连、其余全部落 `route.final=direct`，代码里没有任何 GEOIP 判断；nodeseek.com 不在任何一组里，直连到这个境外站不通。之前 Google（0.1.2）、GitHub（0.1.33）都是往白名单里补一个域名，漏一个坏一个。修法：规则模式改成标准客户端的做法——境外（非中国 IP）默认走 Proxy，中国 IP 直连；六组白名单保留（显式规则，行为不变）、`.cn` 直连保留、自定义规则仍插在最前面优先于内置（自定义直连在规则模式下仍是唯一的例外口）。顺序即语义：sniff、私网旁路、自定义规则、六组白名单 → Proxy、`.cn` → direct、geoip-cn → direct、其余落 `final=Proxy`（有节点时；无节点时 final 回落 direct，不指不存在的 Proxy 组，与全局模式同一守卫）。
- 机制选了随应用捆库（①），没选核心自己下载（②）：离线优先——首跑不用联网就能分流；②首跑要联网拉库（GitHub 在国内直连常被拦、走代理下载又依赖节点已就绪），且 sing-box 只在库缺失时下载、没有内置更新。库是 SagerNet/sing-geoip 的 `geoip-cn.db`（只有中国 IP 段，约 210KB；只用 `geoip: ["cn"]` 这一码，不用 3.6MB 全量库），Release 20261112，SHA-256 `b521624fd22ce8dd8d1df31abe1f6ab88639d595728a3fed85d38db5eadbef8c`，随应用打包在 `assets/geoip-cn.db` 里；启动配置前由 `lib/core/geoip_database.dart` 的 `GeoipDatabase.ensure()` 拷到应用支持目录（内容一致不重写、应用更新带了新库时重写），配置里 `route.geoip.path` 指过去（只写 path，不写 download_url/download_detour——库由应用自己管，核心不下载）。更新办法：发版前跑 `tool/update_geoip_db.py`（从 sing-geoip 最新 Release 下载、验 SHA-256 对上才写盘）；库旧了只会让新 IP 分错（中国 IP 匹配不到就落 final=Proxy，能通、只是走了代理），不会断网。
- 缺库 loud 失败、不静默回直连（两层）：`CoreService.applyNodes` 在规则模式有节点时先 `ensure()`，拷不出来返回 `ok:false`（不写文件、不重载，旧配置继续跑，首页/模式切换的 SnackBar 与 errorMessage 显示“规则库 geoip-cn.db 未就绪……”）；`SingboxConfigBuilder.build` 没拿到路径时也不写 geoip 规则、但 final 仍是 Proxy（fail-closed：中国 IP 会多走代理，绝不静默回 direct）。全局／直连模式不用这个库，库坏了也能切过去；诊断导出用 `existingPath()` 只读路径、不写盘，快照与线上配置一致。
- schema 快照补丁（不补推上去规则模式就切不进去）：插件内置的 sing-box 1.14 schema 快照里本来没有 geoip——上游 schema 生成器把 geoip 标了 `schema:"omit"`（值是动态国家码、无法枚举），所以快照里缺 `route.geoip` 与规则 `geoip`；核心运行时支持（`option/route.go` 的 GeoIPOptions 与 `option/rule.go` 的 DefaultRule.GeoIP，1.14.4 已核对），按 0.1.10 补 tun.stack 的先例把这两个字段补进 `packages/flutter_sing_box/assets/schemas/singbox_schema.json`（新增 GeoIPOptions def、RouteOptions.geoip 引用、Rule 默认分支 geoip 字段，形状照抄上游 struct 与快照里 domain_suffix 的 Listable 写法；只加 32 行、零删除），另在 `config_validator.dart` 头注释写清原因。
- 升版：`pubspec.yaml` `0.1.34+35` → `0.1.35+36`（arm64 versionCode 2036；armeabi 1036、x86_64 4036 按惯例同步进一位）、`lib/brand/remote_config.dart` `appVersion` → `0.1.35`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 里 0.1.34 的夹具串（updater-0.1.34.ps1、update-0.1.34.log、staging/backup-0.1.34、version: '0.1.34'）同步改成 0.1.35（组名“Windows 应用内更新（0.1.34）”是功能引入版本的标注，不动）。
- 测试：`flutter test` **860/860 全过**（0.1.34 的 845＋本版 Dart 测试净新增 15 项：singbox GEOIP 组 7＋validator 1＋geoip_database 4＋core_service 3）；`flutter analyze lib test` 零问题；日志 `~/workspace/031-invest/flutter-test-035.log`。最后 1 项（导出诊断包弹窗）曾两次全量都败：根因是 `_exportDiagnostics` 直接 new 真 `GeoipDatabase()`，其 `existingPath()` 里的真实文件 IO 在 fake-async 测试区里永不回包（不是抛错，是挂起，try/catch 盖不住），诊断导出卡住、弹窗出不来；修法是 `CoreService` 加公开 getter 暴露已注入的库实例，诊断导出复用它（与 applyNodes 确保的是同一份库；测试里拿到的是 fake），并删掉 `settings_page.dart` 里多余的 import；通道 mock 试过，无用（mock 只能解通道，解不了 `file.exists()` 的真实 IO），已撤掉。
- 未核实：真机（沙箱 Linux 跑不了 iscc：.iss 只能靠仔细审＋CI 编译来验，没声称沙箱验过安装。须 Windows 真机验：双击 setup exe → 选路径 → 装完启动 → 桌面与开始菜单快捷方式在 → 应用和功能里能卸载 → 应用内更新照常；CI 首次编安装包要看 Actions 日志确认 choco 装 iscc 与 iscc 编译都过了。规则模式 GEOIP 也须真机验：规则模式下 nodeseek.com 能打开、百度等中国站直连、自定义规则仍优先）。

### v0.1.36 修 0.1.35 真机启动失败：内联 geoip 规则改走 rule_set（2026-12-01）

- 故障（用户 2026-12-01 19:32 报，Windows 安装包与安卓都一样）：新客户端启动不了，核心报 `FATAL initialize router: parse rule[9]: geoip database is deprecated in sing-box 1.8.0 and removed in sing-box 1.12.0`。根因已核上游源码坐实——sing-box 1.12 起内联 `geoip`/`source_geoip` 规则字段直接作废（v1.14.4 `route/rule/rule_default.go:127-132` 里规则带 geoip 就无条件返回这个错），跟 `route.geoip.path` 配没配、库文件对不对都无关；生成配置的代码、库文件、校验器本身都没问题，错在用了已废的规则写法。`option/route.go` 里 `GeoIPOptions` 字段还在、schema 校验也放过，只有真 sing-box 跑起来才拒——这就是 0.1.35 的单元测试（860 项全过）没拦住的原因。
- 修法：改走 rule_set（sing-box 1.12+ 的正途）。库以编译好的二进制规则集形式打包：SagerNet/sing-geoip 的 `geoip-cn.db`（Release 20261112，SHA-256 `b521624f…`）经测试机 sing-box 1.14.4 `geoip export cn` 导出 JSON 规则集、再 `rule-set compile` 成 `assets/geoip-cn.srs`（34,259 字节，SHA-256 `a95ffd624ecccc5f15f0ae588428515a9bf8253bfa79dd7d94ab4c83ab8cfbad`）；`GeoipDatabase` 改成拷 .srs 到应用支持目录、返回 .srs 路径（类名与 `ensure()`/`existingPath()` 调用形状不动，缺库仍 loud 失败）；配置生成删 `route.geoip` 与 `{'geoip': ['cn']}` 规则，改成 `route.rule_set=[{'tag':'geoip-cn','type':'local','format':'binary','path':<srs路径>}]`＋规则 `{'rule_set':'geoip-cn','outbound':'direct'}`（位置不变，仍在 .cn 域名规则之后）；六组白名单、.cn 规则、final=Proxy（境外默认走代理）与 fail-closed 语义原样保留——没给路径时不写 rule_set 段也不写这条规则，final 仍是 Proxy。`assets/geoip-cn.db` 从包里移除（只留在更新脚本里当生成 .srs 的源）。
- 校验器：删掉 0.1.35 加的 geoip 快照补丁——vendored 插件 `packages/flutter_sing_box/assets/schemas/singbox_schema.json` 里 0.1.35 加的 32 行（GeoIPOptions def、RouteOptions.geoip 引用、Rule 默认分支 geoip 字段）全部删掉，删完与上游 3.1.0 的 diff 只剩 0.1.10 的 tun.stack 补丁（8 行）；`config_validator.dart` 头注释的快照补丁段同步删掉。rule_set 是 1.14 标准字段，schema 直接认，不用补。
- 更新脚本：`tool/update_geoip_db.py` 改成产出 .srs——下载 geoip-cn.db 与官方 .sha256sum、验 SHA（对不上直接退出、不写盘，纪律不变），然后 `sing-box geoip export cn` 得 JSON 规则集，再 `sing-box rule-set compile --output assets/geoip-cn.srs`。脚本需要 sing-box 二进制：PATH 里有就用，没有就明确报错、告诉操作者在有 sing-box 的机器上跑（测试机 `/usr/local/bin/sing-box` 1.14.4 有；沙箱里没有，别在沙箱跑）。
- 升版：`pubspec.yaml` `0.1.35+36` → `0.1.36+37`（arm64 versionCode 2037；armeabi 1037、x86_64 4037 按惯例同步进一位，CI 按 pubspec build 号自动算）、`lib/brand/remote_config.dart` `appVersion` → `0.1.36`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 里 0.1.35 的夹具串（updater-0.1.35.ps1、update-0.1.35.log、staging/backup-0.1.35、version: '0.1.35'）同步改成 0.1.36。
- 测试：`flutter test` **861/861 全过**（0.1.35 的 860＋本版净新增 1 项：规则模式配置里不含 geoip/source_geoip 键的回归测试）；`flutter analyze lib test` 零问题；日志 `~/workspace/031-invest/flutter-test-036.log`。新门禁（0.1.35 的教训）：生成的规则模式配置已拿到测试机真 sing-box 1.14.4 上跑 `sing-box check`，通过（见改动记录 `~/workspace/031-invest/036-changes.md`，含完整输出）。
- 未核实：真机（沙箱 Linux 跑不了 iscc：安装包要看 CI 日志＋用户真机验——0.1.35 的老规矩不变；规则模式 GEOIP 真机验：规则模式下 nodeseek.com 能打开、百度等中国站直连、自定义规则仍优先；0.1.35→0.1.36 应用内更新端到端——这次走的是 0.1.35 的新启动方式，理论上该通了，等用户真机验）。

### v0.1.37 三通道更新源＋换品牌补全＋打包表单去默认值＋规则模式 geosite-cn 直连（2026-12-02）

- 三通道更新源：阿里云 OSS＋GitHub＋自家服务器，客户端按 OSS → GitHub → 自家服务器顺序自动兜底；设置里可固定选一个，默认自动；三个地址走远程配置（`update.oss_base_url`／`update.oss_version_path`／`update.server_base_url`／`update.version_path`），改完重签发布、下次启动生效，不用发新版。OSS 通道与自托管通道共用版本描述 JSON 契约（`{version, download_url, sha256, release_notes}`，另可按平台分 `android`／`windows` 对象；sha256 须 64 位 hex 才认）；自托管那路 0.1.36 前是空实现，本版接上（只直连，不走代理）；OSS 走 UpdateHttp（代理优先回落直连）。设置页新增“更新通道”行（标题旁感叹号按钮 → 帮助弹窗）＋选择弹窗（4 个选项各带地址／示例占位副标题）；“检查应用更新”副标题改成三通道口径。地址走远程配置，客户端不设覆盖输入框（有意的：换通道不发新版）。自家服务器落点已定：管理面板机 Caddy 静态托管，域名 `update.jiankong.cf`（须先加 A 记录），文件放 `/var/www/update/`，工具在 `tools/update-server/`（Caddyfile.example、make-version-json.py、upload-update.sh、README）。
- 三通道教程两份：客户端仓新建 `TUTORIAL.md`（三通道怎么配、怎么换自家服务器、阿里云 OSS 怎么开桶；直达链接：OSS 控制台 <https://oss.console.aliyun.com/overview>、Caddy 官方文档 <https://caddyserver.com/docs/>）；面板内教程页的改动写成 `~/workspace/031-invest/037-panel-tutorial-note.md`（仓库 TUTORIAL.md §3.1“更新”后与面板内教程页 `tut-panel-start` 各加一段，附原文引用），主代理放到下一版面板里。`docs/api/remote-config.md` 的 `update` 一节加 oss 两个字段，自托管行“尚未启用”改成 0.1.37 已接线。
- 补全换品牌：打包表单加 `panel_api_base`、`config_repo`、`verify_public_key` 三项；两 job 各加“换品牌注入”步骤（替换三处写死项——包内默认面板地址 `bundledPanelApiBase`、GitHub Raw 地址 `rawConfigUrl`、验签公钥 `remoteConfigPublicKeyBase64`，另有更新通道的 `repoOwner`／`repoName` 与 `config_repo` 一起换；带“没找到就 throw”守卫与格式校验；五项要么全填、要么全空，push tag 时全空跳过）。新增 `tools/brand-setup/generate-brand-keys.py`＋README（给新部署者生成全新 Ed25519 密钥对＋keystore 与随机密码，只生成新的，绝不含用户凭证）。换品牌教程写进 `docs/github-manual-build.md`（新增 §6，从零部署一套自己的）。
- 打包表单去默认值：`brand_name`、`remote_config_domain`、`panel_api_base`、`config_repo`、`verify_public_key` 五项改 required，每次运行必填（不填跑不起来）；`version` 留空自动+1、`platform` 默认 all、`logo_url` 选填；签名 4 项是 Secrets。替换逻辑的机器匹配串（如 `https://cc.jiankong.cf/client-config.json` 是源码真正默认值）不动；给人看的示例仍是 `update.example.com`。
- 规则模式加 geosite-cn 域名直连（淘宝／京东慢的修法）：根因是淘宝／京东既不在六组代理白名单里、又不是 .cn，DNS 走代理拿到境外 CDN IP，geoip-cn（按 IP）认不出，落 final=Proxy，整站流量绕美国一圈。修法是内置 geosite-cn.srs（SagerNet/sing-geosite 最新 Release `20261201145155` 的 `geosite-cn.db`，280,795 字节，SHA-256 `3ef736ae…`，测试机真 sing-box 1.14.4 导出＋编译成 `assets/geosite-cn.srs`，58,312 字节，SHA-256 `02058721…`，18,652 个域名；注意：库里的分类名是 `geolocation-cn` 不是 `cn`，`export cn` 报 `code cn not exists!`）。接两处：route 规则 `{'rule_set': 'geosite-cn', 'outbound': 'direct'}` 放在 `.cn` 之后、geoip-cn 之前；DNS 规则 `{'rule_set': 'geosite-cn', 'server': 'dns-direct'}` 放在六组之后；0.1.36 的 geoip-cn 行为不动。覆盖检查（SSPanel 显式清单，真表实测）：taobao.com、tmall.com、alicdn.com、jd.com、360buyimg.com、baidu.com、bilibili.com、qq.com、163.com——9 个全在表里，不用补显式直连规则。重叠检查（真表实测）：六组与 geosite-cn 有 11 处重叠（tiktok 1 处、Google 10 处），代理组优先（route 与 DNS 里代理组规则都在 geosite-cn 规则之前，测试里断言）。缺库按现有 fail-closed 口径（没给路径不写规则、final 仍 Proxy，applyNodes 层 loud 失败）。更新脚本 `tool/update_geosite_db.py`（照抄 geoip 那路，导出后自动跑 9 域名覆盖检查，缺一个就不写 .srs）。
- 升版：`pubspec.yaml` `0.1.36+37` → `0.1.37+38`、`lib/brand/remote_config.dart` `appVersion` → `0.1.37`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 里 0.1.36 的夹具串同步改成 0.1.37。
- 测试：`flutter test` **891/891 全过，EXIT=0**（0.1.36 基线 861，新增 30 项；最终树重跑，日志 `~/workspace/031-invest/flutter-test-037b.log`）；`flutter analyze lib test` **No issues found**。新增：`test/update_channels_test.dart`（parseVersionJson、OSS／自托管 fake Dio、兜底顺序、固定通道、RemoteConfig oss 字段往返、通道选择持久化）；`test/singbox_config_test.dart` 新组“规则模式 GEOSITE”（两库顺序、只给一边、fail-closed、重叠代理优先、无节点／全局／直连不写；回归测试扩展为同时禁内联 `geosite` 键）；`test/geoip_database_test.dart` 加 geosite 三项；`test/core_service_test.dart` 规则模式测试改两库断言、加 geosite loud 失败一项；`test/app_update_test.dart` 自托管组重写为真拉取、三通道顺序组加两项。测试机真 sing-box check（规则模式配置）：**通过**（sing-box 1.14.4，EXIT 0；反向对照内联 geosite 报 FATAL、EXIT 1），见改动记录 `~/workspace/031-invest/037-changes.md`。推仓脚本 dry-run 通过（`push-client-058.py`，24 改、12 增、0 删，未推送）。
- 未核实：真机（0.1.36→0.1.37 应用内更新这一跳是本版硬验收，须等发版后用户真机点一次；OSS 真桶还没建、自家服务器 Caddy 还没装，这两条通道的真机验证待补；淘宝／京东走直连的效果看真机流量走向；Windows 打包与 build.yml 新步骤只做了 YAML 校验，须看 CI 日志）。

### v0.1.38 重启后恢复上次选的节点（2026-12-03）

- 故障（用户 2026-12-03 13:34 报）：客户端每次重新打开都会默认选择第一个节点，而不是上次使用的节点。根因已核代码坐实——`selectNode` 只把选中写进磁盘 sing-box 配置的 selector `default` 字段（`CoreService.updateSelectorDefault`），而界面层的 `selectedNodeName` 从不落盘；重启后 `NodesNotifier` 从空状态重建，`_rebuildFromCache` 里内存选中是 null，直接回落 `SingboxConfigBuilder.defaultNodeName`（第一个直连节点）。更糟的是重启后配置是重新生成的，生成时拿的也是内存里的选中（null），新生成的 `default` 会把磁盘上旧的 `default` 盖回第一个节点——所以两层都回到第一个节点。
- 修法：新增 `lib/services/selected_node_store.dart`（`SelectedNodeStore`，SharedPreferences 存一条 JSON 记录，0.1.25 测速结果落盘同款写法）：选中成功时 `selectNode` 落盘（手动与自动选择都存，不然重启后恢复的会是更早的手动选择）；刷新重建列表时内存里没有选中（重启后第一轮）就读落盘记录恢复，节点不在了再回落默认规则。记录按订阅＋节点标识存（订阅 id＋去重键＋名字）：恢复时先按去重键认（内容键，与订阅无关——多订阅合并去重后同一内容只留第一条，凭内容还能找回同一台；本地改动过的节点凭 `originDedupKey` 也认），再按同一订阅＋同名，最后按同名；都对不上回落默认。自动选择模式：开着自动选择时内存里已有选中的节点，刷新优先认它，不拿落盘的手动选择去盖；自动选择开关本身不持久化（现有行为不变）。改名后选中跟着新名字走（`updateNodeOverride` 里落盘的记录一起更新）；退出登录/换绑时落盘的选中一起清掉，不让新账号继承。配置生成不用改：恢复后 `selectedNodeName` 已是上次的节点，开关拨起时生成的配置默认出站就是它。
- 升版：`pubspec.yaml` `0.1.37+38` → `0.1.38+39`、`lib/brand/remote_config.dart` `appVersion` → `0.1.38`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 里 0.1.37 的夹具串同步改成 0.1.38（组名“自托管通道（0.1.37 已接线）”是功能引入版本的标注，不动）。
- 测试：新增 `test/selected_node_test.dart` 12 项（SelectedNodeStore 存取往返／坏 JSON／clear＋NodesNotifier 8 项：手动选节点重启恢复、保存的节点没了回落默认、刷新不丢选择、单条订阅刷新不丢选择、自动选择的节点也落盘、多订阅同名节点按订阅＋去重键存（恢复后同名取第一条——名字状态分不出两条同名节点，是既有限制，见测试注释）、改名后重启跟新名字、退出登录清选中；重启用 dispose 旧 container＋同一套 overrides 建新的模拟，mock 偏好全局共用）。`flutter test` **903/903 全过，EXIT=0**（0.1.37 基线 891＋本版净新增 12 项；日志 `~/workspace/031-invest/flutter-test-038b.log`）；`flutter analyze lib test` **No issues found**。全量第一遍 2 项败在 `speed_test_test.dart` 的切换失败用例：新持久化让上一个用例选的节点被下一个用例的 refresh() 恢复回来（mock 偏好全局共用），修法是在该文件 setUp 里清掉 SelectedNodeStore（0.1.25 测速结果同款隔离），不是产品代码的问题。环境插曲（沙箱重置过，`libgtk-3-dev`／`libxi-dev`／`clang` 没了、`libzstd1` 又是 Hatch 定制版 `+hatch2`、`/var/cache/apt/archives` 是空的）：系统 os-intent 回放进程占着 apt 锁、apt-get update 卡了 11 分钟没下载——绕开它，从 azure.archive.ubuntu.com 直接 curl 索引、解析依赖闭包、52 个 GTK 开发包＋clang 10 个包分两批 `dpkg -i` 装回（libzstd1 按 0.1.35 的先例降级到 `1.5.5+dfsg2-2build1.1`、libtiff6／libxi6 升到与 -dev 包版本对齐的版）；回放后来也跑完了，apt 索引已就位。
- 未核实：真机（Windows 与安卓各重开一次、切节点、再重开看是不是上次那个节点；订阅刷新后节点还在/没了两种情形）。

### v0.1.39 修更新后留黑窗口、关掉它客户端也跟着关（2026-12-03）

- 故障（用户 2026-12-03 16:04 报，0.1.37→0.1.38 更新后）：更新本身全程成功——日志：15:20:26 开始更新、15:20:28 主进程已退出并备份、15:20:30 复制新版、15:20:30 拉起新版、15:20:33 新版已拉起（PID 17216）、15:20:33 更新成功；但更新后留下一个黑窗口（标题栏 cmd.exe），关掉它客户端也跟着关。Documents\updates 里 updater-0.1.36/0.1.37/0.1.38.ps1 三个脚本全在，一个都没自删。
- 成因（已核代码坐实）：客户端 windows/runner/main.cpp 里 `AttachConsole(ATTACH_PARENT_PROCESS)`——脚本经 Start-Process 拉起的新版是更新脚本 PowerShell 的子进程，启动时挂到了父控制台上；PowerShell 退出后控制台本该关掉，但客户端还挂在上面，控制台就一直留着；用户一关窗口，CTRL_CLOSE_EVENT 把客户端一起杀掉。新版 exe 是 WIN32 图形程序、本身不挂控制台，是 main.cpp 主动挂上去的。脚本自删靠不住：执行中的脚本文件被锁着，finally 里 SilentlyContinue 白跑了；_cleanStale 在下次更新准备时删旧脚本也会撞上同一把锁（旧更新脚本的 PowerShell 进程还活着）。
- 修法：①脚本拉起新版与回滚两处改走 `cmd /c start "zhexuexi-update" /d <安装目录> <exe>`（start 的父进程 cmd.exe 退出得比客户端初始化快，跟更新脚本的控制台、进程树彻底没关系；标题不能留空——PowerShell 5.1 调原生命令时会丢掉空字符串参数，空标题会被当成程序名、exe 路径被误读成标题）；新版拉起带 `--no-console`，新版 main.cpp 见到标记跳过 AttachConsole（确定性保险，标记从传给 Dart 的参数里去掉、Dart 层看不到；双击、flutter run、从终端跑不带标记，行为不变）；回滚拉起旧版不带标记（旧版不认它）。②更新脚本的 PowerShell 窗口彻底隐藏：powershell 加 `-WindowStyle Hidden`（/min 只最小化、任务栏里还看得见）；cmd /c start 这条路本身不动（0.1.32/0.1.33 的教训），拉起后等日志出现才退出的逻辑也不动。③应用侧兜底清理：每次启动时清掉 Documents\updates 里残留的 updater-*.ps1 与 staging-*（失败标记与日志、backup 不动，留给下次更新准备时的 _cleanStale）。
- 升版：`pubspec.yaml` `0.1.38+39` → `0.1.39+40`、`lib/brand/remote_config.dart` `appVersion` → `0.1.39`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 里 0.1.38 的夹具串同步改成 0.1.39（组名“自托管通道（0.1.37 已接线）”是功能引入版本的标注，不动）。
- 测试：新增启动清理测试 1 项（只清旧 updater 脚本与 staging，标记/日志/备份不动）；更新相关测试按新行为改（buildLaunchCommand 加 -WindowStyle Hidden、脚本生成断言改 cmd /c start＋--no-console＋按路径验进程）。`flutter test` **904/904 全过，EXIT=0**（0.1.38 基线 903＋本版净新增 1 项；日志 `~/workspace/031-invest/flutter-test-039.log`）；`flutter analyze lib test` **No issues found**。全量第一遍 2 项败在脚本生成测试：断言按 `Start-Process`／`-WorkingDirectory`／`cmd /c start`／`--no-console` 这些词全串匹配，但它们在脚本注释里也有——改成按可执行行的完整形态断言后全过（不是产品代码的问题）。环境插曲（沙箱又被重置过，libgtk-3-dev／libxi-dev／clang 没了、/tmp/debs 也没了）：apt-get update 直接能跑（36 秒拉完 72MB），装包卡在 libzstd1 的 +hatch2 定制版与 libzstd-dev 的精确版本依赖冲突——按 0.1.35 的先例把 libzstd1 降级到 stock `1.5.5+dfsg2-2build1.1` 再装，pkg-config 通了。
- 未核实：真机（下次更新时全程看不到黑窗口；更新完关掉任何窗口客户端都不受影响；Documents\updates 里旧 updater-*.ps1 应被清掉；Windows 与安卓各一次 0.1.38→0.1.39 应用内更新）。

### v0.1.40 更新通道列表只显示通道名＋配置状态（2026-12-04）

- 设置页“更新通道”选择弹窗与设置行不再显示任何 URL/域名（用户 2026-12-04 拍板）：每行只显示通道名，副标题改成配置状态——阿里云 OSS 与自家服务器显示“已配置/未配置”，GitHub 显示“可用”，自动仍是三通道顺序副标题。选择行为、固定通道查版流程、更新下载逻辑一律不动；未配置的通道照旧可选，选中后查版失败时按现有 notEnabled 文案报错。
- 状态判定直接复用更新源自己的启用条件，不另发明一套（远程配置 v4 的教训）：OSS 只看 `updateOssBaseUrl`（`OssUpdateSource` 里 versionPath 为空默认 `/version.json`）；自家服务器看 `updateServerBaseUrl` 与 `updateVersionPath` 同时非空（`VersionJsonUpdateSource.enabled` 的原条件）。
- 升版：`pubspec.yaml` `0.1.39+40` → `0.1.40+41`、`lib/brand/remote_config.dart` `appVersion` → `0.1.40`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 里 updater 脚本夹具文件名同步改成 0.1.40（引入版本标注不动）。
- 测试：新增设置页 widget 测试 4 项（全配好／全没配／只缺 version_path 时自家服务器仍“未配置”——v4 回归用例／选 GitHub 后设置行变成“GitHub：可用”）与通道启用条件单元测试 2 项；`flutter test` 全过、`flutter analyze lib test` 零问题（结果见 `~/workspace/031-invest/040-changes.md`）。
- 未核实：真机（设置页更新通道弹窗四行只显示通道名＋状态、无 URL；三种配置下状态文案对得上；选通道后查更新行为不变）。

### v0.1.41 分应用代理黑白名单 UI＋IPv6 客户端侧（2026-12-05）

- ⑩ 分应用代理加黑名单模式（存储层＋原生层 mode 2 早已实现，本版只补 Dart 状态层与 UI）：`PerAppProxyState` 加 `mode`（1 白名单／2 黑名单），`setMode` 切模式保留两份列表各自内容，`setEnabled` 改为“关闭 ↔ 当前模式”，黑名单空表开开关失败（与白名单同款）；选择页开关上方加模式选择器（SegmentedButton），开关标题与副标题按模式切换，黑名单空表时给红色提示；设置页副标题按三态显示（关闭：全部应用走代理；白名单：仅 N 个应用走代理；黑名单：除 N 个应用外走代理）；`SettingsManager` setter 范围 0..1 改 0..2（写 2 不再抛异常）。
- ③ IPv6 客户端侧：新增 `lib/core/ipv6_support.dart`（`isIPv6Node`：地址含 `:` 或名字含 `-v6-`——面板 v6 链接用域名＋AAAA 路线，单认地址会漏掉面板出的全部 v6 链接；本机 v6 检测 `NetworkInterface.list` 找非回环／非链路本地 IPv6，结果缓存；本机无 v6 时列表与配置生成一起藏起 v6 节点）；DNS 策略 `ipv4_only` 改 `prefer_ipv6`（域名型 v6 节点要回 AAAA 记录，`ipv4_only` 会把它卡住；只回 A 的域名照常用 A），校验器同步改；SS 解析 `_splitHostPort` 去方括号（`[2001:db8::1]:8388` 不能把括号带进 `Node.address`）；节点行加 IPv6 角标；TUN 的 v6 地址段这次不做。
- 升版：`pubspec.yaml` `0.1.40+41` → `0.1.41+42`、`lib/brand/remote_config.dart` `appVersion` → `0.1.41`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 夹具串同步改成 0.1.41（引入版本标注不动）。
- 测试：新增 `test/ipv6_test.dart` 14 项（SS 明文／base64 去括号、VLESS 字面量、谓词、过滤、检测覆盖点、含 v6 节点的配置生成过结构校验）与 `test/per_app_proxy_test.dart` mode 2 用例 6 项；`flutter test` **930/930 全过，EXIT=0**（0.1.40 基线 910＋本版净新增 20 项；日志 `~/workspace/031-invest/flutter-test-041-final.log`）；`flutter analyze lib test` **No issues found**。真 sing-box check：本地上游 1.14.4 三份配置（规则／全局／局域网代理）全过＋测试机 166.0.17.193（sing-box 1.14.4）规则模式配置过（反向对照：strategy 改 bogus 报 FATAL、EXIT 1，校验本身是真的），见 `~/workspace/031-invest/check-041.sh` 与 `~/workspace/031-invest/041-changes.md`。推仓脚本 dry-run 通过（`push-client-077.py`，未推送）。
- 未核实：真机（安卓：黑白名单两种模式切换、列表互不丢、设置页三态副标题；有 v6 的手机上 `-v6` 节点带角标能连、无 v6 的手机上藏起 v6 节点；v4 节点不受 prefer_ipv6 影响；Windows 与安卓各一次应用内更新到 0.1.41）。

### v0.1.42 HY2/TUIC 端口跳跃客户端侧（2026-12-05）

- ② 端口跳跃客户端侧（服务端面板 1.4.76＋agent 0.1.16 已落地，本版只做客户端）：`Node` 加 `hopPorts` 字段（解析器三路都读：链接查询参数 `hop_ports`、sing-box JSON 的 `hop_ports` 字段、Clash 的 `hop_ports` 字段；校验口径与面板 `parseHopPorts` 一字不差——`lo-hi`、1–65535、起始 < 结束、跨度 ≤10000，不合规的当作没有，不丢节点）；配置生成时 HY2/TUIC 出站仍写单个 `server_port`（sing-box 1.14.4 的出站 schema 没有跳跃字段），平时走主端口 443；启动拨测两次失败后换段内随机端口重建配置＋`serviceReload`，最多换 3 次（主端口＋3 个跳跃端口＝最多试 4 个端口），重试时首页副标题提示“正在尝试跳跃端口 N（第 M 次）…”（重建闪断 1-2 秒，不吱声用户会以为断网了），3 次都失败报“已尝试 4 个端口仍不通”；“当前选中端口”按节点去重键落盘（只在失败时换，平时不写），下次生成配置时直接用落盘端口（运行时切节点走 Clash API 不重建，启动时就得把各节点的生效端口写对）；成组节点（twin）按组名找组内带段的 HY2/TUIC 成员跳跃。
- 升版：`pubspec.yaml` `0.1.41+42` → `0.1.42+43`、`lib/brand/remote_config.dart` `appVersion` → `0.1.42`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 夹具串同步改成 0.1.42（引入版本标注不动）。
- 测试：新增 `test/hop_ports_test.dart` 12 项（段解析、归一化、随机选端口落在段内／排除／全排除返回 null／固定种子可复现、HopPortStore 写读清一轮、读坏 JSON 当空表）与解析三路用例 6 项、配置生成覆盖端口用例 5 项、核心重试用例 7 项（换端口后通、3 次都失败、再 start 预算清零、非跳跃节点不重试、拨测通过不换端口、落盘端口下次生成即用、成组节点跳跃）；`flutter test` **960/960 全过，EXIT=0**（0.1.41 基线 930＋本版净新增 30 项；最终树重跑，日志 `~/workspace/test-042-full-final.log`）；`flutter analyze lib test` **No issues found**。真 sing-box check：本地上游 1.14.4 三份配置（规则／全局／局域网代理）全过，rc=0（反向对照：strategy 改 bogus 报 FATAL、EXIT 1，校验本身是真的）；**测试机 166.0.17.193 那一腿没跑成**——沙箱出口代理对节点 IP 的 SSH（CONNECT :22）回 403、直连 TCP 被关，见改动记录 `~/workspace/031-invest/042-changes.md`，须主代理另行补跑。见 `~/workspace/031-invest/check-042.sh` 与 `~/workspace/sb-check-042.log`。推仓脚本 dry-run 通过（`push-client-078.py`，12 改、2 增、未推送）。
- 未核实：真机（用防火墙临时封 443 模拟被封场景，客户端应自动换端口重连成功；正常情况下 443 主力不变、测速看到的端口与实际一致；Windows 与安卓各一次应用内更新到 0.1.42）。

### v0.1.43 修 Windows 更新后弹“找不到文件 'zhexuexi-update'”＋TUN 补 IPv6 地址段（2026-12-05）

- ① Windows 应用内更新拉起修法（用户 2026-12-05 晚真机报）：0.1.42 应用内更新本身成功（文件已换成新版），但更新完弹 Windows 报错框“Windows 找不到文件 'zhexuexi-update'”，客户端也没拉起来，点确定后什么窗口都没有，只能手动双击图标启动。
- 成因（已核代码坐实）：更新脚本 `buildUpdaterScript` 里拉起新版与两处回滚都用 `cmd /c start "zhexuexi-update" /d <安装目录> <exe>`（0.1.39 起，标题不能留空）；但脚本是经 `Process.run('powershell', …)` 跑的，即 Windows PowerShell 5.1；5.1 调原生命令时会把不含空格的参数的引号剥掉，于是 cmd 收到的是 `start zhexuexi-update /d …`，`start` 把第一个裸词当程序名、找不到文件——报错框的标题与报文都对得上。更新本身已成功，只是拉起失败。
- 修法：标题改成带空格的 `"zhexuexi update"`（5.1 会保留含空格参数的引号，cmd 收到的标题仍是带引号的，`start` 正确认作标题）。三处（拉起新版＋两处回滚）一起改；`--no-console`、`/d`、拉起后验进程、失败标记逻辑一律不动。
- 重要限制：更新脚本由运行中的版本生成，所以 0.1.42→0.1.43 这一跳仍用 0.1.42 的旧脚本，弹窗还会出现一次；0.1.43 装好后，以后的更新才干净。
- ③ TUN 补 IPv6 地址段（0.1.41 只做了角标／藏 v6 节点／prefer_ipv6，TUN 里一直只有 v4 地址，v6 流量进不了隧道）：TUN 入站 `address` 从裸字符串 `'172.19.0.1/30'` 改成两段列表 `['172.19.0.1/30', 'fdfe:dcba:9876::1/126']`（v6 用 ULA，与 schema 快照里 address 的示例值逐字一致，string 或 list 都认）；gvisor 栈、auto_route、strict_route、MTU 1500 一律不动。
- 升版：`pubspec.yaml` `0.1.42+43` → `0.1.43+44`、`lib/brand/remote_config.dart` `appVersion` → `0.1.43`、`test/settings_page_test.dart` 4 处版本号同步改；`test/app_update_test.dart` 夹具串 17 处同步改 0.1.43（引入版本标注不动）。
- 测试：脚本生成断言改成新标题三处＋回归断言（带引号的旧标题一个不留）；TUN 地址断言改成两段列表，新增 v6 段用例 1 项。`flutter test` 全量与 `flutter analyze lib test` 结果见 `~/workspace/031-invest/043-changes.md`。真 sing-box check：本地上游 1.14.4 与测试机 166.0.17.193（sing-box 1.14.4）三份配置全过（反向对照见改动记录）。推仓脚本 dry-run 通过（`push-client-079.py`，8 改、0 增、0 删，未推送）。
- 未核实：真机（0.1.42→0.1.43 这一跳弹窗还会出现一次——旧脚本，预期内；0.1.43 装好后再更新一次，弹窗不再出现、客户端自动拉起；TUN 开启且有 v6 的安卓机上 v6 流量走隧道；Windows 与安卓各一次应用内更新到 0.1.43）。

### v0.1.44 热修复：回滚 0.1.43 的 TUN IPv6 段，修 Windows 上 TUN 全断（2026-12-05）

- 回归（用户 2026-12-05 23:15–23:19 真机报）：Windows 升 0.1.43 后 TUN 必须开（不开没代理）；开 TUN 后所有节点都没网络——v4 节点测速能出延迟数字、但实际没流量；两个 v6 节点（美国01-hy2-443-v6-A、测试机-hy2-443-v6-A）测速直接失败。0.1.42 时全部正常。
- 根因（已核代码坐实）：0.1.42→0.1.43 跟连接有关的只改了一处——`lib/core/singbox_config.dart` TUN `address` 从 `['172.19.0.1/30']` 改成 `['172.19.0.1/30', 'fdfe:dcba:9876::1/126']`（另一处改动是 Windows 更新脚本标题，与连接无关）；测速走 Clash API 拨测、不走 TUN，所以延迟照常出，真实流量走 TUN、全断。疑似 wintun 下 v6 地址让 TUN 建不起来，等用户诊断包里的核心日志再查。
- 修法：TUN `address` 改回只有 v4 一段 `['172.19.0.1/30']`，恢复 0.1.42 行为；更新脚本标题的修复（0.1.43 ①）保留不动；TUN 加 v6 先放下，本版不重新加、不做条件判断。
- 升版：`pubspec.yaml` `0.1.43+44` → `0.1.44+45`、`lib/brand/remote_config.dart` `appVersion` → `0.1.44`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.44（引入版本标注不动）。
- 测试：TUN 断言改回 v4 一段，0.1.43 新增的 v6 段用例改写成 0.1.44 回归用例（只一段、无 `:`）。`flutter test` 全量 **961/961 全过，EXIT=0**；`flutter analyze lib test` **No issues found**。真 sing-box check：本地上游 1.14.4 与测试机 166.0.17.193（sing-box 1.14.4）三份配置全过，出站与 043 逐字一致（反向对照见改动记录）。推仓脚本 dry-run 通过（`push-client-081.py`，未推送）。
- 未核实：真机（Windows 升 0.1.44 后开 TUN：v4 节点能上网、v6 节点测速与连接恢复到 0.1.42 水平；安卓各一次应用内更新到 0.1.44）。

### v0.1.47 自检改走核心＋探测备用池＋出口优先真覆盖（2026-12-06）

- 背景（用户 2026-12-06 08:28–08:49 真机实报，0.1.46 安卓）：手机卡是纯 v6 移动网络（NAT64）。选 9929（v4 节点）时自检卡显示“IPv4 无 · IPv6 240a:42c6:1…”、油管打不开（Chrome ERR_QUIC_PROTOCOL_ERROR）；换美国01 后油管正常。选 v6 节点（美国01-hy2-443-v6-A）测速后显示“出口✗”，能上网但出口是节点的 v4。出口优先开关在 IPv4/IPv6 优先两档之间切换，“当前解析策略”一直显示 prefer_ipv4。用户 08:49 定规则：选 v4 入站节点，测试应显示该入站的 v4 出口 IP；选 v6 入站节点，测试应显示该入站的 v6 出口 IP。这是本版自检的验收标准，也是 0.1.45“选哪个入站就走哪个”的承诺。
- P0 自检改走核心：`EgressCheckService.check()` 现在经 sing-box 核心的已选出站查出口——`HttpClient.findProxy` 固定回 `PROXY 127.0.0.1:<mixed 入站端口>`（mixed 入站恒在配置里，端口与鉴权从局域网代理配置取，不写死；鉴权开着时 `authenticateProxy`＋`addProxyCredentials` 同 `UpdateHttp` 的做法）。核心在跑时两族都走隧道（`viaTunnel: true`）；核心没启动时直连查（`viaTunnel: false`）；核心在跑但经隧道查不到时，那一族显示“无”，不回落直连（回落会把运营商 IP 当成节点出口）。根因：0.1.46 的自检是 Dart 原生 HttpClient 直发，安卓上应用自身流量不走隧道（防环路，`addDisallowedApplication` 自家包名），量到的是手机卡直连网络，不是节点。首页“当前出口”卡片与“检测”按钮走同一条路。
- P0 探测目标改备用池＋失败不锁死：0.1.46 的 v6 探测地址 `https://ipv6.gstatic.com/generate_204` 已死（主代理 2026-12-06 08:47 实测：从美国01 直接问 8.8.8.8，A 与 AAAA 均为 0 条；沙箱与美国01 系统 DNS 同样解析失败），所以 v6 探测对所有节点都必失败（503），测过的 v6 节点被误标无 v6 出口（`出口✗`），选中后策略强制 ipv4_only、出口走 v4。改法：v6 与 v4 都改成按顺序试的备用池（统一 `ClashApiClient.proxyDelayPool`，哪个通就用哪个，全部不通才判失败）。v6 池（5 个，全是纯 v6 地址、只有 AAAA 没有 A，主代理 2026-12-06 09:08 问 8.8.8.8 核实；同日 09:09 在美国01 上 `curl -6` 实测全通）：`https://api6.ipify.org`（200，0.18s）→ `https://ipv6.google.com/generate_204`（204，0.03s，最快）→ `https://ipv6.icanhazip.com`（200，0.03s）→ `https://v6.ident.me`（200，0.37s）→ `https://ipv6.google.com/`（200，0.10s，同主机兜底）。v4 池（4 个，2026-12-06 09:11 在美国01 上 curl 实测全通）：`https://www.gstatic.com/generate_204`（204，0.024s）→ `https://api4.ipify.org`（200，0.052s）→ `https://www.google.com/generate_204`（204，0.024s）→ `https://connectivitycheck.gstatic.com/generate_204`（204，0.023s）。语义：按顺序逐个试，第一个测出延迟就停（首地址通了不多花一毫秒）；503／超时就试下一个；只有全部都 503 才判无 v6（v6 池）／测速失败（v4 池）；混着超时／404／接口不可达这种说不清的失败不写缓存、保持未知（404 与接口不可达立即短路，再试别的地址也没用）。单地址超时 3 秒（池子地址实测 0.02–0.37 秒，健康节点首地址就通；503 是拨号失败、立即回，不等超时；只有“地址挂起”才付满 3 秒，四个全挂起极不可能；慢节点（>3 秒）整池 9–15 秒，比旧的 10 秒＋重试 10 秒＝20 秒短）。v4 池代替了 0.1.2 的“超时重试一次”（池子本身就是重试）。失败不再锁 24 小时：只缓存“有 v6”24 小时，判无 v6 的下次测速重测；旧缓存里被死地址写坏的 noIPv6 条目用落盘键 `node_ipv6_egress_v1` → `v2` 一次性丢弃。测速时 v4 结果先显示，v6 探测在后台跑（`_testOneNode` 里 v4 延迟落盘＋推状态后才 await v6 探测），不挡显示、不挡切节点。探测模式重建：批开始策略是 `ipv4_only` 且原因是选中节点被标无 v6 时，先请核心临时重建成探测模式（`rebuildConfigForProbe`：选中节点探测状态当作 unknown，放开 AAAA）再测，批尾按真实结论恢复；手动点了“关闭（仅 IPv4）”时不重建（显式关闭必须尊重）。另查的不一致（08:29 诊断包里 9929 没被标无 v6、策略仍是 prefer_ipv4、无 reject 规则；08:45 的 v6 节点却被标 `出口✗`）：工作假说——08:19 那次探测撞上超时（408，按设计不写，冷拨号可能超预算），08:45 那次是 503 快失败（探测 DNS 已死，写成 noIPv6），再叠加批开始 `ipv4_only` 门控；08:19 的确切时序无法重放，记为机制解释、不是已证实的重放。
- P1 出口优先开关改真覆盖（四档）：新顺序——关闭 → `ipv4_only`；选中节点已探明无 v6 → `ipv4_only`（硬保护，防 0.1.43 复发）；否则按开关走；默认档改成“跟随节点”（跟选中入站族走：v4 → prefer_ipv4，v6 → prefer_ipv6，保住 0.1.45 承诺）；手动点 IPv4 优先 → prefer_ipv4（显式覆盖，例如在 v6 节点上强制走 v4）；手动点 IPv6 优先 → prefer_ipv6（显式覆盖）。`dnsStrategyForSelection` 现在返回 `(strategy, source)` 一条决策（不再两处各算一次），来源四种：跟随节点／开关覆盖／已探明无 v6 强制 v4／已关闭，仅 IPv4；设置页“当前解析策略”那行同时显示策略＋来源＋节点名。已存的默认 `prefer_ipv4`（0.1.46 的默认键，与新显式档同键）一次迁移到 `follow_node`（`SettingsNotifier`，标志 `settings_egress_preference_migrated_047`；迁移后新存的 `prefer_ipv4` 就是显式档，不再迁移；`fromKey` 仍是纯解码）。TUN v6 路由与各档的关系按 0.1.46 保留（只在“关闭”或本机无全局 v6 时不下发 v6 路由）。
- P1 QUIC 调查（只调查）：油管在 9929 上 ERR_QUIC_PROTOCOL_ERROR、在美国01 上正常播（用户 08:44 已验证）。服务器侧已排除：9929 agent 0.1.16 健康、config v5、ok、Xray/sing-box 在跑、零重启、TCP 443/20050 与 UDP 443 监听、TCP 出站到谷歌/油管均 200、出站 IP 154.40.32.128；本版再验：从 9929 发带不支持版本的 QUIC Initial 到 www.google.com:443 与 www.youtube.com:443，均收到 27 字节 Version Negotiation 回复（首字节 0xc0）——9929 的 UDP/443 出站是通的；agent 的 Xray 配置正常（reality-443 VLESS 在 443/0.0.0.0，无 sniffing，日志级别 warning）；Xray 与 sing-box 的错误环形缓冲都是空的。最可能的原因在客户端侧：Chrome 缓存了油管的 AAAA＋QUIC（08:25 whoer 还在美国01-v6 节点上时显示过 v6），切到 9929（prefer_ipv4、无 v6）后仍按缓存的 v6 走 QUIC → 报错；又因为 9929 从没被标成无 v6（死地址探测），`ip_version: 6` 的拒绝规则没进配置，v6 尝试没快速失败、Chrome 没及时回落 TCP。修法就是本版的探测／拒绝规则工作，不另加客户端侧 QUIC 修复。绝对不加回 QUIC 阻断（0.1.5 全断的元凶，机制见 `~/workspace/016-invest/mechanism-blackout.md`）。临时办法：Chrome 里关 QUIC（`chrome://flags` → Experimental QUIC protocol → Disabled → 重启），油管走 TCP。
- 另查的两处 `www.gstatic.com/generate_204`（不扩大范围，不动）：`singbox_config.dart:393` 的 urltest 组（sing-box 的 urltest 只接受一个 URL，池子写不进去；换另一个单地址不增加冗余）与 `singbox_core.dart:982` 的启动探活（只是连通性检查，不是测速；www.gstatic.com 当前健康，实测 8 条 A 记录）。替换 urltest 为应用侧探测超出本版范围。
- 升版：`pubspec.yaml` `0.1.46+47` → `0.1.47+48`、`lib/brand/remote_config.dart` `appVersion` → `0.1.47`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.47（引入版本标注不动）。
- 测试：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量第一轮 **EXIT=1，10 项失败**（池子组 6 项是测试把 `ProxyDelayResult` 当成裸延迟断言、迁移组 2 项是 `setMockInitialValues` 在第一次 `getInstance()` 之后不生效＋没先读触发 `build()`、`rebuildConfigForProbe` 组 1 项是实现缺守卫、探测组 1 项是前面用例把出口优先拨到“关闭”写进共用偏好的污染）；修后第二轮剩 3 项（迁移组 2 项＋污染 1 项）；修后第三轮 **1013/1013 全过，EXIT=0**（日志 `~/workspace/test-047-full.log`）；删临时导出测试后重跑 **1013/1013 全过，EXIT=0**（0.1.46 基线 994＋净新增 19 项）。真 sing-box check：本地上游 1.14.4 与测试机 166.0.17.193（sing-box 1.14.4）十二份配置全过；反向对照 rc=1、FATAL；默认路径十份与 046 逐字节一致，新增两条覆盖路径与 046 trio 只差 dns.strategy 一处。推仓脚本 dry-run 通过（`push-client-084.py`，改动 25 个、新增 0、删除 0，未推送）。
- 未核实：真机（选 v4/v6 入站后自检显示对应族出口 IP、9929 的 v6 显示“无”；池子主地址死后自动切下一个、失败不锁 24 小时；四档开关切换后策略与来源显示；QUIC 在 9929 上恢复后油管正常播）。

### v0.1.46 出口 IPv6 三项优化：TUN 防护＋逐节点探测＋出口优先开关（2026-12-06）

- 背景（用户 2026-12-06 01:37 拍板，按市面调研建议抄 Hiddify/Loon 的作业）：0.1.45 的钉死入站＋DNS 跟随比主流客户端走得更远，但缺两层——本机无公网 v6 时 TUN 仍下发 `::/0`、逐节点出口有没有 v6 从不探测。调研结论：没有任何主流客户端实现“选 v6 入站就自动走 v6 出口”；Hiddify 在“实测每个节点出口有没有 v6 再决定给不给 AAAA”上更强。本版补这层。
- P1-3 TUN 防护（本机无公网 v6 时不建 v6 路由）：启动前检测本机是否持有全局 IPv6 地址（链路本地 `fe80::/10` 与 ULA `fc00::/7` 不算；0.1.41 的 `deviceHasIPv6()` 会把 ULA 与 TUN 自身的 `fdfe:dcba:9876::1` 算成“有 v6”，新加 `deviceHasGlobalIPv6()` 只认 `2000::/3`、按名字跳过 `tun0`）。本机无全局 v6、或出口优先拨到“关闭”时，TUN 入站显式写 `route_address: ['0.0.0.0/1', '128.0.0.0/1']`（只 v4 两段，不下发 v6 默认路由）；有 v6 时不写该字段（沿用 sing-box 默认 `::/0`，0.1.45 真机行为不动——`route_address` 未设置且 `auto_route: true` 时非 macOS 平台一律是单条 `0.0.0.0/0` / `::/0`，按 sing-box v1.14.0 源码 `tun_rules.go` 核实，配置里本来就没写过这个字段）。TUN `address` 恒为双段（只断路由不删地址，防 v6 绕过隧道直连泄漏）。节点隐藏改走全局检测。
- P1-4 逐节点探测出口 v6 能力并缓存：每个节点 v4 测通后，用同一测速目标的 v6 专属主机名 `https://ipv6.gstatic.com/generate_204` 再测一次（delay 接口只认 https，`http://` 会被上游清空、永远 503；不新增探测目标）。测到延迟 → 有 v6，503 拨号失败 → 无 v6，超时／404／API 不可达不写（仍是 unknown，下次再测）。结果按节点去重键落盘、24 小时有效，重启后先沿用缓存再复测；当前 DNS 策略是 `ipv4_only` 时跳过（AAAA 空答，测了是假阴性）。已知无 v6 的节点：全局 `dns.strategy` 写 `ipv4_only`（AAAA 空答，应用直接走 v4）——1.14.4 的 DNS 规则里没有 `strategy`／`outbound` 字段（按插件内置 schema 核实），“DNS 规则对该出站按 `ipv4_only` 执行”在配置里写不出来，改走全局策略；0.1.45 起 selector 已钉死，全局策略在效果上就是选中节点的策略。仍有 v6 目的地址漏网时，路由规则 `{'ip_version': 6, 'action': 'reject'}` 插在 `routeRules[0]`（sniff 之前，只在有节点且非直连模式时写），让应用在握手前回落 v4。未知节点靠 `prefer_*` 自带的 `fallback_delay`（默认 300ms）轻量兜底。测速收尾选中节点状态变了就重建一次配置（没变不重建、不闪断）。没用到 Hiddify 的 `ipv6_fallback`／`ipv6_by_outbound` 字段名——上游 1.14.4 没有，配了会启动失败。
- P2-5 三档“出口优先”开关＋节点 v6 徽标＋应用内查 IP 自检：设置页 DNS 配置里加三档——`关闭（仅 IPv4）/ 开启，IPv4 优先 / 开启，IPv6 优先`，默认 `IPv4 优先`（与 Hiddify 默认关 v6 的保守策略一致；0.1.45 的默认 `prefer_ipv6` 已改）。开关只改“默认 DNS 策略＋TUN v6 是否启用”两层，不碰已钉死的节点选择；设置页那句静态文案“优先 IPv6（prefer_ipv6）”（0.1.45 已知局限）已撤，改成动态“当前解析策略”行（与线上配置同一套算法实时算）。节点列表上对探测出的结果打徽标（`出口✓`／`出口✗`，未知不显示）。首页加“当前出口”卡片＋“检测”按钮（并行查 `https://api4.ipify.org` 与 `https://api6.ipify.org`，各 5 秒超时，分别显示两族出口或“无”，副标题标经隧道／直连口径）。
- 顺带修的两处（全量测试跑出来的真问题，不是顺手重构）：① 配置校验器 `structuralErrors` 还在硬性要求 `dns.strategy == 'prefer_ipv6'`（0.1.45 的旧假设），0.1.46 的正常配置会被它当成校验失败拦在开关外——改成三档合法值都认，只拦非法值。② 探测的 `ipv4_only` 门控原来每节点重算：批内刚把选中节点标成 noIPv6，后面的节点就因“当前策略 ipv4_only”被跳掉（实测：选中智利标 noIPv6 后，日本的探测就没跑）——改成批开始前算一次、整批共用（配置只在测速收尾重建，批内核心跑的还是批开始那份配置）。
- 升版：`pubspec.yaml` `0.1.45+46` → `0.1.46+47`、`lib/brand/remote_config.dart` `appVersion` → `0.1.46`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.46（引入版本标注不动）。旧测试按新默认改写（不是放宽）：`singbox_config_test.dart` 没选中→`prefer_ipv4`（3 处）、`ipv6_test.dart` 含 v6 节点那项改成显式选中 v6 入站再断言 `prefer_ipv6`、两处 DNS 摘要测试的 `prefer_ipv6` 断言改成 `IPv4 优先`、校验器“strategy 不对”用例改用非法值断言。
- 测试：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量第一轮 **988/995，7 项失败**（5 项校验器旧断言＋2 项探测门控批内重算——见上“顺带修的两处”，都是真问题）；修后第二轮 **995/995 全过，EXIT=0**（含临时导出测试 1 项）；删临时导出测试后重跑 **994/994 全过，EXIT=0**。净新增 28 项：046 组 22 项＋探测组 4 项＋重建决策组 2 项（0.1.45 的 966 基线＋28＝994）。`flutter test` 全量与 `flutter analyze lib test` 结果见 `~/workspace/031-invest/046-changes.md`。真 sing-box check：本地上游 1.14.4 与测试机 166.0.17.193（sing-box 1.14.4）十份配置全过（五份默认路径＋五份新行为路径）；默认路径五份与 045 同名文件逐字节一致，046 默认行为＝045；新路径四份与 045-rule 的差异只有 046 新行为（无全局 v6 时只差 TUN `route_address`、已知无 v6 时只差 `ipv4_only`＋v6 拒绝规则、“关闭”时三处全有、“IPv6 优先”没选中时只差 strategy）；反向对照（route.rules[0] 改 bogus）rc=1、FATAL，校验本身是真的。推仓脚本 dry-run 通过（`push-client-083.py`，未推送）。
- 未核实：真机（本机无公网 v6 时 TUN 不下发 v6 路由；逐节点探测徽标 `出口✓`／`出口✗` 与落盘恢复；三档开关切换后 DNS 策略与 TUN 路由跟着变；首页“当前出口”自检两族显示；0.1.45 的 v4/v6 落地验证仍待用户做）。

### v0.1.45 选哪个入站就走哪个：钉死入站＋DNS 跟随（2026-12-06）

- 行为变化（用户 2026-12-05 23:58 拍板）：以前选节点只定了节点组——多入站节点在配置里归成一个 urltest 组（组名就是节点名），组内由 urltest 按延迟自动切入站；再加上 DNS 写死 `prefer_ipv6`，双栈目标一律先试 v6。实证：用户选了测试机-hy2-443-A（v4），日志里 Telegram 流量却走了测试机-hy2-443-v6-A。
- 钉死入站：`Proxy` selector 里每条入站各占自己的一位（不再建 per-node urltest 组），选哪个入站条目、selector 默认就是那条入站自己的出站 tag；`selectorTagForNode` 与 `tagForNode` 从此是同一个值。`自动选择` urltest 出站（列全部节点 tag）保留不动。
- DNS 跟随：DNS `strategy` 不再写死 `prefer_ipv6`——手动选 v4 入站 → `prefer_ipv4`（双栈目标先试 v4、落地 v4），手动选 v6 入站 → `prefer_ipv6`；没选节点、名字不在列表里时保持 `prefer_ipv6`（现状默认）；自动选择选中节点后同样跟节点族走（follow-up：不然自动选中无 v6 的节点时 v6 流量进隧道会重演 0.1.43 全断）。v6 判定复用 `isIPv6Node`（地址含 `:`，或名字含 `-v6-`；v6 链接 server 是域名＋AAAA，不是字面量 v6 地址）。切节点前后策略变了（v4↔v6）时重建配置换 strategy（`serviceReload`，闪断 1-2 秒，与 TUN/模式切换同一行为）；策略没变时仍只改磁盘 `default`、不重载；自动选择后台重测改选跨族时同样重建一次。重建失败不推翻切换（节点已切过去且落盘），只在提示里说明“解析策略未切换，重启后生效”。
- TUN v6 地址加回（follow-up，主代理复验发现的缺口）：TUN `address` 加回 `['172.19.0.1/30', 'fdfe:dcba:9876::1/126']`（0.1.43 的值）。0.1.44 回滚到只有 v4 一段后，应用的 v6 流量根本进不了隧道，浏览器查 IP 全显示 v4（0.1.44 上选 v6 入站，checkmyip / whoer / ipinfo / browserleaks 四个站全是 v4；两台节点 v6 出站当场验过没问题，服务器侧没坏）。0.1.43 全断的根因不是 TUN v6 本身，而是当时 DNS 写死 `prefer_ipv6`；0.1.45 的 DNS 跟随就是 guard——选 v4 入站时 `prefer_ipv4`，应用只解析 v4，不会有 v6 流量进隧道。TUN 常驻双地址（全系统的门，不跟入站切换），DNS 决定每个目标先试哪个族。
- 顺带：`_nodeForProbeTag` 的组 tag 回落第二轮已死（probeTag 不再可能是组名），删掉——选中的 VLESS 节点不再莫名其妙触发 HY2 端口跳跃；端口跳跃重试重建配置时带上自动选择状态，DNS 策略不再被悄悄改回默认。
- 升版：`pubspec.yaml` `0.1.44+45` → `0.1.45+46`、`lib/brand/remote_config.dart` `appVersion` → `0.1.45`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.45（引入版本标注不动）。
- 测试：切片 10 的成组断言按新契约重写（selector 列全部入站 tag、默认是入站自己的 tag、无 per-node 组）；`selectorTagForNode` 断言改成自身 tag；新增 0.1.45 组 4 项（选 v4 → 默认入站 tag＋`prefer_ipv4`；选 v6 → `prefer_ipv6`；自动选择选中节点后跟节点族走／没选 → 原规则＋`prefer_ipv6`；`dnsStrategyForSelection` 边界：名字不在列表里、字面量 v6 地址）。follow-up：TUN 断言改回两段列表（v4＋v6）；自动选择用例改写（选中 v4 → `prefer_ipv4`、选中 v6 → `prefer_ipv6`、没选 → `prefer_ipv6`）；`dnsStrategyForSelection` 补 `autoSelect: true` 三例。`flutter test` 全量与 `flutter analyze lib test` 结果见 `~/workspace/031-invest/045-changes.md`。真 sing-box check：本地上游 1.14.4 与测试机 166.0.17.193（sing-box 1.14.4）五份配置全过（三份 canonical＋两份 trio）；与 044 逐键比对、差异只有 TUN 地址与 DNS strategy 两处（见改动记录——canonical 夹具在 044 里也不成组，selector 本来就一样；钉死落在 trio 两份里）。推仓脚本 dry-run 通过（`push-client-082.py`，未推送）。
- 未核实：真机（选 v4 入站后目的地解析走 v4、落地 IP 是 v4；选 v6 入站后走 v6——靠 TUN v6 回归＋DNS 跟随，浏览器四个查 IP 的站应显示 v6；自动选择仍自动切，后台重测改选跨族时同样闪断 1-2 秒；v4↔v6 手动切换时闪断 1-2 秒、不断连太久）。

### v0.1.48 节点名太长看不全：两个详情弹窗（2026-12-06）

- 背景（用户 2026-12-06 11:48 安卓截图报）：节点列表行（协议圆圈＋名字＋IPv6 角标＋出口徽标＋延迟＋编辑按钮挤一行，行高固定 64）与首页“当前节点”“当前出口”两张卡（固定高度 72，标题/副标题单行省略）全是单行省略，长名被截成“美国01-hy2-…”。决定：不改行高、不改卡片高度、不改单行省略，首页和列表保持紧凑；长名与全量信息放弹窗里看（用户定的方向）。
- ① 首页“当前出口”卡点开弹窗：卡片显示不动（单行省略照旧），“检测”按钮不动；点卡片其他区域弹详情弹窗（与节点选择器同款居中 `AlertDialog`，不是底部弹窗——查过代码，全仓没有 `showModalBottomSheet`，节点选择器本身就是 `showAppDialog`＋`AlertDialog` 的居中弹窗）。弹窗顶上是当前节点全名（允许换行、不省略）＋口径（经隧道/直连）；下面 v4 一行、v6 一行，各带复制按钮；没有的那族显示“无”，不给复制；复制后 Toast“已复制”。还没测过（null）时弹窗写明“还没检测，点卡片上的检测先测一次”。数据复用首页已有的自检结果，但自检状态从首页 State 挪进共享 provider（`EgressCheckState`/`EgressCheckNotifier`/`egressCheckProvider`，`lib/services/egress_check.dart`），节点弹窗也要读它。结果带 `nodeKey`（测出它时选中节点的去重键）：切节点后旧结果不复用，卡片副标题与弹窗都按“还没检测”处理，而不是显示上一个节点的 IP（0.1.47 的卡片有这个小毛病：切节点后仍显示旧结果）。
- ② 节点页协议圆圈点开弹窗：点圆圈弹详情弹窗（标题就是节点完整全名，允许换行、不省略）；点行其他地方照常选节点（圆圈包一层内层 InkWell，`customBorder: CircleBorder()`，手势仲裁内层优先，与延迟芯片、铅笔按钮同款做法）。弹窗内容：节点全名、协议、服务器地址、端口、延迟、IPv6 入站角标、出口探测结果（✓/✗/未知）、订阅来源、跳跃端口、出口 IP；地址和端口各带复制按钮。UUID/密码不进弹窗：详情页（铅笔）里本来就有、可编辑；弹窗是只读速查，敏感凭证不该多一个复制出口。
- 出口 IP 的纠正（用户 2026-12-06 12:05 当场指出，覆盖简报原定方案）：原定“只有选中节点才有自检、其他显示未检测＋‘选这个节点并检测’按钮”是错的——弹窗是点哪个节点就显示哪个节点，出口 IP 也要是那个节点的；不要在弹窗里切节点、不要碰 selector。新做法：节点弹窗只关于被点的节点，出口 IP 从这个节点自己的服务器地址解析出来——address 是字面 IP 直接用，是域名用 Dart `InternetAddress.lookup` 新写的小解析器解析 A/AAAA（`lib/services/node_address_resolver.dart`，异步、5 秒超时、失败返回空、不抛异常；解析中显示“检测中…”）。直连（A）条目：解析出来的就是出口 IP，和首页自检测出来的是同一个（例如测试机 166.0.17.193 / 2602:f988:211:4ad::766）。中转（B）条目：条目自己的 address 是中转服务器，真正的出口是落地节点的 IP——找同一节点同一入站的直连（A）兄弟条目（名字规律 -B 换 -A），解析它的 address 得到出口 IP；弹窗里服务器地址那行仍写本条目自己的地址（中转地址），出口 IP 那行写落地的，另加一行小字说明“出口为落地节点 IP（由直连条目解析）”。找不到 A 兄弟条目（例如节点设了仅中转）时，出口栏写“未知（无直连条目可查）”，不要擅自切节点去测。如果被点的节点正好是当前选中节点、且首页已有一次有效的自检结果，优先用实测的自检结果（应该和解析结果一致）；没有就用解析的。哪个族解析不到显示“无”，各带复制按钮。
- 升版：`pubspec.yaml` `0.1.47+48` → `0.1.48+49`、`lib/brand/remote_config.dart` `appVersion` → `0.1.48`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.48（引入版本标注不动）。TUTORIAL.md 两处顺手提一句弹窗做法（选节点一节＋当前出口自检一节）。
- 测试：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1037/1037 全过，EXIT=0**（0.1.47 基线 1013＋新增弹窗组 24 项，日志 `~/workspace/test-048-full.log`）。推仓脚本 dry-run 通过（`push-client-085.py`，改动 9 个、新增 5 个、删除 0 个，未推送）。
- 未核实：真机（点首页出口卡片弹弹窗看当前节点全名＋v4/v6 各一行带复制；点节点圆圈弹弹窗看该节点全部详情；A 条目出口与首页自检一致；B 条目出口是落地的 IP；无 A 兄弟的 B 条目显示“未知（无直连条目可查）”；弹窗里没有 UUID/密码）。

### v0.1.49 自动选择按组来＋测速能取消（2026-12-06）

- 背景（用户 2026-12-06 12:19 报）：节点页顶部“自动选择”没新鲜结果时先全量测所有订阅组全部节点、再全局挑最快，94 个节点很慢，还不能取消；后台每 5 分钟重测也是全量。
- 按组自动选择：每个订阅组组头加“自动选择”按钮，点哪个组就只测那个组、只在那个组里挑延迟最低的；复用现成的组内测速（`testGroupSpeeds`），不用新写批量逻辑。顶部按钮改名“全部自动选择”，作用不变（全局挑最快），名字写清范围，免得误点。
- 记住作用范围：自动选择的作用范围（某个组，或全部）记在状态里（`NodesState.autoSelectGroupKey`，null＝全部）；后台每 5 分钟的重测也只重测那个范围，不然单次修了、后台还在全量测。手动点节点时跟开关一起清掉。只放内存里：自动选择本身重启后就不保持，光存范围没有意义。
- 取消测速：一键测速、组测速、自动选择进行中时，一键测速按钮变“取消测速 X/Y”，点一下停掉本轮（在途的单次拨测等它回来，不硬杀）；已测出的结果保留，没测到的还是“未测速”；自动选择被取消就直接停、不硬挑一个，原因写“已取消自动选择”；取消后测速入口恢复可用。首页节点弹窗里组头“测速”进行中时变“取消”、底部“测速全部”进行中时变“取消测速”，同一套取消。
- 升版：`pubspec.yaml` `0.1.48+49` → `0.1.49+50`、`lib/brand/remote_config.dart` `appVersion` → `0.1.49`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.49（引入版本标注不动）。TUTORIAL.md 自动选择一节顺手提一句按组与取消。
- 测试：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1048/1048 全过，EXIT=0**（0.1.48 基线 1037＋新增 11 项：speed_test 新组 10 项＋nodes_page 组头自动选择 1 项；其余是已有测试改写）。推仓脚本 dry-run 通过（`push-client-086.py`，未推送）。
- 未核实：真机（每组自动选择只测该组、顶部改名、后台重测只重测该组、取消后已测结果保留、Windows/安卓）。

### v0.1.58 拉取订阅时用服务器文件名当默认名（2026-12-09）

- 背景（用户 2026-12-09 09:38 报）：自家客户端和第三方客户端拉取自家订阅都只显示域名、不是名称，而第三方 XBoard 订阅拉取后有名字。根因：客户端拉订阅只读 subscription-userinfo 头，从不读 Content-Disposition，加订阅时名字默认取域名；面板 /sub/ 发了文件名（管理面板现设“CP跨境”），/sc/ 的文件名由面板 1.4.94 另行补上。
- 做法：拉取时同时读 Content-Disposition，优先 filename*（RFC 5987，UTF-8 百分号解码），其次 filename=（去引号），去后缀（.yaml/.json/.txt）得到名字；空名或通用词 subscription 视为没有名字。新建订阅前先拉一次取建议名（最多等 5 秒，拉不到回落域名、不破坏新增），新建条目的默认名就是它，用户仍可改名；刷新绝不覆盖已有名字；主订阅不动。解析函数单独抽出（`parseSubscriptionNameFromContentDisposition`），便于单测。上传脚本自动清理旧版（用户 2026-12-09 10:06 拍板）：`tools/update-server/upload-update.sh` 传完后在服务器更新目录里清一次——`zhexuexi-windows-<版本号>.zip` 按版本号排只留最新 2 个，删前打印清单；`version.json` 与 APK 绝不删；安装包 exe 不进更新服务器、不处理。真的清理发生在 0.1.58 发版传包那一步，到时服务器只剩 0.1.57 与 0.1.58。
- 升版：`pubspec.yaml` `0.1.57+58` → `0.1.58+59`、`lib/brand/remote_config.dart` `appVersion` → `0.1.58`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.58（引入版本标注不动）。
- 验证（见 `031-invest/058-changes.md`）：`flutter analyze lib test` 无问题；`flutter test --no-pub` 全量 1119/1119 全过（0.1.57 基线 1098＋新增 21 项）；上传脚本清理逻辑本地假目录实测通过（19 个 zip 删 17 留 2，version.json 与 APK 不动）。
- 未核实：真机（自家订阅拉取后显示服务器文件名；XBoard 订阅名字不变；刷新不改名；Windows＋安卓）；发版传包时服务器自动清到只剩 0.1.57 与 0.1.58（到时核对目录）。

### v0.1.59 首页离线提示文案能看全＋启动不再闪一条（2026-12-10）

- 背景（用户 2026-12-09 深夜真机报，附截图）：客户端刚打开时，首页最上面总有一条“配置中心暂时连不上，正在用上次的…”＋“重试”，文案被截断、看不全，不知道是什么。根因两处：① 首页离线提示条是固定 72 高的 GlassCard，标题 maxLines: 1＋省略号，390 宽下被截成“配置中心暂时连不上，正在用上次的…”；② 每次启动都闪一下——`RemoteConfigNotifier.init()` 先读本地缓存立刻生效（source=cached → offline=true，提示条马上出现），再后台拉取，拉到了才变 fresh、提示条消失，哪怕配置中心是通的，启动那一下也必闪一条。
- 改法（只改 `lib/features/home/home_page.dart` 这一处附近）：离线提示条照抄下面 bundled 提示已修过的同款做法（问题 9）——去掉固定高度（高度由内容定）、标题去掉 maxLines 与省略号、允许换行，全文能看全，“重试”按钮保留；提示条只在真正拉取失败后才出现，条件改成 `remoteState.offline && !remoteState.checking`（拉取进行中不显示；拉失败后 checking 复位、offline 仍 true，提示条照常出现；拉成功变 fresh，提示条消失）。同文件上面那条强制更新提示是同一毛病（标题＋副标题都单行＋省略号、固定高度），顺手按同样做法改掉。settings_page.dart 那边的提示不在本次范围，没动。没有改任何出站／规则／订阅配置生成逻辑，所以本版不用跑真机 sing-box check。
- 升版：`pubspec.yaml` `0.1.58+59` → `0.1.59+60`、`lib/brand/remote_config.dart` `appVersion` → `0.1.59`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.59（引入版本标注不动）。教程里没有离线提示条的说明，本版教程不动。
- 测试：`flutter analyze lib test` 无问题；`flutter test --no-pub` 全量 1123/1123 全过（0.1.58 基线 1119＋新增 4 项：离线提示 widget 2 项——失败后出现且全文完整、拉取进行中不出现——＋remote_config notifier 2 项——拉取进行中 checking=true、失败后复位且 source 仍 cached、成功后复位且 source=fresh；另改写 1 项：旧的“强制更新＋离线场景五张卡都 72”断言改成两条提示卡按内容定高）。推仓脚本 dry-run 通过（`push-client-097.py`，未推送）。
- 未核实：真机（刚打开时配置中心通的情况下首页不再闪离线提示条；断网时提示条全文完整显示；Windows＋安卓）。

### v0.1.60 按入站“出口 IP 版本”档位换 DNS 策略（2026-12-10）

- 背景（用户 2026-12-10 11:20 报，手机与电脑都一样）：美国01 的 reality-443 与 hy2-443 入站配了逐入站自定义上游 SOCKS5，上游 IPv6 CONNECT 不通、UDP 中继地址报的是回环／未指定地址，客户端又优先走 IPv6，YouTube、谷歌全打不开。根因：没测过出口 v6 时 DNS 默认发 AAAA，应用去撞不支持 v6 的上游。底线（用户 2026-12-10 11:41 定）：配了上游的入站，出口 IP 必须是上游的 IP，任何情况不能漏节点自己的 IP；失败宁可不通，也不许回落直连。
- 做法：面板 1.4.99 起随订阅下发逐入站档位 `egress_ip_version`（auto／v4／v6），客户端在订阅解析里读它（sing-box JSON 出站顶层、Clash proxy 顶层、链接查询参数、VMess JSON 字段；SS 链接没有放查询参数的位置，只走 JSON／Clash 两路），按档位换选中节点的 DNS 策略——v4 → `ipv4_only`；v6 → `ipv6_only`；auto → 跟随实测能力：探明有 v6 才用 v6（`prefer_ipv6`），否则只用 IPv4，未确认（没测过）时按只用 IPv4（fail-closed，没证明有 v6 之前不发 AAAA）。档位只影响选中节点，不改全局默认值；没带档位的节点（老面板／第三方订阅）走 0.1.45–0.1.47 的老顺序，一字不动。实测结论压过档位断言：档位 v6 但探测已探明无 v6 时仍是 `ipv4_only`（v4 经同一条上游走，不漏；给 `ipv6_only` 只会全黑；noIPv6 每次测速都重测，结论翻了自动回 `ipv6_only`）。v6 拒绝规则与 DNS 策略改成同一份决策（策略是 `ipv4_only` 时写，`ipv6_only`／`prefer_*` 时不写）。测速保护：auto 未确认时测速批开始前先请核心临时重建成探测模式（把选中节点当有 v6，AAAA 才能发出去）再测，v4 档不重建、不探测；测速批的 DNS 决策与 v6 探测逻辑本身不动。另：校验器合法策略值加 `ipv6_only`；设置页“当前解析策略”加 `ipv6_only` 显示与“入站出口版本档位”来源。刷新／单节点／本地编辑三处逐字段复制节点时漏了新字段已补上（档位不进 dedupKey，改档不丢测速历史；顺带发现 0.1.42 的 `hopPorts` 在同一处也被漏掉了，本版不动，见 `031-invest/060-changes.md`）。
- 升版：`pubspec.yaml` `0.1.59+60` → `0.1.60+61`、`lib/brand/remote_config.dart` `appVersion` → `0.1.60`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.60（引入版本标注不动）。教程已同步（DNS 解析策略与出口优先两段）。
- 测试：`flutter analyze lib test` 无问题；`flutter test --no-pub` 全量 1142/1142 全过（0.1.59 基线 1123＋新增 19 项：档位决策 7 项＋build 拒绝规则 3 项＋订阅解析 3 项＋校验器 1 项＋核心探测模式重建 3 项＋测速批 2 项；基线全量 1 项抖动——settings_page_test“模式切换入口”在基线全量里因配置写盘时序失败，单跑通过，本版全量里已过）。推仓脚本 dry-run 通过（`push-client-098.py`，未推送）。
- 未核实：真机（真实上游下三档模式的出口 IP 核查、测速与 DNS 策略切换；Windows＋安卓）。

### v0.1.61 安卓上游入站浏览没网 fail-closed＋hopPorts 丢失＋节点行改版（2026-12-10）

- 背景（用户 2026-12-10 报）：美国01 的 reality-443 与 hy2-443 入站配了逐入站自定义上游 SOCKS5，安卓上浏览没网（YouTube、谷歌打不开），但点测延迟能出数字；Windows 上这两条入站有网；安卓直连 SS 入站能上 YouTube。用户亲测撤掉上游后安卓立刻恢复。根因分两层：面板 1.4.99 的 sing-box JSON 订阅没把 `egress_ip_version` 写进出站（全仓 grep 证实 `subscription.go` 里根本没有 `egress` 字样），客户端登录路径下档位恒为 null；档位为 null 时 DNS 决策落到跟随节点，v4 节点给 `prefer_ipv4`、仍回 AAAA，安卓 Chrome 拿到 AAAA 先试 v6、撞上没 v6 的上游而死、不回落 v4，浏览全灭（测延迟走 sing-box 自身拨号、优先 v4，能通）。
- 做法（Bug 1，客户端侧 fail-closed，与面板 1.4.100 互补）：无档位 v4 节点＋没测过时给 `ipv4_only`（没证明有 v6 之前不发 AAAA），探明有 v6 时仍是 `prefer_ipv4`，v6 节点仍是 `prefer_ipv6`，显式优先档仍是真覆盖；策略是 `ipv4_only` 时 v6 拒绝规则自动跟上。探测门控放行 fail-closed（`_probeV6AllowedForBatch` 与 `rebuildConfigForProbe` 各一处），不然直连节点永远翻不了身用 v6。只改解析端，不碰出站与 detour，不漏节点 IP；测延迟功能一字不动。
- 做法（Bug 2，0.1.42 旧账）：刷新订阅时 `_tagNodes`／`_loadTaggedSingleNodes`／`NodeOverrideStore.applyTo` 逐字段复制漏了 `hopPorts`，HY2 跳跃段每次刷新丢失、退回单端口 443。三处各补一行 `hopPorts`（编辑不改它、原样带过）。
- 做法（节点行改版，用户定）：行尾铅笔去掉，改长按（安卓）／右键（Windows）弹出菜单（编辑、测速、删除、复制链接，标题栏完整节点名）；名字一行硬截断（clip，截断到哪就是哪，不加省略号）、不跑马灯；长按与右键只唤起菜单、不选中节点，只有单击才是选择。删除只对手动单节点（二次确认），订阅节点不能单独删、只提示（没有“隐藏节点”机制，不做假删除）。复制链接新增 `buildNodeLink`（与 `parseNodeLink` 互逆，八路协议；SS 链接没位置放档位所以带不回去，与 0.1.60 解析器的结论一致）。
- 升版：`pubspec.yaml` `0.1.60+61` → `0.1.61+62`、`lib/brand/remote_config.dart` `appVersion` → `0.1.61`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.61（引入版本标注不动）。教程已同步（选节点长按菜单、DNS 解析策略、出口优先、逐节点探测四段）。
- 测试：`flutter analyze lib test` 无问题；`flutter test --no-pub` 全量 1171/1171 全过（0.1.60 基线 1142＋净新增 29 项：新增 30 项、去掉 1 项旧用例——“点铅笔进详情页”被 7 项菜单用例取代；fail-closed 决策 5 项＋build 拒绝规则 2 项＋探测门控 2 项＋hopPorts 3 项＋链接往返 11 项＋长按菜单 7 项）。真 sing-box 1.14.4 `check`：本地三份全过、测试机（166.0.17.193）三份全过，反向对照改 bogus 必 FATAL。推仓脚本 dry-run 通过（`push-client-099.py`，未推送）。
- 未核实：真机（安卓上游入站浏览恢复、测延迟照常；HY2 刷新两次后跳跃段还在；节点行改版：无铅笔、名字一行硬截断、长按／右键菜单四项各走一遍、长按后选中态不变；Windows＋安卓）。面板侧：面板 1.4.100 须补 sing-box JSON／Clash 里的 `egress_ip_version` 字段，否则登录路径下档位仍是 null、本版的 fail-closed 是唯一保护。

### v0.1.66 六个框外框等大＋顶栏加实＋弹窗贴内容收紧、改深 navy 玻璃面（2026-12-11）

- 背景（用户 2026-12-11 15:46 安卓＋Windows 真机验 0.1.65，拍板先修 0.1.66、看真机效果；修不好再谈回退 0.1.61）：①六个框外框大小不一（安卓实测第一排 173/273/182、第二排 274/178/171，Windows 同样毛病）；②顶栏公告重叠（公告卡片滑到置顶栏底下时，夜晚主题顶栏玻璃太透，跑马灯的字透出来跟“哲学系”标题叠在一起）；③所有弹窗都变得几乎满屏高、颜色与主题不搭（Windows 实测点首页“当前出口”卡片弹出的详情弹窗 383×865，窗口才 464×881，内容只有标题＋两行字＋一个“关闭”，全挤在框中间；以前是贴着内容的小弹窗）。
- 做法（纯视觉修复版，不改连接、核心、配置生成、订阅解析、测速、DNS 策略；折射打磨仍只做夜晚主题，其它主题保持 0.1.64 的 blur 玻璃；六个框里排布钉死、大开关原先动效、主题弹窗、布局对回 0.1.61 都保持 0.1.65 的状态不动）：①六格——根因不在 Row（三等分 Expanded＋8px 缝是对的），在玻璃卡片的面／边框是 Stack 里的非定位孩子、按内容尺寸画；修法让玻璃面／边框撑满格子：RefractiveGlass 给带边框的面 Container 显式宽高（只在约束紧时给）＋alignment topCenter，LiquidGlass 的面改成 Positioned.fill 的 Container、内容是唯一的非定位孩子、Stack 按它定尺寸、内容在面内居中；边框挪到 Positioned.fill 的面 Container 上后内容 Padding 补 1px 边框（分段 48、六格钉死各处），Row、Expanded、六格高 102、间距 8 一字不动。②顶栏——只加实顶栏这一处：LiquidGlassSliverAppBar 的面改走新增的 dense 档（深 navy .92/.88＋blur 32／折射 frost 0.7），公告卡片与跑马灯一字不动；其它主题顶栏同步加实。③弹窗——(a) 高度：Dialog.build 里 Align 按 constraints.biggest 取尺寸，AlertDialog 外框＝全部约束（384×833），玻璃面按它取尺寸也画成满屏高；修法在 showAppDialog（唯一入口）里新增 _DialogGlass：玻璃与弹窗做 Stack 里的两兄弟，玻璃在下、弹窗在上，每帧后量看得见的卡片（Dialog 里的第一个 Material）的实际尺寸，把玻璃面做成同尺寸的盒子居中叠在卡片位置上，弹窗本身按路由约束正常布局、玻璃不约束它（Intrinsic 方案量 ListView 固有尺寸会抛错、定死尺寸量尺寸是死循环，两版都走过，已弃）；(b) 颜色：solid 面深色档 deepBlue .94/.90 改成深 navy 调（background .94＋backgroundGradient[1] .90），保留磨砂感。
- 升版：`pubspec.yaml` `0.1.65+66` → `0.1.66+67`、`lib/brand/remote_config.dart` `appVersion` → `0.1.66`、`test/settings_page_test.dart` 4 处同步改 0.1.66（引入版本标注不动）。TUTORIAL.md 无新功能／新配置项，不用动。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1232/1232 全过，EXIT=0**（日志 `~/workspace/flutter-0166-full6.log`，`03:17 +1232: All tests passed!`；0.1.65 基线 1225＋本版新增 7 项）。新增 `test/glass_face_066_test.dart`（面宽＋居中 2 项、顶栏像素 1 项）与 `test/dialog_066_test.dart`（弹窗贴内容＋二分 V2/V3＋颜色 4 项）。复现测试修前全红、修后全过：六格面宽修前 [59.6, 114.0, 114.0, 114.0, 74.6, 72.0]→修后六格全 114.0，数值文字居中；顶栏条带亮度极差修前 33.77→修后 15.07（阈值 25）；弹窗面修前 384×833→修后 280×220（与卡片同尺寸）。全量初版 29 失败分四簇全修完：节点弹窗 12 项（Intrinsic 量 ListView 固有尺寸抛错→_DialogGlass 两兄弟做法）、1px 边框 8 项（内容 Padding 补 1px）、golden 9 张有意改动重拍并逐张肉眼验收、liquid_glass_test 1 项（_DialogGlass 第一帧还没玻璃，测试多 pump 一次）。顶栏像素测试的 toImage 须包 `tester.runAsync`（直接调会让体后收尾 pump 等不到帧、body 已结束、tearDown 始终不跑、挂 10 分钟超时；二分定位：跳过 toImage 后 1 秒完成）。golden 9 张重拍：首页夜晚／湖光／落日各两张、节点页白天两张、blur_proof 一张；blur_proof 像素采样按 dense 档改写（栏内淡淡的色晕、栏下原色红一字不动）。推仓脚本 dry-run 通过（`push-client-104.py`，未推送）。
- 未核实：真机（六个框等大等宽、数值居中；公告滑进顶栏底下时标题可读、跑马灯字糊到读不出；弹窗贴内容、颜色跟主题走；Windows＋安卓）。

### v0.1.67 0.1.66 真机翻车回退热修复（2026-12-11）

- 背景（用户 2026-12-11 20:22 安卓真机报）：更新到 0.1.66 后打开，首页一片空白、底栏四个 tab 跑到屏幕最上面，应用没法用（“完全坏了”“一片空白”“下面四个菜单跑到最上面了”）；同一台小米手机上 0.1.65 渲染正常。截图像素核实：亮像素只在 y 0–200（状态栏＋四个 tab）与 y 2000–2100（手势条），y 80–2000 只有背景渐变——底栏确实在顶部、首页确实全空、背景确实在画，与“首页玻璃全灭、底栏 fallback 仍在、背景非玻璃”吻合（首页玻璃件都走折射路径，底栏走 blur 回退）。
- 复现（没复现出来，诚实记下）：新增 `test/repro_067_test.dart`，泵真实 AppShell＋HomePage，390×844 与 360×800@dpr 3.0 两个视口，断言顶栏在顶、底栏在底、六个框可见——2/2 全过（底栏 rect 390×844 时 (1,785,389,843)、360×800 时 (1,741,359,799)，都在底部）。测试光栅器上 `isShaderFilterSupported` 是 false，所有玻璃走 blur 回退，折射路径从来没被测试跑过；真机（Impeller）走折射路径，bug 在测试里不可见。静态约束逐项推演（六个框紧宽紧高、SliverAppBar flexibleSpace 紧 390×56、分段紧宽松高、底栏紧宽高无界→回退）下折射路径布局本身没问题，shader 文件与 0.1.65 字节一致，根因短时间钉不死；“底栏跑到顶部”在 Scaffold 布局里也说不通，最可能的解释是折射层在真机 Impeller 上出问题导致整帧合成异常，但沙箱验证不了。
- 做法（回退热修复，不再试一次）：按“钉不死就回退”，把 0.1.66 的三处玻璃改动回退到 0.1.65 原样（逐字节一致）：liquid_glass 的面改回 Stack 里的非定位孩子（按 child 取尺寸）、dense 参数与 barDense 撤掉、solid／dense 深色档改回亮蓝 deepBlue 两档；refractive_glass 的 dense 参数撤掉、面 Container 的显式宽高＋topCenter 撤掉、solid 面改回 deepBlue 两档；app_motion 的 showAppDialog 把 _DialogGlass 撤掉，改回 `RefractiveGlass(solid: true, borderRadius: 28)` 包弹窗。测试文件与 9 张 golden 同步恢复 0.1.65 版（blur_proof 像素采样回到粉红口径；settings 4 处版本号改 0.1.67），删 dialog_066／glass_face_066 两个断言 0.1.66 行为的测试文件。六个框、顶栏、弹窗三处外观修复等根因查清后再重做，本版不许再试一次。
- 升版：`pubspec.yaml` `0.1.66+67` → `0.1.67+68`、`lib/brand/remote_config.dart` `appVersion` → `0.1.67`、`test/settings_page_test.dart` 4 处同步改 0.1.67。TUTORIAL.md 无新功能／新配置项，不用动。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1227/1227 全过，EXIT=0**（日志 `~/workspace/flutter-0167-full1.log`；0.1.66 基线 1232 − 0.1.66 新增 7 项 ＋ repro 2 项）。复现测试在 0.1.66 代码上也能过（blur 路径布局正常），不是“修前红、修后绿”的折射判据——它守的是整壳布局，折射路径本身在测试环境不可跑。推仓脚本 dry-run 通过（`push-client-105.py`，未推送）。
- 未核实：真机（首页正常渲染、底栏在底部、六个框／顶栏／弹窗回到 0.1.65 的样子——即 0.1.65 已知的三处外观问题会回来：六个框大小不一、顶栏公告重叠、弹窗满屏高，这是回退的代价；Windows＋安卓）。根因本身仍未钉死，下一步查的方向：拿真机跑 0.1.66 的 debug 包看日志／帧状态，或在折射路径里加兜底（shader 异常时退回 blur 面，而不是整片空白）。

### v0.1.68 0.1.66 空白页根因钉死＋三处外观修复重做（2026-12-12）

- 背景（用户 2026-12-11 23:23 授权“开始找出问题解决吧”）：0.1.66 安卓真机翻车（首页一片空白、底栏四个 tab 跑到屏幕最上面），0.1.67 回退热修复后用户 23:22 安卓真机确认回到 0.1.65 的样子。0.1.67 协调员没钉死根因（测试环境复现不出来：测试光栅器上 `isShaderFilterSupported` 为 false，折射路径从没被测试跑过）。
- 根因（已钉死，证据链见 `031-invest/068-changes.md`）：0.1.66 给折射面 Container 加的显式宽高（`width: constraints.hasTightWidth ? w : null`、`height: constraints.hasTightHeight ? h : null`，加 `alignment: Alignment.topCenter` 与 padding 补 1px）会让 Impeller 整页空白。决定性证据是 Linux 桌面 Impeller 复现：沙箱里 Flutter 3.50.1＋`--enable-impeller`、窗口 390×844，0.1.66 代码复现出与用户安卓截图一模一样的故障（四个 tab 在屏幕最上方、下面全是空白深 navy、背景渐变没画），同一套环境下 0.1.65 代码窄屏渲染完全正常；二分：只撤顶栏 `dense: true` 仍空白，只把面 Container 的显式宽高＋topCenter＋padding 补 1px 回退到 0.1.65 写法即恢复正常（其余 0.1.66 改动——LiquidGlass 的 Positioned.fill 面重构、dense 档、_DialogGlass——都在，页面正常）。已排除：shader 契约（uniform 下标 0–5 与 0.1.65 一字不差，shader 文件字节一致）、引擎版本（CI 两版同钉 Flutter 3.50.1）、main 的 precache（失败只退回 blur，不空白）。
- 做法（纯视觉修复版，业务逻辑一字不动）：把 0.1.66 的三处修复按 0.1.68 修法重做回来——折射面不再给显式宽高，改走与 LiquidGlass 0.1.66 同款的 `Positioned.fill`（面填满 Stack、内容是唯一的非定位孩子、Stack 顶对齐＋水平居中，约束松时面贴内容），Linux 桌面 Impeller 窄屏实测：页面完整渲染（顶栏、大开关、节点／出口卡、六个框、底栏在底部），六个框面宽像素实测全是 113–114（满格、等宽），数值与小字在格内水平居中；顶栏 dense（深 navy .92/.88＋blur 32／折射 frost 0.7）与弹窗 _DialogGlass（玻璃与弹窗做 Stack 两兄弟、玻璃贴卡片尺寸）按 0.1.66 原样恢复。另给折射路径加兜底：折射构建／加载任何异常都退回 blur 玻璃面、绝不空白（见 `031-invest/068-changes.md` §5）。
- 升版：`pubspec.yaml` `0.1.67+68` → `0.1.68+69`、`lib/brand/remote_config.dart` `appVersion` → `0.1.68`、`test/settings_page_test.dart` 4 处同步改 0.1.68（引入版本标注不动）。TUTORIAL.md 无新功能／新配置项，不用动。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1237/1237 全过，EXIT=0**（0.1.67 基线 1227＋恢复的 0.1.66 新增 7 项＋新增 refractive_face_068 3 项）。新增 `test/refractive_face_068_test.dart`（面 Container 不给显式宽高、面填满格子的回归测试，见 `031-invest/068-changes.md` §5 的诚实说明：折射路径本身在测试环境不可跑，Impeller 窄屏复现是本版的回归判据）。9 张 golden 恢复 0.1.66 版（与 0.1.68 渲染像素一致，golden 测试全过）。推仓脚本 dry-run 通过（`push-client-106.py`，未推送）。
- 未核实：真机（六个框等大等宽、数值居中；公告滑进顶栏底下时标题可读、跑马灯字糊到读不出；弹窗贴内容、颜色跟主题走；Windows＋安卓）。

### v0.1.69 六项优化：节点行去出口标识＋五处玻璃改柔和＋输入框两修＋局域网复制＋只留墨蓝＋搜索折叠（2026-12-12）

- 背景（用户 2026-12-12 07:31 批了五项优化、07:32 追加第 6 项，一并做进一版；07:32 附真机截图：管理订阅→编辑订阅→重命名弹窗，键盘把弹窗内容顶得脱离背景弹窗）：①节点列表去掉“出口”标识，腾宽度给节点名，左边协议圆圈点开可看出口信息；②管理订阅页、我的页、长按节点点编辑后的页面、节点编辑页面、公告页面五处玻璃白色太强烈，改柔和、与其他页面统一；③输入框点一下光标一直留在里面、点别处也不走（点框外要失焦），打字时内容被输入法顶出去、不在背景弹窗上（弹窗要随键盘自适应）；④设置页局域网代理账号密码加一键复制按钮；⑤所有主题删除、只保留夜晚模式并改名“墨蓝”，先把一个主题打磨完善好，再开发其他主题样式；⑥节点页面顶部搜索输入框不要一直显示，改右上角搜索图标，点一下再出现输入框。
- 做法（业务逻辑一字不动）：①删节点行出口 v6 徽标（`出口✓`／`出口✗`）；协议圆圈点开本来就是节点详情（`NodeInfoDialog`，含“IPv6 出口”＋出口 IP），不用另造入口；删已无引用的 `node_ipv6_egress` import（analyze 核实）。②根因钉死——不是 token 不同，是 `RefractiveGlass` 在无界约束（SliverList 孩子）下直接退回 blur 面（白 .42/.15/.08），首页卡有显式高度走折射面（白 .10/.04/.02）；修法只动 `refractive_glass.dart`：无界时用量到的已布局尺寸给 shader 传 uSize，量到之前先画折射面＋内容（首帧就与首页一个白度），面仍走 `Positioned.fill`、不给显式宽高（0.1.66 教训）。Impeller 窄屏像素实测（面-底亮度差）：订阅添加卡 +45.3→+18.3、我的页五卡 +59.1/+39.9/+27.4/+27.4/+46.8→+26.8/+21.6/+22.5/+13.3/+21.6（我的页复现背景是黑、真机是 navy，实际差更小），首页对照组一字不动（+14.2/+3.4/+6.6/+8.1）；测试光栅器跑不了折射路径，第 2 项无 widget 测试覆盖、靠 Impeller 截图验证。③(a) 新增 `DismissKeyboard`（`Listener.onPointerDown` 绕过手势竞技场＋点位落在焦点框内不失焦），接进 main 的 MaterialApp builder，页面与弹窗都覆盖，点弹窗外遮罩关弹窗同时失焦；(b) `showAppDialog` 路由层 `AnimatedPadding(bottom: viewInsets.bottom)`＋内层 `removeViewInsets` 中和 Dialog 自带位移＋`maxHeight` 防溢出，两层弹窗各做各的位移，编辑订阅弹窗另加 `scrollable: true`（内容偏高时改走滚动、不报溢出）；按用户 exact 流程写叠层测试。④用户名／密码行各加复制图标按钮（密码复制实际值、不是掩码）。⑤注册表只留 `night`（显示名“墨蓝”，id 不动仍是 `'night'`，已存偏好与远程配置零迁移），`byId` 对未知／已删 id 回落墨蓝，删 `toggle()`，设置页主题文案改“当前：墨蓝”，主题入口保留（弹窗里只有一行墨蓝）；测试与 golden 里已删主题的用例与图片一并处理（删 6 张 golden，新增 2 张墨蓝节点页 golden，blur_proof golden 按夜晚重拍，其余 14 张字节一字不动）。⑥搜索默认收起，右上角搜索图标；点图标展开并获焦点，再点收起并清空搜索条件、恢复完整列表；搜索仍是输入即过滤；其他布局不动。
- 升版：`pubspec.yaml` `0.1.68+69` → `0.1.69+70`、`lib/brand/remote_config.dart` `appVersion` → `0.1.69`、`test/settings_page_test.dart` 4 处同步改 0.1.69。TUTORIAL.md 已同步：§9 主题与显示整节按单主题改写，§1 首页段与 §9 液态玻璃段改墨蓝口径，§8 局域网代理加复制按钮一句（节点页搜索折叠不用同步，教程里没写搜索框常显）。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1231/1231 全过，EXIT=0**（0.1.68 基线 1237＋新增 6 项（键盘焦点 4＋弹窗键盘 2）－删多主题测试 12 项；全量初跑 2 项红是搜索折叠后“搜索节点”字样不再常显、改用搜索图标断言；单主题重写时 4 处断言错沿用白天值、按墨蓝实测值改写）。Impeller 窄屏实测（390×844，`shaderSupported=true program=true`）：首页完整渲染、六个框与改前像素一致，订阅添加卡与我的页五卡面亮度大幅回落到折射档，节点页搜索图标在右上角（截图里被 DEBUG 标盖住，widget 测试已证存在），公告页无数据无卡、靠代码核查＋同一像素机理覆盖。推仓脚本 dry-run 通过（`push-client-107.py`，未推送）。
- 未核实：真机（键盘两行为：点框外失焦、编辑订阅→重命名→点输入框弹键盘后输入框仍在弹窗内；五处玻璃观感与首页是否一致柔和；墨蓝改名与主题弹窗只有一行；搜索折叠展开／收起恢复列表；局域网复制按钮各复制一次；Windows＋安卓）。

### v0.1.70 节点页顶部两项：小按钮进顶部同一行＋测试信息段只在测试时显示（2026-12-12）

- 背景（用户 2026-12-12 11:20 批两项）：①节点页面顶部“一键测速”和“全部自动选择”改小，放到顶部搜索图标左边、同一行；②节点页面顶部那一段测试信息改成测试的时候显示、测试后 6 秒隐藏，注意交互体验。
- 做法（业务逻辑一字不动）：①两个按钮改小号胶囊（字号 13、图标 xs、内边距 8/6、高 34），窄屏进 SliverAppBar actions、宽屏排内容首行右上角，都在搜索图标左边同一行；原来按钮行占的高度还给节点列表（窄屏收起无栏底、展开栏底只剩搜索框 88，搜索框顶仍在 72）。按钮的点击/长按/禁用/测速中变“取消测速 X/Y”一字不动。②测试信息段（测速口径/上次测速那段）平时不显示、不占高度，节点列表顶到头；测速进行中（一键/组/单节点/自动选择）顺滑展开（高度＋透明度 300ms，不硬跳），测完留 6 秒再顺滑收起；6 秒内重测保持显示、计时重置；进页面时正在测速直接显示。文案一字不动；测速失败/自动选择解释/订阅地址提示三条横幅不在本项范围，照常显示。
- 升版：`pubspec.yaml` `0.1.69+70` → `0.1.70+71`、`lib/brand/remote_config.dart` `appVersion` → `0.1.70`、`test/settings_page_test.dart` 4 处同步改 0.1.70。TUTORIAL.md 已同步：顶部小按钮位置、测试信息段显示时机两处。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1236/1236 全过，EXIT=0**（日志 `~/workspace/flutter-0170-full.log`；0.1.69 基线 1231＋新增 `nodes_topbar_070_test.dart` 5 项：窄/宽屏同一行与栏底高度、测试信息隐藏/显示/测完 6 秒收起/6 秒内重测计时重置/进页面正在测速直接显示；layout_063/064/065 栏底锚点同步，节点页 golden 按新顶部重拍）。Impeller 窄屏实测（390×844，`shaderSupported=true`）：平时态小按钮在顶部同一行、测试信息段不占高、组头顶到工具栏下；测速态“取消测速 2/6”小按钮＋测试信息段展开在工具栏下。推仓脚本 dry-run 通过（`push-client-108.py`，未推送）。
- 未核实：真机（小按钮点按手感与标题不被挤、测试信息显隐顺滑不顶动列表、测完 6 秒收起；Windows＋安卓）。

### v0.1.71 十套配色主题：墨蓝标准上加九套，只改配色（2026-12-12）

- 背景（用户 2026-12-12 批）：墨蓝一个主题打磨完，开始做主题——不做白天/夜晚模式，一个主题就是一种颜色，主题只改配色；要有男性/女性不同受众的主题色；樱粉与高纯度玫粉两种都要；再加冰蓝、青色；十套样图逐套看过后批准全部做进去。
- 做法（布局、玻璃结构、组件尺寸、业务逻辑一字不动）：注册表共十套深色配色——墨蓝（默认，原“夜晚”改名，id 仍是 `night`，数值一字不动）／墨绿／石墨／绛红／冰蓝／青色／樱粉／玫粉／薄荷／奶茶。九套新主题同一套派生：开关渐变＝[主色，主色亮档]、关态灰与墨蓝相同、选中态背景＝点缀色、选中字＝主色、Logo 脸＝点缀色、信号弧＝点缀高光（整图跟点缀走，与样图一致；墨蓝保持冰白弧＋香槟金脸）；玻璃白面档位/弹窗面/卡片圆角等可选字段全留空，与墨蓝同走回落（弹窗底自动跟主色），只换颜色不换质感。真折射玻璃（0.1.65 只在墨蓝启用）同步铺到十套，面色由 token 派生跟主题走。设置页主题弹窗列十套：每行底色渐变块＋主色/点缀色点预览、当前主题打勾、点一套立即切换并持久化（`app_theme_id`，未知/旧 id 回落墨蓝）；设置行副标题“当前：X”跟随主题名。远程配置无主题 id 白名单，新 id 不受影响。
- 对比度逐套实测（次要文字/底色、次要文字/玻璃面、点缀/底色、选中字/选中底、白字/主色）：十套文字类全部 ≥4.5:1；只有玫粉样图点缀 #FF7EB0 衬主色选中字 4.20:1，小幅提亮到 #FF8FBC（同色相）后 4.69:1，纯度观感不变，其余数值照样图。
- 升版：`pubspec.yaml` `0.1.70+71` → `0.1.71+72`、`lib/brand/remote_config.dart` `appVersion` → `0.1.71`、`test/settings_page_test.dart` 4 处同步改 0.1.71。TUTORIAL.md §9 主题与显示已同步十套与切换方式。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1240/1240 全过，EXIT=0**（日志 `~/workspace/flutter-0171-full.log`；0.1.70 基线 1236＋seven_themes 改十套注册表/派生规则/对比度/持久化净增 4 项；app_style 注册表断言、refraction_proof 折射门控断言、settings_page 主题弹窗十套与色点断言同步；墨蓝 golden 未变）。Impeller 窄屏实测（390×844，`shaderSupported=true`）：玫粉/冰蓝/青色/石墨四套首页＋设置页主题弹窗截图，底色/点缀/色点预览/打勾都对、六个框与底栏位置不变、无空白页。推仓脚本 dry-run 通过（`push-client-109.py`，改动 13、新增 0、删除 0，未推送）。
- 未核实：真机（十套逐套观感、Logo 染色、弹窗十行滚动与点选手感；Windows＋安卓）。

### v0.1.72 设置页分区＋主题选择改底部滑出圆圈网格（2026-12-12）

- 背景（用户 2026-12-12 给两张安卓真机截图作参照下单）：①像左图一样给设置页划分区域，比如代理、通用、应用；②像右图一样给主题弹窗改显示方式，点击主题，主题选择弹窗从下面滑出，一行四个排列。
- 做法（业务逻辑一字不动，只改设置页排布与主题选择呈现）：①设置页按参照图分区——分区标题小字（次要文字色）在上、下面一组玻璃卡装该区所有行、区与区之间留白；共六区：外观（界面主题、语言）／代理（分流模式、局域网代理组）／通用（订阅自动更新、通知、开机自启或后台保活、TUN 模式）／应用（分应用代理，仅安卓显示整区）／高级（DNS 配置、自定义规则、导出诊断包、连接检测、清除缓存）／关于（版本、检查更新、更新通道、检查应用更新）。原来「常用＋高级折叠」两层摊平进分区（DNS 两层折叠一并摊平，标题与副标题保留成一行），每一项功能、开关行为、弹窗、跳转、文案一字不动，一项不丢不重复；参照图里的「自动测速」当前客户端不存在，不新增。宽屏内容列 640 上限不变，分区在宽屏同样成立。②主题选择改底部滑出：点「界面主题」行（行右侧显示当前主题名＋右箭头，参照图样式），选择框从屏幕底部滑出（弹簧曲线、贴底留小边距、圆角、玻璃实面与弹窗同一套，底下内容糊成色块），标题「界面主题」，十套主题圆形色块网格一行四个（4+4+2），圆圈用该主题开关渐变填充＋右下角点缀色小点，圆圈下是主题名，选中项描边框圈住；点一套立即切换并持久化、框不自动关（连着点十套对比，框本身颜色跟新主题走），关法：右上角关闭、点框外、下滑拖拽、返回键；矮屏内容可滚不溢出。底部 sheet 统一入口 `showAppBottomSheet` 进 `app_motion.dart`，与 `showAppDialog` 同一套玻璃。
- 升版：`pubspec.yaml` `0.1.71+72` → `0.1.72+73`、`lib/brand/remote_config.dart` `appVersion` → `0.1.72`、`test/settings_page_test.dart` 4 处同步改 0.1.72。TUTORIAL.md 已同步：设置页分区一览、换主题底部滑出圆圈网格、各入口路径改分区口径（代理区/通用区/应用区/高级区/关于区）。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1240/1240 全过，EXIT=0**（日志 `~/workspace/flutter-0172-full.log`；与 0.1.71 基线同数——结构测试改分区断言、主题三测试改 sheet 断言（一行四列/十格齐全/点选切换且框不关/选中框跟随/圆圈渐变与色点），layout_064/065 设置页首行锚点同步为分区标题「外观」，更新通道两测试的无 URL 断言圈定弹窗本身（DNS 摊平后页内 DoH 地址常驻可见）；墨蓝 golden 未变）。Impeller 窄屏实测（390×844，`shaderSupported=true`）：设置页顶部（外观/代理/通用区）、设置页下部（高级/关于区）、主题底部 sheet 打开态（墨蓝）、玫粉主题 sheet 截图，分区清楚、sheet 四列整齐、选中框对、无空白页无溢出。推仓脚本 dry-run 通过（`push-client-110.py`，未推送）。
- 未核实：真机（分区排布观感、sheet 滑出动画与下滑关闭手感、十套圆圈辨识度、矮屏滚动；Windows＋安卓）。

### v0.1.73 十套亮色主题：暗十亮十共二十套，浅底深字（2026-12-12）

- 背景（用户 2026-12-12 下单）：现在主题都是暗色系白色文字，设计几种亮色系、黑色（暗色文字）的主题，先做样机看效果；样机七套（云白/雾蓝/青瓷/银灰/桃粉/燕麦/薄荷白）批准后再加三种（鹅黄/紫藤/珊瑚），凑十套亮色，与暗色十套共二十套，用户批准数值照做。
- 做法（布局、玻璃结构、组件尺寸、业务逻辑一字不动，暗色十套像素级不回归）：注册表加十套亮色（Brightness.light，浅底＋带主题色调的深墨主文字）——云白/雾蓝/青瓷/银灰/桃粉/燕麦/薄荷白/鹅黄/紫藤/珊瑚，暗十在前、亮十在后，默认仍墨蓝。派生与暗色同款、两处不同：选中态字白字（点缀已压深到衬白字 ≥4.5:1）、Logo 在主色圆盘上反白（云白保留香槟金脸＋淡金弧）。亮色适配全走 token 与共用组件：新增 `primaryText` token（暗色默认白、零改动，亮色深墨灌进 textTheme 全档位与 iconTheme）；玻璃亮色面改白玻璃档（折射面白 .55/.40/.30、blur 回退 .62/.45/.35）＋主文字色细边，弹窗实面浅色深字；大开关亮色改主色渐变实盘＋Logo 反白、已连接呼吸环走点缀色，关态置灰不变；顶栏标题走主文字色、底栏选中点缀色/未选次要色、分段白片加细边；状态栏/导航栏图标亮暗随主题亮度切换。主题 sheet 二十套一行四个排五排（亮色圆圈浅色底渐变＋主色小点，一眼分亮暗；云白与墨蓝开关渐变相同靠这个分开），点选即换不关、矮屏可滑。真折射铺到二十套。
- 对比度逐套实测（主文字/底、主文字/卡面、次要/底、次要/卡面、点缀/底、点缀/卡面、白字/主色、选中字/选中底）：亮色十套文字类全部 ≥4.5:1；两处样机值微调（同色相压深）：云白点缀 #9C7C14→#86680F（点缀/底 3.70→4.91、白字/点缀 3.96→5.25）、鹅黄主色 #96761C→#8F6F18（白字/主色 4.28→4.71），其余数值照样机。
- 升版：`pubspec.yaml` `0.1.72+73` → `0.1.73+74`、`lib/brand/remote_config.dart` `appVersion` → `0.1.73`、`test/settings_page_test.dart` 4 处同步改 0.1.73。TUTORIAL.md §9 主题与显示已同步二十套（暗十亮十、换主题五排、二十套一览、亮色大开关与折射口径）。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1243/1243 全过，EXIT=0**（日志 `~/workspace/flutter-0173-full.log`；0.1.72 基线 1240，净增 3 项：亮色对比度、两处微调钉死、桃粉持久化；seven_themes 改二十套注册表/派生/对比度、app_style 注册表、refraction_proof 折射门控、settings_page sheet 二十格与亮色圆圈断言同步；墨蓝 golden 未变）。Impeller 窄屏实测（390×844，存 `~/workspace/073-repro/`）：首页云白、首页桃粉、节点页雾蓝、设置页银灰、主题 sheet（桃粉激活、二十圆圈五排）、节点信息弹窗（桃粉），另加墨蓝首页对照——深字可读、卡片分得清、无白字残留、无空白页，墨蓝样子不变。纯 UI 不涉及配置生成，不跑 sing-box check。推仓脚本 dry-run 通过（`push-client-111.py`，未推送）。
- 未核实：真机（亮色十套逐套观感、大开关反白 Logo 与呼吸环、状态栏图标亮暗、sheet 五排点选手感；Windows＋安卓）。

### v0.1.74 大开关状态语言：开全原金、关全置灰、外圈只在开时动（2026-12-12）

- 背景（用户 2026-12-12 拍板）：logo 在连接开启时全是原来的金色，代理开关关闭时全部置灰；圆圈外面的动态效果关闭时静止、打开才动态。颜色与动效本身就是状态信号，二十套主题统一。
- 做法（布局、尺寸、业务逻辑一字不动）：大开关 Logo 不再按主题染色——资产本身就是原金（主色 #F0C35C），开态不传 Image color 直接用原色（脸＋三道弧全金，墨蓝原冰白弧也统一成金）；关态整图去色＋Opacity 0.45 置灰（原有做法，弧另压 0.25），两层 250ms 交叉淡入淡出。`logoFace`/`logoArc` token 与二十套定义里的值全部删除（字段/copyWith/lerp/测试一并清理，不留死代码）。外圈两圈呼吸光圈只在开时动：已连接金圈 2.4s 呼吸、连接中 1s 脉冲、断开中保持动态到真正关闭再 600ms 顺滑收尾停到中间态（scale 1、opacity .65），关闭静止、控制器停转不空转；边框色切换 250ms 平滑过渡。按下缩 .94 不变。
- 暖盘核查：金 Logo 对亮色主色盘逐套算对比度＋Impeller 截图逐套看——鹅黄原盘渐变 [#8F6F18,#B08D24] 对比 2.84/1.90、弧发糊，圆盘渐变单独压深一档 [#7A5E12,#96761C]（3.69/2.58，底色/主色/点缀不动，二十套唯一 powerGradient≠[主色,亮档]）；燕麦 4.14/2.87、珊瑚 3.28/2.48、桃粉 3.67/2.71 截图都分得清，不动。亮色十套金/盘对比逐套 ≥2.4 写进测试锁住。
- 升版：`pubspec.yaml` `0.1.73+74` → `0.1.74+75`、`lib/brand/remote_config.dart` `appVersion` → `0.1.74`、`test/settings_page_test.dart` 4 处同步。TUTORIAL.md 首页大开关与 §9 主题处同步新状态语言。
- 测试：`flutter analyze lib test` 0 问题；全量 `flutter test --no-pub` **1247/1247 全过，EXIT=0**（日志 `~/workspace/flutter-0174-full.log`；0.1.73 基线 1243，净增 4 项外圈动静断言：关静止/开动态/连接中脉冲/开→关收尾静止；Logo 图层测试改不染色断言；seven_themes Logo 染色测试改金/盘对比度）。golden 重拍 6 张属预期内改动（Logo 图层 4 张开全金/关全灰、首页夜晚 2 张关态置灰＋光圈静止中间态），逐张人工看过。Impeller 窄屏实测（390×844，存 `~/workspace/074-repro/`）：墨蓝开/关、玫粉开、云白开/关、鹅黄开（压深前后各一）、燕麦开、珊瑚开、桃粉开；两帧验证关态间隔 3 秒逐像素一致（0 差异）、开态有差异（按钮区 8515 像素）。纯 UI 不涉及配置生成，不跑 sing-box check。
- 未核实：真机（开/关切换动画手感、连接中脉冲、二十套逐套观感；Windows＋安卓）。

### v0.1.75 客户端内日志页＋安卓桌面小组件（2026-12-12）

- 背景（用户 2026-12-12 拍板）：先做客户端内日志页与安卓桌面小组件，做完再做语言（加英语），macOS 最后。
- 运行日志：复用既有插件 `logStream`（核心配置日志级别仍为 info），不另起收集、不写盘；`CoreService` 内存环形缓冲扩到最近 1000 行并提供结构化增量流，诊断包仍只取最近 50 行。设置页高级区「导出诊断包」旁新增「运行日志」：等宽小字实时滚动、自动跟随到底，用户上滑后不强拽；暂停/继续（暂停期间显示新日志条数）、清空显示（只清页面、不清核心缓冲）、复制当前筛选下可见内容；全部/警告/错误三档过滤；核心未运行、运行中无日志、筛选无结果都有明确空态。二十套主题走 token，暗色白字、亮色深字。日志与诊断包最近 50 行同源原文，可能含连接目标等信息，只在本机显示/复制、不自动外发，教程已提醒发送前自查。
- 安卓桌面小组件：约 4×2、可横竖缩放，墨蓝底圆角固定、不跟随二十套主题；显示当前节点名、状态文案与 Logo（运行中金色、未连接灰色，与大开关状态语言一致）。点按先绑定核心服务查真实状态：运行中直接停止；正在连接/断开忽略重复点按；未连接且 VPN 已授权、配置就绪、无节点/TUN 关/强制更新等门槛都满足时，后台直接启动核心，不打开 app；未授权或需要 Dart 侧提示/校验时打开 app 并自动走首页大开关逻辑；后台直启被系统拒绝时同样回落打开 app。app 内开关、切节点、设置与远程配置变化同步小组件；核心服务进程状态变化发显式包内广播写回小组件，点按与桌面刷新前再查真实状态，核心意外停止不显示假运行。设置页应用区（仅安卓）新增「桌面小组件」添加说明。Windows 不做小组件，构建不受影响。
- 升版：`pubspec.yaml` `0.1.74+75` → `0.1.75+76`、`lib/brand/remote_config.dart` `appVersion` → `0.1.75`、`test/settings_page_test.dart` 4 处同步。TUTORIAL.md 同步设置分区、桌面小组件添加方法、运行日志与排障入口。
- 测试与验证：见本版改动记录（analyze、全量 flutter test、Impeller 窄屏截图、安卓原生资源/引用核查与 dry-run）。纯 UI＋安卓原生壳，不改核心配置生成，不跑 sing-box check。
- 未核实：真机（日志实时滚动；小组件添加、点按直启/直停、未授权回落、app 内开关与切节点同步、核心意外停止不假运行）。

### v0.1.76 英语语言：简体中文 / English 双语界面（2026-12-13）

- 背景（用户 2026-12-12 拍板顺序）：日志页＋小组件（0.1.75）做完做语言、加英语，macOS 最后。
- 做法：设置页外观区「语言」行可选简体中文 / English（底部滑出选择框，与主题框同一口径），默认简体中文、老用户升级不变；选择持久化，切换整树重建立即生效、不用重启。机制是中文原文作 key 查表（`tr('设置')` / 带参数 `trf('已用 {0} GB', [...])`，英文表在 `lib/l10n/en_strings.dart`），中文是源语言、查不到回落中文，默认中文界面与加语言前逐字一致；不引入新依赖。全部用户可见文案覆盖：四页、弹窗、提示、错误信息、二十套主题名（Ink Blue、Cloud White 等）、安卓小组件状态文案、Windows 托盘菜单；品牌名「哲学系」两种语言都保留原字。节点名、订阅名、公告内容、日志原文、用户输入不翻译；诊断包导出文本保持中文。防漏测试强制每个 key 有译文、占位对应、lib 内无裸中文残留。
- 升版：`pubspec.yaml` `0.1.75+76` → `0.1.76+77`、`lib/brand/remote_config.dart` `appVersion` → `0.1.76`、`test/settings_page_test.dart` 4 处同步。TUTORIAL.md 同步语言选项。纯 UI 文案，不改核心配置生成，不跑 sing-box check。
- 测试与验证：见本版改动记录（analyze、全量 flutter test、英文 Impeller 窄屏截图与 dry-run）。
- 未核实：真机（英文界面逐页观感与长文案溢出、小组件与托盘菜单跟随、切换手感，Windows＋安卓）。

### v0.1.77 macOS 版第一批：系统代理模式＋未签名 DMG（2026-12-13）

- 背景（用户 2026-12-12 拍板顺序最后一件）：日志页＋小组件（0.1.75）、英语（0.1.76）之后做 macOS。第一批系统代理模式，不做 TUN、不做 Network Extension、不要付费开发者账号；TUN helper 第二批。
- 做法：新增 `macos/` 工程（应用名哲学系、bundle id `com.zhexuexi.client`、窗口 480×920 与 Windows 同口径、图标用品牌 Logo、不开 App Sandbox）；界面与 Windows 同一套（二十套主题、中英双语、订阅/节点/测速/日志页复用）。插件新增 macOS 纯 Dart 实现：打补丁版 sing-box darwin 二进制以子进程直跑（CI 从源码编，arm64/x64 分开出 DMG），mixed 入站当本地代理，`networksetup` 把系统代理指过去——开启前备份每个网络服务的原设置、关闭逐项恢复，异常退出下次启动自愈（杀遗留核心＋恢复系统代理），退出 app 前停核心恢复代理。macOS 不写 TUN 入站（单点收口）、设置页 TUN 开关换成系统代理说明行；测速测量核心扩到 macOS（开关关着也能测）；更新只查版、弹窗打开 Release 页手动下载 DMG（更新通道等用户定）。CI 新增 macOS job（macos runner，品牌注入 Python 版与 Windows/Android 同口径，ad-hoc 签名后 hdiutil 打 DMG），打包表单 platform 加 macos 选项，五项必填口径不变。
- 升版：`pubspec.yaml` `0.1.76+77` → `0.1.77+78`、`lib/brand/remote_config.dart` `appVersion` → `0.1.77`、`test/settings_page_test.dart` 4 处同步。TUTORIAL.md 新增 macOS 安装与使用（未签名打开方法、系统代理与 TUN 区别）。配置生成只压 macOS 的 TUN 入站、其余不动，未改生成逻辑本身，不跑 sing-box check。
- 测试与验证：见本版改动记录（analyze、全量 flutter test、宽屏截图与 dry-run；沙箱 Linux 编不了 macOS，CI 是第一道真编译）。
- 未核实：CI macOS job 首跑、真机（DMG 打开与 Gatekeeper、系统代理生效与恢复、开关/测速/订阅/日志）。

### v0.1.78 英文/布局四修：节点页顶栏底行挤爆、主订阅译名、日志颜色码（2026-12-13）

- 背景（用户真机报四处）：英文界面节点页底行摘要被按钮挤成一词一行撑高；顶栏「哲学系」标题被英文按钮挤没（中文测速中按钮变长也挤）；订阅管理页与节点页组头「主订阅」没译成英文；运行日志带 ANSI 颜色转义码，显示与复制是乱码。用户拍板：顶栏底行都保持一行，靠缩短文案解决，不改两行。
- 做法：底行英文按钮缩短（Refresh / Add / Manage）、摘要缩短为「96 nodes · Updated 03:29」口径并加一行省略号保护，中文文案不动；顶栏中文「全部自动选择」缩回「自动选择」、「取消测速 x/y」缩为「取消 x/y」，英文 Test all / Auto-select / Cancel x/y，按钮区限宽等比缩放给标题留保底宽度，标题不许消失（宽屏顶行同步核，其他页顶栏只有图标按钮、无同类问题）；系统默认订阅名显示走翻译（主订阅→Main subscription、手动添加→Added manually，含节点页组头、首页节点选择器、节点详情来源与订阅管理页徽标），用户改过的名字与存储值不动；核心日志入缓冲前剥掉 ANSI 转义序列，日志页显示/复制与诊断包最近 50 行都干净。
- 升版：`pubspec.yaml` `0.1.77+78` → `0.1.78+79`、`lib/brand/remote_config.dart` `appVersion` → `0.1.78`、`test/settings_page_test.dart` 4 处同步。TUTORIAL.md 顶部按钮文案同步「自动选择」。纯 UI 文案与布局，不改核心配置生成，不跑 sing-box check。
- 测试与验证：见本版改动记录（analyze、全量 flutter test、窄屏截图与 dry-run）。
- 未核实：真机（英文节点页顶栏底行、中文测速中标题、主订阅译名、日志复制无乱码）。

### v0.1.79 设置页英文漏译补齐：枚举 label 8 条＋DNS 摘要随语言刷新（2026-12-13）

- 背景（用户真机报）：英文界面设置页没翻译全，高级分区与更新通道的「自动」还是中文。
- 根因：更新通道（自动/自家服务器）、出口优先（关闭（仅 IPv4）/IPv4 优先/IPv6 优先）、日志过滤（全部/警告/错误）这 8 条是枚举 label，经 `tr(_label)` 动态查表，英文表里没有；防漏测试只核字面量 `tr('...')` 的 key，这组数据源又在裸中文白名单里放行，两头都没抓到。全仓同类排查（中文 literal 逐条分类）确认用户可见漏译就这 8 条，其余是品牌名、节点名后缀、诊断包文本、调试日志与自更新脚本。另发现 DNS 配置摘要是 static 列表、文案在首次访问时定格，切换语言后不刷新。
- 做法：英文表补 8 条（Auto / Own server / Off (IPv4 only) / Prefer IPv4 / Prefer IPv6 / All / Warnings / Errors，与现有文案口径一致）；DNS 摘要改 getter 每次按当前语言现算；防漏测试把动态查表数据源单独成组、强制英文表有译文，并加英文下三组枚举 label 无中文残留断言。
- 升版：`pubspec.yaml` `0.1.78+79` → `0.1.79+80`、`appVersion` → `0.1.79`、`test/settings_page_test.dart` 4 处同步。纯文案，不改核心配置生成，不跑 sing-box check。
- 测试与验证：见本版改动记录（analyze、全量 flutter test、英文设置页截图与 dry-run）。
- 未核实：真机（英文设置页六分区、更新通道弹窗、高级分区出口优先四档）。

### v0.1.80 macOS 应用改名「哲学系.app」（2026-12-13）

- 背景（用户拍板）：macOS 版程序坞与菜单栏显示「哲学系」，但「应用程序」文件夹里文件叫 `zhexuexi.app`，与 Windows「哲学系.exe」、安卓桌面名不一致。
- 做法：`macos/Runner/Configs/AppInfo.xcconfig` 的 `PRODUCT_NAME` 改「哲学系」，产物为「哲学系.app」（可执行文件同名，`CFBundleName`/`CFBundleDisplayName` 本来就是哲学系）；CI 打 DMG 时 lipo 架构核查与 DMG 卷名从 .app 名推导、不写死，DMG 文件名仍 `zhexuexi-macos-<版本>-arm64.dmg`/`-x64.dmg` 不变；品牌注入（`tool/brand_inject.py`）同步替换 `PRODUCT_NAME`，换品牌打包时 .app 名随品牌名走。教程 macOS 节 xattr 命令路径改 `/Applications/哲学系.app`。
- 升版：`pubspec.yaml` `0.1.79+80` → `0.1.80+81`、`appVersion` → `0.1.80`、`test/settings_page_test.dart` 4 处同步。纯改名，不改核心配置生成，不跑 sing-box check。
- 测试与验证：见本版改动记录（analyze、全量 flutter test、品牌注入副本实测与 dry-run；沙箱编不了 macOS，CI 是第一道真编译）。
- 未核实：真机（DMG 里拖出「哲学系.app」、首次打开「仍要打开」、覆盖旧版后旧 `zhexuexi.app` 需手动删）。

### v0.1.81 稳定性与性能优化（2026-12-13）

- 登录会话保活与连接状态同步优化，提升长时间运行的稳定性；后台任务调度收敛，减少无谓唤醒。
- 升版：`pubspec.yaml` `0.1.80+81` → `0.1.81+82`、`appVersion` → `0.1.81`、设置页版本断言同步。

### v0.1.82 退出登录与清除绑定入口分离（2026-12-14）

- 「我的」页退出登录只在已登录时显示，只清除本地登录会话，订阅与节点不受影响；未登录时不再显示退出入口，避免连环触发清除绑定。
- 清除主订阅绑定改为独立入口，仅在有主订阅绑定时显示；确认弹窗写明只清除主订阅绑定、手动导入的订阅不受影响。清除后手动导入的订阅与单节点立即重新加载显示；选中节点属于主订阅时回落到剩余节点，属于手动订阅时保留。
- 升版：`pubspec.yaml` `0.1.81+82` → `0.1.82+83`、`appVersion` → `0.1.82`、设置页版本断言同步。纯界面与状态逻辑，不改核心配置生成。

### v0.1.83 macOS 扫码、登录与订阅导入修复（2026-12-14）

- macOS 补相机用途声明，扫码添加可正常申请相机权限；Windows 与 Linux 隐藏扫码入口（插件无实现），改用粘贴导入。
- macOS 安全存储改走 legacy keychain，未签名 DMG 下登录令牌与订阅令牌可正常保存；钥匙串读写失败单独提示，不再一律报「稍后再试」。
- 订阅链接缺协议头时自动补 `https://`；「我的」页绑定弹窗粘贴第三方订阅链接时直接按手动订阅添加；空链接提交有明确提示，不再无反应。
- 升版：`pubspec.yaml` `0.1.82+83` → `0.1.83+84`、`appVersion` → `0.1.83`、设置页版本断言同步。

### v0.1.84 macOS 系统代理与存储可靠性修复（2026-12-14）

- macOS 系统代理设置逐条校验并回读核对：无权限修改系统网络偏好时明确报错并停止，不再显示已连接但流量直连；恢复失败保留备份供下次启动自愈。无备份时只清除本应用的回环残留，不再抹掉用户原有代理设置；自动代理配置（PAC）纳入备份与恢复，接管期间关闭、退出时还原；无鉴权时显式关闭鉴权标志。
- macOS 核心存储与 MMKV 迁至应用支持目录，不再落在文稿文件夹；旧数据首次启动自动迁移。补本地网络用途声明，局域网节点可正常申请权限。
- macOS 更新弹窗改 DMG 安装指引；桌面端有线网络也可自动更新订阅；扫码页隐藏无效手电筒按钮；诊断报告按系统代理模式显示。
- 升版：`pubspec.yaml` `0.1.83+84` → `0.1.84+85`、`appVersion` → `0.1.84`、设置页版本断言同步。

### v0.1.85 macOS 系统代理管理员授权（2026-12-15）

- macOS 设置/恢复系统代理走系统管理员授权并持久化：先直接设置（权限足够时不弹窗）；权限不足时首次弹窗授权并安装特权助手（launchd daemon），之后开/关开关经助手自动设置、不再弹窗；助手被删除或失效时自动重新弹窗授权重装。助手只接受设置/恢复系统代理的固定命令集并严格校验参数。取消授权明确提示且连接不开启，授权失败与普通失败分开提示，手动设置指引保留为兜底并写明端口。
- 设置页系统代理说明与教程补充授权说明，英文文案同步。安卓与 Windows 行为不变。
- 升版：`pubspec.yaml` `0.1.84+85` → `0.1.85+86`、`appVersion` → `0.1.85`、设置页版本断言同步。

### v0.1.86 macOS 系统代理设置修复（2026-12-16）

- macOS SOCKS 系统代理改用系统正确的命令名（`socksfirewall` 系列）：此前命令名拼写错误导致开启系统代理在备份阶段即失败、管理员授权弹窗无法触发。修复后首次开开关正常弹出管理员授权并安装特权助手，之后开/关开关自动设置；特权助手同步升级并在首次使用时自动重装。
- 授权与设置失败按原因分型提示：取消授权、管理员授权失败、自动化权限被系统拒绝、特权助手安装失败分别给出对应处理指引；每条失败命令的原始错误（退出码与系统报错摘要，已脱敏）记入日志页，便于定位问题。
- 补自动化用途声明；教程 macOS 节补充首次授权与失败查看日志的说明。安卓与 Windows 行为不变。
- 升版：`pubspec.yaml` `0.1.85+86` → `0.1.86+87`、`appVersion` → `0.1.86`、设置页版本断言同步。

### v0.1.87 桌面托盘菜单与 macOS 钥匙串优化（2026-12-16）

- Windows 托盘与 macOS 状态栏菜单：打开面板、路由模式（规则/全局/直连，单选打勾与客户端内同步）、系统代理开关（与大开关同源）、TUN 模式（仅 Windows）、复制环境变量（按平台终端格式）、打开目录、退出应用。macOS 状态栏单击下拉菜单，点窗口关闭按钮只关窗口挂后台继续运行，真退出走状态栏菜单或 Dock 右键；Windows 关窗口最小化到托盘。退出时停核心、恢复系统代理并移除托盘/状态栏图标。
- macOS 安全存储合并为单个钥匙串条目并进程内缓存：登录令牌、订阅令牌等不再逐项读取钥匙串，升级后最多确认一次授权（点「始终允许」），正常使用不再反复弹窗；旧条目首次启动自动迁移合并。
- 教程补充托盘/状态栏操作与钥匙串授权说明，英文文案同步。安卓行为不变。
- 升版：`pubspec.yaml` `0.1.86+87` → `0.1.87+88`、`appVersion` → `0.1.87`、设置页版本断言同步。

### v0.1.88 Windows 系统代理模式（TUN 改可选）（2026-12-16）

- Windows 新增系统代理开关（设置页通用区，默认开）：核心启动时把系统代理指向本机代理端口，浏览器等认系统代理的应用走代理，不认系统代理的应用直连；关开关或停核心自动恢复原系统代理设置（含原 PAC 配置与原本不存在的项）。TUN 改为可选，与系统代理独立开关，可单开、双开或都关（都关时核心运行但不接管流量，首页与设置页明确提示）；启动大开关不再强制打开 TUN。系统代理写入后回读校验，失败不假勾并提示；异常退出遗留的系统代理在下次启动自动恢复。
- Windows 托盘「系统代理」勾选改为反映注册表真实状态，点击切换系统代理开关（核心在跑立即应用/恢复，未跑下次启动生效），不再启停核心；TUN 勾选保持。macOS 状态栏行为不变，系统代理残留自愈补强（备份文件存在即恢复）；安卓行为不变（VPN 仍须 TUN）。
- macOS 旧存储迁移修复：覆盖升级后旧数据（MMKV 等）自动合并找回，不再被空目录挡住迁移；迁移逐项隔离失败，失败不丢旧数据。钥匙串读取失败不再阻断登录：坏条目自动删除重建、旧条目迁移找回，实在读不了降级为无已存会话可重新登录。
- 桌面托盘/状态栏菜单点击可靠性修复：菜单项双路分发、托盘初始化失败自动重试，关窗挂后台后可经菜单打开面板恢复窗口。
- 教程补充 Windows 系统代理与 TUN 的区别及独立开关说明，英文文案同步。
- 升版：`pubspec.yaml` `0.1.87+88` → `0.1.88+89`、`appVersion` → `0.1.88`、设置页版本断言同步。

### v0.1.89 macOS TUN 与应用内更新、桌面菜单与核心可靠性（2026-12-16）

- macOS 新增 TUN 模式（设置页与状态栏菜单独立开关，默认关）：虚拟网卡接管全部流量，不认系统代理的应用也走代理；与系统代理可单开、双开或都关（都关时核心运行但不接管流量，首页与设置页明确提示）。TUN 由特权助手以 root 拉起核心，首次开启弹一次管理员授权、之后免弹；系统 DNS 指向隧道并在关 TUN、退出、核心异常时恢复原值。核心二进制与配置经哈希与字段白名单校验后才以 root 运行。
- macOS 系统代理补齐绕过清单：开启时写入本机、私网与本地域名绕过（局域网与 localhost 直连），关闭时按备份恢复原清单；网络切换、睡眠唤醒后自动校验并重写系统代理与 DNS，不留指向失效端口的残留。设置页新增「卸载特权助手」入口。
- macOS 应用内更新：检查更新后按本机架构（Apple 芯片 arm64 / Intel x64）下载 DMG，校验 SHA-256 后自动交换应用并重启新版，失败自动回滚旧版并提示原因；更新前停核心并恢复系统代理/DNS，订阅、设置与登录态保留。更新源未提供 macOS 包时仍打开下载页手动下载。
- Windows 托盘与 macOS 状态栏菜单新增「节点」子菜单：当前节点打勾、显示协议与延迟，可直接选节点与测速（大订阅截断并明示剩余条数）；新增「重启核心」「关闭全部连接」。托盘菜单点击可靠性修复：系统代理/TUN 不再被模式切换状态误拦，菜单重建不换掉正在显示的绑定。
- 桌面核心可靠性：核心意外退出自动重启（最多 3 次、退避递增，手动停止不重启）；代理端口被占用时自动换空闲端口并同步系统代理指向，提示新旧端口。
- macOS 新增「关窗后隐藏 Dock 图标」与「状态栏显示网速」两个可选开关（默认关）。桌面设置页新增「导出数据备份」（含订阅与设置，不含登录令牌与密码）与「打开数据目录」入口。
- 教程同步 macOS/Windows 的 TUN、系统代理绕过、节点菜单、应用内更新、助手卸载与备份导出说明，英文文案同步。安卓行为不变。
- 升版：`pubspec.yaml` `0.1.88+89` → `0.1.89+90`、`appVersion` → `0.1.89`、设置页版本断言同步。

### v0.1.90 Windows 托盘系统代理开关双向同步修复（2026-12-16）

- Windows 托盘与 macOS 状态栏菜单点击可靠性修复：关闭原生托盘自动弹菜单，菜单统一由应用弹出，显示的菜单与点击绑定为同一份，系统代理/TUN 等菜单项点击立即生效。
- 托盘/状态栏「系统代理」勾选同步修复：核心启停后系统代理异步落地期间持续回读真实状态直至与期望一致，首页开关、设置页与托盘菜单勾选双向同步，不再停留在旧状态。
- 升版：`pubspec.yaml` `0.1.89+90` → `0.1.90+91`、`appVersion` → `0.1.90`、设置页版本断言同步。

### v0.1.92 托盘系统代理开关对称主开关语义（2026-12-17）

- Windows 托盘与 macOS 状态栏「系统代理」改为与首页大开关同语义：点击目标按系统真实状态（注册表/networksetup 回读）翻转，不再按偏好翻转。核心关闭时点一次即联动启动核心并应用系统代理；代理运行中点关停核心，系统代理恢复、TUN 随核心停止、首页大开关跟随关闭，系统代理偏好保持不变，下次开启仍自动应用。
- 核心未运行但系统代理残留指向本机端口时，点击「系统代理」清理残留并恢复原设置。
- 托盘/状态栏「TUN 模式」对称联动：核心未运行时点开记录偏好并联动启动核心；核心运行中点关重建配置去除 TUN，核心保持运行。
- 系统代理与 TUN 连续点击串行排队执行，目标在执行时按最新真实状态判定，不丢点击。
- 托盘诊断日志补全点击前核心/偏好/已应用状态、目标与执行后核心状态。
- 教程同步托盘/状态栏系统代理与 TUN 开关语义说明。
- 升版：`pubspec.yaml` `0.1.91+92` → `0.1.92+93`、`appVersion` → `0.1.92`、设置页版本断言同步。

### v0.1.93 节点收藏（2026-12-17）

- 节点收藏：节点长按/右键菜单新增「收藏/取消收藏」，收藏节点行内显示星标；节点页顶部新增「收藏」组（默认展开、按收藏先后排列），收藏节点在原订阅组保留原位。收藏组组头提供测速与自动选择，只测收藏节点、只在收藏内挑延迟最低，后台重测范围随之限定收藏组。
- 首页节点弹窗顶部同样显示收藏组；Windows 托盘与 macOS 状态栏新增独立「收藏」子菜单（选中打勾、延迟显示与节点菜单一致），空收藏时不显示，原「节点」分页菜单保持不变。
- 收藏记录本地持久化：身份键为节点内容键的 SHA-256 哈希，不落凭证明文；刷新订阅、本地改名或改地址后收藏保留，节点暂时消失时记录保留、回来自动恢复。数据备份导出包含收藏记录。
- 教程同步节点收藏说明。
- 升版：`pubspec.yaml` `0.1.92+93` → `0.1.93+94`、`appVersion` → `0.1.93`、设置页版本断言同步。

### v0.1.94 macOS 状态栏菜单点击修复与收藏子菜单常显（2026-12-17）

- macOS 状态栏菜单改为点击图标时由应用手动下拉：弹出前刷新菜单绑定，菜单打开期间状态同步只记录不重建原生菜单，关闭后延迟刷新，菜单项点击与显示绑定保持一致，打开面板、模式、节点、系统代理、TUN 等菜单功能点击稳定生效。Windows 托盘原生右键菜单保持不变。
- Windows 托盘与 macOS 状态栏「收藏」子菜单常显：空收藏时子菜单内显示置灰「暂无收藏节点」，有收藏时直接选择收藏节点。
- 状态栏菜单弹出/关闭记入运行日志，便于定位点击链问题。
- 性能优化：窗口不可见（关窗挂后台、最小化、切后台）时停止大开关呼吸动画与公告滚动，首页流量与时长刷新不重建界面，后台占用接近零；大开关盘面独立重绘边界；Logo 图片限宽解码、图片缓存上限收紧、关窗挂后台清图片缓存，降低内存与 GPU 纹理占用；三端玻璃统一静态模糊面并降低模糊采样，不跑折射 shader，核显设备前台静止不持续渲染、滚动切换流畅，保留半透明、高光与主题色观感。
- 教程同步收藏子菜单说明。
- 升版：`pubspec.yaml` `0.1.93+94` → `0.1.94+95`、`appVersion` → `0.1.94`、设置页版本断言同步。

### v0.1.95 暗色主题白色降强与内存、节点列表性能优化（2026-12-17）

- 暗色十套主题卡片白色强度降低一半以上：玻璃白面三档 .42/.15/.08 → .18/.08/.04，边框白 .45 → .20、弹窗边框 .78 → .30、顶部高光 .14 → .06、分段选中白片 .92 → .85、卡片兜底白 .12 → .06，过渡更自然、不刺眼；亮色十套保持不变，布局与功能不变。
- 内存优化：标签页懒构建（未访问页面不构建、非选中页停动画）、导航栏 Logo 限宽解码、图片缓存上限收紧至 16MiB/100 条、分应用图标限宽解码、玻璃饱和层并入背景模糊复合滤镜（每块玻璃少一层中间纹理）、首页非选中时流量与时长不重建整页。
- 节点列表渲染优化：入场逐项动画只做前 12 行、其余直接显示，展开大量节点不再逐行等待显形；列表缓存区收紧，节点去重键与收藏哈希缓存，展开与滚动更流畅。
- 首页六卡跟随当前选中节点所属订阅：显示该订阅的已用/总量/剩余/到期，切换节点到另一订阅时跟随切换，口径小字标注订阅；无流量信息时显示 —。
- 系统代理残留修复：关闭开关、退出客户端与异常退出后启动自愈均恢复系统代理与 DNS 原样，不残留指向已停核心端口，与其它代理软件共存时不覆盖对方设置。
- 教程同步暗色主题、六卡口径与性能说明。
- 升版：`pubspec.yaml` `0.1.94+95` → `0.1.95+96`、`appVersion` → `0.1.95`、设置页版本断言同步。

### v0.1.96 核心启停串行化与托盘重启客户端（2026-12-17）

- 核心启停串行化：启动、停止、配置重载、看门狗自动重启、托盘联动与退出停核心统一进入同一操作队列并等待状态终态，快速连点开关、系统代理与 TUN 反复切换不再交错执行；重复启动同配置直接视为成功。
- 启动失败自恢复：启动遇核心已在运行（singbox is running）时先按当前配置重载，配置不一致或重载失败则停净后重新启动；TUN 切换重建遇旧核心端口未释放（bind 占用）时等待释放后停净再启，不误判换端口。
- 端口冲突判定收紧：核心非完全停止时不做端口冲突换端口；启动前端口被占多轮复查释放后再决定是否换端口，避免自家核心端口被误判占用、系统代理指向漂移。
- mixed 端口稳定：换端口改为从偏好端口往上确定性扫描空闲端口，不再随机分配；真被外部程序占用时记下原偏好端口，空出后自动换回，端口不长期漂移。
- 订阅启动秒开：成功拉取的订阅节点与流量信息落盘缓存，启动先显示本地缓存、后台并行刷新更新；刷新失败保留缓存节点不清空；单条订阅拉取总闸由 60 秒收紧到 20 秒。
- 出站探测误报修复：真实流量探活改走当前配置的 mixed 端口（端口换过或改过时不再写死旧端口探不通），探测多目标兜底并各重试一次，单目标超时不误报整条路不通。
- 看门狗自动重启带操作代次：手动停止或重新启动后，旧的自动重启任务自动作废，不再把已手动停的核心拉起。
- Windows 托盘与 macOS 状态栏新增「重启客户端」：停止核心、恢复系统代理与 DNS 后拉起新进程，重启前代理在运行时新进程自动恢复运行；「重启核心」保留，两项并列可用。
- 教程同步托盘/状态栏「重启核心」与「重启客户端」的区别及核心启停自恢复说明。
- 升版：`pubspec.yaml` `0.1.95+96` → `0.1.96+97`、`appVersion` → `0.1.96`、设置页版本断言同步。

### v0.1.97 安卓核心启动状态判定修复（2026-12-18）

- 安卓启动状态判定修复：核心启动、停止与配置重载改为先订阅状态再发起操作、只认本次操作之后的新状态事件，不再把操作前的旧停止状态误判为启动结果；核心实际运行且流量正常时不再误报「代理核心启动失败」，真失败仍按原始原因报错。
- 升版：`pubspec.yaml` `0.1.96+97` → `0.1.97+98`、`appVersion` → `0.1.97`、设置页版本断言同步。

### v0.1.98 启动即显示订阅节点与订阅信息（2026-12-18）

- 启动加载订阅修复：打开客户端即加载订阅，先显示本地缓存的节点与订阅信息、后台并行刷新更新，首页与节点列表不再等进入节点页才显示；启动、自动更新与节点页首次进入的并发刷新合并为一轮，不重复拉取。
- 升版：`pubspec.yaml` `0.1.97+98` → `0.1.98+99`、`appVersion` → `0.1.98`、设置页版本断言同步。

### v0.1.99 首页实时速率失焦照常刷新（2026-12-18）

- 实时显示修复：窗口失焦但仍可见时，首页实时速率与连接时长照常实时变动，不再必须选中客户端窗口才更新；大开关呼吸与公告滚动同口径。最小化或挂后台时仍暂停渲染省电，恢复可见立即显示最新值。
- 升版：`pubspec.yaml` `0.1.98+99` → `0.1.99+100`、`appVersion` → `0.1.99`、设置页版本断言同步。

### v0.1.100 关闭系统代理恢复直连（2026-12-18）

- 系统代理恢复修复：关闭系统代理、停止核心或退出客户端时，若原代理设置指向已停止的本机代理端口，不再原样恢复该失效设置，改为恢复直连，避免关闭后无法访问网络；原代理仍在运行时照常恢复。启动自愈同步覆盖失效的本机代理残留。Windows 与 macOS 同口径。
- 升版：`pubspec.yaml` `0.1.99+100` → `0.1.100+101`、`appVersion` → `0.1.100`、设置页版本断言同步。

### v0.1.101 首页六卡跟随导入订阅（2026-12-18）

- 选中节点恢复修复：重启与刷新后保留上次选中节点（按所属订阅与节点标识匹配），导入订阅节点晚到齐也恢复，不再跳回主订阅第一个节点；选中节点已不存在时才回退默认选择。
- 内存优化：卡片改用平面玻璃面（顶栏、底栏与弹窗保持真玻璃），图片缓存上限收紧，降低桌面端尤其是 macOS 视网膜屏的纹理占用；功能与布局不变。
- 首页流量口径修复：多条订阅存在同名节点时，选中节点按所属订阅与节点名共同判定，首页六卡（已用/总量/剩余流量/到期日）跟随当前节点所属订阅显示，导入订阅与主订阅互不串扰；节点列表选中标记同口径。转换订阅无流量统计的显示保持不变。
- 升版：`pubspec.yaml` `0.1.100+101` → `0.1.101+102`、`appVersion` → `0.1.101`、设置页版本断言同步。

### v0.1.102 Android TUN DNS 与节点刷新可靠性（2026-12-22）

- Android TUN DNS 一致性：TUN 入站显式启用 DNS 接管，应用自带解析器发往任意地址的 53 端口查询统一进入核心 DNS，按规则模式的国内直连、境外代理分流解析并建立反向映射；IPv6 公共解析器查询不再先被 IPv6 拒绝规则拦截。Windows 与 macOS TUN 配置保持不变。
- 选中节点一致性：配置生成、DNS 策略与出口档位按所属订阅和节点标识匹配选中节点，多订阅同名节点不再串选；Android 核心启动或重载后自动核对运行时选择与配置选择。
- 分应用代理可靠性：残留的空白名单按关闭处理并排除客户端自身流量，避免核心连接进入 TUN 形成环路。
- 节点刷新反馈：节点页底行刷新期间显示“刷新中…”并防重复点击，完成后提示刷新结果；启动刷新与手动刷新合并为一轮，完成后可再次刷新。
- 诊断包增强：新增 TUN/route/DNS 配置快照、运行时选择核对、实时连接聚合、分应用代理状态与 Android 私人 DNS 档位；连接目标域名、目的 IP、订阅链接、令牌与节点地址不进入诊断包，日志中的链接、IP 与长令牌自动脱敏。
- 升版：`pubspec.yaml` `0.1.101+102` → `0.1.102+103`、`appVersion` → `0.1.102`、设置页版本断言同步。

### v0.1.103 节点测速提速（2026-12-30）

- 批量测速并发由 2 路提高到 8 路 worker 池：测完一个立刻领下一个、结果逐个回填，慢节点不再挡住后面的结果与进度；取消语义不变（在途等回来、不再领新节点、已测结果保留）。直连测速兜底同走 8 路并发。
- 批量不通判定收紧：去掉补拨放宽预算，批量与单点同为第 1 次 5 秒、备用地址 3 秒，批量最多试 2 个测速地址（主地址加一个独立服务商备用），不通节点最坏 8 秒判定并明确标超时；单点测速保留完整 4 地址池，v6 出口探测池不变。
- 去掉开批串行预热：当前节点与其它节点同池并发，当前节点不通时不再先干等才出结果。
- v6 出口探测限 2 路排队，不再与测速本身抢带宽；角标可能晚几秒落，延迟结果与进度不受影响。
- 直连测速兜底单节点超时由 10 秒收紧到 5 秒；组扫测 history 整表读建连／等响应／读体三段超时由各 10 秒收紧到各 3 秒，接口挂起时按读不到处理、全部现拨。
- 升版：`pubspec.yaml` `0.1.102+103` → `0.1.103+104`、`appVersion` → `0.1.103`、设置页版本断言同步。教程测速一节同步新行为。

### v0.1.91 桌面托盘菜单原生弹出与系统代理联动核心（2026-12-17）

- Windows 托盘与 macOS 状态栏菜单改由原生层自动弹出（Windows 右键、macOS 单击），应用不再在弹出前重建菜单；菜单状态仍按内容签名去重同步，显示的菜单与点击绑定为同一份，系统代理/TUN 等菜单项点击稳定生效。
- 托盘/状态栏「系统代理」联动核心：核心未运行时点开先记录偏好再启动核心，首页大开关跟随打开、系统代理随核心启动应用；点关只记录偏好。核心运行中切换仍立即应用/恢复，失败回滚并显示窗口。
- 托盘/状态栏「节点」子菜单改为分页：每页 30 条，第一页直接列出，其余进入「更多节点（第 N 页）」子菜单，全部节点可达；当前节点打勾并显示延迟，所在分页标签带 ✓ 标记，测速入口保留。
- 新增托盘诊断日志：菜单点击与系统代理/TUN 切换结果（目标值、核心状态、成功/失败）记入运行日志页，便于排查桌面菜单操作。
- 教程同步托盘/状态栏系统代理联动核心与节点分页子菜单的说明。
- 升版：`pubspec.yaml` `0.1.90+91` → `0.1.91+92`、`appVersion` → `0.1.91`、设置页版本断言同步。

### v0.1.65 真折射液态玻璃（夜晚主题先行）＋六格框里排布钉死＋主题弹窗样图做法（2026-12-11）

- 背景（用户 2026-12-11 11:34–11:36 安卓雾蓝真机差评 0.1.64）：①“额，没眼看”；②“下面六个框，这都什么”；③“也没有液态玻璃的效果，全是透明度在调整”。用户 12:14 拍板先按原先大布局出样图（Space「客户端样图」）、看过样图后做客户端；同日追加主题选择改样图弹窗做法；14:06 定范围——不用一次做多个主题，只打磨默认夜晚主题，其它主题保持 0.1.64 现状，等用户真机验过夜晚主题再往其它主题铺；14:24 再补硬约束——不要影响现有功能，业务逻辑一字不动，全量测试必须全过。
- 做法（纯视觉与交互版，不改连接、核心、配置生成、订阅解析、测速、DNS 策略；状态文案、节点行、菜单项一字不动；不涉及配置生成，不用跑 sing-box check）：真折射——新增 `RefractiveGlass`＋`assets/shaders/liquid_glass.frag`（圆角 SDF＋边缘带内沿外法线偏移采样＋霜化＋高光＋顶部反光；`BackdropFilter`＋`ImageFilter.shader`，只在 Impeller 下可用，不支持时自动退回 blur 玻璃；main 里 precache，shader 按尺寸／参数缓存；接到全套玻璃件：卡片、顶栏、大开关圆盘、分段、弹窗／菜单 solid 面、底栏／左侧栏；几何一字不动）。范围：折射只打磨夜晚主题（门控 token 同一性判断 `identical(tokens, night.tokens)`，其它主题保持 0.1.64 的 blur 玻璃）。夜晚主题打磨（只动夜晚两个 token）：底色渐变压平 `[#121E31,#182941,#1D3250]`→`[#0C2142,#122646,#172C4B]`（亮度跨度 2.44×→1.6×，底色 `#061B3D` 不动）；次要文字提亮 `#8A9BAE`→`#A6B8C9`（玻璃面最差 3.36:1→5.08:1，六格小字就贴在这层玻璃上）。六格框里钉死：数值区 48（最多 2 行）＋4＋小字区 16＝68（卡高 102 减边框 2、减内边距 32），数值顶距卡顶 17、小字顶距卡顶 69，六格全一样；外框尺寸不动（与派工单偏差：数值仍最多 2 行，实时速率／已用总量／到期日三格天生两行，改单行会丢信息）。主题弹窗改样图做法：每行 36×36 预览色块（渐变显渐变、纯色显纯色），点一行立即切换并持久化、同时关闭弹窗；注册表与持久化键不动。大开关保持 0.1.61 原样只核对不改；落日白字、湖光关态弧仍按样图不改颜色。
- 升版：`pubspec.yaml` `0.1.64+65` → `0.1.65+66`、`lib/brand/remote_config.dart` `appVersion` → `0.1.65`、`test/settings_page_test.dart` 4 处同步改 0.1.65（`app_update_test.dart` 夹具串是自洽的 0.1.63 串，本轮全过，不用动）。教程已同步（首页段六框钉死＋真折射夜晚先行、换主题弹窗选＋预览色块＋点选即关、液态玻璃界面真折射夜晚先行、七套主题点选即关，四处）。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1225/1225 全过，EXIT=0**（日志 `~/workspace/flutter-0165-verify-full3.log`；0.1.64 基线 1205，第二遍 1223，全量初版 5 项失败全是本版改动直接导致：solid 回退漏分支 2 项已修、layout_064 首页 golden 3 项有意改动已重拍；夜晚范围追加后又加 2 项：折射门控范围 1 项＋夜晚玻璃面对比度 1 项）。像素证明：CustomPaint＋setImageSampler 跑同一份生产 shader，玻璃内条纹由红翻蓝（采样点外推 5px 跨过边界），中部不变色；测试环境 widget 只断言回退。夜晚 golden 两张（layout_064／065 首页夜晚）因 token 改动重拍，其余 golden 一字不动（湖光／落日／节点页／blur_proof 哈希未变）；夜晚 golden 肉眼验收：六格等大、间距均匀、数值在上、小字在下对齐。推仓脚本 dry-run 通过（`push-client-103.py`，未推送）。
- 未核实：真机（夜晚主题折射：顶栏下内容滑动时边缘弯折；六个框：实时速率每秒变、数值 1 行变 2 行，框里不动；大开关呼吸与按压；主题弹窗预览色块与点选即关；夜晚渐变够不够平、六格小字读不读得清；其它主题仍是 0.1.64 的模糊玻璃，Windows＋安卓）。落日卡片白字、湖光关态弧仍等用户定夺；底栏选中色（金色改白／深蓝，0.1.63 起）用户尚未表态。

### v0.1.64 0.1.63 真机反馈修复版（布局对回 0.1.61＋logo 关态置灰＋渐变玻璃调柔和）（2026-12-11）

- 背景（用户 2026-12-11 09:22 Windows 真机验 0.1.63）：①保持原先界面布局不要改（首页下面六个框相同尺寸、相同间距、固定尺寸和间距）；②代理开关圆圈内 logo 保持原先的尺寸比例大小，开关没开时整个 logo（人脸＋人脸前信号弧）尺寸比例和原先不变、且是置灰的，开关开启 logo 才变亮；③其它页面也保持增加主题之前的布局不变；④现在的渐变太强烈了，质感变了，不像苹果风格的液态玻璃质感。
- 做法（纯修复版，不改连接、核心、配置生成、订阅解析、测速、DNS 策略等任何业务逻辑；状态文案、节点行、菜单项一字不动）：布局逐页对 0.1.61 恢复——0.1.61 对照值以源码为准（派工单里写的“六个框等高 72”是错的，六格实为 `_statCellHeight`＝102，72 是 `_homeCardHeight` 只用于三张状态卡；`SegmentedButton` 实为 48 不是 40）：六格 102 等高、行内等宽、格间与行间 8，状态卡 72、卡间 16；各页静止态几何与 0.1.61 一致，只发现一处真实偏差——分段控件：`LiquidGlassSegmented` 内层高 40，总高实测是 48（`Container` 会把 `BoxDecoration` 的边框每边 1 也算进尺寸，总高＝内层 40＋内边距 6＋边框 2＝48，0.1.63 起就已经是 48；曾一度改成内层 42，裸测实测 50，已改回 40），4 处调用点的冗余 `SizedBox(height: 48)` 外壳全部撤掉；弹窗水平边距 24 恢复 40（vertical 24、maxWidth 480 保留）。大开关 logo 恢复 0.1.61 的尺寸比例与关态置灰（`PowerButtonIcon.size = 48`、`logoScale = 1.2`、呼吸圈 inset 15/26 不动）：关态整个 logo（脸＋三道弧）尺寸与开态完全一致，只做去色＋`Opacity(0.45)`，开态才亮彩——0.1.63 把去色改成主题 muted 色是错的，已改回。渐变与玻璃调柔和：七套主题底色按 HSL 降饱和、降对比（饱和 ×0.55、亮度向 base 亮度压缩 ×0.55），夜晚 #121E31/#182941/#1D3250、湖光 #A8CCE6/#8BB0CC/#7395B9、落日 #3F3652/#8B5062/#9E693E、深夜 #0B0F18/#142237/#111926；玻璃白面 `[.62, .22, .12]` → `[0.42, 0.15, 0.08]`、白边 .65→.45、顶部高光 .22→.14；弹窗 solid `[.94, .90]` 不动；blur 22＋saturate 1.85 不动。落日卡片白字偏弱、湖光关态弧偏淡仍按样图不改颜色，等用户真机定夺。
- 升版：`pubspec.yaml` `0.1.63+64` → `0.1.64+65`、`lib/brand/remote_config.dart` `appVersion` → `0.1.64`、`test/settings_page_test.dart` 4 处同步改 0.1.64（`app_update_test.dart` 夹具串是自洽的 0.1.63 串，本轮全过，不用动）。教程已同步（大开关关态置灰、渐变与玻璃调柔和两处）。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1205/1205 全过，EXIT=0**（日志 `~/workspace/flutter-0164-verify-full2.log`）。新增 `test/layout_064_test.dart`（13 个用例：首页六格等高 102、行内等宽、格间 8、行间 8；状态卡 72、卡间 16；大开关顶 96；模式分段高 48；节点页搜索框顶 72、栏底 136、底行滚动后位置不动；订阅页添加卡顶 72、输入框顶 84、底部说明底边 828；设置页首行顶 72、分段 48；分应用页分段 48；登录页首行顶 72；golden 四张：首页夜晚／湖光／落日、节点页白天）。Golden 肉眼验收：首页三张六格等大、间距均匀、渐变柔和不艳；logo 关态／开态各两张（夜晚＋白天）——关态认得出是 logo、只是灰的，开态金色亮、关态与开态同尺寸同位置；blur 实拍 golden 栏下条纹糊成色块、栏外是原色，像素采样测试过。推仓脚本 dry-run 通过（`push-client-102.py`，未推送）。
- 未核实：真机（六个框固定尺寸间距、其它页布局与主题之前一致、logo 关态灰／开态亮、渐变与玻璃像苹果液态玻璃，Windows＋安卓；落日卡片白字、湖光关态弧仍等用户定夺）。

### v0.1.63 0.1.62 真机差评修复版（logo 恢复＋布局恢复＋七套主题）（2026-12-11）

- 背景（用户 2026-12-10 23:41–23:51 真机差评 0.1.62）：①大开关 logo 没了；②布局乱了、每个页面都是；③样图七套主题没做出来。用户原则（有约束力）：保持原来的布局不变，只改主题 UI 设计与交互；要的是最终效果——苹果风格液态玻璃的效果与交互，交互目前可以，但布局变了且乱了、玻璃效果还没出来。
- 做法（纯修复版，不改连接、核心、配置生成、订阅解析、测速、DNS 策略等任何业务逻辑；状态文案、节点行、菜单项一字不动）：大开关恢复 PNG 真实 Logo（底图＋三道弧分层，srcIn 按主题着色；开态弧跟呼吸走逐圈亮起，关态弧压 0.25、底图不去色），线稿标记已撤；底图重派生为只留脸＋月桂（透明底）——原蓝盘版会把脸抹平成实心盘（派生脚本见 `031-invest/derive-logo-face-only-063.py`）。窄屏底栏恢复标准 `BottomNavigationBar`（悬浮玻璃胶囊已撤）。各页顶栏改走 pinned 玻璃 SliverAppBar（0.1.62 的 `extendBodyBehindAppBar`＋顶部内边距已撤，AppBar 高 double-count、首卡顶 152、空隙 72dp 的根因）；节点页／订阅管理页／分应用代理页做 Sliver 重构（搜索框／添加卡／分段进栏底，栏底高度固定 136 或运行时测量）。七套液态玻璃主题进注册表（共 30 套）：湖光·渐变、落日·渐变、深夜·渐变、纯色·云白、纯色·雾蓝、纯色·深蓝、纯色·石墨，底色与 Logo 颜色与样图一致；深色档改共用白面 `.62/.22/.12`（0.1.62 深色档用 `.20/.07/.04`，玻璃在深色底上看不见）；玻璃 bar/solid 默认 child 改 `SizedBox.expand`（0 尺寸陷阱：无 child 的玻璃面塌成 0 尺寸、整块玻璃不可见）。设置页 → 主题 → 弹窗选，点一行立即切换、重启后还保持。
- 升版：`pubspec.yaml` `0.1.62+63` → `0.1.63+64`、`lib/brand/remote_config.dart` `appVersion` → `0.1.63`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.63。教程已同步（大开关 Logo、底栏、七套主题三段）。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 **1192/1192 全过，EXIT=0**（日志 `/tmp/flutter-full-0163-clean.log`）。模糊实拍：探针 H6 像素采样证实栏底玻璃盖得到搜索行区；关态 logo golden 4 张肉眼验收认得出哲人侧脸＋月桂＋三道弧；落日白字／湖光冰白弧 golden 肉眼验收可读（落日卡片内白字偏弱，见 `031-invest/063-changes.md`）。推仓脚本 dry-run 通过（`push-client-101.py`，未推送）。
- 未核实：真机（玻璃顶栏折射、弹窗／菜单糊底、大开关呼吸与按压、分段／底栏滑动、七套主题切换、logo 造型、首页顶部无空占位、底栏不盖流量卡，Windows＋安卓）。

### v0.1.62 苹果液态玻璃 UI 与交互（2026-12-10）

- 背景（用户 2026-12-10 20:03 发 X 帖子问，20:54 拍板）：按样图「液态玻璃 UI 样图」里置顶栏的效果落真代码——常驻玻璃＋吸顶，内容从玻璃下经过时被糊成柔和色块；不用管以前的玻璃效果，怎么做由助手定、要最终效果。样图即规格，参数全部取自样图实测值（见 `031-invest/062-changes.md`）。
- 做法（纯视觉与交互版，不改连接、核心、配置生成、订阅解析、测速、DNS 策略等任何业务逻辑；状态文案、节点行、菜单项一字不动）：新增 `lib/widgets/liquid_glass.dart`（玻璃面／分段控件／玻璃菜单／玻璃顶栏／悬浮底栏）；通用玻璃面白面渐变 `.62/.22/.12`（深色 `.20/.07/.04`）＋blur 22＋saturate 1.85，弹窗／菜单／弹层面白面 `.94/.90` 不透下限＋blur 48＋saturate 1.90，Flutter 用 BackdropFilter＋颜色矩阵对等实现；主弹簧 `cubic-bezier(.34,1.56,.64,1)`、0.5s；所有玻璃浮层（菜单、弹窗）走顶层路由（`showAppDialog`／`showLiquidGlassMenu`），绝不嵌进另一个带模糊或裁剪的祖先里（面板那边已证实嵌套会隔断模糊采样）。大开关改成玻璃盘＋线稿标记（样图 `.orb` 的 SVG 原样：三道信号弧＋圆点＋两笔哲人侧脸，浅色深蓝弧＋深金脸、深色冰白弧＋香槟金脸，已连接时两色都变金色），盘周围常驻两圈呼吸光圈（待机 2.8s／已连接 2.4s 金色／连接中 1s 脉冲，待机也在转），按下整盘缩到 .94（.6s 主弹簧）；PNG Logo 图层（`logo_no_arcs`／`logo_arc_*`）不再被按钮使用（资产文件留磁盘、app 图标等处用的 logo.png 不动）。顶栏全部改成常驻玻璃条（Scaffold 开 `extendBodyBehindAppBar`，各页滚动容器顶部留出栏高＋16）；窄屏底栏改成悬浮玻璃胶囊（选中态白片 .6s 主弹簧滑动），宽屏左侧栏背景换成玻璃条面；四处 `SegmentedButton` 改成液态玻璃分段控件（白片 thumb .55s 主弹簧滑动）；节点长按／右键菜单与订阅页编辑菜单改走玻璃菜单（`showMenu`／`PopupMenuButton` 的菜单面是实色 Material，做不了背景模糊）；两处裸 `showDialog`（设置页局域网编辑与帮助弹窗）改走 `showAppDialog`；`GlassCard` 整面改走新液态玻璃参数（旧的 token 填充与 2px 描边已撤，圆角仍走主题覆盖值）。底色沿用现有白天／夜晚主题，不新增七套壁纸切换器；模糊只用在栏／卡片／弹窗／菜单上，不全屏铺；动效只在交互时触发（呼吸光圈只跑缩放与透明度）。
- 升版：`pubspec.yaml` `0.1.61+62` → `0.1.62+63`、`lib/brand/remote_config.dart` `appVersion` → `0.1.62`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.62（引入版本标注不动）。教程已同步（大开关、节点菜单、弹窗三段）。
- 测试：`flutter analyze lib test` 0 问题；`flutter test --no-pub` 全量 1170/1170 全过，EXIT=0（0.1.61 基线 1171＋新增液态玻璃 13 项－去掉 PNG 图层旧文件 14 项；日志 `~/workspace/flutter-0162-full2.log`）。线稿标记 golden 3 张已人工肉眼验收（弧线从圆点向左上张开、侧脸两笔在右上、圆点在 (50,76) 下方，与样图 SVG 一致）。
- 未核实：真机（玻璃顶栏折射效果、弹窗／菜单打开时底下内容糊成认不出来的色块、大开关呼吸光圈与按压缩放、分段滑块与底栏白片滑动、Windows＋安卓；低端机流畅度）。

### v0.1.57 新增订阅后自动重建一次（2026-12-08）

- 背景（用户 2026-12-08 14:46 报）：新增一条订阅链接后，要手动把代理开关关了再开一次，新订阅组的节点才能测试。原因：刷新/新增订阅只更新列表，核心运行配置不变，只有拨开关才按最新订阅重建（`rebuildConfigWithCurrentSettings` 只在首页开关与设置页改动时调）。
- 做法：手动新增订阅成功、刷新完成（新节点已进 nodesProvider）后，核心在跑时自动重建重载一次（短暂断开 1-2 秒，用户已知并接受），新节点立刻进运行配置；核心没跑时什么都不做，下次拨开关建配置时自然带上新节点。重建失败不破坏新增流程（节点已在列表里），只提示“已添加订阅，但重建配置失败，拨一次开关再试”。只覆盖“新增订阅”这条显式操作路，不碰后台自动刷新。`rebuildConfigWithCurrentSettings` 入参由 `WidgetRef` 放宽为 `Ref`（只用 `ref.read`），其余调用点不变；配置生成内容一字不动。
- 升版：`pubspec.yaml` `0.1.56+57` → `0.1.57+58`、`lib/brand/remote_config.dart` `appVersion` → `0.1.57`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.57（引入版本标注不动）。
- 验证（见 `031-invest/057-changes.md`）：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1098/1098 全过，EXIT=0**（0.1.56 基线 1095＋新增 3 项：核心在跑重建一次／核心没跑不重建／重建失败不破坏新增流程）。推仓脚本 dry-run 通过（`push-client-094.py`，未推送）。
- 未核实：真机（新增订阅后不用拨开关、新组节点直接能测；核心没跑时新增订阅照常；Windows＋安卓）。

### v0.1.56 带 #名字 的 vmess:// 链接也能解析（2026-12-08）

- 背景（用户 2026-12-08 09:21 报）：面板订阅转换生成的订阅链接导入客户端后 0 个节点，客户端报“解析失败 34 个节点（已跳过，其余节点正常）”。真数据核实：那条订阅 74 个节点＝Trojan 40＋VMess 34，34 个失败就是全部 34 个 VMess，40 个 Trojan 是好的；原机场订阅直接导入时 VMess 节点能正常解析使用。根因：面板在 VMess 链接的 base64 后面拼了 `#名字`（VMess 的名字本来在 base64 的 JSON 的 ps 字段里，链接本身没有 #），客户端 `_nodeFromVmessLink` 把 `vmess://` 后面整串拿去 base64 解码，`#` 不是 base64 字符，解码抛错 → 节点失败。真数据验证：34 条带 # 的 VMess 解码成功 0/34，去掉 # 后 34/34 成功且字段齐全。
- 做法：只改 `_nodeFromVmessLink` 一个函数（`lib/services/subscription_parser.dart`）：base64 解码之前，先去掉第一个 `#` 及后面的部分（切法与 `_nodeFromSsLink` 相同），名字仍从 JSON 的 ps 取。其他解析器一律不动；配置生成逻辑、UI、其他行为一律不动。面板侧的根因修法（生成时 VMess 不再拼 #）放面板 1.4.88，本版是客户端侧容错：以后别家机场的 `vmess://base64#名字` 链接也能认。
- 升版：`pubspec.yaml` `0.1.55+56` → `0.1.56+57`、`lib/brand/remote_config.dart` `appVersion` → `0.1.56`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.56（引入版本标注不动）。
- 验证（见 `031-invest/056-changes.md`）：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1095/1095 全过，EXIT=0**（0.1.55 基线 1090＋新增 5 项：带 # 的 vmess 能解析且与不带 # 的同一条完全一致、不带 # 的解析结果全部字段不变、空 # 能解析、畸形 vmess 仍失败、带 # 的 vmess 与 trojan 混排全解析 0 失败）。推仓脚本 dry-run 通过（`push-client-093.py`，未推送）。
- 未核实：真机（重导一条含 VMess 的第三方订阅，VMess 节点出现且能测速；原有订阅照常；Windows＋安卓）。

### v0.1.55 节点弹窗“出口探测”改名“IPv6 出口”（2026-12-07）

- 背景（用户 2026-12-07 07:49 报）：0.1.54 真机上测速全通，但 9929 的节点弹窗仍显示“出口✗”。那行只测 IPv6 出口（`node.ipv6Egress`），不是节点通不通；没 v6 的节点（9929）延迟有数、出口✗ 是正常的，但文案读起来像节点坏了。用户定文案改成“IPv6 出口：有/无”。
- 做法：只改弹窗文案三处字符串（`lib/widgets/node_info_dialog.dart`）：行名“出口探测”→“IPv6 出口”；值“出口✓”→“有”、“出口✗”→“无”；“未测”不动。弹窗里 9929 显示“IPv6 出口：无”，-v6 节点显示“IPv6 出口：有”，与同一弹窗里的“IPv6 入站：有/无”对仗。
- 没动的东西：节点列表保持不变（`nodes_page.dart` 的出口徽标 `出口✓`/`出口✗` 一个字不动，用户明确说了列表不动）；测速／延迟功能一个字不动（`singbox_config.dart`、`clash_api_client.dart`、`direct_latency_probe.dart`、`nodes_notifier.dart` 的测速/探测逻辑、`node_ipv6_egress.dart`、`egress_check.dart`、DNS/配置代码一律没碰）；不改面板、不改订阅格式。TUTORIAL.md 里弹窗字段那一处“出口探测”同步改“IPv6 出口”，列表徽标与探测机制的写法不动。
- 升版：`pubspec.yaml` `0.1.54+55` → `0.1.55+56`、`lib/brand/remote_config.dart` `appVersion` → `0.1.55`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.55（引入版本标注不动）。测试：`egress_detail_048_test.dart` 弹窗断言按新文案改（行名“IPv6 出口”＋值“有”；该用例节点不是 v6 节点，入站行是“无”，“有”只出现一次）。
- 验证（见 `031-invest/055-changes.md`）：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1090/1090 全过，EXIT=0**（0.1.54 基线 1090，本版 0 新增，只改 1 处断言）。推仓脚本 dry-run 通过（`push-client-092.py`，未推送）。
- 未核实：真机（弹窗里 9929 显示“IPv6 出口：无”，-v6 节点显示“IPv6 出口：有”，列表徽标不变，测速照常；Windows＋安卓）。

### v0.1.54 跟随节点做到底：每个节点测自己的通道（2026-12-07）

- 背景（用户 2026-12-07 06:03 批“那就应该修这个啊”）：选 9929（一键测速）时测试机 -v6 节点测不通（连接失败＝核心 `/delay` 回 503），美国01 的 -v6“能测”但数字是假的。根因：-v6 链接的服务器是域名（面板 `backendInboundV6Link`：host 用域名＋AAAA 路线，不用字面量 IPv6），核心解析出站服务器域名时走全局 `dns.strategy`，而全局策略只跟选中节点走（选 9929 → `prefer_ipv4`，探测模式下是 `ipv4_only`，AAAA 空答）——-v6 拨号被解析到 A 记录。`hy2test` 的 A 记录是错的（`154.37.217.13`，死地址）→ 测试机 v6 测不通；`hy2ceshi` 的 A 记录是对的（`23.129.180.189`）→ 美国01 的 v6 测的是 v4，数字是假的。测速结果还跟代理开关耦合：开关关着是直连探测（手机自己解析、不走核心），-v6 能测；开关开着走核心 `/delay`，解析跟选中节点走，-v6 才被解析到错的 A 记录上。单点、批量、urltest 组扫测都走节点的出站拨号，修出站的解析就三处全修。不做分开的测 v4／测 v6 按钮（用户定“能把兼容做好最好，不用多个按钮”）。纠正（2026-12-07 06:31，主代理再核面板代码＋面板实见收回）：v4 链接（-A）的服务器一律是节点 IP（面板 `backendInboundLink` 用 `node.Address`；HY2 的 -A 链接里域名只作 SNI、不解析），根本没有域名型的 v4 出站——之前说的“v4 HY2 坏了、A 记录为 v4 链接而改、要做 dns-v4 对称修法”全是错的。v4 HY2 没坏、不靠 A 记录；错的 A 记录只坏两件事：-v6 链接在 v4 策略下的解析，和弹窗里显示的 IPv4。0.1.54 只做 -v6 这边。
- 做法：只给 -v6 域名出站挂对象式 `domain_resolver` `{server: dns-direct, strategy: ipv6_only}`（要么拨 v6、要么诚实失败，绝不回落到 A），彻底跟全局 `dns.strategy` 脱钩；v4 出站不挂（服务器一律是节点 IP，不走 DNS），字面量 IP 的出站也不挂；TLS 的 SNI 仍是域名本身，证书校验不受影响。复用一直都在的直连 DoH（223.5.5.5），只给这次解析强制族策略。全局 `dns.strategy` 逻辑、探测模式重建、v6 出口探测、urltest 组、批量池子一律不动；不改面板、不改订阅格式。
- 关键偏离（必须写清）：任务原定的“新增 DNS 服务器 `dns-v6`，strategy 写在服务器上”走不通——sing-box 1.14.4 的 DNS 服务器根本没有 `strategy` 字段（schema 十四个 `DNSServer` 变体全无；真机 `sing-box check` 亲测 `dns.servers[1].strategy: json: unknown field "strategy"`，rc=1）。对象式 `domain_resolver` 的 `strategy` 才是 1.14.4 认的出站级解析策略；字符串式只挂 tag、不改策略，治不了本案。所以本版没加新 DNS 服务器，还是直连＋代理两台，只在出站上挂对象式解析器。效果与原定做法完全一致。
- 验证（见 `031-invest/054-changes.md`）：`flutter analyze lib test` **No issues found**（16.0s）。`flutter test --no-pub` 两文件（singbox_config＋config_validator）**93/93 全过，EXIT=0**（新增 7 项：-v6 HY2/VLESS 域名出站挂 ipv6_only、v4 域名出站不挂、字面量 IP 两族不挂、全局策略不动、schema 全量校验 1 项）。全量 **1090/1090 全过，EXIT=0**（0.1.53 基线 1083＋新增 7 项）。真 sing-box 1.14.4 `check`：本地与测试机（166.0.17.193）各 3 份导出配置全过（rc=0）；反向对照：route 规则改 bogus 必 FATAL（rc=1）、DNS 服务器加 strategy 必 FATAL（rc=1），证明 check 不是走过场。行为验证（测试机真跑核心＋`/delay`＋debug 日志，`031-invest/live-054.sh`）：**通过**——挂解析器的 -v6 出站只回 AAAA（`2602:f988:211:4ad::766`），对照出站只回错的 A（`154.37.217.13`）；-v6 出站的拨号真的到了测试机（对端亮出测试机真 HY2 证书，SNI 脱敏才校验失败），v6 拒绝规则没拦住出站拨号，组扫测也走成员出站的解析器。导出配置 `031-invest/cfg/builder-054-*.json`（3 份，TUN 开）；与 047 trio 逐键 diff 只差 -v6 出站的 `domain_resolver` 一处。
- 升版：`pubspec.yaml` `0.1.53+54` → `0.1.54+55`、`lib/brand/remote_config.dart` `appVersion` → `0.1.54`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.54（引入版本标注不动）。TUTORIAL.md 测速一节按新行为改（每个节点按自己的族测；开关开着测和关着测，同一批节点通／不通的结论应该一致）。
- 未核实：真机（选 9929 → 一键测速 → 测试机 -v6 节点出真 v6 延迟；单点一个 -v6 节点（选着 9929）能测；美国01 -v6 现在走真 v6；v4 节点不受影响；开关开／关，-v6 通／不通的结论一致；v4 HY2 不管 A 记录改没改都应能测出（因为它拨的是节点 IP）；A 记录修正另用 dig 核实（应为 166.0.17.193），它修的是弹窗 IPv4 显示、不是 v4 HY2；Windows＋安卓）。

### v0.1.53 批量测速复用核心 urltest 组扫测（方案 A）（2026-12-06）

- 背景（用户 2026-12-06 20:34 定“彻底审查一遍，现在感觉你进入死循环了”）：0.1.52 真机上批量测速仍慢、容易测不通；用户验收线是“开着代理开关测速，要达到关着开关时的速度与效果”。彻底审查定论（见 `031-invest/speedtest-review-20261206.md`）：池子预算（第 1 次 5 秒、后面 3 秒）比真实冷拨号分布的尾巴还短——核心 urltest 组用 15 秒预算量美国01-reality-443-A 是 5403ms、判 available，池子 5 秒就判“超时不可达”，慢节点被当死节点；0.1.50／51／52 修的都是信使（文案、就绪门、槽位），没碰“每次批量对 12 个节点现做冷拨测”这件事。
- 方案 A：批量开始先读一次 `GET /proxies`，拿组扫测的逐节点 history；新鲜（年龄 ≤5 分钟，即一个组间隔）直接复用（延迟＋测量时间一起进 state，不再拨测），缺失或过期的节点才走现有池子补拨（放宽预算第 1 次 10 秒、后面 5 秒，并发仍是 2 路）；自动选择仍只用新鲜数。history 读在门控之前——重建重启核心会清空内存里的 history，先读再重建。history 缺失或全过期时退化为全部补拨（即今天的行为，不更差）。全新鲜时一个拨测都不发，预热也不做——批量就是一次整表读的事。不加新的后台任务或轮询（复用本来就在跑的组扫测）。
- 口径变化（诚实写明）：组扫测量的是 http（无到目标 TLS），比池子的 https 系统性低约一个 RTT；复用的数最老 5 分钟，横幅写“其中 X 个为核心后台组扫测结果（最老 x 分钟前测的）”，节点行长按 tooltip 也写明；复用的成绩不落盘。过期的一律补拨，不拿旧数充新数。
- 顺带修：v4 结果齐了先清转圈（`testingSpeed` 在 finally 里先清，不再等后台 v6 探测尾巴，角标随后落；释放与恢复仍等探测跑完，0.1.52 安全取舍不变）；回落直连测时横幅写明原因（“核心未启动，本次为直连测量”，不再只写“直连延迟”）；加“全部重测”入口（长按一键测速现拨全部节点，组头“测速”长按只重测该组，慢但是最新）。
- 审查备选 B（补拨提并发）不采纳：0.1.2 根因 B 定过 4 路并发下冷拨号互相抢带宽、一次丢包就越线，“并发不超过 2 路”有测试锁定；第一轮全量 2 项失败就是补拨 4 路并发顶掉的，改回 2 路后全过。
- 升版：`pubspec.yaml` `0.1.52+53` → `0.1.53+54`、`lib/brand/remote_config.dart` `appVersion` → `0.1.53`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.53（引入版本标注不动）。TUTORIAL.md 测速一节按新行为改（复用组扫测、口径 http、全部重测入口、回落横幅、复用成绩不落盘）。
- 测试：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1083/1083 全过，EXIT=0**（0.1.52 基线 1074＋新增 9 项：getProxiesHistory 2 项、复用组扫测 7 项；另有 delayTimeouts 旧断言 1 处按补拨预算改写）。推仓脚本 dry-run 通过（`push-client-090.py`，未推送）。
- 未核实：真机（前置实测是关键——组扫测到底每几分钟刷新一次，直接决定 5 分钟新鲜窗对不对；一键测速 3 秒出齐、重复 3 次稳定、切 9929／美国01／测试机、v6 角标、转圈消失、关开关对照、HY2 除外；Windows＋安卓）。横幅与 tooltip 的文案只在代码层面对过，横幅文本本身没有 widget 测试覆盖。

### v0.1.52 批量测速慢、容易超时不可达：v6 探测移出并发槽＋池子第 1 次放宽到 5 秒（2026-12-06）

- 背景（用户 2026-12-06 18:47、18:49 两次报）：0.1.51 真机上批量测速能测了（全灭已修好），但测得慢、容易测不通，失败写“超时不可达”，不只选 9929 时这样，其他节点也一样；单点测试比较容易通。根因：① `_testOneNode` 里 v4 测通后，`_probeIPv6Egress` 在同一个并发槽里 await（并发数 2），没 v6 的节点 v6 探测要烧满 4–5 个地址×3 秒才放行，整批被拖慢；② 批量里每个节点的第一次拨号都是冷的（DNS＋握手现做），池子每次尝试 3 秒对冷拨号偏紧，3–5 秒的拨号直接超时。
- v6 探测移出测速并发槽：`_testOneNode` 在 v4 结果推给界面后即返回，v6 探测放后台跑（`_scheduleV6Probe`／`_pendingV6Probes`，跑完把角标写回 state，异常 catch＋记日志）；批尾 finally 在释放会话／恢复配置之前等后台探测跑完（`_waitForPendingV6Probes`，一键／组／单节点三处）——探测要趁探测模式配置还活着时拨 v6，恢复重建与 Windows 测量核心释放都会掐断它。v4 延迟立刻显示、测通的节点 v6 结果仍落盘／入 state、单点仍触发 v6 探测、取消仍保留已测结果、自动选择仍按 v4 结果挑。
- 池子按次超时：`proxyDelayPool` 第 1 次 5 秒（`firstTimeout`）、后面几次保持 3 秒；短路行为与 allFailed 语义不动；warmup／gate 的 10 秒超时不动。
- 升版：`pubspec.yaml` `0.1.51+52` → `0.1.52+53`、`lib/brand/remote_config.dart` `appVersion` → `0.1.52`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.52（引入版本标注不动）。TUTORIAL.md“单地址超时 3 秒”两处按新口径改。
- 测试：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1074/1074 全过，EXIT=0**（0.1.51 基线 1069＋新增 5 项：按次超时 3 项、批量不等 v6 探测 2 项；另有 delayTimeouts 旧断言 1 处按新口径改写）。推仓脚本 dry-run 通过（`push-client-089.py`，未推送）。
- 未核实：真机（批量出结果的速度、v6 角标与 0.1.51 一致、Windows＋安卓；批尾等后台探测的尾巴真机上多长）。

### v0.1.51 测速仍全灭：重建后用真实延迟拨测当就绪门＋自检跟界面选中节点（2026-12-06）

- 背景（用户 2026-12-06 16:28、16:32 两次报）：0.1.50 真机上开着开关测速仍 12 个全报“核心没有响应”，单节点测速也不行；选 9929 做首页出口检测时显示的是另外的 v6 地址。根因：① 0.1.50 的 `/version` 轮询不够——重启是异步的，旧进程还在占着 9090 应答时等待就返回“就绪”，批量延迟调用撞上新旧交接全被拒；② 自检走 Proxy 选择器当前实际选中的出站，选择器当前值可能与界面选中脱节（16:32 诊断包：界面选 9929-reality，选择器停在美国01-hy2-443-v6-A）。3 秒备用池不是问题（换 v6 节点后 v6/reality/SS 都用它测得出来），没动。
- 重建后用真实延迟拨测当就绪门：`rebuildConfigForProbe` 里 `/version` 轮询改成两段就绪门（`_waitForDelayApi`，默认 15 秒预算）：先等接口掉线（旧进程走了，3 秒封顶）再等它回来，回来后对 Proxy 选择器发一次真实延迟拨测（10 秒预算，与启动探活同款），拿到延迟值算就绪，拿到超时／未找到／失败这类非连接性失败也算就绪（证明服务器确实在服务延迟请求、只是该出站拨不通）；15 秒打不开就返回 apiNotBack，调用方立刻恢复正常配置、整批不跑 delay 调用，原因只写一句“核心重建后延迟接口无响应，请稍后重试”，不再出现 12 个“核心没有响应”。
- 失败原因写实：`proxyDelayDetailed` 以前把所有异常都吞成 apiUnreachable，现在按异常种类分：连接被拒／重置是 apiUnreachable（“核心没有响应”）；Dart 侧超时是 apiTimeout（“核心响应超时”）；其他异常是 apiError（“核心接口异常”）；池子遇上 apiTimeout／apiError 也立即短路、不重试别的地址（接口本身有问题、换地址没用）。诊断包里多一行“测速失败：…”（设置页里测速失败时才印），下次再出问题一眼能分清是接口死了还是拨号超时。用户界面的超时／未找到／失败文案不动。
- 出口自检按界面选中节点测：首页点“当前出口”检测前，先把选择器运行时选中同步回界面选中的节点（`selectProxy('Proxy', tag)`，对不齐也不阻塞检测、不改用户的有效路由）；自检结果就是界面选中节点的出口，选中节点没 v6 出口时 v6 显示“无”。自动选择开着时也一样——后台重测是调 `selectNode` 更新选中，选中本身就是要对齐的目标。
- 升版：`pubspec.yaml` `0.1.50+51` → `0.1.51+52`、`lib/brand/remote_config.dart` `appVersion` → `0.1.51`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.51（引入版本标注不动）。TUTORIAL.md 常见错法里“核心没有响应”一段按 0.1.51 更新。
- 测试：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1069/1069 全过，EXIT=0**（0.1.50 基线 1057＋新增 12 项：失败分类 4 项、就绪门 3 项＋rebuild 改写 2 项、egress 对齐 4 项、诊断包测速失败行 1 项）。推仓脚本 dry-run 通过（`push-client-088.py`，未推送）。
- 未核实：真机（选 9929 测速不再全灭、门打不开时只报一句明确原因、首页出口检测显示选中节点的出口、诊断包里测速失败原因、Windows＋安卓）。

### v0.1.50 测速“核心没有响应”＋探测模式配置滞留（2026-12-06）

- 背景（用户 2026-12-06 14:31 报，诊断包 14:37 定位）：安卓 0.1.49 开着开关测速，12 个节点全报“核心没有响应”，油管也打不开，重启也一样。根因是两处连在一起：① 选中节点 9929 被标无 v6，测速批开始前 `_probeV6AllowedForBatch` 请核心临时重建成探测模式（`serviceReload`＝重启），`applyNodes` 不等 Clash API（127.0.0.1:9090）回来就开测，warmup＋delay 全撞上接口未起；② 批尾恢复 `_rebuildIfSelectedEgressChanged` 放在 try/finally 之后，批内一抛异常就跳过，live 配置滞留探测模式（`prefer_ipv4`、无 v6 拒绝规则），Chrome 拿油管 AAAA 走 v6/QUIC，9929 没 v6 出口 → 油管打不开。附带：`SpeedTestCore.ensureApi` 只看启动探活的旧标志就发 live API，接口启动后挂了也照发死的客户端。
- 重建后等接口回来再测：`CoreService.rebuildConfigForProbe` 改返回 `ProbeRebuildResult`（notNeeded／ready／apiNotBack）；serviceReload 后轮询 `GET /version`（200ms 一拍、默认 10 秒，与启动探活同口径，`controlApiWaitTimeout` 可注入短预算），通了才返回 ready；10 秒没回来返回 apiNotBack，调用方立刻恢复正常配置、整批不跑 delay 调用，原因只写一句“核心重建后控制接口无响应”，不再出现 12 个“核心没有响应”。核心停着时只写盘、没重启，不等接口直接 ready（Windows 测量核心路径下核心本身就是停着的，等 9090 只会白等再误判）。
- 批尾恢复放 finally 里并校验：一键／组／单节点三条测速路，恢复（新 `_restoreProbeConfig`）都进 finally，批抛异常也恢复；恢复后校验上次 apply 记下的选中节点出口 v6 状态与落盘新鲜结论一致（不一致＝还滞留在探测模式），失败留一条可查的原因（`speedTestError`，批本身已有失败原因时不覆盖），不静默滞留。
- 发 live API 前先活检：`SpeedTestCore.ensureApi` 的 useLiveApi 分支先对 `http://127.0.0.1:9090/version` 做一次短超时（约 2 秒）活检（新 `ClashApiClient.ping()`，`liveApiProbe` 可注入）；不通就按 fail 回“核心已启动但控制接口无响应，请重启应用或重新打开代理开关后重试”，不发死的客户端、不回落直连探测（调用方只在“核心未启动”时才回落）。
- 附带修（活检引入的真竞态）：活检把拿 API 的时间从一轮微任务拉长成一次 HTTP 往返，原来靠“第一路先把 testingSpeed 置上”的三路互斥被打穿——互斥测试 3 项红（第二路趁虚而入、两路同时测速）。三路入口现在同步先占住标志（`testingSpeed`／`testingGroupKey`／`testingSingleNodeKey`），拿 API 抛错时复位再重抛；拿不到 API 的失败出口也都复位，不留“测速中”卡死。探测池、出口优先四档、0.1.48 弹窗、0.1.49 按组自动选择与取消一律没动，没加新的常驻后台任务或轮询。
- 升版：`pubspec.yaml` `0.1.49+50` → `0.1.50+51`、`lib/brand/remote_config.dart` `appVersion` → `0.1.50`、`test/settings_page_test.dart` 4 处与 `test/app_update_test.dart` 夹具串 16 处同步改 0.1.50（引入版本标注不动）。TUTORIAL.md 常见错法加一句“核心没有响应”已修的说明。
- 测试：`flutter analyze lib test` **No issues found**。`flutter test --no-pub` 全量 **1057/1057 全过，EXIT=0**（0.1.49 基线 1048＋新增 9 项：ping 2 项、rebuild 枚举＋apiNotBack 2 项、ensureApi 活检 1 项、speed_test 新组 4 项）。推仓脚本 dry-run 通过（`push-client-087.py`，未推送）。
- 未核实：真机（选 9929 测速不再全灭、测完配置恢复成 ipv4_only＋v6 拒绝规则、油管能开、切美国01 仍正常、Windows＋安卓）。
