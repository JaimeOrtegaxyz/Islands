import AppKit
import ApplicationServices
import IslandsCore

// MARK: - Data Types

enum CycleDirection {
    case forward, backward
}

enum CenterDirection {
    case shrink, grow
}

/// The axis a directional (arrow) command steps along. Off-grid snap targets on
/// this axis exclude centered slots, so a Left/Right press never jumps the window
/// toward the screen center or flips it into centered mode — a mode only the
/// center commands enter.
enum ActionAxis {
    case horizontal, vertical
}

/// A directional (arrow) command.
enum ArrowDirection {
    case left, right, up, down

    var axis: ActionAxis {
        switch self {
        case .left, .right: return .horizontal
        case .up, .down: return .vertical
        }
    }

    /// Toward increasing AX coordinates (top-left origin): right and down.
    var isForward: Bool { self == .right || self == .down }
}

// MARK: - Window Manager

final class WindowManager {
    private let engine: WindowEngine
    private let screens: ScreenManager
    private let settingsStore: SettingsStore

    private var horizontalLayout: AxisLayout
    private var verticalLayout: AxisLayout
    private var markerStyle: StackMarkerStyle
    private var firstSnap: FirstSnap
    private let markers: StackMarkerController
    private let observer = WindowObserver()

    // Per-window state
    private var winState: [CGWindowID: WindowState] = [:]

    /// The windows on one slot of one display (a "zone"); a stack once there is more than one.
    private struct Stack {
        let screenID: String
        /// The slot, whatever the display (`WindowState.slotKey`).
        let slotKey: String
        /// In their stable order — the order the marker shows and Tab steps through; switching
        /// never reorders it.
        var members: [CGWindowID] = []
        /// The visible member. All members share one frame, so it is whichever is on top.
        var front: CGWindowID?
        /// When the window list will have caught up with a front Islands just focused: the window
        /// server reorders ~100–150ms after an activation, and until then `refreshStackFronts`
        /// would read the old front back off it and undo the switch on the marker.
        var frontSettlesAt = Date.distantPast
        /// The slot (band included) and its display's visible frame as last laid out. The marker
        /// is drawn from this, so it stays with the windows even if the display's geometry moves on.
        var slot: CGRect?
        var screenFrame: CGRect?

        var isStack: Bool { members.count > 1 }
    }

    private var stacks: [String: Stack] = [:]

    /// When Islands last put each window somewhere, and whether the app was seen to comply.
    private struct PlacementRecord {
        let at: Date
        var confirmed: Bool
        /// Where the window was before. One still there never got the request; one anywhere else
        /// has been moved since, and isn't to be sent back.
        var before: CGRect?
        var attempts = 1
        var isRetrying = false
    }
    private var placements: [CGWindowID: PlacementRecord] = [:]

    /// How long after Islands places a window its frame is taken on trust. Apps can land a frame
    /// late, in steps, and reading one mid-change would make the window look moved away.
    private static let placementGrace: TimeInterval = 0.8

    /// How long the window list mixes both desktops after a switch.
    private static let desktopSwitchSettles: TimeInterval = 0.3

    /// Members seen out of place, and when. Without a mouse in it, one look isn't enough to let a
    /// window go: it may be on its way into full screen, or its app may still be resizing it.
    private var suspectSince: [CGWindowID: Date] = [:]
    private static let suspectConfirmation: TimeInterval = 0.4
    private static let lockNoticeDelay: TimeInterval = 0.3

    /// Members that moved while a mouse button was down.
    private var draggedByUser: Set<CGWindowID> = []

    /// Members in native full screen: on a Space of their own for now, still in their stack.
    private var fullScreenMembers: Set<CGWindowID> = []

    /// Members on their way back from it: they land on their old frame when the animation ends.
    private var returningSince: [CGWindowID: Date] = [:]
    private static let fullScreenExitLimit: TimeInterval = 2.5

    /// Members whose AX element died while the window server still lists the window, and since when.
    private var deadSince: [CGWindowID: Date] = [:]

    /// Tracked windows the last cleanup sweep didn't find.
    private var missingAtLastSweep: Set<CGWindowID> = []

    /// Members whose display went away, and the zone they had there, so they can go back when it returns.
    private var displacedFrom: [CGWindowID: (screenID: String, slotKey: String, zoneKey: String)] = [:]

    /// Apps hidden with ⌘H. Their windows stay in their stacks.
    private var hiddenApps: Set<pid_t> = []

    private var titles: [CGWindowID: String] = [:]

    /// Windows known to be on the current desktop, since the last switch to it: snapped here or
    /// seen on screen. Lets a snap onto an occupied slot skip the window list (see `zoneKey`).
    private var onThisDesktop: Set<CGWindowID> = []
    private var desktopChangedAt = Date.distantPast

    /// Zones started while a desktop switch was settling (see `mergeSplitStacks`).
    private var zonesFromSwitch: Set<String> = []

    /// The window Islands is bringing forward, until it is there (see `actionTarget`), and the
    /// windows focus may still be seen on meanwhile. Focus anywhere else is the user's doing.
    private var pendingTarget: (id: CGWindowID, until: Date, leaving: Set<CGWindowID>)?

    /// When each stack's scheduled checks are due (see `scheduleCheck`).
    private var pendingChecks: [String: [Date]] = [:]

    /// Stacks waiting for their part of a move that the pressed window didn't have to wait for.
    private var pendingLayouts: Set<String> = []
    private var watchScheduled = false

    // Pausing. Around a screen lock, sleep, or display change, what Accessibility and the window
    // server report about windows says nothing about what the user did with them.
    private var sessionInactive = false
    private var settlesAt = Date.distantPast
    private var resumeWork: DispatchWorkItem?

    private var timers: [Timer] = []
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    init(engine: WindowEngine, screens: ScreenManager, settingsStore: SettingsStore) {
        self.engine = engine
        self.screens = screens
        self.settingsStore = settingsStore

        let settings = settingsStore.snapshot
        horizontalLayout = AxisLayout.make(for: settings.snapProfile)
        verticalLayout = AxisLayout.make(for: settings.snapProfile)
        markerStyle = settings.stackMarker
        firstSnap = settings.firstSnap
        markers = StackMarkerController(style: settings.stackMarker)

        markers.onSelect = { [weak self] zoneKey, windowID in
            self?.selectStackMember(windowID, in: zoneKey)
        }
        markers.onReorder = { [weak self] zoneKey, order in
            self?.reorderStack(zoneKey, to: order)
        }
        observer.onEvent = { [weak self] event in
            // Read the mouse now: a drag can be over by the time the event is handled.
            let dragging = Self.isMouseDragging()
            // Out of the AX callback first: handling it re-enters AX.
            DispatchQueue.main.async { self?.handle(event, dragging: dragging) }
        }

        // Backstop for what the AX notifications miss (an app that doesn't post them), and what
        // keeps titles current. The cleanup sweep never sees a closed Finder window go — Finder
        // keeps it listed — but this does.
        timers = [
            Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in self?.cleanupStaleWindows() },
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.refreshStackMarkers() },
        ]
        timers.forEach { $0.tolerance = $0.timeInterval / 10 }

        observeSystem()
    }

    /// Whether the user is dragging something, or was a moment ago: apps may report a move only
    /// once it is over. A click alone doesn't count — one can make an app resize its own window.
    private static func isMouseDragging() -> Bool {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDragged) < 0.5
    }

    deinit {
        timers.forEach { $0.invalidate() }
        observers.forEach { $0.center.removeObserver($0.token) }
    }

    private func observeSystem() {
        func on(_ center: NotificationCenter, _ name: Notification.Name, object: Any? = nil, _ body: @escaping (WindowManager, Notification) -> Void) {
            observers.append((center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] note in
                if let self { body(self, note) }
            }))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        on(.default, .settingsDidChange, object: settingsStore) { manager, _ in manager.applyLatestSettings() }

        // A stack's front can change without Islands — ⌘-Tab, a Dock click. The window list
        // shows the activation ~100–150ms after this notification, so read it a little later.
        on(workspace, NSWorkspace.didActivateApplicationNotification) { manager, note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let pid = app?.processIdentifier { manager.dropPendingFronts(exceptFor: pid) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak manager] in manager?.refreshStackFronts() }
        }
        for name in [NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            on(workspace, name) { manager, _ in
                manager.readHiddenApps()
                for key in manager.stacks.keys { manager.updateMarker(zoneKey: key) }
            }
        }
        on(workspace, NSWorkspace.activeSpaceDidChangeNotification) { manager, _ in
            manager.onThisDesktop.removeAll()
            manager.pendingTarget = nil
            let changedAt = Date()
            manager.desktopChangedAt = changedAt
            // Mid-switch, the window list mixes both Spaces.
            DispatchQueue.main.asyncAfter(deadline: .now() + WindowManager.desktopSwitchSettles) { [weak manager] in
                // Another switch since: that one's own look is the one to go by.
                guard let manager, manager.desktopChangedAt == changedAt else { return }
                if !manager.winState.isEmpty {
                    let onScreen = Set(manager.engine.onScreenWindowOrder())
                    manager.noteThisDesktop(onScreen)
                    manager.mergeSplitStacks(onScreen: onScreen)
                }
                manager.refreshStackMarkers()
            }
        }

        for (center, name) in [
            (distributed as NotificationCenter, Notification.Name("com.apple.screenIsLocked")),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (workspace, NSWorkspace.willSleepNotification),
        ] {
            on(center, name) { manager, _ in manager.pause() }
        }
        for (center, name) in [
            (distributed as NotificationCenter, Notification.Name("com.apple.screenIsUnlocked")),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification),
            (workspace, NSWorkspace.didWakeNotification),
        ] {
            on(center, name) { manager, _ in manager.settle(for: 1.0) }
        }
        // Posted for the Dock and menu bar too. macOS moves windows about for a moment after a
        // display comes or goes, so look once it is done.
        on(.default, NSApplication.didChangeScreenParametersNotification) { manager, _ in
            manager.screens.refresh()
            manager.settle(for: 1.5)
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification] {
            on(workspace, name) { manager, _ in manager.settle(for: 1.5) }
        }

        readHiddenApps()
    }

    // MARK: - Pausing

    /// Whether to leave every stack alone for now. The lock is also read directly: the poll can
    /// run before the notification arrives.
    private func isPaused() -> Bool {
        if sessionInactive || settlesAt > Date() { return true }
        guard engine.isSessionLocked() else { return false }
        pause()
        return true
    }

    /// Leave every stack alone until the session is back. `resume` keeps looking for that itself,
    /// in case no notification says so.
    private func pause() {
        sessionInactive = true
        settle(for: 2.0)
    }

    /// Leave stacks alone for `delay` more seconds, then put them back in order.
    private func settle(for delay: TimeInterval) {
        settlesAt = max(settlesAt, Date().addingTimeInterval(delay))
        resumeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.resume() }
        resumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + settlesAt.timeIntervalSinceNow + 0.05, execute: work)
    }

    private func resume() {
        guard !engine.isSessionLocked() else { return pause() }
        sessionInactive = false
        settlesAt = .distantPast
        suspectSince.removeAll()
        deadSince.removeAll()
        guard stacks.values.contains(where: \.isStack) || !pendingLayouts.isEmpty || !displacedFrom.isEmpty else { return }
        Log.stacks.info("resuming with \(self.stacks.values.filter(\.isStack).count) stacks")

        returnToReconnectedDisplays()
        for key in Array(stacks.keys) where stacks[key]?.isStack == true {
            guard let key = moveOffMissingDisplay(key) else { continue }
            restorePlaces(zoneKey: key)
            layoutStack(zoneKey: key)
        }
        // Zones that lost or gained windows meanwhile, down to a single one: that one still wears
        // the band, under a marker for windows that are gone.
        for key in pendingLayouts { layoutStack(zoneKey: key) }
        refreshStackFronts()
        watchStackMembers()
    }

    /// After a pause, members that aren't where Islands put them are taken to have been moved by
    /// macOS — unless they were seen being dragged — and marked to be placed again.
    private func restorePlaces(zoneKey: String) {
        for id in stacks[zoneKey]?.members ?? [] where !draggedByUser.contains(id) {
            guard let state = winState[id], let requested = state.requestedFrame, let window = engine.windowElement(for: id) else { continue }
            let snapshot = engine.snapshot(window)
            if snapshot.presence == .unresponsive, !fullScreenMembers.contains(id) {
                // Can't tell yet. Later it would look like the user had moved it.
                winState[id]?.requestedFrame = nil
            }
            guard let frame = snapshot.frame else { continue }
            if StackMembership.placement(actual: frame, requested: requested, settled: state.settledFrame, userDragged: false) == .displaced,
               !engine.isFullScreen(window) {
                winState[id]?.requestedFrame = nil
            }
        }
    }

    /// A stack whose display is gone moves, in the same slot, to the display macOS put its front
    /// on. Returns its key there, or nil if nowhere can be told yet.
    private func moveOffMissingDisplay(_ zoneKey: String) -> String? {
        guard let stack = stacks[zoneKey] else { return nil }
        guard screens.screen(withID: stack.screenID) == nil else { return zoneKey }
        let frame = ([stack.front].compactMap { $0 } + stack.members).lazy
            .compactMap { self.engine.windowElement(for: $0) }
            .compactMap { self.engine.snapshot($0).frame }.first
        guard let frame else { return nil }
        let screenID = screens.screenID(for: frame)
        guard screens.screen(withID: screenID) != nil else { return nil }
        Log.stacks.info("display gone, moving a stack of \(stack.members.count)")
        for id in stack.members {
            displacedFrom[id] = displacedFrom[id] ?? (stack.screenID, stack.slotKey, zoneKey)
        }
        let newKey = destinationKey(screenID: screenID, slotKey: stack.slotKey, for: stack.members)
        rehome(stack.members, from: zoneKey, to: newKey, screenID: screenID, slotKey: stack.slotKey, front: stack.front)
        return newKey
    }

    private func returnToReconnectedDisplays() {
        let returning = displacedFrom.filter { screens.screen(withID: $0.value.screenID) != nil }
        for id in returning.keys { displacedFrom[id] = nil }
        // A window left alone since then stays where macOS put it.
        for (zoneKey, stack) in stacks where stack.isStack {
            for (homeKey, ids) in Dictionary(grouping: stack.members.filter { returning[$0] != nil }, by: { returning[$0]!.zoneKey }) {
                let home = returning[ids[0]]!
                let key = stacks[homeKey] == nil ? homeKey : destinationKey(screenID: home.screenID, slotKey: home.slotKey, for: ids)
                rehome(ids, from: zoneKey, to: key, screenID: home.screenID, slotKey: home.slotKey, front: stack.front)
            }
        }
    }

    /// The zone windows moved as a group go to: the one on that slot if both are on the desktop
    /// now showing, else one of their own.
    private func destinationKey(screenID: String, slotKey: String, for ids: [CGWindowID]) -> String {
        let onSlot = stacks.filter { $0.value.screenID == screenID && $0.value.slotKey == slotKey }
        if !onSlot.isEmpty {
            let onScreen = Set(engine.onScreenWindowOrder())
            if ids.contains(where: onScreen.contains),
               let here = onSlot.first(where: { $0.value.members.contains(where: onScreen.contains) }) { return here.key }
        }
        return freeKey(screenID: screenID, slotKey: slotKey)
    }

    private func rehome(_ ids: [CGWindowID], from oldKey: String, to newKey: String, screenID: String, slotKey: String, front: CGWindowID?) {
        // A lone window isn't watched, so the one on record there may have left long ago.
        dropLeavers(zoneKey: newKey, confirming: stacks[newKey]?.isStack == true)
        pendingLayouts.formUnion([oldKey, newKey])
        for id in ids {
            removeFromZone(windowID: id, zoneKey: oldKey)
            addToZone(windowID: id, zoneKey: newKey, screenID: screenID, slotKey: slotKey)
            winState[id]?.requestedFrame = nil
        }
        if let front, ids.contains(front) { stacks[newKey]?.front = front }
    }

    // MARK: - State Management

    private func makeInitialState() -> WindowState {
        WindowState(hIdx: horizontalLayout.fullEdgeIndex, vIdx: verticalLayout.fullEdgeIndex)
    }

    /// Whether a window sits on `state`'s slot — or on what a stack leaves of it: a window whose
    /// stack is gone may still wear the band, and is no less on its slot for it.
    private func isOnSlot(_ actualFrame: CGRect, _ state: WindowState, screenFrame: CGRect) -> Bool {
        [0, markerStyle.bandHeight].contains {
            LayoutGeometry.framesApproximatelyEqual(actualFrame, frame(for: state, screenFrame: screenFrame, topInset: $0))
        }
    }

    /// A non-zoned window resting exactly on a slot where a stack lives
    /// should rejoin the stack — the same first press that snaps a near-miss window
    /// into it — rather than step away from it.
    private func shouldRejoinStack(_ state: WindowState, windowID: CGWindowID, actualFrame: CGRect) -> Bool {
        guard state.currentZone == nil else { return false }
        return zoneHere(slotKey: slotKey(for: state), screenID: screens.screenID(for: actualFrame), besides: windowID) != nil
    }

    /// The state a window action starts from. A window whose tracked state matches its
    /// actual frame is on-grid and cycles normally. A window that is untracked — or was
    /// moved/resized by hand since it was last snapped — instead gets a state inferred
    /// from its geometry, and `onGrid: false` tells the caller the first press should
    /// snap to that nearest slot rather than step beyond it. `onGrid: true` with an
    /// inferred state means the user parked the window exactly on a slot, so a step
    /// from there is never a visible no-op — unless a stack lives on that slot, in
    /// which case the first press rejoins it (`shouldRejoinStack`). An off-grid window
    /// under an arrow whose nearest-slot snap would go against the arrow is sent the way
    /// the arrow points instead (`LayoutGeometry.arrowEntry`); `onGrid: true` then means
    /// the press steps from that slot, as if the window were on it. Across `axis`, the one the
    /// command works on, an off-grid window takes what the First snap setting says.
    private func resolveState(
        for windowID: CGWindowID, actualFrame: CGRect?, axis: ActionAxis?, arrow: ArrowDirection?
    ) -> (state: WindowState, onGrid: Bool) {
        let tracked = winState[windowID]

        // Still in a zone: the prologue found it in place just now.
        if let tracked, tracked.currentZone != nil { return (tracked, true) }

        guard let actualFrame, let screenFrame = screens.screenFrame(for: actualFrame) else {
            return (tracked ?? makeInitialState(), true)
        }

        if let tracked, isOnSlot(actualFrame, tracked, screenFrame: screenFrame) {
            return (tracked, !shouldRejoinStack(tracked, windowID: windowID, actualFrame: actualFrame))
        }

        func inferred(hCentered: Bool, vCentered: Bool) -> WindowState {
            LayoutGeometry.nearestState(
                for: actualFrame, horizontal: horizontalLayout, vertical: verticalLayout, screenFrame: screenFrame,
                hIncludeCentered: hCentered, vIncludeCentered: vCentered
            )
        }
        let nearest = inferred(hCentered: true, vCentered: true)
        if isOnSlot(actualFrame, nearest, screenFrame: screenFrame) {
            return (nearest, !shouldRejoinStack(nearest, windowID: windowID, actualFrame: actualFrame))
        }

        // Off-grid: pick the snap target. Arrows keep their own axis on edge slots
        // (see `ActionAxis`).
        func acrossAxis(_ state: WindowState) -> WindowState {
            guard firstSnap == .fullEdge, let axis else { return state }
            return axis == .horizontal ? state.spanningHeight(verticalLayout) : state.spanningWidth(horizontalLayout)
        }
        guard let arrow else { return (acrossAxis(nearest), false) }
        let isHorizontal = arrow.axis == .horizontal
        var target = inferred(hCentered: !isHorizontal, vCentered: isHorizontal)
        let origin = isHorizontal ? screenFrame.minX : screenFrame.minY
        let extent = isHorizontal ? screenFrame.width : screenFrame.height
        let entry = LayoutGeometry.arrowEntry(
            actualMin: ((isHorizontal ? actualFrame.minX : actualFrame.minY) - origin) / extent,
            actualMax: ((isHorizontal ? actualFrame.maxX : actualFrame.maxY) - origin) / extent,
            in: isHorizontal ? horizontalLayout : verticalLayout,
            forward: arrow.isForward,
            hasDisplayBeyond: display(arrow, of: actualFrame) != nil,
            tolerance: LayoutGeometry.snapTolerance / extent
        )
        if isHorizontal { target.hIdx = entry.index } else { target.vIdx = entry.index }
        return (acrossAxis(target), entry.steps)
    }

    private func applyLatestSettings() {
        let settings = settingsStore.snapshot
        firstSnap = settings.firstSnap
        let newLayout = AxisLayout.make(for: settings.snapProfile)
        let layoutChanged = newLayout.edgePositions.count != horizontalLayout.edgePositions.count
        let styleChanged = settings.stackMarker != markerStyle
        guard layoutChanged || styleChanged else { return }

        // Let go of members the user has moved while the records still say where they were put.
        for key in Array(stacks.keys) { dropLeavers(zoneKey: key) }

        if layoutChanged {
            let old = stacks
            let oldFrames = old.mapValues { stack in
                stack.members.first.flatMap { winState[$0] }.map { frame(for: $0, screenFrame: CGRect(x: 0, y: 0, width: 1, height: 1)) }
            }
            horizontalLayout = newLayout
            verticalLayout = newLayout
            // Stacks move to the new profile's nearest slot; lone windows just start afresh.
            markers.removeAll()
            stacks.removeAll()
            for id in winState.keys where old[winState[id]?.currentZone ?? ""]?.isStack != true {
                winState[id] = nil
                forgetMembership(of: id)
            }
            pendingLayouts.removeAll()
            displacedFrom.removeAll()
            for (key, stack) in old where stack.isStack {
                guard let unit = oldFrames[key] ?? nil else { continue }
                let state = LayoutGeometry.nearestState(
                    for: unit, horizontal: newLayout, vertical: newLayout, screenFrame: CGRect(x: 0, y: 0, width: 1, height: 1)
                )
                let slot = slotKey(for: state)
                let newKey = destinationKey(screenID: stack.screenID, slotKey: slot, for: stack.members)
                for id in stack.members {
                    winState[id] = state
                    addToZone(windowID: id, zoneKey: newKey, screenID: stack.screenID, slotKey: slot)
                }
                stacks[newKey]?.front = stack.front
            }
        }

        // The marker controller drops the old markers on a style change.
        markerStyle = settings.stackMarker
        markers.style = settings.stackMarker
        for key in Array(stacks.keys) { layoutStack(zoneKey: key) }
        watchStackMembers()
    }

    // MARK: - Zone Tracking

    private func slotKey(for state: WindowState) -> String {
        state.slotKey(horizontal: horizontalLayout, vertical: verticalLayout)
    }

    /// The zone a window snapped to `slotKey` joins. A stack on another desktop can hold the same
    /// slot: it isn't here to be joined, and joining it would leave this window under a band whose
    /// marker is somewhere else. Costs a window-list copy only on an occupied slot whose windows
    /// haven't been seen since the last desktop switch.
    private func zoneKey(slotKey: String, screenID: String, joining windowID: CGWindowID) -> String {
        if let key = zoneHere(slotKey: slotKey, screenID: screenID, besides: windowID) { return key }
        // Staying on its slot: in its own zone it stays, even when who else is here can't be told yet.
        if let current = winState[windowID]?.currentZone, let stack = stacks[current],
           stack.screenID == screenID, stack.slotKey == slotKey,
           stack.members == [windowID] || isSwitchingDesktops {
            return current
        }
        return freeKey(screenID: screenID, slotKey: slotKey)
    }

    /// The zone on this desktop that holds a slot, if any window besides `windowID` is in it.
    private func zoneHere(slotKey: String, screenID: String, besides windowID: CGWindowID) -> String? {
        let onSlot = stacks.mapValues { stack in
            stack.screenID == screenID && stack.slotKey == slotKey ? stack.members.filter { $0 != windowID } : []
        }.filter { !$0.value.isEmpty }
        guard !onSlot.isEmpty else { return nil }

        func seenHere() -> String? { onSlot.first { $0.value.contains(where: onThisDesktop.contains) }?.key }
        if let key = seenHere() { return key }
        if !isSwitchingDesktops {
            noteThisDesktop(Set(engine.onScreenWindowOrder()))
            if let key = seenHere() { return key }
        }
        // None on screen. If that is because they are all hidden or in full screen, they still
        // hold the slot; if any is simply elsewhere, so is the stack.
        return onSlot.first { $0.value.allSatisfy(isAwayTemporarily) }?.key
    }

    private var isSwitchingDesktops: Bool {
        Date().timeIntervalSince(desktopChangedAt) < Self.desktopSwitchSettles - 0.01
    }

    private func noteThisDesktop(_ onScreen: Set<CGWindowID>) {
        guard !isSwitchingDesktops else { return }
        onThisDesktop.formUnion(onScreen.filter { winState[$0] != nil })
    }

    /// Snaps made while a desktop switch was still settling can't tell whether the stack on their
    /// slot is on this desktop, and start one of their own. Put those together again.
    ///
    /// Only those: other zones sharing a slot are windows from different desktops, and nobody
    /// asked for them to be stacked.
    private func mergeSplitStacks(onScreen: Set<CGWindowID>) {
        defer { zonesFromSwitch.removeAll() }
        for key in zonesFromSwitch {
            dropLeavers(zoneKey: key)
            guard let stack = stacks[key], stack.members.contains(where: onScreen.contains),
                  let other = stacks.first(where: {
                      $0.key != key && $0.value.screenID == stack.screenID && $0.value.slotKey == stack.slotKey
                          && $0.value.members.contains(where: onScreen.contains)
                  })?.key else { continue }
            rehome(stack.members, from: key, to: other, screenID: stack.screenID, slotKey: stack.slotKey, front: stack.front)
            layoutStack(zoneKey: other)
        }
    }

    private func freeKey(screenID: String, slotKey: String) -> String {
        let base = "\(screenID)_\(slotKey)"
        var key = base, n = 2
        while stacks[key] != nil {
            key = "\(base)#\(n)"
            n += 1
        }
        return key
    }

    /// Off screen, but on this desktop for the purposes of its stack: its app is hidden, or it is
    /// in full screen.
    private func isAwayTemporarily(_ windowID: CGWindowID) -> Bool {
        if fullScreenMembers.contains(windowID) { return true }
        guard !hiddenApps.isEmpty, let window = engine.windowElement(for: windowID), let pid = engine.getOwnerPID(window) else { return false }
        return hiddenApps.contains(pid)
    }

    private func readHiddenApps() {
        hiddenApps = Set(NSWorkspace.shared.runningApplications.filter(\.isHidden).map(\.processIdentifier))
    }

    private func removeFromZone(windowID: CGWindowID, zoneKey: String?) {
        guard let zoneKey, stacks[zoneKey] != nil else { return }
        stacks[zoneKey]?.members.removeAll { $0 == windowID }
        if stacks[zoneKey]?.front == windowID { stacks[zoneKey]?.front = nil }
        if winState[windowID]?.currentZone == zoneKey { winState[windowID]?.currentZone = nil }
        if stacks[zoneKey]?.members.isEmpty == true {
            stacks[zoneKey] = nil
            markers.remove(zoneKey: zoneKey)
        }
    }

    /// Put a window in a stack as its front. A newcomer goes to the end of the order, like a
    /// new tab; a window snapped back onto its own stack keeps its place.
    private func addToZone(windowID: CGWindowID, zoneKey: String, screenID: String, slotKey: String) {
        var stack = stacks[zoneKey] ?? Stack(screenID: screenID, slotKey: slotKey)
        if !stack.members.contains(windowID) { stack.members.append(windowID) }
        stack.front = windowID
        stacks[zoneKey] = stack
        winState[windowID]?.currentZone = zoneKey
    }

    private enum Departure: String {
        case closed, minimized, moved, mergedTab
    }

    /// Take a window out of its stack. Also clears the record of where it was put: a fresh snap
    /// re-establishes it, and keeping it would let a stale "where we left it" frame
    /// masquerade as user intent after the stack rearranges.
    private func evict(_ windowID: CGWindowID, zoneKey: String, _ reason: Departure) {
        Log.stacks.notice("window \(windowID) left \(zoneKey, privacy: .public): \(reason.rawValue, privacy: .public)")
        removeFromZone(windowID: windowID, zoneKey: zoneKey)
        winState[windowID]?.requestedFrame = nil
        winState[windowID]?.settledFrame = nil
        if pendingTarget?.id == windowID { pendingTarget = nil }
        forgetMembership(of: windowID)
    }

    private func forgetMembership(of windowID: CGWindowID) {
        placements[windowID] = nil
        suspectSince[windowID] = nil
        deadSince[windowID] = nil
        returningSince[windowID] = nil
        draggedByUser.remove(windowID)
        fullScreenMembers.remove(windowID)
        displacedFrom[windowID] = nil
        onThisDesktop.remove(windowID)
    }

    // MARK: - Membership

    /// Where a member stands. Being in the stack is one thing; being fit to move or focus is another.
    private enum Standing {
        /// Seen where it belongs.
        case present
        /// Just placed, and not there yet.
        case settling
        /// Its app doesn't answer. Nothing is known against it, but don't ask more of it.
        case unanswered
        /// In full screen, or its element is dead and the window may not be. Not to be touched.
        case away
        /// Looks like it left; look again shortly before believing it.
        case suspect
        case left(Departure)

        var isFocusable: Bool {
            switch self {
            case .present, .settling, .unanswered: return true
            case .away, .suspect, .left: return false
            }
        }
    }

    /// Whether a window is still where Islands put it. Anything short of evidence that it left —
    /// an app that doesn't answer, a dead element during a lock — counts as staying.
    ///
    /// `confirming`: look twice before believing a window moved away. Background checks do; a
    /// hotkey can't wait. `trustingRecent`: skip the read for a window placed just now. Not for
    /// deciding what to focus — focusing a window minimized since would bring it back.
    private func standing(
        of windowID: CGWindowID, in zoneKey: String, snapshot known: WindowEngine.WindowSnapshot? = nil,
        confirming: Bool, trustingRecent: Bool = true
    ) -> Standing {
        guard let state = winState[windowID], let window = engine.windowElement(for: windowID) else { return .away }
        guard !sessionInactive, settlesAt <= Date() else { return .present }
        let dragged = draggedByUser.contains(windowID)
        let placed = placements[windowID]
        let isRecent = placed.map { Date().timeIntervalSince($0.at) < Self.placementGrace } ?? false
        if known == nil, trustingRecent, !dragged, isRecent, placed?.confirmed == true, suspectSince[windowID] == nil {
            return .present
        }

        let snapshot = known ?? engine.snapshot(window)
        if let title = snapshot.title { titles[windowID] = title }
        switch snapshot.presence {
        case .unresponsive: return .unanswered
        case .minimized: return .left(.minimized)
        case .gone: return standingOfDeadElement(windowID, element: window, in: zoneKey)
        case .visible: deadSince[windowID] = nil
        }
        guard let actual = snapshot.frame else { return .unanswered }
        guard let requested = state.requestedFrame else {
            // Waiting to be placed, wherever it is now — unless the user has taken it since.
            if dragged { return .left(.moved) }
            if fullScreenMembers.contains(windowID), engine.isFullScreen(window) { return .away }
            fullScreenMembers.remove(windowID)
            suspectSince[windowID] = nil
            pendingLayouts.insert(zoneKey)
            return .present
        }

        let isStack = stacks[zoneKey]?.isStack == true
        switch StackMembership.placement(actual: actual, requested: requested, settled: state.settledFrame, userDragged: dragged) {
        case .inPlace:
            placements[windowID]?.confirmed = true
            draggedByUser.remove(windowID)
            settleBack(windowID, in: zoneKey)
            return .present
        // Not for a frame the app never took: same corner, old size, would pass for a resize.
        case .resizedInPlace where isStack && placed?.confirmed != false:
            // Mid-drag this could be the user pulling an edge; the app reports it when they let go.
            if Self.isMouseDragging() { return .settling }
            winState[windowID]?.settledFrame = actual
            settleBack(windowID, in: zoneKey)
            return .present
        case .resizedInPlace, .displaced:
            break
        }

        if dragged { return .left(.moved) }
        if isRecent { return .settling }
        if engine.isFullScreen(window) {
            if fullScreenMembers.insert(windowID).inserted { Log.stacks.info("window \(windowID) went full screen") }
            suspectSince[windowID] = nil
            returningSince[windowID] = nil
            placements[windowID] = nil
            return .away
        }
        if fullScreenMembers.remove(windowID) != nil { returningSince[windowID] = Date() }
        if let since = returningSince[windowID] {
            if Date().timeIntervalSince(since) < Self.fullScreenExitLimit { return .suspect }
            returningSince[windowID] = nil
            winState[windowID]?.requestedFrame = nil
            pendingLayouts.insert(zoneKey)
            return .present
        }
        if let placed, !placed.confirmed {
            placements[windowID]?.confirmed = true
            if let before = placed.before, LayoutGeometry.framesApproximatelyEqual(actual, before) {
                if placed.attempts < 2 {
                    // The app never took the frame Islands asked for. Ask once more.
                    placements[windowID]?.isRetrying = true
                    winState[windowID]?.requestedFrame = nil
                    pendingLayouts.insert(zoneKey)
                    return .present
                }
                if screens.screenID(for: actual) == stacks[zoneKey]?.screenID {
                    // It won't. That is where this app settles, then.
                    winState[windowID]?.settledFrame = actual
                    return .present
                }
            }
        }
        guard confirming else { return .left(.moved) }
        guard let since = suspectSince[windowID] else {
            suspectSince[windowID] = Date()
            return .suspect
        }
        return Date().timeIntervalSince(since) >= Self.suspectConfirmation ? .left(.moved) : .suspect
    }

    /// A member is where it belongs. If it was away or in doubt, layouts skipped it, so the stack
    /// may have moved on without it.
    private func settleBack(_ windowID: CGWindowID, in zoneKey: String) {
        let wasFullScreen = fullScreenMembers.remove(windowID) != nil
        let wasReturning = returningSince.removeValue(forKey: windowID) != nil
        if wasFullScreen || wasReturning { Log.stacks.info("window \(windowID) is back from full screen") }
        if suspectSince.removeValue(forKey: windowID) != nil || wasFullScreen || wasReturning { pendingLayouts.insert(zoneKey) }
    }

    private func standingOfDeadElement(_ windowID: CGWindowID, element: AXUIElement, in zoneKey: String) -> Standing {
        if isPaused() { return .away }
        switch engine.reresolve(windowID, was: element) {
        case .replaced:
            scheduleWatch()
            return .settling
        case .unknown:
            return .away
        case .missing:
            break
        }
        // Its app doesn't list it. On another desktop that is normal for a live window.
        guard let live = engine.liveWindowIDs() else { return .away }
        guard live.contains(windowID) else { return .left(.closed) }
        // Still in the window server's list. A closed window can linger there (Finder keeps
        // them) — but when the screen locks, every element dies ~0.1s before the session says it
        // is locked. Look again once it would.
        guard let since = deadSince[windowID] else {
            deadSince[windowID] = Date()
            scheduleCheck(zoneKey: zoneKey, after: Self.lockNoticeDelay + 0.05)
            return .away
        }
        guard Date().timeIntervalSince(since) >= Self.lockNoticeDelay else { return .away }
        let onScreen = Set(engine.onScreenWindowOrder())
        let stackIsHere = stacks[zoneKey]?.members.contains { $0 != windowID && onScreen.contains($0) } ?? false
        return stackIsHere || stacks[zoneKey]?.isStack != true ? .left(.closed) : .away
    }

    /// Let go of the members of a stack that have left it. No windows are placed for the ones that
    /// remain: callers lay the stack out once afterwards. Returns whether anyone left.
    @discardableResult
    private func dropLeavers(zoneKey: String, excluding excludedID: CGWindowID? = nil, confirming: Bool = false) -> Bool {
        guard let members = stacks[zoneKey]?.members else { return false }
        var leavers: [(CGWindowID, Departure)] = []
        var needsAnotherLook = false
        for id in members where id != excludedID {
            switch standing(of: id, in: zoneKey, confirming: confirming) {
            case .present, .away: break
            case .unanswered:
                // A stack is looked at every second anyway; a lone window still waiting for its
                // frame has only this.
                if members.count == 1, winState[id]?.requestedFrame == nil || placements[id]?.confirmed == false {
                    scheduleCheck(zoneKey: zoneKey, after: 2.2)
                }
            case .left(let reason): leavers.append((id, reason))
            case .suspect, .settling: needsAnotherLook = true
            }
        }

        // A tab closing takes its window ID with it, but the window is still there.
        leavers.removeAll { id, reason in reason == .closed && adoptVisibleTab(for: id, in: zoneKey, closed: true) }

        for (id, reason) in leavers { evict(id, zoneKey: zoneKey, reason) }
        if needsAnotherLook { scheduleCheck(zoneKey: zoneKey, after: 0.5) }
        return !leavers.isEmpty
    }

    /// Look at a stack again in `delay` seconds. Requests for about the same time share one look; a
    /// later one isn't covered by an earlier look, which can come before what it waits for.
    private func scheduleCheck(zoneKey: String, after delay: TimeInterval) {
        let due = Date().addingTimeInterval(delay)
        let isCovered = pendingChecks[zoneKey]?.contains { $0 > due.addingTimeInterval(-0.3) && $0 < due.addingTimeInterval(0.1) }
        guard isCovered != true else { return }
        pendingChecks[zoneKey, default: []].append(due)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.pendingChecks[zoneKey]?.removeAll { $0 == due }
            if self.pendingChecks[zoneKey]?.isEmpty == true { self.pendingChecks[zoneKey] = nil }
            guard self.stacks[zoneKey] != nil, !self.isPaused() else { return }
            self.maintain(zoneKey: zoneKey)
        }
    }

    /// Bring a stack up to date with what happened to its members outside Islands.
    private func maintain(zoneKey: String) {
        if let screenID = stacks[zoneKey]?.screenID, screens.screen(withID: screenID) == nil {
            // Its display went away and it couldn't be moved off yet.
            guard let key = moveOffMissingDisplay(zoneKey) else { return }
            restorePlaces(zoneKey: key)
            return layoutStack(zoneKey: key)
        }
        let dropped = dropLeavers(zoneKey: zoneKey, confirming: true)
        if dropped || pendingLayouts.remove(zoneKey) != nil {
            layoutStack(zoneKey: zoneKey)
        } else {
            updateMarker(zoneKey: zoneKey)
        }
    }

    // MARK: - Native Tabs

    // Each native tab is a window of its own, with its own ID; the ones behind are ordered out,
    // and their app stops listing them. A tabbed window counts as one member of its stack: the
    // tab that is showing.

    /// Follow the visible tab in every stack that holds a window of `pid`.
    private func adoptVisibleTabs(of pid: pid_t) {
        let candidates = stacks.flatMap { key, stack in stack.members.map { (id: $0, zoneKey: key) } }
            .filter { engine.windowElement(for: $0.id).flatMap(engine.getOwnerPID) == pid }
        guard !candidates.isEmpty, let listed = engine.windows(of: pid) else { return }
        let ids = Set(listed.compactMap(engine.getWindowID))
        let unlisted = candidates.filter { !ids.contains($0.id) }
        guard !unlisted.isEmpty else { return }
        let onScreen = Set(engine.onScreenWindowOrder())
        for (id, zoneKey) in unlisted {
            let siblingIsHere = stacks[zoneKey]?.members.contains { $0 != id && onScreen.contains($0) } ?? false
            adoptVisibleTab(for: id, in: zoneKey, closed: false, isHere: siblingIsHere, listed: listed)
        }
    }

    /// If `windowID` is a tab that went behind another (or closed), hand its place in the stack to
    /// the tab now showing. `isHere`: the rest of its stack is on this desktop.
    @discardableResult
    private func adoptVisibleTab(
        for windowID: CGWindowID, in zoneKey: String, closed: Bool, isHere: Bool = false, listed: [AXUIElement]? = nil
    ) -> Bool {
        // Apps leave windows on other desktops out of their list as well as hidden tabs, so this only
        // means something for one that was on this desktop.
        guard closed || isHere || onThisDesktop.contains(windowID),
              let state = winState[windowID], let lastFrame = state.settledFrame ?? state.requestedFrame,
              let window = engine.windowElement(for: windowID), let pid = engine.getOwnerPID(window),
              !fullScreenMembers.contains(windowID), !hiddenApps.contains(pid),
              let listed = listed ?? engine.windows(of: pid) else { return false }
        let candidates = listed.compactMap { element in engine.getWindowID(element).map { (id: $0, element: element) } }
        guard !candidates.contains(where: { $0.id == windowID }) else { return false }

        // Look at every candidate before settling on one: two tabbed windows of an app can share a
        // stack, and so a frame.
        let focused = engine.focusedWindowID(of: pid)
        var heirs: [CGWindowID] = []
        var absorbedByMember = false
        for candidate in candidates {
            let isMember = stacks[zoneKey]?.members.contains(candidate.id) == true
            guard isMember || winState[candidate.id]?.currentZone == nil else { continue }
            let snapshot = engine.snapshot(candidate.element)
            guard snapshot.presence == .visible, let frame = snapshot.frame,
                  StackMembership.isSameTabbedWindow(frame, as: lastFrame) else { continue }
            if engine.hasNativeTabs(candidate.element) {
                if isMember { absorbedByMember = true } else { heirs.append(candidate.id) }
            } else if closed, !isMember, candidate.id == focused, LayoutGeometry.framesApproximatelyEqual(frame, lastFrame) {
                // The last tab left takes the tab bar with it.
                heirs.append(candidate.id)
            }
        }
        if let heir = heirs.count == 1 ? heirs[0] : heirs.first(where: { $0 == focused }) {
            Log.stacks.info("window \(windowID) is now tab \(heir)")
            replaceMember(windowID, with: heir, in: zoneKey)
            return true
        }
        // Not told apart: leave it for the next look.
        guard heirs.isEmpty, absorbedByMember, !closed else { return false }
        // Two members were merged into one window.
        evict(windowID, zoneKey: zoneKey, .mergedTab)
        layoutStack(zoneKey: zoneKey)
        return true
    }

    private func replaceMember(_ old: CGWindowID, with new: CGWindowID, in zoneKey: String) {
        guard var state = winState[old], let index = stacks[zoneKey]?.members.firstIndex(of: old) else { return }
        // Place it again: a tab bar coming or going can change the window's height.
        state.requestedFrame = nil
        winState[new] = state
        winState[old] = nil
        stacks[zoneKey]?.members[index] = new
        if stacks[zoneKey]?.front == old { stacks[zoneKey]?.front = new }
        displacedFrom[new] = displacedFrom[old]
        onThisDesktop.insert(new)
        forgetMembership(of: old)
        titles[old] = nil
        if let element = engine.windowElement(for: new) { titles[new] = engine.snapshot(element).title }
        layoutStack(zoneKey: zoneKey)
        scheduleWatch()
    }

    // MARK: - Frame Calculation

    private func frame(for state: WindowState, screenFrame: CGRect, topInset: CGFloat = 0) -> CGRect {
        LayoutGeometry.frame(
            for: state,
            horizontal: horizontalLayout,
            vertical: verticalLayout,
            screenFrame: screenFrame,
            topInset: topInset
        )
    }

    /// `before`: where the window is now.
    private func place(
        _ windowID: CGWindowID, _ window: AXUIElement, at target: CGRect, from before: CGRect?,
        screenFrame: CGRect, changesScreen: Bool = false
    ) {
        var landed = engine.isBackingOff(from: window)
            ? nil : engine.setFrame(window, frame: target, visibleFrame: screenFrame, changesScreen: changesScreen)
        // Reading back the frame it had says nothing yet: the app may apply the new one later, or never.
        if let frame = landed, let before, LayoutGeometry.framesApproximatelyEqual(frame, before),
           !LayoutGeometry.framesApproximatelyEqual(frame, target) { landed = nil }
        // Took the size but not the move.
        if changesScreen, let frame = landed, screens.screenID(for: frame) != screens.screenID(for: target) { landed = nil }

        let previous = placements[windowID]
        winState[windowID]?.requestedFrame = target
        winState[windowID]?.settledFrame = landed
        placements[windowID] = PlacementRecord(
            at: Date(), confirmed: landed != nil, before: before,
            attempts: previous?.isRetrying == true ? (previous?.attempts ?? 0) + 1 : 1
        )
        suspectSince[windowID] = nil
        draggedByUser.remove(windowID)
        // Lone windows aren't watched, so nothing else would find out whether it got there.
        if landed == nil, let zoneKey = winState[windowID]?.currentZone {
            scheduleCheck(zoneKey: zoneKey, after: engine.isBackingOff(from: window) ? 2.2 : Self.placementGrace + 0.1)
        }
    }

    // MARK: - Stacks

    /// Lay a stack out: every member gets the same frame — the slot, minus the marker
    /// band when there is more than one — so only the front is ever seen and switching never
    /// moves a window. Members already asked for that frame are left alone. Then (re)draw the marker.
    ///
    /// A minimized window leaves its stack, by design: applying a frame, raising or focusing it
    /// would un-minimize it, and "remembering" its place would have to follow a moved stack (or
    /// resurrect a closed one), breaking the expectation that a restored window comes back where
    /// it was. Re-snap it to rejoin.
    private func layoutStack(zoneKey: String) {
        pendingLayouts.remove(zoneKey)
        guard let stack = stacks[zoneKey] else {
            markers.remove(zoneKey: zoneKey)
            return
        }
        guard let screen = screens.screen(withID: stack.screenID) else { return }
        let screenFrame = screens.visibleFrame(of: screen)
        guard let anyState = stack.members.lazy.compactMap({ self.winState[$0] }).first else { return }
        let target = frame(
            for: anyState, screenFrame: screenFrame,
            topInset: LayoutGeometry.stackInset(count: stack.members.count, bandHeight: markerStyle.bandHeight)
        )
        stacks[zoneKey]?.slot = frame(for: anyState, screenFrame: screenFrame)
        stacks[zoneKey]?.screenFrame = screenFrame

        // A member that may have been moved away is not pulled back while that is being settled.
        for id in stack.members where !fullScreenMembers.contains(id) && suspectSince[id] == nil && !draggedByUser.contains(id) {
            if let requested = winState[id]?.requestedFrame,
               LayoutGeometry.framesApproximatelyEqual(requested, target, tolerance: 0.5) { continue }
            guard let window = engine.windowElement(for: id) else { continue }
            // Placing a minimized window would bring it back out of the Dock.
            let snapshot = engine.snapshot(window)
            switch snapshot.presence {
            case .minimized:
                evict(id, zoneKey: zoneKey, .minimized)
                // One fewer can mean no band: start over with who is left.
                return layoutStack(zoneKey: zoneKey)
            case .gone:
                // Whoever checks this stack next decides whether it really closed.
                scheduleCheck(zoneKey: zoneKey, after: 0.3)
            case .unresponsive:
                // Still waiting to be placed when it answers again.
                winState[id]?.requestedFrame = nil
                scheduleCheck(zoneKey: zoneKey, after: 2.2)
            case .visible:
                // Placed before and not there any more: the user may have moved it a moment ago.
                if let actual = snapshot.frame, let requested = winState[id]?.requestedFrame,
                   placements[id]?.confirmed != false,
                   StackMembership.placement(actual: actual, requested: requested, settled: winState[id]?.settledFrame, userDragged: false) == .displaced {
                    suspectSince[id] = suspectSince[id] ?? Date()
                    scheduleCheck(zoneKey: zoneKey, after: 0.5)
                    continue
                }
                place(id, window, at: target, from: snapshot.frame, screenFrame: screenFrame)
            }
        }

        // The front left (moved away, closed): the member now showing is whichever is on top.
        if stacks[zoneKey]?.front == nil {
            let order = engine.onScreenWindowOrder()
            stacks[zoneKey]?.front = order.first(where: stack.members.contains) ?? stack.members.first
        }
        updateMarker(zoneKey: zoneKey)
        scheduleWatch()
    }

    private func flushPendingLayouts() {
        guard !pendingLayouts.isEmpty, !isPaused() else { return }
        for zoneKey in pendingLayouts {
            dropLeavers(zoneKey: zoneKey, confirming: true)
            layoutStack(zoneKey: zoneKey)
        }
        // A stack that lost its front may now sit behind other windows; its marker goes with it.
        refreshStackFronts()
    }

    /// Make `windowID` the stack's front: move the marker's highlight to it, then focus it. The
    /// highlight goes first — it is ours to draw at once, while the window comes up when its app does.
    private func bringForward(_ windowID: CGWindowID, window: AXUIElement, zoneKey: String, leaving: CGWindowID?) {
        stacks[zoneKey]?.front = windowID
        expectFocus(windowID, zoneKey: zoneKey, leaving: leaving)
        markers.setFront(zoneKey: zoneKey, frontID: windowID)
        if markerStyle == .slim {
            markers.showSwitcher(zoneKey: zoneKey)
        }
        engine.focus(window)
        // Right for a same-app switch, which lands at once; another app's window comes up with
        // its app's activation, and refreshStackFronts restacks again once that lands.
        markers.restack(zoneKey: zoneKey)
    }

    /// Islands is about to focus this window; until that lands, take it as done.
    private func expectFocus(_ windowID: CGWindowID, zoneKey: String, leaving: CGWindowID?) {
        let until = Date().addingTimeInterval(0.6)
        stacks[zoneKey]?.frontSettlesAt = until
        // In a run of quick switches, the ones before may still land on the way.
        var passing: Set<CGWindowID> = []
        if let pending = pendingTarget, pending.until > Date() { passing = pending.leaving.union([pending.id]) }
        if let leaving { passing.insert(leaving) }
        pendingTarget = (windowID, until, passing.subtracting([windowID]))
    }

    /// Redraw a stack's marker from what is known about its members, or take it down when the zone
    /// is no longer a stack or its apps are all hidden. Reads nothing over Accessibility. Cheap
    /// when nothing changed: the controller skips identical content.
    private func updateMarker(zoneKey: String) {
        guard let stack = stacks[zoneKey], stack.isStack, let slot = stack.slot, let screenFrame = stack.screenFrame else {
            markers.remove(zoneKey: zoneKey)
            return
        }
        let members = stack.members.compactMap { id -> StackMarkerMember? in
            guard let window = engine.windowElement(for: id), let pid = engine.getOwnerPID(window) else { return nil }
            return StackMarkerMember(id: id, pid: pid, title: titles[id] ?? "")
        }
        guard members.contains(where: { !hiddenApps.contains($0.pid) }) else {
            markers.remove(zoneKey: zoneKey)
            return
        }
        // A new panel appears on the current desktop, so a stack on another one waits for its
        // marker until it is back in view (`refreshStackMarkers`).
        if !markers.isShowing(zoneKey: zoneKey) {
            let onScreen = Set(engine.onScreenWindowOrder())
            guard stack.members.contains(where: { onScreen.contains($0) && !fullScreenMembers.contains($0) }) else { return }
        }
        // Every width the snap profile can give a window on this screen: the tab strip ends on one.
        let snapWidths = Set(horizontalLayout.edgePositions.map { $0.size * screenFrame.width }).sorted()
        markers.show(
            zoneKey: zoneKey,
            slot: screens.cocoaFrame(fromTopLeft: slot),
            snapWidths: snapWidths,
            members: members,
            frontID: stack.front ?? stack.members[0]
        )
    }

    /// Registering for notifications takes several round-trips per window, so it waits until the
    /// action that called for it is done.
    private func scheduleWatch() {
        guard !watchScheduled else { return }
        watchScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.watchScheduled = false
            self?.watchStackMembers()
        }
    }

    /// Point the AX observer at exactly the windows in stacks.
    private func watchStackMembers() {
        var targets: [CGWindowID: (element: AXUIElement, pid: pid_t)] = [:]
        for stack in stacks.values where stack.isStack {
            for id in stack.members {
                guard let element = engine.windowElement(for: id), let pid = engine.getOwnerPID(element) else { continue }
                targets[id] = (element, pid)
            }
        }
        observer.watch(targets)
    }

    /// A change to a stack member made outside Islands.
    private func handle(_ event: WindowObserver.Event, dragging: Bool) {
        switch event {
        case .closed(let windowID), .minimized(let windowID):
            guard let zoneKey = winState[windowID]?.currentZone, !isPaused() else { return }
            placements[windowID] = nil   // no grace: this is news
            maintain(zoneKey: zoneKey)
        case .moved(let windowID):
            // Islands' own layouts post these too, and they can come in a stream, so check once
            // shortly after; members still in place are left alone.
            guard let zoneKey = winState[windowID]?.currentZone else { return }
            if dragging { draggedByUser.insert(windowID) }
            scheduleCheck(zoneKey: zoneKey, after: 0.3)
        case .focusChanged(let pid):
            // A same-app switch (⌘-`) reorders right away; read the result a beat later.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, !self.isPaused() else { return }
                self.adoptVisibleTabs(of: pid)
                self.refreshStackFronts()
            }
        }
    }

    /// A click on a marker: bring that member forward. One the user has moved away by hand is
    /// dropped instead, so the click can't summon a window from elsewhere.
    private func selectStackMember(_ windowID: CGWindowID, in zoneKey: String) {
        guard stacks[zoneKey]?.members.contains(windowID) == true else { return }
        let standing = standing(of: windowID, in: zoneKey, confirming: false, trustingRecent: false)
        if case .left(let reason) = standing {
            evict(windowID, zoneKey: zoneKey, reason)
            layoutStack(zoneKey: zoneKey)
            return
        }
        // One in full screen is on a desktop of its own; its tab is the way there.
        guard standing.isFocusable || fullScreenMembers.contains(windowID),
              let window = engine.windowElement(for: windowID) else { return }
        bringForward(windowID, window: window, zoneKey: zoneKey, leaving: engine.getFocusedWindow().flatMap(engine.getWindowID))
    }

    /// A drag on a marker: adopt its order. Members it didn't know about keep their place at the end.
    private func reorderStack(_ zoneKey: String, to order: [CGWindowID]) {
        guard let current = stacks[zoneKey]?.members else { return }
        let kept = order.filter(current.contains)
        stacks[zoneKey]?.members = kept + current.filter { !kept.contains($0) }
        updateMarker(zoneKey: zoneKey)
    }

    /// Another app came forward, so a switch Islands started in a stack without that app was
    /// overtaken: stop acting as if it were about to land.
    private func dropPendingFronts(exceptFor pid: pid_t) {
        for (zoneKey, stack) in stacks where stack.frontSettlesAt > Date() {
            let ownsMember = stack.members.contains { engine.windowElement(for: $0).flatMap(engine.getOwnerPID) == pid }
            if !ownsMember { stacks[zoneKey]?.frontSettlesAt = .distantPast }
        }
    }

    /// Follow each stack's front when something other than Islands changed it (⌘-Tab, ⌘-`,
    /// a Dock click) by reading which member is on top, and keep each marker just above its
    /// front — raising a stack window can bring other windows of its app over the marker.
    /// One window-list copy for all stacks.
    private func refreshStackFronts(order known: [CGWindowID]? = nil) {
        let current = stacks.filter { $0.value.isStack }
        guard !current.isEmpty, !isPaused(), !isSwitchingDesktops else { return }
        let order = known ?? engine.onScreenWindowOrder()
        let now = Date()
        for (zoneKey, stack) in current {
            // No member on screen: the stack is on another desktop. Leave its marker there.
            guard let top = order.first(where: { stack.members.contains($0) && !fullScreenMembers.contains($0) }) else {
                // Unless it came along to this one.
                markers.removeIfStray(zoneKey: zoneKey, order: order)
                continue
            }
            if stack.frontSettlesAt <= now, top != stack.front {
                stacks[zoneKey]?.front = top
                markers.setFront(zoneKey: zoneKey, frontID: top)
            }
            markers.restack(zoneKey: zoneKey, order: order)
        }
    }

    /// Periodic refresh, only while a stack exists: members closed, minimized or moved behind
    /// Islands' back that no notification reported, tabs switched, fronts changed outside Islands,
    /// and titles that changed (a terminal's working directory, a document name).
    private func refreshStackMarkers() {
        guard stacks.values.contains(where: \.isStack) || !fullScreenMembers.isEmpty else {
            observer.watch([:])
            return
        }
        guard !isPaused() else { return }

        guard !isSwitchingDesktops else { return }

        let order = engine.onScreenWindowOrder()
        let onScreen = Set(order)
        noteThisDesktop(onScreen)
        let members = Set(stacks.values.filter(\.isStack).flatMap(\.members))
        for id in members.subtracting(onScreen) {
            guard let zoneKey = winState[id]?.currentZone,
                  stacks[zoneKey]?.members.contains(where: { $0 != id && onScreen.contains($0) }) == true else { continue }
            adoptVisibleTab(for: id, in: zoneKey, closed: false, isHere: true)
        }

        refreshStackFronts(order: order)
        for (zoneKey, stack) in stacks where stack.isStack || stack.members.contains(where: fullScreenMembers.contains) {
            maintain(zoneKey: zoneKey)
        }
        watchStackMembers()
    }

    /// Accessibility was taken away: nothing here can be kept true any more.
    func suspend() {
        Log.stacks.notice("Accessibility access lost, letting go of \(self.stacks.values.filter(\.isStack).count) stacks")
        for id in Array(winState.keys) { forgetMembership(of: id) }
        pendingLayouts.removeAll()
        pendingTarget = nil
        markers.removeAll()
        observer.watch([:])
        stacks.removeAll()
        winState.removeAll()
    }

    // MARK: - Actions

    /// Everything an action needs about the focused window, resolved once per press.
    private struct ActionContext {
        let window: AXUIElement
        let windowID: CGWindowID
        let frame: CGRect?
        let state: WindowState
        let onGrid: Bool
        /// The window is on its way to the front but isn't there yet.
        let needsFocus: Bool
    }

    /// The window an action is about: the focused one — or, right after a Tab, the one Islands is
    /// bringing forward. Another app's window takes ~100–150ms to become focused, and a second
    /// press in that time is meant for it, not for the window being left.
    private func actionTarget() -> (window: AXUIElement, id: CGWindowID, isPending: Bool)? {
        guard let window = engine.getFocusedWindow(), let id = engine.getWindowID(window) else { return nil }
        if let pending = pendingTarget {
            if pending.until > Date(), pending.leaving.contains(id), winState[pending.id] != nil,
               let element = engine.windowElement(for: pending.id) {
                return (element, pending.id, true)
            }
            pendingTarget = nil
        }
        if winState[id]?.currentZone == nil, let pid = engine.getOwnerPID(window) {
            // Not in any zone: maybe a tab that just opened over a window that is in a stack.
            if stacks.values.contains(where: { $0.members.contains { engine.windowElement(for: $0).flatMap(engine.getOwnerPID) == pid } }) {
                adoptVisibleTabs(of: pid)
            }
            if winState[id] == nil, engine.isAttachedDialog(window) { return nil }
        }
        return (window, id, false)
    }

    /// Shared prologue for every window action: find the window, see whether it is still in its
    /// stack, and resolve the state the action starts from. Funneling every action through here is
    /// what guarantees `resolveState` always runs against a membership just checked.
    private func beginAction(axis: ActionAxis? = nil, arrow: ArrowDirection? = nil) -> ActionContext? {
        guard let target = actionTarget() else { return nil }
        markers.dismissSwitcher()
        // The focused window's app was asked for it just now; a pending one's wasn't.
        let snapshot = engine.snapshot(target.window, patient: target.isPending)
        // Only a window that is certainly there can stand in for the focused one.
        guard !target.isPending || snapshot.presence == .visible else {
            pendingTarget = nil
            return nil
        }
        if let frame = snapshot.frame, screens.coversDisplay(frame), engine.isFullScreen(target.window) { return nil }

        if let zoneKey = winState[target.id]?.currentZone {
            if case .left(let reason) = standing(of: target.id, in: zoneKey, snapshot: snapshot, confirming: false) {
                evict(target.id, zoneKey: zoneKey, reason)
                scheduleLayout(zoneKey: zoneKey)
            }
        } else if let title = snapshot.title {
            titles[target.id] = title
        }
        let frame = snapshot.frame ?? (snapshot.presence == .unresponsive ? lastKnownFrame(of: target.id) : nil)
        let resolved = resolveState(for: target.id, actualFrame: frame, axis: axis, arrow: arrow)
        return ActionContext(
            window: target.window, windowID: target.id, frame: frame,
            state: resolved.state, onGrid: resolved.onGrid, needsFocus: target.isPending
        )
    }

    /// Where a window in a zone was when its app last answered. Enough to take a press on: it is
    /// carried out when the app is back, if the window is still there.
    private func lastKnownFrame(of windowID: CGWindowID) -> CGRect? {
        guard let state = winState[windowID], state.currentZone != nil else { return nil }
        if let placed = placements[windowID], !placed.confirmed { return placed.before }
        return state.settledFrame ?? state.requestedFrame
    }

    /// Finish the stacks a move left behind once the presses already queued are through.
    private func scheduleLayout(zoneKey: String) {
        guard stacks[zoneKey] != nil else { return }
        pendingLayouts.insert(zoneKey)
        DispatchQueue.main.async { [weak self] in self?.flushPendingLayouts() }
    }

    /// Put the window where `state` says, on `targetScreen` or the display it is on. The pressed
    /// window moves first and everything else follows: its new neighbours only if the band is new
    /// to them, the stack it left a moment later.
    private func commit(_ ctx: ActionContext, state newState: WindowState, targetScreen: NSScreen? = nil) {
        let id = ctx.windowID
        guard let screen = targetScreen ?? ctx.frame.flatMap({ screens.screen(withID: screens.screenID(for: $0)) }) else { return }
        let screenID = screens.screenID(for: screen)
        let screenFrame = screens.visibleFrame(of: screen)
        let oldZone = winState[id]?.currentZone
        let slot = slotKey(for: newState)

        var state = newState
        state.currentZone = oldZone
        state.requestedFrame = winState[id]?.requestedFrame
        state.settledFrame = winState[id]?.settledFrame
        winState[id] = state

        // Whether there is a stack there decides the frame, so see who is really in it first.
        var newZone = zoneKey(slotKey: slot, screenID: screenID, joining: id)
        if stacks[newZone] != nil {
            // A lone window isn't watched, so if it isn't there it probably left long ago. One in a
            // stack would have been noticed: give it a second look.
            dropLeavers(zoneKey: newZone, excluding: id, confirming: stacks[newZone]?.isStack == true)
            if stacks[newZone] == nil { newZone = zoneKey(slotKey: slot, screenID: screenID, joining: id) }
        }

        if stacks[newZone] == nil, isSwitchingDesktops { zonesFromSwitch.insert(newZone) }
        if let oldZone, oldZone != newZone {
            removeFromZone(windowID: id, zoneKey: oldZone)
            scheduleLayout(zoneKey: oldZone)
        }
        addToZone(windowID: id, zoneKey: newZone, screenID: screenID, slotKey: slot)
        forgetMembership(of: id)
        onThisDesktop.insert(id)

        let count = stacks[newZone]?.members.count ?? 1
        let inset = LayoutGeometry.stackInset(count: count, bandHeight: markerStyle.bandHeight)
        place(id, ctx.window, at: frame(for: state, screenFrame: screenFrame, topInset: inset), from: ctx.frame,
              screenFrame: screenFrame, changesScreen: targetScreen != nil)

        if ctx.needsFocus {
            expectFocus(id, zoneKey: newZone, leaving: nil)
            engine.focus(ctx.window)
        }
        layoutStack(zoneKey: newZone)
        // The stack may have been behind other windows, and its marker with it.
        markers.restack(zoneKey: newZone)
    }

    // MARK: - Edge-snap Movement

    func moveLeft() { step(.left) }
    func moveRight() { step(.right) }
    func moveUp() { step(.up) }
    func moveDown() { step(.down) }

    /// The display an arrow points to from a window, if there is one that way.
    private func display(_ arrow: ArrowDirection, of frame: CGRect) -> NSScreen? {
        switch arrow {
        case .left: return screens.screenToWest(of: frame)
        case .right: return screens.screenToEast(of: frame)
        case .up: return screens.screenToNorth(of: frame)
        case .down: return screens.screenToSouth(of: frame)
        }
    }

    private func step(_ arrow: ArrowDirection) {
        guard let ctx = beginAction(axis: arrow.axis, arrow: arrow) else { return }
        var state = ctx.state

        // Off-grid window whose nearest slot lies the way the arrow points: first press
        // snaps onto it (rejoining any stack living there); cycling continues from the
        // next press.
        guard ctx.onGrid else { return commit(ctx, state: state) }

        let isHorizontal = arrow.axis == .horizontal
        let layout = isHorizontal ? horizontalLayout : verticalLayout
        let index = isHorizontal ? \WindowState.hIdx : \WindowState.vIdx
        let centered = isHorizontal ? \WindowState.hCentered : \WindowState.vCentered
        let centerIndex = isHorizontal ? \WindowState.hCenterIdx : \WindowState.vCenterIdx

        if state[keyPath: centered] {
            state[keyPath: centered] = false
            let edge = arrow.isForward ? layout.centerToTrailing : layout.centerToLeading
            state[keyPath: index] = edge[state[keyPath: centerIndex]] ?? layout.fullEdgeIndex
            // Centered at full size is already full size: step on, or the press would show nothing.
            if state[keyPath: centerIndex] != 1 { return commit(ctx, state: state) }
        }

        guard state[keyPath: index] == (arrow.isForward ? layout.maxEdgeIndex : 1) else {
            state[keyPath: index] += arrow.isForward ? 1 : -1
            return commit(ctx, state: state)
        }

        // Past the last slot: on to the next monitor, entering from its near side — or, with
        // none that way, start back from full size.
        let nextScreen = ctx.frame.flatMap { display(arrow, of: $0) }
        let towardTrailing = arrow.isForward == (nextScreen == nil)
        state[keyPath: index] = layout.fullEdgeIndex + (towardTrailing ? 1 : -1)
        commit(ctx, state: state, targetScreen: nextScreen)
    }

    // MARK: - Centered Mode

    func centerH(direction: CenterDirection) { center(.horizontal, direction) }
    func centerV(direction: CenterDirection) { center(.vertical, direction) }

    private func center(_ axis: ActionAxis, _ direction: CenterDirection) {
        guard let ctx = beginAction(axis: axis) else { return }
        var state = ctx.state
        let isHorizontal = axis == .horizontal
        let layout = isHorizontal ? horizontalLayout : verticalLayout
        let index = isHorizontal ? \WindowState.hIdx : \WindowState.vIdx
        let centered = isHorizontal ? \WindowState.hCentered : \WindowState.vCentered
        let centerIndex = isHorizontal ? \WindowState.hCenterIdx : \WindowState.vCenterIdx

        // Off-grid window nearest a centered slot: first press snaps onto it — the
        // centering is the visible change, and it keeps the window's rough size.
        // Off-grid near an edge slot instead falls through: entering centered mode
        // from the inferred slot IS the visible first change there.
        if !ctx.onGrid && state[keyPath: centered] {
            return commit(ctx, state: state)
        }

        // Entering centered mode from an edge slot shows: the window moves to the middle. From
        // full size it wouldn't — full size is its own centered counterpart — so cycle at once.
        let entersAtFullSize = ctx.onGrid && state[keyPath: index] == layout.fullEdgeIndex
        if !state[keyPath: centered] {
            state[keyPath: centered] = true
            state[keyPath: centerIndex] = layout.edgeToCenter[state[keyPath: index]] ?? 1
            if !entersAtFullSize { return commit(ctx, state: state) }
        }
        state[keyPath: centerIndex] = LayoutGeometry.cycledIndex(
            state[keyPath: centerIndex], count: layout.centerPositions.count, forward: direction == .shrink
        )
        commit(ctx, state: state)
    }

    // MARK: - Reset

    func resetWindow() {
        guard let ctx = beginAction() else { return }
        var state = ctx.state

        state.hIdx = horizontalLayout.fullEdgeIndex
        state.vIdx = verticalLayout.fullEdgeIndex
        state.hCentered = false
        state.vCentered = false
        state.hCenterIdx = 1
        state.vCenterIdx = 1

        commit(ctx, state: state)
    }

    // MARK: - Stack Cycling

    /// Tab: bring the next member of the window's stack forward. Only focus changes —
    /// the members already share one frame, so no window moves and nothing is re-laid out.
    /// Only the window in front and the one about to come forward are checked, however big the stack is.
    func cycleZone(direction: CycleDirection) {
        guard let target = actionTarget(), let zoneKey = winState[target.id]?.currentZone else { return }

        if !target.isPending,
           case .left(let reason) = standing(of: target.id, in: zoneKey, confirming: false) {
            evict(target.id, zoneKey: zoneKey, reason)
            layoutStack(zoneKey: zoneKey)
            return
        }

        guard let windows = stacks[zoneKey]?.members, windows.count > 1 else { return }

        // Step from the window in front, skipping members that turn out to have left (or would be
        // un-minimized by focusing them) and ones away in full screen.
        var index = windows.firstIndex(of: target.id) ?? 0
        var dropped = false
        defer { if dropped { layoutStack(zoneKey: zoneKey) } }
        for _ in 1..<windows.count {
            index = StackMarkerLayout.step(index, count: windows.count, forward: direction == .forward)
            let next = windows[index]
            let standing = standing(of: next, in: zoneKey, confirming: false, trustingRecent: false)
            if case .left(let reason) = standing {
                evict(next, zoneKey: zoneKey, reason)
                dropped = true
                continue
            }
            guard standing.isFocusable, let window = engine.windowElement(for: next) else { continue }
            bringForward(next, window: window, zoneKey: zoneKey, leaving: target.id)
            return
        }
    }

    // MARK: - Cleanup

    private func cleanupStaleWindows() {
        guard !isPaused() else { return }
        // Runs on every exit: the engine's AX element cache only needs to hold windows we
        // track, so anything else (closed windows, windows only seen by a scan) goes here.
        defer {
            engine.pruneCaches(keeping: Set(winState.keys))
            let tracked = Set(winState.keys)
            titles = titles.filter { tracked.contains($0.key) }
        }
        guard !winState.isEmpty else { return }

        // One window-list copy for the whole sweep, not one per tracked window. Gone means
        // missing twice in a row: a single list can come back incomplete.
        guard let liveWindows = engine.liveWindowIDs() else { return }
        let missing = Set(winState.keys.filter { !liveWindows.contains($0) })
        let dead = missing.intersection(missingAtLastSweep)
        missingAtLastSweep = missing
        guard !dead.isEmpty else { return }

        var zonesToRefresh: Set<String> = []
        for windowID in dead {
            if let zoneKey = winState[windowID]?.currentZone {
                if adoptVisibleTab(for: windowID, in: zoneKey, closed: true) { continue }
                zonesToRefresh.insert(zoneKey)
                evict(windowID, zoneKey: zoneKey, .closed)
            }
            winState[windowID] = nil
        }
        for zoneKey in zonesToRefresh where stacks[zoneKey] != nil {
            dropLeavers(zoneKey: zoneKey, confirming: true)
            layoutStack(zoneKey: zoneKey)
        }
    }
}
