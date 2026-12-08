# 哲学系客户端（Zhexuexi Client）

全新自研的机场客户端，Flutter + sing-box，Windows + Android。

![哲学系 Logo](assets/logo.png)

- **暂名：** 哲学系（Zhexuexi / Philosophy）
- **平台：** Windows + Android（第一期只做这两个，不做 iOS）
- **方式：** 全新自研，不 fork 现成客户端换皮；代理核心不自写，用成熟开源核心 sing-box
- **Logo：** v1 定稿（深蓝底 + 金色哲人侧脸 + 月桂枝 + 三道信号弧），`assets/logo.png`；v2 负空间版为备选，`assets/logo-v2.png`

## 这是什么

三件套里的客户端：打开就能连，节点自动选最快的，流量和到期一眼看得见，换域名、换订阅不用重装。

- 只接自家体系：中转面板 `zhexuexi-panel` + 后端节点 `zhexuexi-node-backend` + 本客户端。老一代落地一键安装 `landing-node` 已停更，只留最早那台老 TikTok 落地在用，新落地一律走后端节点，不走 `landing-node`。
- 订阅走 B 体系（档位 Plan）：每个订阅用户就是一个能登录的账号；免登录粘贴订阅链接也能用，登录后多出套餐、权限节点、流量与到期。多订阅可以同时挂（自家面板订阅 + XBoard 等第三方机场订阅），节点合并使用。
- 流量限制走方案 2（节点侧按人计量）：所有节点（中转 + 直连）都要能限流。中转走面板 A 方案，直连走节点 agent + 每人一个 UUID + Xray stats 上报。

## 架构（三件套）

```
面板 zhexuexi-panel（控制面：订阅、分组、档位、限流、备份）
  ↑ 订阅 / 远程配置 / 更新通道
客户端 zhexuexi-client（Flutter + sing-box：订阅 → 节点模型 → sing-box 核心 → 一键开关）
  ↑ 直连链接（-A）/ 中转链接（-B）
后端节点 zhexuexi-node-backend（Go agent：Xray 主 + sing-box 第二子进程，只拉取，每 60 秒）
```

详细开发流程见 [DEV-PLAN.md](DEV-PLAN.md)（1453 行；注意：它是 2026-11-21 的方案稿，A 线部分已按落地现状改写，见文件头部的“现状”说明）。

## 相关仓库

- 中转面板：[nbbk/zhexuexi-panel](https://github.com/nbbk/zhexuexi-panel) —— 中转 + 管理面板（已发 1.4.78），订阅、分组、档位、按人限流、备份、更新托管
- 后端节点：[nbbk/zhexuexi-node-backend](https://github.com/nbbk/zhexuexi-node-backend) —— 轻量节点后端 agent（0.1.16），管 Xray + sing-box 双核心
- 本仓：`nbbk/zhexuexi-client` —— 哲学系客户端，只做客户端，不动上面两个仓库
- 老一代落地（已停更）：[nbbk/landing-node](https://github.com/nbbk/landing-node) —— 只留最早那台老 TikTok 落地在用，新落地不用它

## 文档入口

- [TUTORIAL.md](TUTORIAL.md) —— 完整使用教程（安装、订阅、连接、测速、更新通道、设置、排查、备份恢复、第一次部署），按本文件为准
- [DEV-PLAN.md](DEV-PLAN.md) —— 完整开发流程与方案（方案稿，1453 行，先读这份了解两条线是怎么来的）
- [docs/zhexuexi-client-plan.md](docs/zhexuexi-client-plan.md) —— 客户端落地方案（产品定义、技术选型、界面、远程配置，533 行）
- 第一次部署生成打包信息：网页版工具在 [tools/brand-setup/packaging-values-web/](tools/brand-setup/packaging-values-web/)（双击 `run.bat`），使用教程见 [tools/brand-setup/PACKAGING-VALUES-WEB.md](tools/brand-setup/PACKAGING-VALUES-WEB.md)
- 更新日志：[CHANGELOG.md](CHANGELOG.md)

## 状态

当前版本 **0.1.43**（`pubspec.yaml`：`0.1.43+44`）。0.1.42 已发版、真机在用；0.1.43 已发版，修 Windows 更新后弹“找不到文件 'zhexuexi-update'”与 TUN 补 IPv6 地址段。

已落地的能力（都在真机 / 真 sing-box 上验过，见 CHANGELOG 各版本“未核实”以外的部分）：

- 订阅 B 体系：登录账号 + 免登录粘贴链接并存，多订阅合并使用；订阅自动更新（每天一次，仅 Wi-Fi 下）
- 连接：一键开关、节点自动选择、重启后恢复上次选的节点；直连（-A）/ 中转（-B）双链接分组显示
- 测速：核心真实端到端拨测（0.1.29 起）；开关关着时 Windows 起测速核心、手机回落直连拨测（0.1.31 起）
- 协议：面板支持的协议客户端都支持（VLESS / VMess / Trojan / Shadowsocks / Hysteria2 / TUIC / AnyTLS 等；XHTTP 是服务端 fallback，不给客户端直连）
- 端口跳跃：HY2 / TUIC 的 443 不通时自动换段内随机端口重连，最多换 3 次（0.1.42 起；端口段默认 21000-30000，由面板下发）
- IPv6：`-v6` 节点角标、本机无 v6 时藏起 v6 节点、DNS `prefer_ipv6`、TUN 补 IPv6 地址段（0.1.41 / 0.1.43）
- 分应用代理：安卓白名单与黑名单两种模式自选（0.1.41 起）
- 更新：应用内更新三通道（阿里云 OSS → GitHub → 自家服务器），设置页只显示通道名 + 已配置 / 未配置状态（0.1.40 起）
- 主题：深蓝 + 金色默认夜晚主题，可注册扩展，设置页切换（白天 / 夜晚 / 曜石黑金 / 青瓷 / 樱花）

还没在真机上验过的，见 [CHANGELOG.md](CHANGELOG.md) 各版本末尾的“未核实”——没验过的不要写成验过。

## 硬性边界

绝不动现有仓库：`landing-node`、`zhexuexi-panel`、`zhexuexi-node-backend` 一个文件都不要碰。客户端的开发全部在本仓里做，上面三个仓只作为被对接的上游；若执行中发现必须改其他仓才能实现，停下来记进 DEV-PLAN §7“待用户拍板”清单，不要擅自改。
