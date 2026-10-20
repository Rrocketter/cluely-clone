export DEVELOPER_DIR := /Library/Developer/CommandLineTools

# Local self-signed "Glass Dev" cert keeps TCC grants across rebuilds; ad hoc ("-") if absent.
SIGN_IDENTITY ?= $(shell security find-identity -p codesigning | grep -q '"Glass Dev"' && echo "Glass Dev" || echo -)
APP := build/Glass.app
FW := /Library/Developer/CommandLineTools/Library/Developer/Frameworks
TEST_FLAGS := -Xswiftc -F$(FW) -Xlinker -F$(FW) -Xlinker -rpath -Xlinker $(FW) -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays

.PHONY: build run test clean install logs

build:
	swift build -c debug --product Glass
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp "$$(swift build -c debug --show-bin-path)/Glass" $(APP)/Contents/MacOS/Glass
	cp Resources/Info.plist $(APP)/Contents/Info.plist
	codesign --force --sign "$(SIGN_IDENTITY)" --entitlements Resources/Glass.entitlements $(APP)

run: build
	-pkill -x Glass && sleep 0.5
	open $(APP) --args $(ARGS)

test:
	swift test $(TEST_FLAGS)

clean:
	swift package clean
	rm -rf build

install: build
	mkdir -p $$HOME/Applications
	rm -rf $$HOME/Applications/Glass.app
	cp -R $(APP) $$HOME/Applications/Glass.app

logs:
	log stream --predicate 'subsystem == "com.rrocketter.glass"' --level debug
