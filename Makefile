APP := build/Screeen.app

all: $(APP)

$(APP): macos/main.m macos/Info.plist macos/Screeen.icns
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	clang -Os -fobjc-arc -Wall -mmacosx-version-min=14.0 -arch arm64 \
		-Wl,-dead_strip -Wl,-x -framework Cocoa -framework ScreenCaptureKit -framework QuartzCore -framework Carbon -framework ServiceManagement \
		-framework UniformTypeIdentifiers macos/main.m -o $(APP)/Contents/MacOS/screeen
	strip $(APP)/Contents/MacOS/screeen
	cp macos/Info.plist $(APP)/Contents/Info.plist
	cp macos/Screeen.icns $(APP)/Contents/Resources/Screeen.icns
	codesign --force --sign - $(APP)
	touch $(APP)

install: $(APP)
	rm -rf /Applications/Screeen.app
	cp -R $(APP) /Applications/

clean:
	rm -rf build

.PHONY: all install clean
