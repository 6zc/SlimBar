APP := .build/SlimBar.app
CONTENTS := $(APP)/Contents
BIN := $(CONTENTS)/MacOS/SlimBar
DEST := $(HOME)/Applications
SOURCES := SlimBar.swift Conditions.swift Visibility.swift HiddenZone.swift
ARCHS ?= $(shell uname -m)
BINARIES := $(addprefix .build/SlimBar-,$(ARCHS))

.DELETE_ON_ERROR:
.PHONY: all run install release clean
all: $(BIN)

.build/SlimBar-%: $(SOURCES) Makefile
	mkdir -p .build
	xcrun swiftc -swift-version 6 -target $*-apple-macos26.0 -O -parse-as-library $(SOURCES) -o "$@"

$(BIN): $(BINARIES) Info.plist Makefile .build/SlimBar.icns
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp Info.plist "$(CONTENTS)/Info.plist"
	cp .build/SlimBar.icns "$(CONTENTS)/Resources/"
	xcrun lipo -create $(BINARIES) -output "$@"
	xattr -cr "$(APP)"
	codesign --force --sign - "$(APP)"
	codesign --verify --strict --all-architectures "$(APP)"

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

release:
	@set -eu; stage=$$(mktemp -d); trap 'rm -rf "$$stage"' EXIT; \
	$(MAKE) APP="$$stage/SlimBar.app" ARCHS="arm64 x86_64" all; \
	for arch in arm64 x86_64; do xcrun lipo "$$stage/SlimBar.app/Contents/MacOS/SlimBar" -verify_arch "$$arch"; done; \
	ditto -c -k --keepParent --norsrc --noextattr "$$stage/SlimBar.app" .build/SlimBar.zip
	cd .build && shasum -a 256 SlimBar.zip > SlimBar.zip.sha256

clean:
	rm -rf .build
