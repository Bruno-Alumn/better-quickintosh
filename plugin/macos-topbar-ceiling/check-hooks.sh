#!/bin/sh
# check-hooks.sh [path to the Hyprland binary]
#
# Every function the plugin hooks must still be called out of line in the Hyprland it is
# loaded into. A hook on a function that the compiler inlined into its callers installs
# without an error and is never reached: the minimize hook on CWindow::onUpdateState was
# lost that way. Needs nm and objdump (binutils); takes a few seconds.
set -eu

bin=${1:-$(command -v Hyprland || true)}
[ -n "$bin" ] && [ -r "$bin" ] || { echo "check-hooks: no Hyprland binary found, pass its path" >&2; exit 2; }

symbols=$(nm -D --defined-only --demangle=auto "$bin")

# address NAME NEEDLE...: address of the one exported function whose signature contains
# every needle. Keep the needles equal to those of installHook() in the plugin.
address() {
    name=$1 found=$symbols
    shift
    for needle; do
        found=$(printf '%s\n' "$found" | grep -F -- "$needle" || true)
    done
    if [ "$(printf '%s\n' "$found" | grep -c . || true)" -ne 1 ]; then
        echo "check-hooks: $name: expected exactly one function, found:" >&2
        printf '%s\n' "${found:-(none)}" >&2
        return 1
    fi
    printf '%s\n' "$found" | cut -d' ' -f1 | sed 's/^0*//'
}

floating=$(address "floating ceiling" 'CDefaultFloatingAlgorithm::setPositionGlobal(')
drag=$(address "live-drag ceiling" 'Layout::ITarget::setPositionGlobal(' 'CBox const&')
buttons=$(address "window buttons" 'CXdgToplevel::sendWmCapabilities(')
capture=$(address "window capture" 'CToplevelExportClient::captureToplevel(')

calls=$(objdump -d --no-show-raw-insn "$bin" | grep -E "(call|jmp)[a-z]*[[:space:]]+($floating|$drag|$buttons|$capture)[[:space:]]" || true)

status=0
for hook in "floating ceiling:$floating" "live-drag ceiling:$drag" "window buttons:$buttons" "window capture:$capture"; do
    sites=$(printf '%s\n' "$calls" | grep -cE "[[:space:]]${hook##*:}[[:space:]]" || true)
    if [ "$sites" -gt 0 ]; then
        echo "ok    ${hook%%:*}: $sites call sites"
    else
        echo "DEAD  ${hook%%:*}: no call site left, this hook would never run" >&2
        status=1
    fi
done
exit $status
