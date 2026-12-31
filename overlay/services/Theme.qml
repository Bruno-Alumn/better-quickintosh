pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.services

Singleton {
    id: root

    reloadableId: "theme"

    property bool applyToCompositor: false
    // Only the shell tells the other apps; Settings and the installer have a copy of this too.
    property bool appliesToApps: false
    property bool settled: false
    property string lastError: ""

    readonly property var blurGeneral: [
        { key: "size", label: I18n.tr("Taille du flou"), type: "int", min: 1, max: 50, def: 8 },
        { key: "passes", label: I18n.tr("Passes"), type: "int", min: 1, max: 10, def: 3 },
        { key: "noise", label: I18n.tr("Bruit"), type: "float", min: 0, max: 1, def: 0.0117 },
        { key: "brightness", label: I18n.tr("Luminosité"), type: "float", min: 0, max: 2, def: 1.0 },
        { key: "contrast", label: I18n.tr("Contraste"), type: "float", min: 0, max: 2, def: 0.8916 },
        { key: "vibrancy", label: I18n.tr("Vibrance"), type: "float", min: 0, max: 1, def: 0.1696 },
        { key: "vibrancy_darkness", label: I18n.tr("Vibrance des zones sombres"), type: "float", min: 0, max: 1, def: 0.0 },
        { key: "xray", label: I18n.tr("Flou xray"), type: "bool", def: false },
        { key: "new_optimizations", label: I18n.tr("Optimisations du flou"), type: "bool", def: true },
        { key: "popups", label: I18n.tr("Flou des menus contextuels"), type: "bool", def: false }
    ]

    readonly property var glassSpecs: [
        { key: "glass.refraction", label: I18n.tr("Réfraction"), type: "float", min: 0, max: 20, def: 20.0 },
        { key: "glass.roughness", label: I18n.tr("Rugosité"), type: "float", min: 0, max: 1, def: 1.0 },
        { key: "glass.size", label: I18n.tr("Taille du motif"), type: "float", min: 4, max: 512, def: 40.0 }
    ]

    readonly property var variantTable: ({
        kawase: [],
        frost: [],
        prism: root.glassSpecs,
        haze: [
            { key: "haze.intensity", label: I18n.tr("Intensité du voile"), type: "float", min: 0, max: 1, def: 0.35 },
            { key: "haze.iridescence", label: I18n.tr("Iridescence"), type: "float", min: 0, max: 1, def: 0.7 }
        ],
        aurora: [
            { key: "aurora.intensity", label: I18n.tr("Intensité de l'aurore"), type: "float", min: 0, max: 1, def: 0.35 },
            { key: "aurora.speed", label: I18n.tr("Vitesse"), type: "float", min: 0, max: 10, def: 1.0 }
        ].concat(root.glassSpecs)
    })

    readonly property var blurPresets: [
        { id: "kawase", name: I18n.tr("Flou classique"), description: I18n.tr("Kawase, le flou par défaut de Hyprland."), variant: "kawase", overrides: ({}) },
        { id: "haze",   name: I18n.tr("Brume"),          description: I18n.tr("Flou diffus à reflets nacrés."),            variant: "haze",   overrides: ({}) },
        { id: "frost",  name: I18n.tr("Givre"),          description: I18n.tr("Flou en cristaux de glace."),               variant: "frost",  overrides: ({}) },
        { id: "prism",  name: I18n.tr("Prisme"),         description: I18n.tr("Réfraction en facettes triangulaires."),    variant: "prism",  overrides: ({}) },
        { id: "aurora", name: I18n.tr("Aurore"),         description: I18n.tr("Voiles de lumière animés."),                variant: "aurora", overrides: ({}) }
    ]

    function presetById(id) {
        for (var i = 0; i < root.blurPresets.length; i++) {
            if (root.blurPresets[i].id === id)
                return root.blurPresets[i]
        }
        return null
    }

    readonly property string rawMode: ShellConfig.options.appearance.mode
    readonly property string rawPreset: ShellConfig.options.appearance.blurPreset

    readonly property string mode: (root.rawMode === "light" || root.rawMode === "dark") ? root.rawMode : "glass"

    readonly property string blurPreset: {
        if (root.presetById(root.rawPreset) !== null)
            return root.rawPreset
        if (root.rawMode.indexOf("blur:") === 0 && root.presetById(root.rawMode.substring(5)) !== null)
            return root.rawMode.substring(5)
        return ""
    }

    readonly property var blurPresetData: root.presetById(root.blurPreset)
    readonly property bool compositorBlur: root.blurPreset !== ""
    readonly property bool gameMode: GameMode.enabled
    readonly property bool plainSurfaces: root.compositorBlur || root.gameMode || !RenderingState.glassEnabled
    readonly property real blurWindowOpacity: Math.max(0.3, Math.min(1.0, ShellConfig.options.appearance.blurWindowOpacity))
    readonly property real blurWindowOpacityInactive: Math.max(0.3, Math.min(1.0, ShellConfig.options.appearance.blurWindowOpacityInactive))
    readonly property var blurParams: ShellConfig.options.appearance.blurParams
    readonly property var variantSpecList: root.blurPresetData ? root.variantTable[root.blurPresetData.variant] : []
    readonly property color blurSurface: root.isLight ? Qt.rgba(1, 1, 1, ShellConfig.options.appearance.blurSurfaceAlpha) : Qt.rgba(0, 0, 0, ShellConfig.options.appearance.blurSurfaceAlpha)

    readonly property var elementSpecs: [
        { key: "refractionWidth",     label: I18n.tr("Réfraction"),              min: 0, max: 60,  def: 21 },
        { key: "magnifyGlassStrength", label: I18n.tr("Grossissement"),          min: 0, max: 0.5, def: 0.09 },
        { key: "rgbDriftStrength",    label: I18n.tr("Dispersion chromatique"),  min: 0, max: 30,  def: 10 },
        { key: "highlightWidth",      label: I18n.tr("Largeur du reflet"),       min: 0, max: 12,  def: 4 },
        { key: "highlightStrength",   label: I18n.tr("Intensité du reflet"),     min: 0, max: 1,   def: 0.14 },
        { key: "saturation",          label: I18n.tr("Saturation"),              min: 0, max: 2.5, def: 1.22 },
        { key: "materialOpacity",     label: I18n.tr("Opacité du matériau"),     min: 0, max: 1,   def: 1 },
        { key: "centerOpacity",       label: I18n.tr("Opacité du centre"),       min: 0, max: 1,   def: 0.97 },
        { key: "blurRadius",          label: I18n.tr("Rayon de flou"),           min: 0, max: 8,   def: 1 },
        { key: "tintAlpha",           label: I18n.tr("Teinte du verre"),         min: 0, max: 0.9, def: -1 },
        { key: "surfaceAlpha",        label: I18n.tr("Opacité en flou Hyprland"), min: 0, max: 1,  def: -1 }
    ]

    readonly property var glassElements: [
        { id: "*", name: I18n.tr("All") },
        { id: "dock", name: I18n.tr("Dock") },
        { id: "spotlight", name: I18n.tr("Spotlight") },
        { id: "cc", name: I18n.tr("Control Center") },
        { id: "notifcenter", name: I18n.tr("Notifications") },
        { id: "notifpopup", name: I18n.tr("Banners", "glass") },
        { id: "osd", name: I18n.tr("OSD and alerts") },
        { id: "ai", name: I18n.tr("AI Assistant") },
        { id: "menus", name: I18n.tr("Menus") },
        { id: "power", name: I18n.tr("Power") }
    ]

    // The look it is installed with, neither light nor dark, has white text on clear glass. Like Apple's,
    // the glass is a little dark, or the text is gone over a bright window. The Dock has no text.
    readonly property real clearDim: 0.50

    function glassDefault(key) {
        if (key === "tintAlpha")
            return root.isLight ? ShellConfig.options.appearance.glassTintLight : (root.isDark ? ShellConfig.options.appearance.glassTintDark : root.clearDim)
        if (key === "surfaceAlpha")
            return ShellConfig.options.appearance.blurSurfaceAlpha
        for (var i = 0; i < root.elementSpecs.length; i++)
            if (root.elementSpecs[i].key === key)
                return root.elementSpecs[i].def
        return 0
    }

    readonly property var elementDefaults: ({ dock: { blurRadius: 0 } })

    readonly property string glassSocket: Quickshell.env("XDG_RUNTIME_DIR") + "/quickintosh-glass-" + Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") + ".sock"
    property var previewGlass: null
    property bool sendingGlass: false
    signal glassEdited(string element, string key, real value)
    function receiveGlass(line) {
        try {
            const [element, key, value] = JSON.parse(line)
            if (!glassElements.some(item => item.id === element)) return
            const spec = elementSpecs.find(item => item.key === key)
            if (!spec || typeof value !== "number" || !isFinite(value)) return
            const next = Object.assign({}, previewGlass || {})
            next[element] = Object.assign({}, next[element] || {}, {[key]:Math.max(spec.min, Math.min(spec.max, value))})
            previewGlass = next
            expireGlass.restart()
        } catch (_) {}
    }
    Timer { id: expireGlass; interval: 350; onTriggered: root.previewGlass = null }

    function glassValue(element, key) {
        if (root.previewGlass) {
            const current = root.previewGlass[element]?.[key]
            if (current !== undefined) return current
            if (!root.glassOverridden(element, key) && root.previewGlass["*"]?.[key] !== undefined)
                return root.previewGlass["*"][key]
        }
        var all = ShellConfig.options.appearance.glassElements
        if (all) {
            if (element && all[element] && all[element][key] !== undefined)
                return all[element][key]
            const legacyElement=({'widget-editor':'menus',notifpopup:'notifcenter'})[element]
            if(legacyElement && all[legacyElement] && all[legacyElement][key]!==undefined)return all[legacyElement][key]
            if (all["*"] && all["*"][key] !== undefined)
                return all["*"][key]
        }
        var ed = element ? root.elementDefaults[element] : null
        if (ed && ed[key] !== undefined)
            return ed[key]
        if (element === "dock" && key === "tintAlpha" && !root.isLight && !root.isDark)
            return 0
        return root.glassDefault(key)
    }

    function glassOverridden(element, key) {
        var all = ShellConfig.options.appearance.glassElements
        return !!(all && all[element] && all[element][key] !== undefined)
    }

    function setGlassParam(element, key, value) {
        var all = JSON.parse(JSON.stringify(ShellConfig.options.appearance.glassElements || {}))
        if (!all[element])
            all[element] = {}
        // A new global tint also applies to previously customized menus.
        if (element === "*" && key === "tintAlpha" && all.menus)
            delete all.menus.tintAlpha
        if (root.sendingGlass) {
            root.glassEdited(element, key, value)
            ShellConfig.deferGlassWrite()
        }
        all[element][key] = value
        ShellConfig.options.appearance.glassElements = all
    }

    function resetGlassElement(element) {
        var all = JSON.parse(JSON.stringify(ShellConfig.options.appearance.glassElements || {}))
        delete all[element]
        ShellConfig.options.appearance.glassElements = all
    }

    function glassTintFor(element) {
        var a = root.glassValue(element, "tintAlpha")
        return root.isLight ? Qt.rgba(1, 1, 1, a) : Qt.rgba(0, 0, 0, a)
    }

    function surfaceFor(element) {
        var a = root.gameMode ? 0.55 : root.glassValue(element, "surfaceAlpha")
        return root.isLight ? Qt.rgba(1, 1, 1, a) : Qt.rgba(0, 0, 0, a)
    }

    readonly property bool isGlass: root.mode === "glass"
    readonly property bool isLight: root.mode === "light"
    readonly property bool isDark:  root.mode === "dark"

    function setMode(m) {
        ShellConfig.options.appearance.mode = m
    }

    function setBlurPreset(id) {
        ShellConfig.options.appearance.blurParams = ({})
        ShellConfig.options.appearance.blurPreset = id
    }

    function setBlurParam(key, v) {
        var p = Object.assign({}, ShellConfig.options.appearance.blurParams)
        p[key] = v
        ShellConfig.options.appearance.blurParams = p
    }

    function resetBlurParams() {
        ShellConfig.options.appearance.blurParams = ({})
    }

    function effective() {
        var flat = {}
        var i
        for (i = 0; i < root.blurGeneral.length; i++)
            flat[root.blurGeneral[i].key] = root.blurGeneral[i].def
        var list = root.variantSpecList
        for (i = 0; i < list.length; i++)
            flat[list[i].key] = list[i].def
        if (root.blurPresetData) {
            for (var k in root.blurPresetData.overrides)
                flat[k] = root.blurPresetData.overrides[k]
        }
        var p = root.blurParams
        for (var key in p) {
            if (flat.hasOwnProperty(key))
                flat[key] = p[key]
        }
        return flat
    }

    function blurValue(key) {
        return root.effective()[key]
    }

    function setAccent(hex) {
        ShellConfig.options.appearance.accentOverride = hex
    }

    readonly property var palettes: ({
        glass: {
            textPrimary:    "#ffffff",
            textSecondary:  "#a0ffffff",
            textTertiary:   "#80ffffff",
            textQuaternary: "#50ffffff",
            separator:      "#18ffffff",
            accent:         "#1c7aff",
            onAccent:       "#ffffff",
            window:         "#0d0d0d",
            panel:          "#30161616",
            panelRim:       "#20ffffff",
            card:           "#18000000",
            cardRim:        "#20ffffff",
            fillHover:      "#10ffffff",
            fillRow:        "#0cffffff",
            fillSubtle:     "#12ffffff",
            fillControl:    "#18ffffff",
            controlRim:     "#14ffffff",
            controlTrack:   "#20000000",
            scrollbar:      "#50ffffff",
            shadow:         "#40000000"
        },
        light: {
            textPrimary:    Qt.rgba(0, 0, 0, 0.847),
            textSecondary:  Qt.rgba(0, 0, 0, 0.498),
            textTertiary:   Qt.rgba(0, 0, 0, 0.259),
            textQuaternary: Qt.rgba(0, 0, 0, 0.098),
            separator:      Qt.rgba(0, 0, 0, 0.098),
            accent:         "#0088ff",
            onAccent:       "#ffffff",
            window:         "#ececec",
            panel:          "#f4f4f4",
            panelRim:       Qt.rgba(0, 0, 0, 0.098),
            card:           "#ffffff",
            cardRim:        Qt.rgba(0, 0, 0, 0.098),
            fillHover:      Qt.rgba(0, 0, 0, 0.06),
            fillRow:        Qt.rgba(0, 0, 0, 0.04),
            fillSubtle:     Qt.rgba(0, 0, 0, 0.05),
            fillControl:    Qt.rgba(0, 0, 0, 0.07),
            controlRim:     Qt.rgba(0, 0, 0, 0.098),
            controlTrack:   Qt.rgba(0, 0, 0, 0.12),
            scrollbar:      Qt.rgba(0, 0, 0, 0.35),
            shadow:         Qt.rgba(0, 0, 0, 0.18)
        },
        dark: {
            textPrimary:    Qt.rgba(1, 1, 1, 0.847),
            textSecondary:  Qt.rgba(1, 1, 1, 0.549),
            textTertiary:   Qt.rgba(1, 1, 1, 0.247),
            textQuaternary: Qt.rgba(1, 1, 1, 0.098),
            separator:      Qt.rgba(1, 1, 1, 0.098),
            accent:         "#0091ff",
            onAccent:       "#ffffff",
            window:         "#323232",
            panel:          "#282828",
            panelRim:       Qt.rgba(1, 1, 1, 0.098),
            card:           Qt.rgba(1, 1, 1, 0.06),
            cardRim:        Qt.rgba(1, 1, 1, 0.098),
            fillHover:      Qt.rgba(1, 1, 1, 0.08),
            fillRow:        Qt.rgba(1, 1, 1, 0.05),
            fillSubtle:     Qt.rgba(1, 1, 1, 0.07),
            fillControl:    Qt.rgba(1, 1, 1, 0.10),
            controlRim:     Qt.rgba(1, 1, 1, 0.098),
            controlTrack:   Qt.rgba(1, 1, 1, 0.16),
            scrollbar:      Qt.rgba(1, 1, 1, 0.35),
            shadow:         Qt.rgba(0, 0, 0, 0.45)
        }
    })

    readonly property var current: root.palettes[root.mode]

    readonly property color textPrimary:    root.current.textPrimary
    readonly property color textSecondary:  root.current.textSecondary
    readonly property color textTertiary:   root.current.textTertiary
    readonly property color textQuaternary: root.current.textQuaternary
    readonly property color separator:      root.current.separator
    readonly property color accent:         ShellConfig.options.appearance.accentOverride !== "" ? ShellConfig.options.appearance.accentOverride : root.current.accent
    // `onAccent: <expr>` next to an `accent` property is parsed by QML as the *signal handler* of
    // accentChanged, so the declaration silently stays at the default (black). Compute the colour under a
    // non-clashing name and expose it through an alias, which binds correctly.
    readonly property alias onAccent: _accentInk.value
    QtObject {
        id: _accentInk
        // Dark ink once white would drop below 3:1. Blue, purple, pink, red and graphite keep white.
        readonly property color value: root.relativeLuminance(root.accent) > 0.30 ? "#111318" : root.current.onAccent
    }
    readonly property color window:         root.current.window
    readonly property color panel:          root.current.panel
    readonly property color panelRim:       root.current.panelRim
    readonly property color card:           root.current.card
    readonly property color cardRim:        root.current.cardRim
    readonly property color fillHover:      root.current.fillHover
    readonly property color fillRow:        root.current.fillRow
    readonly property color fillSubtle:     root.current.fillSubtle
    readonly property color fillControl:    root.current.fillControl
    readonly property color controlRim:     root.current.controlRim
    readonly property color controlTrack:   root.current.controlTrack
    readonly property color scrollbar:      root.current.scrollbar
    readonly property color shadow:         root.current.shadow
    readonly property color glassTint:      root.isLight ? Qt.rgba(1, 1, 1, ShellConfig.options.appearance.glassTintLight) : Qt.rgba(0, 0, 0, root.isDark ? ShellConfig.options.appearance.glassTintDark : root.clearDim)
    readonly property color bar:            "transparent"

    function themed(item) {
        if (!item)
            return true
        var w = item.Window ? item.Window.window : null
        if (w && w.themed === false)
            return false
        var p = item
        while (p) {
            if (p.themed === false)
                return false
            p = p.parent
        }
        return true
    }

    function ink(item, secondary) {
        if (root.themed(item))
            return secondary ? root.textSecondary : root.textPrimary
        return secondary ? "#a0ffffff" : "#ffffff"
    }

    function useGlass(item) {
        return !root.plainSurfaces || !root.themed(item)
    }

    function pick(lightValue, legacy) {
        return root.isLight ? lightValue : legacy
    }

    function popup(legacy) {
        return MenuBarMetrics.submenuFill
    }

    function luma(c) {
        return 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
    }

    // WCAG relative luminance (linear light), for contrast decisions.
    function relativeLuminance(c) {
        const linear = v => v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    function adaptBox(c) {
        if (c.a >= 0.45)
            return c
        if (root.luma(c) > 0.5)
            return Qt.rgba(0, 0, 0, c.a * 0.6)
        return c
    }

    function boxColor(item, c) {
        return root.isLight && root.themed(item) ? root.adaptBox(c) : c
    }

    function boxRim(item, c) {
        return root.isLight && root.themed(item) ? Qt.rgba(0, 0, 0, c.a * 0.5) : c
    }

    function _luaValue(v) {
        if (typeof v === "string")
            return "\"" + v + "\""
        return String(v)
    }

    function _nest(flat) {
        var out = {}
        for (var key in flat) {
            var parts = key.split(".")
            var cur = out
            for (var i = 0; i < parts.length - 1; i++) {
                if (cur[parts[i]] === undefined)
                    cur[parts[i]] = {}
                cur = cur[parts[i]]
            }
            cur[parts[parts.length - 1]] = flat[key]
        }
        return out
    }

    function _luaTable(o) {
        var parts = []
        for (var k in o) {
            var v = o[k]
            parts.push(k + " = " + (typeof v === "object" ? root._luaTable(v) : root._luaValue(v)))
        }
        return "{ " + parts.join(", ") + " }"
    }

    readonly property var blurLayerNamespaces: ["dock", "globalmenu", "applemenu", "notifcenter", "notifpopup", "ai", "spotlight", "cc", "statusmenu", "about", "power", "reload-popup", "osd", "btbattery", "batteryosd", "switcher"]

    function layerIgnoreEffective() {
        var lowest = root.glassValue("*", "surfaceAlpha")
        for (var i = 0; i < root.glassElements.length; i++)
            lowest = Math.min(lowest, root.glassValue(root.glassElements[i].id, "surfaceAlpha"))
        return Math.max(0, Math.min(ShellConfig.options.appearance.layerIgnoreAlpha, lowest * 0.5))
    }

    function blurPayload() {
        if (root.blurPresetData === null)
            return ""
        var flat = root.effective()
        flat.enabled = true
        flat.variant = root.blurPresetData.variant
        var a = root.blurWindowOpacity.toFixed(2)
        var b = root.blurWindowOpacityInactive.toFixed(2)
        var lua = "hl.config({ decoration = { active_opacity = " + a + ", inactive_opacity = " + b + ", blur = " + root._luaTable(root._nest(flat)) + " } })\n"
            + "pcall(function() if _G.quickintosh_rule then _G.quickintosh_rule:set_enabled(false) end end)\n"
            + "_G.quickintosh_rule = hl.window_rule({ name = \"quickintosh-blur-@TS@\", match = { class = \".*\" }, opacity = \"" + a + " override " + b + " override 1.0 override\" })\n"
            + "pcall(function() for _, r in ipairs(_G.quickintosh_layers or {}) do r:set_enabled(false) end end)\n"
            + "_G.quickintosh_layers = {}\n"
        if (ShellConfig.options.appearance.blurLayers) {
            var popups = ShellConfig.options.appearance.blurLayerPopups ? "true" : "false"
            var ignore = root.layerIgnoreEffective().toFixed(2)
            for (var n = 0; n < root.blurLayerNamespaces.length; n++) {
                var ns = root.blurLayerNamespaces[n]
                lua += "table.insert(_G.quickintosh_layers, hl.layer_rule({ name = \"quickintosh-layer-" + ns + "-@TS@\", match = { namespace = \"quickshell:" + ns + "\" }, blur = true, blur_popups = " + popups + ", ignore_alpha = " + ignore + " }))\n"
            }
        }
        return lua
    }

    readonly property string blurSignature: root.compositorBlur ? root.blurPayload() : ""

    function sync() {
        if (!root.applyToCompositor)
            return
        if (root.compositorBlur && root.blurPresetData !== null) {
            root._run(["hyprctl", "eval", root.blurPayload().split("@TS@").join(String(Date.now()))])
            ShellConfig.options.appearance.blurApplied = true
        } else if (ShellConfig.options.appearance.blurApplied) {
            ShellConfig.options.appearance.blurApplied = false
            root._run(["hyprctl", "reload"])
        }
    }

    readonly property string iconTheme: root.isLight ? "MacTahoe-light" : "MacTahoe-dark"

    readonly property string appScheme: root.isLight ? "prefer-light" : "prefer-dark"

    function applySystem() {
        if (!root.appliesToApps)
            return
        var scheme = root.appScheme
        ShellConfig.options.appearance.appScheme = scheme
        var gtkTheme = root.isLight ? "MacTahoe-Light" : "MacTahoe-Dark"
        var preferDark = root.isLight ? "false" : "true"
        var script = "setkey() { if command -v dconf >/dev/null 2>&1; then dconf write \"/org/gnome/desktop/interface/$1\" \"'$2'\"; "
            + "elif command -v gsettings >/dev/null 2>&1; then gsettings set org.gnome.desktop.interface \"$1\" \"$2\"; fi; }; "
            + "setini() { [ -f \"$1\" ] || return 0; if grep -q \"^$2=\" \"$1\"; then sed -i \"s/^$2=.*/$2=$3/\" \"$1\"; else printf '%s=%s\\n' \"$2\" \"$3\" >> \"$1\"; fi; }; "
            + "setkey color-scheme \"$1\"; "
            + "setkey gtk-theme \"$5\"; "
            + "for g in \"$HOME/.config/gtk-3.0/settings.ini\" \"$HOME/.config/gtk-4.0/settings.ini\"; do "
            + "setini \"$g\" gtk-theme-name \"$5\"; "
            + "setini \"$g\" gtk-application-prefer-dark-theme \"$6\"; done; "
            // This one names the theme's folder, and wins over the name above. Written beside it first: this may be stopped halfway.
            + "css=$(readlink -f \"$HOME/.config/gtk-3.0/gtk.css\"); if [ -w \"$css\" ]; then new=$(sed -E \"s#/MacTahoe-(Light|Dark)/#/$5/#\" \"$css\"); "
            + "theme=$(printf '%s\\n' \"$new\" | sed -n 's/^@import url(\"\\(.*\\)\");.*/\\1/p' | head -n 1); "
            + "if [ -f \"$theme\" ]; then rm -f \"$css\".new.*; printf '%s\\n' \"$new\" > \"$css.new.$$\" && mv -f \"$css.new.$$\" \"$css\"; fi; fi; "
            + "for d in \"$HOME/.local/share/icons\" \"$HOME/.icons\" /usr/share/icons; do "
            + "if [ -d \"$d/$2\" ]; then setkey icon-theme \"$2\"; "
            + "for g in \"$HOME/.config/gtk-3.0/settings.ini\" \"$HOME/.config/gtk-4.0/settings.ini\"; do "
            + "setini \"$g\" gtk-icon-theme-name \"$2\"; done; "
            + "for q in \"$HOME/.config/qt6ct/qt6ct.conf\" \"$HOME/.config/qt5ct/qt5ct.conf\"; do "
            + "[ -f \"$q\" ] && sed -i \"s/^icon_theme=.*/icon_theme=$2/\" \"$q\"; done; "
            + "[ -f \"$HOME/.config/kdeglobals\" ] && sed -i \"/^\\[Icons\\]/,/^\\[/ s/^Theme=.*/Theme=$2/\" \"$HOME/.config/kdeglobals\"; "
            + "break; fi; done; "
            + "[ -f \"$3/tools/quickintosh-colors\" ] && sh \"$3/tools/quickintosh-colors\" \"$4\""
        systemProc.running = false
        systemProc.command = ["sh", "-c", script, "sh", scheme, root.iconTheme, Quickshell.shellDir, root.isLight ? "light" : "dark", gtkTheme, preferDark]
        systemProc.running = true
    }

    function migrate() {
        if (!root.applyToCompositor)
            return
        var m = ShellConfig.options.appearance.mode
        if (m.indexOf("blur:") === 0) {
            if (root.presetById(m.substring(5)) !== null)
                ShellConfig.options.appearance.blurPreset = m.substring(5)
            ShellConfig.options.appearance.mode = "glass"
        }
    }

    function _run(cmd) {
        hyprProc.running = false
        hyprProc.command = cmd
        hyprProc.running = true
    }

    Process {
        id: hyprProc
        stdout: StdioCollector {
            onStreamFinished: {
                var out = text.trim()
                if (out.length > 0 && out !== "ok") {
                    root.lastError = out
                    ShellConfig.options.appearance.blurStatus = out
                    console.warn("Theme: hyprctl responded: " + out)
                } else {
                    root.lastError = ""
                    ShellConfig.options.appearance.blurStatus = out === "ok" ? "ok" : ""
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                var err = text.trim()
                if (err.length > 0) {
                    root.lastError = err
                    ShellConfig.options.appearance.blurStatus = err
                    console.warn("Theme: hyprctl error: " + err)
                }
            }
        }
    }

    Process {
        id: systemProc
    }

    Timer {
        id: syncTimer
        interval: 150
        onTriggered: root.sync()
    }

    Timer {
        id: systemTimer
        interval: 60
        onTriggered: root.applySystem()
    }

    Timer {
        id: settleTimer
        interval: 800
        onTriggered: {
            root.settled = true
            // Once, for a look that was chosen before the other apps were told.
            if (ShellConfig.options.appearance.appScheme !== root.appScheme) systemTimer.restart()
        }
    }

    onModeChanged: if (root.settled) systemTimer.restart()
    onBlurPresetChanged: if (ShellConfig.ready) syncTimer.restart()
    onBlurSignatureChanged: if (ShellConfig.ready) syncTimer.restart()

    Connections {
        target: ShellConfig
        function onReadyChanged() {
            if (!ShellConfig.ready)
                return
            root.migrate()
            syncTimer.restart()
            settleTimer.restart()
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "configreloaded" && root.compositorBlur)
                syncTimer.restart()
        }
    }
}
