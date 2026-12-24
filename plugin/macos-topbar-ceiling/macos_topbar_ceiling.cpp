// macos-topbar-ceiling — Native Hyprland 0.57.2 plugin.
//
// 1. Hooks the two places where Hyprland decides a floating window's position, BEFORE it is
//    committed or rendered, for a hard, zero-frame macOS menu-bar ceiling:
//      - CDefaultFloatingAlgorithm::setPositionGlobal: keyboard/IPC moves and resizes, and
//        the final position when a drag ends.
//      - ITarget::setPositionGlobal(CBox): every step of a live mouse drag. Since 0.57
//        CDragStateController::mouseMove() calls it directly and skips the algorithm, so
//        without this hook windows slide under the bar and jump back on release.
//    The rules themselves are in ceiling.hpp.
// 2. Hooks CXdgToplevel::sendWmCapabilities so Hyprland advertises MINIMIZE, MAXIMIZE,
//    and FULLSCREEN capabilities to every Wayland client (enabling GTK4/libadwaita/Qt6/
//    Electron minimize & maximize buttons universally).
// 3. Listens to every window's backend for minimize requests, which Hyprland drops, and
//    forwards them to its own window.minimize event.
// 4. Hooks CToplevelExportClient::captureToplevel, so that asking for a picture of a window that
//    just closed fails instead of getting the asking program (our shell) disconnected.

#define WLR_USE_UNSTABLE

#include <algorithm>
#include <cstdint>
#include <initializer_list>
#include <map>
#include <optional>
#include <stdexcept>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include <sys/mman.h>
#include <unistd.h>

#include <wayland-server-core.h>
#include <hyprland/protocols/xdg-shell.hpp>
#include <hyprland/src/plugins/PluginAPI.hpp>
#include <hyprland/src/layout/LayoutManager.hpp>
#include <hyprland/src/layout/target/Target.hpp>
#include <hyprland/src/desktop/state/WindowState.hpp>
#include <hyprland/src/desktop/view/window/Window.hpp>
#include <hyprland/src/desktop/view/window/WindowBackend.hpp>
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/managers/fullscreen/FullscreenController.hpp>
#include <hyprland/src/managers/input/InputManager.hpp>
#include <hyprland/src/output/Monitor.hpp>
#include <hyprland/src/protocols/ToplevelExport.hpp>
#include <hyprland/src/state/MonitorState.hpp>

#include "ceiling.hpp"

static HANDLE         PHANDLE       = nullptr;
static CFunctionHook* g_pHook       = nullptr;
static CFunctionHook* g_pDragHook   = nullptr;
static CFunctionHook* g_pWmCapsHook = nullptr;
static CFunctionHook* g_pCaptureHook = nullptr;

static CHyprSignalListener                                       g_windowCreateListener;
static CHyprSignalListener                                       g_windowDestroyListener;
static std::vector<std::pair<PHLWINDOWREF, CHyprSignalListener>> g_stateListeners;

// The Hyprland this file was compiled for, in the format of __hyprland_api_get_hash(). Not
// __hyprland_api_get_client_hash(): that is an inline function with a static variable, which
// GCC makes one single object for the whole process. With other plugins loaded first it holds
// the version of the first of them, and an outdated copy of this plugin would pass the check.
// This one has internal linkage, so it is always our own.
static std::string builtForHash() {
    const auto withoutPatch = [](std::string_view v) { return std::string{v.substr(0, v.find_last_of('.'))}; };
    return std::string{GIT_COMMIT_HASH} + "_aq_" + withoutPatch(AQUAMARINE_VERSION) + "_hu_" + withoutPatch(HYPRUTILS_VERSION) + "_hg_" + withoutPatch(HYPRGRAPHICS_VERSION) +
        "_hc_" + withoutPatch(HYPRCURSOR_VERSION) + "_hlg_" + withoutPatch(HYPRLANG_VERSION);
}

// Start of each hooked function; CFunctionHook keeps its own copy private.
static std::map<const CFunctionHook*, uintptr_t> g_hookSource;

// Hyprland takes the target as SP<Layout::ITarget> by value, which the ABI passes as the address of the
// caller's copy. It must come back untouched: the original never changes it, GCC knows that (it compiles
// the callers together with it) and lets them release the reference they remember. Moving out of it
// released it twice, which freed the target of a window that was still open and crashed the compositor.
using SetPositionGlobalFn  = CBox (*)(void* thisptr, const SP<Layout::ITarget>* t, const CBox& box);
using TargetSetPositionFn  = void (*)(Layout::ITarget* thisptr, const CBox& box, uint8_t flags);
using SendWmCapabilitiesFn = void (*)(void* thisptr, wl_array* capabilities);
using CaptureToplevelFn    = void (*)(CToplevelExportClient* thisptr, uint32_t frame, int32_t overlayCursor, const PHLWINDOW* w);

// The only reader of a minimize request is CWindow::onUpdateState, which ignores it. That
// function cannot be hooked: release builds inline it into its one caller (it has no call
// site left in Arch's 0.57.2 binary), so a hook installs and is never reached. The request
// itself arrives on a signal of the window's backend, for Wayland and X11 windows alike.
static void watchStateRequests(const PHLWINDOW& w) {
    if (!w)
        return;
    const PHLWINDOWREF ref = w;
    if (std::ranges::any_of(g_stateListeners, [&](const auto& l) { return l.first == ref; }))
        return;
    g_stateListeners.emplace_back(ref, w->backend().m_events.stateRequest.listen([ref](const Desktop::View::SBackendStateRequest& request) {
        // Own the window: what listens to window.minimize may drop it.
        const PHLWINDOW win = ref.lock();
        // A window that isn't mapped yet has no workspace to be minimized from.
        if (request.minimized.has_value() && validMapped(win))
            Event::bus()->m_events.window.minimize.emit(win, *request.minimized);
    }));
}

static void watchWindows() {
    g_windowCreateListener  = Event::bus()->m_events.window.create.listen([](const PHLWINDOW& w) { watchStateRequests(w); });
    g_windowDestroyListener = Event::bus()->m_events.window.destroy.listen([](const PHLWINDOWREF& w) {
        std::erase_if(g_stateListeners, [&](const auto& l) { return l.first == w || l.first.expired(); });
    });
    // Windows that were open before the plugin was loaded.
    if (const auto& state = Desktop::windowState()) {
        for (const auto& w : state->windows())
            watchStateRequests(w);
    }
}

// The handlers are code of this plugin: none may outlive it.
static void unwatchWindows() {
    g_windowCreateListener.reset();
    g_windowDestroyListener.reset();
    g_stateListeners.clear();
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

// Reads the private CToplevelExportClient::m_resource: access is not checked in an explicit instantiation.
SP<CHyprlandToplevelExportManagerV1>& managerOf(CToplevelExportClient& client);
template <auto Member>
struct SManagerOf {
    friend SP<CHyprlandToplevelExportManagerV1>& managerOf(CToplevelExportClient& client) {
        return client.*Member;
    }
};
template struct SManagerOf<&CToplevelExportClient::m_resource>;

// Frames of windows that were gone, until the client destroys them.
static std::vector<SP<CHyprlandToplevelExportFrameV1>> g_failedFrames;

// A client learns that a window closed only after the fact, so it may well ask for one more picture of it.
// Hyprland then returns without creating the frame the client named, and the client's next request on that
// frame is an "invalid object": a fatal error. Every live preview or glass panel of the shell takes that
// risk whenever a window closes. Create the frame and let it fail, which is what the protocol has for this.
static void hkCaptureToplevel(CToplevelExportClient* thisptr, uint32_t frame, int32_t overlayCursor, const PHLWINDOW* w) {
    if (*w) {
        reinterpret_cast<CaptureToplevelFn>(g_pCaptureHook->m_original)(thisptr, frame, overlayCursor, w);
        return;
    }
    const auto& manager = managerOf(*thisptr);
    const auto  failed  = makeShared<CHyprlandToplevelExportFrameV1>(manager->client(), manager->version(), frame);
    if (!failed->resource()) {
        manager->noMemory();
        return;
    }
    const auto forget = [](CHyprlandToplevelExportFrameV1* gone) { std::erase_if(g_failedFrames, [gone](const auto& f) { return f.get() == gone; }); };
    failed->setOnDestroy(forget);
    failed->setDestroy(forget);
    g_failedFrames.emplace_back(failed);
    failed->sendFailed();
}

static Ceiling::Box toBox(const CBox& b) {
    return {b.x, b.y, b.w, b.h};
}

// The monitor whose menu bar applies to a window placed around `point`. The window's own
// monitor is only a fallback: it is still the old one while a window is being moved across.
static PHLMONITOR monitorAt(const Vector2D& point, const PHLWINDOW& w) {
    if (const auto& tracker = State::monitorState()) {
        for (const auto& m : tracker->monitors()) {
            if (m && toBox(m->logicalBox()).contains(point.x, point.y))
                return m;
        }
    }
    const auto own = w->m_monitor.lock();
    return own && own->m_enabled ? own : nullptr; // unplugged mid-drag: no bar to respect
}

static CBox applyCeiling(Layout::ITarget& t, const CBox& box, const Vector2D& point, bool reachable) {
    const auto w = t.window();
    if (!w || Fullscreen::controller()->isFullscreen(w, Fullscreen::FSMODE_FULLSCREEN))
        return box;
    // X11 menus, tooltips and drag icons belong where their program puts them, next to the
    // window they came from; Hyprland itself leaves them alone as well.
    if (w->backend().isX11() && w->backend().traits().overrideRedirect)
        return box;
    const auto mon = monitorAt(point, w);
    if (!mon)
        return box;

    const auto minSize = t.minSize();
    const auto c       = Ceiling::clamp(toBox(box), toBox(t.position()), toBox(mon->logicalBox()), mon->m_reservedArea.top(), minSize ? minSize->y : 0.0, reachable);
    CBox       clamped = box;
    clamped.x          = c.x;
    clamped.y          = c.y;
    clamped.w          = c.w;
    clamped.h          = c.h;
    return clamped;
}

static CBox hkSetPositionGlobal(void* thisptr, const SP<Layout::ITarget>* t, const CBox& box) {
    const CBox clamped = *t && (*t)->floating() ? applyCeiling(**t, box, box.middle(), true) : box;
    return reinterpret_cast<SetPositionGlobalFn>(g_pHook->m_original)(thisptr, t, clamped);
}

static void hkTargetSetPosition(Layout::ITarget* thisptr, const CBox& box, uint8_t flags) {
    const auto original = reinterpret_cast<TargetSetPositionFn>(g_pDragHook->m_original);

    // Only the window under the mouse. Everything else that ends up here (fullscreen,
    // tiling, X11 menus) is positioned on purpose.
    const auto* drag   = g_layoutManager ? g_layoutManager->dragController().get() : nullptr;
    const auto  target = drag ? drag->target() : nullptr;
    if (!target || target.get() != thisptr || !thisptr->floating()) {
        original(thisptr, box, flags);
        return;
    }

    // While moving, the bar of the display the pointer is on counts, so a window can be
    // carried up to a display above. The pointer holds the window, so it stays reachable.
    const bool moving = drag->mode() == MBIND_MOVE && g_pInputManager;
    original(thisptr, applyCeiling(*thisptr, box, moving ? g_pInputManager->getMouseCoordsInternal() : box.middle(), false), flags);
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

// Hook the function `name` whose demangled signature contains all of `needles`.
static CFunctionHook* installHook(const std::string& name, std::initializer_list<std::string_view> needles, void* replacement) {
    for (const auto& m : HyprlandAPI::findFunctionsByName(PHANDLE, name)) {
        if (!m.address || !std::ranges::all_of(needles, [&](const auto& n) { return m.demangled.contains(n); }))
            continue;
        auto* hook = HyprlandAPI::createFunctionHook(PHANDLE, m.address, replacement);
        if (hook && hook->hook()) {
            g_hookSource[hook] = reinterpret_cast<uintptr_t>(m.address);
            return hook;
        }
        if (hook)
            HyprlandAPI::removeFunctionHook(PHANDLE, hook);
        return nullptr;
    }
    return nullptr;
}

// CFunctionHook::unhook() (0.57.2) makes only the first page of the function writable before it
// restores the patched bytes. If those run into the next page, unloading would crash the
// compositor, so open that page too. (hook() handles both pages.)
static void removeHook(CFunctionHook*& hook) {
    if (!hook)
        return;
    constexpr uintptr_t MAX_PATCH = 32; // a 5-byte jump rounded up to whole instructions
    const uintptr_t     page      = sysconf(_SC_PAGE_SIZE);
    const auto          source    = g_hookSource[hook];
    void* const         next      = reinterpret_cast<void*>((source / page + 1) * page);
    const bool          crosses   = source % page + MAX_PATCH > page && mprotect(next, page, PROT_READ | PROT_WRITE | PROT_EXEC) == 0;
    hook->unhook();
    if (crosses)
        mprotect(next, page, PROT_READ | PROT_EXEC);
    g_hookSource.erase(hook);
    HyprlandAPI::removeFunctionHook(PHANDLE, hook);
    hook = nullptr;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE handle) {
    PHANDLE = handle;

    // Before anything else that calls into Hyprland. `make check-load` tests this.
    if (__hyprland_api_get_hash() != builtForHash())
        throw std::runtime_error("macos-topbar-ceiling: built for another Hyprland, run deploy.sh plugin");

    // On a throw Hyprland removes whatever this plugin already hooked.
    g_pHook = installHook("setPositionGlobal", {"CDefaultFloatingAlgorithm::setPositionGlobal("}, reinterpret_cast<void*>(&hkSetPositionGlobal));
    if (!g_pHook)
        throw std::runtime_error("macos-topbar-ceiling: cannot hook CDefaultFloatingAlgorithm::setPositionGlobal");

    // The rest is worth having but not worth losing the ceiling over.
    g_pDragHook   = installHook("setPositionGlobal", {"Layout::ITarget::setPositionGlobal(", "CBox const&"}, reinterpret_cast<void*>(&hkTargetSetPosition));
    g_pWmCapsHook = installHook("sendWmCapabilities", {"CXdgToplevel::sendWmCapabilities("}, reinterpret_cast<void*>(&hkSendWmCapabilities));
    g_pCaptureHook = installHook("captureToplevel", {"CToplevelExportClient::captureToplevel("}, reinterpret_cast<void*>(&hkCaptureToplevel));
    watchWindows();

    std::string missing;
    if (!g_pDragHook)
        missing += " live-drag";
    if (!g_pWmCapsHook)
        missing += " wm-capabilities";
    if (!g_pCaptureHook)
        missing += " window-capture";
    if (!missing.empty())
        HyprlandAPI::addNotification(PHANDLE, "macos-topbar-ceiling: could not hook:" + missing, CHyprColor{1.0, 0.6, 0.2, 1.0}, 8000);

    return {"macos-topbar-ceiling", "Hard zero-frame macOS top-bar ceiling & universal window controls", "Quickintosh", "1.3.5"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    unwatchWindows();
    removeHook(g_pCaptureHook);
    g_failedFrames.clear();
    removeHook(g_pWmCapsHook);
    removeHook(g_pDragHook);
    removeHook(g_pHook);
}
