# 生成全新打包信息（本地网页版，给第一次部署的新人）

这是「哲学系」客户端打包信息工具的**全新版**：运行后打开浏览器页面，先填 4 个自己的值，程序在**你本机现场生成全新的** Ed25519 密钥对、Android keystore 和随机密码，再在页面上一键复制所有要填的值、下载生成的文件。

跟个人版的区别：个人版输出的是**已有**的 keystore 和密码；这一份是**全新生成**的，工具本身不含任何密钥。

## 重要警告：已有部署绝不能用这个

如果你已经发过正式版（已经有用户在用），**绝不要用这个工具换 keystore**：换了签名，老用户在客户端里就升不了级（Android 认签名）。这个工具只给第一次部署、还没有发过版的新人用。

## 前置要求

Windows 上需要这两个命令行工具（缺一个，打包工具都会停下，生成一半之前就停，不会留半套密钥）：

- **openssl**：生成 Ed25519 密钥对用。
- **keytool**：随 JDK 来，生成 Android keystore 用。

### 一键安装（推荐）

双击同文件夹的 **`install-tools.bat`**：脚本先查两样在不在，缺哪个装哪个（两样都有就直接退出）。安装要管理员权限，弹出的窗口点“是”就行；主路用 winget（Windows 10/11 自带）装 `ShiningLight.OpenSSL.Light` 和 `Microsoft.OpenJDK.17`，winget 没有或装失败就改走 Chocolatey（先装 Chocolatey，再装 `openssl` 与 `temurin17`）。装完关掉重开窗口，再双击 `run.bat` 跑打包工具。

### 手动装（备选）

- **openssl**：需要另外装一个（官网 https://www.openssl.org/ ，或用 Chocolatey：`choco install openssl`）。装完关掉重开窗口再跑。
- **keytool**：随 JDK 来，先装 **JDK 17 或更新版**（注意不要只装 JRE，JRE 里没有 keytool）。装完关掉重开窗口再跑。

## 怎么运行

解压后，把 `get-fresh-packaging-values.ps1`、`run.bat`、`README.md`、`install-tools.ps1`、`install-tools.bat` 五个文件放在一个**空文件夹**里（文件夹里已有 keystore 或私钥时程序会停下，防止盖掉别人的密钥），双击 `run.bat`。

也可以在 PowerShell 里跑：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\get-fresh-packaging-values.ps1
```

脚本会启动一个只绑本机 127.0.0.1 的本地服务（端口自动取空闲的），自动打开浏览器；控制台上也会打印地址，浏览器没自动打开时手动粘贴过去。服务只听本机，别人连不上。用完点页面上的「关闭工具」，或直接关掉这个黑窗口。

## 页面上怎么用

1. **输入**：填 4 个必填项——`brand_name`（应用名，如：哲学系）、`remote_config_domain`（远程配置域名（订阅链接里的域名，不是更新通道域名），只填域名，如：sub.example.com）、`panel_api_base`（面板 API 地址，`https://` 开头、只到主机和端口，如：https://ccpanel.example.com:11111）、`config_repo`（配置仓库，`owner/repo` 格式）；另有 2 个选填项：`logo_url`（空着用仓里自带的 Logo）、`version`（留空自动取最新 tag +1）；`platform` 默认 `all`。点「生成全新密钥」。有一项没填对，页面会明确告诉你缺了哪项、哪项格式不对，不会直接生成。
2. **结果**：页面分两组——打包表单 8 项＋GitHub Secrets 4 项，每行后面有个**复制**按钮；密钥 4 项默认用圆点遮住，勾选「显示密钥内容」才明文；**复制全部**把所有非空值按 `name=value` 各一行复制。
3. **下载**：keystore、私钥 pem、密码 txt、packaging-values.txt 四个下载链接，点开即下载。

## 跑完得到什么

都在程序所在的文件夹里：

- `remote-config-private-key.pem`：Ed25519 私钥（只放你自己手里；丢了就再也签不了配置，只能换公钥重打包）。
- `zhexuexi-release.keystore`：Android release keystore（别名 `zhexuexi`）。
- `keystore-password.txt`：store 密码与 key 密码（同一个）。
- `packaging-values.txt`：全部要填的值，一行一个，照名字填：
  - 打包表单（GitHub → Actions → build → Run workflow）：`brand_name`、`version`、`logo_url`、`remote_config_domain`、`platform`，以及 0.1.37 新增的 `panel_api_base`、`config_repo`、`verify_public_key`。
  - 签名 4 项（GitHub → Settings → Secrets and variables → Actions → New repository secret）：`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_PASSWORD`、`ANDROID_KEY_ALIAS`。
- `version` 留空时程序会先查 `config_repo` 的最新 Release，算出下一个版本号；查不到就留空，CI 会自动取最新 tag +1。

## 每项值填到哪里

- **打包表单**（GitHub → Actions → build → Run workflow，必填 5 项要么全填要么全空，填一个漏一个构建直接报错）：`brand_name`、`remote_config_domain`、`panel_api_base`、`config_repo`、`verify_public_key`（公钥 base64，44 字符，填表单里这一项）；`version` 留空自动 +1；`logo_url` 选填；`platform` 默认 `all`。
- **GitHub Secrets**（GitHub → Settings → Secrets and variables → Actions → New repository secret）：`ANDROID_KEYSTORE_BASE64`（keystore 文件转 base64）、`ANDROID_KEYSTORE_PASSWORD` 与 `ANDROID_KEY_PASSWORD`（两项填同一个密码）、`ANDROID_KEY_ALIAS`（`zhexuexi`）。
- 远程配置签名用客户端仓 `tools/remote-config/sign.py`＋这把私钥（`remote-config-private-key.pem`）。

## 安全警告（重要）

生成的文件里有你的私钥、keystore 和密码：

- 只能你自己留着，**绝不要传到 GitHub、不要发给别人、不要放进任何仓库**。
- keystore 与密码一旦用来发过正式版就不能换；私钥丢了就再也签不了配置，只能换公钥重打包。请妥善保管，最好离线备份一份。
