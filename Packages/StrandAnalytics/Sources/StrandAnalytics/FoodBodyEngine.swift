import Foundation

// FoodBodyEngine.swift — do the wearer's eating habits line up with their nights?
//
// Pure, deterministic, DB-free. For each logged food day D it asks a few yes/no questions (a late meal,
// caffeine after 2 pm, alcohol, a high-protein day, eating over the goal, a high-fibre day, sweet food after
// 6 pm, reaching the water goal) and hands them to the one effect engine (`PersonalInsights.find`) against
// the night that follows: the outcome keyed on wake day D+1.
//
// It is the engine's rule throughout: the next morning, adjusted for the morning before, the day's strain
// and weekends, one Benjamini–Hochberg family (8 habits × 3 outcomes), |d| ≥ 0.3.
//
// Honesty: only fully logged days count, on both sides. A day with one snack logged is not a "no late
// meal" day, it is an unknown day. The food cards show only clear findings (10 days a side): they have no
// place for an early sign. These are associations, never causes.

public struct FoodDayFacts: Equatable, Sendable {
    public let day: String
    public let kcal: Double
    public let protein: Double
    public let fiber: Double
    public let alcohol: Double
    /// Caffeine taken at or after 14:00 local, in mg; nil when a late dose is unknown.
    public let lateCaffeineMg: Double?
    /// When the last food of the day was eaten (unix seconds), if any had a time.
    public let lastMealTs: Int?
    /// When the main sleep that followed began (unix seconds), if the strap saw it.
    public let bedTs: Int?
    /// Number of foods logged.
    public let entries: Int
    /// Added sugar from foods eaten at or after 18:00 local, in g.
    public let lateSugarG: Double
    /// Water logged that day in ml, nil when the wearer logged none (an unknown day, not a dry one).
    public let waterMl: Double?
    /// The wearer's water goal in ml.
    public let waterGoalMl: Double
    /// The calorie goal in effect that day; nil when it is not known, and then the day is not judged against one.
    public let kcalGoal: Double?

    public init(day: String, kcal: Double, protein: Double, fiber: Double, alcohol: Double, lateCaffeineMg: Double?,
                lastMealTs: Int?, bedTs: Int?, entries: Int, lateSugarG: Double = 0, waterMl: Double? = nil,
                waterGoalMl: Double = 2500, kcalGoal: Double? = nil) {
        self.day = day
        self.kcal = kcal
        self.protein = protein
        self.fiber = fiber
        self.alcohol = alcohol
        self.lateCaffeineMg = lateCaffeineMg
        self.lastMealTs = lastMealTs
        self.bedTs = bedTs
        self.entries = entries
        self.lateSugarG = lateSugarG
        self.waterMl = waterMl
        self.waterGoalMl = waterGoalMl
        self.kcalGoal = kcalGoal
    }
}

public enum FoodHabit: String, CaseIterable, Sendable {
    case lateMeal, lateCaffeine, alcohol, highProtein, overGoal, highFiber, lateSugar, waterGoal

    public var title: String {
        switch self {
        case .lateMeal: return "Eating within 3 h of bed"
        case .lateCaffeine: return "Caffeine after 2 pm"
        case .alcohol: return "Alcohol"
        case .highProtein: return "High-protein days"
        case .overGoal: return "Eating over your goal"
        case .highFiber: return "High-fibre days"
        case .lateSugar: return "Sweet food after 6 pm"
        case .waterGoal: return "Reaching your water goal"
        }
    }

    /// Yes, no, or nil when the day cannot answer (no bedtime, no time on the last food).
    func answer(_ d: FoodDayFacts, kcalGoal: Double, weightKg: Double) -> Bool? {
        switch self {
        case .lateMeal:
            guard let last = d.lastMealTs, let bed = d.bedTs, bed > last else { return nil }
            return bed - last < 3 * 3600
        case .lateCaffeine:
            guard let mg = d.lateCaffeineMg else { return nil }
            return mg >= 50
        case .alcohol: return d.alcohol >= 14
        case .highProtein: return d.protein >= 1.6 * weightKg
        // Against the goal of that day, never today's: a goal changed later does not rewrite the past.
        case .overGoal:
            guard let goal = d.kcalGoal else { return nil }
            return d.kcal > goal * 1.15
        case .highFiber: return d.fiber >= 30
        // 15 g of added sugar is about a chocolate bar's worth.
        case .lateSugar: return d.lateSugarG >= 15
        // The Water page's own day hit (`HydrationEngine.dayHitShare` of the need), so both pages agree.
        case .waterGoal:
            guard let water = d.waterMl else { return nil }
            return HydrationEngine.dayHit(totalML: water, needML: Int(d.waterGoalMl.rounded()))
        }
    }
}

public enum FoodBodyOutcome: String, CaseIterable, Sendable {
    case sleep, hrv, recovery

    public var title: String {
        switch self {
        case .sleep: return "Sleep"
        case .hrv: return "HRV"
        case .recovery: return "Recovery"
        }
    }
}

public struct FoodBodyFinding: Equatable, Sendable {
    public let habit: FoodHabit
    public let outcome: FoodBodyOutcome
    /// The engine's finding: the adjusted difference, its interval and the days on each side.
    public let effect: PersonalInsight

    public init(habit: FoodHabit, outcome: FoodBodyOutcome, effect: PersonalInsight) {
        self.habit = habit
        self.outcome = outcome
        self.effect = effect
    }

    /// "38 min less sleep", "HRV 9% lower", "Recovery 6 points higher".
    public var change: String {
        let up = effect.delta > 0
        switch outcome {
        case .sleep:
            return "\(Int(abs(effect.delta).rounded())) min \(up ? "more" : "less") sleep"
        case .hrv:
            let pct = effect.meanWithout > 0 ? Int(abs(effect.delta / effect.meanWithout * 100).rounded()) : 0
            return "HRV \(pct)% \(up ? "higher" : "lower")"
        case .recovery:
            return "Recovery \(Int(abs(effect.delta).rounded())) points \(up ? "higher" : "lower")"
        }
    }

    /// More sleep, higher HRV or higher recovery is good for all three.
    public var isGood: Bool { effect.delta > 0 }
}

/// One habit's usable days: logged days with the night after measured, on each side.
public struct FoodHabitDays: Equatable, Sendable {
    public let habit: FoodHabit
    public let with: Int
    public let without: Int

    public init(habit: FoodHabit, with: Int, without: Int) {
        self.habit = habit
        self.with = with
        self.without = without
    }

    /// Enough days on both sides for a clear finding.
    public var isReady: Bool { min(with, without) >= PersonalInsights.minPairs }
}

public struct FoodBodyReport: Equatable, Sendable {
    /// Fully logged days in the window.
    public let loggedDays: Int
    /// Logged days that also have the following night measured.
    public let pairedDays: Int
    public let findings: [FoodBodyFinding]
    /// Each habit's usable days.
    public let usable: [FoodHabitDays]

    public init(loggedDays: Int, pairedDays: Int, findings: [FoodBodyFinding], usable: [FoodHabitDays] = []) {
        self.loggedDays = loggedDays
        self.pairedDays = pairedDays
        self.findings = findings
        self.usable = usable
    }

    public var isLearning: Bool { pairedDays < FoodBodyEngine.daysNeeded }

    /// "Nothing moves your nights" is true only once every habit had the days for a clear finding.
    public var canSayNothing: Bool { findings.isEmpty && !usable.isEmpty && usable.allSatisfy(\.isReady) }

    /// One habit's usable days, if any were counted.
    public func usable(_ habit: FoodHabit) -> FoodHabitDays? { usable.first { $0.habit == habit } }

    public static let empty = FoodBodyReport(loggedDays: 0, pairedDays: 0, findings: [])
}

public enum FoodBodyEngine {
    /// Paired days before anything is said.
    public static let daysNeeded = 14

    /// A day counts as logged when it has at least two foods and half the goal's energy.
    public static func isLogged(_ d: FoodDayFacts, kcalGoal: Double) -> Bool {
        d.entries >= 2 && d.kcal >= max(800, kcalGoal * 0.5)
    }

    /// - Parameters:
    ///   - outcomes: each outcome keyed by WAKE day: the night after food day D is under D+1.
    ///   - strainByDay: the day's strain, for the engine's adjustment.
    ///   - excludedDays: sick and travel days, on neither side.
    public static func report(days: [FoodDayFacts], outcomes: [FoodBodyOutcome: [String: Double]],
                              strainByDay: [String: Double] = [:], excludedDays: Set<String> = [],
                              kcalGoal: Double, weightKg: Double) -> FoodBodyReport {
        let logged = days.filter { isLogged($0, kcalGoal: $0.kcalGoal ?? kcalGoal) }
        func measured(_ day: String) -> Bool {
            guard let next = CorrelationEngine.shiftDay(day, by: 1) else { return false }
            return outcomes.values.contains { $0[next] != nil }
        }
        let paired = logged.filter { measured($0.day) }.count

        let inputs: [InsightInput] = FoodHabit.allCases.map { habit in
            var yes = Set<String>(), no = Set<String>()
            for d in logged {
                switch habit.answer(d, kcalGoal: kcalGoal, weightKg: weightKg) {
                case true?: yes.insert(d.day)
                case false?: no.insert(d.day)
                case nil: break
                }
            }
            return InsightInput(name: habit.rawValue, withDays: yes, controlDays: no)
        }
        // Usable days: measured the night after, neither the day nor that morning left out.
        let usable = inputs.compactMap { input -> FoodHabitDays? in
            guard let habit = FoodHabit(rawValue: input.name) else { return nil }
            func count(_ days: Set<String>) -> Int {
                days.filter { d in
                    measured(d) && !excludedDays.contains(d)
                        && !(CorrelationEngine.shiftDay(d, by: 1).map(excludedDays.contains) ?? false)
                }.count
            }
            return FoodHabitDays(habit: habit, with: count(input.withDays), without: count(input.controlDays))
        }
        guard paired >= daysNeeded else {
            return FoodBodyReport(loggedDays: logged.count, pairedDays: paired, findings: [], usable: usable)
        }

        let series = FoodBodyOutcome.allCases.map {
            InsightOutcome(name: $0.rawValue, unit: "", byDay: outcomes[$0] ?? [:], higherIsBetter: true)
        }
        let found = PersonalInsights.find(inputs: inputs, outcomes: series, strainByDay: strainByDay,
                                          excludedDays: excludedDays, limit: .max).findings
        // One line per habit: its strongest clear outcome (the engine lists the strongest first).
        var seen = Set<FoodHabit>()
        let best = found.compactMap { f -> FoodBodyFinding? in
            guard f.level == .clear, let habit = FoodHabit(rawValue: f.input),
                  let outcome = FoodBodyOutcome(rawValue: f.outcome), seen.insert(habit).inserted else { return nil }
            return FoodBodyFinding(habit: habit, outcome: outcome, effect: f)
        }
        return FoodBodyReport(loggedDays: logged.count, pairedDays: paired, findings: best, usable: usable)
    }
}
