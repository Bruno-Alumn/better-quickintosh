#!/usr/bin/env python3
"""Copy a specific TailClip history item by ID to the Wayland clipboard."""
import json
import os
import subprocess
import sys
import urllib.request
from pathlib import Path


def notify(title: str, body: str) -> None:
    try:
        subprocess.run(
            ["notify-send", "-a", "TailClip", "-t", "1800", title, body],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
    except OSError:
        pass


def find_text(item_id: str):
    """Text of the history item, or None if it is no longer in the recent history."""
    token = (Path.home() / ".config" / "tailclip" / "token").read_text(encoding="utf-8").strip()
    port = int(os.environ.get("TAILCLIP_PORT", "8787"))
    req = urllib.request.Request(
        f"http://127.0.0.1:{port}/api/history?limit=50",
        headers={"X-TailClip-Token": token},
    )
    with urllib.request.urlopen(req, timeout=1.5) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    for entry in data.get("items") or []:
        if str(entry.get("id")) == item_id:
            return entry.get("text") or entry.get("preview") or ""
    return None


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: tailclip-copy.py <item-id>", file=sys.stderr)
        return 2
    try:
        text = find_text(sys.argv[1])
    except (OSError, ValueError):
        notify("Copy Failed", "TailClip did not answer.")
        return 1
    if text is None:
        notify("Copy Failed", "This item is no longer in the history.")
        return 1
    try:
        subprocess.run(["wl-copy"], input=text.encode("utf-8"), check=True)
    except (OSError, subprocess.CalledProcessError):
        notify("Copy Failed", "The clipboard is not available.")
        return 1
    preview = " ".join(text.split())
    notify("Copied to Clipboard", preview if len(preview) <= 60 else preview[:59] + "…")
    return 0


if __name__ == "__main__":
    sys.exit(main())
