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
	$(CC) -std=c11 -Wall -Wextra -Werror tests/gesture_user_behavior_test.c -o build/gesture-user-behavior-test
	./build/gesture-user-behavior-test
	$(CC) -std=c11 -Wall -Wextra -Werror tests/gesture_review_test.c -o build/gesture-review-test
	./build/gesture-review-test

test-native: test-input
	$(CC) -fobjc-arc -Wall -Wextra -Werror tests/app_panel_test.m -framework AppKit -framework UniformTypeIdentifiers -o build/app-panel-test
	./build/app-panel-test

test-input:
	mkdir -p build
	$(CC) -Wall -Wextra -Werror -Wno-unused-parameter tests/input_focus_test.m -framework Cocoa -framework ApplicationServices -framework Carbon -o build/input-focus-test
	./build/input-focus-test
	$(CC) -Wall -Wextra -Werror -Wno-unused-parameter tests/arena_input_test.m -framework Cocoa -framework ApplicationServices -framework Carbon -o build/arena-input-test
	./build/arena-input-test

build-e2e:
	./tests/macos/run.sh --build-only

test-e2e:
	./tests/macos/run.sh --run

probe:
	$(GO) run ./probes/hotkey

.PHONY: test-interrogate test-secure-mouse-delivery test-mapping-removal test-secure-mouse-intent test-native-intent
test-interrogate: test-mapping-removal test-secure-mouse-intent test-native-intent

test-secure-mouse-delivery:
	mkdir -p build/interrogate
	$(CC) -Wall -Wextra -Werror tests/interrogate/secure_mouse_delivery_probe.m -framework Cocoa -framework ApplicationServices -framework Carbon -o build/interrogate/secure-mouse-delivery-probe
	./build/interrogate/secure-mouse-delivery-probe

test-mapping-removal:
	mkdir -p build/interrogate
	$(CC) -Wall -Wextra -Werror -Wno-unused-parameter tests/interrogate/mapping_removal_probe.m -framework Cocoa -framework ApplicationServices -framework Carbon -o build/interrogate/mapping-removal-probe
	./build/interrogate/mapping-removal-probe

test-secure-mouse-intent:
	mkdir -p build/interrogate
	$(CC) -Wall -Wextra -Werror -Wno-unused-parameter tests/interrogate/secure_mouse_intent_probe.m -framework Cocoa -framework ApplicationServices -framework Carbon -o build/interrogate/secure-mouse-intent-probe
	./build/interrogate/secure-mouse-intent-probe

test-native-intent:
	mkdir -p build/interrogate
	$(CC) -Wall -Wextra -Werror -Wno-unused-parameter tests/interrogate/native_intent_probe.m -framework Cocoa -framework ApplicationServices -framework Carbon -o build/interrogate/native-intent-probe
	./build/interrogate/native-intent-probe
