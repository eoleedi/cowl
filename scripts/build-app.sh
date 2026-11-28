#!/bin/bash
# Build a self-contained arm64 app and a zip suitable for a Homebrew cask.
set -euo pipefail
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
[[ "$(uname -m)" == arm64 ]] || { echo 'Requires native Apple Silicon.' >&2; exit 1; }
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$root/app/Info.plist")"
mkdir -p "$root/dist"
# Build from scratch without touching the last successful app or archive.
build_dir="$(mktemp -d "$root/dist/.cowl-build.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT
app="$build_dir/Cowl.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"
python3 "$root/scripts/configure-updates.py" "$root/app/Info.plist" "$app/Contents/Info.plist"
sparkle="$(bash "$root/scripts/fetch-sparkle.sh")"
mkdir -p "$app/Contents/Frameworks"
ditto "$sparkle/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
xcrun swift "$root/scripts/generate-icon.swift" "$build_dir/icons"
iconutil -c icns "$build_dir/icons/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
xcrun swiftc -target arm64-apple-macosx13.0 \
  -framework Foundation -framework IOKit -framework CoreGraphics \
  "$root/cowl.swift" -o "$app/Contents/Helpers/cowl"
xcrun swiftc -target arm64-apple-macosx13.0 -parse-as-library \
  -framework AppKit -framework ServiceManagement -D COWL_ENABLE_UPDATES \
  -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  "$root/app/main.swift" -o "$app/Contents/MacOS/Cowl"
# Assets are a resource directory, not a list of filenames to keep in sync.
if [[ -d "$root/app/Assets" ]]; then
  cp -R "$root/app/Assets/." "$app/Contents/Resources/"
fi
# Documentation is useful in local builds, but not needed to run the app.
for document in README.md config.example.json; do
  if [[ -f "$root/$document" ]]; then
    cp "$root/$document" "$app/Contents/Resources/"
  fi
done
# License notices are mandatory, unlike optional documentation.
cp "$root/LICENSE" "$app/Contents/Resources/"
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
identity="${APP_SIGN_IDENTITY:--}"
# Ad-hoc local builds must not enable library validation: macOS rejects ad-hoc
# frameworks under hardened runtime. All Developer ID builds use hardened runtime.
sign_options=()
if [[ "$identity" != - ]]; then sign_options+=(--options runtime --timestamp); fi
bash "$root/scripts/sign-sparkle.sh" "$app/Contents/Frameworks/Sparkle.framework"
codesign --force ${sign_options[@]+"${sign_options[@]}"} --sign "$identity" "$app/Contents/Helpers/cowl"
codesign --force ${sign_options[@]+"${sign_options[@]}"} --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
archive="$build_dir/Cowl-$version.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
# Replace only after compilation, signing, verification and archiving succeed.
output="$root/dist/Cowl.app"
if [[ -e "$output" ]]; then mv "$output" "$build_dir/previous-Cowl.app"; fi
if ! mv "$app" "$output"; then
  if [[ -e "$build_dir/previous-Cowl.app" ]]; then mv "$build_dir/previous-Cowl.app" "$output"; fi
  exit 1
fi
mv "$archive" "$root/dist/Cowl-$version.zip"
archive="$root/dist/Cowl-$version.zip"
shasum -a 256 "$archive"
echo "Built $output"
echo 'Ad-hoc builds are for local testing. Public downloads need Developer ID signing and notarization.'
