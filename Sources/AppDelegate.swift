import AppKit
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBar: StatusBar!
    private var settingsStore: SettingsStore!
    private var accessibilityManager: AccessibilityManager!
    private var launchAtLoginController: LaunchAtLoginController!
    private var screenManager: ScreenManager!
    private var windowEngine: WindowEngine!
    private var windowManager: WindowManager!
    private var hotkeyManager: HotkeyManager!
    private var settingsWindowController: SettingsWindowController!
    private var accessibilityOnboardingWindowController: AccessibilityOnboardingWindowController!
    private var splashWindowController: SplashWindowController?
    private var accessibilityPollTimer: Timer?
    private var lastAccessibilityTrustedState = false
    private var missedTrustChecks = 0
    private var updaterController: SPUStandardUpdaterController!

    private static let hasSeenSplashKey = "hasSeenSplash"

    func applicationDidFinishLaunching(_ notification: Notification) {
        settingsStore = SettingsStore()
        accessibilityManager = .shared
        launchAtLoginController = LaunchAtLoginController()
        screenManager = ScreenManager()
        windowEngine = WindowEngine()
        windowManager = WindowManager(engine: windowEngine, screens: screenManager, settingsStore: settingsStore)
        hotkeyManager = HotkeyManager(windowManager: windowManager, settingsStore: settingsStore)
        settingsWindowController = SettingsWindowController(
            settingsStore: settingsStore,
            accessibilityManager: accessibilityManager,
            launchAtLoginController: launchAtLoginController
        )
        accessibilityOnboardingWindowController = AccessibilityOnboardingWindowController(accessibilityManager: accessibilityManager)
        updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        statusBar = StatusBar(
            updaterController: updaterController,
            onOpenSettings: { [weak self] in
                self?.showSettings()
            }
        )

        lastAccessibilityTrustedState = accessibilityManager.isTrusted()
        playSplashIfNeeded { [weak self] in
            self?.evaluateAccessibility(showPromptIfNeeded: true)
        }
        print("Islands is running.")
    }

    private func playSplashIfNeeded(then continuation: @escaping () -> Void) {
        guard !UserDefaults.standard.bool(forKey: Self.hasSeenSplashKey) else {
            continuation()
            return
        }
        let splash = SplashWindowController { [weak self] in
            UserDefaults.standard.set(true, forKey: Self.hasSeenSplashKey)
            self?.splashWindowController = nil
            continuation()
        }
        splashWindowController = splash
        splash.showAndPlay()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        evaluateAccessibility(showPromptIfNeeded: false)
    }

    private func showSettings() {
        settingsWindowController.showWindowAndActivate()
    }

    private func evaluateAccessibility(showPromptIfNeeded: Bool) {
        let trusted = accessibilityManager.isTrusted(prompt: showPromptIfNeeded)
        let wasTrusted = lastAccessibilityTrustedState
        lastAccessibilityTrustedState = trusted

        settingsWindowController.refreshSystemState()

        if trusted {
            watchForRevokedAccess()

            if !wasTrusted {
                handleFreshAccessibilityGrant()
                return
            }

            hotkeyManager.setEnabled(true)
            accessibilityOnboardingWindowController.close()
        } else {
            hotkeyManager.setEnabled(false)
            if wasTrusted { windowManager.suspend() }
            startAccessibilityPolling()

            if showPromptIfNeeded {
                accessibilityOnboardingWindowController.showWindowAndActivate()
            }
        }
    }

    /// Access can be switched off, or lapse, while Islands runs. Its shortcuts would then stay
    /// taken system-wide and do nothing, so notice, let go of them, and say so.
    private func watchForRevokedAccess() {
        stopAccessibilityPolling()
        let timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Twice in a row, and not while locked, when Accessibility answers for nothing.
            guard !self.accessibilityManager.isTrusted(), !self.windowEngine.isSessionLocked() else {
                self.missedTrustChecks = 0
                return
            }
            self.missedTrustChecks += 1
            guard self.missedTrustChecks > 1 else { return }
            self.missedTrustChecks = 0
            self.stopAccessibilityPolling()
            self.evaluateAccessibility(showPromptIfNeeded: true)
        }
        timer.tolerance = 1
        accessibilityPollTimer = timer
    }

    private func startAccessibilityPolling() {
        stopAccessibilityPolling()

        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.evaluateAccessibility(showPromptIfNeeded: false)
        }
    }

    private func stopAccessibilityPolling() {
        accessibilityPollTimer?.invalidate()
        accessibilityPollTimer = nil
    }

    private func handleFreshAccessibilityGrant() {
        hotkeyManager.setEnabled(false)
        accessibilityOnboardingWindowController.close()

        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = "Accessibility access is enabled"
        alert.informativeText = "Islands can relaunch now to finish setup cleanly. This avoids the case where permission looks enabled but hotkeys still need a fresh process to work."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Relaunch Islands")
        alert.addButton(withTitle: "Later")

        if alert.runModal() == .alertFirstButtonReturn {
            relaunchApplication()
        } else {
            hotkeyManager.setEnabled(true)
        }
    }

    private func relaunchApplication() {
        let bundleURL = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true

        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { [weak self] _, error in
            // The completion handler runs on a background queue; all AppKit / Carbon
            // calls below are main-thread-only, so hop back before touching them.
            DispatchQueue.main.async {
                if let error {
                    self?.hotkeyManager.setEnabled(true)
                    self?.presentRelaunchFailureAlert(message: error.localizedDescription)
                    return
                }

                NSApp.terminate(nil)
            }
        }
    }

    private func presentRelaunchFailureAlert(message: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t relaunch Islands"
        alert.informativeText = "Accessibility is enabled, but the automatic relaunch failed: \(message)"
        alert.alertStyle = .warning
        alert.runModal()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopAccessibilityPolling()
        hotkeyManager.unregisterAll()
    }
}
