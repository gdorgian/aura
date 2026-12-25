import Foundation

/// Personal segments: short stretches the wearer covers again and again (a climb, a sea front, one side of
/// the park), found on the phone from their own GPS tracks and timed on every pass, whatever the rest of the
/// route was. Strava's segments are public and need its servers; these compare the wearer only with
/// themselves. Pure: the app hands in timed tracks and stores what comes back.
///
/// Finding: every track is laid on a grid of ``cellMeters``; a stretch is popular where at least ``minRuns``
/// sessions passed through the same cells. Each popular stretch of one track, from ``minLength`` long, is a
/// candidate (stretches longer than ``maxLength`` are cut into equal pieces). Candidates are directional,
/// duplicates (same start and end) are dropped, and a candidate stays only if ``minRuns`` sessions can be
/// timed on it.
///
/// Timing: a pass starts at the point nearest the segment's start and ends at the next point nearest its end
/// (both within ``gateMeters``), covers about the same distance, and stays on the segment both ways
/// (``RouteMatch``'s corridor and share). The session's fastest pass counts.
public enum PersonalSegments {
    public struct Fix: Sendable, Equatable {
        /// Seconds since the epoch.
        public var t: Double
        public var lat: Double
        public var lon: Double
        public var alt: Double?
        public init(t: Double, lat: Double, lon: Double, alt: Double? = nil) {
            self.t = t
            self.lat = lat
            self.lon = lon
            self.alt = alt
        }
    }

    public struct Segment: Sendable, Equatable, Hashable, Codable, Identifiable {
        /// Stable across recomputations: the start and end, rounded to about 10 m.
        public let id: String
        public let points: [Point]
        public let meters: Double
        /// Height gained from start to end over the length, when the tracks had heights; positive is uphill.
        public let grade: Double?

        /// A climb's category, rated like the elevation card's hills; nil for flat or downhill.
        public var category: ElevationProfile.Hill.Category? {
            guard let grade, grade >= 0.03, meters >= 300 else { return nil }
            return ElevationProfile.category(score: meters * grade * 100)
        }

        public struct Point: Sendable, Equatable, Hashable, Codable {
            public let lat: Double
            public let lon: Double
            public init(lat: Double, lon: Double) {
                self.lat = lat
                self.lon = lon
            }
        }

        public init(id: String, points: [Point], meters: Double, grade: Double?) {
            self.id = id
            self.points = points
            self.meters = meters
            self.grade = grade
        }
    }

    public static let cellMeters = 40.0
    public static let minRuns = 3
    public static let minLength = 300.0
    public static let maxLength = 3_000.0
    public static let gateMeters = 40.0
    static let lengthTolerance = 0.15
    static let step = 20.0

    // MARK: - Finding

    public static func find(_ tracks: [[Fix]]) -> [Segment] {
        let resampled = tracks.map(resample).filter { $0.count >= 2 }
        guard resampled.count >= minRuns, let first = resampled.first?.first else { return [] }
        let latCell = cellMeters / 111_195
        let lonCell = latCell / max(0.2, cos(first.lat * .pi / 180))
        func cell(_ f: Fix) -> (Int, Int) { (Int((f.lat / latCell).rounded(.down)), Int((f.lon / lonCell).rounded(.down))) }
        func key(_ i: Int, _ j: Int) -> Int64 { Int64(i) << 32 | Int64(UInt32(bitPattern: Int32(truncatingIfNeeded: j))) }

        // Every session's points by cell, so "who passed within ``cellMeters`` of here" is a few lookups.
        var grid: [Int64: [(session: Int, fix: Fix)]] = [:]
        for (s, track) in resampled.enumerated() {
            for f in track { let (i, j) = cell(f); grid[key(i, j), default: []].append((s, f)) }
        }
        func sessions(near f: Fix) -> Int {
            let (ci, cj) = cell(f)
            var seen = Set<Int>()
            for di in -1...1 { for dj in -1...1 {
                for e in grid[key(ci + di, cj + dj)] ?? [] where !seen.contains(e.session) && meters(f, e.fix) <= cellMeters {
                    seen.insert(e.session)
                }
            } }
            return seen.count
        }

        var candidates: [[Fix]] = []
        for track in resampled {
            var run: [Fix] = []
            func close() {
                defer { run = [] }
                // Where tracks meet, the shared stretch's first and last metres still lean toward one track's
                // approach; trimming them lets every run's start and end gates find it.
                let trimmed = trim(run, by: cellMeters)
                let length = along(trimmed)
                guard length >= minLength else { return }
                candidates += split(trimmed, into: Int((length / maxLength).rounded(.up)))
            }
            for f in track {
                if sessions(near: f) >= minRuns { run.append(f) } else { close() }
            }
            close()
        }

        var kept: [Segment] = []
        for c in candidates {
            guard let a = c.first, let b = c.last else { continue }
            if kept.contains(where: { meters($0.points[0], a) < 2 * gateMeters && meters($0.points[$0.points.count - 1], b) < 2 * gateMeters }) { continue }
            let seg = segment(from: c)
            let timed = tracks.filter { time($0, on: seg) != nil }.count
            if timed >= minRuns { kept.append(seg) }
        }
        return kept
    }

    static func segment(from fixes: [Fix]) -> Segment {
        let pts = fixes.map { Segment.Point(lat: $0.lat, lon: $0.lon) }
        let length = along(fixes)
        let grade: Double? = {
            guard let a = fixes.first?.alt, let b = fixes.last?.alt, length > 0 else { return nil }
            return (b - a) / length
        }()
        func r(_ v: Double) -> String { String(format: "%.4f", v) }
        let id = "\(r(pts[0].lat)),\(r(pts[0].lon))>\(r(pts[pts.count - 1].lat)),\(r(pts[pts.count - 1].lon))"
        return Segment(id: id, points: pts, meters: length, grade: grade)
    }

    /// The run without its first and last `m` metres.
    static func trim(_ run: [Fix], by m: Double) -> [Fix] {
        guard run.count >= 2 else { return [] }
        var lo = 0, acc = 0.0
        while lo + 1 < run.count, acc < m { acc += meters(run[lo], run[lo + 1]); lo += 1 }
        var hi = run.count - 1
        acc = 0
        while hi - 1 > lo, acc < m { acc += meters(run[hi - 1], run[hi]); hi -= 1 }
        return hi > lo ? Array(run[lo...hi]) : []
    }

    static func split(_ run: [Fix], into pieces: Int) -> [[Fix]] {
        guard pieces > 1 else { return [run] }
        let total = along(run), each = total / Double(pieces)
        var out: [[Fix]] = [], current: [Fix] = [run[0]], acc = 0.0
        for i in 1..<run.count {
            acc += meters(run[i - 1], run[i])
            current.append(run[i])
            if acc >= each * Double(out.count + 1), out.count < pieces - 1 {
                out.append(current)
                current = [run[i]]
            }
        }
        out.append(current)
        return out.filter { along($0) >= minLength }
    }

    // MARK: - Timing

    /// The fastest pass of `track` over `segment`, in seconds, or nil when it never covers it.
    public static func time(_ track: [Fix], on segment: Segment) -> Double? {
        guard track.count >= 2, segment.points.count >= 2 else { return nil }
        let start = segment.points[0], end = segment.points[segment.points.count - 1]
        let shape = segment.points.map { RouteMatch.Point(lat: $0.lat, lon: $0.lon) }
        var best: Double?
        var i = 0
        while i < track.count {
            guard meters(start, track[i]) <= gateMeters else { i += 1; continue }
            // The closest point of this approach to the start, and the last one at that spot: waiting at the
            // start (a crossing, a drink) is not part of the effort.
            var s = i
            while s + 1 < track.count, meters(start, track[s + 1]) <= meters(start, track[s]) { s += 1 }
            // Walk on until the end gate, the closest point of that approach.
            var walked = 0.0, j = s, e: Int?
            while j + 1 < track.count, walked <= segment.meters * (1 + lengthTolerance) {
                walked += meters(track[j], track[j + 1])
                j += 1
                if meters(end, track[j]) <= gateMeters {
                    var k = j
                    while k + 1 < track.count, meters(end, track[k + 1]) < meters(end, track[k]) { k += 1 }
                    e = k
                    break
                }
            }
            if let e {
                let pass = Array(track[s...e])
                let length = along(pass)
                if abs(length - segment.meters) <= segment.meters * lengthTolerance {
                    let p = resample(pass).map { RouteMatch.Point(lat: $0.lat, lon: $0.lon) }
                    if RouteMatch.share(p, near: shape) >= RouteMatch.overlapShare,
                       RouteMatch.share(shape, near: p) >= RouteMatch.overlapShare {
                        let secs = track[e].t - track[s].t
                        if secs > 0 { best = min(best ?? secs, secs) }
                    }
                }
                i = e + 1
            } else {
                i = s + 1
            }
        }
        return best
    }

    // MARK: - Geometry

    /// A point every ``step`` metres along the track, times and heights interpolated.
    static func resample(_ track: [Fix]) -> [Fix] {
        guard track.count >= 2 else { return track }
        var out = [track[0]], carry = 0.0
        for k in 1..<track.count {
            let a = track[k - 1], b = track[k], d = meters(a, b)
            guard d > 0 else { continue }
            var t = step - carry
            while t <= d {
                let f = t / d
                out.append(Fix(t: a.t + (b.t - a.t) * f, lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f,
                               alt: a.alt.flatMap { x in b.alt.map { x + ($0 - x) * f } }))
                t += step
            }
            carry = d - (t - step)
        }
        if out.last != track.last { out.append(track[track.count - 1]) }
        return out
    }

    static func along(_ fixes: [Fix]) -> Double { zip(fixes, fixes.dropFirst()).reduce(0) { $0 + meters($1.0, $1.1) } }

    static func meters(_ a: Fix, _ b: Fix) -> Double {
        RouteMatch.meters(.init(lat: a.lat, lon: a.lon), .init(lat: b.lat, lon: b.lon))
    }
    static func meters(_ a: Segment.Point, _ b: Fix) -> Double {
        RouteMatch.meters(.init(lat: a.lat, lon: a.lon), .init(lat: b.lat, lon: b.lon))
    }
}
