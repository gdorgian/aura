import Foundation
import StrandAnalytics

// MARK: - The weekly check-in
//
// Every Monday the diet plan looks back at the week before. It says whether the weight
// trend kept the plan's pace, and why not when it did not, because the two causes need opposite answers:
//
// - The calories eaten were off the goal: the plan was not followed, so the goal stays and the check-in says
//   by how much and on how many days.
// - The calories eaten were on the goal and the weight still moved off pace: the burn the goal rests on is off,
//   so the check-in offers to move the goal, by at most 150 kcal a week, never under 1,200 kcal a day, and
//   only with the wearer's yes.
//
// It holds the offer back when the week cannot tell the two apart: the plan's first two weeks (water weight),
// a diet-break week, fewer than three weigh-ins or five fully logged days, and while maintenance already rests
// on food against weight (`MaintenanceModel`, past its first guess), so the two never move the goal twice.
//
// "On pace" is within 0.1 kg a week of the plan: Aura's choice, not a published threshold.

enum WeeklyCheckIn {

    /// One day of the week looked back on.
    struct Day: Equatable {
        var day: String
        /// kcal eaten; nil when the day was not fully logged (fewer than two foods, or under 800 kcal).
        var eaten: Double?
        var protein: Double?
        var carbs: Double?
        var fat: Double?
        /// The day's calorie goal, and whether it was a diet break.
        var goal: Double
        var isBreak = false
    }

    struct Input: Equatable {
        var aim: NutritionGoals.Aim
        /// The plan's pace as a share of body weight a week.
        var paceFraction: Double?
        var weightKg: Double
        /// The smoothed weight trend's rate, kg a week (negative = losing); nil until it can be fitted.
        var trendKgPerWeek: Double?
        var weighIns: Int
        var days: [Day]
        /// Days since the plan started.
        var planDays: Int?
        /// Whether maintenance already rests on food against weight (past its first guess).
        var logCheckActive: Bool
        /// Today's goal, for the floor.
        var goalKcal: Double
        var proteinTarget: Double
        var carbTarget: Double
        var fatTarget: Double
        var eating: NutritionGoals.Eating
    }

    /// Against the plan's pace while losing or gaining; holding, losing or gaining while keeping or recomposing.
    enum Verdict: Equatable { case onPace, slower, faster, holding, losing, gaining, unknown }

    enum Nudge: Equatable {
        case overGoal(avg: Int, days: Int)
        case underGoal(avg: Int, days: Int)
        case weighIns(count: Int)
        case logging(days: Int)
        case protein(avg: Int, target: Int, days: Int)
        case carbs(avg: Int, target: Int, days: Int)
        case fat(avg: Int, target: Int, days: Int)

        /// The one action it offers.
        enum Action { case addFood, logWeight }
        var action: Action {
            if case .weighIns = self { return .logWeight }
            return .addFood
        }
    }

    struct Result: Equatable {
        var verdict: Verdict
        var plannedKgPerWeek: Double?
        var trendKgPerWeek: Double?
        /// The goal change offered, kcal (negative lowers it); nil when none is due.
        var offer: Double?
        /// Why no offer was made though the pace was off, for the card to say.
        var heldBecause: String?
        var nudges: [Nudge]
    }

    static let paceTolerance = 0.1
    static let maxStep = 150.0
    static let minStep = 50.0
    static let minWeighIns = 3
    static let minLoggedDays = 5
    static let settleDays = 14
    /// Eaten within this of the goal on average counts as following it.
    static let adherenceBand = 100.0

    static func review(_ x: Input) -> Result {
        let logged = x.days.filter { $0.eaten != nil }
        let planned: Double? = {
            guard let pace = x.paceFraction else { return nil }
            switch x.aim {
            case .lose: return -pace * x.weightKg
            case .gain: return pace * x.weightKg
            case .keep, .recomp: return 0
            }
        }()

        var verdict = Verdict.unknown
        if let trend = x.trendKgPerWeek, let planned {
            if x.aim == .keep || x.aim == .recomp {
                verdict = abs(trend) <= paceTolerance ? .holding : (trend < 0 ? .losing : .gaining)
            } else {
                let toward = x.aim == .lose ? -1.0 : 1.0
                let gap = (trend - planned) * toward          // positive = further along than planned
                verdict = abs(gap) <= paceTolerance ? .onPace : (gap > 0 ? .faster : .slower)
            }
        }

        // How the eating went against the goal, day by day.
        let diffs = logged.compactMap { d in d.eaten.map { $0 - d.goal } }
        let meanDiff = diffs.isEmpty ? 0 : diffs.reduce(0, +) / Double(diffs.count)
        let overDays = diffs.filter { $0 > adherenceBand }.count
        let underDays = diffs.filter { $0 < -adherenceBand }.count
        let followed = !diffs.isEmpty && abs(meanDiff) <= adherenceBand

        var nudges: [Nudge] = []
        if meanDiff > adherenceBand { nudges.append(.overGoal(avg: Int(meanDiff.rounded()), days: overDays)) }
        if meanDiff < -adherenceBand { nudges.append(.underGoal(avg: Int((-meanDiff).rounded()), days: underDays)) }
        if x.weighIns < minWeighIns { nudges.append(.weighIns(count: x.weighIns)) }
        if logged.count < minLoggedDays { nudges.append(.logging(days: logged.count)) }
        let proteins = logged.compactMap(\.protein)
        let shortProtein = proteins.filter { $0 < x.proteinTarget * 0.9 }.count
        if x.proteinTarget > 0, shortProtein >= 4 {
            nudges.append(.protein(avg: Int((proteins.reduce(0, +) / Double(proteins.count)).rounded()),
                                   target: Int(x.proteinTarget), days: shortProtein))
        }
        switch x.eating {
        case .lowCarb, .keto:
            let carbs = logged.compactMap(\.carbs)
            let over = carbs.filter { $0 > x.carbTarget * 1.2 }.count
            if x.carbTarget > 0, over >= 4 {
                nudges.append(.carbs(avg: Int((carbs.reduce(0, +) / Double(carbs.count)).rounded()), target: Int(x.carbTarget), days: over))
            }
        case .lowFat:
            let fats = logged.compactMap(\.fat)
            let over = fats.filter { $0 > x.fatTarget * 1.2 }.count
            if x.fatTarget > 0, over >= 4 {
                nudges.append(.fat(avg: Int((fats.reduce(0, +) / Double(fats.count)).rounded()), target: Int(x.fatTarget), days: over))
            }
        case .balanced: break
        }

        // The goal change: only when the week can say the burn is off.
        var offer: Double?
        var held: String?
        if (verdict == .slower || verdict == .faster), x.aim == .lose || x.aim == .gain, let trend = x.trendKgPerWeek, let planned {
            if (x.planDays ?? 0) < settleDays {
                held = String(localized: "The first two weeks are mostly water, so the goal stays.")
            } else if x.days.contains(where: \.isBreak) {
                held = String(localized: "Last week had a diet break, so the goal stays.")
            } else if x.weighIns < minWeighIns || logged.count < minLoggedDays {
                held = String(localized: "Too few weigh-ins or logged days to tell why, so the goal stays.")
            } else if !followed {
                held = meanDiff > 0 ? String(localized: "You ate above your goal, so the goal stays.")
                                    : String(localized: "You ate below your goal, so the goal stays.")
            } else if x.logCheckActive {
                held = String(localized: "Your food log and weight are already correcting the goal.")
            } else {
                // The kcal a day the gap stands for, capped, toward the plan.
                let need = (planned - trend) * WeightPlanForecast.kcalPerKg / 7
                var step = max(-maxStep, min(maxStep, need))
                step = (step / 10).rounded() * 10
                if step < 0, x.goalKcal + step < WeightPlanForecast.minimumIntake {
                    step = min(0, WeightPlanForecast.minimumIntake - x.goalKcal)
                }
                if abs(step) >= minStep { offer = step }
                else if step < 0 { held = String(localized: "Your goal is at the 1,200 kcal floor, so it stays.") }
            }
        }
        return Result(verdict: verdict, plannedKgPerWeek: planned, trendKgPerWeek: x.trendKgPerWeek,
                      offer: offer, heldBecause: held, nudges: Array(nudges.prefix(3)))
    }
}
