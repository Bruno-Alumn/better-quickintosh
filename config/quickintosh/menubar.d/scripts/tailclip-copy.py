#!/usr/bin/env python3
"""Copy a specific TailClip history item by ID to the Wayland clipboard."""
import json
import os
import subprocess
import sys
import urllib.request
from pathlib import Path

if len(sys.argv) < 2:
    sys.exit(1)

item_id = sys.argv[1]
token = (Path.home() / ".config" / "tailclip" / "token").read_text(encoding="utf-8").strip()
port = int(os.environ.get("TAILCLIP_PORT", "8787"))

req = urllib.request.Request(
    f"http://127.0.0.1:{port}/api/history?limit=12",
    headers={"X-TailClip-Token": token},
)
with urllib.request.urlopen(req, timeout=1.5) as resp:
    data = json.loads(resp.read().decode("utf-8"))

for entry in data.get("items") or []:
    if entry.get("id") == item_id:
        txt = entry.get("text") or entry.get("preview") or ""
        p = subprocess.Popen(["wl-copy"], stdin=subprocess.PIPE)
        p.communicate(txt.encode("utf-8"))
        preview = " ".join(txt.split())
        if len(preview) > 60:
            preview = preview[:59] + "…"
        subprocess.run(
            ["notify-send", "-a", "TailClip", "-t", "1800", "Copied to Clipboard", preview],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        break
