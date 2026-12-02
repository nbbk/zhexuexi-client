# 自家服务器更新通道（0.1.37）

三通道更新源的第三条：运营方自己的服务器，静态托管一个
`version.json`（版本描述）＋安装包文件（APK／Windows zip）。
前两条（阿里云 OSS、GitHub）都拿不到新版时，客户端才试这一条；
也可以在设置里固定只走这一条。

## 落点（已定）

- 机器：管理面板那台（129.146.27.163）——面板本身只占 11111 端口，
  80／443 另起 Caddy 静态托管，不动面板。
- 域名：`update.jiankong.cf`——先在域名商那里加 A 记录指到这台机器，
  再起 Caddy（Caddy 自动申请证书要域名先解析过来）。
- 目录：`/var/www/update/`——`version.json` 与安装包都放这里。

换机器／换域名／换目录时，改 `Caddyfile.example` 里的域名与
`upload-update.sh` 里的 `UPDATE_HOST`／`UPDATE_DIR`，再改远程配置
里的 `update.server_base_url`，不用改客户端代码。

## 部署步骤（在服务器 root 下跑）

```bash
# 1. 先确认 80 与 443 空闲（被占着 Caddy 起不来；这台机器的面板只占 11111，不占这两个）
ss -tlnp | grep -E ':(80|443)\b' || echo "80/443 空闲"
# 有输出（被占了）时：先停掉占用的程序，或换一台机器，改 A 记录指过去。

# 2. 装 Caddy（Debian/Ubuntu；其他系统见 Caddy 官网安装页）
apt install -y debian-keyring debian-archive-keyring apt-transport-https curl
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' | tee /etc/apt/sources.list.d/caddy-stable.list
apt update && apt install -y caddy

# 3. 放 Caddy 配置与文件目录
mkdir -p /var/www/update
cp Caddyfile.example /etc/caddy/Caddyfile
# 把 Caddyfile 里的 update.jiankong.cf 换成自己的域名（换了域名才改）
systemctl reload caddy
```

## 发新版时（每次发版都跑一遍）

```bash
# 1. 生成 version.json（在装了 Python 的机器上跑，文件用 CI 产物）
python3 tools/update-server/make-version-json.py \
  --version 0.1.37 \
  --base-url https://update.jiankong.cf \
  --android app-arm64-v8a-release.apk \
  --windows zhexuexi-windows-0.1.37.zip \
  --out version.json

# 2. 传到服务器
UPDATE_HOST=update.jiankong.cf ./tools/update-server/upload-update.sh version.json app-arm64-v8a-release.apk zhexuexi-windows-0.1.37.zip

# 3. 验证（version.json 必须每次都取最新的，Caddy 已配 no-cache）
curl -fsSL https://update.jiankong.cf/version.json
```

## version.json 格式

```json
{
  "version": "0.1.37",
  "download_url": "https://update.jiankong.cf/app-arm64-v8a-release.apk",
  "sha256": "<安卓 APK 的 SHA-256 小写 hex>",
  "release_notes": "0.1.37 更新内容……",
  "windows": {
    "download_url": "https://update.jiankong.cf/zhexuexi-windows-0.1.37.zip",
    "sha256": "<Windows zip 的 SHA-256 小写 hex>"
  }
}
```

- 顶层 `download_url`／`sha256` 是安卓默认（不写 `android` 分支时就用它）；
- `windows` 分支是 Windows 专用；`android` 分支可写可不写（写了就按它来）；
- `sha256` 必须是 64 位小写 hex，不对客户端直接拒收（不装坏包）；
- `release_notes` 选填，更新弹窗里显示。

## 注意

- `version.json` 每次发版都要重新生成并上传（版本号与 SHA-256 都变了）；
  只传安装包不传 `version.json`，客户端永远查不到新版。
- 客户端拉这个地址走直连、不走代理（自托管服务器不一定在公网）；
  服务器必须能从公网直接访问（不要只绑内网地址）。
- 三通道的配法（OSS 开桶、远程配置里填哪几个字段）见仓库 `TUTORIAL.md`。
