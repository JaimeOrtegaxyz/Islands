# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Islands is a macOS keyboard-driven window manager. Hold a modifier combo (default `Ctrl+Opt`) + arrow to cycle the focused window through snap fractions; `Enter` maximizes; `Cmd`+arrows resizes centered; `Tab` switches between a stack of windows sharing the same zone. It is a menu-bar-only agent app (`LSUIElement` in `Resources/Info.plist`) — no dock icon, no main window.

It's a Swift Package Manager **executable** (not an Xcode project). All UI is programmatic AppKit; there are no storyboards or `.xib` files.

## Build & run

The Makefile is the source of truth, not `swift build` alone — `swift build` produces a bare binary, but the app needs a bundled `Islands.app` with Info.plist, icons, fonts, and `Sparkle.framework`.

```bash
make          # = make build: Apple Silicon (arm64) release build -> Islands.app
make run      # build, then `open Islands.app`
make clean    # rm -rf .build Islands.app dist
swift build   # fast iteration / type-checking only; does NOT produce a runnable bundle
```

`make test` runs the `IslandsCoreTests` suite (swift-testing) covering the pure layout math in `Sources/IslandsCore`; use it — not bare `swift test`, which lacks the test frameworks under a CommandLineTools-only toolchain. There is no linter config.

After changing window-management logic, the only real verification beyond those unit tests is running the app (`make run`) and exercising hotkeys — behavior depends on live Accessibility state and on-screen windows that unit tests can't model.

## Release

`make release VERSION=x.y.z` does the full Developer ID codesign → DMG → Apple notarize → staple → Sparkle EdDSA sign pipeline. It requires the maintainer's signing identity and a one-time `make notary-setup`, so you generally **cannot run it** in this environment. Before a release the version must be bumped in `Resources/Info.plist` (both `CFBundleVersion` and `CFBundleShortVersionString`) — `release-preflight` aborts on mismatch. Auto-updates are served by Sparkle from `docs/appcast.xml` (published via GitHub Pages at the `SUFeedURL`). Builds are Apple Silicon only since 0.2.0 (0.1.35 was universal), so every appcast item from 0.2.0 on needs `<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>` or Sparkle will offer Intel users an update that can't launch. `RELEASE_GUIDE.md` is gitignored (maintainer-only operational notes).

## Architecture

`Sources/main.swift` boots `NSApplication` with `AppDelegate`. **`AppDelegate.applicationDidFinishLaunching` is the composition root** — it instantiates every manager and wires the dependency graph by hand. Read it first to see how the pieces connect.

Data flow for a window action:

```
Carbon global hotkey  ->  HotkeyManager  ->  WindowManager  ->  WindowEngine  ->  AXUIElement (macOS)
                                                  |
                                                  +-- ScreenManager (multi-monitor geometry)
```

- **`HotkeyManager`** — registers system-wide hotkeys via **Carbon** (`RegisterEventHotKey`), the only reliable way to grab keys globally. A C event-handler callback dispatches to `WindowManager` methods on the main queue. Re-registers itself on `.settingsDidChange`. Only active when Accessibility is trusted (`setEnabled`).

- **`WindowManager`** — the core logic and the largest/most intricate file. Holds all per-window state; `WindowEngine`/`ScreenManager` are mechanical helpers.
  - Every way a stack can lose a member is logged with its reason (`Log.stacks`). When a stack comes apart, read that first: `/usr/bin/log show --last 1h --info --predicate 'subsystem == "com.jaimeortega.app"'` (the full path matters: `log` is a zsh builtin).
  - `AxisLayout` precomputes position/size tables (edge + centered) from a `SnapProfile`'s fractions, plus the index maps that translate between edge ↔ centered states. Built once per axis, rebuilt on settings change.
  - `WindowState` (keyed by `CGWindowID` in `winState`) tracks each window's horizontal/vertical snap index and centered flags.
  - **Stacks ("zones"):** windows snapped to the same slot of the same display are tracked in `stacks`, in a stable order, with `front` the visible one. All members get the same frame (the slot minus the marker band, `StackMarkerStyle.bandHeight`), so only the front is ever seen and `cycleZone` (Tab) just focuses the next member: no window moves. The key is the display's UUID plus `WindowState.slotKey`.
  - **A press moves its own window first** (`commit`). Neighbours are written only if the frame asked of them changes (one window becoming two, or back), and the stack left behind is laid out on the next run-loop turn.
  - **Membership (`standing(of:in:)`):** decides whether a window is still in its stack, by comparing where it is with the recorded `requestedFrame`/`settledFrame` (`StackMembership` in IslandsCore, unit-tested). The rule: a window leaves only on positive evidence. A timeout, a dead AX element while the screen is locked, full screen, a hidden app, or a native tab going behind another are not evidence. Background checks look twice before letting go; a mouse drag lets go at once. Being a member isn't the same as being fit to focus or move: `Standing` says which (a full-screen or suspect member keeps its place but is left alone).
  - **First snap** (`FirstSnap`): the setting only touches an off-grid window's first press, and only the axis the press doesn't name. `closest` keeps the nearest slot there, `fullEdge` spans the screen. The pressed axis is the same either way (`LayoutGeometry.arrowEntry`).
  - **Placements** (`place`, `PlacementRecord`): an app that doesn't take its frame is asked once more, and only if the window is still where it was before; anywhere else means the user has moved it since. `requestedFrame == nil` on a member means it is waiting to be placed. A press on a frozen app is remembered this way and carried out when it answers.
  - **Pausing:** while the screen is locked live windows read as `kAXErrorInvalidUIElement`, and on wake or a display change macOS moves windows itself. `settle`/`resume` leave all stacks alone until that is over, then put them back.
  - **Stack markers:** `StackMarkerController` (`StackMarkers.swift`) draws each stack's tabs or slim dashes in non-activating panels in the band above it — beside the windows, never over them, so nothing fights the window server for z-order (real-window peeks did, and flickered). Clicks and drags call back into `WindowManager`. Changes made outside Islands reach them through `WindowObserver` (AX notifications on stack members: closed, minimized, moved, focus changed), with app activation and a 1s poll as backstops.
  - A 3s `cleanupTimer` prunes closed windows from state.

- **`WindowEngine`** — thin wrapper over the Accessibility API (`AXUIElement`). Gets/sets window frames, raises/focuses. Uses the private SPI `_AXUIElementGetWindow` (declared via `@_silgen_name`) to map an `AXUIElement` to a `CGWindowID`. **A 0.25s messaging timeout covers every AX call**, set once on the system-wide element in `init`: a timeout set on an app element does not reach the windows read from it. `snapshot` reads everything about a window in one round-trip, and an app that times out is left alone for 2s so it can't stall every pass.

- **`ScreenManager`** — multi-monitor geometry and the directional `screenTo{East,West,North,South}` lookups that power "overflow onto the next monitor". **Coordinate-system gotcha:** `NSScreen` uses a bottom-left origin; AX window positions use a top-left origin. `convertToTopLeftCoordinates` bridges them — any new geometry code must be explicit about which space it's in.

- **`SettingsStore` / `AppSettings.swift`** — settings live in `UserDefaults` as a normalized `AppSettingsSnapshot`. Mutating any setter persists and posts `.settingsDidChange`; `WindowManager` and `HotkeyManager` observe it and reconfigure. `ModifierSet` is an `OptionSet` that converts between `NSEvent.ModifierFlags`, Carbon flags, and display symbols. `normalizedSnapshot` guards against invalid modifier combos (e.g. a base combo that collides with the extra modifiers).

- **`AccessibilityManager`** — wraps `AXIsProcessTrusted`. Checking is enough to put Islands in the Accessibility list (seen on macOS 26), so the prompting variant is never used: it only adds macOS's own dialog on top of ours. `AppDelegate` polls trust state every 1s while untrusted and gates hotkeys on it. `AccessibilityOnboardingWindowController` is the one window for all of it: why, what to switch on (docked beside System Settings), done. The last step relaunches, because hotkeys often don't bind correctly until the process restarts after permission is first granted.

- UI controllers (`SettingsWindowController`, `SplashWindowController`, `AccessibilityOnboardingWindowController`, `StatusBar`) are programmatic AppKit. `LaunchAtLoginController` uses `SMAppService`. Custom fonts are bundled and loaded via `Fonts.swift` + `ATSApplicationFontsPath`.

## Conventions

- Managers are `final class`, single-responsibility, injected through initializers (see the composition root). No global singletons except `AccessibilityManager.shared`.
- Cross-component signaling goes through the single `.settingsDidChange` notification, not direct calls.
- Carbon callbacks and AX calls are main-thread-only — work dispatched from C callbacks or background completion handlers hops back to `DispatchQueue.main` (see `HotkeyManager.installHandler` and `AppDelegate.relaunchApplication`).
- **Keep the hot path lean.** Window actions run synchronously on the main thread on every hotkey press, and a single action can fan across several windows (`layoutStack`). Favor a cheap, simple common path over completeness — don't add AX round-trips, slower loops, or extra state to cover rare or app-specific cases. When a workaround is genuinely unavoidable, gate it behind a cheap check so only the windows that need it pay for it, and keep it contained in `WindowEngine` rather than threading branches through the core logic. `WindowEngine.setFrame` is the model: well-behaved apps take a 2-call fast path, and only apps that advertise `AXEnhancedUserInterface` (Spotify, Electron/Chromium) incur the disable-dance. The on-screen re-pin (`repinnedOrigin`) is shared by both paths, and uses the read that records where the window settled.

## `remotion/`

The films that present Islands (Remotion + Bun), one folder per version, each with a `MAKING.md`. Start with `remotion/README.md`, also when asked for a new film. **Unrelated to the app build**: don't pull it into Swift work.

Three files look unused and aren't: `docs/islands.mp4` has a public address, `docs/releases/v0.1.35.png` is shown on the 0.1.35 release page, and `Resources/video-islands.mp4` plays on the welcome screen.
