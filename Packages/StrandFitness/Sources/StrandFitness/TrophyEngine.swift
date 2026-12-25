import Foundation

/// One thing that moves a trophy: a session, a night, a record, or a new best of a running value.
public struct TrophyEvent: Equatable, Sendable, Codable {
    public let date: Date
    public let amount: Double
    /// What the event belongs to for a per-group cap (a session id); nil otherwise.
    public let group: String?

    public init(date: Date, amount: Double = 1, group: String? = nil) {
        self.date = date; self.amount = amount; self.group = group
    }
}

/// Where one trophy stands.
public struct TrophyProgress: Equatable, Sendable, Identifiable {
    public let trophy: Trophy
    public let value: Double
    /// When each tier was crossed, Tier I first; its count is the tier held (0 before Tier I).
    public let crossed: [Date]
    /// The first event that counted, so a tier can say what it cost ("1 y 11 mo").
    public var started: Date? = nil

    /// Each step crossed on the way to a tier, oldest first (tiered trophies only).
    public let steps: [ProgressStep]

    public init(trophy: Trophy, value: Double, crossed: [Date], started: Date? = nil, steps: [ProgressStep] = []) {
        self.trophy = trophy; self.value = value; self.crossed = crossed; self.started = started; self.steps = steps
    }

    /// Each gap between two tiers (and from nothing to Tier I) is cut into this many equal steps; the last is the
    /// tier itself.
    public static let stepsPerTier = 4

    public var id: String { trophy.id }
    public var tier: Int { crossed.count }
    /// Steps done toward the next tier, 0–3; 0 once the top tier is held.
    public var step: Int {
        guard trophy.isTiered, let next else { return 0 }
        let from = tier == 0 ? 0 : trophy.thresholds[tier - 1]
        let done = Int(((value - from) / (next - from) * Double(Self.stepsPerTier) + 1e-9).rounded(.down))
        return min(Self.stepsPerTier - 1, max(0, done))
    }
    /// The amount the next tier needs; nil once the top tier is held.
    public var next: Double? { tier < trophy.thresholds.count ? trophy.thresholds[tier] : nil }
    /// The share of the way to the next tier, 0…1; nil once the top tier is held.
    public var toNext: Double? { next.map { min(1, value / $0) } }
    /// Award ids held, "iron-diary.1" …, with the date each was crossed.
    public var awards: [ProgressAward] {
        crossed.enumerated().map { ProgressAward(id: trophy.awardId(tier: $0.offset + 1), date: $0.element) }
    }
}

/// A step crossed on the way to a tier: a small banner, never a chest or a full-screen moment.
public struct ProgressStep: Equatable, Sendable {
    public let trophy: String
    /// The tier the step leads to, 1-based.
    public let tier: Int
    /// 1–3.
    public let step: Int
    public let date: Date
    public init(trophy: String, tier: Int, step: Int, date: Date) {
        self.trophy = trophy; self.tier = tier; self.step = step; self.date = date
    }
    /// "show-up.2.3": the third step toward Tier II.
    public var id: String { "\(trophy).\(tier).\(step)" }
}

/// One award (a trophy tier, a time key) with the date it was earned.
public struct ProgressAward: Equatable, Sendable {
    public let id: String
    public let date: Date
    public init(id: String, date: Date) { self.id = id; self.date = date }
}

/// Turns dated events into tiers with the date each was crossed. Pure: the same events always give the same
/// dates, so a backfilled tier keeps its real date ("Earned 14 Mar 2025").
public enum TrophyEngine {

    /// Progress for every trophy in `catalog` that has events, then each season medal earned. A trophy with no input
    /// at all is left out (its data source is missing for this wearer), not shown as locked forever.
    public static func evaluate(_ events: [String: [TrophyEvent]], catalog: [Trophy] = TrophyCatalog.all,
                                calendar cal: Calendar) -> [TrophyProgress] {
        let seasons = events.keys.compactMap(SeasonMedal.trophy).sorted { $0.id < $1.id }
        return (catalog + seasons).compactMap { t in events[t.id].map { progress(t, events: $0, calendar: cal) } }
    }

    public static func progress(_ t: Trophy, events: [TrophyEvent], calendar cal: Calendar) -> TrophyProgress {
        var value = 0.0
        var crossed: [Date] = []
        var steps: [ProgressStep] = []
        var used: [String: Double] = [:]
        var started: Date?
        let n = TrophyProgress.stepsPerTier
        /// The step marks between tiers, in order: (tier, step, amount).
        let marks: [(tier: Int, step: Int, at: Double)] = t.isTiered ? t.thresholds.indices.flatMap { i in
            let from = i == 0 ? 0 : t.thresholds[i - 1]
            return (1..<n).map { k in (i + 1, k, from + (t.thresholds[i] - from) * Double(k) / Double(n)) }
        } : []
        for e in events.sorted(by: { $0.date < $1.date }) {
            var amount = t.measure == .count ? 1 : e.amount
            if let (bucket, limit) = bucket(t.cap, e, cal) {
                amount = min(amount, max(0, limit - used[bucket, default: 0]))
                used[bucket, default: 0] += amount
            }
            guard amount > 0 else { continue }
            if started == nil { started = e.date }
            value = t.measure == .best ? max(value, amount) : value + amount
            while crossed.count < t.thresholds.count, value >= t.thresholds[crossed.count] - 1e-9 {
                crossed.append(e.date)
            }
            while steps.count < marks.count, value >= marks[steps.count].at - 1e-9 {
                let m = marks[steps.count]
                steps.append(ProgressStep(trophy: t.id, tier: m.tier, step: m.step, date: e.date))
            }
        }
        return TrophyProgress(trophy: t, value: value, crossed: crossed, started: started, steps: steps)
    }

    private static func bucket(_ cap: Trophy.Cap, _ e: TrophyEvent, _ cal: Calendar) -> (String, Double)? {
        switch cap {
        case .none:
            return nil
        case let .perDay(n):
            return ("\(Int(cal.startOfDay(for: e.date).timeIntervalSince1970))", n)
        case let .perWeek(n):
            let w = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: e.date)
            return ("\(w.yearForWeekOfYear ?? 0)-\(w.weekOfYear ?? 0)", n)
        case let .perGroup(n):
            return e.group.map { ($0, n) }
        }
    }
}

/// The one trophy Next up follows: the wearer's pick while it still has a tier to earn, otherwise the tiered trophy
/// closest to its next tier. Rare trophies stay hidden and Firsts are not a chase.
public enum TrophyChase {
    public static func pick(_ trophies: [TrophyProgress], pinned: String?) -> TrophyProgress? {
        if let pinned, let p = trophies.first(where: { $0.id == pinned }), p.next != nil { return p }
        return trophies.filter { $0.trophy.isTiered && $0.toNext != nil }
            .max { ($0.toNext ?? 0, $1.trophy.id) < ($1.toNext ?? 0, $0.trophy.id) }
    }
}
