# Better Quickintosh

A set of native daemons, a Hyprland plugin and shell patches on top of
[Quickintosh](https://github.com/Quickintosh/quickintosh) (Hyprland + Quickshell)
that make an Arch/EndeavourOS laptop behave more like a Mac: real minimize,
a menu-bar ceiling for windows, Touch ID everywhere, True Tone and
auto-brightness from the webcam, a Raycast-style launcher, Sequoia window
snapping, menu bar plugins and a clipboard that syncs with your other devices
over Tailscale.

It is built for and tested on one machine: an **HP ENVY 13-aq1xxx**
(i7-10510U, Intel UHD + MX250, Synaptics 06cb:00c9 fingerprint reader).
Hardware parts (fan curves, RAPL limits, the webcam light sensor) are specific
to that laptop. Many paths still assume the user `hotpe`.

## What's in here

| Path | What it is | Language |
|---|---|---|
| `plugin/macos-topbar-ceiling` | Hyprland 0.57.2 plugin: windows can't be dragged under the menu bar; advertises minimize/maximize to every client and routes minimize requests | C++ |
| `rust/crates/quickintosh-helperd` | Hardware daemon: fan curve + thermal failsafe (hp-wmi), RAPL, brightness socket, battery alerts, suspend-time locking, lock-screen Touch ID | Rust |
| `rust-ambientd` | True Tone + auto-brightness using the webcam as a light sensor (V4L2) | Rust |
| `rust/crates/tinycast-rs` | Launcher: apps, calculator, clipboard history, snippets, Force Quit, window switcher | Rust |
| `rust/crates/quickintosh-idled` | Idle dim / lock / sleep on battery (ext-idle-notify-v1), run as the `quickintosh-idled` user service | Rust |
| `rust/crates/sequoia-snap-rs` | Edge-drag snap preview overlay | Rust |
| `rust/crates/tailclip-rs` | Clipboard + file sync hub over Tailscale, with a Wayland agent | Rust |
| `tailclip/` | TailClip clients for macOS, Windows and Android, plus the web UI | Python / PowerShell / JS |
| `c/macos-polkit-agent` | Polkit authentication dialog with Touch ID | C (GTK4/libadwaita) |
| `c/macos-keyring-prompter` | GNOME Keyring unlock prompt with Touch ID | C (GTK4/libadwaita/gcr) |
| `c/brightness-send` | Brightness-key client: one datagram to helperd, script fallback (rewritten; the original source was lost) | C |
| `hypr/` | Hyprland Lua config: Cmd key mapping, window behaviour, snapping, trackpad gestures, hyprlock | Lua |
| `overlay/` | Modified Quickintosh QML files (only the files that differ from upstream) | QML / JS / Python |
| `system/` | Files installed under `/etc` (PAM, TLP, sysctl, udev, sshd, firewalld) and `apply-root-fixes.sh` | conf |
| `config/` | User config: Ghostty, GTK, PipeWire/WirePlumber, fan curve, ambient settings | conf |
| `config/quickintosh/menubar.d/` | Menu bar plugins (audio output, display and energy, TailClip): a JSON manifest plus an optional script. They replaced the tray icons helperd used to draw. Format: `docs/menubar-plugins.md`; CLI: `quickintosh-menubar` | JSON / sh / Python |
| `tools/` | `verify-offline.sh` (every check that needs no laptop), `check-hypr-api.py` with `hypr-api.json` (every use of the Hyprland API in the repo, checked against the API of 0.57.2), `lint-qml.py`, `deploy.sh` (repo → live system), `preflight.sh` (what this machine has and lacks, before a deploy), `smoke-live.sh` (health check of the running session), `rebase-store-paths.py` (used by deploy), `import-live.sh` (live → repo), `bq-input.py` (scripted input for UI tests) | sh / Python |

## How it behaves

- **Displays.** Unplugging a display fits its windows to the remaining one;
  plugging it back restores them. Closing the lid with a display connected
  turns the built-in panel off, and opening it turns it back on. The Dock
  stays on one display and moves when the pointer rests at the bottom edge of
  another. Open panels stay on the monitor they were opened on.
- **Keyboards.** Shortcuts on punctuation and digit keys are bound by key
  position, so they work on any layout.
- **Idle.** On battery the laptop dims, locks and sleeps after 3, 5 and 15
  minutes. Settings > Lock Screen > Automatic Locking changes that, and can turn
  on locking and sleep on the power adapter (off by default). A call holds all
  three back and music holds back sleep, except at 10 % battery or less. The
  display also stays awake while the screen is shared or recorded.
- **Night Shift** can follow sunset and sunrise (Settings > Displays, the
  Display menu, or `quickintosh ipc call nightShift schedule sun|off|toggle`).
  The times are computed on the laptop.
- **Search.** Tinycast and Spotlight match initials (`vsc`), typing mistakes
  and text without accents (`camara`), and put what you picked last time for
  the same text first. The picks are kept in `~/.local/state` and never leave
  the laptop.
- **Devices.** The battery, backlight, camera and fan are found by looking,
  not by name, and a feature whose device is missing switches itself off.

## Build and install

On the laptop, from a checkout:

```sh
tools/preflight.sh         # read-only: what this machine has and lacks (Hyprland version, tools, devices)
tools/deploy.sh all        # build Rust + C, install to ~/.local/bin, copy overlay + hypr config
sudo system/apply-root-fixes.sh   # root-only changes (see below)
```

`deploy.sh` backs up every file it replaces under
`~/.local/state/better-quickintosh/backup/`. It reloads Hyprland after config
changes and restarts the shell after overlay changes. Quickshell's hot reload
leaves duplicate panels on this config, so a full restart is needed. If a new
Hyprland config brings errors, it puts the previous one back. `deploy.sh all`
builds everything first, so a failed build installs nothing.

`overlay/` is made for one release of Quickintosh. To bring the installed one to it
(also after a release here that says so), with this checkout on top:

```sh
tools/update-quickintosh.sh fetch     # downloads beside the running one, changes nothing else
# log out, then from a text console (Ctrl+Alt+F3) or over SSH:
tools/update-quickintosh.sh install
```

It switches off Quickintosh's own updates, which would move past the release that fits.
The first time, let Nix trust Quickintosh's downloads, or it would compile for hours:

```sh
printf 'extra-substituters = https://quickintosh.cachix.org\nextra-trusted-public-keys = quickintosh.cachix.org-1:B04vWXj0jhmDGZ+w3MRFzVxnrEScH+x6uO9GyOlHp6A=\n' | sudo tee /etc/nix/quickintosh.conf
echo '!include quickintosh.conf' | sudo tee -a /etc/nix/nix.conf
sudo systemctl try-restart nix-daemon
```

Later, to get the newest release (from a checkout made with `git clone`):

```sh
tools/update.sh           # fetch, check the machine, install, compare its health before and after
```

If a deploy makes something worse, take it back:

```sh
tools/deploy.sh rollback          # undo the last deploy (run it again to redo it)
tools/deploy.sh history           # earlier deploys; `rollback STAMP` goes back to before one
tools/deploy.sh version           # which release is installed
```

A shell, daemon or Hyprland config that does not start after a deploy goes back to
its previous version by itself.

`rollback` covers everything `deploy.sh` replaces or adds, the plugin included, but not
`system/apply-root-fixes.sh`. Changes per release are in [CHANGELOG.md](CHANGELOG.md).

```sh
tools/deploy.sh restart-daemons   # helperd, ambientd and the snap overlay, in the session
tools/deploy.sh plugin            # test, build and install the Hyprland plugin (next login)
```

Before deploying, run the offline checks on any Mac or Linux machine:

```sh
tools/verify-offline.sh   # shell, Python, JSON, Lua, Hyprland API, QML lint, C/C++ unit tests, repo rules
make -C c test            # only the auth and brightness unit tests
make -C plugin/macos-topbar-ceiling test   # only the ceiling geometry tests
```

The Lua check loads the whole Hyprland config against a fake of the 0.57.2 API
and drives its shortcuts, gestures and drags. The fake refuses what Hyprland
refuses, because it reads the same record of the real API (`tools/hypr-api.json`,
taken from the Hyprland source by `tools/hypr-api-extract.py`) as the check that
scans the Lua inside the QML, Python, Rust and shell files.

After a deploy, on the laptop:

```sh
tools/smoke-live.sh            # config errors, plugin, daemons, runtime files, power limits; changes nothing
tools/smoke-live.sh --active   # also reloads the config and steps the backlight by one and back
```

Building needs `cargo`, `gcc`, `pkg-config`, and the `gtk4`, `libadwaita`,
`polkit` and `gcr-4` development files. The plugin builds against the
Hyprland 0.57.2 headers. It hooks Hyprland internals, so **rebuild it
after every Hyprland update**, or hold the package. The plugin's Makefile
refuses to build against other headers, and `deploy.sh all` leaves the plugin
alone.

**polkit 127 and newer** can run the authentication helper from
`polkit-agent-helper.socket` instead of a setuid binary. If every password
dialog fails at once after an update, neither is available;
`apply-root-fixes.sh` checks this and prints the command to run.

With the socket helper, a dialog you dismiss was counted by `pam_faillock` as
a wrong password: three dismissed dialogs in 15 minutes locked password login
for 10. `apply-root-fixes.sh` replaces `/etc/pam.d/polkit-1` with a version
that stops counting those (wrong passwords still count). It only does so if
that file and `/etc/pam.d/system-auth` are the ones it was written against,
keeps a backup, and prints how to undo it. `sudo` and the login screen don't
read this file.

## Security review (2026-12-17)

The code was reviewed, and these fixes were made and checked on the laptop:

- **Polkit / keyring dialogs:** cancelling a prompt deadlocked the agent.
  Reproduced (`pkexec` killed → agent stuck in a futex wait) and fixed. The
  polkit dialog now stops after 2 wrong passwords, so `pam_faillock` can't
  lock you out of sudo, login and the lock screen. The keyring prompter no
  longer stores your **login** password for Touch ID: any program running as
  you could decrypt that credential. To use Touch ID for the keyring, give the
  keyring its own password.
- **Suspend:** helperd now holds the sleep inhibitor until Hyprland reports
  the session as locked. Before, it only waited until a hyprlock process
  existed. Locking takes about 150 ms. Check it with
  `quickintosh-helperd --session-locked`.
- **Lock screen:** fingerprint unlock goes back to the password after 5 failed
  scans.
- **Dock:** a window class can no longer run as a shell command. Tested with
  a window whose class was `evil;touch /tmp/bq-pwned`.
- **Tinycast:** Force Quit keeps the selected PID when the list re-sorts, and
  refuses to kill Hyprland or the shell. File search can no longer be turned
  into `fd --exec`.
- **TailClip:** fixed stored XSS through `/api/files?inline=1`. The token file
  and history are now private (0600/0700), and the token is no longer written
  to the journal. Password-manager copies are skipped, and a lag bug that
  silently stopped remote → Linux sync is fixed.
- **Keys:** Cmd+Z/S/X no longer send Ctrl+Z (suspend job) / Ctrl+S (freeze
  output) to terminals.
- **Fans / power:** an unreadable temperature sensor now counts as hot, not
  50 °C. The PL1 power limit is capped at 25 W. A helperd left over from a
  crashed compositor is replaced instead of running twice.
- **Notifications:** clicking one no longer opens arbitrary file types and no
  longer pulls windows out of scratchpads.
- **System** (`apply-root-fixes.sh`): stops loading `ec_sys` with write
  support, and stops `tlp.d/02` from overriding the battery profile.
- **Idle lock:** moved out of the snap overlay into `quickintosh-idled`, a
  small systemd user service (restarted if it crashes). The battery times and the
  action script can be overridden with `QI_IDLE_TIMEOUTS` / `QI_IDLE_ACTION`.
- **Status files out of `/tmp`:** the snap preview, lock-screen Touch ID text,
  caffeine flag, fan/power/recording state and timers now live in
  `$XDG_RUNTIME_DIR` (private to the user). Before, any local account could,
  for example, put text on the lock screen or turn off idle lock. Spotlight's
  image-search temp file and the upstream infinite-desktop flags still use `/tmp`.
- **Paths:** `/home/hotpe` is gone from code and config (`$HOME`, `%h`, `~`,
  `os.getenv("HOME")`). The Rust daemons find
  `wl-clipboard`, `hyprsunset` and `.desktop` files through `PATH` instead of
  pinned `/nix/store` hashes.
- **Survives Quickintosh updates:** files here pin `/nix/store` paths from the
  bundle they were written against (Python envs, Hyprland plugins, the portal
  unit). `deploy.sh` now runs `tools/rebase-store-paths.py`, which rewrites
  any path that no longer exists to the installed bundle's (matching against
  the bundle's own copy of the same file), and skips a file it can't resolve.
  The login wrapper (`scripts/hyprland-macos-scroll`) finds Hyprland through
  `installation.json`, then `PATH`, then the old pinned path. Helper scripts
  rely on `PATH` instead of pinned fallbacks.
- **Hangups:** the snap overlay exits when the compositor goes away instead of
  spinning on a dead socket.
- **Launcher stays responsive:** `> command` / `$ command` and dictionary
  lookups run on a worker thread (shows "Running…"), with no stdin and a 30 s
  limit that kills the whole process group. Before, `> cat` froze the launcher
  for good.

### Known issues / not done yet

- **0.7.0 and later need the Quickintosh of 2026-12-23 or newer.** Update
  Quickintosh first with `tools/update-quickintosh.sh`; a deploy then builds the live shell
  directory anew from the installed version. With an older Quickintosh stay on `v0.6.2`;
  `deploy.sh` notices and leaves the shell alone.
- The "classic" keyboard profile in Settings does nothing here: the shortcuts are
  those of `hypr/macos-keys.lua` in both.
- Lock-screen Touch ID is a helperd watchdog around `fprintd-verify`
  (`fingerprint:enabled = false` in hyprlock). The watchdog exists because of a
  sensor timeout. Switching to hyprlock's built-in fingerprint support needs
  testing with a finger on the sensor.
- `config/` (Ghostty, GTK, PipeWire, WirePlumber, inputrc, and seeded Quickintosh defaults) is deployed via `tools/deploy.sh config` (and `all`), rebasing `/nix/store` paths like `config/gtk-3.0/gtk.css` automatically.
- TailClip now lives in its own repo, https://github.com/Bruno-Alumn/TailClip,
  and updates itself from its releases (`tailclip update`). `deploy.sh` builds
  the old copy in `rust/crates/tailclip-rs` but never installs it, so the two
  don't fight over `~/.local/bin/tailclip-rs` or `tailclip-hub.service`.
- The webcam light sensor blinks the camera LED every few minutes, unless
  Settings > Displays > Check the light is set to "Only After Unlocking".
- Several helpers poll (Dock window state, hyprlock labels, `/proc` scans), so
  idle CPU is low but not zero.

## License

GPL-3.0, the same as Quickintosh, since `overlay/` contains modified
Quickintosh files. Not affiliated with Apple. macOS, Touch ID and True Tone
are Apple trademarks and are used here only to describe behaviour.
