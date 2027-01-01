# Better Quickintosh — Agent Operating Guide

This repository contains native C/C++/Rust daemons, a Hyprland plugin, Lua window-management/input modules, Quickshell QML overrides, and system configs that make an Arch/EndeavourOS laptop running [Quickintosh](https://github.com/Quickintosh/quickintosh) look and feel like macOS while staying cleanly Linux-native.

**Target machine:** HP ENVY 13-aq1xxx (`hplaptop` over SSH, user `hotpe`, Intel UHD + MX250, Synaptics `06cb:00c9` Touch ID, `SYNA328E:00 06CB:CD50` touchpad, eDP-1 `1920x1080` @ `1.2` scale, `60.033 Hz` / `40.022 Hz`).

---

## Repository Layout

- `plugin/macos-topbar-ceiling/` — Hyprland 0.57.2 C++ plugin (hard menu-bar ceiling + universal `xdg_toplevel` minimize/maximize capabilities & event routing). **ABI-pinned to Hyprland 0.57.2**; rebuild after any Hyprland upgrade. Its `Makefile` has `all`, `install`, `test` (geometry tests, run anywhere) and `check-hooks`, and refuses headers of another version. Minimize requests come from each window's backend `stateRequest` signal, not from a hook: release builds inline `CWindow::onUpdateState`, and a hook on an inlined function installs without an error and never runs. `make check-hooks` (also run by `deploy.sh plugin`) reports such a hook for the Hyprland binary in `PATH`. `make check-load` loads the built plugin into a stand-in for another Hyprland version and expects it to refuse. Never use `__hyprland_api_get_client_hash()` for that check: its static variable is shared by all loaded plugins, so a second plugin makes it return the wrong version.
- `rust/` — Cargo workspace (`CARGO_TARGET_DIR=~/src/bq-target` on laptop):
  - `crates/quickintosh-helperd` — Hardware daemon (suspend-lock inhibitor, brightness datagram socket, AC/battery power & RAPL, low-battery alerts, headphone auto-pause, Tinycast timer watcher, fan curve + 93 °C failsafe, lock-screen Touch ID watchdog).
  - `crates/quickintosh-idled` — Systemd user service (`quickintosh-idled.service`) using `ext-idle-notify-v1` → `hypr/battery-idle-action.sh`.
  - `crates/sequoia-snap-rs` — Lightweight Wayland layer-shell glass overlay for Sequoia edge-drag snapping.
  - `crates/tinycast-rs` — Native Wayland frosted-glass launcher (apps, calc, clipboard, snippets, notes, Force Quit, window switcher, file search, BYOK AI, bounded shell commands). `src/apps.rs` reads .desktop files and finds icons; `src/rank.rs` scores matches and keeps the pick history in `~/.local/state/tinycast/history.json` (safe to delete). Never call `read_clipboard()` on the UI thread.
  - `crates/tailclip-rs` — Historical copy kept only for tests. **Do not install or manage TailClip from this repo** — it lives in `https://github.com/Bruno-Alumn/TailClip` and self-updates.
- `rust-ambientd/` — Standalone Rust V4L2 webcam photometer/colorimeter for True Tone, Auto-Brightness, and Night Shift (`hyprsunset` owner).
- `c/` — GTK4/libadwaita `macos-polkit-agent` and `macos-keyring-prompter` (Touch ID + password), plus zero-fork `brightness-send`. `make -C c test` runs the toolkit-free unit tests (macOS too).
- `hypr/` — Hyprland Lua config (`hyprland.lua`, `macos-apps.lua`, `macos-keys.lua`, `macos-windows.lua`, `macos-snap.lua`, `macos-displays.lua`, `macos-shell-bridge.lua`, `macos-trackpad.lua`, `cursor-locate.lua`, `remember-floating.lua`), `hyprlock.conf`, and helper scripts. `find-device.sh` finds the battery, backlight, camera and GPU; the other scripts must not name devices themselves.
- `overlay/` — **Only** the modified Quickshell QML/JS/Python files that override upstream Quickintosh (`~/.local/share/quickintosh/overlay-quickintosh-source-custom`). `deploy.sh` installs every file there with mode 644: run scripts through their interpreter (`["python3", ...]`, `["sh", ...]`). `tahoedock/window_identity.py` and `AppIdentity.js` decide which Dock icon a window belongs to; the web app rule is in both, keep them in step (tests: `tools/tests/test_dock.py`).
- `config/` — User configs (Ghostty, GTK, PipeWire/WirePlumber, `fan-curve.json`, `ambient.json`, `macos-scroll-scale`, systemd user units) and `config/quickintosh/menubar.d/`: the menu bar plugins (JSON manifests + scripts, drawn by `overlay/.../MenuBarExtras.qml`, managed with `scripts/quickintosh-menubar`). They replaced helperd's SNI tray icons; add new menu bar items here, not in Rust. See `docs/menubar-plugins.md`.
- `system/` — Root-level `/etc` configs (PAM, TLP, udev, logind, sysctl, sshd, firewalld) + `apply-root-fixes.sh`.
- `tools/` — `verify-offline.sh` (all offline checks; tests in `tools/tests/`), `check-hypr-api.py` (every use of the Hyprland Lua API and of `hyprctl` in every file of the repo, against `hypr-api.json`), `hypr-api.json` (the API of Hyprland 0.57.2 as read from its source by `hypr-api-extract.py`), `smoke-live.sh` (read-only health check of the running session, for after a deploy), `preflight.sh` (read-only: what this machine has and lacks, for before a deploy; also `deploy.sh preflight`), `check-lib.sh` (shared by those two), `lint-qml.py`, `check-translations.py TREE` (a new text needs a line in `overlay/assets/i18n/en.json`, `es.more.json` and `pt_BR.more.json`; GitHub checks it), `sync-to-laptop.sh`, `deploy.sh`, `rebase-store-paths.py`, `import-live.sh`, `bq-input.py`.
- `tools/shell-rig/` — starts the whole shell in a headless compositor next to upstream's own and compares them; runs on GitHub for every push (`.github/workflows/shell.yml`). `upstream-commit` names the Quickintosh that `overlay/` is made for.
- `tools/hypr-rig/` — runs `hypr/`, the plugin and the whole shell in a real Hyprland on a virtual graphics card, with a virtual keyboard and mouse (`.github/workflows/hyprland.yml`, every push; x86_64 Linux only). Extend `drive-windows.py` with every change to window handling, `drive-shell.py` with every change to what the shell and Hyprland do together, `drive-lock.py` with every change to locking or idling.
- `docs/` — `menubar-plugins.md` (plugin format) and review notes (`review-2026-12-17.md`, a snapshot: many findings are fixed since).

---

## Dev, Deploy & Live-Testing Loop

Always edit in this repo locally, check offline, then sync and deploy to `hplaptop`:

```sh
# 0. Offline checks: shell, Python, JSON, Lua against a fake Hyprland API, the Hyprland API in
#    every other language, QML lint, C/C++ unit tests, AGENTS.md rules. Needs no laptop.
#    Must end in "0 failed, 0 skipped".
./tools/verify-offline.sh            # or some groups: shell python json lua api qml native rules

# 1. Mirror local working tree to the laptop (Mac -> hplaptop:~/src/better-quickintosh/)
./tools/sync-to-laptop.sh

# 2. Build & install specific targets on the laptop (or `all`)
# Note: non-interactive SSH needs ~/.cargo/bin + Quickintosh bin on PATH + Hyprland env vars
ssh hplaptop 'export PATH="$HOME/.cargo/bin:$HOME/.local/share/quickintosh/bin:$PATH" XDG_RUNTIME_DIR="/run/user/$(id -u)" HYPRLAND_INSTANCE_SIGNATURE="$(ls -t /run/user/$(id -u)/hypr | head -n1)"; ~/src/better-quickintosh/tools/deploy.sh overlay|hypr|sounds|rust|units|scripts|c|config|all'

# 3. Check the running session: config errors, plugin version, every daemon once and inside the
#    graphical session, runtime files, RAPL and fan limits, fprintd. Changes nothing. With
#    --active it also reloads the config (the only reliable way to read its errors) and steps
#    the backlight by one and back.
ssh hplaptop 'XDG_RUNTIME_DIR="/run/user/$(id -u)" ~/src/better-quickintosh/tools/smoke-live.sh'
```

- `deploy.sh` finds the running Hyprland itself and starts everything inside the graphical session, so daemons keep seat0 access when deployed over SSH. It exits non-zero if a step failed.
- `deploy.sh rust` restarts the daemons it replaced (`DEPLOY_NO_RESTART=1` skips that). `deploy.sh restart-daemons [helperd|ambientd|snap|tinycast|idled]` restarts them on their own (default: the first three). Never start them from an SSH shell.
- `deploy.sh hypr` restores the previous config if the new one brings errors. It asks for the reload and its errors in one request (`hyprctl --batch 'reload ; configerrors'`) and, when there are errors, loads the previous files again to see which ones they had too: only an error the old config did not have refuses the new one.
- `deploy.sh all` builds Rust and C before it installs anything: a failed build installs nothing. A missing build tool skips that part and the exit status is 1.
- `deploy.sh c` runs `make -C c test` first. A running polkit agent keeps its old version until the next login.
- `deploy.sh rollback [STAMP]` undoes deploys from the `manifest` in each backup directory. It only knows files that went through `backup FILE NAME`, so every new install step must call that first, also for a file that does not exist yet.
- `tools/check-overlay-fit.py TREE` says whether `overlay/` loads on a given Quickintosh shell tree (types, modules, qmldir entries; not properties). `deploy.sh overlay` builds the live directory anew from the installed bundle when that one fits (a `tree` entry in the backup manifest), and refuses otherwise. Upstream's sources are `shell/src` of github.com/Quickintosh/quickintosh plus its `build.py`; built trees are in quickintosh.cachix.org for about a week per release (`outputs.json` of a release names the bundle).
- `tools/make-launchers.py` makes `bin/quickintosh-overlay` (starts our shell tree) and `launcher.py` (our Hyprland wrapper and password dialog) from the installed bundle's own; `deploy.sh overlay` installs them. Never keep a copy of either in the repo: they name the store paths of one Quickintosh. `tools/update-quickintosh.sh` moves the installed Quickintosh to `tools/shell-rig/upstream-commit`. Do not use its own installer for that: it runs `pacman -Syu`, refuses edited files, and brings the newest release.
- `tools/update.sh` is what the owner runs on the laptop: newest release tag, `preflight.sh`, `deploy.sh all`, and `smoke-live.sh` before and after. A `FAIL` line of `smoke-live.sh` must keep its wording between runs (numbers are ignored), or it counts as a new problem.
- Releases: raise `VERSION`, add a `## X.Y.Z - DATE` entry to `CHANGELOG.md` (with **Not tested**), commit, run `tools/release.sh`. It checks here, waits for GitHub's checks (`check.yml`, `shell.yml` and `hyprland.yml` in `.github/workflows/`), tags and publishes. Never move or reuse a published tag.
- `deploy.sh plugin` tests, builds and installs the Hyprland plugin for the next login, and runs `check-hooks` and `check-load` on the build. It is not part of `all`.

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
2. **Hyprland Lua errors drop into emergency mode:** Always verify Lua syntax (`luac -p` or `lua -e 'assert(loadfile(...))'` when available). `verify-offline.sh lua` loads the whole config and drives its bindings.
   - **`hyprctl configerrors` is only true right after a reload.** Every `hyprctl eval` and `hyprctl dispatch` empties the list, and the shell and the daemons send those all the time. Ask for both at once: `hyprctl --batch 'reload ; configerrors'` (what `deploy.sh hypr` and `smoke-live.sh --active` do).
   - **A wrong call is not a Lua error.** Hyprland files a config error and goes on, so `pcall` does not catch an unknown `hl.config` key, dispatcher field or key name. Ask first when something is optional: `hl.get_config("plugin.x.y") == nil` means the plugin is not loaded.
   - **The offline checks know the real API.** `tools/tests/hl_mock.lua` and `tools/check-hypr-api.py` both read `tools/hypr-api.json` and refuse what Hyprland 0.57.2 refuses: unknown functions, dispatchers, fields, events, config keys, object fields, key names and `hyprctl` commands, in Lua and in the Lua that QML, Python, Rust and shell files hand to `hyprctl eval`. After a Hyprland upgrade, regenerate the record from the new source: `tools/hypr-api-extract.py HYPRLAND_SRC [xkbcommon-keysyms.h] --write`.
   - **One list of app types.** Terminal, game, popup and picture-in-picture classes live only in `hypr/macos-apps.lua` (`MACOS_APPS`); do not add class lists elsewhere.
   - **Keys by position.** Bind punctuation and digits with `physicalBind` as well as by name (the laptop's layout is Spanish, where `[`, `]`, `=` and `/` are not plain keys), and forward a pressed key through `sendTo`.
   - **A layer that is always mapped** must be in `BASELINE_LAYERS` (`hypr/macos-windows.lua`), or it counts as an open popup and turns off snapping and wallpaper clicks. `tools/shell-rig/layers.py` lists them from a running shell.
   - **The shell calls into our Lua** through `hl._quickintoshWM`, `hl._quickintoshMacState` and `hl._quickintoshReloadBindings` (`hypr/macos-shell-bridge.lua`). Without the first one the shell installs upstream's own window policy beside ours.
   - **Displays.** The built-in panel keeps scale 1.2 at 0x0, other displays use `auto`. With the lid closed and another display connected, `macos-displays.lua` disables the panel: never assume eDP is in `hyprctl monitors`. It switches the panel off only when the kernel's lid file and the last lid event both say closed.
3. **Never touch TailClip deployment from here:** `deploy.sh` intentionally builds `tailclip-rs` only for compilation checks and never installs `tailclip-rs` or `tailclip-hub.service`.
4. **No hardcoded `/home/hotpe` or raw `/tmp` shared state:** Use `$HOME` / `~` / `os.getenv("HOME")` and `$XDG_RUNTIME_DIR` for sockets, locks, flags, and IPC state.
5. **Preserve Nix bundle update resilience:** Never add new hardcoded `/nix/store/<hash>` paths; prefer `PATH` lookup or let `tools/rebase-store-paths.py` rebase upstream references.
6. **Hardware & thermal safety:**
   - Never re-enable `ec_sys write_support=1` or world-readable `/sys/kernel/debug`.
   - Keep Intel RAPL PL1 capped at `<= 25 W` on this 15 W CometLake-U chassis, with a single owner.
   - helperd gives the fan to the BIOS from just before a suspend until the resume, so a fan set to Max cannot stay there while the laptop sleeps.
   - helperd, ambientd, `hypr/find-device.sh` and `overlay/tools/brightness.py` find the battery, backlight and camera by the same rules (the HP ENVY's names first); change them together.
   - `system/etc/tlp.d/02-mx250-runtimepm.conf` must never override `*_ON_BAT` settings from `01-battery.conf`. TLP 1.11 names the battery profile `*_ON_BAL` (and AC `*_ON_PRF`) and reads the old names as the same parameters, so `*_ON_BAL` in `02` is the same mistake. Keep the old names in the repo until the laptop runs TLP 1.11 or newer: an older TLP ignores the new ones.
7. **Single owner for `hyprsunset`:** `quickintosh-ambientd` owns display color temperature (True Tone + Night Shift). Other daemons must not spawn or `pkill` `hyprsunset` directly.
8. **Auth dialogs:** Never deadlock GLib cancellables inside cancel callbacks, keep the polkit password attempt cap (`MAX_PASSWORD_ATTEMPTS 2`) below `pam_faillock`'s limit, and never store the user's login password in a user-decryptable credential.
   - **polkit 127+** can run its helper from `polkit-agent-helper.socket` instead of setuid root. libpolkit-agent uses `/run/polkit/agent-helper.socket` when it exists and the setuid helper otherwise; with neither, every dialog fails. `apply-root-fixes.sh` reports which one is active. A socket helper outlives a cancelled dialog and can count as a failed password, so keep `drain_session()` in the polkit agent. The agent alone cannot prevent the count: `system/etc/pam.d/polkit-1` repeats `system-auth`'s auth lines with `authtok_err=die` on `pam_unix`, which ends the stack before `pam_faillock` when no password was given. `apply-root-fixes.sh` installs it only over the files it was written against, and `verify-offline.sh rules` keeps the copy in step with `system-auth`.
   - **The fingerprint sensor has one user at a time.** The keyring dialog scans only while its window has the keyboard focus, because the lock screen needs the sensor. `fprintd-verify` never notices that fprintd died, so whoever runs it (helperd, the keyring dialog) has to watch `net.reactivated.Fprint` on the system bus.
9. **The lock screen must always end in a usable lock:** `lock-screen.sh` restarts a crashed `hyprlock` (needs `misc:allow_session_lock_restore`), and after 3 crashes in a row (2 if the session never locked) hands over to the Quickshell lock. `rice-shell action lock` must stay independent of `lock-screen.sh`, or the two would call each other forever. With `misc:allow_session_lock_restore`, Hyprland gives the lock to any new lock client, even while the old one is alive, and never tells the old one: check that the session is not locked (`quickintosh-helperd --session-locked`) before starting a lock, as the idle action and helperd do.
   - Never send SIGUSR2 to hyprlock: its handler is not signal-safe and can hang the lock. Labels poll, at 500 ms or slower (`verify-offline.sh rules` checks both).
   - `battery-idle-action.sh` decides whether a call or music holds back an idle stage (exit 75, only when `QI_IDLE_RETRY=1`); `quickintosh-idled` only counts the stage's time again.
   - The idle times live in `SettingsPreferences.session` (`batteryDim`, `batteryLock`, `batterySleep`, `autoLock` + `lockAfter` and `powerSleep` for mains power). `quickintosh-idled` reads that file itself and keeps its defaults when the file is broken: a damaged setting must not turn auto-lock off. Nothing in the shell locks on idle.
10. **QML traps** (checked by `tools/lint-qml.py`): a property named `onX: ...` beside a property `x` is parsed as a signal handler, so use an alias (see `Theme.onAccent`); `font.pixelSize` is an int; a property with the name of a function in the same object hides the function; Qt's JavaScript has no `flatMap`, `flat`, `replaceAll`, `Object.fromEntries`, `findLast`, `trimEnd` or `||=`, and a regular expression with `/u` takes a whole emoji for half of one, and `Array.from(text)` cuts one in half (`[...text]` does not); a destroyed object in a `property var` does not turn `null` (in a `property QtObject` it does); no symbolic links in `overlay/`. On the laptop, upstream directories of the overlay can be links into the read-only `/nix/store`: let `deploy.sh` write there, not `cp`.
11. **The shell does no work while nothing happens, and knows there can be two monitors:**
    - Services follow signals, not timers: brightness watches the sysfs file, fullscreen asks Hyprland's socket, network follows `nmcli monitor`, the Dock's window list comes from its worker (`tahoedock/window_query.py`). Do not add a poll that starts a process while no panel is open.
    - In helperd, do not use `zbus::blocking::connection::Builder::system()` directly: its thread pool wakes the CPU twice a second per thread for ever. Use `system_bus()`.
    - Menu bar plugins: `MenuBarExtrasState.qml` holds the manifests, the polls and the `menubarExtras` IPC target once for all monitors; `MenuBarExtras.qml` only draws. Do not add per-bar timers or IPC handlers.
    - Panels that open on the focused monitor take their screen from `FocusedScreen` with `held` set while shown. Do not bind `screen` directly to `Hyprland.focusedMonitor`: the open panel would jump.
    - The Dock stays on one display and moves when the pointer rests at the Dock's edge of another.
    - Settings is a separate process with its own singletons. Automatic rules must check `FocusState.primary`, and their setting must live in `ShellConfig`.
    - Learned picks live in `~/.local/state`: `tinycast/history.json` and `quickintosh/spotlight-picks.json`. Delete a file to reset it.

---

## Multi-Model Delegation Policy (T3 Code)

When delegating tasks via `delegate_task`, route by task difficulty and sensitivity:

| Tier | Provider (`providerInstanceId`) | Model (`model`) | When to Use |
|---|---|---|---|
| **Hard / High-Stakes** | `claudeOfficial` (*Claude (Official)*) | `claude-opus-5-5` (or `claude-fable-5-2` / `claude-sonnet-5-5`) | Architecture, security/auth reviews, C/C++/Rust concurrency & Wayland bugs, Hyprland plugin/compositor work, tricky macOS-parity polish, final code reviews. |
| **Cheap / Throwaway** | `claudeAgent` (*Claude (Router)*) | `Vultr/deepseek-v4.1-flash-1017:free` | Broad code sweeps, first-pass bug hunting, boilerplate, docs, log scanning, quick QML/script checks. **Always independently verify its findings before acting or editing.** |

**Strict Privacy Rule:** Never send secrets, tokens, private keys, passwords, SSH configs, or sensitive user data to `claudeAgent` (*Claude (Router)* / free DeepSeek). Keep anything sensitive strictly on `claudeOfficial`, `antigravity`, `codex`, or local models.

