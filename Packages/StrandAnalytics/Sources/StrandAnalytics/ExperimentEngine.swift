import Foundation

// ExperimentEngine.swift — a planned self-experiment, judged against the wearer's own noise.
//
// Pure, deterministic, DB-free. The behaviour insights look back at days that happened to differ; an experiment
// decides the days in advance. The wearer picks one thing to do (a log item, such as magnesium), one outcome to
// judge it by, and a layout of "on" and "off" nights before night 1. Nothing about the plan changes afterwards.
//
// The verdict compares the mean outcome of on nights with off nights, but only against how much this person's
// outcome jumps from one night to the next anyway:
//
//   noise   = a robust spread of back-to-back night differences in the 28 nights before the start
//             (median absolute deviation × 1.4826 / √2, so it reads as one night's standard deviation; the
//             differences cancel slow drift, the median shrugs off a party or a cold);
//   range   = a 95 % percentile bootstrap of (mean on − mean off), each side resampled on its own, 2,000 times,
//             with a generator seeded from the experiment's id so the same nights always give the same range;
//   verdict = no change   the whole range sits inside ± noise
//             not called  the difference sits inside the noise but the range does not
//             clear       the whole range sits outside ± noise
//             strong      clear, its cautious end ≥ 2 × noise away, and each side has ≥ 2 × the minimum nights
//             early       anything else beyond the noise; also the most a stopped experiment can say.
//
// On nights where the item was not logged, and off nights where it was, are left out: the night did not follow the
// plan. When such nights outnumber the followed ones on either side, nothing is said about the thing at all.
// Washout nights after each switch keep telling the wearer what to do but stay out of the result. Nothing is judged
// until the planned nights are over.

// MARK: - The plan

public enum ExperimentLayout: Equatable, Hashable, Codable, Sendable {
    /// On, off, on, off: one night each.
    case alternating
    /// `nights` on, then `nights` off, and so on, starting on.
    case blocks(nights: Int)
    /// `baseline` off nights first, then on until the end.
    case beforeAfter(baseline: Int)
}

/// The way a better night points for an outcome.
public enum ExperimentDirection: String, Codable, Sendable {
    case higher, lower
}

public struct ExperimentOutcome: Equatable, Hashable, Codable, Sendable {
    /// The key the app reads the nightly value by ("deepMin", "avgHrv", …).
    public let key: String
    public let title: String
    public let unit: String
    public let better: ExperimentDirection

    public init(key: String, title: String, unit: String, better: ExperimentDirection) {
        self.key = key
        self.title = title
        self.unit = unit
        self.better = better
    }
}

public struct ExperimentPlan: Equatable, Codable, Identifiable, Sendable {
    public let id: String
    /// "Magnesium before bed".
    public let title: String
    /// The log item whose entry on a night is the wearer doing it.
    public let itemID: String
    public let outcome: ExperimentOutcome
    public let layout: ExperimentLayout
    /// Nights left out after each switch between on and off.
    public let washout: Int
    public let minimumPerSide: Int
    public let plannedNights: Int
    /// "yyyy-MM-dd": night 1 starts on this day.
    public let startDay: String

    public init(id: String, title: String, itemID: String, outcome: ExperimentOutcome, layout: ExperimentLayout,
                washout: Int, minimumPerSide: Int, plannedNights: Int, startDay: String) {
        self.id = id
        self.title = title
        self.itemID = itemID
        self.outcome = outcome
        self.layout = layout
        self.washout = washout
        self.minimumPerSide = minimumPerSide
        self.plannedNights = plannedNights
        self.startDay = startDay
    }
}

public enum ExperimentSide: String, Codable, Sendable { case on, off }

public enum ExperimentNight: Equatable, Sendable {
    case on, off
    /// Do (or don't) as the side says, but this night does not count.
    case washout(ExperimentSide)
    case outside

    public var side: ExperimentSide? {
        switch self {
        case .on, .washout(.on): .on
        case .off, .washout(.off): .off
        case .outside: nil
        }
    }
}

public enum ExperimentPlanError: Error, Equatable {
    case tooShort, washoutSwallowsBlock, sideBelowMinimum(ExperimentSide)
}

// MARK: - The schedule

public enum ExperimentSchedule {
    /// What the night starting on `index` (0-based) is.
    public static func night(at index: Int, layout: ExperimentLayout, washout: Int) -> ExperimentNight {
        guard index >= 0 else { return .outside }
        let side: ExperimentSide
        let sinceSwitch: Int
        let firstSegment: Bool
        switch layout {
        case .alternating:
            side = index % 2 == 0 ? .on : .off
            sinceSwitch = 0
            firstSegment = index == 0
        case .blocks(let n):
            let length = max(1, n)
            side = (index / length) % 2 == 0 ? .on : .off
            sinceSwitch = index % length
            firstSegment = index < length
        case .beforeAfter(let baseline):
            side = index < baseline ? .off : .on
            sinceSwitch = index < baseline ? index : index - baseline
            firstSegment = index < baseline
        }
        // Nothing switched before the first segment, so it has no washout.
        if !firstSegment, sinceSwitch < washout { return .washout(side) }
        return side == .on ? .on : .off
    }

    /// The night starting on `day`, for `plan`; `.outside` before night 1, after the last, or past `stoppedAfter`.
    public static func night(on day: String, plan: ExperimentPlan, stoppedAfter: String? = nil) -> ExperimentNight {
        guard let index = days(from: plan.startDay, to: day), index >= 0, index < plan.plannedNights else { return .outside }
        if let stop = stoppedAfter, let past = days(from: stop, to: day), past > 0 { return .outside }
        return night(at: index, layout: plan.layout, washout: plan.washout)
    }

    /// Nights each side counts over the whole plan.
    public static func countedNights(_ plan: ExperimentPlan) -> (on: Int, off: Int) {
        var on = 0, off = 0
        for i in 0..<max(0, plan.plannedNights) {
            switch night(at: i, layout: plan.layout, washout: plan.washout) {
            case .on: on += 1
            case .off: off += 1
            default: break
            }
        }
        return (on, off)
    }

    /// Refuses a plan that cannot answer: too short, a washout as long as a block, or a side that can never reach
    /// its minimum.
    public static func validate(_ plan: ExperimentPlan) throws {
        guard plan.plannedNights >= 2, plan.minimumPerSide >= 1 else { throw ExperimentPlanError.tooShort }
        if case .blocks(let n) = plan.layout, plan.washout >= n { throw ExperimentPlanError.washoutSwallowsBlock }
        if case .alternating = plan.layout, plan.washout > 0 { throw ExperimentPlanError.washoutSwallowsBlock }
        let counted = countedNights(plan)
        if counted.on < plan.minimumPerSide { throw ExperimentPlanError.sideBelowMinimum(.on) }
        if counted.off < plan.minimumPerSide { throw ExperimentPlanError.sideBelowMinimum(.off) }
    }

    /// The last day of the plan ("yyyy-MM-dd").
    public static func lastDay(_ plan: ExperimentPlan) -> String? {
        CorrelationEngine.shiftDay(plan.startDay, by: plan.plannedNights - 1)
    }

    /// Whole days from `a` to `b` (both "yyyy-MM-dd"); nil when either does not parse.
    static func days(from a: String, to b: String) -> Int? {
        let x = AnalyticsEngine.dayStartUtcSeconds(a), y = AnalyticsEngine.dayStartUtcSeconds(b)
        guard x > 0, y > 0 else { return nil }
        return (y - x) / 86_400
    }
}

// MARK: - Noise

public struct ExperimentNoise: Equatable, Sendable {
    public static let window = 28
    public static let minimumNights = 10
    public static let minimumPairs = 6

    /// One night's typical jump in the outcome; nil when the baseline is too thin to know it.
    public let spread: Double?
    public let nights: Int
    public let pairs: Int

    public var isReady: Bool { spread != nil }

    /// `values`: the outcome of each night by the day it started on. Only the 28 nights before `startDay` count.
    public static func measure(values: [String: Double], before startDay: String) -> ExperimentNoise {
        var byOffset: [Int: Double] = [:]
        for (day, value) in values where value.isFinite {
            guard let back = ExperimentSchedule.days(from: day, to: startDay), (1...window).contains(back) else { continue }
            byOffset[-back] = value
        }
        var differences: [Double] = []
        for offset in byOffset.keys.sorted() {
            if let previous = byOffset[offset - 1], let current = byOffset[offset] { differences.append(current - previous) }
        }
        guard byOffset.count >= minimumNights, differences.count >= minimumPairs else {
            return ExperimentNoise(spread: nil, nights: byOffset.count, pairs: differences.count)
        }
        return ExperimentNoise(spread: ExperimentMath.oneNightSpread(differences), nights: byOffset.count, pairs: differences.count)
    }
}

// MARK: - Maths

public enum ExperimentMath {
    public static func mean(_ v: [Double]) -> Double? { v.isEmpty ? nil : v.reduce(0, +) / Double(v.count) }

    public static func median(_ v: [Double]) -> Double? {
        guard !v.isEmpty else { return nil }
        let s = v.sorted(), m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }

    /// From back-to-back night differences to one night's spread. The difference of two nights carries √2 times one
    /// night's noise, hence the division; 1.4826 turns a median absolute deviation into a standard deviation for
    /// bell-shaped noise. A run of ties (MAD 0) falls back to the plain standard deviation.
    public static func oneNightSpread(_ differences: [Double]) -> Double? {
        guard let centre = median(differences), let mad = median(differences.map { abs($0 - centre) }) else { return nil }
        if mad > 0 { return mad * 1.4826 / 2.0.squareRoot() }
        guard differences.count > 1, let m = mean(differences) else { return 0 }
        let variance = differences.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(differences.count - 1)
        return variance.squareRoot() / 2.0.squareRoot()
    }

    /// A fixed-sequence generator (SplitMix64), so a seed draws the same numbers on every device.
    public struct Stream: RandomNumberGenerator, Sendable {
        private var x: UInt64
        public init(seed: UInt64) { x = seed }
        public mutating func next() -> UInt64 {
            x &+= 0x9E37_79B9_7F4A_7C15
            var z = x
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// FNV-1a over the id's UTF-8, so an experiment's range never changes between launches (Swift's hash does).
    public static func seed(_ id: String) -> UInt64 {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3 }
        return h
    }

    /// Percentile bootstrap of mean(on) − mean(off).
    public static func range(on: [Double], off: [Double], seed: UInt64, draws: Int = 2_000,
                             level: Double = 0.95) -> ClosedRange<Double>? {
        guard !on.isEmpty, !off.isEmpty, draws > 0 else { return nil }
        var stream = Stream(seed: seed)
        func resample(_ v: [Double]) -> Double {
            var total = 0.0
            for _ in v { total += v[Int(stream.next() % UInt64(v.count))] }
            return total / Double(v.count)
        }
        var d = (0..<draws).map { _ in resample(on) - resample(off) }
        d.sort()
        let tail = (1 - level) / 2
        let lo = max(0, min(draws - 1, Int((tail * Double(draws)).rounded(.down))))
        let hi = max(lo, min(draws - 1, Int(((1 - tail) * Double(draws)).rounded(.up)) - 1))
        return d[lo]...d[hi]
    }
}

// MARK: - The verdict

public enum ExperimentVerdict: String, Codable, Sendable {
    case strong, clear, early, noChange, notCalled

    /// Strong, clear and early say something moved.
    public var movedSomething: Bool { self == .strong || self == .clear || self == .early }
}

public enum ExperimentStatus: Equatable, Sendable {
    /// Before the start there were too few nights with the outcome to know the wearer's noise.
    case noBaseline(nights: Int, pairs: Int)
    /// The planned nights are not over yet.
    case running
    /// Over, but a side has fewer counted nights than the plan's minimum.
    case tooFewNights
    /// Over, but on one side more nights went against the plan than followed it: no claim about the thing.
    case notFollowed
    case verdict(ExperimentVerdict)
}

public struct ExperimentSideSummary: Equatable, Sendable {
    public var counted: Int
    public var mean: Double?
    /// Nights against the plan: on nights where the item was not logged, off nights where it was.
    public var skipped: Int
    /// Nights with no outcome (strap off, no night found).
    public var unmeasured: Int
    public var washout: Int
}

public struct ExperimentReport: Equatable, Sendable {
    public let status: ExperimentStatus
    public let on: ExperimentSideSummary
    public let off: ExperimentSideSummary
    /// mean(on) − mean(off), in the outcome's unit.
    public let difference: Double?
    public let range: ClosedRange<Double>?
    public let noise: ExperimentNoise
    /// Whether the difference points the better way.
    public let better: Bool?
    public let nightsDone: Int
}

public enum ExperimentEngine {
    public static let strongNoiseMultiple = 2.0
    public static let strongNightsMultiple = 2

    /// The rule from evidence to words. Kept on its own so it can be tested on its own.
    public static func verdict(difference: Double, range: ClosedRange<Double>, noise: Double, onNights: Int,
                               offNights: Int, minimumPerSide: Int, stoppedEarly: Bool) -> ExperimentVerdict {
        if range.lowerBound >= -noise, range.upperBound <= noise { return .noChange }
        guard abs(difference) > noise else { return .notCalled }
        if stoppedEarly { return .early }
        let outside = range.lowerBound > noise || range.upperBound < -noise
        guard outside else { return .early }
        let cautious = range.lowerBound > noise ? range.lowerBound : -range.upperBound
        if cautious >= strongNoiseMultiple * noise, min(onNights, offNights) >= strongNightsMultiple * minimumPerSide {
            return .strong
        }
        return .clear
    }

    /// The report as of `lastNight`, the latest night that is over.
    ///
    /// - Parameters:
    ///   - outcomes: the outcome of each night by the day it started on (before and during the experiment).
    ///   - logged: the days on which the plan's item was logged.
    ///   - stoppedAfter: the last counted day when the wearer stopped early.
    public static func report(plan: ExperimentPlan, outcomes: [String: Double], logged: Set<String>, lastNight: String,
                              stoppedAfter: String? = nil) -> ExperimentReport {
        var on = ExperimentSideSummary(counted: 0, mean: nil, skipped: 0, unmeasured: 0, washout: 0)
        var off = on
        var onValues: [Double] = [], offValues: [Double] = []
        var done = 0
        for i in 0..<max(0, plan.plannedNights) {
            guard let day = CorrelationEngine.shiftDay(plan.startDay, by: i),
                  let past = ExperimentSchedule.days(from: day, to: lastNight), past >= 0 else { break }
            let night = ExperimentSchedule.night(on: day, plan: plan, stoppedAfter: stoppedAfter)
            if night == .outside { continue }
            done += 1
            switch night {
            case .washout(.on): on.washout += 1
            case .washout(.off): off.washout += 1
            case .on:
                if !logged.contains(day) { on.skipped += 1 }
                else if let v = outcomes[day] { onValues.append(v) } else { on.unmeasured += 1 }
            case .off:
                if logged.contains(day) { off.skipped += 1 }
                else if let v = outcomes[day] { offValues.append(v) } else { off.unmeasured += 1 }
            case .outside: break
            }
        }
        on.counted = onValues.count
        off.counted = offValues.count
        on.mean = ExperimentMath.mean(onValues)
        off.mean = ExperimentMath.mean(offValues)
        let difference = on.mean.flatMap { a in off.mean.map { a - $0 } }
        let better = difference.flatMap { $0 == 0 ? nil : ($0 > 0) == (plan.outcome.better == .higher) }
        let noise = ExperimentNoise.measure(values: outcomes, before: plan.startDay)
        let stopped = stoppedAfter != nil
        let over = stopped || (ExperimentSchedule.lastDay(plan).flatMap { ExperimentSchedule.days(from: $0, to: lastNight) }.map { $0 >= 0 } ?? false)

        var range: ClosedRange<Double>?
        let status: ExperimentStatus
        if noise.spread == nil {
            status = .noBaseline(nights: noise.nights, pairs: noise.pairs)
        } else if !over {
            status = .running
        } else if on.skipped > on.counted + on.unmeasured || off.skipped > off.counted + off.unmeasured {
            status = .notFollowed
        } else if on.counted < plan.minimumPerSide || off.counted < plan.minimumPerSide {
            status = .tooFewNights
        } else if let spread = noise.spread, let difference,
                  let r = ExperimentMath.range(on: onValues, off: offValues, seed: ExperimentMath.seed(plan.id)) {
            range = r
            status = .verdict(verdict(difference: difference, range: r, noise: spread, onNights: on.counted,
                                      offNights: off.counted, minimumPerSide: plan.minimumPerSide, stoppedEarly: stopped))
        } else {
            status = .tooFewNights
        }
        return ExperimentReport(status: status, on: on, off: off, difference: difference, range: range, noise: noise,
                                better: better, nightsDone: done)
    }
}
