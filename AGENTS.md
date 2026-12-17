# Better Quickintosh — Agent Operating Guide

This repository contains native C/C++/Rust daemons, a Hyprland plugin, Lua window-management/input modules, Quickshell QML overrides, and system configs that make an Arch/EndeavourOS laptop running [Quickintosh](https://github.com/Quickintosh/quickintosh) look and feel like macOS while staying cleanly Linux-native.

**Target machine:** HP ENVY 13-aq1xxx (`hplaptop` over SSH, user `hotpe`, Intel UHD + MX250, Synaptics `06cb:00c9` Touch ID, `SYNA328E:00 06CB:CD50` touchpad, eDP-1 `1920x1080` @ `1.2` scale, `60.033 Hz` / `40.022 Hz`).

---

## Repository Layout

- `plugin/macos-topbar-ceiling/` — Hyprland 0.57.2 C++ plugin (hard menu-bar ceiling + universal `xdg_toplevel` minimize/maximize capabilities & event routing). **ABI-pinned to Hyprland 0.57.2**; rebuild after any Hyprland upgrade.
- `rust/` — Cargo workspace (`CARGO_TARGET_DIR=~/src/bq-target` on laptop):
  - `crates/quickintosh-helperd` — Hardware daemon (suspend-lock inhibitor, brightness datagram socket, AC/battery power & RAPL, low-battery alerts, SNI menubar tray icons, headphone auto-pause, Tinycast timer watcher, fan curve + 93 °C failsafe, lock-screen Touch ID watchdog).
  - `crates/quickintosh-idled` — Systemd user service (`quickintosh-idled.service`) using `ext-idle-notify-v1` → `hypr/battery-idle-action.sh`.
  - `crates/sequoia-snap-rs` — Lightweight Wayland layer-shell glass overlay for Sequoia edge-drag snapping.
  - `crates/tinycast-rs` — Native Wayland frosted-glass launcher (apps, calc, clipboard, snippets, notes, Force Quit, window switcher, file search, BYOK AI, bounded shell commands).
  - `crates/tailclip-rs` — Historical copy kept only for tests. **Do not install or manage TailClip from this repo** — it lives in `https://github.com/Bruno-Alumn/TailClip` and self-updates.
- `rust-ambientd/` — Standalone Rust V4L2 webcam photometer/colorimeter for True Tone, Auto-Brightness, and Night Shift (`hyprsunset` owner).
- `c/` — GTK4/libadwaita `macos-polkit-agent` and `macos-keyring-prompter` (Touch ID + password), plus zero-fork `brightness-send`.
- `hypr/` — Hyprland Lua config (`hyprland.lua`, `macos-keys.lua`, `macos-windows.lua`, `macos-snap.lua`, `macos-trackpad.lua`, `cursor-locate.lua`), `hyprlock.conf`, and helper scripts.
- `overlay/` — **Only** the modified Quickshell QML/JS/Python files that override upstream Quickintosh (`~/.local/share/quickintosh/overlay-quickintosh-source-custom`).
- `config/` — User configs (Ghostty, GTK, PipeWire/WirePlumber, `fan-curve.json`, `ambient.json`, `macos-scroll-scale`, systemd user units).
- `system/` — Root-level `/etc` configs (PAM, TLP, udev, logind, sysctl, sshd, firewalld) + `apply-root-fixes.sh`.
- `tools/` — `sync-to-laptop.sh`, `deploy.sh`, `rebase-store-paths.py`, `import-live.sh`, `bq-input.py`.
- `docs/` — Review notes (e.g. `docs/review-2026-12-17.md`).

---

## Dev, Deploy & Live-Testing Loop

Always edit in this repo locally, then sync and deploy to `hplaptop`:

```sh
# 1. Mirror local working tree to the laptop (Mac -> hplaptop:~/src/better-quickintosh/)
./tools/sync-to-laptop.sh

# 2. Build & install specific targets on the laptop (or `all`)
# Note: non-interactive SSH needs ~/.cargo/bin + Quickintosh bin on PATH + Hyprland env vars
ssh hplaptop 'export PATH="$HOME/.cargo/bin:$HOME/.local/share/quickintosh/bin:$PATH" XDG_RUNTIME_DIR="/run/user/$(id -u)" HYPRLAND_INSTANCE_SIGNATURE="$(ls -t /run/user/$(id -u)/hypr | head -n1)"; ~/src/better-quickintosh/tools/deploy.sh overlay|hypr|rust|units|scripts|c|config|all'
```

### Live Inspection & UI Automation over SSH

Non-interactive SSH does not have Quickintosh's session env on `PATH`. Use:

```sh
# Run hyprctl against the active Hyprland session
ssh hplaptop 'XDG_RUNTIME_DIR="/run/user/$(id -u)" HYPRLAND_INSTANCE_SIGNATURE="$(ls -t /run/user/$(id -u)/hypr | head -n1)" ~/.local/share/quickintosh/bin/hyprctl clients -j'

# Take a screenshot of the laptop desktop
ssh hplaptop 'XDG_RUNTIME_DIR="/run/user/$(id -u)" WAYLAND_DISPLAY="wayland-1" ~/.local/share/quickintosh/bin/grim /tmp/screen.png'

# Drive synthetic mouse/keyboard input on the live desktop
ssh hplaptop 'XDG_RUNTIME_DIR="/run/user/$(id -u)" HYPRLAND_INSTANCE_SIGNATURE="$(ls -t /run/user/$(id -u)/hypr | head -n1)" PATH="$HOME/.local/share/quickintosh/bin:$PATH" ~/src/better-quickintosh/tools/bq-input.py "key cmd+space; sleep 250; key esc"'

# Launch/relaunch a daemon inside Hyprland's real session environment (bundle PATH + Wayland)
ssh hplaptop 'XDG_RUNTIME_DIR="/run/user/$(id -u)" HYPRLAND_INSTANCE_SIGNATURE="$(ls -t /run/user/$(id -u)/hypr | head -n1)" ~/.local/share/quickintosh/bin/hyprctl eval '\''hl.dispatch(hl.dsp.exec_cmd(os.getenv("HOME") .. "/.local/bin/tinycast-rs"))'\'''

# Restart Quickshell cleanly (required after QML changes)
ssh hplaptop 'XDG_RUNTIME_DIR="/run/user/$(id -u)" WAYLAND_DISPLAY="wayland-1" HYPRLAND_INSTANCE_SIGNATURE="$(ls -t /run/user/$(id -u)/hypr | head -n1)" QUICKINTOSH_SESSION=1 ~/.local/share/quickintosh/bin/rice-shell restart'
```

---

## Critical Invariants & Guardrails

1. **Quickshell hot-reload creates duplicate panels:** Always use a full `rice-shell restart` after deploying `overlay/` changes (`deploy.sh overlay` handles this when `QUICKINTOSH_SESSION=1`).
2. **Hyprland Lua errors drop into emergency mode:** Always verify Lua syntax (`luac -p` or `lua -e 'assert(loadfile(...))'` when available) and check `hyprctl configerrors` after `deploy.sh hypr`.
3. **Never touch TailClip deployment from here:** `deploy.sh` intentionally builds `tailclip-rs` only for compilation checks and never installs `tailclip-rs` or `tailclip-hub.service`.
4. **No hardcoded `/home/hotpe` or raw `/tmp` shared state:** Use `$HOME` / `~` / `os.getenv("HOME")` and `$XDG_RUNTIME_DIR` for sockets, locks, flags, and IPC state.
5. **Preserve Nix bundle update resilience:** Never add new hardcoded `/nix/store/<hash>` paths; prefer `PATH` lookup or let `tools/rebase-store-paths.py` rebase upstream references.
6. **Hardware & thermal safety:**
   - Never re-enable `ec_sys write_support=1` or world-readable `/sys/kernel/debug`.
   - Keep Intel RAPL PL1 capped at `<= 25 W` on this 15 W CometLake-U chassis, with a single owner.
   - `system/etc/tlp.d/02-mx250-runtimepm.conf` must never override `*_ON_BAT` settings from `01-battery.conf`.
7. **Single owner for `hyprsunset`:** `quickintosh-ambientd` owns display color temperature (True Tone + Night Shift). Other daemons must not spawn or `pkill` `hyprsunset` directly.
8. **Auth dialogs:** Never deadlock GLib cancellables inside cancel callbacks, keep the polkit password attempt cap (`MAX_PASSWORD_ATTEMPTS 2`) below `pam_faillock`'s limit, and never store the user's login password in a user-decryptable credential.

---

## Multi-Model Delegation Policy (T3 Code)

When delegating tasks via `delegate_task`, route by task difficulty and sensitivity:

| Tier | Provider (`providerInstanceId`) | Model (`model`) | When to Use |
|---|---|---|---|
| **Hard / High-Stakes** | `claudeOfficial` (*Claude (Official)*) | `claude-opus-5-5` (or `claude-fable-5-2` / `claude-sonnet-5-5`) | Architecture, security/auth reviews, C/C++/Rust concurrency & Wayland bugs, Hyprland plugin/compositor work, tricky macOS-parity polish, final code reviews. |
| **Cheap / Throwaway** | `claudeAgent` (*Claude (Router)*) | `Vultr/deepseek-v4.1-flash-1017:free` | Broad code sweeps, first-pass bug hunting, boilerplate, docs, log scanning, quick QML/script checks. **Always independently verify its findings before acting or editing.** |

**Strict Privacy Rule:** Never send secrets, tokens, private keys, passwords, SSH configs, or sensitive user data to `claudeAgent` (*Claude (Router)* / free DeepSeek). Keep anything sensitive strictly on `claudeOfficial`, `antigravity`, `codex`, or local models.

