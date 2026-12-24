# Changelog

Versions follow `VERSION`. Until 1.0.0 every release is a pre-release: it passed
the offline checks but may not have run on the laptop yet. Each entry says so
under **Not tested**.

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
