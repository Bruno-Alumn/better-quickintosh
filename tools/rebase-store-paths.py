#!/usr/bin/env python3
"""Rewrite stale /nix/store paths in a file to the ones of the installed Quickintosh bundle.

    rebase-store-paths.py SRC DST [--ref UPSTREAM_FILE]

Repo files pin store paths (python envs, Hyprland plugins, ...) from the bundle they
were written against. After Quickintosh updates, those hashes may no longer exist.
For each path in SRC that is missing on this machine:

  1. if --ref is given (the bundle's own copy of the same file), map it to the path
     with the same package name there, matching the n-th distinct hash of that name
     in SRC to the n-th one in REF (several python3 envs share one name);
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

STORE_RE = re.compile(r"/nix/store/([a-z0-9]{32})-([A-Za-z0-9._+=?-]+)")


def bundle_path() -> Path:
    state = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
    data = json.loads((state / "quickintosh-arch/installation.json").read_text())
    return Path(data["bundle"]).resolve(strict=True)


def closure(bundle: Path) -> list[str]:
    cache_dir = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp"))
    cache = cache_dir / f"qi-closure-{bundle.name}.txt"
    if cache.is_file():
        return cache.read_text().split()
    out = subprocess.run(
        ["nix-store", "-qR", str(bundle)], check=True, capture_output=True, text=True
    ).stdout
    try:
        cache.write_text(out)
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


def main(argv: list[str]) -> int:
    args = argv[1:]
    ref = None
    if "--ref" in args:
        i = args.index("--ref")
        ref = args[i + 1]
        del args[i : i + 2]
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    src, dst = args
    text = Path(src).read_text()
    ours = distinct_by_name(text)

    mapping: dict[str, str] = {}
    missing = [(n, r) for n, roots in ours.items() for r in roots if not os.path.exists(r)]
    if missing:
        theirs = distinct_by_name(Path(ref).read_text()) if ref and os.path.isfile(ref) else {}
        by_name: dict[str, list[str]] = {}
        need_closure = any(n not in theirs for n, _ in missing)
        if need_closure:
            for p in closure(bundle_path()):
                m = STORE_RE.fullmatch(p)
                if m:
                    by_name.setdefault(m.group(2), []).append(p)
        failed = []
        for name, root in missing:
            cand = None
            if name in theirs:
                idx = ours[name].index(root)
                cand = theirs[name][min(idx, len(theirs[name]) - 1)]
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
        text = text.replace(old, new)
        print(f"rebase: {src}: {old} -> {new}", file=sys.stderr)
    Path(dst).write_text(text)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
