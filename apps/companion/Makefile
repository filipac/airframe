PREFIX ?= $(HOME)/.local
APP ?= $(HOME)/Applications/AeroSpaceCompanion.app
BIN := $(shell swift build -c release --show-bin-path 2>/dev/null)/aerospace-companion
# A real signing identity keeps the Screen Recording grant across rebuilds; ad-hoc ("-") loses it each time.
SIGN_ID ?= $(shell security find-identity -v -p codesigning 2>/dev/null | awk 'NR==1 && /"/ {print $$2}')

build:
	swift build -c release

install: build
	-$(PREFIX)/bin/aerospace-companion quit
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS" $(PREFIX)/bin
	cp Info.plist "$(APP)/Contents/Info.plist"
	cp $(BIN) "$(APP)/Contents/MacOS/aerospace-companion"
	codesign --force --sign "$(if $(SIGN_ID),$(SIGN_ID),-)" "$(APP)"
	ln -sf "$(APP)/Contents/MacOS/aerospace-companion" $(PREFIX)/bin/aerospace-companion
	@echo "Installed $(APP) and $(PREFIX)/bin/aerospace-companion"

.PHONY: build install
