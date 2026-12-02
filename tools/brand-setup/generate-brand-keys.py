#!/usr/bin/env python3
"""给新部署者生成一套全新的品牌密钥（0.1.37 换品牌工具）。

生成什么（全部是新的，里面没有任何已有部署的凭证）：
1. Ed25519 密钥对（openssl）：私钥自己保管（绝不进仓库、不发给别人），
   公钥 base64 填打包表单的 verify_public_key；
2. Android release keystore（keytool）：别名 zhexuexi，store 密码与
   key 密码是同一个随机密码，填 Secrets 的 ANDROID_KEYSTORE_PASSWORD
   与 ANDROID_KEY_PASSWORD；keystore 文件 base64 填
   ANDROID_KEYSTORE_BASE64，别名填 ANDROID_KEY_ALIAS。

为什么要这个工具：换品牌打包时 build.yml 的五项必填里
verify_public_key 必须填新部署者自己的公钥（填别人的，客户端验签
全失败、远程配置拉不到）；keystore 也必须用自己的（换了签名，老用户
在客户端里升不了级——所以已有部署绝不能跑这个工具换 keystore，
这个工具只给第一次部署的新人用）。

只依赖 Python 标准库 + openssl + keytool 命令行（不引第三方包）。
keytool 随 JDK 来：本机没有时先装 JDK 17（或去有 JDK 的机器上跑），
不要用 JRE（没有 keytool）。

用法（在仓库根目录下跑）：
    python3 tools/brand-setup/generate-brand-keys.py --out brand-keys

会在 brand-keys/ 里生成：
    remote-config-private-key.pem   Ed25519 私钥（权限 600，只放离线处）
    remote-config-public-key.txt    公钥 base64（填表单 verify_public_key）
    zhexuexi-release.keystore       Android release keystore
    keystore-password.txt           store 密码与 key 密码（同一个，权限 600）
    README.txt                      每一项填到哪里（Secrets 还是表单）

输出目录已存在且非空时直接退出（不覆盖、不混进旧密钥；想重生成就
换个新目录名）。打印的值只给操作者本人看，不要贴到聊天里、不要进仓库。
"""
import argparse
import base64
import os
import secrets
import string
import subprocess
import sys
from pathlib import Path

# Ed25519 SubjectPublicKeyInfo 的 DER 前缀（与 tools/remote-config/sign.py
# 同款：openssl pkey -pubout -outform DER 的前 12 字节，后面跟 32 字节
# 原始公钥）。
SPKI_PREFIX = bytes.fromhex('302a300506032b6570032100')

KEY_ALIAS = 'zhexuexi'


def run(cmd, what):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print(f'{what}失败（exit {r.returncode}）：', file=sys.stderr)
        print(r.stdout, file=sys.stderr)
        print(r.stderr, file=sys.stderr)
        raise SystemExit(1)
    return r


def random_password(length=32):
    alphabet = string.ascii_letters + string.digits
    return ''.join(secrets.choice(alphabet) for _ in range(length))


def main():
    parser = argparse.ArgumentParser(description='生成一套全新的品牌密钥')
    parser.add_argument(
        '--out',
        required=True,
        help='输出目录（不存在或为空才写，如 brand-keys）',
    )
    args = parser.parse_args()
    # 前置检查：两个外部命令缺一不可，缺了直接退出（不要先生成一半再炸，
    # 留下半套密钥目录）。keytool 随 JDK 来，没有就装 JDK 17+。
    import shutil

    for tool in ('openssl', 'keytool'):
        if shutil.which(tool) is None:
            print(f'找不到 {tool}：', file=sys.stderr)
            if tool == 'keytool':
                print('keytool 随 JDK 来，先装 JDK 17+（不要只装 JRE），'
                      '或去有 JDK 的机器上跑。', file=sys.stderr)
            else:
                print('先装 openssl 命令行。', file=sys.stderr)
            return 1
    out = Path(args.out)
    if out.exists() and any(out.iterdir()):
        print(f'输出目录 {out} 已存在且非空，不覆盖（想重生成就换个新目录名）。',
              file=sys.stderr)
        return 1
    out.mkdir(parents=True, exist_ok=True)

    # 1. Ed25519 密钥对（openssl）。
    private_path = out / 'remote-config-private-key.pem'
    run(['openssl', 'genpkey', '-algorithm', 'ed25519',
         '-out', str(private_path)], 'openssl 生成 Ed25519 私钥')
    os.chmod(private_path, 0o600)
    # DER 是二进制，用 capture_output 二进制模式取（不要 text=True，
    # 解码会炸）。
    proc = subprocess.run(
        ['openssl', 'pkey', '-in', str(private_path),
         '-pubout', '-outform', 'DER'],
        capture_output=True,
    )
    if proc.returncode != 0:
        print('openssl 导出公钥失败', file=sys.stderr)
        return 1
    der = proc.stdout
    if len(der) != 44 or der[:12] != SPKI_PREFIX:
        print('公钥 DER 格式不对，openssl 版本可能不认 Ed25519', file=sys.stderr)
        return 1
    public_b64 = base64.b64encode(der[12:]).decode()
    (out / 'remote-config-public-key.txt').write_text(public_b64 + '\n')

    # 2. Android release keystore（keytool，随 JDK 来）。
    keystore_path = out / 'zhexuexi-release.keystore'
    password = random_password()
    run([
        'keytool', '-genkeypair',
        '-keystore', str(keystore_path),
        '-alias', KEY_ALIAS,
        '-keyalg', 'RSA', '-keysize', '2048',
        '-validity', '10000',
        '-storepass', password,
        '-keypass', password,
        '-dname', 'CN=zhexuexi, OU=zhexuexi, O=zhexuexi, L=Unknown, ST=Unknown, C=CN',
        '-storetype', 'PKCS12',
    ], 'keytool 生成 keystore')
    pw_path = out / 'keystore-password.txt'
    pw_path.write_text(password + '\n')
    os.chmod(pw_path, 0o600)

    readme = f"""新品牌密钥（{out}，只给部署者本人，不要进仓库、不要发给别人）

1. 远程配置 Ed25519 密钥对
   私钥：remote-config-private-key.pem（权限 600，只放离线处；丢了就
         再也签不了配置，只能换公钥重打包）
   公钥：remote-config-public-key.txt（base64，44 字符）
         → 打包表单 verify_public_key 填这个值
         → 远程配置签名用 tools/remote-config/sign.py + 这把私钥

2. Android release keystore
   文件：zhexuexi-release.keystore（别名 {KEY_ALIAS}）
         → base64 后填 Secrets ANDROID_KEYSTORE_BASE64
   密码：keystore-password.txt（store 密码与 key 密码是同一个）
         → Secrets ANDROID_KEYSTORE_PASSWORD 与 ANDROID_KEY_PASSWORD
           两项填同一个值
   别名：{KEY_ALIAS}
         → Secrets ANDROID_KEY_ALIAS 填 {KEY_ALIAS}

注意：keystore 与密码一旦用来发过正式版就不能换（换了签名，老用户
在客户端里升不了级）。这套密钥只给第一次部署的新人；已有部署不要跑
这个工具。
"""
    (out / 'README.txt').write_text(readme, encoding='utf-8')

    print(f'已生成到：{out}')
    print(f'公钥 base64（填表单 verify_public_key）：{public_b64}')
    print(f'keystore 密码（填 Secrets 两项密码）：{password}')
    print('私钥与密码只给部署者本人，不要贴到聊天里、不要进仓库。')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
