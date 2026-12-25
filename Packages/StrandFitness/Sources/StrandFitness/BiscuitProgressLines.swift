import Foundation

/// Which progression line Biscuit says, and when (trophies plan U-B, U13a). Pure: the app fills in the words and
/// keeps `State`.
///
/// Two slots a day. The tempting slot holds one of: the morning prize (the nearest trophy and its cost, once the
/// morning reveal is done), a tease while a chest waits, or a tempt when the chase is on its last step. The streak
/// slot holds the evening push while the run is at risk, or the kind line after a break. Three dismissals in a row
/// and Biscuit stays quiet for three days. Never a weight trophy; on a red or ill day no training trophy
/// (`ProgressTalk`).
public enum BiscuitProgressLines {
    public enum Kind: String, Sendable {
        case prize, chest, tempt, streakAtRisk, comeback
    }

    public struct Line: Equatable, Sendable {
        public let kind: Kind
        /// The trophy a prize or a tempt names.
        public let trophy: TrophyProgress?
        /// The chest waiting (tease), or the chest the next tier pays (prize).
        public let chest: RewardChest.Tier?
        public let streak: Int
        public let best: Int

        public init(kind: Kind, trophy: TrophyProgress?, chest: RewardChest.Tier?, streak: Int, best: Int) {
            self.kind = kind; self.trophy = trophy; self.chest = chest; self.streak = streak; self.best = best
        }

        public var isStreak: Bool { kind == .streakAtRisk || kind == .comeback }
    }

    public struct Inputs: Sendable {
        public var now: Date
        public var trophies: [TrophyProgress]
        public var pinned: String?
        public var waiting: [RewardChest.Tier]
        public var streak: Int
        public var best: Int
        /// The run ends tonight unless the band goes on.
        public var atRisk: Bool
        /// A red Charge, an illness signal or a pause (`ProgressTalk.isRestDay`).
        public var restDay: Bool

        public init(now: Date, trophies: [TrophyProgress], pinned: String?, waiting: [RewardChest.Tier], streak: Int, best: Int,
                    atRisk: Bool, restDay: Bool) {
            self.now = now; self.trophies = trophies; self.pinned = pinned; self.waiting = waiting
            self.streak = streak; self.best = best; self.atRisk = atRisk; self.restDay = restDay
        }
    }

    /// What has been said: the day each slot was last used, and the run of dismissals.
    public struct State: Codable, Equatable, Sendable {
        public var temptingDay: String?
        public var streakDay: String?
        public var dismissedInRow = 0
        public var quietUntil: Date?
        public init() {}
    }

    public static let dismissalsToQuiet = 3
    public static let quietDays = 3
    /// The at-risk push starts at this hour (U13a).
    public static let atRiskHour = 18
    /// The morning prize ends at this hour.
    public static let morningEnds = 12

    public static func pick(_ i: Inputs, state: State, calendar cal: Calendar) -> Line? {
        if let quiet = state.quietUntil, i.now < quiet { return nil }
        let hour = cal.component(.hour, from: i.now)
        guard (6..<23).contains(hour) else { return nil }
        let today = dayKey(i.now, cal)
        if state.streakDay != today {
            if i.atRisk, i.streak > 0, hour >= atRiskHour {
                return Line(kind: .streakAtRisk, trophy: nil, chest: nil, streak: i.streak, best: i.best)
            }
            if i.streak <= 1, i.best > max(1, i.streak) {
                return Line(kind: .comeback, trophy: nil, chest: nil, streak: i.streak, best: i.best)
            }
        }
        guard state.temptingDay != today else { return nil }
        let chase = ProgressTalk.chase(i.trophies, pinned: i.pinned, restDay: i.restDay)
        if hour < morningEnds, let chase, chase.next != nil {
            return Line(kind: .prize, trophy: chase, chest: ProgressRules.chest(forTier: chase.tier + 1, of: chase.trophy),
                        streak: i.streak, best: i.best)
        }
        if let biggest = i.waiting.max() {
            return Line(kind: .chest, trophy: nil, chest: biggest, streak: i.streak, best: i.best)
        }
        if let chase, ProgressTalk.isNear(chase) {
            return Line(kind: .tempt, trophy: chase, chest: nil, streak: i.streak, best: i.best)
        }
        return nil
    }

    /// The line was shown: its slot is used for the day.
    public static func shown(_ line: Line, state: inout State, now: Date, calendar cal: Calendar) {
        if line.isStreak { state.streakDay = dayKey(now, cal) } else { state.temptingDay = dayKey(now, cal) }
    }

    /// The wearer tapped the line away. The third in a row starts three quiet days.
    public static func dismissed(state: inout State, now: Date, calendar cal: Calendar) {
        state.dismissedInRow += 1
        guard state.dismissedInRow >= dismissalsToQuiet else { return }
        state.dismissedInRow = 0
        state.quietUntil = cal.date(byAdding: .day, value: quietDays, to: cal.startOfDay(for: now))
    }

    /// The line ran its time without a tap: the run of dismissals ends.
    public static func lapsed(state: inout State) {
        state.dismissedInRow = 0
    }

    static func dayKey(_ d: Date, _ cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}
