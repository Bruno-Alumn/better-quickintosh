# Build the GTK4/libadwaita auth dialogs and the brightness key client.
#   make           build into ../build
#   make install   also copy to ~/.local/bin
#   make test      unit tests of the toolkit-free parts; needs only a C compiler (macOS too)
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

.PHONY: all install test
.DELETE_ON_ERROR:
