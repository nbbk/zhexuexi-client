# 上游源码与备份（sing-box / utls）

> 客户端打补丁的 sing-box 核心（`1.14.4-patched`）构建时要拉两份上游源码。
> 为防上游删库，两份源码都已 fork 到自家账号，并以 git submodule 内联进本仓库。
> 两份补丁本身已在仓内（`tool/sing-box-patches/`），不另 fork。

## 一览：每份东西用的哪个上游项目仓库

| 东西 | 上游项目仓库 | 我们用的 fork | 钉的版本 | 钉的 commit |
|---|---|---|---|---|
| sing-box 源码 | [SagerNet/sing-box](https://github.com/SagerNet/sing-box) | [nbbk/sing-box](https://github.com/nbbk/sing-box) | `v1.14.4` | `c005f35300ce76427dc285481ec5695f5b179cd2` |
| utls（sing-box 的依赖） | [metacubex/utls](https://github.com/metacubex/utls) | [nbbk/utls](https://github.com/nbbk/utls) | `v1.8.7` | `f7d52c22f3a8d2f510ad1470f75cb6c3fe26aa37` |
| 两份补丁 | [Tunl](https://github.com/dbelokursky/tunl)（`packaging/sing-box/`） | 不 fork，已在仓内 `tool/sing-box-patches/` | —（对应上面两个版本） | `reality-xray.patch` / `utls-presets.patch` |

补丁内容见 `tool/sing-box-patches/README.md`（两份补丁须与
`~/workspace/libbox-patch/patches/` 里的同名文件逐字节一致）。

## 为什么 fork

- 构建依赖上游仓库存在：Windows CI 要下载源码 tarball，libbox 构建也要源码。
  上游删库/改名/断网都会让构建断掉；fork 到自家账号就是备份。
- 旧的 `nbbk/sing-box_mod`（2024 年的 fork，只有一个 `dev-next` 分支、0 个 tag、
  没有 `v1.14.4`）当备份没用，已删；现在用的 `nbbk/sing-box` 是 2026-11-29
  新 fork 的（全部分支都复制了）。

## 内联方式：git submodule

- `tool/sing-box-src` → `https://github.com/nbbk/sing-box`，钉在 `v1.14.4`
- `tool/utls-src` → `https://github.com/nbbk/utls`，钉在 `v1.8.7`
- 清单在仓库根目录的 `.gitmodules`。

注意：本仓库推仓走 Git Data API（`push-0xx.py`），submodule 在树里是
mode `160000` 的 gitlink 条目（`type: commit`），由推仓脚本显式写入，
不经过 `git submodule` 命令。本机 kit 不是 git 仓，submodule 目录在 kit
里不存在，属正常——要拉源码用 `git clone --recurse-submodules` 或
`git submodule update --init`。

## 构建时源码从哪来

- **Windows CI**（`.github/workflows/build.yml` 的 Windows job）：
  从 fork 的 tag tarball 下载，不再走上游地址：
  - `https://github.com/nbbk/sing-box/archive/refs/tags/v1.14.4.tar.gz`
  - `https://github.com/nbbk/utls/archive/refs/tags/v1.8.7.tar.gz`
- **Android libbox**（`tools/build-patched-libbox.sh`）：用本地
  `~/workspace/libbox-patch/` 下的源码（`sing-box-1.14.4/` 与 `work/utls/`），
  与 fork 的 `v1.14.4` / `v1.8.7` 同版本；脚本本身不从网上拉源码。

## fork tarball 与上游一致（2026-11-29 核实）

fork 的 tarball 与上游同版本 tarball 逐字节一致（大小与 SHA-256 都相同），
CI 改走 fork 不改变构建输入：

| tarball | SHA-256 |
|---|---|
| sing-box `v1.14.4` | `0958ccd23b1ea9a141d715d15478b1e040fd04bcca19d8ff5529636b1b753e18` |
| utls `v1.8.7` | `dc448f808bbcdf49cce5ff09d3ec156988da43a3bd503fe1093133d333cb8f8d` |

## 改钉版本 / 同步 fork 时要一起改的地方

1. fork 页点 Sync fork（或本地 fetch 上游后推到 fork）；
2. submodule 钉的 commit（`.gitmodules` 不记 commit，钉点在树里的 gitlink 条目，
   改版时由推仓脚本的 `GITLINKS` 一起更新）；
3. 本文件的一览表（版本＋commit）与 tarball SHA-256；
4. Windows CI 里的 tarball URL；
5. 补丁在对应源码上重跑 `git apply --check`，贴不上就按 Tunl 的 Bump 流程 rebase。
