#!/usr/bin/env python3
"""更新规则集 geosite-cn.srs（0.1.37 起随应用打包）。

流程（三步，缺一不可）：
1. 从 SagerNet/sing-geosite 的最新 Release 下载 geosite-cn.db（只有
   中国域名表，约 281KB；客户端规则模式只用 `geosite-cn` 这一条规则
   集，不需要 4MB 的全量 geosite.db）与官方 geosite-cn.db.sha256sum，
   校验 SHA-256 对上才继续（对不上直接退出，不写坏文件）。
2. `sing-box geosite export geolocation-cn -f <db> -o <json>`：把
   .db 导出成 JSON 规则集（注意：导出的是 JSON，不是二进制）。
3. `sing-box rule-set compile --output assets/geosite-cn.srs <json>`：
   编成二进制 .srs（约 58KB，18,652 个域名），应用打包这个文件。

注意——分类名是 `geolocation-cn` 不是 `cn`（2026-12-02 实测踩坑）：
geosite-cn.db 里的分类就叫 `geolocation-cn`（Loyalsoldier 规则源的
名字）；`export cn` 会报 `code cn not exists!`，`export CN` 也一样。
下次换源或升级 sing-box 时若导出失败，先看库里分类名变了没有。

为什么是 .srs 不是 .db（与 geoip 同理，见 update_geoip_db.py）：
内联 `geosite` 规则在 sing-box 1.12 起同样作废，1.12+ 的正途是
rule_set，所以库以编译好的二进制规则集形式打包。

sing-box 二进制：先找 PATH 里的 `sing-box`，没有就找测试机的
`/usr/local/bin/sing-box`（1.14.4）；都没有就报错退出，告诉操作
者去有 sing-box 的机器上跑（沙箱里没有 sing-box，别在沙箱跑这个
脚本）。也可以用环境变量 SING_BOX 指定路径。

用法（在 apps/flutter_client 下跑）：
    python3 tool/update_geosite_db.py

跑完会打印 Release tag、.db 的 SHA-256、.srs 的字节数与 SHA-256，
记到 CHANGELOG 或改动记录里。

什么时候跑：
- 每个版本发版前跑一次（库随版本一起更新，旧库最长只旧一个版本周期）；
- 发现新域名分错（应直连的走了代理、或反过来）时随时跑。

库旧了会怎样：新域名不在旧库里，geosite-cn 规则集匹配不到，流量
落到 geoip-cn（按 IP 分）或 final=Proxy——能通，只是中国站走了
代理（多耗节点流量），不会断网；所以旧库是“分得不准”不是“断网”，
更新是例行维护。

覆盖检查（0.1.37，SSPanel 显式清单）：导出后脚本逐个核对下面 9 个
域名在不在表里——淘宝／京东系 taobao.com、tmall.com、alicdn.com、
jd.com、360buyimg.com ＋ SSPanel 配置里点名的 baidu.com、
bilibili.com、qq.com、163.com。哪个不在就直接退出报错（不写 .srs），
缺的要在 singbox_config.dart 里补显式直连规则，见 037-changes.md。
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

REPO = "SagerNet/sing-geosite"
ASSET = "geosite-cn.db"
# 导出分类：库里的名字是 geolocation-cn，不是 cn（见模块注释）。
EXPORT_CATEGORY = "geolocation-cn"
OUT = Path(__file__).resolve().parent.parent / "assets" / "geosite-cn.srs"

# 覆盖检查清单（0.1.37）：缺一不可，见模块注释。
MUST_HAVE_DOMAINS = [
    "taobao.com",
    "tmall.com",
    "alicdn.com",
    "jd.com",
    "360buyimg.com",
    "baidu.com",
    "bilibili.com",
    "qq.com",
    "163.com",
]


def get(url):
    req = urllib.request.Request(url, headers={"User-Agent": "zhexuexi-client"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read()


def find_sing_box():
    """找一个可用的 sing-box 二进制：环境变量 → PATH → 测试机路径。"""
    for candidate in (
        os.environ.get("SING_BOX"),
        shutil.which("sing-box"),
        "/usr/local/bin/sing-box",
    ):
        if candidate and Path(candidate).is_file() and os.access(candidate, os.X_OK):
            return candidate
    return None


def run(cmd, what):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print(f"{what}失败（exit {r.returncode}）：", file=sys.stderr)
        print(r.stdout, file=sys.stderr)
        print(r.stderr, file=sys.stderr)
        raise SystemExit(1)
    return r


def main():
    sing_box = find_sing_box()
    if sing_box is None:
        print(
            "找不到 sing-box 二进制：PATH 里没有，也不在 /usr/local/bin/sing-box。",
            file=sys.stderr,
        )
        print(
            "去有 sing-box 的机器上跑（测试机 /usr/local/bin/sing-box，1.14.4），"
            "或用环境变量 SING_BOX 指定路径。",
            file=sys.stderr,
        )
        return 1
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
    print(f"geosite-cn.db 已下载：Release {tag}，{len(data)} 字节，SHA-256 {got}")
    with tempfile.TemporaryDirectory(prefix="geosite-cn-") as tmp:
        db_path = Path(tmp) / ASSET
        db_path.write_bytes(data)
        json_path = Path(tmp) / "geosite-cn.json"
        run(
            [
                sing_box,
                "geosite",
                "export",
                EXPORT_CATEGORY,
                "-f",
                str(db_path),
                "-o",
                str(json_path),
            ],
            "sing-box geosite export",
        )
        # 覆盖检查：9 个显式域名必须在表里，缺一个就不写 .srs。
        exported = json.loads(json_path.read_text())
        domains = set()
        for rule in exported.get("rules", []):
            domains.update(rule.get("domain_suffix", []) or [])
            domains.update(rule.get("domain", []) or [])
        print(f"导出域名 {len(domains)} 个")
        missing = [d for d in MUST_HAVE_DOMAINS if d not in domains]
        if missing:
            print(f"覆盖检查失败，表里没有：{', '.join(missing)}", file=sys.stderr)
            print(
                "不要直接写 .srs：先在 singbox_config.dart 里给缺的域名"
                "补显式直连规则，再重跑。",
                file=sys.stderr,
            )
            return 1
        print(f"覆盖检查通过：{len(MUST_HAVE_DOMAINS)} 个显式域名都在表里")
        run(
            [
                sing_box,
                "rule-set",
                "compile",
                "--output",
                str(OUT),
                str(json_path),
            ],
            "sing-box rule-set compile",
        )
    srs = OUT.read_bytes()
    print(f"geosite-cn.srs 已更新：{len(srs)} 字节")
    print(f"SHA-256：{hashlib.sha256(srs).hexdigest()}")
    print(f"写到：{OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
