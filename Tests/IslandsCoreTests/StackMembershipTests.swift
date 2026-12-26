import CoreGraphics
import Testing
@testable import IslandsCore

/// Tests for the decision that keeps a window in its stack or lets it go.
@Suite struct StackMembershipTests {
    let requested = CGRect(x: 0, y: 50, width: 1280, height: 1390)

    private func placement(_ actual: CGRect, settled: CGRect? = nil, dragged: Bool = false) -> StackMembership.Placement {
        StackMembership.placement(actual: actual, requested: requested, settled: settled, userDragged: dragged)
    }

    @Test func whereIslandsPutItIsInPlace() {
        #expect(placement(requested) == .inPlace)
        #expect(placement(requested.offsetBy(dx: 1, dy: 0)) == .inPlace)
        #expect(placement(requested, dragged: true) == .inPlace, "a drag that went nowhere")
    }

    @Test func whereTheAppSettledIsInPlace() {
        // A re-pinned window with a hard minimum width: neither its origin nor its size is ours.
        let settled = CGRect(x: 1200, y: 50, width: 1360, height: 1390)
        #expect(placement(settled, settled: settled) == .inPlace)
        #expect(placement(settled) == .displaced)
    }

    @Test func anAppResizingItselfStays() {
        let sidebar = CGRect(x: 0, y: 50, width: 1500, height: 1390)
        #expect(placement(sidebar, settled: requested) == .resizedInPlace)
        #expect(placement(sidebar, settled: requested, dragged: true) == .displaced, "the user pulled the edge")
    }

    @Test func movedAwayIsDisplaced() {
        #expect(placement(requested.offsetBy(dx: 40, dy: 0)) == .displaced)
        #expect(placement(requested.offsetBy(dx: 0, dy: 40)) == .displaced)
    }

    @Test func fullScreenIsNotMistakenForAResize() {
        // Same x, but it covers the menu bar: the top edge moved, so it needs the full-screen check.
        #expect(placement(CGRect(x: 0, y: 0, width: 2560, height: 1440)) == .displaced)
    }

    @Test func nativeTabsShareAFrame() {
        #expect(StackMembership.isSameTabbedWindow(requested, as: requested))
        let withTabBar = CGRect(x: 0, y: 50, width: 1280, height: 1390 + 28)
        #expect(StackMembership.isSameTabbedWindow(withTabBar, as: requested))
        #expect(!StackMembership.isSameTabbedWindow(requested.offsetBy(dx: 0, dy: 30), as: requested), "shifted, not grown")
        #expect(!StackMembership.isSameTabbedWindow(requested.offsetBy(dx: 22, dy: 22), as: requested), "a cascaded new window")
        #expect(!StackMembership.isSameTabbedWindow(CGRect(x: 0, y: 50, width: 853, height: 1390), as: requested))
    }
}

/// Full size has two spellings in `WindowState`; stacks must not care which.
@Suite struct SlotKeyTests {
    @Test(arguments: SnapProfile.allCases)
    func equalFramesShareAKeyAndDifferentFramesDoNot(_ profile: SnapProfile) {
        let layout = AxisLayout.make(for: profile)
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1410)
        var axis: [(centered: Bool, index: Int)] = (1...layout.maxEdgeIndex).map { (false, $0) }
        axis += (1...layout.centerPositions.count).map { (true, $0) }

        var frameByKey: [String: CGRect] = [:]
        for h in axis {
            for v in axis {
                let state = WindowState(
                    hIdx: h.centered ? 1 : h.index, vIdx: v.centered ? 1 : v.index,
                    hCentered: h.centered, vCentered: v.centered,
                    hCenterIdx: h.centered ? h.index : 1, vCenterIdx: v.centered ? v.index : 1
                )
                let frame = LayoutGeometry.frame(for: state, horizontal: layout, vertical: layout, screenFrame: screen)
                let key = state.slotKey(horizontal: layout, vertical: layout)
                if let known = frameByKey[key] {
                    #expect(LayoutGeometry.framesApproximatelyEqual(known, frame, tolerance: 0.01), "\(key)")
                } else {
                    let clash = frameByKey.first { LayoutGeometry.framesApproximatelyEqual($0.value, frame, tolerance: 0.01) }
                    #expect(clash == nil, "\(key) covers the same frame as \(clash?.key ?? "")")
                    frameByKey[key] = frame
                }
            }
        }
    }
}

/// The first arrow press on a window that isn't on a slot.
@Suite struct ArrowEntryTests {
    private func land(_ min: CGFloat, _ max: CGFloat, _ layout: AxisLayout, forward: Bool, screen: CGFloat) -> PositionEntry? {
        let entry = LayoutGeometry.arrowEntry(
            actualMin: min, actualMax: max, in: layout, forward: forward, hasDisplayBeyond: true,
            tolerance: LayoutGeometry.snapTolerance / screen
        )
        let index = entry.steps ? entry.index + (forward ? 1 : -1) : entry.index
        // nil: stepped off the end, which wraps or changes monitor.
        return layout.edgePositions.indices.contains(index - 1) ? layout.edgePositions[index - 1] : nil
    }

    @Test func leftOnACenteredWindowGoesLeft() {
        // An 800pt window opened in the middle of a 2560pt display. It used to land on the right.
        let slot = land(880 / 2560, 1680 / 2560, .make(for: .sixths), forward: false, screen: 2560)
        #expect(slot?.offset == 0)
    }

    @Test func nudgedPastASlotStepsOn() {
        // Left half nudged 20pt right on a 1000pt screen: Right steps on from the half.
        let layout = AxisLayout.make(for: .quarters)
        let entry = LayoutGeometry.arrowEntry(actualMin: 0.02, actualMax: 0.52, in: layout, forward: true, hasDisplayBeyond: true, tolerance: 0.006)
        #expect(entry.index == 2)
        #expect(entry.steps)
    }

    @Test func hangingOverTheNextDisplayGoesThere() {
        // Spanning −480…800 on a 2560pt display: every slot is to the right of its left edge.
        let layout = AxisLayout.make(for: .sixths)
        let entry = LayoutGeometry.arrowEntry(actualMin: -480 / 2560, actualMax: 800 / 2560, in: layout, forward: false, hasDisplayBeyond: true, tolerance: 6 / 2560)
        #expect(entry.index == 1)
        #expect(entry.steps)
        let mirrored = LayoutGeometry.arrowEntry(actualMin: 1760 / 2560, actualMax: 3040 / 2560, in: layout, forward: true, hasDisplayBeyond: true, tolerance: 6 / 2560)
        #expect(mirrored.index == layout.maxEdgeIndex)
        #expect(mirrored.steps)
    }

    @Test func hangingOffTheLastDisplayStaysOnIt() {
        let layout = AxisLayout.make(for: .sixths)
        for (low, high) in [(-100.0 / 1440, 800.0 / 1440), (-220.0 / 2560, 1060.0 / 2560)] {
            let entry = LayoutGeometry.arrowEntry(actualMin: low, actualMax: high, in: layout, forward: false, hasDisplayBeyond: false, tolerance: 0.004)
            #expect(entry.index > 1, "going past the end would wrap to nearly full size")
        }
    }

    /// Whatever the window, no first press moves its middle against the arrow.
    @Test(arguments: SnapProfile.allCases, [CGFloat(1080), 1440, 2560])
    func neverMovesAgainstTheArrow(_ profile: SnapProfile, _ screen: CGFloat) {
        let layout = AxisLayout.make(for: profile)
        for width in stride(from: CGFloat(200), through: screen, by: 37) {
            for x in stride(from: CGFloat(0), through: screen - width, by: 29) {
                for forward in [true, false] {
                    guard let slot = land(x / screen, (x + width) / screen, layout, forward: forward, screen: screen) else { continue }
                    let moved = (slot.offset + slot.size / 2) * screen - (x + width / 2)
                    #expect(moved * (forward ? 1 : -1) > -LayoutGeometry.snapTolerance,
                            "\(profile) \(Int(screen)) x\(Int(x)) w\(Int(width)) forward \(forward) moved \(moved)")
                }
            }
        }
    }
}
