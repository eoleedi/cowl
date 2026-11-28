"""Exercise bundle assembly with mocked compiler/signing and no network or hardware."""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform == "darwin", "macOS bundle tools required")
class BuildAppTests(unittest.TestCase):
    def test_resource_changes_and_failed_build_preserve_previous_output(self):
        with tempfile.TemporaryDirectory(prefix="cowl-build-test-") as directory:
            root = pathlib.Path(directory)
            for folder in ["scripts", "app/Assets", "bin", "sparkle/Sparkle.framework"]:
                (root / folder).mkdir(parents=True)
            for name in ["build-app.sh", "configure-updates.py"]:
                shutil.copy2(ROOT / "scripts" / name, root / "scripts" / name)
            shutil.copy2(ROOT / "app/Info.plist", root / "app/Info.plist")
            (root / "LICENSE").write_text("project license")
            (root / "sparkle/LICENSE").write_text("Sparkle license")
            (root / "sparkle/Sparkle.framework/placeholder").write_text("framework")
            for name in ["cowl.swift", "app/main.swift", "scripts/generate-icon.swift"]:
                (root / name).write_text("// mocked compiler input")

            def executable(path, text):
                path.write_text(text)
                path.chmod(0o755)

            executable(root / "scripts/fetch-sparkle.sh", '#!/bin/bash\necho "$(dirname "$0")/../sparkle"\n')
            executable(root / "scripts/sign-sparkle.sh", "#!/bin/bash\nexit 0\n")
            executable(root / "bin/uname", "#!/bin/bash\necho arm64\n")
            executable(root / "bin/codesign", "#!/bin/bash\nexit 0\n")
            mock_tool = """#!/usr/bin/env python3
import pathlib, sys
args = sys.argv[1:]
if args[0] == 'swift':
    pathlib.Path(args[2], 'AppIcon.iconset').mkdir(parents=True)
else:
    pathlib.Path(args[args.index('-o') + 1]).write_bytes(b'compiled')
"""
            executable(root / "bin/xcrun", mock_tool)
            executable(root / "bin/iconutil", mock_tool)
            env = dict(os.environ, PATH=str(root / "bin") + os.pathsep + os.environ["PATH"])
            env.pop("APP_SIGN_IDENTITY", None)
            env.pop("COWL_REQUIRE_UPDATES", None)
            env.pop("COWL_UPDATE_FEED_URL", None)
            env.pop("COWL_UPDATE_PUBLIC_ED_KEY", None)

            def build():
                return subprocess.run(["bash", "scripts/build-app.sh"], cwd=root, env=env,
                                      capture_output=True, text=True, timeout=30)

            assets = root / "app/Assets"
            (assets / "old.svg").write_text("old asset")
            result = build()
            self.assertEqual(result.returncode, 0, result.stderr)
            resources = root / "dist/Cowl.app/Contents/Resources"
            self.assertTrue((resources / "old.svg").exists(),
                            f"{result.stdout}\n{result.stderr}\nBundle: {list((root / 'dist').rglob('*'))}")
            self.assertTrue((resources / "LICENSE").exists())
            self.assertTrue((resources / "Sparkle-LICENSE.txt").exists())
            (assets / "old.svg").rename(assets / "renamed asset.svg")
            result = build()
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertFalse((resources / "old.svg").exists())
            self.assertEqual((resources / "renamed asset.svg").read_text(), "old asset")
            archive = next((root / "dist").glob("Cowl-*.zip"))
            previous_archive = archive.read_bytes()
            (root / "LICENSE").unlink()
            result = build()
            self.assertNotEqual(result.returncode, 0, "Required license must not be silently skipped")
            self.assertEqual(archive.read_bytes(), previous_archive)
            self.assertTrue((resources / "renamed asset.svg").exists())
            self.assertFalse(list((root / "dist").glob(".cowl-build.*")))


if __name__ == "__main__":
    unittest.main()
