#!/usr/bin/env python3
"""check_installer_manifest.py 的单测（沙箱可跑，无需 Windows/iscc）。

跑法（在 tool/windows-installer/ 下）：
  python3 -m unittest test_check_installer_manifest -v
"""

import os
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import check_installer_manifest as m

ISS_OK = """\
[Setup]
AppId={{93ACA344-5FD2-4326-A486-CC6D6EE9C785}
AppName=哲学系
AppVersion={#MyAppVersion}
VersionInfoVersion={#MyAppVersion}
OutputBaseFilename=zhexuexi-windows-{#MyAppVersion}-setup

[Files]
Source: "staging\\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
"""

ISS_GUARD = '#if !Defined(MyAppVersion)\n  #error "MyAppVersion 未定义"\n#endif\n'

FILES = [
    "哲学系.exe",
    "flutter_windows.dll",
    "data/icudtl.dat",
    "data/flutter_assets/AssetManifest.json",
    "data/flutter_assets/fonts/MaterialIcons-Regular.otf",
]


class TestCheck(unittest.TestCase):
    def test_recursive_wildcard_covers_all(self):
        self.assertEqual(m.check(ISS_GUARD + ISS_OK, FILES), [])

    def test_missing_file_reported(self):
        # 只装 exe：其余文件都没覆盖，要报漏文件。
        iss = ISS_GUARD + ISS_OK.replace(
            'Source: "staging\\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs',
            'Source: "staging\\*.exe"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs')
        problems = m.check(iss, FILES)
        self.assertTrue(any("漏文件" in p and "flutter_windows.dll" in p
                            for p in problems), problems)

    def test_stale_pattern_reported(self):
        iss = ISS_GUARD + ISS_OK + (
            'Source: "staging\\*.pdb"; DestDir: "{app}"; '
            'Flags: ignoreversion recursesubdirs\n')
        problems = m.check(iss, FILES)
        self.assertTrue(any("过期引用" in p and "*.pdb" in p
                            for p in problems), problems)

    def test_non_recursive_does_not_cover_subdir(self):
        # 去掉 recursesubdirs：data/ 下的文件不再被覆盖。
        iss = ISS_GUARD + ISS_OK.replace(" recursesubdirs", "")
        problems = m.check(iss, FILES)
        self.assertTrue(any("漏文件" in p and "data/icudtl.dat" in p
                            for p in problems), problems)

    def test_exe_missing_rejected(self):
        problems = m.check(ISS_GUARD + ISS_OK,
                           [f for f in FILES if f != "哲学系.exe"])
        self.assertTrue(any("哲学系.exe" in p for p in problems), problems)

    def test_hardcoded_version_rejected(self):
        iss = ISS_GUARD + ISS_OK.replace(
            "AppVersion={#MyAppVersion}", "AppVersion=0.1.35")
        problems = m.check(iss, FILES)
        self.assertTrue(any("写死了版本号" in p for p in problems), problems)

    def test_missing_version_guard_rejected(self):
        problems = m.check(ISS_OK, FILES)  # 没拼 ISS_GUARD
        self.assertTrue(any("守卫" in p for p in problems), problems)

    def test_output_name_checked_against_version(self):
        self.assertEqual(
            m.check(ISS_GUARD + ISS_OK, FILES, version="0.1.35"), [])
        iss = ISS_GUARD + ISS_OK.replace(
            "zhexuexi-windows-{#MyAppVersion}-setup",
            "zhexuexi-windows-{#MyAppVersion}-installer")
        problems = m.check(iss, FILES, version="0.1.35")
        self.assertTrue(any("对不上" in p for p in problems), problems)

    def test_zip_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            zpath = os.path.join(tmp, "portable.zip")
            with zipfile.ZipFile(zpath, "w") as z:
                for f in FILES:
                    z.writestr(f, b"x")
            ref = m.reference_from_zip(zpath)
            self.assertEqual(len(ref), len(FILES))
            self.assertEqual(m.check(ISS_GUARD + ISS_OK, ref), [])
            # 只装 exe 的 .iss 对上同一个 zip：其余文件都要报漏文件
            #（递归 * 通配符本身会盖住一切，所以这里换掩码来测缺口）。
            iss_exe_only = ISS_GUARD + ISS_OK.replace(
                'Source: "staging\\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs',
                'Source: "staging\\*.exe"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs')
            problems = m.check(iss_exe_only, ref)
            self.assertTrue(any("漏文件" in p and "flutter_windows.dll" in p
                                for p in problems), problems)

    def test_dir_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            for f in FILES:
                p = os.path.join(tmp, f)
                os.makedirs(os.path.dirname(p), exist_ok=True)
                with open(p, "wb") as fh:
                    fh.write(b"x")
            ref = m.reference_from_dir(tmp)
            self.assertEqual(len(ref), len(FILES))
            self.assertEqual(m.check(ISS_GUARD + ISS_OK, ref), [])

    def test_excludes_reported_as_missing(self):
        iss = ISS_GUARD + ISS_OK.replace(
            'Flags: ignoreversion recursesubdirs createallsubdirs',
            'Flags: ignoreversion recursesubdirs createallsubdirs; Excludes: "*.dll"')
        problems = m.check(iss, FILES)
        self.assertTrue(any("漏文件" in p and "flutter_windows.dll" in p
                            for p in problems), problems)

    def test_inconsistent_source_roots_rejected(self):
        iss = ISS_GUARD + ISS_OK + (
            'Source: "other\\*"; DestDir: "{app}"; Flags: recursesubdirs\n')
        problems = m.check(iss, FILES)
        self.assertTrue(any("根目录不一致" in p for p in problems), problems)


if __name__ == "__main__":
    unittest.main()
