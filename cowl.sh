#!/bin/bash
# Build the CLI and forward its arguments. The CLI owns defaults and validation.
set -euo pipefail
root="$(cd -- "$(dirname -- "$0")" && pwd)"
[[ "$(uname -m)" == arm64 ]] || { echo 'Requires native Apple Silicon.' >&2; exit 1; }
build="$(mktemp -d "${TMPDIR:-/tmp/}cowl.XXXXXX")"
child=''
cleanup() {
  if [[ -n "$child" ]]; then
    kill -TERM "$child" 2>/dev/null || true
    wait "$child" 2>/dev/null || true
  fi
  rm -f "$build/cowl"
  rmdir "$build"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
xcrun swiftc -target arm64-apple-macosx13.0 -warnings-as-errors \
  -framework Foundation -framework IOKit -framework CoreGraphics \
  "$root/cowl.swift" -o "$build/cowl"
codesign --force --sign "${EDID_SIGN_IDENTITY:--}" "$build/cowl"
"$build/cowl" "$@" <&0 &
child=$!
set +e
wait "$child"
status=$?
set -e
child=''
exit "$status"
