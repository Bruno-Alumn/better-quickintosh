// ceiling.hpp — the geometry rules of macos-topbar-ceiling, free of Hyprland types so
// `make test` can check them on any machine.
#pragma once

#include <algorithm>
#include <cmath>

namespace Ceiling {

    struct Box {
        double x = 0, y = 0, w = 0, h = 0;

        bool   contains(double px, double py) const {
            return px >= x && px < x + w && py >= y && py < y + h;
        }
    };

    constexpr double MIN_HEIGHT     = 120.0; // the ceiling never squeezes a taller window below this
    constexpr double REACH_BOTTOM   = 32.0;  // titlebar kept above the bottom edge
    constexpr double REACH_SIDE     = 80.0;  // window kept on screen horizontally
    constexpr double EDGE_TOLERANCE = 1.0;

    // Whether `want` covers the whole monitor (borderless fullscreen), menu bar included. All
    // four edges count: a screen-sized window merely pushed upwards is not fullscreen.
    inline bool coversMonitor(const Box& want, const Box& mon) {
        return want.x <= mon.x + EDGE_TOLERANCE && want.y <= mon.y + EDGE_TOLERANCE && want.x + want.w >= mon.x + mon.w - EDGE_TOLERANCE &&
            want.y + want.h >= mon.y + mon.h - EDGE_TOLERANCE;
    }

    // Keep `want` below the menu bar. `mon` is the monitor's logical box (scale and rotation
    // already applied) and `barHeight` its reserved top. `cur` is where the window is now:
    // when only the top edge moves, the bottom edge must stay put instead of the window
    // sliding down. `reachable` also keeps enough of the window on screen to grab it again.
    inline Box clamp(Box want, const Box& cur, const Box& mon, double barHeight, double minHeight, bool reachable) {
        // A monitor that is being unplugged can have an empty box.
        if (barHeight <= 0.0 || mon.w <= 0.0 || mon.h <= 0.0 || !std::isfinite(want.x + want.y + want.w + want.h))
            return want;

        const double topFloor = mon.y + barHeight;
        if (want.y < topFloor && !coversMonitor(want, mon)) {
            const bool topEdgeResize = cur.h > 1.0 && std::abs((want.y + want.h) - (cur.y + cur.h)) <= 1.5 && std::abs(want.h - cur.h) > 0.5;
            if (topEdgeResize)
                want.h = std::max({std::min(MIN_HEIGHT, cur.h), minHeight, want.h - (topFloor - want.y)});
            want.y = topFloor;
        }

        if (reachable) {
            want.y = std::min(want.y, mon.y + mon.h - REACH_BOTTOM);
            want.x = std::max(want.x, mon.x - want.w + REACH_SIDE);
            want.x = std::min(want.x, mon.x + mon.w - REACH_SIDE);
        }
        return want;
    }
}
