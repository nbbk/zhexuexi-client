#!/usr/bin/env bash
# 传更新文件到自家服务器（0.1.37）。
#
# 用法：
#   UPDATE_HOST=update.example.com ./tools/update-server/upload-update.sh version.json app-arm64-v8a-release.apk zhexuexi-windows-0.1.43.zip
#
# UPDATE_HOST：服务器地址（必填，域名或 IP；示例是 update.example.com，
#   A 记录须先指到服务器）。
# UPDATE_DIR：服务器上的目录（选填，默认 /var/www/update，与 Caddyfile.example 一致）。
# UPDATE_USER：SSH 用户名（选填，默认 root）。
# 传完用 curl 验一下 version.json 能不能拿到（见 tools/update-server/README.md）。
#
# 自动清理旧版（0.1.58）：scp 成功后，在服务器上的更新目录里做一次清理——
# 带版本号的 Windows 成品（zhexuexi-windows-<版本号>.zip）按版本号排，
# 只留最新 2 个版本，删掉其余的。
# 只删严格匹配 `zhexuexi-windows-<数字[.数字]*>.zip` 的文件；
# version.json 与 APK（app-arm64-v8a-release.apk）绝不删（APK 不带版本号，
# 只有一个，传新覆盖旧）。安装包 exe（zhexuexi-windows-<版本>-setup.exe）
# 不传到更新服务器（只进 GitHub Release，见 .github/workflows/build.yml），
# 服务器上没有它，这里也不处理。版本号比较用 sort -V（0.1.9 < 0.1.10，
# 不按字典序）。删除前打印要删的清单；版本不足 3 个时什么都不删。
# 清理失败不影响本次上传（文件已经传上去了），只打印警告。
set -euo pipefail

if [ -z "${UPDATE_HOST:-}" ]; then
  echo "UPDATE_HOST 没填：UPDATE_HOST=update.example.com $0 <文件...>" >&2
  exit 1
fi
if [ "$#" -eq 0 ]; then
  echo "用法：UPDATE_HOST=<服务器> $0 version.json [安装包...]" >&2
  exit 1
fi

UPDATE_DIR="${UPDATE_DIR:-/var/www/update}"
UPDATE_USER="${UPDATE_USER:-root}"

# scp 成功后清旧版（0.1.58）：远程跑同一段清理逻辑，见文件头注释。
cleanup_old_versions() {
  ssh "${UPDATE_USER}@${UPDATE_HOST}" "bash -s -- '${UPDATE_DIR}'" <<'REMOTE_EOF'
set -euo pipefail
dir="$1"
cd "$dir" || exit 1
# 只认严格的版本化成品名；sort -V 按版本号排（0.1.9 < 0.1.10）。
mapfile -t zips < <(printf '%s\n' zhexuexi-windows-*.zip 2>/dev/null \
  | grep -E '^zhexuexi-windows-[0-9]+(\.[0-9]+)*\.zip$' | sort -V || true)
count=${#zips[@]}
if [ "$count" -le 2 ]; then
  echo "Windows 包共 $count 个，不足 3 个，不清理。"
  exit 0
fi
to_delete=("${zips[@]:0:$((count - 2))}")
echo "清理旧版 Windows 包（只留最新 2 个）："
printf '  删 %s\n' "${to_delete[@]}"
echo "保留：${zips[$((count - 2))]}、${zips[$((count - 1))]}"
rm -f -- "${to_delete[@]}"
echo "已删 ${#to_delete[@]} 个旧版。"
REMOTE_EOF
}

ssh "${UPDATE_USER}@${UPDATE_HOST}" "mkdir -p '${UPDATE_DIR}'"
scp "$@" "${UPDATE_USER}@${UPDATE_HOST}:${UPDATE_DIR}/"
echo "已传到 ${UPDATE_USER}@${UPDATE_HOST}:${UPDATE_DIR}/：$*"

# 失败只警告，不让上传本身报失败（文件已经传上去了）。
cleanup_old_versions || echo "警告：清理旧版失败，服务器上的旧 zip 没动，下次传包时再试" >&2
