APP := .build/SlimBar.app
CONTENTS := $(APP)/Contents
BIN := $(CONTENTS)/MacOS/SlimBar
DEST := $(HOME)/Applications
SWIFTC := xcrun swiftc -swift-version 6 -target $(shell uname -m)-apple-macos26.0

.DELETE_ON_ERROR:
.PHONY: all run install clean
all: $(BIN)

$(BIN): SlimBar.swift Conditions.swift Visibility.swift Info.plist Makefile .build/SlimBar.icns
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp Info.plist "$(CONTENTS)/Info.plist"
	cp .build/SlimBar.icns "$(CONTENTS)/Resources/"
	$(SWIFTC) -O -parse-as-library SlimBar.swift Conditions.swift Visibility.swift -o "$@"
	xattr -cr "$(APP)"
	codesign --force --sign - "$(APP)"
	codesign --verify --strict "$(APP)"

.build/SlimBar.icns: Icon.swift
	mkdir -p .build/SlimBar.iconset
	xcrun swift Icon.swift .build/SlimBar.iconset
	iconutil --convert icns .build/SlimBar.iconset --output "$@"

run: all
	open "$(APP)"

install: all
	mkdir -p "$(DEST)"
	ditto --noextattr "$(APP)" "$(DEST)/SlimBar.app"
	codesign --verify --strict "$(DEST)/SlimBar.app"

clean:
	rm -rf .build
