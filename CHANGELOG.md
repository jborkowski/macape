# Changelog

All notable changes to `macape` are documented in this file.

## [Unreleased]

## [v0.3.1] - 2026-12-18

- Watch both `~/.config/macape/` and resolved symlink target directories in `DaemonHost` so stowed config edits auto-reload.
- Add symlink config reload coverage in `LifecycleTests`.

## [v0.3.0] - 2026-12-18

- Consolidate into a single pure-background `Macape.app` (`LSUIElement`, no menu-bar or Dock icon).
- Upgrade to Swift 6 strict concurrency (`AsyncStream<EngineStatus>`, structured backoff/lifecycle tasks, `@MainActor` control plane) while keeping the HID hot path synchronous and battery-safe.
- Add 7 Spotlight (`Cmd+Space`) actions via `AppIntents` (`Start`, `Stop`, `Restart`, `Quit`, `Open Macape Config`, `Toggle Macape Login`, `Macape Status`) with bundled `Metadata.appintents`.
- Clean up `Config.swift`: `LoadResult`, inline `#` comments, clean `[layer]` override/disable semantics, single-source `Config.render()` + `Config.ensureFile(at:)`, and dead-code removal.
- Remove duplicate CLI binary (`Sources/macape`), `StatusController`, `Formula/macape.rb`, `scripts/publish-release.sh`, `Assets/AppIcon.png`, and `macape.conf.example`.
- Move release publishing into `just publish` and add `just start`, `just stop`, `just restart`, and `just install`.

## [v0.2.1] - 2026-07-11

- Fix stuck home-row modifier after `Cmd+E` chords.

## [v0.2.0] - 2026-06-29

- Rewrite event pipeline for consistent hold/tap timing and sleep/wake recovery.

## [v0.1.0 - v0.1.12] - 2026-06-19

- Initial user-space `CGEventTap` daemon with one-way key swaps, physical modifier swaps, mouse chord modifiers, and hardware-timestamped hold/tap timing.
