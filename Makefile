GO ?= go
.PHONY: build test test-gesture test-native test-input test-e2e build-e2e probe
build:
	GO="$(GO)" ./packaging/build.sh

test: test-gesture test-native
	CGO_ENABLED=1 $(GO) test ./...

test-gesture:
	mkdir -p build
	$(CC) -std=c11 -Wall -Wextra -Werror tests/gesture_test.c -o build/gesture-test
	./build/gesture-test
	$(CC) -std=c11 -Wall -Wextra -Werror tests/gesture_adversary_test.c -o build/gesture-adversary-test
	./build/gesture-adversary-test

test-native: test-input
	$(CC) -fobjc-arc -Wall -Wextra -Werror tests/app_panel_test.m -framework AppKit -framework UniformTypeIdentifiers -o build/app-panel-test
	./build/app-panel-test

test-input:
	mkdir -p build
	$(CC) -Wall -Wextra -Werror -Wno-unused-parameter tests/input_focus_test.m -framework Cocoa -framework ApplicationServices -framework Carbon -o build/input-focus-test
	./build/input-focus-test

probe:
	$(GO) run ./probes/hotkey
