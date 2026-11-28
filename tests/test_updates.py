"""Release configuration tests; no network, signing key, or Sparkle needed."""
import base64
import importlib.util
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/configure-updates.py"
SPEC = importlib.util.spec_from_file_location("configure_updates", SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
KEY = base64.b64encode(bytes(range(32))).decode()
FEED = "https://updates.test/cowl/appcast.xml"


class UpdateConfigurationTests(unittest.TestCase):
    def test_published_configuration_and_safe_unconfigured_mode(self):
        self.assertFalse(MODULE.validate("", ""))
        with open(ROOT / "app/Info.plist", "rb") as stream:
            info = plistlib.load(stream)
        self.assertEqual(info["SUFeedURL"], "https://github.com/eoleedi/cowl/releases/latest/download/appcast.xml")
        self.assertTrue(MODULE.validate(info["SUFeedURL"], info["SUPublicEDKey"]))
        self.assertTrue(info["SUVerifyUpdateBeforeExtraction"])
        self.assertNotIn("SUEnableAutomaticChecks", info)  # native permission flow
        self.assertFalse(info["SUAutomaticallyUpdate"])

    def test_valid(self):
        self.assertTrue(MODULE.validate(FEED, KEY))

    def test_reject_bad_configuration(self):
        for feed, key in [(FEED, ""), ("", KEY), ("http://updates.test/feed", KEY),
                          ("https://user:secret@updates.test/feed", KEY),
                          ("https://updates.test/feed#fragment", KEY),
                          ("https://updates.test", KEY), ("https://updates.test/a b", KEY),
                          (FEED, "invalid"), (FEED, base64.b64encode(bytes(32)).decode()),
                          (FEED, base64.b64encode(bytes(31)).decode())]:
            with self.subTest(feed=feed, key=key), self.assertRaises(ValueError):
                MODULE.validate(feed, key)

    def test_release_gate_and_overrides(self):
        env = {k: v for k, v in os.environ.items() if not k.startswith("COWL_UPDATE_")}
        env["COWL_REQUIRE_UPDATES"] = "1"
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "Info.plist"
            source = Path(directory) / "Unconfigured.plist"
            source.write_bytes(plistlib.dumps({"SUFeedURL": "", "SUPublicEDKey": ""}))
            command = [sys.executable, str(SCRIPT), str(source), str(output)]
            result = subprocess.run(command, env=env, capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("release blocked", result.stderr)
            self.assertFalse(output.exists())
            env.update(COWL_UPDATE_FEED_URL=FEED, COWL_UPDATE_PUBLIC_ED_KEY=KEY)
            subprocess.run(command, env=env, check=True, capture_output=True)
            with output.open("rb") as stream:
                info = plistlib.load(stream)
            self.assertEqual(info["SUFeedURL"], FEED)
            self.assertEqual(info["SUPublicEDKey"], KEY)


if __name__ == "__main__":
    unittest.main()
