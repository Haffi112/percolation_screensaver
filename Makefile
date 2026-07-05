DERIVED := build
SAVER   := $(DERIVED)/Build/Products/Release/Percolation.saver
DEST    := $(HOME)/Library/Screen Savers

.PHONY: gen build test preview install clean

gen:
	xcodegen generate

build: gen
	xcodebuild -project Percolation.xcodeproj -scheme Percolation \
	  -configuration Release -derivedDataPath $(DERIVED) build

test:
	cd PercolationCore && swift test

preview: gen
	xcodebuild -project Percolation.xcodeproj -scheme PercolationPreview \
	  -configuration Debug -derivedDataPath $(DERIVED) build
	open "$(DERIVED)/Build/Products/Debug/PercolationPreview.app"

install: build
	rm -rf "$(DEST)/Percolation.saver"
	mkdir -p "$(DEST)"
	cp -R "$(SAVER)" "$(DEST)/"
	-killall legacyScreenSaver 2>/dev/null || true
	@echo "Installed. System Settings → Screen Saver → Percolation."

clean:
	rm -rf $(DERIVED) Percolation.xcodeproj
