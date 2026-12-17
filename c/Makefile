# Build the GTK4/libadwaita auth dialogs and the brightness key client.  `make` then `make install` (to ~/.local/bin).
CC      ?= gcc
CFLAGS  ?= -O2 -g -Wall -Wextra -Wno-unused-parameter -D_FORTIFY_SOURCE=3 -fstack-protector-strong
PREFIX  ?= $(HOME)/.local
BUILD   := ../build

all: $(BUILD)/macos-polkit-agent $(BUILD)/macos-keyring-prompter $(BUILD)/brightness-send

$(BUILD)/macos-polkit-agent: macos-polkit-agent/macos-polkit-agent.c
	@mkdir -p $(BUILD)
	$(CC) $(CFLAGS) -o $@ $< $$(pkg-config --cflags --libs gtk4 libadwaita-1 polkit-agent-1) -lm

$(BUILD)/macos-keyring-prompter: macos-keyring-prompter/macos-keyring-prompter.c
	@mkdir -p $(BUILD)
	$(CC) $(CFLAGS) -o $@ $< $$(pkg-config --cflags --libs gtk4 libadwaita-1 gcr-4) -lm

$(BUILD)/brightness-send: brightness-send/brightness-send.c
	@mkdir -p $(BUILD)
	$(CC) $(CFLAGS) -o $@ $<

install: all
	install -Dm755 $(BUILD)/brightness-send $(PREFIX)/bin/brightness-send
	install -Dm755 $(BUILD)/macos-polkit-agent $(PREFIX)/bin/macos-polkit-agent
	install -Dm755 $(BUILD)/macos-keyring-prompter $(PREFIX)/bin/macos-keyring-prompter

.PHONY: all install
