import Foundation

// MARK: - Pace of aging

/// How fast body age is moving against the calendar, from a series of dated body-age estimates.
///
/// Body age already carries chronological age inside it, so the least-squares slope of body age
/// against calendar years *is* the pace: 1.0 means one year of body age per year lived. The
/// estimate is only offered once its 95% interval is narrow enough to say something; a weekly
/// body age wobbles by a few tenths of a year, so ten weeks of it cannot pin a slope.
public enum AgingPace {
    /// Codable so the app can keep the last shown pace and draw it before the next estimate.
    public struct Result: Equatable, Sendable, Codable {
        /// Body-age years per calendar year.
        public let pace: Double
        /// Half-width of the 95% interval on `pace`.
        public let halfWidth: Double
        public let points: Int
        /// True when the interval is narrow enough to show the number and the pace is in `plausiblePace`.
        public let isDefensible: Bool

        /// Slower or faster than real time only when the whole interval is on one side of 1.
        public var direction: Direction {
            if pace + halfWidth < 1 { return .slower }
            if pace - halfWidth > 1 { return .faster }
            return .inStep
        }
    }

    public enum Direction: Equatable, Sendable { case slower, inStep, faster }

    /// Widest interval still worth showing as a number.
    public static let maxHalfWidth = 0.6
    public static let minPoints = 8
    /// Paces a body age can be carried forward at. A fit outside it comes from a short or uneven run of
    /// estimates (thin early weeks read older and tip the slope), not from how the body ages: at or below
    /// zero, twenty years ahead would print a body age younger than now, or below zero. Such a fit is not
    /// shown, the same as a wide one.
    public static let plausiblePace = 0.25...2.5

    public static func estimate(_ points: [(date: Date, age: Double)]) -> Result? {
        let finite = points.filter { $0.age.isFinite }
        guard finite.count >= minPoints, let t0 = finite.map(\.date).min() else { return nil }
        let year = 365.2425 * 86_400
        let xs = finite.map { $0.date.timeIntervalSince(t0) / year }
        let ys = finite.map(\.age)
        let n = Double(xs.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        let sxx = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        guard sxx > 0 else { return nil }
        let sxy = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let slope = sxy / sxx
        let intercept = my - slope * mx
        let sse = zip(xs, ys).reduce(0) { acc, p in
            let r = p.1 - (intercept + slope * p.0)
            return acc + r * r
        }
        let se = (sse / (n - 2)).squareRoot() / sxx.squareRoot()
        let half = StudentT.critical95(df: xs.count - 2) * se
        return Result(pace: slope, halfWidth: half, points: xs.count, isDefensible: half <= maxHalfWidth && plausiblePace.contains(slope))
    }
}

// MARK: - Window verdict

/// Answers "is it working?" for a Trends window: each signal's earlier half against its later
/// half, called a change only when it clears both the signal's own week-to-week noise (two
/// standard errors of the difference) and a floor below which no one would feel it.
public enum TrendVerdict {
    public struct Signal: Sendable {
        public let key: String
        public let weekly: [Double?]
        public let higherIsBetter: Bool
        /// Smallest change worth calling, in the signal's own unit.
        public let minimumChange: Double
        public init(key: String, weekly: [Double?], higherIsBetter: Bool, minimumChange: Double) {
            self.key = key; self.weekly = weekly; self.higherIsBetter = higherIsBetter
            self.minimumChange = minimumChange
        }
    }

    public enum Call: Equatable, Sendable { case improved, worse, steady, unknown }

    public struct Reading: Equatable, Sendable {
        public let key: String
        public let call: Call
        /// Later-half mean minus earlier-half mean; nil when `unknown`.
        public let change: Double?
    }

    public enum Headline: Equatable, Sendable {
        case tooEarly, working, slowly, mixed, steady, slipping
    }

    public struct Result: Equatable, Sendable {
        public let headline: Headline
        public let readings: [Reading]
    }

    /// Fewer recorded weeks than this per half, and a signal is left unknown.
    public static let minWeeksPerHalf = 3
    /// Windows shorter than this many weeks are always too early: slow signals cannot move in them.
    public static let minWindowWeeks = 12

    public static func evaluate(_ signals: [Signal], windowWeeks: Int) -> Result {
        let readings = signals.map(read)
        guard windowWeeks >= minWindowWeeks,
              readings.filter({ $0.call != .unknown }).count >= 2 else {
            return Result(headline: .tooEarly, readings: readings)
        }
        let up = readings.filter { $0.call == .improved }.count
        let down = readings.filter { $0.call == .worse }.count
        let headline: Headline
        switch (up, down) {
        case (0, 0): headline = .steady
        case (_, 0): headline = up >= 2 ? .working : .slowly
        case (0, _): headline = .slipping
        default: headline = down > up ? .slipping : .mixed
        }
        return Result(headline: headline, readings: readings)
    }

    static func read(_ s: Signal) -> Reading {
        let half = s.weekly.count / 2
        let early = s.weekly.prefix(half).compactMap { $0 }.filter(\.isFinite)
        let late = s.weekly.suffix(s.weekly.count - half).compactMap { $0 }.filter(\.isFinite)
        guard early.count >= minWeeksPerHalf, late.count >= minWeeksPerHalf else {
            return Reading(key: s.key, call: .unknown, change: nil)
        }
        let (call, diff) = compare(early: early, late: late, minimumChange: s.minimumChange, higherIsBetter: s.higherIsBetter)
        return Reading(key: s.key, call: call, change: diff)
    }

    /// The later readings against the earlier ones: a change only when the difference of their means clears both
    /// two standard errors of that difference (the signal's own noise) and `minimumChange`. Both need two or more
    /// readings. `SlowDrift` reads the same test.
    static func compare(early: [Double], late: [Double], minimumChange: Double, higherIsBetter: Bool) -> (call: Call, change: Double) {
        let m1 = mean(early), m2 = mean(late)
        let se = (variance(early) / Double(early.count) + variance(late) / Double(late.count)).squareRoot()
        let diff = m2 - m1
        guard abs(diff) >= max(2 * se, minimumChange) else { return (.steady, diff) }
        return ((diff > 0) == higherIsBetter ? .improved : .worse, diff)
    }

    private static func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }
    private static func variance(_ v: [Double]) -> Double {
        let m = mean(v)
        return v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(max(v.count - 1, 1))
    }
}

/// Two-sided 95% critical values of Student's t.
enum StudentT {
    static func critical95(df: Int) -> Double {
        let table: [Double] = [12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228,
                               2.201, 2.179, 2.160, 2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086,
                               2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045, 2.042]
        guard df >= 1 else { return .infinity }
        if df <= table.count { return table[df - 1] }
        return df <= 60 ? 2.000 : 1.960
    }

    /// Two-sided p-value of `t` with `df` degrees of freedom: I_x(df/2, 1/2) with x = df / (df + t²).
    static func twoSidedP(_ t: Double, df: Double) -> Double {
        guard df > 0, t.isFinite else { return t.isFinite ? 1 : 0 }
        return min(1, max(0, incompleteBeta(df / 2, 0.5, df / (df + t * t))))
    }

    /// The t that leaves `p` in the two tails together (2.228 for p 0.05 at df 10), by bisection.
    static func quantile(twoSidedP p: Double, df: Double) -> Double {
        var lo = 0.0, hi = 1000.0
        for _ in 0..<100 {
            let mid = (lo + hi) / 2
            if twoSidedP(mid, df: df) > p { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }

    /// Regularized incomplete beta I_x(a, b), by the continued fraction (Lentz's method).
    static func incompleteBeta(_ a: Double, _ b: Double, _ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let front = exp(lgamma(a + b) - lgamma(a) - lgamma(b) + a * log(x) + b * log(1 - x))
        // The fraction converges fast only below the mean; use the symmetry I_x(a,b) = 1 − I_{1−x}(b,a) above it.
        if x > (a + 1) / (a + b + 2) { return 1 - incompleteBeta(b, a, 1 - x) }
        let tiny = 1e-300
        var c = 1.0, d = 1 - (a + b) * x / (a + 1)
        if abs(d) < tiny { d = tiny }
        d = 1 / d
        var f = d
        for m in 1...300 {
            let m = Double(m)
            let even = m * (b - m) * x / ((a + 2 * m - 1) * (a + 2 * m))
            d = 1 + even * d; if abs(d) < tiny { d = tiny }
            c = 1 + even / c; if abs(c) < tiny { c = tiny }
            d = 1 / d; f *= d * c
            let odd = -(a + m) * (a + b + m) * x / ((a + 2 * m) * (a + 2 * m + 1))
            d = 1 + odd * d; if abs(d) < tiny { d = tiny }
            c = 1 + odd / c; if abs(c) < tiny { c = tiny }
            d = 1 / d
            let step = d * c
            f *= step
            if abs(step - 1) < 1e-12 { break }
        }
        return front * f / a
    }
}
