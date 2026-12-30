APP := build/Assort.app
SOURCES := $(wildcard Sources/*.swift)

.PHONY: build test install uninstall clean
build: $(APP)

$(APP): $(SOURCES) Resources/Info.plist build/Assort.icns Makefile
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	swiftc -O -swift-version 5 -parse-as-library -target $(shell uname -m)-apple-macos14.0 \
		$(SOURCES) -o $(APP)/Contents/MacOS/Assort
	cp Resources/Info.plist $(APP)/Contents/
	cp build/Assort.icns $(APP)/Contents/Resources/
	codesign --force --sign - $(APP)

build/Assort.icns: Sources/FolderIcon.swift scripts/make-icon/main.swift
	mkdir -p build
	swiftc $^ -o build/make-icon
	build/make-icon build/Assort.iconset
	iconutil -c icns build/Assort.iconset -o $@

# Uses pretend agents and temporary folders, so your files and accounts are never touched.
test:
	mkdir -p build
	swiftc -swift-version 5 $(filter-out Sources/AssortApp.swift Sources/PanelView.swift Sources/ReviewCard.swift Sources/WindowView.swift,$(SOURCES)) $(wildcard Tests/*.swift) -o build/tests
	build/tests

install: build
	-pkill -x Assort && sleep 1
	rm -rf /Applications/Assort.app
	cp -R $(APP) /Applications/
	open /Applications/Assort.app

# Removes the app. Turn off "Open at login" first. Sorted files stay where they are.
uninstall:
	-pkill -x Assort && sleep 1
	rm -rf /Applications/Assort.app

clean:
	rm -rf build
