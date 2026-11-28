#!/bin/bash
# Sign inside-out explicitly: never use codesign --deep to sign a bundle.
set -euo pipefail
framework="$1"
identity="${APP_SIGN_IDENTITY:--}"
options=()
if [[ "$identity" != - ]]; then options+=(--options runtime --timestamp); fi
version="$framework/Versions/B"
for component in \
  "$version/XPCServices/Downloader.xpc" \
  "$version/XPCServices/Installer.xpc" \
  "$version/Autoupdate" \
  "$version/Updater.app" \
  "$framework"; do
  codesign --force ${options[@]+"${options[@]}"} --preserve-metadata=entitlements --sign "$identity" "$component"
done
