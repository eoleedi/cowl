#!/usr/bin/env python3
"""Validate public update configuration and write the built app's plist (not source)."""
import base64
import os
import plistlib
import sys
from urllib.parse import urlsplit


def validate(feed, key):
    if not feed and not key:
        return False
    if not isinstance(feed, str) or not isinstance(key, str):
        raise ValueError("update feed and public key must be strings")
    url = urlsplit(feed)
    if (url.scheme != "https" or not url.hostname or not url.path
            or url.username is not None or url.password is not None or "#" in feed
            or any(c.isspace() for c in feed)):
        raise ValueError("COWL_UPDATE_FEED_URL must be an HTTPS appcast URL without credentials or fragment")
    try:
        decoded = base64.b64decode(key, validate=True)
    except ValueError as error:
        raise ValueError("COWL_UPDATE_PUBLIC_ED_KEY must be a base64 Ed25519 public key") from error
    if len(decoded) != 32 or not any(decoded):
        raise ValueError("COWL_UPDATE_PUBLIC_ED_KEY must decode to a nonzero 32-byte Ed25519 public key")
    return True


def main():
    source, destination = sys.argv[1:]
    with open(source, "rb") as stream:
        info = plistlib.load(stream)
    feed = os.environ.get("COWL_UPDATE_FEED_URL", info.get("SUFeedURL", ""))
    key = os.environ.get("COWL_UPDATE_PUBLIC_ED_KEY", info.get("SUPublicEDKey", ""))
    enabled = validate(feed, key)
    if not enabled and os.environ.get("COWL_REQUIRE_UPDATES") == "1":
        raise ValueError("release blocked: configure a live HTTPS feed and EdDSA public key first")
    info["SUFeedURL"], info["SUPublicEDKey"] = feed, key
    with open(destination, "wb") as stream:
        plistlib.dump(info, stream)
    print("Updates configured; verify the live appcast before publication." if enabled else
          "Updates DISABLED: no public feed/key configured.", file=sys.stderr)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError) as error:
        sys.exit(str(error))
