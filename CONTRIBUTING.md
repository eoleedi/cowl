# Contributing to Cowl

## Build and test

Use an Apple Silicon Mac running macOS 13 or later, with Xcode Command Line Tools.

```sh
python3 -m unittest discover -s tests -v
bash scripts/build-app.sh
```

Automated tests do not apply EDID overrides. Keep hardware-changing operations
out of the default test suite. The CLI implementation is `cowl.swift`; the menu-bar
front end is `app/main.swift`. Homebrew definitions live in the separate
[`eoleedi/homebrew-tap`](https://github.com/eoleedi/homebrew-tap) repository.

## Hardware testing

Before enabling a watcher, stop any other Cowl or legacy hide-monitor-audio
watcher and any EDID override tool. Start with `--list`, `--setup`, and `--check`.
Only test `--watch` with a display you can physically disconnect and reconnect.
It may flicker; do not test during work that depends on an uninterrupted display.

Test pause, graceful quit, reconnect, and service/app conflicts. Verify the
audio-device list in System Settings rather than relying only on CLI success.
If restoration fails, stop the watcher and reconnect the display. Do not change
or delete someone’s config, backups, or active lock file during tests.

## Bug reports

Include the Cowl version, macOS version, Mac chip, monitor model, and connection
path (cable, dock, and adapter). Say whether you use the app or the service,
what you expected, what happened, and whether reconnecting restores the display.
Use **Troubleshooting → View Watcher Log** or the Homebrew service log.

Review logs before sharing: remove personal paths, device serials, and other
identifying details. Do not upload your full EDID backups or personal config
unless needed and reviewed.

## Pull requests

Keep changes focused, add regression tests where possible, and update user-facing
documentation when behavior changes. Do not broaden the targeted device classes
or change restoration behavior without explaining the safety implications.
