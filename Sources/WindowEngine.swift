import AppKit
import ApplicationServices

// Private API for getting CGWindowID from AXUIElement
@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

final class WindowEngine {

    /// Cap synchronous AX round-trips so one hung app can't freeze the main thread.
    private static let messagingTimeout: Float = 0.25

    /// Undocumented AX attribute that apps (Spotify, Electron/Chromium) set when an assistive
    /// client is detected; while true they apply geometry changes asynchronously/animated. See
    /// `setFrame`, which temporarily disables it to make moves land synchronously and precisely.
    private static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface" as CFString

    /// Apps whose last read timed out, and until when to leave them alone. Background work skips
    /// them, so a hung app costs one timeout every couple of seconds instead of several per pass.
    private var unresponsiveUntil: [pid_t: Date] = [:]
    private static let unresponsiveBackoff: TimeInterval = 2

    /// The last app `focus` activated. Activation lands ~100–150ms later, and until then
    /// `frontmostApplication` still names the previous app.
    private var pendingActivation: (pid: pid_t, until: Date)?

    init() {
        // The process-wide default. A timeout set on an application element covers only that
        // element, not the windows read from it: without this, one read from a hung app's window
        // blocks the main thread for 1.5s (measured), not 0.25s.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.messagingTimeout)
    }

    /// Per-application AX elements (timeout-stamped), reused across calls and keyed by pid.
    private var appElementCache: [pid_t: AXUIElement] = [:]

    /// Window AX elements keyed by CGWindowID, so zone maintenance can reach a known
    /// window without rescanning every running app's window list on each keypress.
    /// An entry for a closed window fails its (best-effort) AX calls — and reads as `.gone`
    /// from `snapshot` — for the few seconds until the manager's cleanup calls `pruneCaches`, which
    /// also bounds the cache: `getWindowID` fills it for every window it sees, tracked or not.
    private var windowElementCache: [CGWindowID: AXUIElement] = [:]

    /// Get the currently focused window's AXUIElement
    func getFocusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(axApp, Self.messagingTimeout)

        var focusedWindow: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedWindow)
        if result == .cannotComplete {
            // Too busy to say. The window server knows which of its windows is in front.
            unresponsiveUntil[app.processIdentifier] = Date().addingTimeInterval(Self.unresponsiveBackoff)
            return frontWindow(of: app.processIdentifier)
        }
        unresponsiveUntil[app.processIdentifier] = nil
        guard result == .success, let window = focusedWindow,
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }

        return (window as! AXUIElement)
    }

    /// An app's frontmost normal window, without asking the app — so only if it was seen before.
    private func frontWindow(of pid: pid_t) -> AXUIElement? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[CFString: Any]] ?? []
        let front = list.first { ($0[kCGWindowOwnerPID] as? pid_t) == pid && ($0[kCGWindowLayer] as? Int) == 0 }
        return (front?[kCGWindowNumber] as? CGWindowID).flatMap { windowElementCache[$0] }
    }

    /// Get the CGWindowID for a window element
    func getWindowID(_ window: AXUIElement) -> CGWindowID? {
        // This asks the app too. For one that isn't answering, go by what it said before.
        if isBackingOff(from: window), let known = knownID(of: window) { return known }
        var windowID: CGWindowID = 0
        let result = _AXUIElementGetWindow(window, &windowID)
        if result == .cannotComplete {
            backOff(from: window)
            return knownID(of: window)
        }
        guard result == .success else { return nil }
        windowElementCache[windowID] = window
        return windowID
    }

    private func knownID(of window: AXUIElement) -> CGWindowID? {
        windowElementCache.first { CFEqual($0.value, window) }?.key
    }

    /// Get the position of a window
    private func getPosition(_ window: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &value)
        guard result == .success, let value,
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }

        var point = CGPoint.zero
        guard AXValueGetValue(value as! AXValue, .cgPoint, &point) else { return nil }
        return point
    }

    /// Get the size of a window
    private func getSize(_ window: AXUIElement) -> CGSize? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &value)
        guard result == .success, let value,
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }

        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size) else { return nil }
        return size
    }

    /// Get the current frame (position + size) of a window
    private func getFrame(_ window: AXUIElement) -> CGRect? {
        guard let position = getPosition(window), let size = getSize(window) else { return nil }
        return CGRect(origin: position, size: size)
    }

    // MARK: Snapshot

    enum WindowPresence {
        case visible, minimized
        /// The element is dead (kAXErrorInvalidUIElement). Usually the window closed, but not
        /// always: every element reads this way while the screen is locked, and an app can
        /// replace the element of a live window. See `reresolve`.
        case gone
        /// The app didn't answer in time. Says nothing about the window.
        case unresponsive
    }

    struct WindowSnapshot {
        var presence: WindowPresence
        var frame: CGRect?
        var title: String?
    }

    private static let snapshotAttributes = [
        kAXMinimizedAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXTitleAttribute,
    ] as CFArray

    /// Everything Islands needs to know about a window, in one round-trip.
    /// `patient`: read even if the app recently timed out — for the window the user is acting on.
    func snapshot(_ window: AXUIElement, patient: Bool = false) -> WindowSnapshot {
        let pid = getOwnerPID(window)
        if !patient, let pid, let until = unresponsiveUntil[pid], until > Date() {
            return WindowSnapshot(presence: .unresponsive)
        }

        var values: CFArray?
        let result = AXUIElementCopyMultipleAttributeValues(window, Self.snapshotAttributes, AXCopyMultipleAttributeOptions(), &values)
        switch result {
        case .success:
            break
        case .invalidUIElement:
            return WindowSnapshot(presence: .gone)
        case .cannotComplete:
            if let pid { unresponsiveUntil[pid] = Date().addingTimeInterval(Self.unresponsiveBackoff) }
            return WindowSnapshot(presence: .unresponsive)
        default:
            // An app that can't batch: same facts, one at a time.
            let presence = self.presence(of: window)
            if presence == .unresponsive { backOff(from: window) }
            guard presence == .visible || presence == .minimized else { return WindowSnapshot(presence: presence) }
            return WindowSnapshot(presence: presence, frame: getFrame(window), title: title(of: window))
        }
        if let pid { unresponsiveUntil[pid] = nil }

        // An attribute that couldn't be read arrives as an AXValue holding the error; the type
        // checks turn it into nil, and an unreadable kAXMinimized into "visible" (fail-open).
        let list = values as? [AnyObject] ?? []
        guard list.count == 4 else { return WindowSnapshot(presence: .unresponsive) }
        if CFGetTypeID(list[0]) == AXValueGetTypeID() {
            // "Can't be minimized" is an answer; "ask me later" isn't.
            var error = AXError.success
            if AXValueGetValue(list[0] as! AXValue, .axError, &error), error == .cannotComplete {
                return WindowSnapshot(presence: .unresponsive)
            }
        }
        var snapshot = WindowSnapshot(presence: .visible)
        if CFGetTypeID(list[0]) == CFBooleanGetTypeID(), CFBooleanGetValue((list[0] as! CFBoolean)) {
            snapshot.presence = .minimized
        }
        var origin = CGPoint.zero, size = CGSize.zero
        if CFGetTypeID(list[1]) == AXValueGetTypeID(), AXValueGetValue(list[1] as! AXValue, .cgPoint, &origin),
           CFGetTypeID(list[2]) == AXValueGetTypeID(), AXValueGetValue(list[2] as! AXValue, .cgSize, &size) {
            snapshot.frame = CGRect(origin: origin, size: size)
        }
        snapshot.title = list[3] as? String
        return snapshot
    }

    enum Reresolution { case replaced(AXUIElement), missing, unknown }

    /// A window's element died: ask its app for the window again. `.missing` means the app
    /// answered and doesn't list it — closed, or on another Space (apps list only this one's).
    func reresolve(_ windowID: CGWindowID, was element: AXUIElement) -> Reresolution {
        guard let pid = getOwnerPID(element) else { return .missing }
        guard NSRunningApplication(processIdentifier: pid)?.isTerminated == false else { return .missing }
        guard let windows = windows(of: pid) else { return .unknown }
        for window in windows where getWindowID(window) == windowID {
            return snapshot(window).presence == .gone ? .unknown : .replaced(window)
        }
        return .missing
    }

    /// The windows an app lists, or nil if it didn't answer. Leaves out windows on other Spaces
    /// and the hidden tabs of a native tab group.
    func windows(of pid: pid_t) -> [AXUIElement]? {
        if let until = unresponsiveUntil[pid], until > Date() { return nil }
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appElement(for: pid), kAXWindowsAttribute as CFString, &value)
        if result == .cannotComplete { unresponsiveUntil[pid] = Date().addingTimeInterval(Self.unresponsiveBackoff) }
        guard result == .success else { return nil }
        return value as? [AXUIElement]
    }

    /// Whether the screen is locked. While it is, live windows read as `.gone`.
    func isSessionLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        // Another user's session is showing (fast user switching).
        if session[kCGSessionOnConsoleKey as String] as? Bool == false { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// Whether a window is in native full screen. Not on the common path: ask only about a
    /// window that isn't where it should be. Absent or unreadable is `false`.
    func isFullScreen(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &value) == .success,
              let value, CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
        return CFBooleanGetValue((value as! CFBoolean))
    }

    /// Whether a window is showing a native tab bar.
    func hasNativeTabs(_ window: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return false }
        return children.contains { role(of: $0) == kAXTabGroupRole }
    }

    /// Whether a window is a sheet or a system dialog: attached to something else, so not for
    /// snapping. A deny list, because some toolkits report odd subroles for ordinary windows.
    func isAttachedDialog(_ window: AXUIElement) -> Bool {
        if role(of: window) == kAXSheetRole { return true }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &value) == .success else { return false }
        return value as? String == kAXSystemDialogSubrole
    }

    private func role(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// `snapshot`'s presence on its own, for apps that can't answer it as a batch. Reading
    /// kAXMinimized never restores the window — unlike raise/focus/setFrame, which un-minimize a
    /// minimized window as a side effect. Fail-open: absent or non-boolean reads as `.visible`.
    private func presence(of window: AXUIElement) -> WindowPresence {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value)
        if result == .invalidUIElement { return .gone }
        if result == .cannotComplete { return .unresponsive }
        guard result == .success, let value, CFGetTypeID(value) == CFBooleanGetTypeID() else { return .visible }
        return CFBooleanGetValue((value as! CFBoolean)) ? .minimized : .visible
    }

    /// Set a window's frame.
    ///
    /// Most apps apply AX position/size directly, so they take a simple synchronous fast path —
    /// the added cost over a bare set is one attribute read to detect that they're well-behaved,
    /// and one to see where the window landed (`settle`).
    /// Apps that advertise `AXEnhancedUserInterface` (Spotify, Electron/Chromium) instead apply
    /// geometry asynchronously and animated, which desyncs this open-loop manager (stale read-backs,
    /// moves that "fight back"); only those pay for the workaround dance. Keeping that cost off the
    /// common path is deliberate — see the "keep the hot path lean" convention.
    ///
    /// `visibleFrame` (top-left AX coordinates, matching `frame`) is the target screen's visible area,
    /// used only for `repinnedOrigin`. `changesScreen`: the window is coming from another display,
    /// where its size can be clamped mid-move, so a size that didn't take is applied once more.
    ///
    /// Returns where the window landed, or nil if the app didn't answer — it may still apply the
    /// frame later.
    @discardableResult
    func setFrame(_ window: AXUIElement, frame: CGRect, visibleFrame: CGRect, changesScreen: Bool = false) -> CGRect? {
        let axApp = getOwnerPID(window).map { appElement(for: $0) }

        // An app that can't even answer this won't take a frame either; don't wait on three more calls.
        let enhanced: Bool? = axApp == nil ? false : isEnhancedUserInterfaceEnabled(axApp!)
        guard let enhanced else {
            backOff(from: window)
            return nil
        }

        // Fast path: well-behaved apps obey AX directly — position then size, done.
        guard let axApp, enhanced else {
            guard setPosition(window, frame.origin), setSize(window, frame.size) else { return nil }
            if changesScreen, let actual = getFrame(window),
               abs(actual.width - frame.width) > 2 || abs(actual.height - frame.height) > 2
                || abs(actual.minX - frame.minX) > 2 || abs(actual.minY - frame.minY) > 2 {
                guard setPosition(window, frame.origin), setSize(window, frame.size) else { return nil }
            }
            return settle(window, frame: frame, visibleFrame: visibleFrame)
        }

        // Slow path — enhanced-UI apps only. Disable the attribute so writes land synchronously and
        // precisely (yabai/Rectangle do the same), restoring it on every exit via defer.
        setEnhancedUserInterface(axApp, false)
        defer { setEnhancedUserInterface(axApp, true) }

        // size → position → size: shrinking first lets the destination position be accepted (macOS
        // clamps a move that would push an over-large window off-screen); the trailing size re-applies
        // the intent since moving — especially across displays — can re-clamp it.
        guard setSize(window, frame.size), setPosition(window, frame.origin), setSize(window, frame.size) else { return nil }

        // Still inside the enhanced-UI-disabled window, so the read-back is synchronous.
        return settle(window, frame: frame, visibleFrame: visibleFrame)
    }

    /// Read back where a window landed, re-pinning it first if it came out too big for its slot.
    /// One read serves both.
    private func settle(_ window: AXUIElement, frame: CGRect, visibleFrame: CGRect) -> CGRect? {
        guard var actual = snapshot(window, patient: true).frame else { return nil }
        if let origin = repinnedOrigin(for: actual.size, frame: frame, visibleFrame: visibleFrame) {
            guard setPosition(window, origin), let position = getPosition(window) else { return nil }
            actual.origin = position
        }
        return actual
    }

    /// On-screen guarantee: an app that refuses to shrink below a hard minimum keeps the size it
    /// wants, so re-pin its origin to keep the right/bottom edge on screen instead of letting it
    /// march off the edge. Applies to both paths — the minimum is a property of the app's layout,
    /// not of how it applies geometry: Finder (a plain, well-behaved app) won't go under 796pt wide
    /// with a sidebar, which hung 76pt off-screen on a right-half snap of a 1440pt display.
    ///
    /// A target flush against the visible frame's left/top edge can't move on that axis —
    /// `max(minX, …)` returns `minX` again. Such a window still overflows its slot, but into the
    /// screen rather than off it, which is the best available outcome when the app won't be narrower.
    ///
    /// Heights get a text row of slack: terminals round their height to whole rows (to the
    /// nearest, so up to half a row over), which is quantization, not a hard minimum. Lifting such
    /// a window would push it into the band above a stack where the marker is drawn; its last few
    /// points running past the bottom edge is the lesser cost.
    private func repinnedOrigin(for actual: CGSize, frame: CGRect, visibleFrame: CGRect) -> CGPoint? {
        let overWidth = actual.width > frame.width + 2
        let overHeight = actual.height > frame.height + 20
        guard overWidth || overHeight else { return nil }

        var origin = frame.origin
        if overWidth { origin.x = max(visibleFrame.minX, min(origin.x, visibleFrame.maxX - actual.width)) }
        if overHeight { origin.y = max(visibleFrame.minY, min(origin.y, visibleFrame.maxY - actual.height)) }
        guard abs(origin.x - frame.origin.x) > 0.5 || abs(origin.y - frame.origin.y) > 0.5 else { return nil }
        return origin
    }

    /// Set a window's position (top-left, AX coordinates). Best-effort; false only if the app
    /// didn't answer in time, when further calls would each wait as long.
    @discardableResult
    private func setPosition(_ window: AXUIElement, _ position: CGPoint) -> Bool {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else { return true }
        return set(kAXPositionAttribute, of: window, to: value)
    }

    /// Set a window's size. Best-effort, like `setPosition`.
    @discardableResult
    private func setSize(_ window: AXUIElement, _ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return true }
        return set(kAXSizeAttribute, of: window, to: value)
    }

    private func set(_ attribute: String, of window: AXUIElement, to value: CFTypeRef) -> Bool {
        guard AXUIElementSetAttributeValue(window, attribute as CFString, value) == .cannotComplete else { return true }
        backOff(from: window)
        return false
    }

    func isBackingOff(from window: AXUIElement) -> Bool {
        getOwnerPID(window).flatMap { unresponsiveUntil[$0] }.map { $0 > Date() } ?? false
    }

    private func backOff(from window: AXUIElement) {
        if let pid = getOwnerPID(window) { unresponsiveUntil[pid] = Date().addingTimeInterval(Self.unresponsiveBackoff) }
    }

    /// Application AX element for a pid, created once and reused. Stamped with the messaging
    /// timeout like every other application element in this file. An element for a recycled or
    /// dead pid simply fails its (best-effort) AX calls, so the cache needs no invalidation.
    private func appElement(for pid: pid_t) -> AXUIElement {
        if let cached = appElementCache[pid] { return cached }
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, Self.messagingTimeout)
        appElementCache[pid] = axApp
        return axApp
    }

    /// Whether an application currently advertises `AXEnhancedUserInterface`. Absent / non-boolean /
    /// error all read as `false`, so the disable/restore dance only runs when it is explicitly true.
    /// nil: the app didn't answer in time.
    private func isEnhancedUserInterfaceEnabled(_ axApp: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(axApp, Self.enhancedUserInterfaceAttribute, &value)
        if result == .cannotComplete { return nil }
        guard result == .success, let value, CFGetTypeID(value) == CFBooleanGetTypeID() else { return false }
        return CFBooleanGetValue((value as! CFBoolean))
    }

    private func setEnhancedUserInterface(_ axApp: AXUIElement, _ enabled: Bool) {
        AXUIElementSetAttributeValue(axApp, Self.enhancedUserInterfaceAttribute, enabled ? kCFBooleanTrue : kCFBooleanFalse)
    }

    /// Raise a window (bring to front without focusing)
    private func raise(_ window: AXUIElement) {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    /// Bring `window` to the front and give it focus. A stack's members all share one frame, so
    /// putting the new front on top is the whole job — the windows behind never move.
    ///
    /// A raised window of an inactive app lands just below the active app's key window (here,
    /// the outgoing front), so for another app's window the raise only queues it; activating the
    /// app, with `window` made main first, is what brings it up. Activation lands asynchronously
    /// (~100–150ms), in one step, so there is nothing in between to flicker.
    func focus(_ window: AXUIElement) {
        // An app that isn't answering is only activated: that goes through the system, not the app.
        let responds = !isBackingOff(from: window) && set(kAXMainAttribute, of: window, to: kCFBooleanTrue)
        if responds { raise(window) }
        if let pid = getOwnerPID(window) {
            // With another activation in flight, "already frontmost" is about to be wrong:
            // switching A → B → A quickly has to activate A again.
            let superseded = pendingActivation.map { $0.until > Date() && $0.pid != pid } ?? false
            if superseded || NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
                pendingActivation = (pid, Date().addingTimeInterval(0.6))
                NSRunningApplication(processIdentifier: pid)?.activate()
            }
        }
        if responds { AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
    }

    private func title(of window: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// The ID of an app's focused window.
    func focusedWindowID(of pid: pid_t) -> CGWindowID? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement(for: pid), kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return getWindowID(value as! AXUIElement)
    }

    /// On-screen window IDs, front to back, from one window-list copy. Every level: a window kept
    /// on top by its app can be in a stack too.
    func onScreenWindowOrder() -> [CGWindowID] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[CFString: Any]] ?? []
        return list.compactMap { $0[kCGWindowNumber] as? CGWindowID }
    }

    /// Get the PID of the application that owns a window
    func getOwnerPID(_ window: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        let result = AXUIElementGetPid(window, &pid)
        guard result == .success else { return nil }
        return pid
    }

    /// Get an AXUIElement for a window by its CGWindowID. Served from the cache when
    /// possible (every window the manager tracks passed through `getWindowID` once);
    /// the full running-apps scan is the cold-start fallback only.
    func windowElement(for targetID: CGWindowID) -> AXUIElement? {
        if let cached = windowElementCache[targetID] { return cached }
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular else { continue }
            let axApp = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(axApp, Self.messagingTimeout)

            var windowList: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowList)
            guard result == .success, let windows = windowList as? [AXUIElement] else { continue }

            for window in windows {
                if let wid = getWindowID(window), wid == targetID {
                    return window
                }
            }
        }
        return nil
    }

    /// Drop every cached window element except those for `windowIDs` (see `windowElementCache`),
    /// and what is remembered about apps that have quit.
    func pruneCaches(keeping windowIDs: Set<CGWindowID>) {
        windowElementCache = windowElementCache.filter { windowIDs.contains($0.key) }
        let now = Date()
        unresponsiveUntil = unresponsiveUntil.filter { $0.value > now }
        if appElementCache.count > 32 { appElementCache.removeAll() }
    }

    /// The IDs of every window the window server currently lists (on-screen or not), from a
    /// single list copy. Callers checking many windows must use this rather than looking each
    /// one up: every copy walks the whole window list.
    /// nil if the query failed: a live session always has windows, if only the menu bar's.
    func liveWindowIDs() -> Set<CGWindowID>? {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let ids = Set(list.compactMap { $0[kCGWindowNumber] as? CGWindowID })
        return ids.isEmpty ? nil : ids
    }
}
