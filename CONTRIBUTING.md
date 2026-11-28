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

## Update feed maintenance

The release workflow publishes `appcast.xml` alongside the final ZIP. The stable
feed URL and public verification key live in `app/Info.plist`. Keep that key
unchanged: installed apps trust it. The matching private key is stored in the
maintainer's macOS Keychain under account `com.eoleedi.cowl.sparkle` and in the
repository's `SPARKLE_PRIVATE_KEY` Actions secret, never in Git.

`scripts/generate-appcast.py` signs the completed archive using the pinned Sparkle
tools. It independently verifies the signature using CryptoKit and the embedded
public key, then writes the download URL, archive size, app version, and build
number into the feed. Missing or mismatched keys fail the release. Publish only
after the signed archive is uploaded, and never modify that archive afterward.

For a local check, run `bash scripts/build-app.sh`, then:

```sh
sparkle="$(bash scripts/fetch-sparkle.sh)"
version="$(cat version.txt)"
python3 scripts/generate-appcast.py "dist/Cowl-$version.zip" dist/appcast.xml --sparkle "$sparkle"
```

This uses the Keychain when the secret environment variable is absent. Signing
keys must be backed up securely; losing the key prevents existing installations
from trusting future updates. This signature does not provide Developer ID
identity or notarization. Releases remain ad-hoc signed until those are set up.

## Homebrew formula updates

After release assets are published, `dawidd6/action-homebrew-bump-formula@v11`
opens a PR updating `Formula/cowl.rb` in `eoleedi/homebrew-tap`. It downloads the
released source archive to compute its checksum; it does not merge the PR.

Set the `HOMEBREW_TAP_TOKEN` repository Actions secret in `eoleedi/cowl` to a
fine-grained token scoped to `eoleedi/homebrew-tap`, with **Contents: read and
write** and **Pull requests: read and write**. The default `GITHUB_TOKEN` cannot
write to that separate repository. Missing credentials fail the Homebrew job
without undoing the published release.

This action only updates the formula. Update the cask's version and ZIP checksum
separately when publishing an app release.
