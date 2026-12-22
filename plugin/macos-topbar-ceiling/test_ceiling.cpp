// Unit tests for ceiling.hpp: `make test`, any C++17 compiler, no Hyprland needed.
#include "ceiling.hpp"
#include <cstdio>

using Ceiling::Box;
using Ceiling::clamp;

static int  failures = 0;

static void expect(const char* what, const Box& got, const Box& want) {
    const bool ok = std::abs(got.x - want.x) < 0.01 && std::abs(got.y - want.y) < 0.01 && std::abs(got.w - want.w) < 0.01 && std::abs(got.h - want.h) < 0.01;
    if (!ok) {
        failures++;
        std::printf("FAIL %s: got %g,%g %gx%g, want %g,%g %gx%g\n", what, got.x, got.y, got.w, got.h, want.x, want.y, want.w, want.h);
    }
}

int main() {
    const Box    lap{0, 0, 1600, 900}; // eDP-1 at 1.2
    const Box    above{0, -1080, 1920, 1080};
    const Box    portrait{1600, -200, 1080, 1920}; // rotated: logical box is already turned
    const double bar = 35;
    const Box    cur{100, 200, 800, 500};

    expect("below the bar is untouched", clamp({100, 100, 800, 500}, cur, lap, bar, 0, true), {100, 100, 800, 500});
    expect("move into the bar stops at it", clamp({100, 10, 800, 500}, cur, lap, bar, 0, true), {100, 35, 800, 500});
    expect("no bar, no ceiling", clamp({100, -50, 800, 500}, cur, lap, 0, 0, true), {100, -50, 800, 500});
    expect("borderless fullscreen covers the bar", clamp({0, 0, 1600, 900}, cur, lap, bar, 0, true), {0, 0, 1600, 900});
    expect("a screen-sized window pushed up is not fullscreen", clamp({0, -400, 1600, 900}, {0, 35, 1600, 900}, lap, bar, 0, true), {0, 35, 1600, 900});
    expect("nor is one pushed aside", clamp({300, 0, 1600, 900}, {300, 35, 1600, 900}, lap, bar, 0, false), {300, 35, 1600, 900});
    expect("oversized borderless game", clamp({-160, -90, 1920, 1080}, cur, lap, bar, 0, true), {-160, -90, 1920, 1080});
    expect("small window keeps its bottom edge", clamp({100, 0, 800, 100}, {100, 40, 800, 60}, lap, bar, 0, true), {100, 35, 800, 65});
    expect("tall window is not squeezed flat", clamp({100, -200, 800, 260}, {100, -200, 800, 261}, lap, bar, 0, true), {100, 35, 800, 120});
    expect("unplugged monitor", clamp({100, 10, 800, 500}, cur, {0, 0, 0, 0}, bar, 0, true), {100, 10, 800, 500});
    expect("top-edge resize keeps the bottom edge", clamp({100, 5, 800, 695}, cur, lap, bar, 0, true), {100, 35, 800, 665});
    expect("top-edge resize respects the minimum", clamp({100, 0, 800, 100}, {100, 40, 800, 60}, lap, bar, 300, true), {100, 35, 800, 300});
    expect("clamping twice changes nothing", clamp(clamp({100, 5, 800, 695}, cur, lap, bar, 0, true), cur, lap, bar, 0, true), {100, 35, 800, 665});
    expect("titlebar stays above the bottom", clamp({100, 890, 800, 500}, cur, lap, bar, 0, true), {100, 868, 800, 500});
    expect("left reach", clamp({-790, 100, 800, 500}, cur, lap, bar, 0, true), {-720, 100, 800, 500});
    expect("right reach", clamp({1590, 100, 800, 500}, cur, lap, bar, 0, true), {1520, 100, 800, 500});
    expect("a live drag only has the ceiling", clamp({1590, 10, 800, 500}, cur, lap, bar, 0, false), {1590, 35, 800, 500});
    expect("display above", clamp({100, -1075, 800, 500}, cur, above, bar, 0, true), {100, -1045, 800, 500});
    expect("display to the left, partly below zero", clamp({-1900, -290, 800, 500}, cur, {-1920, -300, 1920, 1080}, bar, 0, true), {-1900, -265, 800, 500});
    expect("rotated display", clamp({1700, -190, 800, 500}, cur, portrait, bar, 0, true), {1700, -165, 800, 500});
    expect("rotated fullscreen", clamp({1600, -200, 1080, 1920}, cur, portrait, bar, 0, true), {1600, -200, 1080, 1920});

    if (!lap.contains(0, 0) || lap.contains(1600, 10) || lap.contains(10, -1) || !above.contains(10, -1)) {
        failures++;
        std::puts("FAIL contains");
    }
    const Box nan = clamp({0, NAN, 10, 10}, cur, lap, bar, 0, true);
    if (!std::isnan(nan.y)) {
        failures++;
        std::puts("FAIL non-finite boxes pass through");
    }

    std::puts(failures ? "ceiling: FAILED" : "ceiling: all passed");
    return failures != 0;
}
