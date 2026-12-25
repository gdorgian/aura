import Foundation

/// Power analysis from watt readings: an Apple Watch's running power or a bike power meter, as Apple
/// Health stores them. Pure and database-free; the app reads the readings and shows the results.
///
/// Readings arrive at uneven times, so they are first laid on a 1-second grid. Each second takes the latest
/// reading, held for at most ``holdSeconds``. A longer silence is a gap, and nothing is averaged across it.
///
/// - Weighted average power: the 30 s rolling mean, raised to the 4th power, averaged, then the 4th root.
///   Hard surges weigh more than steady riding. This is Coggan's method; "Normalized Power" is a
///   TrainingPeaks trademark, so the app calls it weighted average power.
/// - Mean-maximal power: the best average over a duration, inside one stretch without a gap.
/// - Critical power: the line work = CP × t + W′ fitted through the best efforts of 3 to 20 minutes
///   (Monod and Scherrer's two-parameter model). CP is the power that can be held for a long time; W′ is
///   the work available above it, in joules.
/// - Distribution: seconds spent in each power band.
public enum PowerAnalysis {
    public struct Reading: Sendable, Equatable {
        /// Seconds since the epoch.
        public var ts: Int
        public var watts: Double
        public init(ts: Int, watts: Double) {
            self.ts = ts
            self.watts = watts
        }
    }

    public struct Summary: Sendable, Equatable {
        public let average: Double
        /// Nil when no stretch reaches 30 s.
        public let weightedAverage: Double?
        public let max: Double
        /// Seconds on the grid, gaps left out.
        public let seconds: Int
    }

    public struct CriticalPower: Sendable, Equatable {
        public let watts: Double
        /// W′ in joules.
        public let wPrime: Double
        /// The best efforts the line went through: duration in seconds and average watts.
        public let efforts: [Effort]
        /// True while the fit rests on fewer than three efforts or none of 10 minutes or more.
        public let isEstimate: Bool
    }

    public struct Effort: Sendable, Equatable {
        public let seconds: Int
        public let watts: Double
        public init(seconds: Int, watts: Double) {
            self.seconds = seconds
            self.watts = watts
        }
    }

    public struct Band: Sendable, Equatable {
        /// Lower bound in watts; the band runs to `low + width`.
        public let low: Int
        public let seconds: Int
    }

    /// The longest a reading is held before the silence counts as a gap.
    public static let holdSeconds = 5
    /// The rolling window of weighted average power.
    static let rollingSeconds = 30
    /// The effort durations critical power is fitted through.
    public static let criticalDurations = [180, 300, 480, 720, 1200]

    /// The readings on a 1 s grid, split into stretches at every gap.
    static func stretches(_ readings: [Reading]) -> [[Double]] {
        let rs = readings.filter { $0.watts.isFinite }.sorted { $0.ts < $1.ts }
        var out: [[Double]] = []
        var current: [Double] = []
        for i in rs.indices {
            let span = (i + 1 < rs.count ? rs[i + 1].ts : rs[i].ts + 1) - rs[i].ts
            if span <= 0 { continue }   // a later reading in the same second wins
            let w = max(0, rs[i].watts)
            if span <= holdSeconds {
                current += Array(repeating: w, count: span)
            } else {
                current.append(w)
                out.append(current)
                current = []
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    public static func summary(_ readings: [Reading]) -> Summary? {
        let parts = stretches(readings)
        let all = parts.flatMap { $0 }
        guard !all.isEmpty, let peak = all.max() else { return nil }
        return Summary(average: all.reduce(0, +) / Double(all.count),
                       weightedAverage: weightedAverage(parts), max: peak, seconds: all.count)
    }

    static func weightedAverage(_ parts: [[Double]]) -> Double? {
        var sum = 0.0
        var n = 0
        for part in parts where part.count >= rollingSeconds {
            var window = part.prefix(rollingSeconds).reduce(0, +)
            for i in rollingSeconds...part.count {
                if i > rollingSeconds { window += part[i - 1] - part[i - 1 - rollingSeconds] }
                sum += pow(window / Double(rollingSeconds), 4)
                n += 1
            }
        }
        return n == 0 ? nil : pow(sum / Double(n), 0.25)
    }

    /// The best average over `seconds` inside one stretch, or nil when no stretch is that long.
    public static func meanMax(_ readings: [Reading], seconds: Int) -> Double? {
        meanMax(stretches(readings), seconds: seconds)
    }

    static func meanMax(_ parts: [[Double]], seconds: Int) -> Double? {
        guard seconds > 0 else { return nil }
        var best: Double?
        for part in parts where part.count >= seconds {
            var window = part.prefix(seconds).reduce(0, +)
            var top = window
            for i in seconds..<part.count {
                window += part[i] - part[i - seconds]
                top = max(top, window)
            }
            best = max(best ?? 0, top / Double(seconds))
        }
        return best
    }

    /// The best effort at each of ``criticalDurations`` that the readings reach.
    public static func bestEfforts(_ readings: [Reading]) -> [Effort] {
        let parts = stretches(readings)
        return criticalDurations.compactMap { d in meanMax(parts, seconds: d).map { Effort(seconds: d, watts: $0) } }
    }

    /// Least-squares fit of work = CP × t + W′. Nil with fewer than two efforts or a fit that is not
    /// physical (CP or W′ not positive).
    public static func criticalPower(_ efforts: [Effort]) -> CriticalPower? {
        guard efforts.count >= 2 else { return nil }
        let t = efforts.map { Double($0.seconds) }
        let work = efforts.map { $0.watts * Double($0.seconds) }
        let n = Double(efforts.count)
        let mt = t.reduce(0, +) / n, mw = work.reduce(0, +) / n
        let sxx = zip(t, t).map { ($0 - mt) * ($1 - mt) }.reduce(0, +)
        let sxy = zip(t, work).map { ($0 - mt) * ($1 - mw) }.reduce(0, +)
        guard sxx > 0 else { return nil }
        let cp = sxy / sxx
        let wPrime = mw - cp * mt
        guard cp > 0, wPrime > 0, cp.isFinite, wPrime.isFinite else { return nil }
        let estimate = efforts.count < 3 || (efforts.map(\.seconds).max() ?? 0) < 600
        return CriticalPower(watts: cp, wPrime: wPrime, efforts: efforts, isEstimate: estimate)
    }

    /// Seconds in each `width`-watt band from the lowest to the highest one used, empty bands included.
    public static func distribution(_ readings: [Reading], width: Int = 25) -> [Band] {
        guard width > 0 else { return [] }
        let all = stretches(readings).flatMap { $0 }
        guard !all.isEmpty else { return [] }
        var counts: [Int: Int] = [:]
        for w in all { counts[Int(w) / width * width, default: 0] += 1 }
        let lo = counts.keys.min()!, hi = counts.keys.max()!
        return stride(from: lo, through: hi, by: width).map { Band(low: $0, seconds: counts[$0] ?? 0) }
    }
}
