import AppKit
import ApplicationServices

final class AccessibilityManager {
    static let shared = AccessibilityManager()

    private init() {}

    /// Asking is also what puts Islands in the Accessibility list, switched off. The version of
    /// this call that prompts adds nothing but macOS's own dialog, on top of the onboarding window.
    func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
