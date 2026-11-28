"""CLI regression tests. Uses temporary preferences; never applies an override."""
import json
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class CLITests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.TemporaryDirectory(prefix="cowl-tests-")
        cls.binary = pathlib.Path(cls.build.name) / "cowl"
        subprocess.run([
            "xcrun", "swiftc", "-warnings-as-errors",
            "-framework", "Foundation", "-framework", "IOKit",
            "-framework", "CoreGraphics", str(ROOT / "cowl.swift"),
            "-o", str(cls.binary),
        ], check=True)
        subprocess.run(["codesign", "--force", "--sign", "-", str(cls.binary)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.build.cleanup()

    def run_cli(self, *args, input=None):
        return subprocess.run([str(self.binary), *args], input=input, text=True,
                              capture_output=True, timeout=15)

    def config(self, directory, displays=None):
        path = pathlib.Path(directory) / "config.json"
        path.write_text(json.dumps({"scan_interval_seconds": 3,
                                    "displays": [] if displays is None else displays}))
        return path

    def test_self_test(self):
        result = self.run_cli("--self-test")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Self-tests passed", result.stdout)

    def test_help_and_version_need_no_config(self):
        self.assertIn("--setup", self.run_cli("--help").stdout)
        version = (ROOT / "version.txt").read_text().strip()
        self.assertEqual(self.run_cli("--version").stdout, f"cowl {version}\n")

    def test_missing_config_offers_setup(self):
        result = self.run_cli("--config", "/nonexistent/cowl/config.json")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("--setup", result.stderr)

    def test_empty_selection_is_valid(self):
        with tempfile.TemporaryDirectory() as directory:
            path = self.config(directory)
            result = self.run_cli("--validate", "--config", str(path))
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_validation_rejects_invalid_rules(self):
        cases = [
            [{"name": "A", "strip_audio": True}, {"name": "A", "strip_audio": True}],
            [{"name": "A", "strip_audio": False}],
            [{"name": "A"}],
            [{"name": "A", "strip_audio": True, "hidden": "false"}],
            [{"name": "A", "strip_audio": True, "hidden": 0}],
            [{"name": "A", "strip_audio": True, "hidden": False}, {"name": "A", "strip_audio": True}],
        ]
        with tempfile.TemporaryDirectory() as directory:
            for displays in cases:
                path = self.config(directory, displays)
                self.assertNotEqual(self.run_cli("--validate", "--config", str(path)).returncode, 0)

    def test_saved_show_entries_and_default_are_valid(self):
        with tempfile.TemporaryDirectory() as directory:
            path = self.config(directory, [{"name": "A", "strip_audio": True, "hidden": False}])
            value = json.loads(path.read_text())
            value["default_hide_new_monitors"] = False
            path.write_text(json.dumps(value))
            result = self.run_cli("--validate", "--config", str(path))
            self.assertEqual(result.returncode, 0, result.stderr)
            value["default_hide_new_monitors"] = "false"
            path.write_text(json.dumps(value))
            self.assertNotEqual(self.run_cli("--validate", "--config", str(path)).returncode, 0)

    def test_simplified_schema_validation(self):
        with tempfile.TemporaryDirectory() as directory:
            path = self.config(directory, [{"name": "A", "hide_audio": True}, {"name": "B", "hide_audio": False}])
            original = path.read_bytes()
            result = self.run_cli("--validate", "--config", str(path))
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(path.read_bytes(), original, "Validation must not rewrite preferences")
            for entry in [
                {"name": "A", "hide_audio": "false"},
                {"name": "A", "hide_audio": 1},
                {"name": "A", "hide_audio": None},
                {"name": "A", "hide_audio": True, "hidden": False},
                {"name": "A", "hide_audio": True, "strip_audio": True},
                {"name": "A", "hide_audio": False, "edid_file": ""},
            ]:
                with self.subTest(entry=entry):
                    path = self.config(directory, [entry])
                    self.assertNotEqual(self.run_cli("--validate", "--config", str(path)).returncode, 0)
            for value in [False, 0, -1, "3"]:
                value_config = {"displays": [], "scan_interval_seconds": value}
                path.write_text(json.dumps(value_config))
                self.assertNotEqual(self.run_cli("--validate", "--config", str(path)).returncode, 0)
            for ignored in [["A"], ["B", "B"], [""], "A", [1]]:
                path.write_text(json.dumps({"displays": [{"name": "A", "hide_audio": True}], "ignored_monitors": ignored}))
                self.assertNotEqual(self.run_cli("--validate", "--config", str(path)).returncode, 0)

    def test_setup_migrates_legacy_preferences_with_backup(self):
        with tempfile.TemporaryDirectory() as directory:
            path = self.config(directory, [{"name": "Offline Test Monitor", "strip_audio": True, "hidden": False}])
            original = path.read_bytes()
            self.assertEqual(self.run_cli("--validate", "--config", str(path)).returncode, 0)
            self.assertEqual(path.read_bytes(), original)
            result = self.run_cli("--setup", "--config", str(path), input="all\ny\n")
            self.assertEqual(result.returncode, 0, result.stderr)
            entries = json.loads(path.read_text())["displays"]
            self.assertIn({"name": "Offline Test Monitor", "hide_audio": True}, entries)
            self.assertTrue(all("hidden" not in entry and "strip_audio" not in entry for entry in entries))
            self.assertEqual(next(path.parent.glob("config.json.backup-*")).read_bytes(), original)
            self.assertEqual(self.run_cli("--validate", "--config", str(path)).returncode, 0)

    def test_custom_edid_schema_and_legacy_migration(self):
        with tempfile.TemporaryDirectory() as directory:
            edid = bytearray(128)
            edid[:8] = bytes([0, 255, 255, 255, 255, 255, 255, 0])
            edid[54:59] = bytes([0, 0, 0, 252, 0])
            edid[59:72] = b"EDID Test\n   "
            edid[127] = (-sum(edid[:127])) % 256
            custom = pathlib.Path(directory) / "custom.bin"
            custom.write_bytes(edid)
            for enabled in [True, False]:
                path = self.config(directory, [{"name": "EDID Test", "hide_audio": enabled, "edid_file": "custom.bin"}])
                result = self.run_cli("--validate", "--config", str(path))
                self.assertEqual(result.returncode, 0, result.stderr)
            path = self.config(directory, [{"name": "EDID Test", "edid_file": "custom.bin", "hidden": False}])
            original = path.read_bytes()
            result = self.run_cli("--setup", "--config", str(path), input="all\ny\n")
            self.assertEqual(result.returncode, 0, result.stderr)
            entries = json.loads(path.read_text())["displays"]
            self.assertIn({"name": "EDID Test", "hide_audio": True, "edid_file": "custom.bin"}, entries)
            self.assertEqual(next(path.parent.glob("config.json.backup-*")).read_bytes(), original)
            self.assertEqual(custom.read_bytes(), edid, "Migration must never modify custom EDID bytes")
            self.assertEqual(self.run_cli("--validate", "--config", str(path)).returncode, 0)

    def test_setup_does_not_replace_invalid_config(self):
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "config.json"
            path.write_text("not json")
            result = self.run_cli("--setup", "--config", str(path), input="1\ny\n")
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(path.read_text(), "not json")

    def test_legacy_arguments_are_rejected(self):
        for arg in ["--apply", "config.json", "--unknown", "--config"]:
            self.assertNotEqual(self.run_cli(arg).returncode, 0)

    def test_setup_can_clear_selection_and_preserve_other_settings(self):
        with tempfile.TemporaryDirectory() as directory:
            path = self.config(directory, [{"name": "Offline Test Monitor", "strip_audio": True}])
            original = path.read_text()
            result = self.run_cli("--setup", "--config", str(path), input="none\ny\n")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(json.loads(path.read_text()), {"scan_interval_seconds": 3, "displays": []})
            backups = list(path.parent.glob("config.json.backup-*"))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_text(), original)

    def test_setup_cancel_preserves_selection(self):
        with tempfile.TemporaryDirectory() as directory:
            path = self.config(directory, [{"name": "Offline Test Monitor", "strip_audio": True}])
            original = path.read_text()
            result = self.run_cli("--setup", "--config", str(path), input="none\nn\n")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(path.read_text(), original)

    def test_native_menu_layout(self):
        binary = pathlib.Path(self.build.name) / "menu-tests"
        subprocess.run([
            "xcrun", "swiftc", "-warnings-as-errors", "-parse-as-library", "-D", "COWL_TESTS",
            "-framework", "AppKit", "-framework", "ServiceManagement",
            str(ROOT / "app/main.swift"), str(ROOT / "tests/test_menu.swift"), "-o", str(binary),
        ], check=True)
        result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Menu layout tests passed", result.stdout)

    def test_connected_monitor_removal(self):
        binary = pathlib.Path(self.build.name) / "removal-tests"
        subprocess.run([
            "xcrun", "swiftc", "-warnings-as-errors", "-parse-as-library", "-D", "COWL_TESTS",
            "-framework", "AppKit", "-framework", "ServiceManagement",
            str(ROOT / "app/main.swift"), str(ROOT / "tests/test_connected_removal.swift"), "-o", str(binary),
        ], check=True)
        result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Connected monitor removal tests passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
