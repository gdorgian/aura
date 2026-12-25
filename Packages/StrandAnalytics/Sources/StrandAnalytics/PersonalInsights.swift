import Foundation

// PersonalInsights.swift — the one engine for "does this habit move my numbers?".
//
// Pure, deterministic, DB-free. Every screen and Svea read its result: the measure sheets, Compare,
// Nutrition and Svea's context. One run tests every input (a habit with explicit "with" and "control"
// days) against every outcome (a daily series keyed "yyyy-MM-dd", by wake day) on the next morning.
//
// The model, per habit and outcome (habit day D, outcome on the next morning D + 1):
//
//     outcome(D + 1) = a + b·habit(D) + c·outcome(D) + f·habit(D − 1) + d·strain(D) + e·weekend(D + 1) + error
//
// - outcome(D) is the morning before the habit. It takes up the carry-over from one day to the next.
// - habit(D − 1) goes with it. That morning holds the previous evening's effect too; habits repeat from
//   day to day, so without this term the lagged outcome takes part of the real effect away (about 20 %
//   on synthetic data with carry-over 0.5 and habits that repeat 40 % of the time).
// - strain(D) is that day's strain. It is left out for habits that are effort themselves (a hard day, a
//   sport, few steps): there strain is the habit or the way it acts, not something to correct for.
// - weekend is a Saturday or Sunday morning.
// - The night's sleep is never a covariate: sleep is how alcohol or late caffeine acts, so correcting
//   for it would hide a real effect.
// - A covariate is used when at least 80 % of the days have it; days without it are then left out.
//
// `b` is the effect. The same `b` decides and is shown, with its 95 % interval. Its standard error is
// the larger of the plain one and the Newey–West one (Bartlett weights), because nights that follow
// each other are not independent. The p-value comes from Student's t with n − k degrees of freedom.
//
// Honesty rules:
//   1. Control days are explicit. A day where a habit was simply not logged is in neither group.
//   2. Only the next morning is tested. The same morning was measured before an evening habit. Two
//      mornings later was dropped: its error carries over one more night, and on synthetic null data with
//      habits that repeat from day to day it gave a false finding in about twice as many runs as q allows.
//   3. Every test of one run is ONE Benjamini–Hochberg family at q = 0.10, so testing more habits and
//      outcomes makes each finding harder to reach, never easier.
//   4. A finding needs the family test, an interval that excludes zero, and an adjusted Cohen's d of
//      at least 0.3 (b over the pooled spread of the raw outcome). With 7 to 9 days on the smaller side
//      it is an early sign; with 10 or more it is clear.
//   5. Days the caller marks as left out (sick, travel) are on neither side: a pair goes when its habit
//      day or its next morning is one of them. Progress counts days the same way.
//   6. Nothing here says "causes". A finding only says two things line up.
//
// Dose and timing (`slopes`): where a habit carries an amount or a time, the same model runs on the days
// it happened, with the amount (or hours before bed) in place of yes/no. It needs 8 such days and 3
// different values, has its own Benjamini–Hochberg family, and needs b·sd(x)/sd(y) of at least 0.3.

/// A habit, with the days it happened and the days it explicitly did not.
public struct InsightInput: Equatable, Sendable {
    /// Plain label, e.g. "Late caffeine".
    public let name: String
    public let withDays: Set<String>
    public let controlDays: Set<String>
    /// Opaque tags the caller uses to gate a finding (for example the data grants it needs).
    public let tags: Set<String>
    /// False for habits that are effort themselves, where strain is the habit or its path.
    public let adjustForStrain: Bool

    public init(name: String, withDays: Set<String>, controlDays: Set<String>, tags: Set<String> = [],
                adjustForStrain: Bool = true) {
        self.name = name
        self.withDays = withDays
        self.controlDays = controlDays.subtracting(withDays)
        self.tags = tags
        self.adjustForStrain = adjustForStrain
    }
}

/// A daily outcome series keyed by wake day.
public struct InsightOutcome: Equatable, Sendable {
    public let name: String
    /// "ms", "bpm", "min", "%"…
    public let unit: String
    public let byDay: [String: Double]
    /// True when a higher value is the better one (HRV, Charge, deep sleep); false for resting pulse.
    public let higherIsBetter: Bool
    public let tags: Set<String>
    /// False for an outcome that is itself what marks a day as left out (Sick, Fever): leaving those days
    /// out would leave it nothing to measure.
    public let excludable: Bool

    public init(name: String, unit: String, byDay: [String: Double], higherIsBetter: Bool, tags: Set<String> = [],
                excludable: Bool = true) {
        self.name = name
        self.unit = unit
        self.byDay = byDay
        self.higherIsBetter = higherIsBetter
        self.tags = tags
        self.excludable = excludable
    }
}

/// How much the data says.
public enum InsightLevel: String, Codable, Sendable {
    /// 7 to 9 days on the smaller side.
    case early
    /// 10 or more days on the smaller side.
    case clear
}

/// One finding: on days with `input`, `outcome` the next morning differed by `delta` after adjustment.
public struct PersonalInsight: Equatable, Codable, Sendable {
    public let input: String
    public let outcome: String
    public let unit: String
    /// The adjusted difference `b`.
    public let delta: Double
    /// 95 % interval of `delta`.
    public let low: Double
    public let high: Double
    /// Raw mean of the outcome on the days without, the reference for a percent.
    public let meanWithout: Double
    public let nWith: Int
    public let nWithout: Int
    /// `delta` over the pooled spread of the raw outcome.
    public let cohensD: Double
    public let adjustedP: Double
    public let level: InsightLevel
    public let higherIsBetter: Bool
    /// The input's tags and the outcome's tags together.
    public let tags: [String]
    /// Set when the days behind it are weak evidence (`InsightReport.cautioned`).
    public var caution: InsightCaution?

    public init(input: String, outcome: String, unit: String, delta: Double, low: Double, high: Double,
                meanWithout: Double, nWith: Int, nWithout: Int, cohensD: Double, adjustedP: Double,
                level: InsightLevel, higherIsBetter: Bool, tags: [String]) {
        self.input = input; self.outcome = outcome; self.unit = unit
        self.delta = delta; self.low = low; self.high = high; self.meanWithout = meanWithout
        self.nWith = nWith; self.nWithout = nWithout; self.cohensD = cohensD; self.adjustedP = adjustedP
        self.level = level; self.higherIsBetter = higherIsBetter; self.tags = tags
    }

    /// True when the habit lines up with a better outcome.
    public var isGood: Bool { (delta > 0) == higherIsBetter }

    /// English sentence for Svea, with every number traceable to this finding.
    public func sentence() -> String {
        let size = Self.format(abs(delta), unit: unit)
        let direction = delta < 0 ? "lower" : "higher"
        let lead = level == .early ? "Early sign, on days with" : "On days with"
        return "\(lead) \(input.lowercasedFirst), \(outcome.lowercasedFirst) the next morning is about \(size) "
            + "\(direction) (95% range \(Self.format(low, unit: unit)) to \(Self.format(high, unit: unit)), "
            + "adjusted for that morning, the day's strain and weekends where known; "
            + "\(nWith) days with, \(nWithout) without; \(weakness)a link, not proof of cause)."
    }

    private var weakness: String {
        switch caution {
        case .copied: "weak data, half or more of the answers on one side were copied from the day before; "
        case .weekdays: "weak data, the habit falls on the same one or two weekdays, which may be the reason; "
        case nil: ""
        }
    }

    public static func format(_ value: Double, unit: String) -> String {
        let rounded = abs(value) >= 10 || unit == "min" || unit == "bpm" || unit == "%"
            ? String(Int(value.rounded()))
            : String(format: "%.1f", value)
        switch unit {
        case "": return rounded
        case "%": return rounded + "%"
        default: return rounded + " " + unit
        }
    }
}

/// A habit with no finding yet, and the days it still needs on each side for an early sign.
public struct InsightProgress: Equatable, Codable, Sendable {
    public let input: String
    public let nWith: Int
    public let nWithout: Int

    public init(input: String, nWith: Int, nWithout: Int) {
        self.input = input; self.nWith = nWith; self.nWithout = nWithout
    }

    public var needWith: Int { max(0, PersonalInsights.earlyPairs - nWith) }
    public var needWithout: Int { max(0, PersonalInsights.earlyPairs - nWithout) }
}

/// A habit with an amount or a time on the days it happened.
public struct DoseInput: Equatable, Sendable {
    public let name: String
    /// The day's total, in `unit`, on each day it happened.
    public let amountByDay: [String: Double]
    /// "ml", "mg", "drinks"… ("" for a count of taps).
    public let unit: String
    /// Hours from the day's last entry to that night's sleep onset, on the days both are known.
    public let hoursBeforeBedByDay: [String: Double]
    /// Days logged explicitly without it: an amount of 0 for the previous-day column, never a test day.
    public let noDays: Set<String>
    public let tags: Set<String>

    public init(name: String, amountByDay: [String: Double], unit: String, hoursBeforeBedByDay: [String: Double] = [:],
                noDays: Set<String> = [], tags: Set<String> = []) {
        self.name = name
        self.amountByDay = amountByDay
        self.unit = unit
        self.hoursBeforeBedByDay = hoursBeforeBedByDay
        self.noDays = noDays
        self.tags = tags
    }
}

public enum SlopeKind: String, Codable, Sendable {
    /// More or less of it.
    case dose
    /// Earlier or later before bed.
    case timing
}

/// On the days a habit happened: how the next morning moves per `step` more of it (dose), or per hour
/// earlier before bed (timing).
public struct HabitSlope: Equatable, Codable, Sendable {
    public let input: String
    public let outcome: String
    /// The outcome's unit.
    public let unit: String
    public let kind: SlopeKind
    /// The step the change is given per: 100 (ml), 10 (mg), 1 (drink), or 1 (hour) for timing.
    public let step: Double
    public let stepUnit: String
    /// Adjusted change in the outcome per step, with its 95 % interval.
    public let change: Double
    public let low: Double
    public let high: Double
    /// Days the slope was fitted on.
    public let days: Int
    /// b·sd(x)/sd(y).
    public let size: Double
    public let adjustedP: Double
    public let higherIsBetter: Bool
    public let tags: [String]

    public init(input: String, outcome: String, unit: String, kind: SlopeKind, step: Double, stepUnit: String,
                change: Double, low: Double, high: Double, days: Int, size: Double, adjustedP: Double,
                higherIsBetter: Bool, tags: [String]) {
        self.input = input; self.outcome = outcome; self.unit = unit; self.kind = kind
        self.step = step; self.stepUnit = stepUnit; self.change = change; self.low = low; self.high = high
        self.days = days; self.size = size; self.adjustedP = adjustedP
        self.higherIsBetter = higherIsBetter; self.tags = tags
    }

    /// True when more of it (dose) or earlier (timing) lines up with a better outcome.
    public var isGood: Bool { (change > 0) == higherIsBetter }

    /// English sentence for Svea, e.g. "Each extra 1 drinks of alcohol: Charge the next morning about 4 lower…".
    public func sentence() -> String {
        let size = PersonalInsight.format(abs(change), unit: unit)
        let direction = change < 0 ? "lower" : "higher"
        let stepText = step == step.rounded() ? String(Int(step)) : String(step)
        let lead = kind == .dose
            ? "Each extra \(stepText)\(stepUnit.isEmpty ? "" : " " + stepUnit) of \(input.lowercasedFirst)"
            : "Each hour earlier before bed for \(input.lowercasedFirst)"
        return "\(lead): \(outcome.lowercasedFirst) the next morning about \(size) \(direction) "
            + "(95% range \(PersonalInsight.format(low, unit: unit)) to \(PersonalInsight.format(high, unit: unit)), "
            + "over \(days) days it happened; a link, not proof of cause)."
    }
}

/// One run's result.
public struct InsightReport: Equatable, Codable, Sendable {
    /// Clear findings first, then early signs; each by effect size.
    public let findings: [PersonalInsight]
    /// Habits still short of the days for an early sign, the closest first.
    public let progress: [InsightProgress]
    /// Dose and timing slopes that passed their own rule, strongest first.
    public let slopes: [HabitSlope]

    public init(findings: [PersonalInsight], progress: [InsightProgress], slopes: [HabitSlope] = []) {
        self.findings = findings
        self.progress = progress
        self.slopes = slopes
    }

    public static let empty = InsightReport(findings: [], progress: [])
}

public enum PersonalInsights {
    /// False-discovery rate of the one family per run.
    public static let fdrQ: Double = 0.10
    /// Days on the smaller side for an early sign.
    public static let earlyPairs: Int = 7
    /// Days on the smaller side for a clear finding.
    public static let minPairs: Int = 10
    /// Smallest effect worth telling: Cohen's d of 0.3 (between small and medium).
    public static let minEffect: Double = 0.3
    /// A covariate is used when this share of the days has it.
    static let covariateCoverage: Double = 0.8
    public static let defaultLimit = 10

    /// Every finding that passes the rules above, at most `limit`, and the progress of the rest.
    /// - Parameters:
    ///   - strainByDay: the day's strain, keyed by the day it was spent.
    ///   - excludedDays: days on neither side (sick, travel): a pair goes when its habit day or its morning is one.
    ///   - doses: habits with an amount or a time, for the dose and timing slopes.
    public static func find(inputs: [InsightInput], outcomes: [InsightOutcome], doses: [DoseInput] = [],
                            strainByDay: [String: Double] = [:], excludedDays: Set<String> = [],
                            limit: Int = defaultLimit) -> InsightReport {
        let strain = DayNumber.map(strainByDay)
        let excluded = Set(excludedDays.compactMap(DayNumber.of))
        let series = outcomes.sorted { $0.name < $1.name }.map { (outcome: $0, byDay: DayNumber.map($0.byDay)) }
        struct Candidate { let input: InsightInput; let outcome: InsightOutcome; let fit: Fit }
        var family: [Candidate] = []
        var progress: [InsightProgress] = []
        for input in inputs.sorted(by: { $0.name < $1.name }) {
            let with = Set(input.withDays.compactMap(DayNumber.of))
            let control = Set(input.controlDays.compactMap(DayNumber.of))
            var best = (nWith: 0, nWithout: 0)
            // A symptom is both a logged habit and an outcome; it is never tested against itself.
            var x: [Int: Double] = [:]
            for d in control { x[d] = 0 }
            for d in with { x[d] = 1 }
            for (outcome, byDay) in series where outcome.name != input.name {
                let rows = Rows(x: x, previous: x, outcome: byDay, strain: input.adjustForStrain ? strain : nil,
                                excluded: outcome.excludable ? excluded : [])
                // The outcome with the most days on the short side, then the most days in all.
                if (min(rows.nWith, rows.nWithout), rows.nWith + rows.nWithout)
                    > (min(best.nWith, best.nWithout), best.nWith + best.nWithout) {
                    best = (rows.nWith, rows.nWithout)
                }
                guard min(rows.nWith, rows.nWithout) >= earlyPairs, let fit = rows.fit() else { continue }
                family.append(Candidate(input: input, outcome: outcome, fit: fit))
            }
            progress.append(InsightProgress(input: input.name, nWith: best.nWith, nWithout: best.nWithout))
        }
        let adjusted = benjaminiHochbergAdjusted(family.map(\.fit.p))
        let rows = family.indices
            .filter { adjusted[$0] <= fdrQ && family[$0].fit.p < 0.05 && abs(family[$0].fit.size) >= minEffect }
            .map { i -> PersonalInsight in
                let c = family[i], p = adjusted[i]
                return PersonalInsight(input: c.input.name, outcome: c.outcome.name, unit: c.outcome.unit,
                            delta: c.fit.b, low: c.fit.low, high: c.fit.high, meanWithout: c.fit.meanWithout,
                            nWith: c.fit.nWith, nWithout: c.fit.nWithout, cohensD: c.fit.size, adjustedP: p,
                            level: min(c.fit.nWith, c.fit.nWithout) >= minPairs ? .clear : .early,
                            higherIsBetter: c.outcome.higherIsBetter,
                            tags: c.input.tags.union(c.outcome.tags).sorted())
        }
        let found = Set(rows.map(\.input))
        return InsightReport(
            findings: rows.sorted {
                if $0.level != $1.level { return $0.level == .clear }
                return abs($0.cohensD) != abs($1.cohensD) ? abs($0.cohensD) > abs($1.cohensD)
                    : ($0.input, $0.outcome) < ($1.input, $1.outcome)
            }.prefix(limit).map { $0 },
            progress: progress.filter { !found.contains($0.input) && $0.needWith + $0.needWithout > 0 }.sorted {
                $0.needWith + $0.needWithout != $1.needWith + $1.needWithout
                    ? $0.needWith + $0.needWithout < $1.needWith + $1.needWithout : $0.input < $1.input
            },
            slopes: slopes(doses, series: series, strain: strain, excluded: excluded))
    }

    // MARK: - Dose and timing

    /// Days with an amount (or a time) needed before a slope is tested.
    public static let slopeDays = 8
    /// Different amounts (or times) needed: a slope through two values is a yes/no jump, not a dose.
    public static let slopeDistinct = 3

    /// Per dose input and outcome: the change per step of amount, and per hour earlier before bed, on the
    /// days the habit happened. Same model and covariates as above (timing adds the amount). One family of
    /// its own at q 0.10; a slope shows when it passes, its interval excludes zero, and one spread of the
    /// amount moves the outcome by at least 0.3 of its spread (b·sd(x)/sd(y) ≥ 0.3).
    static func slopes(_ doses: [DoseInput], series: [(outcome: InsightOutcome, byDay: [Int: Double])],
                       strain: [Int: Double], excluded: Set<Int>) -> [HabitSlope] {
        struct Candidate { let dose: DoseInput; let outcome: InsightOutcome; let kind: SlopeKind; let step: Double; let fit: Fit }
        var family: [Candidate] = []
        for dose in doses.sorted(by: { $0.name < $1.name }) {
            let amount = DayNumber.map(dose.amountByDay)
            let hours = DayNumber.map(dose.hoursBeforeBedByDay)
            var previous = amount
            for d in dose.noDays.compactMap(DayNumber.of) where previous[d] == nil { previous[d] = 0 }
            for (outcome, byDay) in series {
                let exclude = outcome.excludable ? excluded : []
                let tests: [(SlopeKind, Rows)] = [
                    (.dose, Rows(x: amount, previous: previous, outcome: byDay, strain: strain, excluded: exclude)),
                    (.timing, Rows(x: hours, previous: [:], outcome: byDay, strain: strain, extra: amount,
                                   excluded: exclude)),
                ]
                for (kind, rows) in tests where rows.y.count >= slopeDays && Set(rows.x).count >= slopeDistinct {
                    guard let fit = rows.fitSlope() else { continue }
                    family.append(Candidate(dose: dose, outcome: outcome, kind: kind,
                                            step: kind == .timing ? 1 : step(rows.x), fit: fit))
                }
            }
        }
        let adjusted = benjaminiHochbergAdjusted(family.map(\.fit.p))
        return family.indices
            .filter { adjusted[$0] <= fdrQ && family[$0].fit.p < 0.05 && abs(family[$0].fit.size) >= minEffect }
            .map { i in
                let c = family[i]
                return HabitSlope(input: c.dose.name, outcome: c.outcome.name, unit: c.outcome.unit, kind: c.kind,
                                  step: c.step, stepUnit: c.kind == .timing ? "h" : c.dose.unit,
                                  change: c.fit.b * c.step, low: c.fit.low * c.step, high: c.fit.high * c.step,
                                  days: c.fit.nWith, size: c.fit.size, adjustedP: adjusted[i],
                                  higherIsBetter: c.outcome.higherIsBetter,
                                  tags: c.dose.tags.union(c.outcome.tags).sorted())
            }
            .sorted { abs($0.size) != abs($1.size) ? abs($0.size) > abs($1.size) : ($0.input, $0.outcome) < ($1.input, $1.outcome) }
    }

    /// A round step to report a dose slope in: the largest power of ten at or below the amounts' spread,
    /// never under 1 (per 100 ml of water, per 10 mg of caffeine, per 1 drink).
    static func step(_ amounts: [Double]) -> Double {
        let m = amounts.reduce(0, +) / Double(amounts.count)
        let sd = (amounts.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(max(1, amounts.count - 1))).squareRoot()
        return sd >= 1 ? pow(10, floor(log10(sd))) : 1
    }

    // MARK: - One test

    struct Fit {
        let b: Double, low: Double, high: Double, p: Double
        /// Yes/no: Cohen's d (b over the pooled spread of the raw outcome). Slope: b·sd(x)/sd(y).
        let size: Double
        let nWith: Int, nWithout: Int, meanWithout: Double
    }

    /// The days of one test, in day order, with the covariates the rules allow. `x` is the regressor: 1 or 0
    /// for a yes/no habit, the amount for a dose, the hours before bed for timing.
    struct Rows {
        var x: [Double] = []
        var y: [Double] = []
        var covariates: [[Double]] = []
        var nWith: Int { x.filter { $0 == 1 }.count }
        var nWithout: Int { x.filter { $0 == 0 }.count }

        /// - Parameters:
        ///   - previous: the habit's value by day, for the previous-day column (1/0, or the amount).
        ///   - extra: one more covariate by day (the amount, for timing).
        init(x byDay: [Int: Double], previous: [Int: Double], outcome: [Int: Double], strain: [Int: Double]?,
             extra: [Int: Double]? = nil, excluded: Set<Int>) {
            var days: [(x: Double, y: Double, cov: [Double?], weekend: Double)] = []
            for (day, value) in byDay.sorted(by: { $0.key < $1.key }) {
                guard let y = outcome[day + 1], !excluded.contains(day), !excluded.contains(day + 1) else { continue }
                let before = outcome[day]
                days.append((value, y, [before, before == nil ? nil : previous[day - 1], strain?[day], extra?[day]],
                             DayNumber.isWeekend(day + 1) ? 1 : 0))
            }
            // A column is used when 80 % of the days have it; the days without it are then dropped. The
            // previous-day column only goes with the morning before (it corrects that column).
            var use = (0..<4).map { j in Double(days.filter { $0.cov[j] != nil }.count) >= covariateCoverage * Double(days.count) }
            use[1] = use[1] && use[0]
            for d in days {
                var row: [Double] = []
                for j in 0..<4 where use[j] { if let v = d.cov[j] { row.append(v) } }
                guard row.count == use.filter({ $0 }).count else { continue }
                row.append(d.weekend)
                x.append(d.x); y.append(d.y); covariates.append(row)
            }
        }

        /// b, its standard error and degrees of freedom, or nil when the days cannot separate x from the
        /// covariates.
        func regress() -> (b: Double, se: Double, df: Double)? {
            let n = y.count
            guard n > 0 else { return nil }
            // A covariate that never changes adds nothing and would make the fit singular.
            let width = covariates.first?.count ?? 0
            let keep = (0..<width).filter { j in covariates.contains { $0[j] != covariates[0][j] } }
            let design = (0..<n).map { i in [1, x[i]] + keep.map { covariates[i][$0] } }
            let k = design[0].count
            guard n - k >= 2, let inv = Matrix.inverse(Matrix.gram(design)) else { return nil }
            var xty = [Double](repeating: 0, count: k)
            for i in 0..<n { for j in 0..<k { xty[j] += design[i][j] * y[i] } }
            let beta = Matrix.multiply(inv, xty)
            let e = (0..<n).map { i in y[i] - zip(design[i], beta).reduce(0) { $0 + $1.0 * $1.1 } }
            let df = Double(n - k)
            let plain = e.reduce(0) { $0 + $1 * $1 } / df * inv[1][1]
            let hac = Matrix.neweyWest(x: design, e: e, inv: inv)[1][1] * Double(n) / df
            let se = max(plain, hac).squareRoot()
            guard se > 0, beta[1].isFinite else { return nil }
            return (beta[1], se, df)
        }

        /// A yes/no habit: the size is Cohen's d.
        func fit() -> Fit? {
            let yes = zip(x, y).filter { $0.0 == 1 }.map(\.1)
            let no = zip(x, y).filter { $0.0 == 0 }.map(\.1)
            guard yes.count >= 2, no.count >= 2, let r = regress() else { return nil }
            let pooled = ((variance(yes) * Double(yes.count - 1) + variance(no) * Double(no.count - 1))
                          / Double(yes.count + no.count - 2)).squareRoot()
            guard pooled > 0 else { return nil }
            return make(r, size: r.b / pooled, nWith: yes.count, nWithout: no.count,
                        meanWithout: no.reduce(0, +) / Double(no.count))
        }

        /// A dose or a time: the size is the standardized slope b·sd(x)/sd(y).
        func fitSlope() -> Fit? {
            guard y.count >= 3, let r = regress() else { return nil }
            let sy = variance(y).squareRoot()
            guard sy > 0 else { return nil }
            return make(r, size: r.b * variance(x).squareRoot() / sy, nWith: y.count, nWithout: 0,
                        meanWithout: y.reduce(0, +) / Double(y.count))
        }

        private func make(_ r: (b: Double, se: Double, df: Double), size: Double, nWith: Int, nWithout: Int,
                          meanWithout: Double) -> Fit {
            let half = StudentT.quantile(twoSidedP: 0.05, df: r.df) * r.se
            return Fit(b: r.b, low: r.b - half, high: r.b + half, p: StudentT.twoSidedP(r.b / r.se, df: r.df),
                       size: size, nWith: nWith, nWithout: nWithout, meanWithout: meanWithout)
        }

        private func variance(_ v: [Double]) -> Double {
            let m = v.reduce(0, +) / Double(v.count)
            return v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count - 1)
        }
    }

    // MARK: - Benjamini–Hochberg

    /// BH-adjusted p-values (q-values), same order as the input, monotone and capped at 1. A test is
    /// rejected at level q exactly when its adjusted value is <= q.
    public static func benjaminiHochbergAdjusted(_ pValues: [Double]) -> [Double] {
        let m = pValues.count
        guard m > 0 else { return [] }
        let order = pValues.indices.sorted { pValues[$0] < pValues[$1] }
        var out = [Double](repeating: 1, count: m)
        var running = 1.0
        for pos in stride(from: m - 1, through: 0, by: -1) {
            let i = order[pos]
            guard pValues[i].isFinite else { continue }
            running = Swift.min(running, pValues[i] * Double(m) / Double(pos + 1))
            out[i] = Swift.min(1, running)
        }
        return out
    }

    // MARK: - Input shaping (habits the journal cannot hold as yes/no)

    /// Days below the wearer's own median (with) against days at or above it (control). Only days that
    /// carry a value count. Needs `minDays` days, else nil.
    public static func belowUsual(_ valueByDay: [String: Double], minDays: Int = 2 * minPairs)
        -> (with: Set<String>, control: Set<String>)? {
        guard valueByDay.count >= minDays, let median = median(Array(valueByDay.values)) else { return nil }
        let with = Set(valueByDay.filter { $0.value < median }.keys)
        let control = Set(valueByDay.filter { $0.value >= median }.keys)
        guard !with.isEmpty, !control.isEmpty else { return nil }
        return (with, control)
    }

    /// Days in the top third of the wearer's own values (with) against the bottom two thirds (control).
    public static func topThird(_ valueByDay: [String: Double], minDays: Int = 2 * minPairs)
        -> (with: Set<String>, control: Set<String>)? {
        guard valueByDay.count >= minDays else { return nil }
        let sorted = valueByDay.values.sorted()
        let cut = sorted[(sorted.count * 2) / 3]
        let with = Set(valueByDay.filter { $0.value >= cut }.keys)
        let control = Set(valueByDay.filter { $0.value < cut }.keys)
        guard !with.isEmpty, !control.isEmpty else { return nil }
        return (with, control)
    }

    /// Evenings when bedtime was at least `marginMin` later than the wearer's median bedtime (with)
    /// against the other evenings (control). `bedMinuteByEvening` is minutes after local midnight, keyed
    /// by the evening the night started (wake day minus one). Times after midnight count as late, not early.
    public static func lateBedtime(_ bedMinuteByEvening: [String: Int], marginMin: Int = 45,
                                   minDays: Int = 2 * minPairs) -> (with: Set<String>, control: Set<String>)? {
        guard bedMinuteByEvening.count >= minDays, let late = bedtimeLateness(bedMinuteByEvening) else { return nil }
        let with = Set(late.filter { $0.value >= Double(marginMin) }.keys)
        let control = Set(late.filter { $0.value < Double(marginMin) }.keys)
        guard !with.isEmpty, !control.isEmpty else { return nil }
        return (with, control)
    }

    /// Minutes each evening's bedtime sat after the wearer's median bedtime (negative when earlier), keyed as
    /// `bedMinuteByEvening` is. Measured from noon, so 23:30 (690) and 00:30 (750) stay one hour apart.
    public static func bedtimeLateness(_ bedMinuteByEvening: [String: Int]) -> [String: Double]? {
        let fromNoon = bedMinuteByEvening.mapValues { Double((($0 - 720) % 1440 + 1440) % 1440) }
        guard let usual = median(Array(fromNoon.values)) else { return nil }
        return fromNoon.mapValues { $0 - usual }
    }

    /// Evenings when the last meal was within `withinMin` minutes of going to bed (with) against
    /// evenings when it was earlier (control). Both maps are unix seconds keyed by the evening. A meal
    /// after bedtime, or more than 12 hours before it, belongs to no evening and is dropped.
    public static func lateLastMeal(lastMealTs: [String: Int], bedTs: [String: Int], withinMin: Int = 180)
        -> (with: Set<String>, control: Set<String>)? {
        var with = Set<String>(), control = Set<String>()
        for (evening, meal) in lastMealTs {
            guard let bed = bedTs[evening], meal <= bed, bed - meal <= 12 * 3600 else { continue }
            if bed - meal < withinMin * 60 { with.insert(evening) } else { control.insert(evening) }
        }
        guard !with.isEmpty, !control.isEmpty else { return nil }
        return (with, control)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

// MARK: - Day numbers and small matrices

/// "yyyy-MM-dd" as a count of days since 1970-01-01, so day arithmetic is integer arithmetic.
enum DayNumber {
    static func of(_ day: String) -> Int? {
        let parts = day.split(separator: "-")
        guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        // Days from civil (proleptic Gregorian).
        let yy = m <= 2 ? y - 1 : y
        let era = (yy >= 0 ? yy : yy - 399) / 400
        let yoe = yy - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func map(_ byDay: [String: Double]) -> [Int: Double] {
        var out: [Int: Double] = [:]
        for (day, value) in byDay where value.isFinite { if let n = of(day) { out[n] = value } }
        return out
    }

    /// 1970-01-01 was a Thursday.
    static func isWeekend(_ n: Int) -> Bool {
        let weekday = ((n % 7) + 7 + 3) % 7   // 0 = Monday
        return weekday >= 5
    }
}

enum Matrix {
    /// XᵀX.
    static func gram(_ x: [[Double]]) -> [[Double]] {
        let k = x[0].count
        var g = [[Double]](repeating: [Double](repeating: 0, count: k), count: k)
        for row in x { for i in 0..<k { for j in 0..<k { g[i][j] += row[i] * row[j] } } }
        return g
    }

    /// Gauss–Jordan inverse with partial pivoting; nil when the matrix is singular.
    static func inverse(_ m: [[Double]]) -> [[Double]]? {
        let k = m.count
        var a = m
        var inv = (0..<k).map { i in (0..<k).map { $0 == i ? 1.0 : 0.0 } }
        let scale = max(1e-300, (0..<k).map { abs(m[$0][$0]) }.max() ?? 1)
        for col in 0..<k {
            guard let pivot = (col..<k).max(by: { abs(a[$0][col]) < abs(a[$1][col]) }),
                  abs(a[pivot][col]) > 1e-10 * scale else { return nil }
            a.swapAt(col, pivot); inv.swapAt(col, pivot)
            let p = a[col][col]
            for j in 0..<k { a[col][j] /= p; inv[col][j] /= p }
            for r in 0..<k where r != col {
                let f = a[r][col]
                if f == 0 { continue }
                for j in 0..<k { a[r][j] -= f * a[col][j]; inv[r][j] -= f * inv[col][j] }
            }
        }
        return inv
    }

    static func multiply(_ m: [[Double]], _ v: [Double]) -> [Double] {
        m.map { row in zip(row, v).reduce(0) { $0 + $1.0 * $1.1 } }
    }

    /// Newey–West covariance (XᵀX)⁻¹ S (XᵀX)⁻¹ with Bartlett weights and lag ⌊4·(n/100)^(2/9)⌋.
    static func neweyWest(x: [[Double]], e: [Double], inv: [[Double]]) -> [[Double]] {
        let n = x.count, k = x[0].count
        let maxLag = Int(4 * pow(Double(n) / 100, 2.0 / 9.0))
        let u = (0..<n).map { i in x[i].map { $0 * e[i] } }
        var s = [[Double]](repeating: [Double](repeating: 0, count: k), count: k)
        for t in 0..<n { for i in 0..<k { for j in 0..<k { s[i][j] += u[t][i] * u[t][j] } } }
        if maxLag >= 1 {
            for l in 1...maxLag {
                let w = 1 - Double(l) / Double(maxLag + 1)
                for t in l..<n {
                    for i in 0..<k { for j in 0..<k {
                        s[i][j] += w * (u[t][i] * u[t - l][j] + u[t - l][i] * u[t][j])
                    } }
                }
            }
        }
        let left = (0..<k).map { i in (0..<k).map { j in (0..<k).reduce(0.0) { $0 + inv[i][$1] * s[$1][j] } } }
        return (0..<k).map { i in (0..<k).map { j in (0..<k).reduce(0.0) { $0 + left[i][$1] * inv[$1][j] } } }
    }
}

private extension String {
    var lowercasedFirst: String {
        guard let first else { return self }
        // Keep acronyms ("HRV", "REM") as they are.
        if count > 1, self[index(after: startIndex)].isUppercase { return self }
        return first.lowercased() + dropFirst()
    }
}
