#!/usr/bin/env python3
"""macOS CI 品牌注入（0.1.77）：与 build.yml 里 Windows/Android 的
pwsh 步骤同口径，bash job 用这份 Python 版，避免在 YAML 里抄三遍
正则。五项必填只约束手动表单：全空跳过（push tag 发版用包内
默认值），填一半报错。用法（在 apps/flutter_client 下跑）：

  python3 tool/brand_inject.py --brand-name 哲学系 \
    --remote-config-domain sub.example.com \
    --panel-api-base https://ccpanel.example.com:11111 \
    --config-repo owner/repo --verify-public-key <base64>
"""
import argparse
import base64
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def replace_in(path, pattern, repl, what):
    p = ROOT / path
    s = p.read_text(encoding="utf-8")
    new, n = re.subn(pattern, repl, s)
    if n == 0:
        sys.exit(f"{what}替换失败（{path} 里没找到）")
    p.write_text(new, encoding="utf-8")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--brand-name", default="")
    ap.add_argument("--remote-config-domain", default="")
    ap.add_argument("--panel-api-base", default="")
    ap.add_argument("--config-repo", default="")
    ap.add_argument("--verify-public-key", default="")
    a = ap.parse_args()

    values = [a.brand_name, a.remote_config_domain, a.panel_api_base,
              a.config_repo, a.verify_public_key]
    filled = [v for v in values if v.strip()]
    if not filled:
        print("换品牌跳过：五项全空（push tag 发版），用包内默认值")
        return
    if len(filled) != 5:
        sys.exit("换品牌五项要么全填、要么全空，只填了 %d 项" % len(filled))

    domain = re.sub(r"\s", "", re.sub(r"/.*$", "", re.sub(
        r"^https?://", "", a.remote_config_domain.strip())))
    if not re.fullmatch(r"[A-Za-z0-9.-]+(:[0-9]+)?", domain):
        sys.exit("remote_config_domain 不合法（只要域名，如 sub.example.com）")
    panel = a.panel_api_base.strip().rstrip("/")
    if not re.fullmatch(r"https://[A-Za-z0-9.-]+(:[0-9]+)?", panel):
        sys.exit("panel_api_base 不合法（只要 https://host[:port]）")
    m = re.fullmatch(r"([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)",
                     a.config_repo.strip())
    if not m:
        sys.exit("config_repo 不合法（只要 owner/repo）")
    owner, repo = m.group(1), m.group(2)
    key = a.verify_public_key.strip()
    try:
        key_bytes = base64.b64decode(key, validate=True)
    except Exception:
        sys.exit("verify_public_key 不是合法 base64")
    if len(key_bytes) != 32:
        sys.exit("verify_public_key 解出来不是 32 字节")

    # 品牌名：brand.json + macOS 显示名
    brand_file = ROOT / "assets/brand.json"
    brand = json.loads(brand_file.read_text(encoding="utf-8"))
    brand["brand"]["app_name"] = a.brand_name
    brand_file.write_text(json.dumps(brand, ensure_ascii=False, indent=2),
                          encoding="utf-8")
    replace_in("macos/Runner/Info.plist",
               r"(<key>CFBundleName</key>\s*<string>)[^<]*(</string>)",
               lambda m: m.group(1) + a.brand_name + m.group(2), "macOS 应用名")
    replace_in("macos/Runner/Info.plist",
               r"(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)",
               lambda m: m.group(1) + a.brand_name + m.group(2), "macOS 显示名")
    # PRODUCT_NAME 决定 .app 文件名与可执行文件名（0.1.80 起品牌名），
    # 换品牌跟着换，不写死。
    replace_in("macos/Runner/Configs/AppInfo.xcconfig",
               r"(?m)^(PRODUCT_NAME = ).*$",
               lambda m: m.group(1) + a.brand_name, "macOS PRODUCT_NAME")
    # 远程配置域名 / 面板地址 / Raw 地址
    replace_in("lib/services/remote_config_service.dart",
               r"(workerConfigUrl =\s*')https://cc\.jiankong\.cf(/client-config\.json')",
               lambda m: f"{m.group(1)}https://{domain}{m.group(2)}",
               "远程配置默认地址")
    replace_in("lib/services/remote_config_service.dart",
               r"(bundledPanelApiBase =\s*')https://ccpanel\.jiankong\.cf:11111(')",
               lambda m: f"{m.group(1)}{panel}{m.group(2)}", "面板地址")
    replace_in(
        "lib/services/remote_config_service.dart",
        r"(rawConfigUrl =\s*')https://raw\.githubusercontent\.com/nbbk/zhexuexi-client(/main/client-config\.json')",
        lambda m: f"{m.group(1)}https://raw.githubusercontent.com/{owner}/{repo}{m.group(2)}",
        "GitHub Raw 地址")
    # 更新通道仓库
    replace_in("lib/services/app_update/github_update_source.dart",
               r"(repoOwner =\s*')nbbk(')",
               lambda m: f"{m.group(1)}{owner}{m.group(2)}", "更新通道 owner")
    replace_in("lib/services/app_update/github_update_source.dart",
               r"(repoName =\s*')zhexuexi-client(')",
               lambda m: f"{m.group(1)}{repo}{m.group(2)}", "更新通道 repo")
    # 验签公钥
    replace_in("lib/brand/remote_config_keys.dart",
               r"(remoteConfigPublicKeyBase64 =\s*')[A-Za-z0-9+/=]{44}(')",
               lambda m: f"{m.group(1)}{key}{m.group(2)}", "验签公钥")
    print(f"品牌注入完成：应用名={a.brand_name} 域名={domain} 面板={panel} "
          f"仓库={owner}/{repo} 公钥前8位={key[:8]}…")


if __name__ == "__main__":
    main()
