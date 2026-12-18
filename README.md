# macape

QMK-grade home-row modifiers for macOS, in user space.

`A S D F J K L ;` act as **Cmd / Opt / Ctrl / Shift** when held, and as normal letters when tapped. No kext, no DriverKit, no Karabiner — a minimal Swift daemon using `CGEventTap` with real `flagsChanged` modifier masks and Accessibility permission.

## Install

### Macape.app (Recommended — Homebrew Cask)

Single-process menu-bar app: open `Macape.app`, grant Accessibility once (kept across upgrades when signed), and optionally toggle **Open at Login** (`SMAppService.mainApp`):

```bash
brew tap jborkowski/macape https://github.com/jborkowski/macape.git
brew install --cask jborkowski/macape/macape
```

### CLI only (Homebrew Formula)

```bash
brew tap jborkowski/macape https://github.com/jborkowski/macape.git
brew install --HEAD jborkowski/macape/macape
brew services start jborkowski/macape/macape
```

Grant Accessibility once in **System Settings → Privacy & Security → Accessibility**, and copy the example config:

```bash
mkdir -p ~/.config/macape
cp "$(brew --prefix)/etc/macape/macape.conf.example" ~/.config/macape/macape.conf
```

## Configuration (`~/.config/macape/macape.conf`)

```ini
hold_timeout_ms = 220
prior_idle_ms = 150
quick_tap_ms = 150
chordal_hold = true
max_modifier_hold_ms = 10000

A = lcmd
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

- **QMK Tap-Hold rules:**
  - **Flow Tap (`prior_idle_ms`):** recent typing protects fast nested rolls from becoming shortcuts, except for Shift. It no longer prevents a deliberate hold from reaching its timeout.
  - **Permissive Hold:** fast opposite-hand chords (`;↓ c↓ c↑ ;↑` in 90 ms) promote immediately when the chorded key releases.
  - **Chordal Hold (`chordal_hold = true`):** same-hand rolls (`a↓ e↓` or `a↓ s↓ s↑ a↑`) settle as taps instead of firing accidental modifiers. Same-hand shortcuts still activate when held past `hold_timeout_ms` (or use the opposite-hand modifier).
  - **Quick-Tap (`quick_tap_ms`):** tapping and holding a home-row key or Space within `150 ms` auto-repeats the tap key.
- **Real left/right modifiers & mouse chords:** `lcmd` and `rcmd` emit distinct `flagsChanged` events with device-side masks, enabling `Cmd+Click`, `Opt+Drag`, `Cmd+Hover`, and `Cmd+Space` (Spotlight).
- **Space layer:** Space shares the ordered tap-hold queue, so `" the"` never transposes to `"t "`, `" just"` never fires Left Arrow, and held virtual modifiers compose onto layer arrows (`F+Space+J` = `Shift+Left`).

## Reliability & Safety

- **Event-driven input:** the tap thread sleeps when idle. One reusable timer handles key deadlines, release checks while synthetic input is held, and recovery after tap failures. No periodic permission checks while healthy.
- **Sleep and battery:** suspend the tap on lock, display sleep, system sleep, or fast user switching. Resume only after all active pause reasons have cleared.
- **Physical-key binding cache** ensures key-up always releases the exact binding activated on key-down.
- **Automatic release & recovery** on system sleep/wake, display sleep/wake, screen lock/unlock, Fast User Switching, Secure Event Input (password prompts / 1Password / `sudo`), `tapDisabledByTimeout`, and `SIGINT`/`SIGTERM`.
- **Emergency stop:** press `Backspace + Escape + Return` together to release all virtual keys and stop remapping. **Resume** appears in the menu only after an emergency stop.
- **Single-instance lock** (`~/.config/macape/macape.lock`) prevents duplicate daemons from fighting.
- **Auto-reloading config:** saving `~/.config/macape/macape.conf` applies changes immediately.

## Build from source

```bash
just test
just app
just install
```

## License

MIT.
