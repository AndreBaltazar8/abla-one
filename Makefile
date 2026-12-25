# The current compiler (sibling checkout), with the export global-roots fix.
ABLAC ?= $(abspath ../ablac/build/ablac)
NIX := nix-shell ../ablac/shell.nix --run
TESTS := $(wildcard tests/unit/*.ab tests/backends/*.ab tests/integration/*.ab tests/remote/client.ab tests/remote/routes.ab)

.PHONY: test-recovery-raw test-recovery test-remote papermono-gallery flash-papermono test ui ui-web ui-web-client gallery-client services-client gallery-thin ui-thin ui-web-live ui-desktop ui-android ui-android-services echo-server gallery-web gallery-android gallery-live gallery-desktop

# What abla.lock names, under .abla/, which a fresh clone hasn't got and the targets that build
# programs of this tree read (without it: E_PACKAGE_IMPORT, `locked package abla-mobile could not
# be resolved`). The compiler prepares it along with a vendor/ copy, which nothing reads here.
.abla/packages: abla.lock
	$(NIX) '$(ABLAC) package vendor --project .'
	rm -rf vendor
	mkdir -p .abla
	touch .abla/packages

# Unit, backend and integration tests (host only).
test: .abla/packages
	mkdir -p build
	$(NIX) '$(ABLAC) build tools/check-native-build-roots.ab -o build/check-native-build-roots --fast'
	./build/check-native-build-roots "$(CURDIR)" --self-test
	$(NIX) '$(ABLAC) test $(TESTS)'
	$(NIX) 'ABLAC="$(ABLAC)" tests/thin_config.sh'
	tests/android_shell.sh
	$(NIX) 'ABLAC=$(ABLAC) tests/layout_size.sh'
	$(NIX) 'ABLAC=$(ABLAC) tests/state_size.sh'
	$(NIX) 'ABLAC=$(ABLAC) tests/dsl_trees.sh'

# @server over real HTTP: the routes, server.lock, client binaries.
test-remote: .abla/packages
	$(NIX) 'ABLAC=$(ABLAC) tests/remote/check.sh'

# Two independent live processes, shared synthetic persistence, node loss and
# a real browser. No production database, external storage or credentials.
test-recovery: .abla/packages
	mkdir -p build
	$(NIX) '$(ABLAC) build tests/ui/recovery_live.ab -o build/recovery-live --fast'
	timeout --signal=TERM --kill-after=10s 180s node tests/ui/web_live_recovery.mjs
	timeout --signal=TERM --kill-after=10s 240s node tests/ui/web_live_raw_recovery.mjs

# Focused raw file/materialization proof, including a real sixty-second deadline.
test-recovery-raw: .abla/packages
	mkdir -p build
	$(NIX) '$(ABLAC) build tests/ui/recovery_live.ab -o build/recovery-live --fast'
	timeout --signal=TERM --kill-after=10s 240s node tests/ui/web_live_raw_recovery.mjs

# Server-rendered gallery pages and their icons.
gallery-web: .abla/packages
	$(NIX) '$(ABLAC) build examples/gallery/web.ab -o build/gallery-web --fast'
	./build/gallery-web
	tools/vector2svg build/gallery/icons --tint examples/gallery/icons/*.xml

gallery-android: .abla/packages
	tools/build-android.sh gallery

ui-web: gallery-web
	node tests/ui/web_gallery.mjs

# One user of the emulator at a time, across projects: the lock NovaKind's suites hold (its tests/android_lock.py).
ANDROID_LOCK ?= $${ANDROID_EMULATOR_LOCK:-/tmp/android-emulator.lock}

# Needs a running emulator or device (adb).
ui-android: gallery-android
	mkdir -p build/ui
	$(NIX) '$(ABLAC) build tests/ui/android_parse.ab -o build/android-parse --fast'
	./build/android-parse
	$(NIX) '$(ABLAC) build tests/ui/android_gallery.ab -o build/android-gallery --fast'
	flock $(ANDROID_LOCK) ./build/android-gallery

# Real requests, uploads, downloads, storage and timers on the emulator,
# against tests/ui/echo.ab through an adb reverse mapping.
ui-android-services: .abla/packages echo-server
	mkdir -p build/ui
	$(NIX) '$(ABLAC) build tests/ui/android_services.ab -o build/android-services --fast'
	flock $(ANDROID_LOCK) tests/ui/android_services.sh

# The gallery in Wasm client mode: build/gallery/client.html (server-rendered)
# with web/host.js and the app's module beside it; any static server works.
gallery-client: gallery-web
	cd examples/gallery && nix-shell $(abspath ../ablac/shell.nix) --run '$(ABLAC) build client_build.ab -o build/client-build --no-cache'
	mkdir -p build/gallery/one
	cp examples/gallery/build/client/gallery.wasm build/gallery/gallery.wasm
	cp src/backends/web/host.js build/gallery/one/host.js

services-client: .abla/packages
	$(NIX) '$(ABLAC) build examples/services/web.ab -o build/services-web --fast'
	./build/services-web
	cd examples/services && nix-shell $(abspath ../ablac/shell.nix) --run '$(ABLAC) build client_build.ab -o build/client-build --no-cache'
	cp examples/services/build/client/services.wasm build/services/services.wasm
	cp src/backends/web/host.js build/services/one/host.js

# The echo server of the services UI tests (tests/ui/echo.ab).
echo-server: .abla/packages
	mkdir -p build
	$(NIX) '$(ABLAC) build tests/ui/echo.ab -o build/echo --fast'

# Wasm client mode in the browser: the gallery (static files) and the
# services demo (against tests/ui/echo.ab).
ui-web-client: gallery-client services-client echo-server
	node tests/ui/web_client_gallery.mjs
	node tests/ui/web_client_routes.mjs
	node tests/ui/web_client_services.mjs

# The gallery's app for thin devices and a device's requests.
gallery-thin: .abla/packages
	$(NIX) '$(ABLAC) build examples/gallery/thin.ab -o build/gallery-thin --fast'

ui-thin: gallery-thin
	$(NIX) '$(ABLAC) build tests/ui/thin_device.ab -o build/thin-device --fast'
	tests/ui/thin_device.sh

gallery-live: gallery-web
	$(NIX) '$(ABLAC) build examples/gallery/live.ab -o build/gallery-live --fast'

# Live web (server-run sessions over WebSocket) as document and as canvas.
ui-web-live: gallery-live
	$(NIX) '$(ABLAC) build tests/ui/viewport_live.ab -o build/viewport-live --fast'
	tests/ui/viewport-live.sh
	tests/backends/live_framing_socket.sh build/gallery-live
	tests/ui/live.sh
	$(NIX) '$(ABLAC) build tests/ui/readfile_live.ab -o build/readfile-live --fast'
	tests/ui/readfile-live.sh
	$(NIX) '$(ABLAC) build tests/ui/direct_live.ab -o build/direct-live --fast'
	timeout --signal=TERM --kill-after=10s 120s node tests/ui/web_direct.mjs

# Linux desktop (abla-graphics window, one-layout, one-raster) under Xvfb.
gallery-desktop: gallery-web
	tools/build-desktop.sh gallery

ui-desktop: gallery-desktop
	tests/ui/desktop_gallery.sh

ui: ui-web ui-web-live ui-web-client ui-thin ui-desktop ui-android ui-android-services

# The gallery on an M5Stack PaperMono, entirely on the device (ESP32-S3).
PORT ?= /dev/ttyACM0
# MODE=thin ONE_HOST=a.b.c.d: the app runs on `make gallery-thin`; the device gets its
# tree, and does layout, scrolling and drawing.
MODE ?= full
papermono-gallery: .abla/packages
	ONE_MODE=$(MODE) ONE_HOST=$(ONE_HOST) tools/build-papermono examples/gallery/papermono build

flash-papermono:
	ONE_MODE=$(MODE) ONE_HOST=$(ONE_HOST) tools/build-papermono examples/gallery/papermono -p $(PORT) flash
