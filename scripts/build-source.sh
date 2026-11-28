#!/bin/bash
# Package an explicit source allowlist, never personal config or local builds.
set -euo pipefail
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$root"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' app/Info.plist)"
mkdir -p dist
archive="$root/dist/cowl-$version.tar.gz"
COPYFILE_DISABLE=1 tar --exclude=.DS_Store --exclude=__pycache__ -czf "$archive" \
  cowl.swift cowl.sh config.example.json README.md LICENSE CHANGELOG.md CONTRIBUTING.md \
  app scripts tests .github .gitignore \
  version.txt release-please-config.json .release-please-manifest.json
shasum -a 256 "$archive"
echo "Built $archive"
