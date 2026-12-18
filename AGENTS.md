# AGENTS.md

`macape` is a pure-background macOS key remapper (`Macape.app`) built with Swift 6, `CGEventTap`, and `AppIntents` (macOS 13+).

## Project map

- `Sources/MacapeCore/` — synchronous HID engine (`Engine.swift`, `Resolver.swift`, `Output.swift`, `Clock.swift`, `Keymap.swift`, `Poster.swift`) and `@MainActor` host/config (`DaemonHost.swift`, `Config.swift`)
- `Sources/Macape/` — background `NSApplication` entry (`App.swift`) and Spotlight actions (`Intents.swift`)
- `Tests/MacapeCoreTests/` — unit & scenario tests (`ConfigTests.swift`, `LifecycleTests.swift`, `PosterTests.swift`, `ResolverScenarioTests.swift`)
- `Casks/macape.rb` — Homebrew Cask manifest
- `justfile` — build, test, lint, install, release, and publish automation
- `CHANGELOG.md` — release notes consumed by `just release`

<important if="you need to run commands to build, test, lint, install, or release">

Run all tasks via `just` from the repo root:

| Command | Purpose |
|---|---|
| `just test` | Run `swift test` |
| `just lint` | Format (`swiftformat --trailingcommas never`) and lint (`swiftlint`) |
| `just build` | Release build of `Macape` (`-Osize`) |
| `just app` | Build `dist/Macape.app`, extract `Metadata.appintents`, sign & verify |
| `just install` | Build, install `/Applications/Macape.app`, register Spotlight intents, start |
| `just start` / `stop` / `restart` | Start, kill, or restart `/Applications/Macape.app` |
| `just release <version>` | Automated release (tests, lint, changelog, cask bump, tag, GitHub release) |
| `just publish [OPTIONS] [TAG]` | Build, zip, and upload `Macape.app` archive to GitHub Releases |

</important>

<important if="you are editing Sources/MacapeCore/Engine.swift, Resolver.swift, Output.swift, or Clock.swift">

- Keep `CGEventTap` callbacks, `Resolver`, `Output`, `Clock`, and synchronous `Engine.stop()` free of `async`/`actor` hops — AppKit exits immediately after `applicationWillTerminate` without awaiting async teardown.
- Reserve Swift 6 concurrency (`@MainActor`, `Task`, `AsyncStream`) for `DaemonHost` and `Sources/Macape/`.

</important>

<important if="you are adding or modifying Spotlight actions in Sources/Macape/Intents.swift">

- Use `static let` (not `static var`) for `AppIntent` metadata properties (`title`, `openAppWhenRun`) to satisfy Swift 6 strict concurrency, and keep `openAppWhenRun = false`.
- Run `just app` and verify every intent appears in `dist/Macape.app/Contents/Resources/Metadata.appintents/extract.actionsdata` before `codesign`.

</important>

<important if="you are preparing or publishing a release">

1. Review commits since the last tag (`git log "$(git describe --tags --abbrev=0)"..HEAD --oneline`) and add concise user-facing bullets under `## [Unreleased]` in `CHANGELOG.md`.
2. Commit all code, test, and `CHANGELOG.md` edits so `git status` is clean.
3. Run `just release <version>` (verifies clean tree + non-empty `[Unreleased]`, runs `just test` and `swiftlint`, stamps `CHANGELOG.md`, updates `Casks/macape.rb`, commits `release: v<version>`, tags & pushes `main` + tag, and runs `just publish --create --skip-tests` with the extracted changelog notes).
4. Verify `gh release view v<version>` lists both `Macape-v<version>-darwin-arm64.zip` and `.sha256`, and `git status` is clean. Run `just install` if updating the local Mac.

</important>
