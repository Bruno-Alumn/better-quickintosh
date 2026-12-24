#!/bin/sh
# check-load.sh PLUGIN.so
#
# Loads the built plugin the way Hyprland does, into a stand-in for Hyprland that says it is
# another version: the plugin has to refuse with an exception, before it calls anything else.
# A plugin that is up to date is loaded first, as on the laptop. Linux only; needs g++ and nm.
set -eu

so=$(readlink -f "$1")
dir=$(mktemp -d)
trap 'rm -r "$dir"' EXIT
cxx=${CXX:-g++}

# What another plugin contains: the header's own function, compiled for the running version.
cat > "$dir/neighbour.cpp" <<'EOF'
#include <string>
extern "C" inline __attribute__((visibility("default"))) const char* __hyprland_api_get_client_hash() {
    static const std::string ver = VERSION;
    return ver.c_str();
}
extern "C" const char* neighbour() { return __hyprland_api_get_client_hash(); }
EOF

cat > "$dir/host.cpp" <<'EOF'
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <exception>
#include <stdexcept>
static const char* running;
extern "C" const char* __hyprland_api_get_hash() { return running; }
extern "C" void reached() asm(REACHED);
extern "C" void reached() { throw std::runtime_error("went on"); }
int main(int, char** argv) {
    running = argv[1];
    void* n = dlopen(argv[2], RTLD_LAZY);
    void* p = dlopen(argv[3], RTLD_LAZY);
    if (!n || !p) { std::printf("dlopen: %s\n", dlerror()); return 2; }
    reinterpret_cast<const char* (*)()>(dlsym(n, "neighbour"))();
    // The result is returned through memory; it is never filled in, both cases throw.
    alignas(16) static char result[512];
    try {
        reinterpret_cast<void* (*)(void*, void*)>(dlsym(p, "pluginInit"))(result, p);
    } catch (const std::exception& e) {
        std::puts(e.what());
        std::fflush(stdout);
        std::_Exit(0);
    }
    return 3;
}
EOF

# Everything the plugin wants from Hyprland, as empty symbols. Only the first function it
# calls after the check is real.
undefined=$(ldd -r "$so" 2>&1 | sed -n 's/^undefined symbol: \([^[:space:]]*\).*/\1/p' | sort -u)
reached=$(printf '%s\n' "$undefined" | grep 'findFunctionsByName')
printf '%s\n' "$undefined" | grep -vxF -e "$reached" -e __hyprland_api_get_hash |
    awk '{ printf ".globl %s\n.type %s, @object\n.size %s, 64\n%s: .zero 64\n", $1, $1, $1, $1 }' > "$dir/body.s"
# Hyprland has set up the variables of its own headers long before it loads a plugin: say so,
# or the plugin would do it, with constructors that are only empty symbols here.
nm -D --defined-only "$so" | awk '$2 == "u" && $3 ~ /^_ZGV/ && $3 !~ /client_hash/ { print $3 }' |
    awk '{ printf ".globl %s\n.type %s, @object\n.size %s, 8\n%s: .quad 1\n", $1, $1, $1, $1 }' >> "$dir/body.s"
{ echo '.data'; echo '.balign 16'; cat "$dir/body.s"; echo '.section .note.GNU-stack,"",@progbits'; } > "$dir/stubs.s"
$cxx -O0 -rdynamic -DREACHED="\"$reached\"" -o "$dir/host" "$dir/host.cpp" "$dir/stubs.s" -ldl

# shellcheck disable=SC2046 # several flags
built=$(printf '#include <hyprland/src/version.h>\nGIT_COMMIT_HASH AQUAMARINE_VERSION HYPRUTILS_VERSION HYPRGRAPHICS_VERSION HYPRCURSOR_VERSION HYPRLANG_VERSION\n' |
    $cxx -E -P -x c++ $(${PKG_CONFIG:-pkg-config} --cflags hyprland) - | tail -n 1 | tr -d '"' |
    awk '{ for (i = 2; i <= 6; i++) sub(/\.[^.]*$/, "", $i); print $1 "_aq_" $2 "_hu_" $3 "_hg_" $4 "_hc_" $5 "_hlg_" $6 }')

try() { # VERSION EXPECTED_WORDS
    $cxx -O0 -fPIC -shared -DVERSION="\"$1\"" -o "$dir/neighbour.so" "$dir/neighbour.cpp"
    said=$("$dir/host" "$1" "$dir/neighbour.so" "$so" 2>&1) || said="$said (exit $?)"
    case $said in
    *"$2"*) echo "ok    Hyprland $1: $said" ;;
    *) echo "BAD   Hyprland $1: $said, expected: $2" >&2; status=1 ;;
    esac
}

status=0
try "$built" "went on"
try "0000000_aq_9.9_hu_9.9_hg_9.9_hc_9.9_hlg_9.9" "built for another Hyprland"
exit $status
