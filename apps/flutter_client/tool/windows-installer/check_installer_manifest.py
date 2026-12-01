#!/usr/bin/env python3
"""校验 Inno Setup 安装包的文件清单与便携版 zip 内容一致（防漂移）。

安装包与便携版 zip 是同一份文件的一体两面：zip 是 Release 文件夹
原样打的包，安装包是把同一份文件装进用户文件夹。以后哪边漏了
文件、多了文件、版本号写死了，这里都要拦住。

用法：
  python3 check_installer_manifest.py --iss zhexuexi.iss --zip zhexuexi-windows-0.1.35.zip
  python3 check_installer_manifest.py --iss zhexuexi.iss --dir staging/ [--version 0.1.35]

参照文件集：--zip 取 zip 内全部文件条目；--dir 取目录递归全部文件
（相对路径）。CI 编安装包前跑它（--dir 指着 staging/），对不上
就直接失败；沙箱里可用已下载的便携版 zip 跑（--zip）。

校验四项（退出码 0＝通过，1＝失败并打印缺口）：
  1. 参照集里的每个文件都被至少一条 [Files] 覆盖（否则安装包漏文件）；
  2. 每条 [Files] 至少匹配到一个文件（否则是过期引用）；
  3. 参照根目录必须有 哲学系.exe（没它装出来跑不起来）；
  4. 版本号不写死：AppVersion / VersionInfoVersion / OutputBaseFilename
     必须用 {#MyAppVersion}，不许出现 x.y.z 字面量；.iss 里必须有
     MyAppVersion 未定义就报错的守卫（#error）。--version 给了时，
     还核对 OutputBaseFilename 拼出来的安装包名就是
     zhexuexi-windows-<版本>-setup。

通配语义（按 Inno Setup 的 [Files] 惯例）：
  * 只匹配一层目录内的任意字符（不跨 /），? 匹配一个字符；
  recursesubdirs 时掩码对子目录里的文件也生效（按文件名匹配）。
  Excludes 里列出的文件视为“安装包故意不装”——参照集里有它
  就报错（本项目 .iss 不用 Excludes，装的就该和 zip 一模一样）。
"""

import argparse
import fnmatch
import os
import re
import sys
import zipfile

# Windows CI 上 Python 默认用 cp1252 输出，打印中文直接炸
# （UnicodeEncodeError：0.1.35 的 CI 就是这么挂的——校验本身通过了，
# 成功提示一打印就崩，步骤还没跑到 iscc 就失败）。启动时就把
# stdout/stderr 锁成 UTF-8，中文提示与中文文件名都能正常打印。
if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stderr, "reconfigure"):
    sys.stderr.reconfigure(encoding="utf-8", errors="replace")

VERSION_RE = re.compile(r"\d+\.\d+\.\d+")
SETUP_VERSION_KEYS = ("AppVersion", "VersionInfoVersion", "OutputBaseFilename")
EXE_NAME = "哲学系.exe"


def _norm(path):
    """路径归一化：反斜杠转正斜杠、去首尾斜杠、小写（Windows 不区分大小写）。"""
    return path.replace("\\", "/").strip("/").lower()


def parse_iss(text):
    """解析 .iss：返回 {'setup': {key: value}, 'files': [entry]}。

    entry: {'source': str, 'flags': set[str], 'excludes': [str]}。
    只解析 [Setup] 与 [Files] 两段；注释（行首 ;）与空行跳过。
    """
    setup = {}
    files = []
    section = None
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith(";"):
            continue
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1].strip().lower()
            continue
        if section == "setup":
            if "=" in line:
                key, value = line.split("=", 1)
                setup[key.strip()] = value.strip()
        elif section == "files":
            fields = {}
            for part in line.split(";"):
                part = part.strip()
                if not part or ":" not in part:
                    continue
                key, value = part.split(":", 1)
                fields[key.strip().lower()] = value.strip().strip('"')
            if "source" not in fields:
                continue
            files.append({
                "source": fields["source"],
                "flags": {f.strip().lower()
                          for f in fields.get("flags", "").split()
                          if f.strip()},
                "excludes": [e.strip() for e in
                             fields.get("excludes", "").split(",")
                             if e.strip()],
            })
    return {"setup": setup, "files": files, "text": text}


def _glob_match(name, pattern):
    """单层通配匹配：* 不跨 /，? 匹配一个字符（大小写已在外层归一化）。"""
    regex = "".join(
        "[^/]*" if ch == "*" else "[^/]" if ch == "?" else re.escape(ch)
        for ch in pattern
    )
    return re.fullmatch(regex, name) is not None


def _segments_match(path_segments, glob_segments):
    """多段通配匹配：段数一致，每段按 _glob_match。"""
    if len(path_segments) != len(glob_segments):
        return False
    return all(_glob_match(p, g)
               for p, g in zip(path_segments, glob_segments))


def pattern_covers(pattern, recursive, path):
    """一条 [Files] Source 掩码是否覆盖参照文件 path（均为归一化后的相对路径）。

    pattern 的第一段是根目录名（如 staging），调用前已去掉。
    recursive（recursesubdirs）时掩码对子目录里的文件也生效。
    """
    p_segs = [s for s in pattern.split("/") if s]
    f_segs = [s for s in path.split("/") if s]
    if not p_segs or not f_segs:
        return False
    first_wild = next((i for i, s in enumerate(p_segs)
                       if "*" in s or "?" in s), None)
    if first_wild is None:
        return p_segs == f_segs
    base = p_segs[:first_wild]
    glob = p_segs[first_wild:]
    if f_segs[:len(base)] != base:
        return False
    rest = f_segs[len(base):]
    if not rest:
        return False
    if recursive:
        # 掩码按文件名生效：rest 的最后 len(glob) 段与 glob 逐段匹配，
        # 中间多出来的目录层级允许（子目录里的文件也算）。
        if len(rest) < len(glob):
            return False
        return _segments_match(rest[-len(glob):], glob)
    return _segments_match(rest, glob)


def check(iss_text, reference_files, version=None):
    """校验 .iss 与参照文件集，返回问题清单（空表＝通过）。"""
    problems = []
    parsed = parse_iss(iss_text)
    setup, entries = parsed["setup"], parsed["files"]
    ref = sorted({_norm(f) for f in reference_files})
    ref_display = { _norm(f): f for f in reference_files }

    if not entries:
        problems.append("[Files] 段里没有任何 Source 条目")
        return problems

    # 所有 Source 必须共用同一个根目录名（如 staging），它是参照根。
    roots = {_norm(e["source"]).split("/")[0] for e in entries}
    if len(roots) != 1:
        problems.append(
            "[Files] 的 Source 根目录不一致：%s（应共用一个，如 staging）"
            % ", ".join(sorted(roots)))
        return problems
    root = next(iter(roots))
    rel_entries = []
    for e in entries:
        rel = _norm(e["source"])
        rel = rel[len(root):].lstrip("/")
        if not rel:
            problems.append("[Files] 有一条 Source 只有根目录名、没有掩码：%s"
                            % e["source"])
            continue
        rel_entries.append((rel, "recursesubdirs" in e["flags"], e))

    # 1. 每个参照文件都要被覆盖；2. 每条 [Files] 都要匹配到文件。
    matched = {id(e): False for _, _, e in rel_entries}
    for f in ref:
        covered = False
        for rel, recursive, e in rel_entries:
            if pattern_covers(rel, recursive, f):
                if any(pattern_covers(_norm(x).lstrip("/"), recursive, f)
                       for x in e["excludes"]):
                    continue
                covered = True
                matched[id(e)] = True
        if not covered:
            problems.append("安装包漏文件：%s（参照集里有，[Files] 没覆盖）"
                            % ref_display[f])
    for rel, _recursive, e in rel_entries:
        if not matched[id(e)]:
            problems.append("[Files] 没匹配到任何文件（过期引用）：%s"
                            % e["source"])

    # 3. 根目录必须有主 exe。
    if _norm(EXE_NAME) not in ref:
        problems.append("参照集根目录没有 %s（装出来跑不起来）" % EXE_NAME)

    # 4. 版本号不写死。
    if "#error" not in iss_text or "MyAppVersion" not in iss_text:
        problems.append(".iss 缺少 MyAppVersion 未定义就报错的守卫（#error）")
    for key in SETUP_VERSION_KEYS:
        value = setup.get(key)
        if value is None:
            problems.append("[Setup] 缺少 %s" % key)
            continue
        if "{#MyAppVersion}" not in value:
            problems.append("[Setup] %s 没用 {#MyAppVersion}：%s" % (key, value))
        if VERSION_RE.search(value):
            problems.append("[Setup] %s 写死了版本号：%s" % (key, value))
    if version is not None:
        expected = "zhexuexi-windows-{#myappversion}-setup"
        got = _norm(setup.get("OutputBaseFilename", ""))
        if got != expected:
            problems.append(
                "OutputBaseFilename 与版本对不上：现在是 %s，应为 "
                "zhexuexi-windows-{#MyAppVersion}-setup（版本 %s）"
                % (setup.get("OutputBaseFilename"), version))
    return problems


def reference_from_zip(zip_path):
    with zipfile.ZipFile(zip_path) as z:
        return [n for n in z.namelist() if not n.endswith("/")]


def reference_from_dir(dir_path):
    out = []
    for root, _dirs, files in os.walk(dir_path):
        for fn in files:
            out.append(os.path.relpath(os.path.join(root, fn), dir_path))
    return out


def main(argv=None):
    parser = argparse.ArgumentParser(
        description="校验 Inno Setup 安装包清单与便携版 zip 内容一致")
    parser.add_argument("--iss", required=True, help=".iss 文件路径")
    parser.add_argument("--zip", dest="zip_path", default=None,
                        help="便携版 zip 路径（与 --dir 二选一）")
    parser.add_argument("--dir", dest="dir_path", default=None,
                        help="参照目录路径（与 --zip 二选一，如 staging/）")
    parser.add_argument("--version", default=None,
                        help="版本号 x.y.z（核对安装包名时用）")
    args = parser.parse_args(argv)
    if bool(args.zip_path) == bool(args.dir_path):
        parser.error("--zip 与 --dir 必须二选一")
    with open(args.iss, encoding="utf-8-sig") as f:
        iss_text = f.read()
    if args.zip_path:
        ref = reference_from_zip(args.zip_path)
        ref_desc = "zip %s（%d 个文件）" % (args.zip_path, len(ref))
    else:
        ref = reference_from_dir(args.dir_path)
        ref_desc = "目录 %s（%d 个文件）" % (args.dir_path, len(ref))
    problems = check(iss_text, ref, version=args.version)
    if problems:
        print("校验失败：.iss 与%s对不上" % ref_desc)
        for p in problems:
            print("  - %s" % p)
        return 1
    print("校验通过：.iss 的 [Files] 与%s一致（%d 个文件全覆盖，无过期引用，版本号未写死）"
          % (ref_desc, len(ref)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
