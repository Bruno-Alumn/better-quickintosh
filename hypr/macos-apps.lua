-- What kind of app a window belongs to. One list for the shortcuts, the window code and the
-- drag code, so an app is a terminal (or a game) for all of them or for none.
--
-- Classes are compared in lower case: the same program reports "Alacritty" or "alacritty",
-- "konsole" or "org.kde.konsole", and a Flatpak uses its application id.
-- Loaded before the other macos-*.lua modules.

local function set(text)
    local out = {}
    for name in text:gmatch("%S+") do out[name] = true end
    return out
end

local TERMINALS = set([[
    com.mitchellh.ghostty com.mitchellh.ghostty-debug ghostty
    kitty alacritty org.alacritty.alacritty
    foot footclient org.codeberg.dnkl.foot
    org.wezfurlong.wezterm wezterm
    konsole org.kde.konsole yakuake org.kde.yakuake
    org.gnome.terminal gnome-terminal gnome-terminal-server
    org.gnome.ptyxis org.gnome.ptyxis.devel app.devsuite.ptyxis
    org.gnome.console kgx com.raggesilver.blackbox
    com.gexperts.tilix tilix terminator guake
    xfce4-terminal org.xfce.terminal mate-terminal lxterminal qterminal deepin-terminal
    xterm uxterm urxvt st st-256color
    rio com.raphaelamorim.rio dev.warp.warp cool-retro-term
]])

-- Apps with tabs or toolbar buttons in their top 34 px: a double click there is theirs.
local TOP_TABS = set([[
    firefox firefox-esr firefox-developer-edition org.mozilla.firefox
    zen zen-beta zen-twilight app.zen_browser.zen
    librewolf io.gitlab.librewolf-community floorp one.ablaze.floorp waterfox
    brave-browser com.brave.browser chromium chromium-browser org.chromium.chromium
    google-chrome google-chrome-beta google-chrome-unstable com.google.chrome
    vivaldi vivaldi-stable com.vivaldi.vivaldi opera com.opera.opera
    microsoft-edge microsoft-edge-stable com.microsoft.edge helium thorium-browser
    antigravity code code-oss code-insiders vscodium codium cursor windsurf
    com.visualstudio.code com.visualstudio.code-oss com.vscodium.codium
    obsidian md.obsidian.obsidian
    discord discord-ptb discord-canary com.discordapp.discord vesktop dev.vencord.vesktop
    spotify com.spotify.client slack com.slack.slack ardia
]])

local function classOf(w)
    if not w then return "" end
    local c = w.class
    if type(c) ~= "string" or c == "" then c = w.initial_class end
    return type(c) == "string" and c:lower() or ""
end

-- Those of them that are editors: Ctrl+Shift+V is something else there (a preview).
local EDITORS = set([[
    antigravity code code-oss code-insiders vscodium codium cursor windsurf
    com.visualstudio.code com.visualstudio.code-oss com.vscodium.codium spotify com.spotify.client
]])

local function isTerminal(w) return TERMINALS[classOf(w)] == true end
local function hasTopTabs(w) return TOP_TABS[classOf(w)] == true end

-- A game wants the keys and the mouse as they are.
local function isGame(w)
    local cls = classOf(w)
    if cls:match("^steam_app_%d+$") or cls == "gamescope" or cls:match("%.exe$")
        or cls:match("^minecraft") or cls:match("^net%.minecraft")
    then
        return cls ~= "steam_app_0" -- Proton's name for tools and launchers without an id
    end
    return w ~= nil and w.content_type == "game"
end

-- Edge to edge (2), not maximized (1).
local function isFullscreen(w) return w ~= nil and (w.fullscreen or 0) >= 2 end

-- Menus, tooltips and toasts that an XWayland app opens as windows of their own. The app puts
-- them where they belong; moving, raising or remembering one breaks the menu.
local function isPopup(w)
    if not w or not w.xwayland then return false end
    local title = w.title or ""
    if title:match("^win%d+$") or title:match("^notificationtoasts") then return true end
    local size = w.size
    return title == "" and size ~= nil and (size.x < 460 or size.y < 300)
end

-- The floating video of a browser. Its title is translated.
local PIP_TITLES = {
    ["picture-in-picture"] = true, ["picture in picture"] = true, ["picture in picture mode"] = true,
    ["pantalla en pantalla"] = true, ["imagen en imagen"] = true, ["imagen con imagen incrustada"] = true,
    ["imatge en imatge"] = true, ["imatge sobre imatge"] = true, ["bild-im-bild"] = true, ["bild im bild"] = true,
    ["incrustation vidéo"] = true, ["vídeo em janela flutuante"] = true, ["immagine nell'immagine"] = true,
}
local function isPip(w)
    local title = w and w.title
    return type(title) == "string" and PIP_TITLES[title:lower()] == true
end

-- What the modules know about windows (the frame before a snap, a zoom, picture-in-picture) lives in
-- Lua, and a reload of the configuration, which every change of a shortcut in Settings is, starts Lua
-- anew: a snapped window then counted as one of that size, and its app opened at half a screen ever
-- after. MACOS_APPS.kept(NAME) is a table by window address that survives a reload.
local KEPT_FILE = (os.getenv("XDG_RUNTIME_DIR") or "") .. "/quickintosh-windows-"
    .. (os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or "none") .. ".tsv"
local kept, saved = {}, {}
do
    local f = io.open(KEPT_FILE, "r")
    if f then
        local open = {}
        local ok, windows = pcall(hl.get_windows)
        for _, w in ipairs(ok and type(windows) == "table" and windows or {}) do
            if w.address then open[w.address] = true end
        end
        for line in f:lines() do
            local name, addr, key, kind, value = line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)\t(%a)\t([^\t]*)$")
            if name and open[addr] then
                saved[name] = saved[name] or {}
                saved[name][addr] = saved[name][addr] or {}
                if kind == "n" then value = tonumber(value) elseif kind == "b" then value = value == "true" end
                saved[name][addr][key] = value
            end
        end
        f:close()
        os.remove(KEPT_FILE) -- true only for the moment of the reload
    end
end
local function keptTable(name)
    kept[name] = saved[name] or {}
    return kept[name]
end
hl.on("config.unload", function()
    local f = io.open(KEPT_FILE, "w")
    if not f then return end
    for name, windows in pairs(kept) do
        for addr, record in pairs(windows) do
            for key, value in pairs(record) do
                f:write(table.concat({ name, addr, key, type(value):sub(1, 1), tostring(value) }, "\t"), "\n")
            end
        end
    end
    f:close()
end)

MACOS_APPS = {
    class = classOf,
    kept = keptTable,
    is_terminal = isTerminal,
    pastes_plain = function(w) return TOP_TABS[classOf(w)] == true and not EDITORS[classOf(w)] end,
    has_top_tabs = hasTopTabs,
    is_game = isGame,
    is_fullscreen = isFullscreen,
    is_popup = isPopup,
    is_pip = isPip,
}

-- Title rule instead of code in window.open, so the video never shows up tiled first. Pinned:
-- it stays while you change Space, as on macOS.
hl.window_rule({
    name = "macos-pip",
    match = { title = "(?i)(picture[- ]in[- ]picture( mode)?|pantalla en pantalla|imagen en imagen|imagen con imagen incrustada"
        .. "|imatge (en|sobre) imatge|bild[- ]im[- ]bild|incrustation vid.o|v.deo em janela flutuante|immagine nell'immagine)" },
    float = true,
    pin = true,
    keep_aspect_ratio = true,
})

-- Wayland browsers and players tell the compositor to stay awake while they play. XWayland apps
-- and games cannot, so the battery dim and lock came up in the middle of one.
hl.window_rule({ name = "macos-awake-xwayland", match = { xwayland = true }, idle_inhibit = "fullscreen" })
hl.window_rule({ name = "macos-awake-content", match = { content = "game|video" }, idle_inhibit = "fullscreen" })
hl.window_rule({ name = "macos-awake-games", match = { class = "(?i)(steam_app_[0-9]+|gamescope|.*[.]exe|minecraft.*)" }, idle_inhibit = "fullscreen" })
