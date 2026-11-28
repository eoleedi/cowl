# Changelog

## Unreleased

- Configure the Sparkle update feed and public verification key. Future releases
  sign update archives and feeds automatically, and verify archive signatures
  before publishing. The original v0.1.0 app requires a one-time manual or
  Homebrew upgrade to gain in-app updates.
- Selecting Hide for a monitor in the menu bar now starts a paused watcher after
  the safety confirmation, instead of only saving the selection. Cancel keeps
  hiding paused; deselecting the last hidden monitor stops the watcher.

## 0.1.0 — 2026-11-29

First release under the Cowl name (previously hide-monitor-audio).

- Native menu-bar app with monitor selection, pause/resume, diagnostics, and
  optional Launch at Login.
- CLI setup, read-only checks, and an opt-in Homebrew background service.
- Temporary audio-stripped EDID overrides for supported external displays,
  reconnection watching, original EDID backups, and graceful restoration requests.
- Shared preferences and a watcher lock that also excludes legacy installations.
- Apple Silicon and macOS 13 Ventura or later.

Experimental: uses private macOS APIs; display flicker is possible and audio-output
removal is not guaranteed. Some docks, adapters, and macOS versions are unsupported.
