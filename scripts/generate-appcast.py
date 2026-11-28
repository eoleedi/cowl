#!/usr/bin/env python3
"""Sign the final ZIP and generate a Sparkle feed. Never print signing secrets."""
import argparse
import base64
from datetime import datetime, timezone
from email.utils import format_datetime
import os
from pathlib import Path
import plistlib
import re
import subprocess
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)


def archive_metadata(archive, public_key):
    with zipfile.ZipFile(archive) as bundle:
        info = plistlib.loads(bundle.read("Cowl.app/Contents/Info.plist"))
    version = info["CFBundleShortVersionString"]
    build = str(info["CFBundleVersion"])
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or not re.fullmatch(r"[1-9]\d*", build):
        raise ValueError("Archive must have a stable version and positive numeric build")
    if info.get("CFBundleIdentifier") != "com.eoleedi.cowl":
        raise ValueError("Archive is not Cowl")
    embedded_key = info.get("SUPublicEDKey", "")
    if embedded_key != public_key:
        raise ValueError("Archive's update public key does not match the signing configuration")
    return version, build


def make_feed(version, build, signature, length):
    if len(base64.b64decode(signature, validate=True)) != 64:
        raise ValueError("Expected a 64-byte Ed25519 signature")
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Cowl Updates"
    ET.SubElement(channel, "link").text = "https://github.com/eoleedi/cowl"
    ET.SubElement(channel, "description").text = "Stable Cowl releases for Apple Silicon Macs"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Cowl {version}"
    ET.SubElement(item, "pubDate").text = format_datetime(datetime.now(timezone.utc))
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = "13.0"
    ET.SubElement(item, f"{{{SPARKLE}}}releaseNotesLink").text = (
        f"https://github.com/eoleedi/cowl/releases/tag/v{version}")
    ET.SubElement(item, "enclosure", {
        "url": f"https://github.com/eoleedi/cowl/releases/download/v{version}/Cowl-{version}.zip",
        "length": str(length), "type": "application/octet-stream",
        f"{{{SPARKLE}}}version": build,
        f"{{{SPARKLE}}}shortVersionString": version,
        f"{{{SPARKLE}}}edSignature": signature,
    })
    ET.indent(rss)
    return ET.tostring(rss, encoding="utf-8", xml_declaration=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sparkle", required=True, type=Path)
    args = parser.parse_args()
    with (ROOT / "app/Info.plist").open("rb") as stream:
        public_key = plistlib.load(stream)["SUPublicEDKey"]
    version, build = archive_metadata(args.archive, public_key)
    signer = [str(args.sparkle / "bin/sign_update")]
    private_key = os.environ.get("SPARKLE_PRIVATE_KEY")
    key_options = ["--ed-key-file", "-"] if private_key else ["--account", "com.eoleedi.cowl.sparkle"]
    # Capture stdout: only the signature is public. Never place the private key in argv.
    signed = subprocess.run(signer + key_options + ["-p", str(args.archive)],
                            input=private_key, capture_output=True, text=True)
    if signed.returncode:
        raise ValueError("Sparkle archive signing failed; check the signing key configuration")
    signature = signed.stdout.strip()
    subprocess.run(["xcrun", "swift", str(ROOT / "scripts/verify-update.swift"),
                    public_key, signature, str(args.archive)], check=True)
    data = make_feed(version, build, signature, args.archive.stat().st_size)
    args.output.write_bytes(data)
    signed_feed = subprocess.run(signer + key_options + [str(args.output)],
                                 input=private_key, capture_output=True, text=True)
    if signed_feed.returncode:
        args.output.unlink(missing_ok=True)
        raise ValueError("Sparkle feed signing failed; no feed will be published")
    print(f"Signed and verified appcast for Cowl {version} (build {build}).")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, KeyError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
