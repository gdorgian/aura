import Foundation
import WhoopStore
import StrandAnalytics

// MARK: - Nutrition goals
//
// The calorie goal starts from what the wearer actually burns: the average of the strap's measured daily
// totals over the last two weeks (Aura measures the day; most apps guess it from a formula). With fewer
// than five measured days it falls back to the formula (basal rate × 1.4, lightly active) and says so.
// The aim (lose, keep, gain) moves it by a fixed daily amount. Protein follows body weight; fibre, sodium
// and added sugar follow public guidance (US Dietary Guidelines 2020–2025, WHO 2015).

struct NutritionGoals: Codable, Equatable {
    /// Recomp: eat at maintenance with more protein, so weight holds while training changes what it is made of.
    enum Aim: String, Codable, CaseIterable { case lose, keep, gain, recomp }

    var aim: Aim = .keep
    /// kcal a day below (lose) or above (gain) maintenance, from saves before the pace became a share of body
    /// weight. Used only while `paceFraction` is nil.
    var pace: Double = 400
    /// The pace as a share of body weight a week (0.005 = 0.5 %); the day's kcal follow the day's weight
    /// (`WeightPlanForecast.dailyShift`). Nil on older saves.
    var paceFraction: Double?
    /// The goal weight, shared with Svea's body-weight goal (one goal weight). Nil = none.
    var goalWeightKg: Double?

    /// How the day's energy splits between carbohydrate and fat once protein is set.
    /// Definitions from the ADA consensus report (Evert et al., Diabetes Care 2019;42:731, Table 3): low
    /// carbohydrate is 26–45 % of energy; very low carbohydrate (keto) often aims at 20–50 g of non-fibre
    /// carbohydrate a day. Fat's band is the IOM's 20–35 % of energy (2005).
    enum Eating: String, Codable, CaseIterable {
        case balanced, lowFat, lowCarb, keto
    }
    /// Fasting, by the clock or by the day.
    /// - By the clock (`window16`, the raw value kept from when 16:8 was the only one): a daily fast of `fastHours`
    ///   (12 to 20), its eating window ending when the kitchen closes unless moved.
    /// - 5:2: two low days a week at 650 kcal (Harvie et al., Int J Obes 2011: about 2,710 kJ on 2 days a week);
    ///   the other five carry what the low days save, so the week's total is the plan's.
    enum Fasting: String, Codable, CaseIterable {
        case none, window16, fiveTwo
    }
    var eating: Eating?
    var fasting: Fasting?
    /// Where the eating window ends, minutes past midnight; nil = when the kitchen closes (3 h before bedtime).
    var windowEndMinute: Int?
    /// Hours of the daily fast under a clock plan (`window16`): 12, 14, 16, 18 or 20. Nil (older saves) = 16.
    var fastHours: Int?
    /// What breaks a fast. Nil = Clean.
    var fastBreak: FastLog.Rule?
    /// The 5:2 low days, as `Calendar` weekdays (1 = Sunday … 7 = Saturday).
    var lowDays: [Int]?
    /// The fasts by calendar the wearer keeps (`FastCalendar`'s raw value). Nil = none.
    var fastCalendar: String?
    /// Days Ramadan is moved by where it starts a day earlier (-1) or later (1). Nil = by the calendar.
    var ramadanShift: Int?

    /// Diet breaks while losing: weeks at maintenance between weeks of deficit.
    /// - 3 + 1: three weeks of deficit, one at maintenance (ICECAP, Peos et al., Med Sci Sports Exerc 2021: the
    ///   same fat loss as dieting straight through, with less hunger).
    /// - 2 + 2: two weeks of each (MATADOR, Byrne et al., Int J Obes 2018: more weight and fat lost in men with
    ///   obesity, over twice the time).
    enum Breaks: String, Codable, CaseIterable {
        case off, threeOne, twoTwo
        /// Days in deficit, then days at maintenance; nil when off.
        var pattern: (on: Int, off: Int)? {
            switch self {
            case .off: nil
            case .threeOne: (21, 7)
            case .twoTwo: (14, 14)
            }
        }
    }
    var breaks: Breaks?
    /// The day the plan's break pattern counts from ("yyyy-MM-dd"), set when it is saved.
    var planStart: String?
    /// kcal a day the weekly check-in moved the goal by, with the wearer's yes (`WeeklyCheckIn`); applies while
    /// losing or gaining toward the goal, not on a diet break. Cleared when the aim changes.
    var calorieAdjustment: Double?
    /// The week ("yyyy-MM-dd", its Monday) the last adjustment was made in: one a week.
    var adjustedWeek: String?

    /// Whether `day` ("yyyy-MM-dd") is a diet break under this plan.
    func isBreak(day: String) -> Bool {
        guard aim == .lose, let pattern = (breaks ?? .off).pattern, let start = planStart,
              let n = Self.days(from: start, to: day) else { return false }
        return WeightPlanForecast.isBreak(day: n, on: pattern.on, off: pattern.off)
    }

    /// Whole days from one day key to another; nil when either does not read.
    static func days(from a: String, to b: String) -> Int? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC")
        guard let x = f.date(from: a), let y = f.date(from: b) else { return nil }
        return Int((y.timeIntervalSince(x) / 86_400).rounded())
    }

    var eatingStyle: Eating { eating ?? .balanced }
    var fastingStyle: Fasting { fasting ?? .none }

    /// 5:2's low day, kcal.
    static let lowDayKcal = 650.0
    /// The daily fast's goal under a clock plan, hours; 16 without one (a started fast still has a goal).
    var fastGoalHours: Int { fastingStyle == .window16 ? (fastHours ?? 16) : 16 }
    /// The eating window's length under a clock plan.
    var windowMinutes: Int { (24 - fastGoalHours) * 60 }
    var fastRule: FastLog.Rule { fastBreak ?? .clean }
    /// "16:8", "18:6"…
    var windowName: String { "\(fastGoalHours):\(24 - fastGoalHours)" }
    /// The plans offered: none, a daily fast of 12 to 20 hours, or 5:2.
    static let fastingPlans: [(style: Fasting, hours: Int?, title: String)] =
        [(.none, nil, "None")] + [12, 14, 16, 18, 20].map { (.window16, $0, "\($0):\(24 - $0)") } + [(.fiveTwo, nil, "5:2")]
    /// Keto's carbohydrate, g a day: inside the 20–50 g the ADA report gives.
    static let ketoCarbGrams = 30.0
    /// Low carbohydrate's share of energy: inside the ADA report's 26–45 %.
    static let lowCarbShare = 0.35
    /// Grams of protein per kg of body weight a day.
    var proteinPerKg: Double = 1.6
    var fiberGrams: Double = 30
    /// Limits: stay at or under.
    var sodiumMg: Double = 2300
    var addedSugarGrams: Double = 50
    /// The wearer's own calorie goal, which replaces the worked-out one. Nil = worked out.
    var calorieOverride: Double?
    /// Adds the day's training to the calorie goal. Nil (older saves) means yes.
    var followsTraining: Bool?
    var addsTraining: Bool { followsTraining ?? true }

    static let key = "noop.nutrition.goals"

    static func load(_ d: UserDefaults = .standard) -> NutritionGoals {
        guard let data = d.data(forKey: key), let g = try? JSONDecoder().decode(NutritionGoals.self, from: data) else {
            return NutritionGoals()
        }
        return g
    }

    func save(_ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.key) }
    }
}

/// What the goals come to for one person on one day.
struct NutritionTargets: Equatable {
    struct Maintenance: Equatable {
        var kcal: Double
        /// True when it is measured (the strap's burn, or food against weight), false for the formula.
        var measured: Bool
        var days: Int
        /// The maintenance estimate it came from (`MaintenanceModel`), the same figure the Maintenance card shows.
        var model: MaintenanceModel.Estimate?
    }

    var maintenance: Maintenance
    /// kcal today's training moves the goal by: above a usual day's activity it adds, and each day gives back the
    /// usual week's share of those additions, so a repeating week keeps its weekly total. Negative on a rest day.
    /// Already inside `calories`.
    var training: Double = 0
    /// A 5:2 low day.
    var isLowDay = false
    /// A diet break: maintenance calories while losing.
    var isBreak = false
    var calories: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var fiber: Double
    var sodium: Double
    var addedSugar: Double
    /// The water goal is the water screen's (`Repository.hydrationNeed`); 0 here until the caller sets it.
    var water: Double

    /// Targets are met or beaten; limits are stayed under.
    static let limits: Set<Nutrient> = [.sodium, .addedSugar, .saturatedFat, .sugar]

    func target(_ n: Nutrient) -> Double? {
        switch n {
        case .energy: calories
        case .protein: protein
        case .carbs: carbs
        case .fat: fat
        case .fiber: fiber
        case .sodium: sodium
        case .addedSugar: addedSugar
        case .water: water
        default: nil
        }
    }

    /// The least a day is planned at, kcal. Only a 5:2 low day is under it.
    static let floorKcal = 1200.0

    /// Fewer than this many measured days and the formula is used instead.
    static let minMeasuredDays = 5

    /// Most a hard day can add, so a long ride or a wrong reading never doubles the goal.
    static let maxTraining = 1500.0

    /// What today's training moves the goal by: active burn so far beyond a usual WHOLE day's active burn, less
    /// what such days added on average over the same weeks. A usual day's activity is already in maintenance, so
    /// the hard days' extra is spread across the week: a rest day gives its share back, and a repeating week keeps
    /// the weekly total (accuracy audit, 19 Dec 2026). It stays zero without enough measured days to know what
    /// usual is. `dayFraction` is the part of today that has passed: the share given back grows with the day, as
    /// the burn it is weighed against does, so a morning does not open with the whole rest-day give-back.
    static func trainingBonus(activeToday: Double?, activeHistory: [Double?], dayFraction: Double = 1) -> Double {
        let usual = activeHistory.compactMap { $0 }.filter { $0 >= 0 && $0 < 6000 }.suffix(14)
        guard let today = activeToday, usual.count >= minMeasuredDays else { return 0 }
        let typical = usual.reduce(0, +) / Double(usual.count)
        func extra(_ active: Double) -> Double { min(maxTraining, max(0, active - typical)) }
        let share = usual.reduce(0) { $0 + extra($1) } / Double(usual.count)
        return ((extra(today) - share * min(1, max(0, dayFraction))) / 10).rounded() * 10
    }

    /// `burned`: the strap's measured total for each complete past day (nil where none was measured).
    /// `activeToday` / `activeHistory`: today's active burn so far and each past day's, for the training bonus.
    /// The kcal a day the aim moves maintenance by at `weightKg`: negative to lose, positive to gain. Nothing
    /// once the goal weight is reached, and no deficit where one may not be planned (`allowsDeficit`).
    static func shift(goals: NutritionGoals, weightKg: Double, allowsDeficit: Bool) -> Double {
        let size = goals.paceFraction.map { WeightPlanForecast.dailyShift(fractionPerWeek: $0, weightKg: weightKg) } ?? goals.pace
        switch goals.aim {
        case .keep, .recomp: return 0
        case .lose:
            guard allowsDeficit else { return 0 }
            if let goal = goals.goalWeightKg, weightKg <= goal { return 0 }
            return -size.rounded()
        case .gain:
            if let goal = goals.goalWeightKg, weightKg >= goal { return 0 }
            return size.rounded()
        }
    }

    /// The day's calories under 5:2: the low day's 650, or what the plan's day plus the low days' saving
    /// comes to on the other five. Nil for any other fasting, or when the low days are not two.
    static func fiveTwo(dailyKcal: Double, goals: NutritionGoals, weekday: Int?) -> Double? {
        guard goals.fastingStyle == .fiveTwo, let weekday, let low = goals.lowDays, Set(low).count == 2 else { return nil }
        if low.contains(weekday) { return NutritionGoals.lowDayKcal }
        return ((dailyKcal * 7 - 2 * NutritionGoals.lowDayKcal) / 5).rounded()
    }

    /// Carbohydrate and fat, g, for `calories` once `protein` (g) is set, by the way of eating.
    static func split(calories: Double, protein: Double, eating: NutritionGoals.Eating) -> (carbs: Double, fat: Double) {
        let left = max(0, calories - protein * 4)
        switch eating {
        case .balanced, .lowFat:
            // Fat rounded first and carbs from what it leaves, as the goals always worked it out.
            let fat = (min(left, calories * (eating == .lowFat ? 0.20 : 0.30)) / 9).rounded()
            return (max(0, (left - fat * 9) / 4).rounded(), fat)
        case .lowCarb, .keto:
            let carbs = min(left / 4, eating == .keto ? NutritionGoals.ketoCarbGrams : calories * NutritionGoals.lowCarbShare / 4)
            return (carbs.rounded(), max(0, (left - carbs * 4) / 9).rounded())
        }
    }

    static func make(goals: NutritionGoals, burned: [Double?], bmr24h: Double?, weightKg: Double,
                     activeToday: Double? = nil, activeHistory: [Double?] = [],
                     model: MaintenanceModel.Estimate? = nil, allowsDeficit: Bool = true,
                     weekday: Int? = nil, day: String? = nil, dayFraction: Double = 1) -> NutritionTargets {
        let measured = burned.compactMap { $0 }.filter { $0 > 800 && $0 < 8000 }.suffix(14)
        let maintenance: Maintenance
        // One maintenance app-wide: the Maintenance card's. The strap average and the
        // formula below stand in only where no estimate was read.
        if let model {
            maintenance = Maintenance(kcal: model.kcal.rounded(), measured: model.start == .strap || model.stage != .starting,
                                      days: model.intakeDays, model: model)
        } else if measured.count >= minMeasuredDays {
            maintenance = Maintenance(kcal: (measured.reduce(0, +) / Double(measured.count)).rounded(),
                                      measured: true, days: measured.count)
        } else {
            maintenance = Maintenance(kcal: ((bmr24h ?? 1700) * 1.4).rounded(), measured: false, days: measured.count)
        }
        // A diet break week eats at maintenance.
        let onBreak = day.map(goals.isBreak(day:)) ?? false
        let shift = onBreak ? 0 : shift(goals: goals, weightKg: weightKg, allowsDeficit: allowsDeficit)
        // Never below `floorKcal`: under that, a plan needs a clinician, not an app.
        let training = goals.addsTraining ? trainingBonus(activeToday: activeToday, activeHistory: activeHistory,
                                                                 dayFraction: dayFraction) : 0
        // The check-in's adjustment rides on a deficit or surplus, never on maintenance.
        let adjustment = shift != 0 ? (goals.calorieAdjustment ?? 0) : 0
        let day = (goals.calorieOverride ?? max(floorKcal, maintenance.kcal + shift + adjustment)).rounded()
        // 5:2 moves the day's share within the week; a low day takes no training on top.
        // Not where no deficit may be planned (under 18, BMI under 18.5): a low day is one.
        let fasted = allowsDeficit ? fiveTwo(dailyKcal: day, goals: goals, weekday: weekday) : nil
        let lowDay = fasted == NutritionGoals.lowDayKcal
        // A rest day's share given back never takes the goal under the floor.
        let calories = lowDay ? NutritionGoals.lowDayKcal : max(min(floorKcal, fasted ?? day), (fasted ?? day) + training)
        // Protein holds on a low day too, within what the day allows.
        let protein = min((max(40, weightKg) * goals.proteinPerKg).rounded(), (calories * 0.8 / 4).rounded())
        let (carbs, fat) = split(calories: calories, protein: protein, eating: goals.eatingStyle)
        return NutritionTargets(maintenance: maintenance, training: lowDay ? 0 : training, isLowDay: lowDay, isBreak: onBreak,
                                calories: calories, protein: protein, carbs: carbs,
                                fat: fat, fiber: goals.fiberGrams, sodium: goals.sodiumMg,
                                addedSugar: goals.addedSugarGrams, water: 0)
    }
}

/// How one nutrient stands today against its target or limit.
struct NutrientProgress: Equatable {
    var nutrient: Nutrient
    var eaten: Double
    var goal: Double
    var isLimit: Bool

    var fraction: Double { goal > 0 ? eaten / goal : 0 }
    /// What is left to eat (target) or left before the limit; negative when over.
    var left: Double { goal - eaten }
    var over: Bool { eaten > goal + 0.5 }
}

extension NutritionTargets {
    func progress(_ n: Nutrient, eaten: Nutrients) -> NutrientProgress? {
        guard let goal = target(n) else { return nil }
        let value = n == .energy ? (eaten[.energy] ?? eaten.energyFromMacros) : (eaten[n] ?? 0)
        return NutrientProgress(nutrient: n, eaten: value, goal: goal, isLimit: Self.limits.contains(n))
    }
}

/// Eaten against burned for a day. Positive = surplus.
struct NetEnergy: Equatable {
    var eaten: Double
    var burned: Double
    var net: Double { eaten - burned }

    enum Status: Equatable { case deficit, balance, surplus }
    /// Within 100 kcal either way is balance: neither the label nor the strap is closer than that.
    var status: Status { net < -100 ? .deficit : net > 100 ? .surplus : .balance }
}

// MARK: - After training

/// Protein soon after training: 0.3 g per kg (ISSN position stand, 2017: 0.25–0.4 g/kg, 20–40 g) within
/// about two hours of a session of 20 minutes or more.
enum AfterTraining {
    static let window = 2 * 3600
    static let minSession = 20 * 60

    static func dose(weightKg: Double) -> Double {
        min(40, max(20, (weightKg * 0.3 / 5).rounded() * 5))
    }

    /// The latest session that ended inside the window, if any.
    static func session(_ workouts: [(start: Int, end: Int, sport: String)], now: Int) -> (end: Int, sport: String)? {
        workouts.filter { $0.end - $0.start >= minSession && $0.end <= now && now - $0.end < window }
            .max { $0.end < $1.end }
            .map { ($0.end, $0.sport) }
    }
}
