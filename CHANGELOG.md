# Changelog

Versions follow `VERSION`. Until 1.0.0 every release is a pre-release: it passed
the offline checks but may not have run on the laptop yet. Each entry says so
under **Not tested**.

## 0.6.2 - 2026-12-24

### Fixed

- The menu under the name of Activity Monitor in the menu bar opens again. It used
  a JavaScript method that Qt does not have, which only shows when it is called.

### Added

- `lint-qml.py` reports JavaScript that Qt's engine lacks (`flatMap`, `replaceAll`,
  `Object.fromEntries`, `||=` and others), in QML and in the libraries beside it.

### Not tested

- The menu itself on the laptop. That the method is missing, and that its
  replacement works, was checked in Quickshell 0.3.2 with Qt 6.12.

## 0.6.1 - 2026-12-24

### Fixed

- **Joining a Wi-Fi network with a password.** The Wi-Fi panel hid the password
  field before it read it, and the field empties itself when hidden, so an empty
  password was sent and the network could not be joined. In every version since
  the panel started clearing the field (before 0.1.0). Networks that were already
  saved were not affected.

### Not tested

- Joining a real network on the laptop. The order of the two steps was checked
  in a running Quickshell.

## 0.6.0 - 2026-12-24

No deploy onto a Quickintosh it does not fit.

### Added

- `tools/check-overlay-fit.py` compares our shell files with the Quickintosh they
  are laid over and lists what would keep the shell from starting: types and
  modules that are gone or renamed. `deploy.sh` runs it first and leaves the shell
  as it is when something does not fit; `preflight.sh` reports it.
- `preflight.sh` also says when Quickintosh was updated to a version the overlay
  was not made for.

### Known problem

- **The overlay does not work on the Quickintosh of 2026-12-23** (`9c4cdfa`): the
  shell does not start with it, checked by running it. Upstream reorganised its
  sources that day. It works on the version it was made for (before 2026-12-17).
  Do not update Quickintosh on the laptop until a release says it is supported.

### Fixed

- `deploy.sh overlay` no longer copies Python cache files.

### Not tested

- Not run on the laptop. The check gave the right answer for both versions of
  Quickintosh named above.

## 0.5.0 - 2026-12-24

You decide how often the camera looks at the light.

### Added

- Settings > Displays > Check the light: every minute, every few minutes (as
  before), every 10 minutes, or only after unlocking. The camera is the light
  sensor for True Tone and automatic brightness, and its light blinks at every
  look. With the last choice it never does so by itself while you work; "Adapt
  Now" still works.

### Not tested

- Not run on the laptop. The daemon's timing has unit tests, and the Settings page
  was opened in Quickshell; no real camera was involved.

## 0.4.0 - 2026-12-24

One command to update the laptop.

### Added

- `tools/update.sh` fetches the newest release, checks the machine, installs it
  and prints what is new. It compares the health check from before and after, so
  only problems the update caused count, and says how to go back. It also says
  when the plugin or the files under `/etc` changed, which it does not install.
  `--check` only looks.

### Not tested

- Not run on the laptop. The script ran with real git repositories and stand-ins
  for the deploy and the health check.

## 0.3.0 - 2026-12-24

Automatic locking you can set, on battery and on the power adapter.

### Added

- Settings > Lock Screen > Automatic Locking now has the times for battery (dim,
  lock, sleep) and for the power adapter (lock, sleep). Before, the battery times
  were fixed, and the page said "off" while the laptop did lock after 5 minutes.
- Locking on the power adapter also turns the display off, waits for calls, and
  works when the shell is not running. It is still off unless you turn it on.
  A change takes effect at once.

### Changed

- "Lock Automatically When Idle" is about the power adapter only. If you had it
  on, battery now follows its own time (5 minutes unless changed).

### Not tested

- Not run on the laptop. The idle service was tried against a live Wayland
  compositor with a made-up power adapter, the Settings page in Quickshell.

## 0.2.0 - 2026-12-24

A deploy that breaks something repairs it by itself.

### Added

- If the shell does not start with the new files, `deploy.sh` puts the previous
  ones back, starts the shell again and prints Quickshell's reason. Before, it
  left you without a menu bar and Dock. A shell that runs but is slow to answer
  is only reported.
- The same for a daemon that does not stay up: it goes back to its previous
  version.

### Fixed

- `deploy.sh` waited for the shell only over SSH. From a terminal in the session
  it now also checks that the shell came back.
- `quickintosh-idled` was reported as restarted even when it crashed at once.

### Not tested

- Not run on the laptop. That Quickshell exits when a config does not load was
  checked with Quickshell 0.3.1; the restart itself with stand-in programs.

## 0.1.0 - 2026-12-24

The first numbered release. It holds everything up to now, and makes a deploy
something you can take back.

### Added

- `tools/deploy.sh rollback` undoes the last deploy: replaced files come back,
  added files go, and the shell, Hyprland or daemons they belong to restart.
  `rollback STAMP` goes back several deploys at once, and a second `rollback`
  undoes the first. If a saved copy is missing, nothing is changed.
- `tools/deploy.sh history` lists the deploys, `tools/deploy.sh version` says
  which release is installed. `smoke-live.sh` and Settings > About show it too.
- Every push is checked on GitHub: the offline suite, and a build and test of the
  Rust daemons and the auth dialogs on current Arch Linux.
- `VERSION`, this changelog, and `tools/release.sh`.
- The offline suite runs its groups and Python tests side by side.

### Fixed

- Two deploys within one second no longer share a backup directory, where the
  second overwrote the copies of the first.

### Not tested

- None of the changes since 2026-12-17 have run on the laptop. Deploys made
  before this release have no record to roll back from. `rollback` does not
  cover the root-only files of `system/apply-root-fixes.sh`, which keeps its own
  backups, or preferences that a deploy created because they were missing.
