import Foundation

/// Elevation for one session: climb and descent counted from barometric heights, a profile over distance
/// with the grade at each sample, the categorised climbs on it, and grade-adjusted pace. Pure and
/// database-free.
///
/// Climb is counted only from barometric readings. GPS altitude wanders by metres even when standing still,
/// so summing it reports climbs that never happened; it may shape the drawn profile, never the total. The
/// count smooths each reading against the previous one (weight 0.3) and moves the reference only once the
/// height has changed by at least 3 m, then in whole 3 m steps, so a pressure flutter adds nothing and a
/// real hill adds what it is. This is the method OpenTracks validated against surveyed courses.
public enum ElevationProfile {
    /// One reading along the route: metres travelled so far and the height there.
    public struct Point: Sendable, Equatable {
        public var distanceM: Double
        public var heightM: Double
        public init(distanceM: Double, heightM: Double) {
            self.distanceM = distanceM
            self.heightM = heightM
        }
    }

    /// One drawn sample: distance from the start, height, and the grade (rise over run, 0.05 = 5 %) around it.
    public struct Sample: Sendable, Equatable {
        public let distanceM: Double
        public let heightM: Double
        public let grade: Double
        public init(distanceM: Double, heightM: Double, grade: Double) {
            self.distanceM = distanceM
            self.heightM = heightM
            self.grade = grade
        }
    }

    public struct Climb: Sendable, Equatable {
        public let gainM: Double
        public let lossM: Double
    }

    /// A sustained uphill on the profile, rated the way cycling and Strava rate climbs: length times average
    /// grade, in bands from category 4 (a real hill) to HC (beyond category).
    public struct Hill: Sendable, Equatable {
        public enum Category: String, Sendable, CaseIterable { case four = "4", three = "3", two = "2", one = "1", hc = "HC" }
        public let startM: Double
        public let endM: Double
        public let riseM: Double
        public var lengthM: Double { endM - startM }
        public var grade: Double { lengthM > 0 ? riseM / lengthM : 0 }
        public let category: Category?
    }

    static let smoothing = 0.3
    static let stepM = 3.0
    /// Grade is read over this far either side of a sample, so one noisy reading cannot make a wall.
    static let gradeWindowM = 50.0

    /// Climb and descent from barometric heights in time order.
    public static func climb(barometric heights: [Double]) -> Climb {
        guard var smoothed = heights.first(where: \.isFinite) else { return Climb(gainM: 0, lossM: 0) }
        var reference = smoothed
        var gain = 0.0, loss = 0.0
        for h in heights.dropFirst() where h.isFinite {
            smoothed += smoothing * (h - smoothed)
            let delta = smoothed - reference
            guard abs(delta) >= stepM else { continue }
            let steps = (abs(delta) / stepM).rounded(.down) * stepM
            if delta > 0 { gain += steps; reference += steps } else { loss += steps; reference -= steps }
        }
        return Climb(gainM: gain, lossM: loss)
    }

    /// The profile resampled to at most `count` evenly spaced samples, each with its grade. Empty when the
    /// route is shorter than 100 m or carries fewer than two heights.
    public static func samples(_ points: [Point], count: Int = 160) -> [Sample] {
        let clean = points.filter { $0.distanceM.isFinite && $0.heightM.isFinite }.sorted { $0.distanceM < $1.distanceM }
        guard clean.count >= 2, let first = clean.first, let last = clean.last,
              last.distanceM - first.distanceM >= 100, count >= 2 else { return [] }
        let span = last.distanceM - first.distanceM
        var out: [Sample] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            let d = first.distanceM + span * Double(i) / Double(count - 1)
            let lo = max(first.distanceM, d - gradeWindowM), hi = min(last.distanceM, d + gradeWindowM)
            let run = hi - lo
            let grade = run > 0 ? (height(at: hi, in: clean) - height(at: lo, in: clean)) / run : 0
            out.append(Sample(distanceM: d - first.distanceM, heightM: height(at: d, in: clean), grade: grade))
        }
        return out
    }

    /// The steepest sustained uphill grade on the profile, or nil for a flat one.
    public static func steepest(_ samples: [Sample]) -> Double? {
        guard let g = samples.map(\.grade).max(), g > 0.01 else { return nil }
        return g
    }

    /// Sustained uphills: runs of samples climbing at 3 % or more on average, at least 300 m long and 15 m
    /// high, merged across a dip shorter than 100 m. Rated by length (m) × grade (%), which comes to the rise
    /// times 100: 8,000 (80 m of rise) is category 4, then 16,000, 32,000, 64,000 and 80,000 for HC; a climb
    /// under 8,000 is kept unrated.
    public static func hills(_ samples: [Sample]) -> [Hill] {
        guard samples.count >= 3 else { return [] }
        var spans: [(Int, Int)] = []
        var start: Int?
        for (i, s) in samples.enumerated() {
            if s.grade >= 0.02 { if start == nil { start = i } } else if let st = start { spans.append((st, i - 1)); start = nil }
        }
        if let st = start { spans.append((st, samples.count - 1)) }
        // Bridge a short dip between two uphill runs, so one hill with a flat shoulder reads as one hill.
        var merged: [(Int, Int)] = []
        for span in spans {
            if let last = merged.last, samples[span.0].distanceM - samples[last.1].distanceM < 100 {
                merged[merged.count - 1].1 = span.1
            } else {
                merged.append(span)
            }
        }
        return merged.compactMap { a, b in
            let length = samples[b].distanceM - samples[a].distanceM
            let rise = samples[b].heightM - samples[a].heightM
            guard length >= 300, rise >= 15, rise / length >= 0.03 else { return nil }
            return Hill(startM: samples[a].distanceM, endM: samples[b].distanceM, riseM: rise,
                        category: category(score: length * (rise / length * 100)))
        }
    }

    static func category(score: Double) -> Hill.Category? {
        switch score {
        case 80_000...: .hc
        case 64_000...: .one
        case 32_000...: .two
        case 16_000...: .three
        case 8_000...: .four
        default: nil
        }
    }

    /// Grade-adjusted pace for running: the pace on flat ground that costs the same energy. Uses the energy
    /// cost of running on a slope measured by Minetti et al. (J Appl Physiol 2002), held to its measured
    /// range of ±45 %. Returns seconds per kilometre.
    public static func gradeAdjustedPace(_ samples: [Sample], seconds: Double) -> Double? {
        guard samples.count >= 2, seconds > 0, let total = samples.last?.distanceM, total > 0 else { return nil }
        var flatEquivalent = 0.0
        for i in 1..<samples.count {
            let run = samples[i].distanceM - samples[i - 1].distanceM
            flatEquivalent += run * runningCost(samples[i].grade) / runningCost(0)
        }
        guard flatEquivalent > 0 else { return nil }
        return seconds / (flatEquivalent / 1000)
    }

    /// J/kg/m to run at grade `i` (fraction), Minetti 2002.
    static func runningCost(_ grade: Double) -> Double {
        let i = min(0.45, max(-0.45, grade))
        return 155.4 * pow(i, 5) - 30.4 * pow(i, 4) - 43.3 * pow(i, 3) + 46.3 * i * i + 19.5 * i + 3.6
    }

    /// Linear interpolation of height at distance `d` along points sorted by distance.
    static func height(at d: Double, in points: [Point]) -> Double {
        var lo = 0, hi = points.count - 1
        if d <= points[lo].distanceM { return points[lo].heightM }
        if d >= points[hi].distanceM { return points[hi].heightM }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if points[mid].distanceM <= d { lo = mid } else { hi = mid }
        }
        let a = points[lo], b = points[hi]
        let t = b.distanceM > a.distanceM ? (d - a.distanceM) / (b.distanceM - a.distanceM) : 0
        return a.heightM + t * (b.heightM - a.heightM)
    }
}
