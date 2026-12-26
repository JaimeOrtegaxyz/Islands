import CoreGraphics

/// The pure half of "is this window still in its stack?". `WindowManager` gathers the facts
/// (one Accessibility read per window); what they mean is decided here, so it can be tested.
public enum StackMembership {

    public enum Placement: Equatable {
        /// Where Islands put it, or where the app settled after Islands put it there.
        case inPlace
        /// Still anchored where Islands put it, but the app changed its own size: a sidebar
        /// opening, a terminal's font size, a resize that landed late. The user moved nothing.
        case resizedInPlace
        /// Somewhere else.
        case displaced
    }

    /// Judge a stack member's actual frame against the frame Islands asked for and the frame the
    /// app settled on. `userDragged`: a mouse button was down while the window moved or resized,
    /// so a changed size is the user's doing and the window has left.
    public static func placement(
        actual: CGRect,
        requested: CGRect,
        settled: CGRect?,
        userDragged: Bool
    ) -> Placement {
        let anchors = [requested, settled].compactMap { $0 }
        if anchors.contains(where: { LayoutGeometry.framesApproximatelyEqual(actual, $0) }) { return .inPlace }
        guard !userDragged else { return .displaced }

        let tolerance = LayoutGeometry.snapTolerance
        let held = anchors.contains {
            abs(actual.minX - $0.minX) <= tolerance && abs(actual.minY - $0.minY) <= tolerance
        }
        return held ? .resizedInPlace : .displaced
    }

    /// Whether `candidate` can be the same native-tab window as a member last seen at `member`.
    /// Tabs of one window share its frame, except that the tab bar that comes and goes with the
    /// second tab can push out its top or its bottom edge — one of them, not both.
    public static func isSameTabbedWindow(_ candidate: CGRect, as member: CGRect) -> Bool {
        let tolerance = LayoutGeometry.snapTolerance
        let top = abs(candidate.minY - member.minY), bottom = abs(candidate.maxY - member.maxY)
        return abs(candidate.minX - member.minX) <= tolerance
            && abs(candidate.width - member.width) <= tolerance
            && min(top, bottom) <= tolerance
            && max(top, bottom) <= tabBarSlack
    }

    /// Room for a tab bar (28–38pt, depending on the app) plus rounding.
    static let tabBarSlack: CGFloat = 44
}
