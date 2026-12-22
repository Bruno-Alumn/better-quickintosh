# Modular Menu Bar Plugins (`menubar.d`)

Any app, daemon, or script can add a native macOS-style menu bar icon and Liquid Glass dropdown to Quickintosh by dropping a JSON manifest into:

```text
~/.config/quickintosh/menubar.d/<name>.json
```

Quickintosh watches `~/.config/quickintosh/menubar.d/` natively — adding, editing, or deleting a `.json` file updates the top menu bar automatically with zero restart.

## Minimal Static Example

```json
{
  "id": "my-app",
  "order": 50,
  "title": "My App",
  "icon": "/path/to/icon.png",
  "iconWidth": 15,
  "iconHeight": 14,
  "tint": true,
  "items": [
    { "type": "header", "label": "My App", "detail": "v1.0" },
    { "type": "item", "label": "Open Window", "shortcut": "⌘O", "command": ["my-app", "--show"] },
    { "type": "separator" },
    { "type": "item", "label": "Quit", "command": ["pkill", "-x", "my-app"] }
  ]
}
```

## Dynamic Live Menus (`menuCommand`)

To populate live state (checkmarks, active devices, recent items, status badges) every time the user clicks the icon, set `"menuCommand"`:

```json
{
  "id": "tailclip",
  "order": 30,
  "title": "TailClip",
  "icon": "menubar-clipboard.png",
  "menuCommand": ["python3", "~/.config/quickintosh/menubar.d/scripts/tailclip-menu.py"]
}
```

`menuCommand` must print a JSON array of menu entries (or `{ "items": [...] }`) to stdout.

## Manifest Fields

| Field | Type | Description |
|---|---|---|
| `id` | string | Unique plugin ID (defaults to filename stem). |
| `order` | number | Sort order left-to-right before system icons (default `100`). |
| `enabled` | bool | Set `false` to hide without deleting (default `true`). |
| `icon` | string | Filename in `~/.local/share/quickintosh/apple-icons/`, `~/...`, or absolute path. |
| `iconWidth` / `iconHeight` | number | Optical dimensions in logical pt (default `15` × `14`). |
| `tint` | bool | Auto-tint monochrome template icons white/dark for the menu bar (`true` default; set `false` for colored icons). |
| `text` | string | Optional short status label shown next to (or instead of) the icon. |
| `pollCommand` | string[] | Optional command polled every `pollInterval` seconds to update `text`/`icon`/`visible` (stdout can be plain text or JSON `{"text":..., "icon":..., "visible":...}`). |
| `pollInterval` | number | Poll interval in seconds (`0` default = off, zero idle CPU). |
| `width` | number | Dropdown width in pt (default `264`). |
| `menuCommand` | string[] | Optional executable run on click to generate live dropdown items. |
| `items` | object[] | Static (or instant fallback) menu items. |

## Menu Item Types

- `{ "type": "header", "label": "Section", "detail": "Optional right text" }`
- `{ "type": "item", "label": "Action", "subtitle": "Optional 2nd line", "checked": true, "shortcut": "⇧⌘V", "keepOpen": false, "command": ["cmd", "arg"] }`
- `{ "type": "item", "label": "Sound Settings…", "settingsRoute": "sound" }` (opens/focuses Quickintosh Settings directly to a specific page)
- `{ "type": "info", "label": "Non-clickable status text" }`
- `{ "type": "separator" }`

Keyboard navigation (`Up` / `Down` / `Return` / `Escape`) works in every dropdown.

## CLI Helper

```bash
quickintosh-menubar list
quickintosh-menubar scaffold my-tool "My Tool"
quickintosh-menubar add ./my-plugin.json
quickintosh-menubar validate              # or: validate ./my-plugin.json
quickintosh-menubar open my-tool          # open its dropdown
quickintosh-menubar disable my-tool       # hide without deleting; enable brings it back
quickintosh-menubar remove my-tool
quickintosh-menubar reload
```
