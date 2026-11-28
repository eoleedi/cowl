# Changelog

## 1.0.0 (2026-11-28)


### Features

* introduce Cowl 0.1.0 for hiding monitor audio outputs ([2c8beee](https://github.com/eoleedi/cowl/commit/2c8beeec9f3720ac6c67b83a02c8a9c380df001e))


### Bug Fixes

* **build:** copy bundle assets portably across macOS runners ([6ef0bc0](https://github.com/eoleedi/cowl/commit/6ef0bc068bbde53f6c607a96af67030044e5e621))
* **build:** support empty signing options in system Bash ([c3b1610](https://github.com/eoleedi/cowl/commit/c3b1610f13a142737a79dcfbcd2fef43c15503aa))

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
