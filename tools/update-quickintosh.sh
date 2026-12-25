#!/usr/bin/env bash
# Bring the installed Quickintosh to the release that overlay/ is made for (tools/shell-rig/upstream-commit).
#   tools/update-quickintosh.sh fetch      download it beside the running one; changes nothing else
#   tools/update-quickintosh.sh install    switch to it, then deploy this checkout. Only while no
#                                          Quickintosh session runs: from a text console or over SSH
# Quickintosh's own installer upgrades every system package, refuses files that were edited (ours all
# are), and would bring the newest release instead of the one that fits. This only replaces what it put
# in the home directory. `install` needs no root and can be repeated.
# The version before stays in ~/.local/state/better-quickintosh/quickintosh-before.
set -euo pipefail
cd "$(dirname "$0")/.."
say() { echo "quickintosh: $*"; }
fail() { echo "quickintosh: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || fail "run it as yourself, not as root"

ROOT="$HOME/.local/share/quickintosh"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}"
RECORD="$STATE/quickintosh-arch/installation.json"
COMMIT="$(cat tools/shell-rig/upstream-commit)"
# Its own clean-up knows directories of builds/ by names of this form.
NEW="$ROOT/builds/quickintosh.bq${COMMIT:0:6}"
KEEP="$STATE/better-quickintosh/quickintosh-before"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
[ -s "$RECORD" ] || fail "there is no Quickintosh here: install it first (https://quickintosh.github.io)"
record() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get(sys.argv[2]) or "")' "$RECORD" "$1"; }

fetch() {
    local outputs name path
    grep -qs quickintosh.cachix.org /etc/nix/*.conf ||
        fail "Nix does not trust Quickintosh's downloads yet and would compile for hours; see README, 'Update Quickintosh'"
    outputs="$(curl -fsSL --max-time 30 "https://github.com/Quickintosh/quickintosh/releases/download/arch-$COMMIT/outputs.json")" ||
        fail "cannot reach the release of $COMMIT"
    mkdir -p "$NEW"
    for name in bundle graphics; do
        path="$(python3 -c '
import json, re, sys
path = json.loads(sys.argv[1])[{"bundle": "bundle", "graphics": "arch-mesa"}[sys.argv[2]]]
assert re.fullmatch(r"/nix/store/[a-z0-9]{32}-[A-Za-z0-9._+-]+", path), path
print(path)' "$outputs" "$name")"
        # No compiling: a path that is not in the cache is an error.
        nix --extra-experimental-features 'nix-command flakes' build --max-jobs 0 --out-link "$NEW/$name" "$path"
    done
    # These two are not in the cache. They stay what they are, and need a link of their own because the
    # old directory goes.
    for name in ardia discord; do
        path="$(record "$name")"
        if [ -n "$path" ] && path="$(readlink -e "$path")"; then nix-store --realise "$path" --add-root "$NEW/$name" >/dev/null; fi
    done
    say "${COMMIT:0:8} is downloaded"
}

install_it() {
    local name old hypr want
    [ -e "$NEW/bundle/arch/standalone.py" ] && [ -e "$NEW/graphics" ] || fail "run '$0 fetch' first"
    if [ -e "$XDG_RUNTIME_DIR/quickintosh-session.lock" ] && ! flock -n "$XDG_RUNTIME_DIR/quickintosh-session.lock" true; then
        fail "Quickintosh is running; log out first"
    fi
    python3 tools/check-overlay-fit.py "$NEW/bundle/shell" overlay || fail "overlay/ does not fit that version"
    # The plugin is built for one Hyprland.
    want="$(python3 -c 'import json; print(json.load(open("tools/hypr-api.json"))["hyprland_version"])')"
    hypr="$("$NEW/bundle/runtime/bin/Hyprland" --version 2>/dev/null | sed -n '1s/^Hyprland \([0-9.]*\).*/\1/p')"
    [ "$hypr" = "$want" ] || fail "that version has Hyprland $hypr, this repository is for $want"

    if [ "$(readlink -f "$(record bundle)")" != "$(readlink -f "$NEW/bundle")" ]; then
        mkdir -p "$KEEP"
        for name in bundle graphics; do
            old="$(readlink -e "$(record "$name")")" || continue
            rm -f -- "$KEEP/$name"
            nix-store --realise "$old" --add-root "$KEEP/$name" >/dev/null
        done
        # Its installer stops at files that are not as it left them. Keep those, then let it have them.
        python3 - "$RECORD" "$KEEP" <<'PY'
import hashlib, json, os, shutil, sys
from pathlib import Path
record, keep = Path(sys.argv[1]), Path(sys.argv[2])
data = json.loads(record.read_text())
shutil.copy2(record, keep / "installation.json")
for name, entry in data["files"].items():
    path = Path(name)
    if path.is_symlink() or not path.is_file():
        continue
    now = hashlib.sha256(path.read_bytes()).hexdigest()
    if now != entry.get("sha256"):
        copy = keep / "files" / path.relative_to(Path.home())
        copy.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, copy)
        entry["sha256"] = now
        print("quickintosh: edited here, kept a copy:", path)
new = record.with_suffix(".bq-new")
new.write_text(json.dumps(data, separators=(",", ":")) + "\n")
new.chmod(0o600)
os.replace(new, record)
PY
    fi
    # Its own updates would move on to releases that overlay/ is not made for.
    python3 - "$STATE/quickintosh-arch/updates/preferences.json" <<'PY'
import json, sys
from pathlib import Path
path = Path(sys.argv[1])
path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
data = json.loads(path.read_text()) if path.exists() else {}
path.write_text(json.dumps({**data, "autoDownload": False}) + "\n")
PY
    export QUICKINTOSH_REGISTER=external QUICKINTOSH_SKIP_SPOTIFY=1
    [ ! -e "$NEW/ardia" ] || export QUICKINTOSH_ARDIA_PACKAGE="$NEW/ardia"
    [ ! -e "$NEW/discord" ] || export QUICKINTOSH_DISCORD_PACKAGE="$NEW/discord"
    say "switching to ${COMMIT:0:8}"
    "$NEW/bundle/runtime/bin/python3" -I -B "$(readlink -f "$NEW/bundle")/arch/standalone.py" arch "$NEW/bundle" "$NEW/graphics"
    say "${COMMIT:0:8} is installed; now ours on top of it"
    tools/deploy.sh all
}

case "${1:-}" in
    fetch) fetch ;;
    install) install_it ;;
    *) echo "usage: $0 fetch|install" >&2; exit 2 ;;
esac
