#!/usr/bin/env python3
"""Dynamic macOS menu generator for the TailClip Universal Clipboard menu bar extra."""
import json
import os
import urllib.error
import urllib.request
from pathlib import Path

HOME = Path.home()
TOKEN_FILE = HOME / ".config" / "tailclip" / "token"
PORT = int(os.environ.get("TAILCLIP_PORT", "8787"))
COPY_SCRIPT = str(HOME / ".config" / "quickintosh" / "menubar.d" / "scripts" / "tailclip-copy.py")


def api_get(path: str, token: str):
    req = urllib.request.Request(
        f"http://127.0.0.1:{PORT}{path}",
        headers={"X-TailClip-Token": token},
    )
    with urllib.request.urlopen(req, timeout=0.6) as resp:
        return json.loads(resp.read().decode("utf-8"))


def main():
    token = ""
    try:
        token = TOKEN_FILE.read_text(encoding="utf-8").strip()
    except Exception:
        pass

    online = False
    problem = "" if token else "Not Set Up"
    peers = []
    history = []

    if token:
        try:
            info = api_get("/api/info", token)
            peers = info.get("peers") or []
            online = True
        except urllib.error.HTTPError as e:
            # The hub is running, so offering to start it would do nothing.
            problem = "Wrong Token" if e.code in (401, 403) else f"Error {e.code}"
        except Exception:
            problem = "Offline"

        if online:
            try:
                hist = api_get("/api/history?limit=5", token)
                history = hist.get("items") or []
            except Exception:
                history = []

    detail = f"Online · {len(peers)} device{'s' if len(peers) != 1 else ''}" if online else problem
    items = [{"type": "header", "label": "TailClip", "detail": detail}]

    if online and history:
        for entry in history[:5]:
            kind = entry.get("kind", "text")
            dev = entry.get("device") or entry.get("platform") or ""
            item_id = entry.get("id", "")
            if kind == "text":
                preview = " ".join((entry.get("preview") or entry.get("text") or "").split())
                if len(preview) > 38:
                    preview = preview[:37] + "…"
                if not preview:
                    preview = "(empty text)"
                items.append({
                    "type": "item",
                    "label": preview,
                    "subtitle": f"From {dev}" if dev else "Click to copy",
                    "command": ["python3", COPY_SCRIPT, item_id],
                })
            else:
                fname = entry.get("filename") or entry.get("preview") or "File"
                items.append({
                    "type": "item",
                    "label": f"{fname}",
                    "subtitle": f"File from {dev}" if dev else "Open in TailClip Hub",
                    "command": [str(HOME / ".local" / "bin" / "tailclip"), "open"],
                })
    elif online:
        items.append({"type": "info", "label": "No recent synced items"})
    elif not token:
        items.append({"type": "info", "label": "No TailClip token on this computer"})
    elif problem != "Offline":
        items.append({"type": "info", "label": "The hub is running but refused the request"})
    else:
        items.append({
            "type": "item",
            "label": "Start TailClip Hub",
            "command": ["systemctl", "--user", "start", "tailclip-hub"],
        })

    items.extend([
        {"type": "separator"},
        {
            "type": "item",
            "label": "Open TailClip Hub",
            "command": [str(HOME / ".local" / "bin" / "tailclip"), "open"],
        },
        {
            "type": "item",
            "label": "Clipboard History",
            "command": [str(HOME / ".local" / "bin" / "tinycast"), "clipboard"],
        },
        {
            "type": "item",
            "label": "Paste as Plain Text",
            "shortcut": "⇧⌘V",
            "command": [str(HOME / ".config" / "quickintosh" / "hypr" / "paste-plain-text.sh")],
        },
        {"type": "separator"},
        {
            "type": "item",
            "label": "Live Text OCR",
            "command": [str(HOME / ".config" / "quickintosh" / "hypr" / "live-text-ocr.sh")],
        },
        {
            "type": "item",
            "label": "Scan QR Code from Screen",
            "command": [str(HOME / ".config" / "quickintosh" / "hypr" / "scan-qr-screen.sh")],
        },
    ])

    print(json.dumps(items))


if __name__ == "__main__":
    main()
