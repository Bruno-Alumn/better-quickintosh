# TailClip — Universal Clipboard & File Sync over Tailscale

Private, self-hosted, real-time **clipboard & file transfer** across **Linux (Wayland)**, **macOS**, **Windows**, and **Android** over your encrypted Tailscale mesh — with zero third-party cloud relays.

## What Syncs Automatically
- **Text:** UTF-8 strings, URLs, code snippets
- **Images:** screenshots & copied images (directly pasteable with `Cmd+V` / `Ctrl+V`)
- **Files:** copying a file in Finder / Windows Explorer / Linux Finder uploads it to the hub, streams it to every other device into `~/Downloads/TailClip/`, and places it on each OS's native file clipboard so `Cmd+V` / `Ctrl+V` pastes the actual file.

## Repository Layout

```
tailclip-bundle/
├── README.md                    # This overview & API reference
├── HANDOFF_FOR_AI.md            # Context brief for an AI working on macOS / cross-platform
├── hub-rust/                    # Production native Rust Hub + Linux Wayland Agent (~3 MB RAM)
│   ├── Cargo.toml               # Standalone Cargo package
│   └── src/main.rs
├── hub-python/                  # Pure Python 3 reference hub (zero pip dependencies)
│   └── server.py
├── cli/
│   └── tailclip                 # CLI helper: status, pair, send <file>, open
├── clients/
│   ├── macos_agent.py           # Native macOS NSPasteboard (JXA/osascript) agent
│   ├── install_macos.sh         # macOS LaunchAgent installer
│   ├── linux_agent.py           # Standalone Wayland agent (wl-paste / wl-copy)
│   ├── start_linux_agent.sh
│   ├── windows_agent.ps1        # Pure PowerShell .NET Clipboard + FileDropList agent
│   ├── install_windows.ps1
│   └── android_termux.sh        # Android Termux sync script
├── web/
│   ├── index.html               # Frosted-glass Web App & Android PWA
│   └── manifest.json
└── deploy/
    ├── tailclip-hub.service     # Linux systemd user unit for tailclip-rs
    └── open-firewall.sh         # Linux firewalld rule for Tailscale TCP/8787
```

## Security Model
- Binds **only** to the host's Tailscale IPv4 address and `127.0.0.1` (default port `8787`, configurable via `TAILCLIP_PORT`).
- Protected by a 256-bit shared token (`~/.config/tailclip/token`, mode `0600`), verified with constant-time comparison (`X-TailClip-Token` header, `?token=` for SSE/file downloads, or `HttpOnly` cookie via `/api/login`).
- **No secrets or tokens are stored in this bundle.**

## HTTP + SSE Protocol Summary

All `/api/*` endpoints (except `/api/health` and `/api/login`) require `X-TailClip-Token: <TOKEN>` (or `?token=<TOKEN>` / session cookie).

| Method | Endpoint | Purpose |
|--------|----------|---------|
| `GET` | `/`, `/index.html`, `/manifest.json` | Web UI & Android PWA |
| `GET` | `/api/health` | Unauthenticated liveness probe |
| `POST` | `/api/login` | Validate token and set session cookie |
| `GET` | `/api/info` | Hub URL, version, and live connected peers (`device`, `platform`) |
| `GET` | `/api/latest` | Most recent clipboard/file item metadata |
| `GET` | `/api/history` | Recent clipboard/file history list |
| `GET` | `/api/events?device=<name>&platform=<os>` | Real-time SSE stream (`clip`, `peers`, `clear`, `delete` events) |
| `POST` | `/api/clip` | Push new text, image, or file item (raw body + headers or JSON) |
| `GET` | `/api/files/{id}` | Stream-download image or file payload by item ID |
| `DELETE` | `/api/items/{id}` | Delete a single history item |
| `POST` | `/api/clear` | Clear clipboard history and stored blobs |
| `GET` | `/install/{name}` | Serve tokenized installer scripts (`macos.sh`, `windows.ps1`, `macos_agent.py`, etc.) |

## Building the Rust Hub (Optional)

```bash
cd hub-rust
cargo build --release
TAILCLIP_APP_DIR=.. ./target/release/tailclip-rs
```

## macOS Quick Install (Against an Existing Hub)

Either pull the pre-tokenized installer from the hub (`tailclip pair` on the Linux hub prints the exact command), or configure locally:

1. Save `~/.config/tailclip/config.json` (mode `600`):
   ```json
   {"url": "http://<HUB_TAILSCALE_IP>:8787", "token": "<YOUR_TOKEN>"}
   ```
2. Run `python3 clients/macos_agent.py` (or install as a LaunchAgent via `clients/install_macos.sh`).
