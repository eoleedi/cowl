"""Appcast metadata tests: no network or private key required."""
import base64
import importlib.util
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("appcast", ROOT / "scripts/generate-appcast.py")
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class AppcastTests(unittest.TestCase):
    def test_public_key_verifier_rejects_tampered_archives(self):
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "archive.zip"
            archive.write_bytes(b"test archive bytes")
            fixture = Path(directory) / "sign.swift"
            fixture.write_text('''import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let result = ["key": key.publicKey.rawRepresentation.base64EncodedString(),
              "signature": try key.signature(for: data).base64EncodedString()]
print(String(data: try JSONSerialization.data(withJSONObject: result), encoding: .utf8)!)
''')
            signed = subprocess.run(["xcrun", "swift", str(fixture), str(archive)],
                                    check=True, capture_output=True, text=True)
            public = json.loads(signed.stdout)
            command = ["xcrun", "swift", str(ROOT / "scripts/verify-update.swift"),
                       public["key"], public["signature"], str(archive)]
            subprocess.run(command, check=True, capture_output=True)
            archive.write_bytes(b"changed archive bytes")
            rejected = subprocess.run(command, capture_output=True, text=True)
            self.assertNotEqual(rejected.returncode, 0)
            self.assertIn("does not match", rejected.stderr)

    def test_enclosure_has_signature_size_versions_and_https_url(self):
        signature = base64.b64encode(bytes(range(64))).decode()
        feed = ET.fromstring(MODULE.make_feed("0.1.1", "12", signature, 12345))
        enclosure = feed.find("channel/item/enclosure")
        self.assertEqual(enclosure.get("url"),
                         "https://github.com/eoleedi/cowl/releases/download/v0.1.1/Cowl-0.1.1.zip")
        self.assertEqual(enclosure.get("length"), "12345")
        for field, value in [("version", "12"), ("shortVersionString", "0.1.1"), ("edSignature", signature)]:
            self.assertEqual(enclosure.get(f"{{{MODULE.SPARKLE}}}{field}"), value)
        self.assertEqual(feed.find(f"channel/item/{{{MODULE.SPARKLE}}}minimumSystemVersion").text, "13.0")
        with self.assertRaises(ValueError):
            MODULE.make_feed("0.1.1", "12", "invalid", 100)

    def test_archive_metadata_and_key_mismatch_guard(self):
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "Cowl.zip"
            info = {"CFBundleIdentifier": "com.eoleedi.cowl", "CFBundleShortVersionString": "0.1.1",
                    "CFBundleVersion": "12", "SUPublicEDKey": "public-key"}

            def write():
                with zipfile.ZipFile(archive, "w") as bundle:
                    bundle.writestr("Cowl.app/Contents/Info.plist", plistlib.dumps(info))

            write()
            self.assertEqual(MODULE.archive_metadata(archive, "public-key"), ("0.1.1", "12"))
            with self.assertRaises(ValueError):
                MODULE.archive_metadata(archive, "wrong-key")
            info["SUPublicEDKey"] = ""
            write()
            with self.assertRaises(ValueError):
                MODULE.archive_metadata(archive, "public-key")
            info["SUPublicEDKey"] = "public-key"
            info["CFBundleVersion"] = "0"
            write()
            with self.assertRaises(ValueError):
                MODULE.archive_metadata(archive, "public-key")
