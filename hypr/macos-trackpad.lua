-- macOS Trackpad Feel for HP ENVY 13 (SYNA328E:00 06CB:CD50 Touchpad)
--
-- 1. Pointer Acceleration:
--    Exact Apple IOHIDParametricAcceleration curve from macOS 15.7.9
--    (MacBookPro18,3 HIDAccelCurves, tracking_speed = 0.875) sampled into
--    libinput's 64-point custom profile, calibrated to this exact hardware:
--      - Touchpad sensor: 12.0 units/mm (1272x612 over 106x51 mm, from HID descriptor)
--      - Display eDP-1:   1920x1080, 290x170 mm (1.318927 px / macOS point)
--
-- 2. Apple Two-Finger Scrolling:
--    - When running under the maccurves-patched libinput 1.31.3
--      (QUICKINTOSH_MACOS_SCROLL_ACTIVE=1), libinput natively drives Apple's
--      measured 135 -> 228 px/in scroll curve PLUS 240 Hz inertial momentum glide
--      (1.3x-2.6x lift boost, 0.1s plateau, ~7%/60Hz exponential decay, instant
--      touch-to-stop). Here we pass identity scroll_points ("1 0 1") and
--      scroll_factor = 0.65 so speed is controlled cleanly from one place:
--      ~/.config/quickintosh/macos-scroll-scale (deployed default 1.0).
--    - In a stock-libinput session (before relogin), we apply an Apple-proportioned
--      progressive scroll_points curve (0.50x slow precision -> 1.65x fast flicks)
--      so slow reading stays crisp while fast swipes cover long pages smoothly.
--
-- 3. Clickpad & Palm Rejection:
--    Clickfinger behavior (1-finger = left, 2-finger = right, 3-finger = middle),
--    tap-to-click + tap-and-drag without sticky drag_lock, disable-while-typing.
--
-- 4. Full Apple MacBook Multi-Touch Trackpad Gesture Suite:
--    - 3-finger or 4-finger swipe left/right: 1:1 smooth macOS Spaces (workspaces)
--    - 3-finger swipe up:                     macOS Mission Control / Window Exposé
--    - 3-finger swipe down:                   Exit Exposé / restore Reveal Desktop / dismiss open panel
--    - 3-finger pinch in:                     Open Tinycast Command Palette (Cmd+Space)
--    - 3-finger pinch out:                    Toggle Notification Center
--    - 4-finger pinch in (thumb + 3 fingers): Open Launchpad
--    - 4-finger pinch out (spread 4 fingers): Close open panel or Exposé, else Show Desktop
--    - 4-finger swipe up:                     Open Launchpad (ergonomic on compact 51 mm trackpad)
--    - 4-finger swipe down:                   Same as 4-finger pinch out
--    - Cmd + 3-finger swipe:                  1:1 smooth window drag (move) without clicking!
--    - Cmd + 3-finger pinch:                  1:1 smooth window resize!
--    - Cmd + Option + 3-finger swipe up:      1:1 native fullscreen toggle
local HOME = os.getenv("HOME")

local MACOS_POINTER_CURVE =
    "custom 0.0643 " ..
    "0.000000 0.021041 0.045280 0.072721 0.103366 0.137218 0.174280 0.214554 " ..
    "0.258044 0.304752 0.354681 0.407833 0.464212 0.523820 0.586659 0.652733 " ..
    "0.722045 0.794596 0.870391 0.949431 1.031719 1.117259 1.206052 1.298102 " ..
    "1.393412 1.491983 1.593820 1.698924 1.807298 1.918946 2.033869 2.152072 " ..
    "2.273555 2.398323 2.526378 2.657722 2.792359 2.930291 3.071521 3.216052 " ..
    "3.363886 3.515026 3.669475 3.827236 3.988312 4.152704 4.320417 4.491452 " ..
    "4.665813 4.843502 5.024523 5.208876 5.396567 5.587596 5.781968 5.979684 " ..
    "6.180748 6.385163 6.592930 6.804053 7.018534 7.236377 7.457584 7.680431"

-- Exact MacBook Air measured scroll curve (maccurves / mac-scroll.m):
--   0 - 3 in/s:  135 px/in (steady, tactile, finger-glued reading speed)
--   3 - 10 in/s: smooth ramp 135 -> 228 px/in (only ~1.69x, never twitchy)
-- Calibrated to this touchpad's 12.0 units/mm (304.8 raw units/in) sensor.
local APPLE_SCROLL_POINTS =
    "0.1 " ..
    "0.000000 0.044291 0.088583 0.132874 0.177165 0.221457 0.265748 0.310039 " ..
    "0.354331 0.398622 0.444347 0.494382 0.549421 0.609971 0.676388 0.748877 " ..
    "0.827491 0.912134 1.002559 1.098367 1.199010 1.303787 1.411848 1.522191 " ..
    "1.633665 1.744967 1.854642 1.961086 2.062544 2.157109 2.242725 2.318898 " ..
    "2.393701 2.468504 2.543307 2.618110 2.692913 2.767717 2.842520 2.917323 " ..
    "2.992126 3.066929 3.141732"

local macosScrollActive = os.getenv("QUICKINTOSH_MACOS_SCROLL_ACTIVE") == "1"

hl.device({
    name = "syna328e:00-06cb:cd50-touchpad",
    accel_profile = MACOS_POINTER_CURVE,
    scroll_points = macosScrollActive and "1 0 1" or APPLE_SCROLL_POINTS,
    -- Not here but in hyprland.lua: scroll_factor, natural_scroll, disable_while_typing, clickfinger_behavior and
    -- tap_to_click. What a device has of its own wins over what Settings > Trackpad changes.
    middle_button_emulation = false,
    tap_and_drag = true,
    drag_lock = false,
    tap_button_map = "lrm",
})

-- Compensate for Wayland toolkit scroll amplification so EVERY app matches
-- Apple's calm, finger-glued scroll travel (note: scroll_touchpad replaces
-- scroll_factor in Hyprland, and macos-scroll-scale stays at 1.0 so speed
-- stays identical both before and after activating maccurves momentum glide):
--   - Chromium / Electron apps amplify Wayland wl_pointer::axis deltas ~12-20x
--   - Firefox / Gecko apps amplify ~4x
--   - Native GTK4 / Qt6 / Ghostty / Finder use device scroll_factor (0.65)
hl.window_rule({
    name = "apple-scroll-chromium-electron",
    match = { class = "(?i)^(antigravity|ardia|chromium|chromium-browser|google-chrome.*|brave-browser.*|vivaldi.*|microsoft-edge.*|discord|discord-ptb|discord-canary|vesktop|code|code-oss|code-insiders|codium|vscodium|cursor|windsurf|obsidian|spotify|slack|electron"
        -- Flatpak ids, and web apps installed from the browser (chrome-<id>-Default)
        .. "|(chrome|brave|msedge)-.*|org[.]chromium[.]chromium|com[.]google[.]chrome|com[.]brave[.]browser|com[.]vivaldi[.]vivaldi|com[.]microsoft[.]edge|com[.]visualstudio[.]code.*|com[.]vscodium[.]codium|md[.]obsidian[.]obsidian|com[.]discordapp[.]discord|dev[.]vencord[.]vesktop|com[.]spotify[.]client|com[.]slack[.]slack)$" },
    scroll_touchpad = 0.062,
})
hl.window_rule({
    name = "apple-scroll-gecko",
    match = { class = "(?i)^(firefox.*|org[.]mozilla[.]firefox.*|zen.*|app[.]zen_browser[.]zen|librewolf|io[.]gitlab[.]librewolf-community|floorp|one[.]ablaze[.]floorp|waterfox)$" },
    scroll_touchpad = 0.20,
})

-- Responsive macOS-style workspace swipe physics tuned for a 106 mm laptop trackpad.
hl.config({
    gestures = {
        workspace_swipe_distance = 220,
        workspace_swipe_invert = true,
        workspace_swipe_cancel_ratio = 0.25,
        workspace_swipe_min_speed_to_force = 20,
        workspace_swipe_create_new = true,
        workspace_swipe_forever = false,
        workspace_swipe_direction_lock = true,
        workspace_swipe_direction_lock_threshold = 10,
    },
})

local quickintosh = HOME .. "/.local/share/quickintosh/bin/quickintosh"
local tinycast = HOME .. "/.local/bin/tinycast"

-- 1. 3-finger & 4-finger horizontal swipes: 1:1 smooth macOS Spaces (workspaces)
hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })
hl.gesture({ fingers = 4, direction = "horizontal", action = "workspace" })

-- 2. 3-finger vertical swipes: macOS Mission Control / Exposé up, dismiss / exit down
hl.gesture({
    fingers = 3,
    direction = "up",
    action = function()
        -- Up only ever opens Mission Control (down closes it), so a repeated or
        -- overshooting swipe can't bounce it shut.
        if MACOS_EXPOSE then
            MACOS_EXPOSE.enter()
        end
    end,
})
hl.gesture({
    fingers = 3,
    direction = "down",
    action = function()
        if MACOS_EXPOSE and MACOS_EXPOSE.is_active() then
            MACOS_EXPOSE.exit(nil)
        elseif MACOS_REVEAL and MACOS_REVEAL.is_active() then
            MACOS_REVEAL.exit()
        else
            hl.dispatch(hl.dsp.global("quickintosh:close-panels"))
        end
    end,
})

-- 3. 3-finger pinch in/out: Tinycast Command Palette & Notification Center
hl.gesture({
    fingers = 3,
    direction = "pinchin",
    action = function()
        if _G.TRIGGER_TINYCAST then
            _G.TRIGGER_TINYCAST("root")
        else
            hl.dispatch(hl.dsp.exec_cmd(tinycast .. " toggle"))
        end
    end,
})
hl.gesture({
    fingers = 3,
    direction = "pinchout",
    action = function()
        hl.dispatch(hl.dsp.global("quickintosh:notifications"))
    end,
})

-- 4. 4-finger pinch in/out (exact MacBook gestures!): Launchpad & Show/Reveal Desktop
hl.gesture({
    fingers = 4,
    direction = "pinchin",
    action = function()
        hl.dispatch(hl.dsp.global("quickintosh:launchpad"))
    end,
})
-- Spreading undoes the pinch that opened Launchpad or a panel; on a bare desktop it shows it.
local function spreadOrShowDesktop()
    local panelOpen = MACOS_WINDOWS and MACOS_WINDOWS.has_popup and MACOS_WINDOWS.has_popup()
    hl.dispatch(hl.dsp.global("quickintosh:close-panels"))
    if panelOpen then return end
    if MACOS_EXPOSE and MACOS_EXPOSE.is_active() then
        MACOS_EXPOSE.exit(nil)
    elseif MACOS_REVEAL then
        MACOS_REVEAL.toggle()
    end
end
hl.gesture({ fingers = 4, direction = "pinchout", action = spreadOrShowDesktop })

-- 5. 4-finger vertical swipes (easy alternative on compact 51 mm laptop trackpad)
hl.gesture({
    fingers = 4,
    direction = "up",
    action = function()
        hl.dispatch(hl.dsp.global("quickintosh:launchpad"))
    end,
})
hl.gesture({ fingers = 4, direction = "down", action = spreadOrShowDesktop })

-- 6. Modifier + 3-finger continuous 1:1 window manipulation (move, resize, fullscreen)
hl.gesture({ fingers = 3, direction = "swipe", mods = "SUPER", action = "move" })
hl.gesture({ fingers = 3, direction = "pinch", mods = "SUPER", action = "resize" })
hl.gesture({ fingers = 3, direction = "up", mods = "SUPER + ALT", action = "fullscreen" })
