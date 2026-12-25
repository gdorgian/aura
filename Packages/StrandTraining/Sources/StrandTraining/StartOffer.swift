import Foundation

/// The one offer shown when a routine starts: rest while ill, a lighter comeback after a pause, a lighter
/// week when strength falls, or a lighter session today when the strap says the body is tired.
///
/// Every offer is a question. Nothing here changes a routine or a weight: the caller applies `Ease` to the
/// session that is starting only when the wearer accepts. An answered offer (either way) is remembered by
/// its `key` and is not asked again for the same trigger.
///
/// Days are whole local calendar days as plain numbers (day 0 is any fixed day); only differences count.
public enum StartOffer {

    // MARK: - The numbers, in one place

    public enum Numbers {
        /// A pause of this many days or more since the last strength session is a comeback.
        public static let pauseDays = 7
        /// The weight share taken off after a pause, by its length in days (lower bound, share). A longer pause
        /// takes more off. Conservative on purpose: strength is mostly kept over two weeks, so the first tier
        /// is small, and a two-month break starts well below the old weights.
        public static let comebackTiers: [(fromDays: Int, share: Double)] = [(56, 0.40), (28, 0.30), (14, 0.20), (7, 0.10)]
        /// Each session done since the pause gives this share back, so a 20 % comeback is 20 %, then 10 %,
        /// then the routine's own weights.
        public static let comebackStepBack = 0.10

        /// The lighter week: weights down this share, and one set fewer per exercise, for `lighterWeekDays`.
        public static let lighterWeekShare = 0.10
        public static let lighterWeekDays = 7
        /// The usual strength: this many days of sessions before the ones tested.
        public static let usualWindowDays = 42
        /// A lift needs this many sessions in the window to have a usual (a mean and a spread).
        public static let usualMinSessions = 4
        /// This many sessions in a row must fall below the usual.
        public static let fallingSessions = 3
        /// And each fall must be at least this share under the mean.
        public static let minimumFall = 0.02
        /// The lifts the rule watches: the ones done most often in the window.
        public static let mainLiftCount = 3

        /// Sleep debt counts for a night from this many minutes (the shared ledger's own floor for a debt).
        public static let debtFloorMin = 10.0
        /// This many nights in a row of debt.
        public static let debtNights = 3

        /// No exercise is cut below this many working sets.
        public static let minimumSets = 2
    }

    // MARK: - Offers

    public enum Kind: Equatable, Sendable {
        /// The illness signal is up: rest today.
        case rest
        /// Back after a pause: weights down by `share`.
        case comeback(share: Double, pauseDays: Int, sessionsBack: Int)
        /// Strength fell: a lighter week. `day` is 1 for the first offer, then the day of the week accepted.
        case lighterWeek(day: Int)
        /// The strap says tired today: one set fewer, sets stopped well short of failure.
        case lighterToday([TodayReason])

        /// What accepting does to the session that starts. Nil for rest, which ends it instead.
        public var ease: Ease? {
            switch self {
            case .rest: return nil
            case .comeback(let share, _, _): return Ease(weightShare: share, oneSetFewer: false)
            case .lighterWeek: return Ease(weightShare: Numbers.lighterWeekShare, oneSetFewer: true)
            case .lighterToday: return Ease(weightShare: 0, oneSetFewer: true)
            }
        }
    }

    public enum TodayReason: String, Equatable, Sendable {
        case lowCharge, sleepDebt, alcohol, stress
    }

    public struct Offer: Equatable, Sendable {
        public let kind: Kind
        /// The trigger's name, remembered once answered.
        public let key: String
    }

    /// How a lighter session differs from the routine. This session only.
    public struct Ease: Equatable, Sendable {
        public let weightShare: Double
        public let oneSetFewer: Bool
    }

    // MARK: - Inputs

    /// One earlier strength session for the lighter-week rule: its best estimated one-rep max per lift.
    /// Sessions that were made lighter on purpose are left out by the caller.
    public struct StrengthSession: Equatable, Sendable {
        public let id: String
        public let day: Int
        public let bestOneRepMaxKg: [String: Double]

        public init(id: String, day: Int, bestOneRepMaxKg: [String: Double]) {
            self.id = id; self.day = day; self.bestOneRepMaxKg = bestOneRepMaxKg
        }
    }

    public struct Strap: Equatable, Sendable {
        /// Today's Charge is in Aura's low band.
        public var lowCharge: Bool
        /// The sleep debt (minutes) of the last nights, oldest first, one per calendar day ending today; nil
        /// for a night with no reading.
        public var debtMinutes: [Double?]
        public var alcoholLastNight: Bool
        public var stressLogged: Bool

        public init(lowCharge: Bool = false, debtMinutes: [Double?] = [], alcoholLastNight: Bool = false,
                    stressLogged: Bool = false) {
            self.lowCharge = lowCharge; self.debtMinutes = debtMinutes
            self.alcoholLastNight = alcoholLastNight; self.stressLogged = stressLogged
        }
    }

    public struct Inputs: Equatable, Sendable {
        public var today: Int
        public var illnessUp: Bool
        /// Every earlier strength session's day, any order.
        public var sessionDays: [Int]
        /// Earlier sessions for the lighter-week rule.
        public var strength: [StrengthSession]
        public var weightLossGoal: Bool
        /// The first day of a lighter week the wearer accepted, if any.
        public var lighterWeekStart: Int?
        public var strap: Strap
        /// Keys of offers already answered.
        public var answered: Set<String>

        public init(today: Int, illnessUp: Bool = false, sessionDays: [Int] = [], strength: [StrengthSession] = [],
                    weightLossGoal: Bool = false, lighterWeekStart: Int? = nil, strap: Strap = Strap(),
                    answered: Set<String> = []) {
            self.today = today; self.illnessUp = illnessUp; self.sessionDays = sessionDays
            self.strength = strength; self.weightLossGoal = weightLossGoal
            self.lighterWeekStart = lighterWeekStart; self.strap = strap; self.answered = answered
        }
    }

    // MARK: - The choice

    /// The one offer to show, or nil. Order: rest or comeback, then the lighter week, then lighter today. The
    /// first trigger that is on and not yet answered wins. While the illness signal is up only the rest offer is
    /// ever shown, so nothing lighter stands in for the advice to rest.
    public static func choose(_ input: Inputs) -> Offer? {
        if input.illnessUp {
            let key = "rest-\(input.today)"
            return input.answered.contains(key) ? nil : Offer(kind: .rest, key: key)
        }
        let candidates = [comeback(input), lighterWeek(input), lighterToday(input)].compactMap { $0 }
        return candidates.first { !input.answered.contains($0.key) }
    }

    /// After a pause of `pauseDays` or more: the share by its length, less a step for each session done since.
    /// The pause is the newest gap of that length, between two sessions or up to today.
    public static func comeback(_ input: Inputs) -> Offer? {
        let days = Array(Set(input.sessionDays.filter { $0 <= input.today })).sorted()
        guard let last = days.last else { return nil }
        var gapStart: Int?, gapEnd = input.today, back = 0
        if input.today - last >= Numbers.pauseDays {
            gapStart = last
        } else {
            for index in stride(from: days.count - 1, to: 0, by: -1)
            where days[index] - days[index - 1] >= Numbers.pauseDays {
                gapStart = days[index - 1]; gapEnd = days[index]
                back = days.count - index
                break
            }
        }
        guard let gapStart else { return nil }
        let pause = gapEnd - gapStart
        guard let tier = Numbers.comebackTiers.first(where: { pause >= $0.fromDays }) else { return nil }
        let share = tier.share - Numbers.comebackStepBack * Double(back)
        guard share > 0.001 else { return nil }
        return Offer(kind: .comeback(share: (share * 100).rounded() / 100, pauseDays: pause, sessionsBack: back),
                     key: "comeback-\(gapStart)")
    }

    /// A lighter week already accepted keeps being offered, day by day, until it ends. A new one is offered when
    /// the main lifts fell three sessions in a row; never while the wearer is trying to lose weight.
    public static func lighterWeek(_ input: Inputs) -> Offer? {
        if let start = input.lighterWeekStart, (0..<Numbers.lighterWeekDays).contains(input.today - start) {
            let day = input.today - start + 1
            return Offer(kind: .lighterWeek(day: day), key: "week-day-\(input.today)")
        }
        guard !input.weightLossGoal, let newest = fallingStreak(input.strength) else { return nil }
        return Offer(kind: .lighterWeek(day: 1), key: "week-\(newest)")
    }

    /// The id of the newest session when the last `fallingSessions` sessions with a main lift each fell below
    /// the usual on every main lift they hold; nil otherwise.
    ///
    /// The usual of a lift is its session bests over the `usualWindowDays` before the oldest tested session:
    /// mean minus one standard deviation. A fall counts when the best is under that and at least `minimumFall`
    /// under the mean. The tested sessions are not part of their own usual.
    public static func fallingStreak(_ sessions: [StrengthSession]) -> String? {
        let ordered = sessions.filter { !$0.bestOneRepMaxKg.isEmpty }.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
        guard ordered.count > Numbers.fallingSessions else { return nil }
        let tested = Array(ordered.suffix(Numbers.fallingSessions))
        let firstDay = tested[0].day
        let window = ordered.dropLast(Numbers.fallingSessions)
            .filter { $0.day < firstDay && $0.day >= firstDay - Numbers.usualWindowDays }
        var values: [String: [Double]] = [:]
        for session in window { for (lift, kg) in session.bestOneRepMaxKg where kg > 0 { values[lift, default: []].append(kg) } }
        let main = values.filter { $0.value.count >= Numbers.usualMinSessions }
            .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
            .prefix(Numbers.mainLiftCount)
        guard !main.isEmpty else { return nil }
        var usual: [String: (mean: Double, floor: Double)] = [:]
        for (lift, kgs) in main {
            let mean = kgs.reduce(0, +) / Double(kgs.count)
            let sd = (kgs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(kgs.count - 1)).squareRoot()
            usual[lift] = (mean, mean - sd)
        }
        for session in tested {
            let held = session.bestOneRepMaxKg.filter { usual[$0.key] != nil }
            guard !held.isEmpty else { return nil }
            for (lift, kg) in held {
                guard let u = usual[lift], kg < u.floor, kg <= u.mean * (1 - Numbers.minimumFall) else { return nil }
            }
        }
        return tested.last?.id
    }

    /// Any of: low Charge, sleep debt three nights in a row, alcohol last night, stress logged.
    public static func lighterToday(_ input: Inputs) -> Offer? {
        let strap = input.strap
        var reasons: [TodayReason] = []
        if strap.lowCharge { reasons.append(.lowCharge) }
        let nights = strap.debtMinutes.suffix(Numbers.debtNights)
        if nights.count == Numbers.debtNights, nights.allSatisfy({ ($0 ?? 0) >= Numbers.debtFloorMin }) {
            reasons.append(.sleepDebt)
        }
        if strap.alcoholLastNight { reasons.append(.alcohol) }
        if strap.stressLogged { reasons.append(.stress) }
        guard !reasons.isEmpty else { return nil }
        return Offer(kind: .lighterToday(reasons), key: "today-\(input.today)")
    }

    // MARK: - Making a session lighter

    /// A weight `share` lighter, on the nearest `stepKg`, and always under the weight it came from. A weight
    /// too small to step down stays as it is; a share of 0 changes nothing.
    public static func easedWeight(_ kg: Double, share: Double, stepKg: Double) -> Double {
        guard share > 0, kg > 0, stepKg > 0 else { return kg }
        var next = (kg * (1 - share) / stepKg).rounded() * stepKg
        if next >= kg - 0.001 { next = kg - stepKg }
        return next > 0.001 ? next : kg
    }

    /// The working sets after one fewer, never below `minimumSets` (a line already under it is left alone).
    public static func easedSetCount(_ working: Int, oneSetFewer: Bool) -> Int {
        guard oneSetFewer, working > Numbers.minimumSets else { return working }
        return working - 1
    }

    /// A routine line made lighter: its planned sets (warm-ups untouched) and the count the session runs.
    /// `targetSets` counts warm-ups too, as a session does.
    public static func eased(_ routine: RoutineExercise, targetSets: Int, ease: Ease,
                             stepKg: Double) -> (routine: RoutineExercise, targetSets: Int) {
        var routine = routine
        let shown = Array(routine.sets.prefix(targetSets))
        let working = shown.filter { $0.phase == .work }.count
        var sets = targetSets
        if easedSetCount(working, oneSetFewer: ease.oneSetFewer) < working,
           let last = shown.lastIndex(where: { $0.phase == .work }) {
            routine.sets.remove(at: last)
            sets -= 1
        }
        for index in routine.sets.indices where routine.sets[index].phase == .work {
            if let kg = routine.sets[index].targetWeightKg {
                routine.sets[index].targetWeightKg = easedWeight(kg, share: ease.weightShare, stepKg: stepKg)
            }
        }
        return (routine, sets)
    }
}
