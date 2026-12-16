#!/usr/bin/env python3
"""生成自家服务器更新通道的 version.json（0.1.37）。

只依赖 Python 标准库。version.json 的格式与客户端
VersionJsonUpdateSource 的约定一致（见
lib/services/app_update/version_json_update_source.dart）：
顶层 download_url/sha256 是安卓默认，windows 分支是 Windows 专用，
macos 分支按架构分 arm64/x64 两个子对象（0.1.89 客户端据此
应用内更新；不给 macos 时 macOS 客户端回落下载页手动下载）。

用法：
    python3 tools/update-server/make-version-json.py \\
      --version 0.1.43 \\
      --base-url https://update.example.com \\
      --android app-arm64-v8a-release.apk \\
      --windows zhexuexi-windows-0.1.43.zip \\
      --notes "0.1.43 更新内容……" \\
      --out version.json

--android / --windows 至少给一个（只给一个时顶层 download_url/sha256
就是它，另一个平台查不到新版——不是失败，是“没发这个平台的包”）。
--notes 选填，更新弹窗里显示。
生成后记得用 upload-update.sh 传到服务器（只传安装包不传 version.json，
客户端永远查不到新版）。
"""
import argparse
import hashlib
import json
import sys
from pathlib import Path


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def main():
    parser = argparse.ArgumentParser(description='生成自家服务器的 version.json')
    parser.add_argument('--version', required=True, help='版本号 x.y.z，如 0.1.43')
    parser.add_argument('--base-url', required=True,
                        help='文件基地址，如 https://update.example.com（不要带尾斜杠）')
    parser.add_argument('--android', help='安卓 APK 文件路径（CI 产物）')
    parser.add_argument('--windows', help='Windows zip 文件路径（CI 产物）')
    parser.add_argument('--macos-arm64', help='macOS arm64 DMG 文件路径（CI 产物）')
    parser.add_argument('--macos-x64', help='macOS x64 DMG 文件路径（CI 产物）')
    parser.add_argument('--notes', default='', help='更新说明（选填）')
    parser.add_argument('--out', required=True, help='输出 version.json 路径')
    args = parser.parse_args()

    if not args.android and not args.windows \
            and not args.macos_arm64 and not args.macos_x64:
        print('--android / --windows / --macos-arm64 / --macos-x64 至少给一个',
              file=sys.stderr)
        return 1
    base_url = args.base_url.rstrip('/')
    if not base_url.startswith('https://'):
        print('base-url 须是 https:// 开头（不要用 http，明文会被运营商劫持）',
              file=sys.stderr)
        return 1

    doc = {'version': args.version}
    if args.notes:
        doc['release_notes'] = args.notes
    for platform, file_arg in (('android', args.android),
                               ('windows', args.windows)):
        if not file_arg:
            continue
        path = Path(file_arg)
        if not path.is_file():
            print(f'找不到文件：{file_arg}', file=sys.stderr)
            return 1
        entry = {
            'download_url': f'{base_url}/{path.name}',
            'sha256': sha256_of(path),
        }
        doc[platform] = entry
        # 顶层是安卓默认：给了安卓就用安卓的，不给安卓就用 Windows 的
        #（单平台部署时顶层与分支一致，客户端不挑平台也能拿到）。
        if platform == 'android' or 'download_url' not in doc:
            doc['download_url'] = entry['download_url']
            doc['sha256'] = entry['sha256']
        print(f'{platform}：{path.name}，SHA-256 {entry["sha256"]}')
    macos = {}
    for arch, file_arg in (('arm64', args.macos_arm64),
                           ('x64', args.macos_x64)):
        if not file_arg:
            continue
        path = Path(file_arg)
        if not path.is_file():
            print(f'找不到文件：{file_arg}', file=sys.stderr)
            return 1
        entry = {
            'download_url': f'{base_url}/{path.name}',
            'sha256': sha256_of(path),
        }
        macos[arch] = entry
        print(f'macos-{arch}：{path.name}，SHA-256 {entry["sha256"]}')
    if macos:
        doc['macos'] = macos
    Path(args.out).write_text(
        json.dumps(doc, ensure_ascii=False, indent=2) + '\n',
        encoding='utf-8',
    )
    print(f'version.json 已写到：{args.out}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
