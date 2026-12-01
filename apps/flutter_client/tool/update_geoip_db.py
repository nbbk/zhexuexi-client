#!/usr/bin/env python3
"""更新规则库 geoip-cn.db（0.1.35 起随应用打包）。

来源：SagerNet/sing-geoip 的最新 Release 里的 geoip-cn.db（只有中国
IP 段，约 210KB；客户端规则模式只用 `geoip: ["cn"]` 这一条，不需要
3.6MB 的全量 geoip.db）。

用法（在 apps/flutter_client 下跑）：
    python3 tool/update_geoip_db.py

脚本从 GitHub API 取最新 Release，下载 geoip-cn.db 与官方
geoip-cn.db.sha256sum，校验 SHA-256 对上才写盘（对不上直接退出，
不写坏文件）。跑完会打印 Release tag 与 SHA-256，记到 CHANGELOG
或改动记录里。

什么时候跑：
- 每个版本发版前跑一次（库随版本一起更新，旧库最长只旧一个版本周期）；
- 发现新 IP 分错（应直连的走了代理、或反过来）时随时跑。

库旧了会怎样：新分配的 IP 段不在旧库里，geoip-cn 规则匹配不到，
流量落到 final=Proxy——能通，只是中国 IP 走了代理（多耗节点流量），
不会断网；所以旧库是“分得不准”不是“断网”，更新是例行维护。
"""
import hashlib
import json
import sys
import urllib.request
from pathlib import Path

REPO = "SagerNet/sing-geoip"
ASSET = "geoip-cn.db"
OUT = Path(__file__).resolve().parent.parent / "assets" / ASSET


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "zhexuexi-client"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read()


def main():
    release = json.loads(
        get(f"https://api.github.com/repos/{REPO}/releases/latest")
    )
    tag = release["tag_name"]
    assets = {a["name"]: a["browser_download_url"] for a in release["assets"]}
    if ASSET not in assets or ASSET + ".sha256sum" not in assets:
        print(f"Release {tag} 里没有 {ASSET}，退出", file=sys.stderr)
        return 1
    data = get(assets[ASSET])
    want = get(assets[ASSET + ".sha256sum"]).decode().split()[0].strip()
    got = hashlib.sha256(data).hexdigest()
    if got != want:
        print(f"SHA-256 不符：官方 {want}，下载 {got}，不写盘", file=sys.stderr)
        return 1
    OUT.write_bytes(data)
    print(f"geoip-cn.db 已更新：Release {tag}，{len(data)} 字节")
    print(f"SHA-256：{got}")
    print(f"写到：{OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
