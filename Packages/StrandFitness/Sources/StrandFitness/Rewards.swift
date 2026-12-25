import Foundation

/// A chest, earned for something done (a streak rung, a trophy tier, all three quests)
/// and opened for one reward. What is inside is not known until it opens — the variable reward —
/// but a chest is never bought and never empty, and a bigger chest only means better odds.
public struct RewardChest: Codable, Equatable, Identifiable, Sendable {
    public enum Tier: Int, Codable, CaseIterable, Comparable, Sendable {
        case common, rare, epic, legendary
        public static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
    }

    /// Stable per achievement ("cp-…", "ch-…", "pw-…"), so the same thing never pays twice.
    public var id: String
    public var tier: Tier
    /// What it was for, in words.
    public var reason: String
    public var earnedAt: Date
    public var openedAt: Date?
    public var reward: Reward?

    public init(id: String, tier: Tier, reason: String, earnedAt: Date) {
        self.id = id; self.tier = tier; self.reason = reason; self.earnedAt = earnedAt
    }

}

public enum Reward: Codable, Equatable, Sendable {
    /// Streak freezes added to the bank.
    case freeze(Int)
    /// A collectible, by id (a flame colour).
    case item(String)
}

/// One collectible in the catalogue, with how rare it is.
public struct RewardItem: Equatable, Sendable {
    public let id: String
    public let rarity: RewardChest.Tier
    public init(id: String, rarity: RewardChest.Tier) { self.id = id; self.rarity = rarity }
}

public enum ChestRoll {
    /// Most freezes the bank holds; past it a chest pays an item instead.
    public static let freezeCap = 2
    /// Weights per rarity (common, rare, epic, legendary) for each tier of chest. Costly:
    /// a legendary look is a rare event even from a rare chest.
    public static let weights: [[Double]] = [[80, 18, 2, 0], [40, 48, 11, 1], [0, 50, 42, 8], [0, 0, 60, 40]]
    /// The chance, per chest tier, that a chest holds a freeze while the bank has room.
    public static let freezeOdds: [Double] = [0.3, 0.3, 0.35, 0.3]
    /// Bad-luck protection: after this many chests in a row without a new look, the next one is a look.
    public static let dryLimit = 4

    /// What a chest holds, decided from its id so the same chest always opens the same way.
    /// Freezes are likelier when the bank has room; otherwise an item not yet owned, its rarity drawn
    /// from the tier's odds (a rarity already complete falls to the nearest one with something left).
    /// With everything owned it is a freeze, whatever the bank holds. The first streak chest is a freeze
    /// while the bank has room; after `dryLimit` chests without a look (`dry`, from `dryRun`) the next is a look.
    public static func roll(_ chest: RewardChest, catalog: [RewardItem], owned: Set<String>, freezesHeld: Int,
                            dry: Int = 0) -> Reward {
        var rng = SplitMix64(seed: stableHash(chest.id))
        let room = freezesHeld < freezeCap
        if room, chest.id == ProgressRules.firstStreakChestId { return .freeze(1) }
        let freezeCount = chest.tier >= .epic ? 2 : 1
        if room, dry < dryLimit, rng.unit() < freezeOdds[chest.tier.rawValue] { return .freeze(min(freezeCount, freezeCap - freezesHeld)) }

        let unowned = catalog.filter { !owned.contains($0.id) }
        guard !unowned.isEmpty else { return .freeze(freezeCount) }
        let w = weights[chest.tier.rawValue]
        var pick = rng.unit() * w.reduce(0, +)
        var rarity = RewardChest.Tier.legendary
        for t in RewardChest.Tier.allCases {
            if pick < w[t.rawValue] { rarity = t; break }
            pick -= w[t.rawValue]
        }
        // Nearest rarity with something left, preferring the rarer side.
        let order = RewardChest.Tier.allCases.sorted {
            let da = abs($0.rawValue - rarity.rawValue), db = abs($1.rawValue - rarity.rawValue)
            return da == db ? $0 > $1 : da < db
        }
        for t in order {
            let pool = unowned.filter { $0.rarity == t }
            if !pool.isEmpty { return .item(pool[Int(rng.unit() * Double(pool.count)) % pool.count].id) }
        }
        return .freeze(freezeCount)
    }

    /// Opened chests since the last one that held a look, in the order they were opened.
    public static func dryRun(_ chests: [RewardChest]) -> Int {
        let opened = chests.filter { $0.openedAt != nil }.sorted { ($0.openedAt ?? .distantPast) < ($1.openedAt ?? .distantPast) }
        return opened.reversed().prefix { if case .item = $0.reward { false } else { true } }.count
    }

    /// FNV-1a over the UTF-8 bytes: stable across launches, unlike `hashValue`.
    static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }
}

/// The chest nobody is told about: a week of low mornings in which the wearer still trained. It pays
/// for carrying on through a rough patch, never for load, so it cannot reward overreaching.
public enum SurpriseChest {
    /// Low mornings that make a week hard.
    static let lowMornings = 3

    public static func isHardWeek(_ week: DateInterval, lowRecovery: Set<Date>, sessions: [PeriodGoal.Session]) -> Bool {
        lowRecovery.filter { week.contains($0) }.count >= lowMornings && sessions.contains { week.contains($0.start) }
    }

}

struct SplitMix64 {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// 0 ..< 1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
