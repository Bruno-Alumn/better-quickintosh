#!/usr/bin/env bash
# Publish the release named in VERSION: check, tag, push, GitHub release.
#   tools/release.sh           needs a clean `main` and a "## X.Y.Z - DATE" entry in CHANGELOG.md
#   tools/release.sh --check   only say whether it could be released
# The tag is made only after the offline suite passed here and GitHub's checks passed for the
# pushed commit. Versions below 1.0.0 are published as pre-releases.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "release: $*" >&2; exit 1; }

case "$#:${1:-}" in 0:) CHECK=0 ;; 1:--check) CHECK=1 ;; *) echo "usage: $0 [--check]" >&2; exit 2 ;; esac
V="$(cat VERSION)"
[[ "$V" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "VERSION is '$V', not X.Y.Z"
NOTES="$(awk -v v="$V" '/^## /{ on = ($2 == v); next } on' CHANGELOG.md)"
# Not ${NOTES//[[:space:]]/}: the bash of macOS needs many minutes for a long entry.
[[ "$NOTES" = *[![:space:]]* ]] || fail "CHANGELOG.md has no entry for $V"
[ "$(git branch --show-current)" = main ] || fail "not on main"
[ -z "$(git status --porcelain)" ] || fail "uncommitted changes"
git fetch -q --tags origin main
git merge-base --is-ancestor origin/main HEAD || fail "origin/main has commits that are not here"
! git rev-parse -q --verify "refs/tags/v$V" >/dev/null || fail "v$V exists already: raise VERSION"
# The repository is public. A fresh clone has no identity of its own, and git then takes the global one.
# Counted, not `grep -q`: that stops reading early, git dies of it, and pipefail makes a pass of the failure.
MAILS="$(git log origin/main..HEAD --format='%ae%n%ce' | grep -vc '@users\.noreply\.github\.com$' || true)"
[ "$MAILS" = 0 ] ||
    fail "a commit carries a private e-mail address: set user.email of this clone to the noreply one"
VERIFY_STRICT=1 tools/verify-offline.sh || fail "the offline checks failed"
if [ "$CHECK" = 1 ]; then echo "release: $V is ready"; exit 0; fi

git push -q origin HEAD:main
SHA="$(git rev-parse HEAD)"
echo "release: waiting for the checks of ${SHA:0:7} on GitHub"
for WORKFLOW in check.yml shell.yml hyprland.yml; do
    RUN=""
    for _ in $(seq 30); do
        RUN="$(gh run list --workflow "$WORKFLOW" --commit "$SHA" --event push --json databaseId --jq '.[0].databaseId // empty')"
        [ -z "$RUN" ] || break
        sleep 4
    done
    [ -n "$RUN" ] || fail "GitHub started no $WORKFLOW for $SHA"
    # GitHub not answering (no network, too many questions this hour) says nothing about the checks: ask again.
    VERDICT=""
    for _ in $(seq 70); do
        gh run watch "$RUN" --interval 30 >/dev/null 2>&1 || true
        VERDICT="$(gh run view "$RUN" --json conclusion --jq '.conclusion // empty' 2>/dev/null || true)"
        [ -z "$VERDICT" ] || break
        sleep 60
    done
    [ "$VERDICT" = success ] || fail "$WORKFLOW: ${VERDICT:-no answer from GitHub}. gh run view $RUN --log-failed"
done

PRE=(); case "$V" in 0.*) PRE=(--prerelease) ;; esac
git tag -a "v$V" -m "Better Quickintosh $V" "$SHA"   # not HEAD: it may have moved meanwhile
git push -q origin "v$V"
printf '%s\n' "$NOTES" | gh release create "v$V" --verify-tag --title "Better Quickintosh $V" --notes-file - ${PRE[@]+"${PRE[@]}"}
