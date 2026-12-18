# macape

A lightweight background key remapper for macOS configured with one plain-text file.

Supports **tap-hold modifiers** (defaults to home-row `A S D F` / `J K L ;`), a **hold layer** (defaults to `Space` + `J K L ;` for arrows), and **direct key swaps** (e.g., Caps Lock → Escape). No Dock icon, no menu-bar clutter — requires macOS 13+ and Accessibility permission.

## Install

```bash
brew tap jborkowski/macape https://github.com/jborkowski/macape.git
brew install --cask jborkowski/macape/macape
```

Open **Macape** once and grant Accessibility permission when prompted.

## Control via Spotlight (`Cmd+Space`)

- **Start Macape** / **Resume Macape** — start or re-enable remapping
- **Stop Macape** / **Pause Macape** — pause remapping
- **Restart Macape** / **Reload Macape** — reload config and restart engine
- **Quit Macape** / **Kill Macape** — stop and exit the background app
- **Open Macape Config** — create (if missing) and open `~/.config/macape/macape.conf`
- **Toggle Macape Login** — toggle Open at Login
- **Macape Status** — check active state or config errors

## Configuration (`~/.config/macape/macape.conf`)

Changes reload automatically on save. Inline `#` comments are supported.

```ini
hold_timeout_ms = 220
prior_idle_ms = 150
quick_tap_ms = 150
chordal_hold = true
max_modifier_hold_ms = 10000

A = lcmd    # optional per-key timeout: A = lcmd 180
S = lalt
D = lctl
F = lsft
J = rsft
K = rctl
L = ralt
; = rcmd

[layer space]
hold = space
j = left
k = down
l = up
; = right

[swap]
caps_lock = escape
right_command = left_control
```

- `hold_timeout_ms` — hold duration before a tap-hold key acts as a modifier or layer (default `220`).
- `prior_idle_ms` — protects fast typing rolls from accidental Cmd/Ctrl/layer holds (default `150`).
- `quick_tap_ms` — double-tap and hold within this window to repeat the normal key (default `150`).
- `chordal_hold` — treats fast same-hand rolls on Cmd/Ctrl as normal taps (default `true`).
- `max_modifier_hold_ms` — safety timeout releasing a held virtual modifier (default `10000`).

Emergency stop: press `Backspace + Escape + Return` together to pause remapping (run **Start Macape** in Spotlight to resume). Auto-pauses on sleep, lock, user switch, and secure password prompts.

## Build & control from source

```bash
just test      # run tests
just install   # build, sign, install /Applications/Macape.app, and start
just restart   # restart /Applications/Macape.app
just stop      # kill Macape
```

MIT.
