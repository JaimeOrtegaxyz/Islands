import CoreGraphics

/// Pure geometry for the window manager. Stateless — every input is a parameter,
/// so these can be exercised in isolation from the Accessibility layer.
public enum LayoutGeometry {

    /// The screen-space frame for a window in a given snap `state`.
    ///
    /// `topInset` shifts the window down and trims its height by the same amount,
    /// leaving the band at the top of the slot where a stack's marker is drawn. It
    /// affects only the vertical axis — x and width are independent of it.
    public static func frame(
        for state: WindowState,
        horizontal: AxisLayout,
        vertical: AxisLayout,
        screenFrame: CGRect,
        topInset: CGFloat = 0
    ) -> CGRect {
        let horizontalEntry = state.hCentered
            ? horizontal.centerPositions[state.hCenterIdx - 1]
            : horizontal.edgePositions[state.hIdx - 1]

        let verticalEntry = state.vCentered
            ? vertical.centerPositions[state.vCenterIdx - 1]
            : vertical.edgePositions[state.vIdx - 1]

        return CGRect(
            x: screenFrame.origin.x + screenFrame.width * horizontalEntry.offset,
            y: screenFrame.origin.y + screenFrame.height * verticalEntry.offset + topInset,
            width: screenFrame.width * horizontalEntry.size,
            height: screenFrame.height * verticalEntry.size - topInset
        )
    }

    /// The top inset every member of a stack of `count` windows wears: the marker's band
    /// when the zone really is a stack, none for a lone window. All members share one
    /// frame, so only the front one is ever visible and switching never moves a window.
    public static func stackInset(count: Int, bandHeight: CGFloat) -> CGFloat {
        count > 1 ? bandHeight : 0
    }

    /// The slot on one axis whose geometry best matches an actual window, measured in
    /// screen fractions. Distance is `|Δoffset| + |Δsize|` over the edge slots and the
    /// centered slots; the centered duplicate of full-size is skipped so a full-size
    /// window resolves to the edge model. The returned 1-based index points into
    /// `edgePositions`, or into `centerPositions` when `centered`.
    ///
    /// `includeCentered: false` restricts candidates to edge slots — used for arrow
    /// snaps, where jumping a window toward the screen center (and into centered
    /// mode, otherwise only entered via the center commands) would contradict the
    /// pressed direction.
    public static func nearestSlot(
        offset: CGFloat,
        size: CGFloat,
        in layout: AxisLayout,
        includeCentered: Bool = true
    ) -> (centered: Bool, index: Int) {
        var best = (centered: false, index: layout.fullEdgeIndex)
        var bestDistance = CGFloat.greatestFiniteMagnitude

        for (position, entry) in layout.edgePositions.enumerated() {
            let distance = abs(offset - entry.offset) + abs(size - entry.size)
            if distance < bestDistance {
                bestDistance = distance
                best = (centered: false, index: position + 1)
            }
        }

        guard includeCentered else { return best }

        for (position, entry) in layout.centerPositions.enumerated() where position > 0 {
            let distance = abs(offset - entry.offset) + abs(size - entry.size)
            if distance < bestDistance {
                bestDistance = distance
                best = (centered: true, index: position + 1)
            }
        }

        return best
    }

    /// The full window state whose slots best match an actual frame — the inverse of
    /// `frame(for:)`, up to slot resolution — so an off-grid window enters the cycle
    /// from wherever the user left it. A centered match carries its same-size edge
    /// index (`centerToLeading`), so leaving centered mode preserves the window's
    /// size. Per-axis `includeCentered` mirrors `nearestSlot`.
    public static func nearestState(
        for actualFrame: CGRect,
        horizontal: AxisLayout,
        vertical: AxisLayout,
        screenFrame: CGRect,
        hIncludeCentered: Bool = true,
        vIncludeCentered: Bool = true
    ) -> WindowState {
        let h = nearestSlot(
            offset: (actualFrame.minX - screenFrame.minX) / screenFrame.width,
            size: actualFrame.width / screenFrame.width,
            in: horizontal,
            includeCentered: hIncludeCentered
        )
        let v = nearestSlot(
            offset: (actualFrame.minY - screenFrame.minY) / screenFrame.height,
            size: actualFrame.height / screenFrame.height,
            in: vertical,
            includeCentered: vIncludeCentered
        )
        return WindowState(
            hIdx: h.centered ? (horizontal.centerToLeading[h.index] ?? horizontal.fullEdgeIndex) : h.index,
            vIdx: v.centered ? (vertical.centerToLeading[v.index] ?? vertical.fullEdgeIndex) : v.index,
            hCentered: h.centered,
            vCentered: v.centered,
            hCenterIdx: h.centered ? h.index : 1,
            vCenterIdx: v.centered ? v.index : 1
        )
    }

    /// Whether snapping a window's span `actualMin…actualMax` on one axis onto the slot span
    /// `targetMin…targetMax` visibly moves it the way an arrow press points: at least one edge
    /// advances by more than `tolerance` and neither retreats by more than it. `forward` is
    /// toward increasing coordinates — right, or down in top-left AX space.
    public static func snapFollowsDirection(
        actualMin: CGFloat,
        actualMax: CGFloat,
        targetMin: CGFloat,
        targetMax: CGFloat,
        forward: Bool,
        tolerance: CGFloat = snapTolerance
    ) -> Bool {
        let sign: CGFloat = forward ? 1 : -1
        let minMove = (targetMin - actualMin) * sign
        let maxMove = (targetMax - actualMax) * sign
        return min(minMove, maxMove) >= -tolerance && max(minMove, maxMove) > tolerance
    }

    /// Where an arrow press takes a window that isn't on an edge slot, on the arrow's axis:
    /// snap onto `index`, or (`steps`) act as if the window were already there and step on
    /// from it. Either way the window goes the way the arrow points.
    ///
    /// The nearest edge slot wins if snapping there follows the arrow. If it doesn't, stepping
    /// on from it is right for a window nudged just past a slot — but an ordinary centered
    /// window can be nearest a slot on the far side, where one step still lands it against the
    /// arrow (Left putting it on the right). Then it takes the nearest slot that does follow.
    /// `actualMin`/`actualMax` are the window's span as fractions of the screen;
    /// `tolerance` is `snapTolerance` in the same unit.
    public static func arrowEntry(
        actualMin: CGFloat,
        actualMax: CGFloat,
        in layout: AxisLayout,
        forward: Bool,
        hasDisplayBeyond: Bool,
        tolerance: CGFloat
    ) -> (index: Int, steps: Bool) {
        func follows(_ entry: PositionEntry) -> Bool {
            snapFollowsDirection(
                actualMin: actualMin, actualMax: actualMax,
                targetMin: entry.offset, targetMax: entry.offset + entry.size,
                forward: forward, tolerance: tolerance
            )
        }
        let slots = layout.edgePositions
        let size = actualMax - actualMin
        let nearest = nearestSlot(offset: actualMin, size: size, in: layout, includeCentered: false).index
        if follows(slots[nearest - 1]) { return (nearest, false) }

        // Stepping off the end wraps, or overflows onto the next monitor: meant to jump back.
        let next = nearest + (forward ? 1 : -1)
        guard slots.indices.contains(next - 1) else { return (nearest, true) }
        let midpoint = (actualMin + actualMax) / 2
        let nextMidpoint = slots[next - 1].offset + slots[next - 1].size / 2
        if (nextMidpoint - midpoint) * (forward ? 1 : -1) > 0 { return (nearest, true) }

        let following = slots.indices.filter { follows(slots[$0]) }.min {
            abs(slots[$0].offset - actualMin) + abs(slots[$0].size - size)
                < abs(slots[$1].offset - actualMin) + abs(slots[$1].size - size)
        }
        if let following { return (following + 1, false) }
        // Hanging off the edge the arrow points to, so every slot here is the other way: go past
        // the end, onto the display it is hanging over — if there is one.
        let hangsOver = hasDisplayBeyond && (forward ? actualMax > 1 + tolerance : actualMin < -tolerance)
        return (hangsOver ? (forward ? layout.maxEdgeIndex : 1) : nearest, true)
    }

    /// Tolerance for deciding a frame sits "on" a slot: generous enough for app-side
    /// rounding (pixel alignment, toolbar chrome) without swallowing a real user move.
    public static let snapTolerance: CGFloat = 6

    /// Whether two frames coincide within `tolerance` on every component. The single
    /// on-slot predicate shared by zone reconciliation and cycle-entry inference, so
    /// the two paths can't drift apart.
    public static func framesApproximatelyEqual(
        _ lhs: CGRect,
        _ rhs: CGRect,
        tolerance: CGFloat = snapTolerance
    ) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) <= tolerance
            && abs(lhs.origin.y - rhs.origin.y) <= tolerance
            && abs(lhs.size.width - rhs.size.width) <= tolerance
            && abs(lhs.size.height - rhs.size.height) <= tolerance
    }

    /// Advance a 1-based index one step around a ring of `count` slots, wrapping at
    /// the ends. `forward` goes `1 → 2 → … → count → 1`; backward goes
    /// `1 → count → … → 2 → 1`. Used to cycle centered-mode sizes.
    public static func cycledIndex(_ current: Int, count: Int, forward: Bool) -> Int {
        if forward {
            return current == count ? 1 : current + 1
        } else {
            return current == 1 ? count : current - 1
        }
    }
}
