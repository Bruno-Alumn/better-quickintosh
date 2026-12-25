.pragma library

// The menu entries every app has on macOS, whether it exports menus or not.
// PopupMenu runs an `appAction` through the MACOS_APP table of the Hyprland config,
// with the window that was focused when the menu opened.

// Labels the upstream catalogs do not have.
var LABELS = {
    es: { "Hide Others": "Ocultar otros", "Minimize": "Minimizar" },
    pt_BR: { "Hide Others": "Ocultar outros", "Minimize": "Minimizar" }
}

function label(text, tr, lang) {
    var known = tr(text)
    if (known !== text) return known
    return (LABELS[lang] && LABELS[lang][text]) || text
}

function applicationItems(own, appName, tr, lang) {
    var items = (own || []).slice()
    if (items.length) items.push({ separator: true })
    items.push(
        { label: tr("Hide") + " " + appName, appAction: "hide", nativeShortcut: "⌘H" },
        { label: label("Hide Others", tr, lang), appAction: "hide_others", nativeShortcut: "⌥⌘H" },
        { separator: true },
        { label: tr("Quit") + " " + appName, appAction: "quit", nativeShortcut: "⌘Q" })
    return items
}

// The Edit menu of an app nobody knows has Copy, Paste and Select All only. Every app has the rest too.
function withEditBasics(menus, tr) {
    return Array.from(menus || []).map(function(menu) {
        var items = Array.from(menu && menu.items || [])
        function at(key) { return items.findIndex(function(item) { return item.mods === "CTRL" && item.key === key }) }
        if (at("C") === -1) return menu
        if (at("X") === -1) items.splice(at("C"), 0, { label: tr("Cut"), mods: "CTRL", key: "X", icon: "notch/crop.svg" })
        if (at("Z") === -1) items = [
            { label: tr("Undo"), mods: "CTRL", key: "Z", icon: "notch/rotate-ccw.svg" },
            { label: tr("Redo"), mods: "CTRL SHIFT", key: "Z", icon: "notch/rotate-cw.svg" },
            { separator: true }
        ].concat(items)
        return Object.assign({}, menu, { items: items })
    })
}

// `menus` with a Window menu, placed before Help, unless the app brings its own.
function withWindowMenu(menus, tr, lang) {
    var list = Array.from(menus || [])
    var title = tr("Window")
    function named(names) {
        return list.findIndex(function(menu) {
            var text = String(menu && menu.label || "").replace(/&/g, "").trim().toLowerCase()
            return names.some(function(name) { return name.toLowerCase() === text })
        })
    }
    if (named([title, "Window", "Ventana", "Janela", "Fenêtre", "Fenster"]) !== -1) return list
    var help = named([tr("Help"), "Help", "Ayuda", "Ajuda", "Aide"])
    list.splice(help === -1 ? list.length : help, 0, { label: title, items: [
        { label: label("Minimize", tr, lang), appAction: "minimize", nativeShortcut: "⌘M" },
        { label: tr("Zoom"), windowAction: "maximize" }
    ] })
    return list
}

// The `hyprctl eval` argument for an appAction, or "" when it is not one.
function lua(action, address) {
    if (["hide", "hide_others", "quit", "minimize"].indexOf(action) === -1) return ""
    if (!/^0x[0-9a-fA-F]+$/.test(String(address))) return ""
    // Guarded: the shell can be newer than the Hyprland config that is loaded.
    return "if MACOS_APP and MACOS_APP." + action + " then MACOS_APP." + action + "(\"" + address + "\") end"
}
