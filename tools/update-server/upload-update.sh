#!/usr/bin/env bash
# 传更新文件到自家服务器（0.1.37）。
#
# 用法：
#   UPDATE_HOST=update.jiankong.cf ./tools/update-server/upload-update.sh version.json app-arm64-v8a-release.apk zhexuexi-windows-0.1.37.zip
#
# UPDATE_HOST：服务器地址（必填，域名或 IP；示例是 update.jiankong.cf，
#   A 记录须先指到服务器）。
# UPDATE_DIR：服务器上的目录（选填，默认 /var/www/update，与 Caddyfile.example 一致）。
# UPDATE_USER：SSH 用户名（选填，默认 root）。
# 传完用 curl 验一下 version.json 能不能拿到（见 tools/update-server/README.md）。
set -euo pipefail

if [ -z "${UPDATE_HOST:-}" ]; then
  echo "UPDATE_HOST 没填：UPDATE_HOST=update.jiankong.cf $0 <文件...>" >&2
  exit 1
fi
if [ "$#" -eq 0 ]; then
  echo "用法：UPDATE_HOST=<服务器> $0 version.json [安装包...]" >&2
  exit 1
fi

UPDATE_DIR="${UPDATE_DIR:-/var/www/update}"
UPDATE_USER="${UPDATE_USER:-root}"

ssh "${UPDATE_USER}@${UPDATE_HOST}" "mkdir -p '${UPDATE_DIR}'"
scp "$@" "${UPDATE_USER}@${UPDATE_HOST}:${UPDATE_DIR}/"
echo "已传到 ${UPDATE_USER}@${UPDATE_HOST}:${UPDATE_DIR}/：$*"
