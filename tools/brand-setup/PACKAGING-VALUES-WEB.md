# 打包信息全新版工具（本地网页版）

`tools/brand-setup/packaging-values-web/` 里的工具：给**第一次部署的新人**用的。运行后打开浏览器页面，先填 4 个自己的值，程序在**你本机现场生成全新的** Ed25519 密钥对、Android keystore 和随机密码，再在页面上一键复制所有要填的值、下载生成的文件。

跟 `generate-brand-keys.py` 的关系：两个工具做的密钥生成是同一套（openssl Ed25519＋keytool keystore＋32 位随机密码），区别是这个网页版多做了填表、复制、下载的界面；命令行用得惯的直接跑 `generate-brand-keys.py` 也行，效果一样。

## 在线版：直接在 GitHub 上生成（不用装 openssl / JDK）

不想在本机装工具的，直接用仓库里的 **Actions → 生成全新打包信息 → Run workflow**：

1. 打开仓库 → Actions → 左侧选「生成全新打包信息」→ 点 Run workflow（选 `main` 分支）。
2. 按页面上的表填 4 个必填（`remote_config_domain` 只填域名，不要带 `https://`，带了也会自动去掉）＋选填，点 Run workflow。
3. 等跑完（1 分钟左右），去本次运行页面上方的 **Artifacts** 下载 `packaging-values`（zip，保留 30 天），解压得 4 个文件：`zhexuexi-release.keystore`、`remote-config-private-key.pem`、`keystore-password.txt`、`packaging-values.txt`。
4. `packaging-values.txt` 里的 12 个值按下面「12 个值分别填到哪里」那张表填；keystore 和私钥文件自己留好。

在线版和本地版生成的东西完全一样（同一套 openssl＋keytool 做法）。私钥、密码、keystore base64 绝不进运行日志，汇总里只显示不保密的值；Artifacts 只有仓库有权限的人能下载。

## 这是给谁用的（先看这节）

- **第一次部署、还没有发过版的新人**：用这个工具生成一套全新的密钥，再去打包。
- **已经发过正式版（已经有用户在用）的部署，绝不要用这个工具换 keystore**：换了签名，老用户在客户端里就升不了级（Android 认签名），只能手动重装。这个工具只给第一次部署的新人用。

## 前置要求

Windows 上需要这两个命令行工具（缺一个，打包工具都会停下，生成一半之前就停，不会留半套密钥）：

- **openssl**：生成 Ed25519 密钥对用。
- **keytool**：随 JDK 来，生成 Android keystore 用。

### 一键安装（推荐）

双击同文件夹的 **`install-tools.bat`**：脚本先查两样在不在，缺哪个装哪个（两样都有就直接退出）。安装要管理员权限，弹出的窗口点“是”就行；主路用 winget（Windows 10/11 自带）装 `ShiningLight.OpenSSL.Light` 和 `Microsoft.OpenJDK.17`，winget 没有或装失败就改走 Chocolatey（先装 Chocolatey，再装 `openssl` 与 `temurin17`）。装完关掉重开窗口，再双击 `run.bat` 跑打包工具。

### 手动装（备选）

- **openssl**：需要另外装一个（官网 https://www.openssl.org/ ，或用 Chocolatey：`choco install openssl`）。装完关掉重开窗口再跑。
- **keytool**：随 JDK 来，先装 **JDK 17 或更新版**（注意不要只装 JRE，JRE 里没有 keytool）。装完关掉重开窗口再跑。

## 下载与运行

1. 把 `tools/brand-setup/packaging-values-web/` 里的五个文件（`get-fresh-packaging-values.ps1`、`run.bat`、`README.md`、`install-tools.ps1`、`install-tools.bat`）拷到一个**空文件夹**里（文件夹里已有 keystore 或私钥时程序会停下，防止盖掉别人的密钥）。
2. 双击 `run.bat`（也可以在 PowerShell 里跑 `powershell -NoProfile -ExecutionPolicy Bypass -File .\get-fresh-packaging-values.ps1`）。
3. 脚本启动一个只绑本机 127.0.0.1 的本地服务（端口自动取空闲的），自动打开浏览器；控制台上也会打印地址，浏览器没自动打开时手动粘贴过去。服务只听本机，别人连不上。
4. 用完点页面上的「关闭工具」，或直接关掉黑窗口。

## 页面上每项填什么

| 字段 | 必填 | 示例 | 说明 |
| --- | --- | --- | --- |
| `brand_name` | 是 | 哲学系 | 应用名，打包表单里显示的名字 |
| `remote_config_domain` | 是 | `sub.example.com` | 远程配置域名（订阅链接里的域名，不是更新通道域名），**只填域名**，不要带 `https://` |
| `panel_api_base` | 是 | `https://ccpanel.example.com:11111` | 面板 API 地址，`https://` 开头、**只到主机和端口，不要带路径** |
| `config_repo` | 是 | `yourname/zhexuexi-client` | 配置仓库，`owner/repo` 格式；`yourname` 换成你自己的 GitHub 用户名 |
| `logo_url` | 否 | 留空 | 空着用仓库里自带的 Logo；有自己的 Logo 就填图片地址（PNG/JPG/WebP） |
| `version` | 否 | 留空 | 留空自动取最新 tag +1；想指定就填 `x.y.z`，如 `0.1.38` |
| `platform` | 否 | `all` | 默认 `all`（Windows＋安卓一起打）；`windows` 只打 Windows 版，`android` 只打安卓 APK |

点「生成全新密钥」之前，有一项没填对，页面会明确告诉你缺了哪项、哪项格式不对，不会直接生成。

## 点生成后得到什么

程序所在文件夹里多出 4 个文件：

| 文件 | 用途 |
| --- | --- |
| `remote-config-private-key.pem` | Ed25519 私钥（只放你自己手里；丢了就再也签不了配置，只能换公钥重打包） |
| `zhexuexi-release.keystore` | Android release keystore（别名 `zhexuexi`） |
| `keystore-password.txt` | store 密码与 key 密码（同一个，32 位随机） |
| `packaging-values.txt` | 全部要填的值，一行一个，照名字填 |

页面上还有这 4 个文件的下载链接，点开即下载。

## 12 个值分别填到哪里

页面分两组，**复制**按钮点一下就复制该行的值；密钥 4 项默认用圆点遮住，勾选「显示密钥内容」才明文；「复制全部」把所有非空值按 `name=value` 各一行复制。

| 值 | 填到哪里 | 说明 |
| --- | --- | --- |
| `brand_name` | 打包表单 | 应用名 |
| `version` | 打包表单 | 留空自动 +1；页面上只复制纯数字 |
| `logo_url` | 打包表单 | 选填，空着用仓里自带的 Logo |
| `remote_config_domain` | 打包表单 | 远程配置域名 |
| `platform` | 打包表单 | 默认 `all` |
| `panel_api_base` | 打包表单（0.1.37 新增） | 面板 API 地址 |
| `config_repo` | 打包表单（0.1.37 新增） | 配置仓库 |
| `verify_public_key` | 打包表单（0.1.37 新增） | Ed25519 公钥 base64，44 字符、末尾一个 `=`；格式如 `AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=`（这是全零的格式示例，不是真钥匙，页面上生成后会给你真的） |
| `ANDROID_KEYSTORE_BASE64` | GitHub Secrets | keystore 文件转 base64（很长，页面上点复制就行） |
| `ANDROID_KEYSTORE_PASSWORD` | GitHub Secrets | store 密码 |
| `ANDROID_KEY_PASSWORD` | GitHub Secrets | key 密码，和上面填**同一个**密码 |
| `ANDROID_KEY_ALIAS` | GitHub Secrets | `zhexuexi` |

- 打包表单在：GitHub 仓库 → Actions → build → Run workflow。
- Secrets 在：GitHub 仓库 → Settings → Secrets and variables → Actions → New repository secret。

## 填完怎么点 Run workflow

1. 先把 Secrets 4 项填进仓库的 Secrets（建一次就行，以后打包不用再填）。
2. 打开仓库 → Actions → build → Run workflow，选 `main` 分支。
3. 按页面上的值填表单 8 项（`version` 留空也行，CI 自动取最新 tag +1）。
4. 点 `Run workflow`，等 CI 跑完（安卓＋Windows 两个任务），去 Release 里拿包。
5. 远程配置签名用 `tools/remote-config/sign.py`＋这把私钥（`remote-config-private-key.pem`），用法见 `tools/remote-config/README.md`。

## 常见问题

**提示缺 openssl / keytool 怎么办？**

先双击同文件夹的 `install-tools.bat` 一键安装（自动装 openssl 和 JDK 17），装完关掉重开窗口再跑打包工具。手动装也可以：openssl 去官网或 `choco install openssl`；keytool 装 JDK 17+（不要只装 JRE）。工具不齐时不会先生成一半。

**提示“文件夹里已经有密钥文件了”怎么办？**

说明这个文件夹里已经有 `zhexuexi-release.keystore` 或 `remote-config-private-key.pem`，程序为防止盖掉别人的密钥停下了。换一个空文件夹，把工具五个文件拷过去再运行，不要删别人的密钥。

**五项必填“要么全填要么全空”是什么意思？**

打包表单的 `brand_name`、`remote_config_domain`、`panel_api_base`、`config_repo`、`verify_public_key` 这五项，build.yml 要求要么五项全填、要么五项全空；填一个漏一个，构建直接报错。这个工具的输入窗就是按这个规则做的：4 个必填（`verify_public_key` 是生成出来的）都填好才让生成。

**version 留空会怎样？**

程序先查 `config_repo` 的最新 Release，算出下一个版本号给你；查不到就留空，CI 会自动取最新 tag +1。两种都行。

**浏览器没自动打开怎么办？**

控制台上打印了地址（如 `http://127.0.0.1:xxxxx/`），手动粘贴到浏览器里打开。服务只绑本机，地址只有你自己能打开。

**点了生成没反应 / 页面打不开？**

先看黑窗口（控制台）有没有报错；再确认本地服务还在跑（黑窗口没关）；再刷新页面重试。还不行就关掉黑窗口，重新双击 `run.bat`（端口会自动换一个空闲的）。

**私钥丢了 / 密码忘了怎么办？**

私钥丢了就再也签不了配置，只能换一把新公钥、重新打包（客户端下次拉配置才会用新公钥）。密码忘了就签不了新包，只能重新生成一套 keystore——但那是新签名，老用户升不了级。所以私钥和密码请妥善保管，最好离线备份一份。

**已经发过版了，能用这个换 keystore 吗？**

不能。换了签名，老用户在客户端里升不了级。这个工具只给第一次部署的新人。

**生成的文件能不能发给别人 / 进仓库？**

不能。私钥、keystore 和密码只能部署者本人留着，绝不要传到 GitHub、不要发给别人、不要放进任何仓库。公钥（`verify_public_key`）不保密，填错了客户端验签会全失败、远程配置拉不到，复制时注意不要多复制空格或换行。
