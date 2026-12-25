import Foundation

/// What the tab-bar Biscuit does with its patch of bar while it is left alone. The app performs each
/// one as a move of the whole Biscuit; this only decides which, and when.
public enum BiscuitRoamAction: String, CaseIterable, Sendable {
    /// Glides to a spot, looks around, glides home.
    case wander
    /// Bored: tips its head left and drifts left, tips right and drifts right, a few times, then stops
    /// and wobbles to keep its balance.
    case sway
    /// Glides fast from one end to the other and back, then huffs.
    case pace
    /// Glides to an end and leans toward the tab there.
    case peekLeft, peekRight
    /// Rolls across like a ball.
    case roll
    /// Runs into an end of its patch, squashes on it and bounces back, dazed.
    case bump
    /// Settles on the bar's bottom edge, flattened, and stays down.
    case lieDown
    /// Lying down turns into sleep.
    case doze
}

/// Seeded and deterministic, like the behavior scheduler. Every action left unanswered stretches the wait
/// for the next one, and after a few Biscuit gets bored and lies down; once down, it dozes off.
public struct BiscuitRoamPlanner: Sendable {
    public private(set) var unanswered = 0
    private var random: BiscuitBehaviorScheduler.Random

    /// Actions in a row with nobody answering before Biscuit gives up and lies down.
    public static let boredAfter = 3

    public init(seed: UInt64) {
        random = .init(state: seed ^ 0x6A09E667F3BCC908)
    }

    /// Seconds to wait before the next action.
    public mutating func wait(liveliness: BiscuitLiveliness) -> Double {
        random.value(40...100) * liveliness.pace * min(3, 1 + 0.5 * Double(unanswered))
    }

    /// The wearer did something: the waits shorten again and boredom starts over.
    public mutating func answered() { unanswered = 0 }

    /// The next action for the mood, or nil to stay put. `lying` is whether Biscuit is already down.
    public mutating func next(mood: BiscuitMood, lying: Bool) -> BiscuitRoamAction? {
        if lying { return .doze }
        let pool = Self.pool(for: mood)
        defer { unanswered += 1 }
        if mood == .sleepy || mood == .overwhelmed { return .lieDown }
        if pool.isEmpty { return nil }
        if unanswered >= Self.boredAfter { return .lieDown }
        return pool[min(pool.count - 1, Int(random.unit() * Double(pool.count)))]
    }

    /// What suits each mood. Moods the app plays out itself, sleep, and listening keep still.
    static func pool(for mood: BiscuitMood) -> [BiscuitRoamAction] {
        switch mood {
        case .happy, .delighted, .radiant, .playful, .affectionate, .surprised:
            [.wander, .sway, .roll, .bump, .peekLeft, .peekRight]
        case .curious: [.peekLeft, .peekRight, .wander]
        case .skeptical, .opinionated, .confident, .proud: [.wander, .sway, .peekLeft, .peekRight]
        case .worried, .annoyed: [.pace]
        case .calm, .neutral: [.wander, .sway, .peekLeft, .peekRight]
        case .sad, .embarrassed: [.wander]
        case .sleepy, .overwhelmed: [.lieDown]
        case .asleep, .angry, .focused, .scared, .listening: []
        }
    }
}
