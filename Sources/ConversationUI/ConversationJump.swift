/// A change of a conversation list that a reader sees as a jump. It names rows, distances and
/// the update that drew them; it never holds a row's content.
public struct ConversationJump: Equatable, Sendable {
    public enum Kind: String, Sendable {
        /// A visible row moved down on screen while the list followed the latest row.
        case movedDown
        /// A row left the list and came back within two seconds.
        case returned
    }

    public let kind: Kind
    /// The row that moved most, or the first row that came back.
    public let row: String
    /// How many rows moved or came back in the same pass.
    public let rows: Int
    /// `movedDown`: points. `returned`: the seconds the row was away.
    public let amount: Double
    /// The host's name for the update that drew this pass (`ConversationList(cause:)`), or the
    /// list's own reason: `layout`, `inset`, `height`, `build`, `scroll`.
    public let cause: String
}

/// Compares what a list drew in one pass with the pass before it.
struct ConversationJumpDetector {
    /// A row that comes back later than this is a new event, not the same jump.
    static let window: Double = 2
    /// Less than this is rounding.
    static let tolerance: Double = 1

    private var ids: Set<String> = []
    /// Each visible row's bottom edge, measured up from the bottom of the viewport. While the list
    /// follows, the bottom of the viewport is the edge that stays: a keyboard or a taller composer
    /// moves it and every row together, and a row that only changes its own height keeps its edge.
    private var edges: [String: Double] = [:]
    private var left: [String: Double] = [:]
    private var following = false

    mutating func pass(ids: [String], visible: [(id: String, aboveBottom: Double)], following: Bool,
                       now: Double, cause: String) -> [ConversationJump] {
        var jumps: [ConversationJump] = []
        let present = Set(ids)
        left = left.filter { now - $0.value <= Self.window }
        let back = ids.filter { left[$0] != nil }
        if let first = back.first, let since = left[first] {
            jumps.append(ConversationJump(kind: .returned, row: first, rows: back.count, amount: now - since, cause: cause))
        }
        for id in back { left[id] = nil }
        for id in self.ids where !present.contains(id) { left[id] = now }
        self.ids = present
        if following, self.following {
            var most: (id: String, distance: Double)?
            var count = 0
            for row in visible {
                guard let before = edges[row.id], before - row.aboveBottom > Self.tolerance else { continue }
                count += 1
                if most.map({ before - row.aboveBottom > $0.distance }) ?? true { most = (row.id, before - row.aboveBottom) }
            }
            if let most {
                jumps.append(ConversationJump(kind: .movedDown, row: most.id, rows: count, amount: most.distance, cause: cause))
            }
        }
        self.following = following
        edges = Dictionary(visible.map { ($0.id, $0.aboveBottom) }, uniquingKeysWith: { first, _ in first })
        return jumps
    }
}
