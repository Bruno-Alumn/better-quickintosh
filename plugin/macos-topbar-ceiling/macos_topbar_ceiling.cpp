// macos-topbar-ceiling — Native Hyprland 0.57.2 plugin.
//
// 1. Hooks Layout::Floating::CDefaultFloatingAlgorithm::setPositionGlobal directly
//    inside the compositor BEFORE any floating window position is committed or rendered.
//    Result: a hard, zero-frame, zero-latency macOS menu-bar ceiling where floating
//    windows physically cannot enter the top bar for even a single millisecond.
// 2. Hooks CXdgToplevel::sendWmCapabilities so Hyprland advertises MINIMIZE, MAXIMIZE,
//    and FULLSCREEN capabilities to every Wayland client (enabling GTK4/libadwaita/Qt6/
//    Electron minimize & maximize buttons universally).

#define WLR_USE_UNSTABLE

#include <cmath>
#include <cstdint>
#include <algorithm>
#include <string>

#include <wayland-server-core.h>
#include <hyprland/protocols/xdg-shell.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/output/Monitor.hpp>

inline HANDLE         PHANDLE            = nullptr;
inline CFunctionHook* g_pHook            = nullptr;
inline CFunctionHook* g_pWmCapsHook      = nullptr;
inline CFunctionHook* g_pUpdateStateHook = nullptr;

using SetPositionGlobalFn  = CBox (*)(void* thisptr, SP<Layout::ITarget> t, const CBox& box);
using SendWmCapabilitiesFn = void (*)(void* thisptr, wl_array* capabilities);
using OnUpdateStateFn      = void (*)(Desktop::View::CWindow* thisptr, const Desktop::View::SBackendStateRequest& request);

static void hkOnUpdateState(Desktop::View::CWindow* thisptr, const Desktop::View::SBackendStateRequest& request) {
    const std::optional<bool> minimizedReq = request.minimized;
    reinterpret_cast<OnUpdateStateFn>(g_pUpdateStateHook->m_original)(thisptr, request);
    if (minimizedReq.has_value() && thisptr) {
        if (auto win = thisptr->m_self.lock()) {
            Event::bus()->m_events.window.minimize.emit(win, *minimizedReq);
        }
    }
}

static void hkSendWmCapabilities(void* thisptr, wl_array* capabilities) {
    wl_array augmented;
    wl_array_init(&augmented);

    bool hasMaximize   = false;
    bool hasFullscreen = false;
    bool hasMinimize   = false;

    if (capabilities && capabilities->data && capabilities->size >= sizeof(uint32_t)) {
        const size_t    count = capabilities->size / sizeof(uint32_t);
        const uint32_t* items = static_cast<const uint32_t*>(capabilities->data);
        for (size_t i = 0; i < count; ++i) {
            if (items[i] == XDG_TOPLEVEL_WM_CAPABILITIES_MAXIMIZE)   hasMaximize   = true;
            if (items[i] == XDG_TOPLEVEL_WM_CAPABILITIES_FULLSCREEN) hasFullscreen = true;
            if (items[i] == XDG_TOPLEVEL_WM_CAPABILITIES_MINIMIZE)   hasMinimize   = true;
            if (auto* dst = static_cast<uint32_t*>(wl_array_add(&augmented, sizeof(uint32_t)))) {
                *dst = items[i];
            }
        }
    }

    if (!hasMaximize) {
        if (auto* dst = static_cast<uint32_t*>(wl_array_add(&augmented, sizeof(uint32_t)))) {
            *dst = XDG_TOPLEVEL_WM_CAPABILITIES_MAXIMIZE;
        }
    }
    if (!hasFullscreen) {
        if (auto* dst = static_cast<uint32_t*>(wl_array_add(&augmented, sizeof(uint32_t)))) {
            *dst = XDG_TOPLEVEL_WM_CAPABILITIES_FULLSCREEN;
        }
    }
    if (!hasMinimize) {
        if (auto* dst = static_cast<uint32_t*>(wl_array_add(&augmented, sizeof(uint32_t)))) {
            *dst = XDG_TOPLEVEL_WM_CAPABILITIES_MINIMIZE;
        }
    }

    reinterpret_cast<SendWmCapabilitiesFn>(g_pWmCapsHook->m_original)(thisptr, &augmented);
    wl_array_release(&augmented);
}

static CBox hkSetPositionGlobal(void* thisptr, SP<Layout::ITarget> t, const CBox& box) {
    CBox clamped = box;

    if (t && t->floating()) {
        const auto w = t->window();
        if (w) {
            const auto mon = w->m_monitor.lock();
            if (mon) {
                const double topRes = mon->m_reservedArea.top();
                if (topRes > 0.0) {
                    const double topFloor = mon->m_position.y + topRes;
                    const bool   isMonitorFullscreen =
                        (clamped.y <= mon->m_position.y + 1.0) &&
                        (clamped.w >= mon->m_size.x - 1.0) &&
                        (clamped.h >= mon->m_size.y - 1.0);

                    if (!isMonitorFullscreen && clamped.y < topFloor) {
                        const CBox   cur           = t->position();
                        const double curBottom     = cur.y + cur.h;
                        const double newBottom     = clamped.y + clamped.h;
                        const bool   topEdgeResize =
                            (cur.h > 1.0) &&
                            (std::abs(newBottom - curBottom) <= 1.5) &&
                            (std::abs(clamped.h - cur.h) > 0.5);

                        if (topEdgeResize) {
                            const double delta = topFloor - clamped.y;
                            clamped.y          = topFloor;
                            clamped.h          = std::max(120.0, clamped.h - delta);
                        } else {
                            clamped.y = topFloor;
                        }
                    }

                    // Keep titlebar reachable above bottom edge & >= 80px horizontally on screen
                    const double maxY = mon->m_position.y + mon->m_size.y - 32.0;
                    if (clamped.y > maxY)
                        clamped.y = maxY;
                    const double minX = mon->m_position.x - clamped.w + 80.0;
                    const double maxX = mon->m_position.x + mon->m_size.x - 80.0;
                    if (clamped.x < minX)
                        clamped.x = minX;
                    if (clamped.x > maxX)
                        clamped.x = maxX;
                }
            }
        }
    }

    return reinterpret_cast<SetPositionGlobalFn>(g_pHook->m_original)(thisptr, std::move(t), clamped);
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    const std::string HASH        = __hyprland_api_get_hash();
    const std::string CLIENT_HASH = __hyprland_api_get_client_hash();
    if (HASH != CLIENT_HASH) {
        throw std::runtime_error("macos-topbar-ceiling: Hyprland ABI hash mismatch");
    }

    const auto matches = HyprlandAPI::findFunctionsByName(PHANDLE, "setPositionGlobal");
    void*      target  = nullptr;
    for (const auto& m : matches) {
        if (m.demangled.find("CDefaultFloatingAlgorithm::setPositionGlobal") != std::string::npos) {
            target = m.address;
            break;
        }
    }

    if (!target) {
        throw std::runtime_error("macos-topbar-ceiling: CDefaultFloatingAlgorithm::setPositionGlobal not found");
    }

    g_pHook = HyprlandAPI::createFunctionHook(PHANDLE, target, reinterpret_cast<void*>(&hkSetPositionGlobal));
    if (!g_pHook || !g_pHook->hook()) {
        throw std::runtime_error("macos-topbar-ceiling: failed to install hook");
    }

    const auto wmMatches = HyprlandAPI::findFunctionsByName(PHANDLE, "sendWmCapabilities");
    void*      wmTarget  = nullptr;
    for (const auto& m : wmMatches) {
        if (m.demangled.find("CXdgToplevel::sendWmCapabilities(") != std::string::npos) {
            wmTarget = m.address;
            break;
        }
    }
    if (wmTarget) {
        g_pWmCapsHook = HyprlandAPI::createFunctionHook(PHANDLE, wmTarget, reinterpret_cast<void*>(&hkSendWmCapabilities));
        if (g_pWmCapsHook && !g_pWmCapsHook->hook()) {
            HyprlandAPI::removeFunctionHook(PHANDLE, g_pWmCapsHook);
            g_pWmCapsHook = nullptr;
        }
    }

    const auto stateMatches = HyprlandAPI::findFunctionsByName(PHANDLE, "onUpdateState");
    void*      stateTarget  = nullptr;
    for (const auto& m : stateMatches) {
        if (m.demangled.find("CWindow::onUpdateState(") != std::string::npos) {
            stateTarget = m.address;
            break;
        }
    }
    if (stateTarget) {
        g_pUpdateStateHook = HyprlandAPI::createFunctionHook(PHANDLE, stateTarget, reinterpret_cast<void*>(&hkOnUpdateState));
        if (g_pUpdateStateHook && !g_pUpdateStateHook->hook()) {
            HyprlandAPI::removeFunctionHook(PHANDLE, g_pUpdateStateHook);
            g_pUpdateStateHook = nullptr;
        }
    }

    return {"macos-topbar-ceiling", "Hard zero-frame macOS top-bar ceiling & universal window controls", "Quickintosh", "1.2.0"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    if (g_pUpdateStateHook) {
        g_pUpdateStateHook->unhook();
        HyprlandAPI::removeFunctionHook(PHANDLE, g_pUpdateStateHook);
        g_pUpdateStateHook = nullptr;
    }
    if (g_pWmCapsHook) {
        g_pWmCapsHook->unhook();
        HyprlandAPI::removeFunctionHook(PHANDLE, g_pWmCapsHook);
        g_pWmCapsHook = nullptr;
    }
    if (g_pHook) {
        g_pHook->unhook();
        HyprlandAPI::removeFunctionHook(PHANDLE, g_pHook);
        g_pHook = nullptr;
    }
}
