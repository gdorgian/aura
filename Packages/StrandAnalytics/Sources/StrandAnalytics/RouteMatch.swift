import Foundation

/// Whether two sessions ran the same route, so they can be compared like for like ("your fastest time on
/// this loop"). Worked out on the phone from the stored tracks; Strava does it on its servers.
///
/// Same route means: starts within ``endsMeters`` of each other, finishes within ``endsMeters``, lengths
/// within ``lengthTolerance``, and at least ``overlapShare`` of each track lies within ``corridorMeters``
/// of the other. Checking the overlap both ways keeps a short loop inside a long run from counting. A loop
/// run the other way round matches too: same ground, and the ends are the same place.
public enum RouteMatch {
    public struct Point: Sendable, Equatable {
        public var lat: Double
        public var lon: Double
        public init(lat: Double, lon: Double) {
            self.lat = lat
            self.lon = lon
        }
    }

    public static let endsMeters = 200.0
    public static let lengthTolerance = 0.10
    public static let corridorMeters = 50.0
    public static let overlapShare = 0.8
    /// Tracks are resampled to a point every this many metres before comparing.
    static let step = 25.0

    public static func same(_ a: [Point], _ b: [Point]) -> Bool {
        guard a.count >= 2, b.count >= 2 else { return false }
        let la = length(a), lb = length(b)
        guard la > 0, lb > 0, abs(la - lb) / max(la, lb) <= lengthTolerance else { return false }
        let forward = meters(a[0], b[0]) <= endsMeters && meters(a[a.count - 1], b[b.count - 1]) <= endsMeters
        let reversed = meters(a[0], b[b.count - 1]) <= endsMeters && meters(a[a.count - 1], b[0]) <= endsMeters
        guard forward || reversed else { return false }
        let ra = resample(a), rb = resample(b)
        return share(ra, near: rb) >= overlapShare && share(rb, near: ra) >= overlapShare
    }

    /// The share of `track`'s points within ``corridorMeters`` of any point of `other`, using a coarse grid
    /// so a long route stays cheap.
    static func share(_ track: [Point], near other: [Point]) -> Double {
        guard !track.isEmpty else { return 0 }
        let cell = corridorMeters / 111_195          // degrees of latitude per cell
        func key(_ p: Point) -> Int64 { Int64((p.lat / cell).rounded(.down)) << 32 | Int64(Int32(truncatingIfNeeded: Int((p.lon / cell).rounded(.down)))) }
        var grid: [Int64: [Point]] = [:]
        for p in other { grid[key(p), default: []].append(p) }
        // Longitude cells are narrower than latitude ones away from the equator, so search wider in longitude.
        let lonReach = Int((1 / max(0.2, cos(track[0].lat * .pi / 180))).rounded(.up))
        var hits = 0
        for p in track {
            let ci = Int((p.lat / cell).rounded(.down)), cj = Int((p.lon / cell).rounded(.down))
            var found = false
            outer: for di in -1...1 {
                for dj in -lonReach...lonReach {
                    let k = Int64(ci + di) << 32 | Int64(Int32(truncatingIfNeeded: cj + dj))
                    for q in grid[k] ?? [] where meters(p, q) <= corridorMeters { found = true; break outer }
                }
            }
            if found { hits += 1 }
        }
        return Double(hits) / Double(track.count)
    }

    /// A point every ``step`` metres along the track.
    static func resample(_ track: [Point]) -> [Point] {
        var out = [track[0]]
        var carry = 0.0
        for i in 1..<track.count {
            let a = track[i - 1], b = track[i]
            let d = meters(a, b)
            guard d > 0 else { continue }
            var t = step - carry
            while t <= d {
                let f = t / d
                out.append(Point(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f))
                t += step
            }
            carry = d - (t - step)
        }
        out.append(track[track.count - 1])
        return out
    }

    public static func length(_ track: [Point]) -> Double {
        zip(track, track.dropFirst()).reduce(0) { $0 + meters($1.0, $1.1) }
    }

    public static func meters(_ a: Point, _ b: Point) -> Double {
        let r = 6_371_000.0
        let dLat = (b.lat - a.lat) * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return r * 2 * atan2(h.squareRoot(), (1 - h).squareRoot())
    }
}
