# 哲学系客户端教程：应用内更新三通道（0.1.37 起）

客户端查新版、下载新版，走三条通道。默认“自动”，按顺序试：

1. **阿里云 OSS**（最快，国内直连）；
2. **GitHub**（官方 Release）；
3. **自家服务器**（运营方自己的服务器，前两条都拿不到时才试）。

三条里只要有一条通，更新就能查到；三条全挂才报失败（报每条通道的
原因，不说“已是最新”）。换通道不用发新版：地址走远程配置，改
`client-config.json` 重签发布，下次启动生效。

## 1. 三通道是怎么配的

三个地址都在远程配置 `client-config.json` 的 `update` 一节里
（字段表见 `docs/api/remote-config.md`）：

| 字段 | 填什么 | 必填还是可选 | 建议填什么 |
| --- | --- | --- | --- |
| `update.oss_base_url` | 阿里云 OSS 桶地址 | 可选（不填就跳过 OSS 这条） | `https://<bucket>.oss-cn-guangzhou.aliyuncs.com` |
| `update.oss_version_path` | OSS 里 version.json 的路径 | 可选（空着默认 `/version.json`） | `/version.json` |
| `update.server_base_url` | 自家服务器基地址 | 可选（不填就跳过自家服务器这条） | `https://update.jiankong.cf` |
| `update.version_path` | 自家服务器上 version.json 的路径 | 可选（空着默认 `/version.json`） | `/version.json` |

GitHub 通道没有可配地址：查的就是打包时 `config_repo` 指定的仓库
的 Release（默认 `nbbk/zhexuexi-client`），换品牌打包时跟着换。

改完配置要重签（`tools/remote-config/sign.py`，`config_version` +1，
不然客户端不认新配置），再推到三个发布地址（面板／Worker／GitHub Raw），
下次启动生效。签名办法见 `tools/remote-config/README.md`。

## 2. 阿里云 OSS 怎么开桶

OSS 是三通道里最快的一条（国内直连，不用翻墙等 GitHub 超时）。
开桶只做一次，以后每次发版往里传文件就行。

1. 点开阿里云 OSS 控制台：<https://oss.console.aliyun.com/overview>
   （没开通 OSS 时控制台会先让开通，开通免费）。
2. 左侧点 **Bucket 列表** → **创建 Bucket**，填：
   - **Bucket 名称**：全局唯一，只能小写字母、数字、短横线（-），
     3–63 个字符，如 `zhexuexi-update`（被别人占了就换个名）；
   - **地域**：选华南（广州 `oss-cn-guangzhou` 或深圳
     `oss-cn-shenzhen` 都行，离用户近；下面地址里的地域段要与
     这里选的一致）；
   - **存储类型**：标准存储；**存储冗余类型**：本地冗余存储；
   - **读写权限**：**公共读**——这一步最关键，选私有客户端下不到包；
     弹“确定要改为公共读”时点继续修改。
   - 其余保持默认，点确定。
3. 进这个 Bucket，左侧 **权限管理**里确认两件事：
   - **阻止公共访问**是关着的（默认开着会拦住公共读）；
   - **读写权限**是公共读。
4. **文件管理 → 上传文件**，把 `version.json` 与安装包传上去
   （每次发版都传一遍新的；`version.json` 的生成办法见 §5）。
5. 地址就是 `https://<bucket>.oss-cn-<地域>.aliyuncs.com`，
   如 `https://zhexuexi-update.oss-cn-guangzhou.aliyuncs.com`；
   填进远程配置的 `update.oss_base_url`，`update.oss_version_path`
   留空（默认 `/version.json`）。

费用：新用户免费 20GB／3 个月（标准存储＋下行流量包）；之后按量计费，
更新包这点量一个月几块钱。Bucket 删了文件就没了，删桶前先确认三通道
里还有 GitHub 与自家服务器兜底。

## 3. 自家服务器怎么搭

自家服务器那路已定在管理面板那台机器上（面板只占 11111 端口，
80／443 另起 Caddy 静态托管，不动面板）。完整步骤在
`tools/update-server/README.md`，这里是摘要：

1. 域名商那里给 `update.jiankong.cf` 加 A 记录，指到管理面板机；
2. 服务器 root 下确认 80 与 443 空闲（`ss -tlnp | grep -E ':(80|443)\b'`），
   被占了先停掉占用的程序、或换一台机器（再改 A 记录指过去）；
3. 装 Caddy（Debian／Ubuntu 走官方 Cloudsmith 源，命令见
   `tools/update-server/README.md`；其他系统见 Caddy 官方文档
   <https://caddyserver.com/docs/>）；
4. `mkdir -p /var/www/update`，把 `tools/update-server/Caddyfile.example`
   拷成 `/etc/caddy/Caddyfile`，`systemctl reload caddy`。

Caddy 会自动给域名申证书（域名须先解析过来）；`version.json`
配了 `no-cache`，每次都取最新的。

## 4. 怎么换自家服务器

两种换法，都不用发新版客户端：

- **换机器**：新机器上按 §3 重搭一遍（装 Caddy、拷 Caddyfile、传文件），
  再把 `update.jiankong.cf` 的 A 记录改指到新机器；等 DNS 生效（几分钟
  到几小时），客户端下次启动就走到新机器。旧机器先别停，等 DNS 彻底
  切过去再停。
- **换域名**：新域名加 A 记录指到服务器，Caddyfile 里的域名换成新的，
  `systemctl reload caddy`，再改远程配置 `update.server_base_url`
  成新域名、重签发布；客户端下次启动生效。旧域名先留着，等客户端都
  拉到新配置再撤。

只换目录（`/var/www/update` 换地方）时：Caddyfile 的 `root` 行与
`upload-update.sh` 的 `UPDATE_DIR` 一起改，远程配置不用动。

## 5. 发新版时三通道都要更新什么

每次发版，CI 产物出来后三处都要传（漏一个，那条通道就查不到新版）：

| 通道 | 传什么 | 怎么传 |
| --- | --- | --- |
| 阿里云 OSS | `version.json`＋APK＋Windows zip | 控制台文件管理里上传（§2 第 4 步）；`version.json` 用 `tools/update-server/make-version-json.py` 生成（`--base-url` 填 OSS 桶地址） |
| GitHub | 不用手动传 | CI 打完包、Release 建好就自动有了（客户端查 Release 的最新版） |
| 自家服务器 | `version.json`＋APK＋Windows zip | `make-version-json.py` 生成（`--base-url https://update.jiankong.cf`），再 `UPDATE_HOST=update.jiankong.cf ./tools/update-server/upload-update.sh version.json <APK> <zip>` 传上去 |

传完验证（每条都 curl 一下，看到新版本号才算好）：

```bash
curl -fsSL https://<bucket>.oss-cn-guangzhou.aliyuncs.com/version.json
curl -fsSL https://update.jiankong.cf/version.json
```

## 6. 客户端里怎么选通道

设置页 → **更新通道**（“检查应用更新”上面那行）：

- 点行：弹窗里四个选项——自动（默认）、阿里云 OSS、GitHub、自家服务器；
  每个选项下面都写着它的地址（没配的写示例格式，如
  `https://<bucket>.oss-cn-guangzhou.aliyuncs.com`）。
- 点行标题旁的感叹号：弹窗里是这三条通道的用法（不用在这里填地址，
  地址走远程配置）。
- 固定选一个通道后只走它，失败不换通道、如实报错——更新查不到时用它
  定位是哪条通道出了问题，平时用默认的自动就行。

## 7. 查不到更新时怎么定位

1. 先看报错里每条通道的原因（不是笼统的“网络问题”）；
2. 设置里把通道固定到报错的那一条，点“检查应用更新”再试一次，
   看是不是这条本身的问题；
3. 对照检查：
   - OSS：控制台里 Bucket 还在不在、读写权限是不是公共读、
     `version.json` 传上去没有、地址里的地域段对不对；
   - GitHub：Release 建好没有、仓库名是不是打包时的 `config_repo`；
   - 自家服务器：`curl https://update.jiankong.cf/version.json`
     能不能拿到、版本号是不是新的、Caddy 在不在跑。

## 8. 第一次部署：生成打包信息

第一次部署（全新品牌）要先拿到打包表单要填的值：应用名、远程配置域名
（订阅链接里的域名，不是更新通道域名）、面板 API 地址、配置仓库、
Ed25519 密钥对（远程配置验签用）、Android keystore。不要手工编这些值，
用本仓的网页版工具现场生成：`tools/brand-setup/packaging-values-web/`，
双击 `run.bat` 起本机网页，按表填 4 项自己的值，点生成就现场生成全新
Ed25519 密钥对＋keystore＋随机密码，页面上一键复制 12 个值（打包表单
8 项＋签名 Secrets 4 项），可下载生成的文件。工具本身不含任何密钥；
缺 openssl 或 JDK 17 时先跑同目录下的 `install-tools.bat` 一键装齐。
完整步骤见 `tools/brand-setup/PACKAGING-VALUES-WEB.md`。已有部署
（已有 keystore 和签名）不要用这个工具换 keystore（换了签名，老用户
升不了级），用个人版打包信息输出程序（见 `tools/brand-setup/README.md`）。
