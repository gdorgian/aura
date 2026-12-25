import Foundation

// MARK: - Where a weight plan is heading
//
// The diet plan sets a pace as a share of body weight a week, so the daily deficit or
// surplus is worked out from the weight on that day and shrinks as the weight nears the goal: the curve
// flattens rather than running straight, as the 7,700 kcal rule alone would draw it.
//
// - Energy in a kilogram of body weight change: 7,700 kcal (the conventional figure; the band below covers
//   how far real tissue strays from it).
// - The burn falls as the body gets lighter, and rises as it gets heavier: 25 kcal a day per kilogram, the
//   middle of the 20 to 30 the weight-maintenance literature reports. That sets the calories to hold at the
//   goal, and it is what the 1,200 kcal floor is checked against on the way down.
// - The forecast is a band, not a date: the plan's effect taken 20 % weaker and 20 % stronger, for logging
//   error and for what the change is made of. It is what the plan does if followed, not a promise.
//
// Safety lines: intake never below 1,200 kcal a day (a plan under it needs a clinician), and no deficit for
// anyone under 18 or with a body-mass index under 18.5.

public enum WeightPlanForecast {

    public static let kcalPerKg = 7700.0
    public static let burnChangePerKg = 25.0
    public static let minimumIntake = 1200.0
    public static let band = 0.2
    /// Beyond two years a forecast is not worth drawing.
    public static let horizonDays = 730

    /// The daily kcal a pace asks for at `weightKg`: `fraction` of body weight a week (0.005 = 0.5 %).
    public static func dailyShift(fractionPerWeek fraction: Double, weightKg: Double) -> Double {
        guard fraction.isFinite, weightKg.isFinite, weightKg > 0 else { return 0 }
        return abs(fraction) * weightKg * kcalPerKg / 7
    }

    /// Whether a deficit may be planned at all.
    public static func allowsDeficit(weightKg: Double, heightCm: Double, ageYears: Int?) -> Bool {
        if let ageYears, ageYears < 18 { return false }
        guard heightCm > 0, weightKg > 0 else { return true }
        let m = heightCm / 100
        return weightKg / (m * m) >= 18.5
    }

    public struct Point: Equatable, Sendable {
        public let day: Int
        public let kg: Double
    }

    public struct Forecast: Equatable, Sendable {
        /// Days from the start to the goal, as planned, and at the band's slow and fast edges. Nil when the plan
        /// does not get there within `horizonDays`.
        public let days: Int?
        public let fastestDays: Int?
        public let slowestDays: Int?
        /// The calories that hold the goal weight once there.
        public let holdKcal: Double
        /// True when the 1,200 kcal floor slowed the planned pace on some day.
        public let floorLimited: Bool
        /// The planned path, one point a week, ending at the goal: for the chart.
        public let path: [Point]
        /// The band's edges along the same weeks.
        public let slowPath: [Point]
        public let fastPath: [Point]
    }

    /// What a plan from `startKg` to `goalKg` at `fractionPerWeek` does, against a maintenance of
    /// `maintenanceKcal` at the start weight. Nil when there is nowhere to go (already at the goal) or nothing
    /// to go with (no pace).
    /// Whether day `day` of a plan (0 = its first) is a diet break: the last `off` days of every `on + off`.
    public static func isBreak(day: Int, on: Int, off: Int) -> Bool {
        guard day >= 0, on > 0, off > 0 else { return false }
        return day % (on + off) >= on
    }

    /// `breaks`: a losing plan's diet-break pattern in days (`on` in deficit, then `off` at maintenance), and
    /// `planDay` how far into it today is, so break weeks hold the weight in the forecast as they do in the plan.
    public static func forecast(startKg: Double, goalKg: Double, fractionPerWeek: Double,
                                maintenanceKcal: Double, breaks: (on: Int, off: Int)? = nil,
                                planDay: Int = 0) -> Forecast? {
        guard startKg.isFinite, goalKg.isFinite, startKg > 0, goalKg > 0, maintenanceKcal > 0,
              fractionPerWeek.isFinite, fractionPerWeek > 0, abs(goalKg - startKg) >= 0.1 else { return nil }
        let losing = goalKg < startKg
        func run(_ effect: Double) -> (days: Int?, limited: Bool, path: [Point]) {
            var w = startKg
            var limited = false
            var path = [Point(day: 0, kg: w)]
            for day in 1...horizonDays {
                let burn = maintenanceKcal - burnChangePerKg * (startKg - w)
                var shift = dailyShift(fractionPerWeek: fractionPerWeek, weightKg: w)
                let resting = losing && breaks.map { isBreak(day: planDay + day - 1, on: $0.on, off: $0.off) } == true
                if resting { shift = 0 }
                if losing, !resting {
                    let room = max(0, burn - minimumIntake)
                    if shift > room { shift = room; limited = true }
                }
                w += (losing ? -shift : shift) * effect / kcalPerKg
                let arrived = losing ? w <= goalKg : w >= goalKg
                if arrived {
                    path.append(Point(day: day, kg: goalKg))
                    return (day, limited, path)
                }
                if day % 7 == 0 { path.append(Point(day: day, kg: w)) }
                if shift <= 0, !resting { break }
            }
            return (nil, limited, path)
        }
        let planned = run(1), fast = run(1 + band), slow = run(1 - band)
        let hold = maintenanceKcal - burnChangePerKg * (startKg - goalKg)
        return Forecast(days: planned.days, fastestDays: fast.days, slowestDays: slow.days,
                        holdKcal: (hold / 10).rounded() * 10, floorLimited: planned.limited,
                        path: planned.path, slowPath: slow.path, fastPath: fast.path)
    }
}
