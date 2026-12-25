import Foundation

/// Best efforts from a GPS track: the fastest time over set distances (1 km, 5 km, half marathon…) anywhere
/// inside one session, the way Strava's best efforts read. Pure and database-free; the app feeds it each
/// stored route and keeps the results.
///
/// The track is cleaned first: a fix that implies a speed the sport cannot reach (a GPS jump) is dropped
/// rather than allowed to manufacture a record. Each effort is the shortest elapsed time over any stretch
/// of at least the distance, with the stretch's start interpolated so the distance is exact, not "the
/// first fix past it". Elapsed time, not moving time: a stop inside the stretch counts, as on a watch.
public enum BestEfforts {
    public struct Fix: Sendable, Equatable {
        /// Seconds since the epoch.
        public var t: Double
        public var lat: Double
        public var lon: Double
        public init(t: Double, lat: Double, lon: Double) {
            self.t = t
            self.lat = lat
            self.lon = lon
        }
    }

    /// The distances a sport tracks, shortest first, each with its display name.
    public struct Distance: Sendable, Equatable, Hashable {
        public let meters: Double
        public let name: String
        public init(meters: Double, name: String) {
            self.meters = meters
            self.name = name
        }
    }

    public struct Effort: Sendable, Equatable {
        public let distance: Distance
        public let seconds: Double
        /// Where in the session the effort started, seconds since the epoch.
        public let startT: Double
    }

    public enum Family: String, Sendable, CaseIterable {
        case run, ride

        /// Fastest plausible ground speed, m/s. A step faster than this is a GPS jump.
        var maxSpeed: Double { self == .run ? 12.5 : 33 }

        public var distances: [Distance] {
            switch self {
            case .run:
                [Distance(meters: 400, name: "400 m"), Distance(meters: 1_000, name: "1 km"),
                 Distance(meters: 1_609.344, name: "1 mile"), Distance(meters: 5_000, name: "5 km"),
                 Distance(meters: 10_000, name: "10 km"), Distance(meters: 21_097.5, name: "Half marathon"),
                 Distance(meters: 42_195, name: "Marathon")]
            case .ride:
                [Distance(meters: 5_000, name: "5 km"), Distance(meters: 10_000, name: "10 km"),
                 Distance(meters: 20_000, name: "20 km"), Distance(meters: 40_000, name: "40 km"),
                 Distance(meters: 100_000, name: "100 km")]
            }
        }

        /// Which family a sport name belongs to, or nil for sports without distance records.
        public static func of(sport: String) -> Family? {
            let s = sport.lowercased()
            if s.contains("treadmill") || s.contains("indoor") { return nil }   // no real track
            if s.contains("run") || s.contains("jog") { return .run }
            if s.contains("cycl") || s.contains("ride") || s.contains("bik") { return .ride }
            return nil
        }
    }

    /// Every distance of `family` that the track covers, with its fastest time.
    public static func efforts(_ track: [Fix], family: Family) -> [Effort] {
        let fixes = clean(track, maxSpeed: family.maxSpeed)
        guard fixes.count >= 2 else { return [] }
        var cumulative = [0.0]
        cumulative.reserveCapacity(fixes.count)
        for i in 1..<fixes.count { cumulative.append(cumulative[i - 1] + meters(fixes[i - 1], fixes[i])) }
        return family.distances.compactMap { d in
            fastest(over: d.meters, fixes: fixes, cumulative: cumulative).map {
                Effort(distance: d, seconds: $0.seconds, startT: $0.startT)
            }
        }
    }

    /// The track's total distance after cleaning, in metres.
    public static func distance(_ track: [Fix], family: Family) -> Double {
        let fixes = clean(track, maxSpeed: family.maxSpeed)
        guard fixes.count >= 2 else { return 0 }
        return (1..<fixes.count).reduce(0) { $0 + meters(fixes[$1 - 1], fixes[$1]) }
    }

    /// Time-ordered fixes, each kept only when the step from the last kept fix is physically possible.
    static func clean(_ track: [Fix], maxSpeed: Double) -> [Fix] {
        var out: [Fix] = []
        out.reserveCapacity(track.count)
        for f in track.sorted(by: { $0.t < $1.t }) where f.lat.isFinite && f.lon.isFinite {
            guard let last = out.last else { out.append(f); continue }
            let dt = f.t - last.t
            guard dt > 0 else { continue }
            if meters(last, f) / dt <= maxSpeed { out.append(f) }
        }
        return out
    }

    /// Two pointers over the cumulative distance: for each end fix, the latest start that still leaves at
    /// least `target` metres, with that start interpolated so the stretch is exactly `target`.
    static func fastest(over target: Double, fixes: [Fix], cumulative: [Double]) -> (seconds: Double, startT: Double)? {
        guard let total = cumulative.last, total >= target else { return nil }
        var best: (seconds: Double, startT: Double)?
        var i = 0
        for j in 1..<fixes.count {
            guard cumulative[j] >= target else { continue }
            while i + 1 < j, cumulative[j] - cumulative[i + 1] >= target { i += 1 }
            // The exact start lies between fix i and i+1: where `target` metres before fix j falls.
            let need = cumulative[j] - target
            let segment = cumulative[i + 1] - cumulative[i]
            let fraction = segment > 0 ? min(1, max(0, (need - cumulative[i]) / segment)) : 0
            let startT = fixes[i].t + fraction * (fixes[i + 1].t - fixes[i].t)
            let seconds = fixes[j].t - startT
            if seconds > 0, best == nil || seconds < best!.seconds { best = (seconds, startT) }
        }
        return best
    }

    static func meters(_ a: Fix, _ b: Fix) -> Double {
        let r = 6_371_000.0
        let dLat = (b.lat - a.lat) * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }
}
