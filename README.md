<p align="center">
  <img src="app/Assets/app-icon.png" width="128" height="128" alt="Cowl app icon: a cowled figure with its face hidden in shadow">
</p>

<h1 align="center">Cowl</h1>

<p align="center">Hide unwanted monitor audio outputs from your Mac's audio menu</p>

<p align="center">
  <a href="https://github.com/eoleedi/cowl/releases/latest"><img src="https://img.shields.io/github/v/release/eoleedi/cowl?label=version" alt="Latest release version"></a>
  <img src="https://img.shields.io/badge/Apple_Silicon-arm64-black?logo=apple&logoColor=white" alt="Apple Silicon arm64">
  <img src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple&logoColor=white" alt="macOS 13 or later">
  <a href="https://buymeacoffee.com/eoleedi"><img src="https://img.shields.io/badge/Buy_Me_a_Coffee-FFDD00?logo=buymeacoffee&logoColor=000" alt="Buy Me a Coffee"></a>
</p>

Cowl hides unwanted monitor audio outputs from your Mac’s audio menu. Choose the monitors to hide once; Cowl watches for reconnections.
Built-in speakers, USB audio devices, and Bluetooth audio are not targeted.

**Apple Silicon · macOS 13 Ventura or later · [MIT](LICENSE)**

> **Experimental.** Cowl uses private macOS APIs and temporary EDID overrides. Your screen may briefly flicker. Some monitors, docks, adapters, and macOS versions are unsupported; audio-output removal is not guaranteed and it does not change monitor firmware.

## Installation

### Menu-bar app

With [Homebrew](https://brew.sh):

The initial v0.1.0 app is experimental, ad-hoc signed, and **not notarized**.
The cask automatically removes quarantine from `Cowl.app`, bypassing the usual
quarantine-triggered Gatekeeper check for that app. It does not provide Developer ID
verification. Direct downloads may be blocked by Gatekeeper; building locally is
also supported.

```sh
brew install --cask eoleedi/tap/cowl
open -a Cowl
```

Or download from [Releases](https://github.com/eoleedi/cowl/releases)

### Command-line service

Prefer a background service without the menu-bar app?

```sh
brew install --formula eoleedi/tap/cowl
cowl --setup
cowl --check
brew services start cowl
```

To change monitors, run `cowl --setup` again, then `brew services restart cowl`.
To stop and disable automatic startup, run `brew services stop cowl`.
See `cowl --help` for all CLI options.

## How it works

Cowl requests a temporary override of a selected monitor’s EDID—the capabilities it advertises to macOS—with audio capabilities removed. The watcher reapplies the override after reconnection and requests factory EDID behavior when stopped gracefully. It does **not** mute an output, reroute audio, or install a virtual audio driver.

- Monitors with the same exact EDID name share a setting.
- **Use the app or the service, not both.** Stop the service before enabling the
  app. Quit the app and disable Launch at Login before switching to the service.
- Do not run another EDID override tool at the same time.
- Restoration requests factory behavior, not a previous override from another tool.

## Troubleshooting

**Audio output still visible?** Verify that you selected the correct monitor, then try reconnecting it. Some display paths do not expose the required APIs. If the private APIs are restricted by macOS, signing alone may not resolve it.

**Screen looks wrong or audio does not return?** Pause or quit Cowl (or stop the service), then disconnect and reconnect the monitor.

**Another watcher is running?** Use either Cowl’s app or its Homebrew service.
For an older installation, also stop `hide-monitor-audio` before enabling Cowl.

| Data                       | Location                                                     |
| -------------------------- | ------------------------------------------------------------ |
| Shared app/CLI preferences | `~/.config/cowl/config.json`                               |
| Original EDID backups      | `~/Library/Application Support/Cowl/backups/`              |
| App watcher log            | `~/Library/Logs/Cowl/watcher.log`                          |
| Service logs               | `$(brew --prefix)/var/log/cowl.log` and `cowl.error.log` |

App diagnostics are under **Troubleshooting**. For service status, run `brew services info cowl`. See [config.example.json](config.example.json) for advanced preferences. Custom EDID paths are resolved relative to the config file.

## Uninstall

For the app, disable **Launch at Login**, quit Cowl, then:

```sh
brew uninstall --cask cowl
```

For the service:

```sh
brew services stop cowl
brew uninstall --formula cowl
```

Preferences, logs, and backups remain on disk. For a manual app installation, disable Launch at Login, quit, and move Cowl.app to the Trash.

## Build locally

Install Xcode Command Line Tools (`xcode-select --install`), then run on an
Apple Silicon Mac:

```sh
bash scripts/build-app.sh
open dist/Cowl.app
```

Homebrew is not required for source builds. For the CLI instead:

```sh
bash cowl.sh --setup
bash cowl.sh --check
bash cowl.sh --watch
```

Press **Ctrl-C** to stop the foreground watcher. Local builds use ad-hoc signing and are not notarized. Built-in updates are disabled until an HTTPS Sparkle feed and an EdDSA public key are configured. Homebrew updates remain available with `brew upgrade`.

## Development

```sh
python3 -m unittest discover -s tests -v
```

Tests compile the CLI and native menu tests, use temporary preferences, and do
not apply display overrides. See [CONTRIBUTING.md](CONTRIBUTING.md) for reporting
issues and testing hardware safely.

## License

[MIT](LICENSE)
