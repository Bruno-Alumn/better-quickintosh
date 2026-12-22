# Build the GTK4/libadwaita auth dialogs and the brightness key client.
#   make           build into ../build
#   make install   also copy to ~/.local/bin
#   make test      unit tests of the toolkit-free parts; needs only a C compiler (macOS too)
#   make test-gtk  the dialogs against stand-in helpers; needs GTK and a display (xvfb-run)
# make predefines CC=cc, so ?= would never apply.
ifeq ($(origin CC),default)
CC         := gcc
endif
PKG_CONFIG ?= pkg-config
PREFIX     ?= $(HOME)/.local
CFLAGS     ?= -O2 -g
BUILD      := ../build

WARN   := -Wall -Wextra -Wno-unused-parameter -Wshadow -Wformat=2 -Werror=format-security \
          -Werror=implicit-function-declaration -Werror=incompatible-pointer-types
HARDEN := -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=3 -fstack-protector-strong -fstack-clash-protection -fPIE
ifneq ($(filter x86_64 i%86,$(shell uname -m)),)
HARDEN += -fcf-protection
endif
LINK   := -pie -Wl,-z,relro,-z,now,-z,noexecstack -Wl,--as-needed

BINS   := $(BUILD)/macos-polkit-agent $(BUILD)/macos-keyring-prompter $(BUILD)/brightness-send
COMMON := $(wildcard common/*.h)

all: $(BINS)

$(BUILD)/macos-polkit-agent:     PKGS := gtk4 libadwaita-1 polkit-agent-1
$(BUILD)/macos-keyring-prompter: PKGS := gtk4 libadwaita-1 gcr-4

$(BUILD)/macos-polkit-agent: macos-polkit-agent/macos-polkit-agent.c $(COMMON) Makefile
$(BUILD)/macos-keyring-prompter: macos-keyring-prompter/macos-keyring-prompter.c $(COMMON) Makefile
$(BUILD)/brightness-send: brightness-send/brightness-send.c Makefile

$(BUILD)/macos-polkit-agent $(BUILD)/macos-keyring-prompter: | $(BUILD)
	@$(PKG_CONFIG) --print-errors --exists $(PKGS) || { \
	  echo "$(@F) needs: $(PKGS) (Arch: pacman -S gtk4 libadwaita polkit gcr-4)" >&2; exit 1; }
	$(CC) $(CFLAGS) $(WARN) $(HARDEN) $(CPPFLAGS) -o $@ $< $(LDFLAGS) $(LINK) \
	  $$($(PKG_CONFIG) --cflags --libs $(PKGS)) -lm

$(BUILD)/brightness-send: | $(BUILD)
	$(CC) $(CFLAGS) $(WARN) $(HARDEN) $(CPPFLAGS) -o $@ $< $(LDFLAGS) $(LINK)

$(BUILD):
	mkdir -p $@

install: all
	install -Dm755 -t $(DESTDIR)$(PREFIX)/bin $(BINS)

TESTS := $(BUILD)/test-auth $(BUILD)/test-brightness

$(BUILD)/test-auth: tests/test-auth.c common/bq-auth.h | $(BUILD)
$(BUILD)/test-brightness: tests/test-brightness.c brightness-send/brightness-send.c | $(BUILD)
$(TESTS):
	$(CC) -std=gnu11 -O1 -g -Wall -Wextra -fsanitize=address,undefined -fno-sanitize-recover=all -o $@ $<

test: $(TESTS)
	@set -e; for t in $(TESTS); do $$t; done

GTK_TESTS := $(BUILD)/test-polkit $(BUILD)/test-keyring

$(BUILD)/test-polkit:  PKGS := gtk4 libadwaita-1 polkit-agent-1
$(BUILD)/test-keyring: PKGS := gtk4 libadwaita-1 gcr-4
$(BUILD)/test-polkit:  tests/test-polkit.c macos-polkit-agent/macos-polkit-agent.c $(COMMON) | $(BUILD)
$(BUILD)/test-keyring: tests/test-keyring.c macos-keyring-prompter/macos-keyring-prompter.c $(COMMON) | $(BUILD)
$(GTK_TESTS):
	$(CC) -O1 -g $(WARN) -fsanitize=address,undefined -fno-sanitize-recover=all -o $@ $< \
	  $$($(PKG_CONFIG) --cflags --libs $(PKGS)) -lm

# GTK, Pango and fontconfig keep caches for good, so leak reports would be noise.
test-gtk: $(GTK_TESTS)
	@set -e; for t in $(GTK_TESTS); do \
	  ASAN_OPTIONS=detect_leaks=0 G_DEBUG=fatal-criticals $$t; done

.PHONY: all install test test-gtk
.DELETE_ON_ERROR:
