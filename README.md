# Better Quickintosh

**Better Quickintosh** is a heavily engineered, bare-metal-optimized macOS desktop environment built on top of **Quickintosh** (Hyprland `0.57.2` + Quickshell `0.3.1` + Arch/EndeavourOS), tuned specifically for modern Linux laptops (**HP ENVY 13-aq1xxx** — Intel i5-10210U, Intel UHD GT2 + NVIDIA MX250, Synaptics Tudor Touch ID, B&O speakers, Wide Vision HD Camera).

Where stock Quickintosh provides a visual macOS shell, **Better Quickintosh** replaces slow/stubbed desktop plumbing with native **C++ Hyprland plugins**, **zero-fork Rust daemons**, **authentic macOS WindowServer physics**, **real GPU live-window Liquid Glass**, **true hardware integration**, and **cross-device Apple-like continuity**.

---

## Stock Quickintosh vs. Better Quickintosh

| Area | Stock Quickintosh | Better Quickintosh |
|---|---|---|
| **Idle Shell CPU & RAM** | ~10.4–15.7% CPU, ~1,552 MB RSS, ~27,000+ forks/hr | **~1.19% CPU**, **~855 MB RSS** (-697 MB), **0.00% daemon idle CPU**, zero-fork procfs & Unix sockets |
| **Liquid Glass** | Several overlays/stacks/Spotlight painted static blurred wallpaper over live windows | **100% compositor GPU `hyprglass` (`live_resample = true`)** across all 30+ layer namespaces — always refracts live windows underneath |
| **Window Controls (Min/Max/Close)** | GTK4 disabled Minimize (`wm_capabilities`); Hyprland dropped `set_minimized` requests | Native C++ Hyprland plugin (`macos-topbar-ceiling` v1.2.0) advertises `MINIMIZE/MAXIMIZE/FULLSCREEN` and wires `CWindow::onUpdateState` universally for all Wayland & XWayland apps |
| **Top-Bar Ceiling** | Floating windows could drag into the top menu bar | Zero-frame, zero-latency native C++ hook on `CDefaultFloatingAlgorithm::setPositionGlobal` |
| **Alt+Tab / Cmd+Tab** | Laggy IPC round-trip switcher; hover-to-focus fought Alt+Tab | Hybrid WindowServer switcher: **<70 ms** tap = 0.1 ms native compositor MRU switch; **≥70 ms** hold = Liquid Glass switcher; authentic macOS click-to-focus (`follow_mouse = 2`) |
| **Dock Behavior** | Clicking running apps could launch duplicates or fail to raise; hover jittered; no right-click "New Window" | Left-click focuses, restores, and raises existing windows; right-click shows open windows + **New Window**; jitter-free hover bounds |
| **Notifications** | Clicking screenshots or many app notifications did nothing; static fallback | Modular **NotificationRouter**: Freedesktop D-Bus actions → local files/screenshots (Quick Look + Show in Finder) → URLs → fuzzy window/title focus & raise |
| **Trackpad & Scroll** | Standard libinput acceleration & scroll distance | Custom macOS-tuned `libinput` pointer acceleration, calibrated scroll physics, and multi-finger trackpad gestures |
| **Display Intelligence** | Static brightness & basic Night Shift timer | Native Rust **`quickintosh-ambientd`**: Apple **True Tone** (`4700K–6500K`), **Auto-Brightness** with learned user bias, unified flicker-free `hyprsunset`, and true **0% backlight-off** |
| **Touch ID Authentication** | Broken on lock screen; generic GTK polkit/keyring dialogs | Reliable **Synaptics Tudor Touch ID** on `hyprlock`, `sudo`, keyring, and native Rust Liquid Glass **`macos-polkit-agent`** (`NSAlert` style) |
| **Cross-Device Continuity** | None | **TailClip** (`tailclip-rs` + macOS/Windows/Android PWA): automatic text, image, & file clipboard sync over Tailscale (~3 MB RAM) |
| **Command Palette** | Heavy web/shell launcher | Native Rust **`tinycast-rs`**: sub-millisecond Hyprland IPC, Force Quit (`Cmd+Opt+Esc`), Fuzzy Open Windows (`Cmd+Opt+Tab`), calculator/converters |
| **Window Snapping** | Basic keybinds | macOS Sequoia edge-drag snapping + frosted Liquid Glass preview (**`sequoia-snap-rs`**) + Rectangle keybinds |
| **Thermal, Fan & Power** | Unmanaged defaults | Native Rust **`quickintosh-helperd`**: custom EC fan curve + boost, 22W/30W AC RAPL, 3-poll thermal failsafe, auto 60 Hz ↔ 40 Hz, <1 ms brightness socket, AC plug-in chime |
| **Boot & Startup** | Fake Apple-logo splash, slow network wait, 5 s GRUB | Fake splash removed, 1 s hidden GRUB, `NetworkManager-wait-online` disabled, TLP `powersave + balance_performance + HWP_DYN_BOOST` |

---

## Core Components Built

### 1. Native C++ Hyprland Compositor Plugin
- **`macos-topbar-ceiling`** (`v1.2.0`, `/home/hotpe/.local/lib/quickintosh-plugins/macos-topbar-ceiling-v3.so`)
  - Hooks `Layout::Floating::CDefaultFloatingAlgorithm::setPositionGlobal` for a hard zero-frame macOS menu-bar ceiling.
  - Hooks `CXdgToplevel::sendWmCapabilities` to advertise `MAXIMIZE`, `FULLSCREEN`, and `MINIMIZE` to every Wayland client (lighting up GTK4/libadwaita/Ghostty yellow Minimize buttons).
  - Hooks `Desktop::View::CWindow::onUpdateState` to emit `EventBus::window.minimize` for every Wayland and XWayland minimize request.

### 2. Native Rust Daemons & Tools (`~0.0%` Idle CPU)
- **`quickintosh-helperd`** — Unified hardware daemon:
  - Sub-millisecond Unix datagram shifted-exponential brightness engine (`brightness-send`), supporting true **0% backlight-off** (`raw = 0`) and instant wake.
  - HP ENVY EC fan curve & manual fan speed control with 3-poll thermal failsafe debounce.
  - Intel RAPL power management (`22W`/`30W` AC) + automatic battery refresh-rate scaling + macOS AC chime.
  - Pure-Rust `/proc` watchdog & single-connection SNI tray helper.
- **`quickintosh-ambientd`** — Native Rust **True Tone** & **Auto-Brightness** engine:
  - Pure Linux V4L2 ioctl ambient photometer & colorimeter (~3.2 MB RSS, zero external deps).
  - Privacy-first: skips while any app holds `/dev/video0`, while locked, or when display is off; detects closed privacy shutter / covered lens cleanly with solar fallback.
  - Von Kries partial chromatic adaptation (`4700K–6500K`) blended seamlessly with Night Shift through a single persistent `hyprsunset` daemon.
  - Perceptual Auto-Brightness curve with hysteresis, learned `userBias`, and respect for user-triggered `0%` screen-off.
  - Native **Auto** & **True Tone** pills in Control Center + **Brightness & True Tone** controls in System Settings → Displays.
- **`tinycast-rs`** — Native Rust macOS-style command palette (zero-fork Hyprland IPC, Force Quit, Fuzzy Window Switcher, offline calculator/unit converter, Light/Dark Liquid Glass sync).
- **`sequoia-snap-rs`** — Native Rust frosted Liquid Glass edge-snap preview overlay (`12 px` corners, `90 ms` fade-out, Light/Dark sync).
- **`macos-polkit-agent`** — Authentic macOS Touch ID `NSAlert` polkit & keyring authentication sheet with live `hyprglass`.
- **`tailclip-rs`** — Native Rust (~3 MB RAM) universal clipboard & file-sync hub + Wayland agent over Tailscale, paired with native macOS (`NSPasteboard` LaunchAgent), Windows (PowerShell `.NET` `FileDropList`), and Android (PWA + Termux) clients.

### 3. macOS WindowServer & Input Parity (Hyprland Lua)
- **`macos-windows.lua`** — Click-to-focus & targeted click-to-raise (`follow_mouse = 2`, `mouse_refocus = false`), universal `window.minimize` & `window.fullscreen` handlers, per-app remembered window geometry (never resizing windows unexpectedly), Reveal Desktop (click empty desktop / `F11` / `Cmd+F3`), and native Exposé / Mission Control.
- **`macos-keys.lua`** — Authentic physical **Left Alt = Command**, **Win = Option**, **Right Alt = AltGr** (Spanish keyboard layout):
  - `Cmd+C/V/X/A/Z/S/F/W/Q/T/N/R/L/P/O/K/B/I` mapped cleanly across GUI & terminal apps.
  - `Cmd+Enter` → `Ctrl+Enter` (submit/queue messages in Antigravity, Slack, browsers, IDEs), `Cmd+Shift+P/F/S`, `Cmd+Option+Enter` → Ghostty.
  - Hybrid ultra-snappy `Cmd+Tab` switcher, `Cmd+M` minimize, `Cmd+H` hide app, `Cmd+Option+M` LIFO restore, `Cmd+Option+Esc` Force Quit, `Cmd+Space` Tinycast, `Cmd+Shift+3/4/5/6` screenshots & VA-API recording.
  - Universal `hyprglass` registration (`live_resample = true`, 60 fps) across all 30+ shell layer-shell namespaces.
- **`macos-trackpad.lua`** + **`libinput-macos`** — Apple-calibrated trackpad acceleration, scroll inertia/scaling, and 3-/4-finger gestures.

### 4. Shell Polish, Visual Fidelity & Modular Services (Quickshell QML)
- **True Live-Window Liquid Glass Everywhere:** Unified `NativeGlassState.qml`, `BoxGlass.qml`, `TahoeGlass.qml`, `SplitGlass.qml`, `DockStack.qml`, and `TahoeDockSurface.qml` so no widget, menu, stack, Spotlight bar, OSD, or Control Center tile ever paints stale static wallpaper over live windows.
- **Modular Dynamic Notification Action Router (`NotificationRouter.js` + `NotifService.qml` + `notification-focus.py`):**
  - Priority chain: native Freedesktop D-Bus action → local file/screenshot (Quick Look + `Open` / `Show in Finder` pills, preserved even in Notification Center archive) → URL → fuzzy window/title focus, restore, & raise → `.desktop` launch.
- **Authentic macOS Dock:** Instant Hyprland event tracking, MRU focus & raise on left-click, clean minimize/Reveal Desktop restore, right-click open-window list + **New Window**, and jitter-free auto-hide bounds.
- **Full Light & Dark Mode Parity:** Apple Menu (`About This Mac`, `Force Quit…`, `Lock Screen`), Control Center (Apple Blue `#0A84FF`/`#007AFF`), Notification Center & stacking banners, Battery/Volume/Bluetooth popovers, authentic macOS dragon user avatar on `hyprlock`, and Ghostty configured with official MacTahoe `@2x` traffic lights + Bash tab completion (`bash-completion`, `fzf`, zsh-style `~/.inputrc`).
- **Hardened Remote Access:** Key-only OpenSSH restricted to Tailscale IPv4/IPv6 + firewalld rules (`10-tailscale-keys-only.conf`).

---

## Key File Locations on This Machine

| Component | Path |
|---|---|
| Hyprland & macOS Lua configs | `~/.config/quickintosh/hypr/` (`hyprland.lua`, `macos-keys.lua`, `macos-windows.lua`, `macos-snap.lua`, `macos-trackpad.lua`) |
| Quickshell customized overlay | `~/.local/share/quickintosh/overlay-quickintosh-source-custom/` |
| Native C++ compositor plugin | `~/.gemini/antigravity/scratch/macos-topbar-ceiling/` |
| Rust hardware & desktop workspace | `~/.gemini/antigravity/scratch/quickintosh-rust/` |
| True Tone & Auto-Brightness daemon | `~/.gemini/antigravity/scratch/quickintosh-ambientd/` |
| Touch ID Polkit & Keyring agents | `~/.gemini/antigravity/scratch/macos-polkit-agent/` |
| TailClip standalone bundle | `~/.gemini/antigravity/scratch/tailclip-bundle/` |
| Ghostty & shell configs | `~/.config/ghostty/config`, `~/.inputrc`, `~/.bashrc` |
| System-level sudo bundle | `~/.gemini/antigravity/scratch/apply-all-sudo.sh` |

---

## Quick Reference Shortcuts

- **App Switching:** `Cmd+Tab` (tap = instant switch, hold = Liquid Glass switcher), `Cmd+Opt+Tab` (Fuzzy Open Windows)
- **Window Control:** `Cmd+M` (Minimize), `Cmd+H` (Hide App), `Cmd+Opt+M` (Restore), `Cmd+Q` (Quit App), `Cmd+Opt+Esc` (Force Quit), `Ctrl+Opt+Arrows/Return` (Snap / Maximize)
- **Productivity:** `Cmd+Space` (Tinycast), `Cmd+Enter` (Submit / Queue = `Ctrl+Enter`), `Cmd+Opt+Enter` / `Ctrl+Opt+T` (Ghostty Terminal), `Cmd+Opt+V` (TailClip Clipboard History), `Cmd+Shift+3/4/5/6` (Screenshots & Screen Record)
- **Display & System:** `F2`/`F3` (Exponential Brightness down to `0%` screen-off), `Cmd+Ctrl+Q` (Lock Screen with Touch ID), `Cmd+F3` / `F11` (Reveal Desktop)
