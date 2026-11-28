# Changelog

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
