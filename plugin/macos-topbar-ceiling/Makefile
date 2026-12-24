# Hyprland plugin, ABI-pinned. Build on the laptop with the compiler that built Hyprland.
#   make           build ../../build/macos-topbar-ceiling-v3.so
#   make install   replace the installed copy; Hyprland loads it at the next login
#   make test      geometry tests; needs only a C++ compiler (macOS too)
#   make check-hooks   on the laptop: is every hooked function still called, not inlined?
#   make check-load    does the built plugin refuse to load into another Hyprland version?
# make predefines CXX=c++ on some systems, so ?= would not always apply.
ifeq ($(origin CXX),default)
CXX        := g++
endif
PKG_CONFIG ?= pkg-config
CXXFLAGS   ?= -O2 -g
PREFIX     ?= $(HOME)/.local
BUILD      := ../../build
NAME       := macos-topbar-ceiling-v3.so
HYPRLAND   := 0.57.2
DEST       := $(DESTDIR)$(PREFIX)/lib/quickintosh-plugins

all: $(BUILD)/$(NAME)

$(BUILD)/$(NAME): macos_topbar_ceiling.cpp ceiling.hpp Makefile
	@v=$$($(PKG_CONFIG) --modversion hyprland) || exit 1; [ "$$v" = "$(HYPRLAND)" ] || { \
	  echo "Hyprland headers are $$v, this plugin is pinned to $(HYPRLAND): re-check every hook first" >&2; exit 1; }
	@mkdir -p $(BUILD)
	$(CXX) $(CXXFLAGS) -std=c++26 -Wall -Wextra -Wno-unused-parameter -fPIC -shared -o $@ $< \
	  $$($(PKG_CONFIG) --cflags hyprland pixman-1 libdrm)

# Rename into place: overwriting the file of a loaded plugin would crash the compositor.
install: all
	install -d $(DEST)
	install -m755 $(BUILD)/$(NAME) $(DEST)/.$(NAME).new
	mv -f $(DEST)/.$(NAME).new $(DEST)/$(NAME)

test:
	@mkdir -p $(BUILD)
	$(CXX) -std=c++20 -g -Wall -Wextra -fsanitize=address,undefined -fno-sanitize-recover=all -o $(BUILD)/test-ceiling test_ceiling.cpp
	$(BUILD)/test-ceiling

# HYPRLAND_BIN=/path/to/Hyprland checks another binary than the one in PATH.
check-hooks:
	./check-hooks.sh $(HYPRLAND_BIN)

check-load: all
	CXX="$(CXX)" PKG_CONFIG="$(PKG_CONFIG)" ./check-load.sh $(BUILD)/$(NAME)

.PHONY: all install test check-hooks check-load
.DELETE_ON_ERROR:
