import AppKit

final class ScreenManager {
    private var screens: [NSScreen] = []

    init() {
        refresh()
        // Re-cache when display configuration changes
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    func refresh() {
        screens = NSScreen.screens
    }

    /// Get the visible frame of the screen containing most of a window frame.
    func screenFrame(for windowFrame: CGRect) -> CGRect? {
        guard let screen = screen(for: windowFrame) else { return nil }
        return visibleFrame(of: screen)
    }

    /// Get a stable screen identifier for the screen containing most of a window frame.
    func screenID(for windowFrame: CGRect) -> String {
        guard let screen = screen(for: windowFrame) else { return "unknown" }
        return stableID(for: screen)
    }

    func screenID(for screen: NSScreen) -> String {
        return stableID(for: screen)
    }

    /// The connected display with this identifier, if it is connected.
    func screen(withID id: String) -> NSScreen? {
        screens.first { stableID(for: $0) == id }
    }

    /// Whether a frame covers a whole display, menu bar included — as full screen does. On a
    /// display with neither menu bar nor Dock, a maximized window does too.
    func coversDisplay(_ frame: CGRect) -> Bool {
        guard let screen = screen(for: frame) else { return false }
        return frame.width >= screen.frame.width - 1 && frame.height >= screen.visibleFrame.height - 1
            && (frame.height > screen.visibleFrame.height + 1 || screen.visibleFrame.height >= screen.frame.height - 1)
    }

    /// Find the screen to the east of the screen containing most of a window
    func screenToEast(of windowFrame: CGRect) -> NSScreen? {
        guard let current = screen(for: windowFrame) else { return nil }
        let currentFrame = current.frame
        // Find the screen whose left edge is closest to (and to the right of) the current screen's right edge
        var best: NSScreen?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for s in screens {
            if s == current { continue }
            let sf = s.frame
            if sf.minX >= currentFrame.maxX - 1 {
                let dist = sf.minX - currentFrame.maxX
                if dist < bestDist {
                    bestDist = dist
                    best = s
                }
            }
        }
        return best
    }

    /// Find the screen above (north of) the screen containing most of a window
    func screenToNorth(of windowFrame: CGRect) -> NSScreen? {
        guard let current = screen(for: windowFrame) else { return nil }
        let currentFrame = current.frame
        // In NSScreen coords (bottom-left origin), "above" means higher Y values
        var best: NSScreen?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for s in screens {
            if s == current { continue }
            let sf = s.frame
            if sf.minY >= currentFrame.maxY - 1 {
                let dist = sf.minY - currentFrame.maxY
                if dist < bestDist {
                    bestDist = dist
                    best = s
                }
            }
        }
        return best
    }

    /// Find the screen below (south of) the screen containing most of a window
    func screenToSouth(of windowFrame: CGRect) -> NSScreen? {
        guard let current = screen(for: windowFrame) else { return nil }
        let currentFrame = current.frame
        // In NSScreen coords (bottom-left origin), "below" means lower Y values
        var best: NSScreen?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for s in screens {
            if s == current { continue }
            let sf = s.frame
            if sf.maxY <= currentFrame.minY + 1 {
                let dist = currentFrame.minY - sf.maxY
                if dist < bestDist {
                    bestDist = dist
                    best = s
                }
            }
        }
        return best
    }

    /// Find the screen to the west of the screen containing most of a window
    func screenToWest(of windowFrame: CGRect) -> NSScreen? {
        guard let current = screen(for: windowFrame) else { return nil }
        let currentFrame = current.frame
        var best: NSScreen?
        var bestDist = CGFloat.greatestFiniteMagnitude
        for s in screens {
            if s == current { continue }
            let sf = s.frame
            if sf.maxX <= currentFrame.minX + 1 {
                let dist = currentFrame.minX - sf.maxX
                if dist < bestDist {
                    bestDist = dist
                    best = s
                }
            }
        }
        return best
    }

    /// Get the visible frame for a target screen (converting from NSScreen coordinates to top-left origin)
    func visibleFrame(of screen: NSScreen) -> CGRect {
        convertToTopLeftCoordinates(screen.visibleFrame)
    }

    /// A top-left (AX) frame in AppKit's bottom-left window coordinates, for placing our own
    /// windows next to the ones we manage. The flip is its own inverse.
    func cocoaFrame(fromTopLeft frame: CGRect) -> CGRect {
        convertToTopLeftCoordinates(frame)
    }

    // MARK: - Private

    private func screen(for point: CGPoint) -> NSScreen? {
        for s in screens {
            if frameInTopLeftCoordinates(for: s).contains(point) {
                return s
            }
        }
        func distance(to screen: NSScreen) -> CGFloat {
            let frame = frameInTopLeftCoordinates(for: screen)
            return hypot(max(frame.minX - point.x, 0, point.x - frame.maxX), max(frame.minY - point.y, 0, point.y - frame.maxY))
        }
        return screens.min { distance(to: $0) < distance(to: $1) }
    }

    private func screen(for windowFrame: CGRect) -> NSScreen? {
        var bestScreen: NSScreen?
        var bestArea: CGFloat = 0

        for screen in screens {
            let intersection = frameInTopLeftCoordinates(for: screen).intersection(windowFrame)
            guard !intersection.isNull, !intersection.isEmpty else { continue }

            let area = intersection.width * intersection.height
            if area > bestArea {
                bestArea = area
                bestScreen = screen
            }
        }

        if let bestScreen {
            return bestScreen
        }

        let midpoint = CGPoint(x: windowFrame.midX, y: windowFrame.midY)
        return screen(for: midpoint)
    }

    private func frameInTopLeftCoordinates(for screen: NSScreen) -> CGRect {
        convertToTopLeftCoordinates(screen.frame)
    }

    private func convertToTopLeftCoordinates(_ frame: CGRect) -> CGRect {
        // NSScreen uses bottom-left origin; window positions use top-left origin.
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(
            x: frame.origin.x,
            y: mainHeight - frame.origin.y - frame.height,
            width: frame.width,
            height: frame.height
        )
    }

    /// The display's own UUID. Its name, position and resolution all change while it stays the
    /// same display — on wake, on rearranging, on plugging in another one.
    private func stableID(for screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        if let number, let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return screen.localizedName
    }
}
