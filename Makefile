.PHONY: build clean run test release release-preflight notary-setup verify-signing sparkle-keys

# Signing / notarization config
SIGN_ID         = Developer ID Application: Jesús Jaime Ortega Cruz (GU57FJMCH4)
# Local-dev signing identity (self-signed). Used by `build` so macOS TCC can pin a
# stable Accessibility grant across rebuilds; `release` re-signs with SIGN_ID anyway.
DEV_SIGN_ID     ?= Islands Dev
TEAM_ID         = GU57FJMCH4
NOTARY_PROFILE  = islands-notary
ENTITLEMENTS    = Resources/Islands.entitlements
INFO_PLIST      = Resources/Info.plist

# Sparkle artifacts (populated by swift build)
SPARKLE_FW      = .build/arm64-apple-macosx/release/Sparkle.framework
SPARKLE_BIN     = .build/artifacts/sparkle/Sparkle/bin
SIGN_UPDATE     = $(SPARKLE_BIN)/sign_update
ARM64_BIN       = .build/arm64-apple-macosx/release/Islands

# Override on the command line: make release VERSION=0.1.1
VERSION ?= dev

build:
	rm -rf Islands.app
	# Apple Silicon only. Intel isn't tested, so we don't ship an x86_64 slice.
	swift build -c release --triple arm64-apple-macosx14.0
	mkdir -p Islands.app/Contents/MacOS
	mkdir -p Islands.app/Contents/Resources
	mkdir -p Islands.app/Contents/Frameworks
	cp $(ARM64_BIN) Islands.app/Contents/MacOS/Islands
	# swift build sets rpath to @loader_path; add the standard bundle Frameworks
	# path so dyld can find Sparkle.framework at @rpath/Sparkle.framework/...
	install_name_tool -add_rpath @executable_path/../Frameworks Islands.app/Contents/MacOS/Islands
	cp Resources/Info.plist Islands.app/Contents/
	cp Resources/Islands.icns Islands.app/Contents/Resources/
	cp Resources/StatusBarIcon.svg Islands.app/Contents/Resources/
	cp Resources/settings-bg.png Islands.app/Contents/Resources/
	cp Resources/settings-small.png Islands.app/Contents/Resources/
	cp Resources/video-islands.mp4 Islands.app/Contents/Resources/
	mkdir -p Islands.app/Contents/Resources/Fonts
	cp Resources/Fonts/*.ttf Islands.app/Contents/Resources/Fonts/
	mkdir -p Islands.app/Contents/Resources/Licenses
	cp Resources/Licenses/*.txt Islands.app/Contents/Resources/Licenses/
	ditto $(SPARKLE_FW) Islands.app/Contents/Frameworks/Sparkle.framework
	# Sign last: install_name_tool above invalidates the linker signature,
	# leaving the bundle unsigned and un-grantable in Accessibility. Use the
	# self-signed "$(DEV_SIGN_ID)" cert when present (stable identity -> the TCC
	# grant survives rebuilds), else fall back to ad-hoc (must re-grant each build).
	@if security find-identity -p codesigning 2>/dev/null | grep -q "$(DEV_SIGN_ID)"; then \
		echo "==> Codesigning Islands.app with '$(DEV_SIGN_ID)' (stable Accessibility identity)"; \
		codesign --force --deep --sign "$(DEV_SIGN_ID)" Islands.app; \
	else \
		echo "==> '$(DEV_SIGN_ID)' cert not found; ad-hoc signing (re-grant Accessibility after each rebuild)"; \
		codesign --force --deep --sign - Islands.app; \
	fi

clean:
	rm -rf .build Islands.app dist

run: build
	open Islands.app

# Run the IslandsCore unit tests (swift-testing).
#
# With full Xcode, `swift test` finds the test frameworks on its own. Under the
# Command Line Tools (no Xcode.app), Testing.framework and lib_TestingInterop
# aren't on the default search/runtime paths, so we point at them explicitly —
# but only when that layout is present, leaving plain `swift test` for Xcode/CI.
DEV_DIR := $(shell xcode-select -p)
ifneq ($(wildcard $(DEV_DIR)/Library/Developer/Frameworks/Testing.framework),)
TEST_FLAGS := -Xswiftc -F -Xswiftc $(DEV_DIR)/Library/Developer/Frameworks \
	-Xlinker -F -Xlinker $(DEV_DIR)/Library/Developer/Frameworks \
	-Xlinker -rpath -Xlinker $(DEV_DIR)/Library/Developer/Frameworks \
	-Xlinker -rpath -Xlinker $(DEV_DIR)/Library/Developer/usr/lib
endif

test:
	swift test $(TEST_FLAGS)

# Build, codesign with Developer ID + hardened runtime, package as a DMG,
# notarize, staple, and sign with Sparkle's EdDSA key.
#
# DMG (not zip) because zip extraction by Finder/Archive Utility creates
# AppleDouble metadata files (._FILENAME) that sit in the framework root
# unsealed, breaking spctl's strict assessment. DMGs are filesystem images
# and preserve symlinks + xattrs faithfully regardless of how they're mounted.
#
# Usage: make release VERSION=0.1.1
.NOTPARALLEL:
release: release-preflight test build
	@mkdir -p dist
	@if [ ! -x "$(SIGN_UPDATE)" ]; then \
		echo "ERROR: Sparkle sign_update not found at $(SIGN_UPDATE)."; \
		exit 1; \
	fi
	@# Installed copies only accept updates signed by the key in their Info.plist.
	@if [ "$$($(SPARKLE_BIN)/generate_keys -p)" != "$$(plutil -extract SUPublicEDKey raw -o - $(INFO_PLIST))" ]; then \
		echo "ERROR: this Mac's Sparkle key is not the one in $(INFO_PLIST)."; \
		echo "       Existing installs would reject the update."; \
		exit 1; \
	fi
	@echo "==> Codesigning Sparkle.framework (--deep preserves Sparkle's"
	@echo "    resource rules that seal Updater.app, Autoupdate, XPC services)"
	codesign --force --deep --options runtime --timestamp --sign "$(SIGN_ID)" \
		Islands.app/Contents/Frameworks/Sparkle.framework
	@echo "==> Codesigning Islands.app with Developer ID + hardened runtime"
	codesign --force --options runtime --timestamp \
		--entitlements $(ENTITLEMENTS) \
		--sign "$(SIGN_ID)" \
		Islands.app
	codesign --verify --deep --strict --verbose=2 Islands.app
	@echo "==> Building DMG with drag-to-install layout"
	@command -v create-dmg >/dev/null 2>&1 || { \
		echo "ERROR: create-dmg is required. Install with: brew install create-dmg"; \
		exit 1; \
	}
	rm -f dist/Islands-$(VERSION).dmg
	# Build a multi-resolution TIFF for the DMG background so it stays crisp
	# on Retina (where Finder renders the window at 2x pixel density).
	# Source: Resources/dmg-background.png at 1360x800 (already 2x of the
	# 680x400 logical DMG window). Designed with the drag-arrow built in.
	# 1x rep: 680x400 px @ 72 dpi. 2x rep: 1360x800 px @ 144 dpi.
	# Notes:
	#   - sips -z forces exact dimensions (--resample* preserves aspect, wrong here)
	#   - DPI metadata (72 vs 144) is what tells Finder these are 1x/2x reps
	#   - tiffutil -cathidpicheck combines + verifies the relationship
	sips -z 400 680 -s dpiHeight 72.0 -s dpiWidth 72.0 \
		Resources/dmg-background.png --out dist/dmg-bg-1x.png > /dev/null
	sips -z 800 1360 -s dpiHeight 144.0 -s dpiWidth 144.0 \
		Resources/dmg-background.png --out dist/dmg-bg-2x.png > /dev/null
	tiffutil -cathidpicheck dist/dmg-bg-1x.png dist/dmg-bg-2x.png \
		-out dist/dmg-background.tiff > /dev/null
	create-dmg \
		--volname "Islands" \
		--background dist/dmg-background.tiff \
		--window-pos 200 120 \
		--window-size 680 400 \
		--icon-size 110 \
		--icon "Islands.app" 170 200 \
		--app-drop-link 510 200 \
		--hide-extension "Islands.app" \
		--no-internet-enable \
		dist/Islands-$(VERSION).dmg \
		Islands.app
	@echo "==> Codesigning DMG"
	codesign --force --timestamp --sign "$(SIGN_ID)" dist/Islands-$(VERSION).dmg
	@echo "==> Submitting DMG to Apple notary service (this can take 1-15 min)"
	xcrun notarytool submit dist/Islands-$(VERSION).dmg \
		--keychain-profile $(NOTARY_PROFILE) \
		--wait
	@echo "==> Notarization accepted. Stapling DMG"
	xcrun stapler staple dist/Islands-$(VERSION).dmg
	xcrun stapler validate dist/Islands-$(VERSION).dmg
	@echo "==> Signing DMG with Sparkle EdDSA key for appcast"
	$(SIGN_UPDATE) dist/Islands-$(VERSION).dmg > dist/Islands-$(VERSION).sig.txt
	@SIG=$$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' dist/Islands-$(VERSION).sig.txt); \
	LENGTH=$$(sed -n 's/.*length="\([0-9]*\)".*/\1/p' dist/Islands-$(VERSION).sig.txt); \
	ACTUAL_LENGTH=$$(stat -f %z dist/Islands-$(VERSION).dmg); \
	if [ -z "$$SIG" ]; then \
		echo "ERROR: Sparkle signature was not written."; \
		exit 1; \
	fi; \
	if [ "$$LENGTH" != "$$ACTUAL_LENGTH" ]; then \
		echo "ERROR: Sparkle length $$LENGTH does not match DMG size $$ACTUAL_LENGTH."; \
		exit 1; \
	fi; \
	$(SIGN_UPDATE) --verify dist/Islands-$(VERSION).dmg "$$SIG"
	@echo "==> Final Gatekeeper assessment on DMG:"
	spctl -a -vvv -t open --context context:primary-signature dist/Islands-$(VERSION).dmg
	@echo ""
	@echo "Release ready: dist/Islands-$(VERSION).dmg"
	@echo "Sparkle sig:   dist/Islands-$(VERSION).sig.txt"
	@echo "Built from:    $$(git rev-parse HEAD)"
	@echo "Next: gh release create v$(VERSION) dist/Islands-$(VERSION).dmg --title v$(VERSION) --target $$(git rev-parse HEAD) --latest"

release-preflight:
	@if [ "$(VERSION)" = "dev" ]; then \
		echo "ERROR: pass VERSION=x.y.z (e.g. make release VERSION=0.1.1)"; \
		exit 1; \
	fi
	@# The version alone can't tell a finished release from the commit that bumped it.
	@if [ -n "$$(git status --porcelain)" ]; then \
		echo "ERROR: uncommitted changes. Release a commit, so the build can be traced to it."; \
		exit 1; \
	fi
	@git fetch -q origin master
	@if [ "$$(git rev-parse HEAD)" != "$$(git rev-parse origin/master)" ]; then \
		echo "ERROR: HEAD is not origin/master. Merge first, then release from master."; \
		exit 1; \
	fi
	@if ! security find-identity -v -p codesigning | grep -qF "$(SIGN_ID)"; then \
		echo "ERROR: no '$(SIGN_ID)' identity on this Mac."; \
		exit 1; \
	fi
	@command -v create-dmg >/dev/null 2>&1 || { \
		echo "ERROR: create-dmg is required. Install with: brew install create-dmg"; \
		exit 1; \
	}
	@BUNDLE_VERSION=$$(plutil -extract CFBundleVersion raw -o - $(INFO_PLIST)); \
	SHORT_VERSION=$$(plutil -extract CFBundleShortVersionString raw -o - $(INFO_PLIST)); \
	if [ "$$BUNDLE_VERSION" != "$(VERSION)" ] || [ "$$SHORT_VERSION" != "$(VERSION)" ]; then \
		echo "ERROR: $(INFO_PLIST) version mismatch."; \
		echo "       CFBundleVersion=$$BUNDLE_VERSION"; \
		echo "       CFBundleShortVersionString=$$SHORT_VERSION"; \
		echo "       VERSION=$(VERSION)"; \
		exit 1; \
	fi

# Inspect the signature on the current Islands.app bundle.
verify-signing:
	@echo "==> codesign info:"
	-codesign -dv --verbose=4 Islands.app
	@echo ""
	@echo "==> Gatekeeper assessment:"
	-spctl -a -vvv -t execute Islands.app

# Generate (or fetch) the Sparkle EdDSA keypair and write the public key into
# Resources/Info.plist. Run once. The private key lives in your Keychain
# forever; back it up if you ever migrate Macs (generate_keys -x exports it).
sparkle-keys:
	@if [ ! -x "$(SPARKLE_BIN)/generate_keys" ]; then \
		echo "Run 'make build' first to fetch Sparkle tools."; exit 1; \
	fi
	@echo "==> Generating or fetching Sparkle EdDSA keypair"
	@echo "    (Keychain may prompt; click Always Allow.)"
	$(SPARKLE_BIN)/generate_keys
	@echo ""
	@echo "==> Writing public key into Resources/Info.plist"
	@KEY=$$($(SPARKLE_BIN)/generate_keys -p) && \
	plutil -replace SUPublicEDKey -string "$$KEY" Resources/Info.plist && \
	echo "    SUPublicEDKey = $$KEY"

# One-time setup: store notarization credentials in the keychain so the release
# target can submit unattended.
#
# Usage: make notary-setup APPLE_ID=you@example.com APP_PASSWORD=xxxx-xxxx-xxxx-xxxx
#
# Get APP_PASSWORD from https://appleid.apple.com -> Sign-In and Security ->
# App-Specific Passwords. Label it "islands-notary" or similar.
notary-setup:
	@if [ -z "$(APPLE_ID)" ] || [ -z "$(APP_PASSWORD)" ]; then \
		echo "Usage: make notary-setup APPLE_ID=you@example.com APP_PASSWORD=xxxx-xxxx-xxxx-xxxx"; \
		echo ""; \
		echo "Generate APP_PASSWORD at https://appleid.apple.com"; \
		echo "  Account -> Sign-In and Security -> App-Specific Passwords"; \
		exit 1; \
	fi
	xcrun notarytool store-credentials $(NOTARY_PROFILE) \
		--apple-id "$(APPLE_ID)" \
		--team-id $(TEAM_ID) \
		--password "$(APP_PASSWORD)"
