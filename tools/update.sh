#!/usr/bin/env bash
# Bring this machine to the newest release, in one step. Run it on the laptop:
#   tools/update.sh            fetch the newest release, install it, and compare the health of the
#                              session before and after
#   tools/update.sh --check    only say whether there is a newer one
#   tools/update.sh --anyway   go on although tools/preflight.sh found something missing
# It moves this checkout forward to the release tag (never back, never over local changes), then
# runs preflight.sh, smoke-live.sh, deploy.sh all and smoke-live.sh again. What the health check
# complained about before is no reason to blame the update: only new complaints are.
# Never as root. The plugin and the files under /etc are not touched; it says when they changed.
set -euo pipefail
cd "$(dirname "$0")/.."
say() { echo "update: $*"; }
fail() { echo "update: $*" >&2; exit 1; }

CHECK=0; ANYWAY=0; FROM=""
while [ $# -gt 0 ]; do
    case "$1" in
        --check) CHECK=1 ;;
        --anyway) ANYWAY=1 ;;
        --install-from) FROM="${2:?}"; shift ;;   # internal: the second half, run by the new version
        *) echo "usage: $0 [--check] [--anyway]" >&2; exit 2 ;;
    esac
    shift
done
[ "$(id -u)" != 0 ] || fail "run it as yourself, not as root"

INSTALLED="$HOME/.local/state/better-quickintosh/installed"
# The commit of the last complete `deploy.sh all`, if this checkout knows it.
installed_commit() {
    local c
    c="$(awk -F '\t' '$1 == "all" && $4 == "" { print $3 }' "$INSTALLED" 2>/dev/null || true)"
    [ -n "$c" ] && git rev-parse -q --verify "${c%-dirty}^{commit}" 2>/dev/null || true
}

if [ -z "$FROM" ]; then
    git rev-parse --is-inside-work-tree >/dev/null 2>&1 ||
        fail "this copy has no git history (made by sync-to-laptop.sh?): git clone https://github.com/Bruno-Alumn/better-quickintosh and run it there"
    git fetch -q --tags origin main || fail "cannot reach the repository"
    TAG="$(git tag -l 'v[0-9]*' --merged FETCH_HEAD --sort=-version:refname | head -n1)"
    [ -n "$TAG" ] || fail "there is no release yet"
    BEFORE="$(git rev-parse HEAD)"
    NEW="$(git rev-parse "$TAG^{commit}")"
    AHEAD=0
    if git merge-base --is-ancestor "$NEW" HEAD; then NEW="$BEFORE"; [ "$(git rev-parse "$TAG^{commit}")" = "$BEFORE" ] || AHEAD=1; fi
    LAST="$(installed_commit)"
    if [ "$LAST" = "$NEW" ]; then say "$TAG is installed, nothing to do"; exit 0; fi
    if [ "$AHEAD" = 1 ]; then say "this checkout is ahead of $TAG and not installed"
    else say "$TAG is available (installed: $(awk -F '\t' '$1 == "all" { print $2 }' "$INSTALLED" 2>/dev/null | grep . || echo unknown))"; fi
    [ "$CHECK" = 0 ] || exit 0
    [ -z "$(git status --porcelain --untracked-files=no)" ] || fail "there are local changes here (git status); commit or stash them first"
    if [ "$NEW" != "$BEFORE" ]; then
        # Fast-forward the branch, or move a detached checkout; anything else is for the owner to decide.
        git merge -q --ff-only "$NEW" 2>/dev/null || fail "this checkout has commits of its own; merge $TAG yourself"
    fi
    # From here on with the scripts of the new release.
    set -- --install-from "${LAST:-$BEFORE}"
    [ "$ANYWAY" = 0 ] || set -- "$@" --anyway
    exec bash tools/update.sh "$@"
fi

TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
VERSION="$(cat VERSION)"

say "checking this machine"
if ! tools/preflight.sh > "$TMP/preflight" 2>&1; then
    grep -A3 '^FAIL' "$TMP/preflight" || cat "$TMP/preflight"
    [ "$ANYWAY" = 1 ] || fail "nothing was installed; $0 --anyway goes on regardless"
fi

# The complaints of the health check, without the numbers in them.
# It exits 1 when it has any, which must not end this script.
complaints() {
    tools/smoke-live.sh > "$TMP/health" 2>/dev/null || true
    sed -n 's/^FAIL  //p' "$TMP/health" | sed 's/[0-9][0-9]*/N/g' | sort -u
}
complaints > "$TMP/before"
say "installing $VERSION"
RC=0
tools/deploy.sh all || RC=$?
sleep "${UPDATE_SETTLE:-4}"   # the shell and the daemons have just started
complaints > "$TMP/after"

echo
awk -v v="$VERSION" '/^## /{ on = ($2 == v); next } on' CHANGELOG.md
if ! git diff --quiet "$FROM" HEAD -- plugin; then say "the Hyprland plugin changed too: tools/deploy.sh plugin, then log out and in"; fi
if ! git diff --quiet "$FROM" HEAD -- system; then say "files for /etc changed too: sudo system/apply-root-fixes.sh"; fi
comm -13 "$TMP/before" "$TMP/after" > "$TMP/new"
grep -q '^[0-9]* passed, ' "$TMP/health" || echo "the health check itself did not finish" >> "$TMP/new"
if [ -s "$TMP/new" ]; then
    say "the health check found problems that were not there before:" >&2
    sed 's/^/    /' "$TMP/new" >&2
    RC=1
fi
if [ "$RC" != 0 ]; then
    say "$VERSION is installed, but not everything went well. Details: tools/smoke-live.sh. Back to before: tools/deploy.sh rollback" >&2
    exit 1
fi
[ ! -s "$TMP/after" ] || say "$(grep -c . "$TMP/after") older problems remain (tools/smoke-live.sh)"
say "$VERSION is installed and running"
