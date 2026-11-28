"""Release metadata checks; no hardware access or network requests."""
import pathlib
import plistlib
import re
import shutil
import struct
import subprocess
import tarfile
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class ReleaseTests(unittest.TestCase):
    def test_app_identity_and_version(self):
        with (ROOT / "app/Info.plist").open("rb") as file:
            info = plistlib.load(file)
        self.assertEqual(info["CFBundleIdentifier"], "com.eoleedi.cowl")
        for key in ["CFBundleName", "CFBundleDisplayName", "CFBundleExecutable"]:
            self.assertEqual(info[key], "Cowl")
        self.assertEqual(info["CFBundleShortVersionString"], (ROOT / "version.txt").read_text().strip())
        self.assertEqual(info["CFBundleVersion"], "1")
        cli = (ROOT / "cowl.swift").read_text()
        self.assertIn('print("cowl ' + info["CFBundleShortVersionString"] + '")', cli)

    def test_readme_icon_is_committed_source_asset(self):
        readme = (ROOT / "README.md").read_text()
        match = re.search(r'<img src="([^"]+)"', readme)
        self.assertIsNotNone(match)
        icon = ROOT / match.group(1)
        data = icon.read_bytes()
        self.assertEqual(data[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">II", data[16:24]), (256, 256))

    def test_approved_slogan(self):
        slogan = "Hide unwanted monitor audio outputs from your Mac's audio menu"
        self.assertIn(slogan, (ROOT / "README.md").read_text())
        self.assertIn(slogan, (ROOT / "app/main.swift").read_text())

    def test_homebrew_definitions_live_in_separate_tap(self):
        self.assertEqual(list(ROOT.rglob("*.rb")), [])

    def test_legacy_lock_remains_shared(self):
        legacy = "Library/Application Support/hide-monitor-audio"
        self.assertIn(legacy, (ROOT / "cowl.swift").read_text())
        self.assertIn(legacy + "/watcher.lock", (ROOT / "app/main.swift").read_text())

    def test_cli_and_app_share_new_preferences(self):
        for source in ["cowl.swift", "app/main.swift"]:
            self.assertIn(".config/cowl/config.json", (ROOT / source).read_text())

    def test_source_archive_excludes_personal_and_build_files(self):
        with tempfile.TemporaryDirectory(prefix="cowl-source-test-") as temp:
            source = pathlib.Path(temp)
            for name in ["cowl.swift", "cowl.sh", "config.example.json", "README.md",
                         "LICENSE", "CHANGELOG.md", "CONTRIBUTING.md", "app",
                         "scripts", "tests", ".github", ".gitignore",
                         "version.txt", "release-please-config.json", ".release-please-manifest.json"]:
                path = ROOT / name
                if path.is_dir():
                    shutil.copytree(path, source / name)
                else:
                    shutil.copy2(path, source / name)
            (source / "config.json").write_text("personal preferences")
            (source / ".env").write_text("a private credential")
            (source / "dist").mkdir()
            (source / "dist/private-key").write_text("secret key")
            cache = source / "tests/__pycache__"
            cache.mkdir(exist_ok=True)
            (cache / "fake.pyc").write_bytes(b"bytecode")
            subprocess.run(["bash", "scripts/build-source.sh"], cwd=source,
                           check=True, capture_output=True, text=True)
            version = (source / "version.txt").read_text().strip()
            with tarfile.open(source / f"dist/cowl-{version}.tar.gz") as archive:
                names = archive.getnames()
            self.assertIn("config.example.json", names)
            icon = re.search(r'<img src="([^"]+)"', (source / "README.md").read_text()).group(1)
            self.assertIn(icon, names)
            self.assertNotIn("config.json", names)
            self.assertNotIn(".env", names)
            self.assertFalse(any(name.startswith("dist/") for name in names))
            self.assertFalse(any("__pycache__" in name for name in names))


if __name__ == "__main__":
    unittest.main()
