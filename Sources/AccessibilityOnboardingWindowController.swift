import AppKit

/// The one window that gets Islands its Accessibility access, in three steps: why it is needed,
/// what to switch on (next to System Settings while the user does it), and done.
final class AccessibilityOnboardingWindowController: NSWindowController {
    private let accessibilityManager: AccessibilityManager
    private var step: NSView?
    private var dockTimer: Timer?

    init(accessibilityManager: AccessibilityManager) {
        self.accessibilityManager = accessibilityManager

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 360),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Islands"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .islandsBrand
        window.isReleasedWhenClosed = false

        super.init(window: window)
        buildInterface()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showWindowAndActivate() {
        guard let window else { return }
        showWelcome()
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
    }

    override func close() {
        dockTimer?.invalidate()
        super.close()
    }

    // MARK: - Steps

    private func showWelcome() {
        window?.level = .normal
        let open = OutlineButton(title: "Open System Settings")
        open.onClick = { [weak self] in self?.showInstructions() }
        show(title: "Islands", body: "needs Accessibility access\nto move and arrange your windows.", [open, notNow()])
    }

    private func showInstructions() {
        let icon = DraggableAppIcon()
        let hint = WhiteLabel()
        hint.stringValue = "Not in the list? Drag this icon into it."
        hint.font = .quicksand(12, weight: .regular)
        hint.alignment = .center
        hint.alphaValue = 0.65
        show(title: "Switch on Islands", body: "in the list that just opened.", [icon, hint, notNow()])

        // Stays in view while the user is in System Settings.
        window?.level = .floating
        accessibilityManager.openSystemSettings()
        moveBesideSystemSettings()
    }

    /// Access was just granted. `onFinish` relaunches.
    func showGranted(shortcut: String, onFinish: @escaping () -> Void) {
        dockTimer?.invalidate()
        guard let window else { return }
        window.level = .normal
        let start = OutlineButton(title: "Start using Islands")
        start.onClick = onFinish
        show(title: "You’re all set", body: "Hold \(shortcut) and press an arrow\nto move the window you’re in.", [start])
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func notNow() -> NSView {
        let button = TextLinkButton(title: "Not now")
        button.onClick = { [weak self] in self?.close() }
        return button
    }

    private func show(title: String, body: String, _ controls: [NSView]) {
        guard let contentView = window?.contentView else { return }
        let titleLabel = WhiteLabel()
        titleLabel.stringValue = title
        titleLabel.font = .quicksand(30, weight: .semibold)
        titleLabel.alignment = .center

        let bodyLabel = WhiteLabel()
        bodyLabel.stringValue = body
        bodyLabel.font = .quicksand(13, weight: .regular)
        bodyLabel.alignment = .center
        bodyLabel.alphaValue = 0.85
        bodyLabel.maximumNumberOfLines = 0

        let stack = NSStackView(views: [titleLabel, bodyLabel] + controls)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.setCustomSpacing(28, after: bodyLabel)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 36),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -36),
        ])

        let previous = step
        step = stack
        guard let previous, window?.isVisible == true else {
            previous?.removeFromSuperview()
            return
        }
        stack.alphaValue = 0
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            previous.animator().alphaValue = 0
            stack.animator().alphaValue = 1
        }, completionHandler: { previous.removeFromSuperview() })
    }

    // MARK: - Beside System Settings

    /// System Settings takes a moment to open. Once its window is there and holds still, sit next to it.
    private func moveBesideSystemSettings() {
        dockTimer?.invalidate()
        let deadline = Date().addingTimeInterval(10)
        var last: CGRect?
        dockTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self, Date() < deadline else { return timer.invalidate() }
            let frame = Self.systemSettingsFrame()
            defer { last = frame }
            guard let frame, frame == last else { return }
            timer.invalidate()
            self.place(beside: frame)
        }
    }

    private func place(beside settings: CGRect) {
        guard let window,
              let screen = NSScreen.screens.max(by: { $0.frame.intersection(settings).area < $1.frame.intersection(settings).area }) else { return }
        let visible = screen.visibleFrame, size = window.frame.size, gap: CGFloat = 16
        var origin = NSPoint(x: settings.maxX + gap, y: settings.midY - size.height / 2)
        if origin.x + size.width > visible.maxX { origin.x = settings.minX - gap - size.width }
        // No room on either side: the corner covers the least of the list.
        if origin.x < visible.minX { origin = NSPoint(x: visible.maxX - size.width - gap, y: visible.minY + gap) }
        origin.y = min(max(origin.y, visible.minY + gap), visible.maxY - size.height - gap)
        window.setFrame(NSRect(origin: origin, size: size), display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    /// In AppKit coordinates. The window list gives bounds without any permission.
    private static func systemSettingsFrame() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.processIdentifier,
              let primary = NSScreen.screens.first else { return nil }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        let frames = list
            .filter { $0[kCGWindowOwnerPID] as? pid_t == pid && $0[kCGWindowLayer] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        guard let frame = frames.max(by: { $0.area < $1.area }), frame.width > 300 else { return nil }
        return CGRect(x: frame.minX, y: primary.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    // MARK: - Interface

    private func buildInterface() {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.islandsBrand.cgColor

        // Background image fills the entire content area, aspect-filled so it
        // covers without stretching. NSImageView doesn't expose aspect-fill
        // directly, so we use a CALayer with resizeAspectFill gravity.
        let background = AspectFillImageView()
        background.translatesAutoresizingMaskIntoConstraints = false
        if let url = Bundle.main.url(forResource: "settings-small", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            background.image = image
        }
        contentView.addSubview(background)

        // Small palm centered at the bottom — accent / brand mark.
        let logo = NSImageView()
        logo.contentTintColor = .white
        logo.alphaValue = 0.85
        logo.translatesAutoresizingMaskIntoConstraints = false
        let logoHeight: CGFloat = 22
        if let url = Bundle.main.url(forResource: "StatusBarIcon", withExtension: "svg"),
           let image = NSImage(contentsOf: url) {
            let aspect = image.size.width / max(image.size.height, 1)
            image.size = NSSize(width: logoHeight * aspect, height: logoHeight)
            image.isTemplate = true
            logo.image = image
        }
        contentView.addSubview(logo)

        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: contentView.topAnchor),
            background.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            logo.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
            logo.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
        ])
    }
}

extension NSColor {
    static let islandsBrand = NSColor(
        srgbRed: 0x79 / 255.0,
        green: 0xB5 / 255.0,
        blue: 0xB5 / 255.0,
        alpha: 1.0
    )
}

private final class AspectFillImageView: NSView {
    var image: NSImage? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, image.size.width > 0, image.size.height > 0 else { return }
        let imageAspect = image.size.width / image.size.height
        let viewAspect = bounds.width / max(bounds.height, 1)

        var drawRect = bounds
        if imageAspect > viewAspect {
            // Image is wider than view — match view height, overflow horizontally.
            drawRect.size.width = bounds.height * imageAspect
            drawRect.origin.x = (bounds.width - drawRect.width) / 2
        } else {
            // Image is taller than view — match view width, overflow vertically.
            drawRect.size.height = bounds.width / imageAspect
            drawRect.origin.y = (bounds.height - drawRect.height) / 2
        }

        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

/// The app itself, to drop into the Accessibility list.
private final class DraggableAppIcon: NSView, NSDraggingSource {
    private let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)

    override var intrinsicContentSize: NSSize { NSSize(width: 64, height: 64) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        icon.draw(in: bounds)
    }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(bounds, contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
}

private final class TextLinkButton: NSView {
    var onClick: (() -> Void)?

    private let label = WhiteLabel()
    private var trackingArea: NSTrackingArea?

    init(title: String) {
        super.init(frame: .zero)
        label.stringValue = title
        label.font = .quicksand(12, weight: .medium)
        label.alphaValue = 0.65
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        label.alphaValue = 1.0
    }

    override func mouseExited(with event: NSEvent) {
        label.alphaValue = 0.65
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
