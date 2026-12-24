#!/usr/bin/env python3
"""Rewrite stale /nix/store paths in a file to the ones of the installed Quickintosh bundle.

    rebase-store-paths.py SRC DST [--ref UPSTREAM_FILE]

Repo files pin store paths (python envs, Hyprland plugins, ...) from the bundle they
were written against. After Quickintosh updates, those hashes may no longer exist.
For each path in SRC that is missing on this machine:

  1. if --ref is given (the bundle's own copy of the same file), map it to the path
     with the same package name there, matching the n-th distinct hash of that name
     in SRC to the n-th one in REF (several python3 envs share one name). A package that
     only changed its version there counts as the same one if both files have equally
     many of it;
  2. otherwise use the package with the same name in the bundle's closure, if there
     is exactly one.

Paths that still exist are left alone. Writes DST, reports each rewrite on stderr,
and exits 1 (writing nothing) if any path can't be resolved.
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

VERSION_RE = re.compile(r"\d+(?:\.\d+)+")
STORE_RE = re.compile(r"/nix/store/([a-z0-9]{32})-([A-Za-z0-9._+=?-]+)")


def bundle_path() -> Path:
    state = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
    data = json.loads((state / "quickintosh-arch/installation.json").read_text(encoding="utf-8"))
    return Path(data["bundle"]).resolve(strict=True)


def closure(bundle: Path) -> list[str]:
    # Never a world-writable directory: another user could plant a cache there.
    cache_dir = Path(os.environ.get("XDG_RUNTIME_DIR") or Path.home() / ".cache/quickintosh")
    cache = cache_dir / f"qi-closure-{bundle.name}.txt"
    try:
        cached = cache.read_text(encoding="utf-8").split()
    except OSError:
        cached = []
    if cached:
        return cached
    out = subprocess.run(
        ["nix-store", "-qR", str(bundle)], check=True, capture_output=True, text=True
    ).stdout
    try:
        cache_dir.mkdir(parents=True, exist_ok=True)
        # deploy.sh runs this once per file: never let another run read half a list.
        tmp = cache.with_name(f"{cache.name}.{os.getpid()}")
        tmp.write_text(out, encoding="utf-8")
        tmp.replace(cache)
    except OSError:
        pass
    return out.split()


def distinct_by_name(text: str) -> dict[str, list[str]]:
    """name -> distinct store roots ("/nix/store/<hash>-<name>") in order of appearance."""
    seen: dict[str, list[str]] = {}
    for m in STORE_RE.finditer(text):
        root = m.group(0)
        lst = seen.setdefault(m.group(2), [])
        if root not in lst:
            lst.append(root)
    return seen


def newer_version(root: str, ours: dict[str, list[str]], theirs: dict[str, list[str]]) -> str | None:
    """The counterpart in `theirs` of a package whose version number is another one there."""
    plain = VERSION_RE.sub("*", STORE_RE.fullmatch(root).group(2))
    a, b = ([r for n, roots in names.items() if VERSION_RE.sub("*", n) == plain for r in roots] for names in (ours, theirs))
    return b[a.index(root)] if len(a) == len(b) else None


def main(argv: list[str]) -> int:
    args = argv[1:]
    ref = None
    if "--ref" in args:
        i = args.index("--ref")
        if i + 1 >= len(args):
            print("rebase: --ref needs a file", file=sys.stderr)
            return 2
        ref = args[i + 1]
        del args[i : i + 2]
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    src, dst = args
    text = Path(src).read_text(encoding="utf-8")
    ours = distinct_by_name(text)

    mapping: dict[str, str] = {}
    missing = [(n, r) for n, roots in ours.items() for r in roots if not os.path.exists(r)]
    if missing:
        theirs = distinct_by_name(Path(ref).read_text(encoding="utf-8")) if ref and os.path.isfile(ref) else {}
        by_name: dict[str, list[str]] = {}
        need_closure = any(n not in theirs and not newer_version(r, ours, theirs) for n, r in missing)
        if need_closure:
            try:
                paths = closure(bundle_path())
            except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as e:
                print(f"rebase: {src}: can't read the installed bundle: {e}", file=sys.stderr)
                return 1
            for p in paths:
                m = STORE_RE.fullmatch(p)
                if m:
                    by_name.setdefault(m.group(2), []).append(p)
        failed = []
        for name, root in missing:
            cand = None
            if name in theirs:
                idx = ours[name].index(root)
                cand = theirs[name][min(idx, len(theirs[name]) - 1)]
            elif newer_version(root, ours, theirs):
                cand = newer_version(root, ours, theirs)
            elif len(by_name.get(name, [])) == 1:
                cand = by_name[name][0]
            if cand and os.path.exists(cand):
                mapping[root] = cand
            else:
                failed.append(root)
        if failed:
            for r in failed:
                print(f"rebase: {src}: cannot resolve {r}", file=sys.stderr)
            return 1

    for old, new in mapping.items():
        print(f"rebase: {src}: {old} -> {new}", file=sys.stderr)
    # One pass over the original text, so a new path can never be rewritten a second time.
    text = STORE_RE.sub(lambda m: mapping.get(m.group(0), m.group(0)), text)
    Path(dst).write_text(text, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
