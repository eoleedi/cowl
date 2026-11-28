#!/bin/bash
# Official binary distribution; digest published with the upstream release asset.
set -euo pipefail
root="$(cd -- "$(dirname -- "$0")/.." && pwd)"
version=2.10.1
sha256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
base="$root/dist/dependencies"
archive="$base/Sparkle-$version.tar.xz"
destination="$base/Sparkle-$version"
mkdir -p "$base"
if [[ ! -f "$archive" ]]; then
  temporary="$(mktemp "$base/sparkle-download.XXXXXX")"
  trap 'rm -f "$temporary"' EXIT
  curl --fail --location --proto '=https' --proto-redir '=https' --tlsv1.2 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" \
    --output "$temporary"
  printf '%s  %s\n' "$sha256" "$temporary" | shasum -a 256 --check >&2
  mv "$temporary" "$archive"
fi
# Recheck cached archives too. Never extract an unverified download.
printf '%s  %s\n' "$sha256" "$archive" | shasum -a 256 --check >&2
if [[ ! -d "$destination" ]]; then
  staging="$(mktemp -d "$base/sparkle-extract.XXXXXX")"
  tar -xJf "$archive" -C "$staging"
  mv "$staging" "$destination"
fi
printf '%s\n' "$destination"
