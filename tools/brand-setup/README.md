# 换品牌密钥生成工具（0.1.37）

给第一次部署的新人用的：生成一套全新的品牌密钥——远程配置 Ed25519
密钥对＋Android release keystore＋随机密码。里面没有任何已有部署的
凭证，生成的全是新的。

## 先装好

- `openssl` 命令行（Ed25519 密钥对用它生成）。
- JDK 17+（`keytool` 随 JDK 来；只装 JRE 没有 keytool，跑不起来）。

两个缺一不可：脚本开头先检查，缺了直接退出，不会先生成一半再炸。

## 用法

在仓库根目录下跑：

```bash
python3 tools/brand-setup/generate-brand-keys.py --out brand-keys
```

在 `brand-keys/` 里生成：

| 文件 | 用途 |
| --- | --- |
| `remote-config-private-key.pem`（权限 600） | 远程配置签名私钥，只放离线处，绝不进仓库、不发给别人 |
| `remote-config-public-key.txt` | 公钥 base64（44 字符）→ 打包表单的 `verify_public_key` |
| `zhexuexi-release.keystore` | Android release keystore（别名 `zhexuexi`）→ base64 后填 Secrets `ANDROID_KEYSTORE_BASE64` |
| `keystore-password.txt`（权限 600） | store 密码与 key 密码（同一个）→ Secrets `ANDROID_KEYSTORE_PASSWORD` 与 `ANDROID_KEY_PASSWORD` 两项填同一个值 |
| `README.txt` | 每一项填到哪里（Secrets 还是表单） |

输出目录已存在且非空时直接退出（不覆盖、不混进旧密钥；想重生成就换个新目录名）。

## 千万别干的事

- **已有部署不要跑这个工具换 keystore**：换了签名，老用户在客户端里升不了级，只能手动重装。这个工具只给第一次部署的新人。
- 私钥与密码只给部署者本人：不要贴到聊天里、不要进仓库、不要发给别人。私钥丢了就再也签不了配置，只能换公钥重打包。
- 公钥不保密，但填错了客户端验签全失败、远程配置拉不到；表单里 `verify_public_key` 填的就是 `remote-config-public-key.txt` 里的值，原样复制。

## 后续步骤

1. 按 `brand-keys/README.txt` 把五项填进 Secrets 与打包表单；
2. 用这把私钥签远程配置：`tools/remote-config/sign.py sign --key brand-keys/remote-config-private-key.pem --config payload.json --out client-config.json`（用法见 `tools/remote-config/README.md`）；
3. 换品牌完整流程见 `docs/github-manual-build.md` 的换品牌一节。
