import Foundation

/// One run of name recall. Answers are the learner's own rating, not a correctness check.
/// Two forms: a shuffled review that repeats a missed point until it is remembered, and an
/// ordered trace along a meridian that always moves forward.
public struct RecallSession: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let id: String
        public let code: String
        public init(id: String, code: String) { self.id = id; self.code = code }
    }

    public private(set) var pending: [Item]
    public private(set) var remembered: [Item] = []
    public private(set) var missed: [Item] = []
    public let total: Int
    public let keepsOrder: Bool
    private static let retryGap = 3

    /// A review skips points already remembered, unless all of them are, which starts a full review.
    /// A trace always walks the whole path.
    public init(items: [Item], keepsOrder: Bool, alreadyRemembered: Set<String> = []) {
        let unlearned = items.filter { !alreadyRemembered.contains($0.code) }
        pending = keepsOrder || unlearned.isEmpty ? items : unlearned
        total = pending.count
        self.keepsOrder = keepsOrder
    }

    public var current: Item? { pending.first }
    public var isFinished: Bool { pending.isEmpty }
    public var completedCount: Int { total - pending.count }

    public mutating func answer(remembered wasRemembered: Bool) {
        guard let item = pending.first else { return }
        pending.removeFirst()
        if wasRemembered {
            remembered.append(item)
            return
        }
        if !missed.contains(item) { missed.append(item) }
        if !keepsOrder { pending.insert(item, at: min(Self.retryGap, pending.count)) }
    }

    /// A new review of the points missed in this run.
    public func retryingMissed() -> RecallSession {
        RecallSession(items: missed, keepsOrder: false)
    }
}
