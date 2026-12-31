// Binding descriptions are the stable keys in shortcuts.tsv. Only the captions
// change here. Chords always come from the running compositor, including edits.
const spaces = {
    "Toggle left scratchpad (slide from left)": "Left space",
    "Toggle stream scratchpad (top slide)": "Top space (visible on stream)",
    "Toggle right scratchpad (slide from right)": "Right space",
    "Toggle scratchpad (special workspace)": "Bottom space",
    "Move window to left scratchpad": "Send window left",
    "Move window to stream scratchpad": "Send window to the top",
    "Move window to right scratchpad": "Send window right",
    "Move window to scratchpad": "Send window to the bottom",
}
const everyday = {
    "Command A": "Select All",
    "Close window": "Close tab or window",
    "Command D": "Duplicate in Finder or use app shortcut",
    "Command N": "New window or document",
    "Command T": "New Tab",
    "Shift Command T": "Reopen closed tab",
    "Command S": "Save",
    "Command F": "Find",
    "Command comma": "App settings",
    "Spotlight": "Spotlight",
    "Show keys": "Keyboard Shortcuts",
}
const windows = {
    "Stage Manager": "Stage Manager",
    "Mission Control": "Mission Control",
    "Mission Control (F3)": "Mission Control (F3)",
    "Next application (Command)": "Next app",
    "Previous application (Command)": "Previous app",
    "Next window of application": "Next window of this app",
    "Previous window of application": "Previous window of this app",
    "Minimize window": "Minimize window",
    "Minimize all application windows": "Minimize all windows",
    "Hide application": "Hide application",
    "Hide other applications": "Hide other applications",
    "Toggle fullscreen": "Toggle fullscreen",
    "Toggle maximize": "Toggle maximize",
    "Close all application windows": "Close all windows",
    "Quit application (close its windows)": "Quit application",
    "Application overview": "Application overview",
    "Cycle windows of current application": "Show windows of this app",
    "Show desktop": "Show desktop",
}
const editing = {
    "Command C": "Copy", "Command V": "Paste", "Command X": "Cut",
    "Command Z": "Undo", "Shift Command Z": "Redo", "Command O": "Open",
    "Command P": "Print", "Command G": "Find Next", "Shift Command G": "Find Previous",
    "Command L": "Address bar", "Command R": "Reload", "Command B": "Bold",
    "Command I": "Italic or Get Info", "Command U": "Underline",
    "Command equal": "Zoom In", "Command minus": "Zoom Out", "Command 0": "Actual Size",
    "Command left": "Start of line", "Command right": "End of line",
    "Command up": "Start of document or parent folder", "Command down": "End of document or open selection",
    "Command bracketleft": "Back", "Command bracketright": "Forward",
    "Shift Command P": "Command palette",
}
const finder = {
    "Rice file manager": "Open Finder",
    "Finder Connect to Server (location)": "Finder location or app shortcut",
    "Finder Move to Trash": "Move to Trash", "Finder Quick Look": "Quick Look",
    "Open HOME folder": "Home", "Open DESKTOP folder": "Desktop",
    "Open DOCUMENTS folder": "Documents", "Open DOWNLOAD folder": "Downloads",
    "Shift Command period": "Show Hidden Files",
}

const keyCaps = {super: "⌘", shift: "⇧", alt: "⌥", ctrl: "⌃", slash: "/", backslash: "\\", comma: ",", period: ".", minus: "-", plus: "+", equal: "=",
    bracketleft: "[", bracketright: "]", masculine: "º", left: "←", right: "→", up: "↑", down: "↓", return: "↩", tab: "⇥", backspace: "⌫", escape: "esc",
    space: "Space"}
function keyCap(key) {
    return keyCaps[key.trim().toLowerCase()] || key
}
const quickintosh = {"Gaming Mode": "QuickGaming"}

function normalized(value) {
    return value.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[ +]/g, "")
}

function chord(value) {
    const keys = value.toLowerCase().replace(/⌘/g, "super+").replace(/⌃/g, "ctrl+")
        .replace(/⇧/g, "shift+").replace(/⌥/g, "alt+").split(/[ +]+/).filter(Boolean)
    const aliases = {cmd: "super", command: "super", win: "super", control: "ctrl", option: "alt",
        "/": "slash", "←": "left", "→": "right", "↑": "up", "↓": "down", ",": "comma"}
    return keys.map(key => aliases[key] || key).sort().join("+")
}

function sections(items, mac, search, translate) {
    return filterIndex(buildIndex(items, mac, translate), search)
}

function filterIndex(index, search) {
    const query = normalized(search)
    if (!query) return index
    const signature = chord(search)
    const symbol = /^[⌘⌥⇧⌃]+$/.test(search)
    const exact = signature.includes("+") && /(^|\+)(super|alt|ctrl|shift)(\+|$)/.test(signature)
        && (/[+⌘⌃⇧⌥]/.test(search) || /\s\w$/i.test(search))
    const tokens = signature.split("+")
    return index.map(group => ({title: group.title, items: group.items.filter(item =>
        symbol ? tokens.every(t => item.tokens.includes(t)) :
        exact ? item.signature === signature : item.search.includes(query))
    })).filter(group => group.items.length)
}

function buildIndex(items, mac, translate) {
    const pending = items.slice()
    const result = []
    function take(title, captions, match) {
        const names = Object.keys(captions)
        const last = title === "Without a shortcut"
        const rows = []
        for (const name of names) {
            const index = pending.findIndex(item => item.name === name && item.editable && (last || !mac || item.key))
            if (index >= 0) rows.push(pending.splice(index, 1)[0])
        }
        for (let i = 0; i < pending.length;) {
            if (match && (last || !mac || pending[i].key || !pending[i].editable) && match(pending[i])) rows.push(pending.splice(i, 1)[0])
            else ++i
        }
        const visible = []
        for (const item of rows) {
            const caption = translate(captions[item.name] || item.name.replace(/^Mac: /, ""))
            const signature = chord(item.key)
            const search = [translate(title), title, caption, item.name, item.key].map(normalized).join("\n")
            visible.push(Object.assign({}, item, {caption, signature, search, tokens: signature.split("+")}))
        }
        if (visible.length) result.push({title, items: visible})
    }
    const special = () => take("Super Workspaces", spaces, item => item.editable && item.name.startsWith("Stream:"))
    // Our own shortcuts took the chord of some actions. Those have none now, and come last.
    if (!mac) special()
    else {
        take("Everyday shortcuts", everyday)
        take("Apps and windows", windows, item => item.editable && /^(Show desktop|Application overview|Force Quit)/.test(item.name))
        take("Editing and navigation", editing, item => item.editable && /^(Shift )?Command /.test(item.name))
        take("Finder", finder, item => item.editable && /^(Open Finder|Finder )/.test(item.name))
        take("Mac shortcuts", {}, item => item.name.startsWith("Mac: ") && !item.key.includes("mouse:")) // of our hypr/*.lua
        special()
    }
    take("Screenshots and recording", {}, item => item.editable && /^(Screenshot|Capture|GPU Screen Recorder|OCR)/.test(item.name))
    take("Workspaces", {}, item => item.editable && /workspace/i.test(item.name))
    take("Quickintosh", quickintosh, item => item.editable)
    take("Hyprland", {}, () => true)
    if (mac) take("Without a shortcut", Object.assign({}, everyday, windows, editing, finder, spaces, quickintosh), () => true)
    return result
}
