/// What the first press does to a window that isn't on a slot yet, on the axis the press doesn't
/// name: the height for Left and Right, the width for Up and Down.
public enum FirstSnap: Int, CaseIterable {
    /// Whatever slot is closest to the size and place the window already has.
    case closest
    /// All of it, so Right fills the right edge from top to bottom.
    case fullEdge

    public var displayName: String {
        switch self {
        case .closest: return "Closest"
        case .fullEdge: return "Full edge"
        }
    }
}
