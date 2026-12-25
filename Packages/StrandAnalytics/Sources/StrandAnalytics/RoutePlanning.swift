import Foundation

/// The geometry behind planning a route on the phone. The app asks a directions service for the streets
/// between stops; this works out where the stops go for a loop or an out-and-back of a chosen length, and
/// cleans the joined line. Pure, so it is tested without a map.
public enum RoutePlanning {
    public typealias Point = RouteMatch.Point

    /// Streets are longer than straight lines. A first guess at how much, corrected once per route.
    public static let streetFactor = 1.25

    /// The two turning stops of a loop of about `meters` from `start`: a triangle pointing toward `heading`
    /// (degrees clockwise from north).
    public static func loopStops(from start: Point, meters: Double, heading: Double) -> [Point] {
        let side = meters / 3 / streetFactor
        return [offset(start, side, heading - 30), offset(start, side, heading + 30)]
    }

    /// The turning point of an out-and-back of about `meters`.
    public static func turnaround(from start: Point, meters: Double, heading: Double) -> Point {
        offset(start, meters / 2 / streetFactor, heading)
    }

    /// The same stops, moved toward or away from `start` so a route of `got` metres becomes about `want`.
    public static func rescale(_ stops: [Point], from start: Point, got: Double, want: Double) -> [Point] {
        guard got > 0 else { return stops }
        let k = max(0.5, min(2, want / got))
        return stops.map { Point(lat: start.lat + ($0.lat - start.lat) * k, lon: start.lon + ($0.lon - start.lon) * k) }
    }

    /// The line without dead-end spurs: where it runs out along a street and straight back (a stop that
    /// landed on a side street), the out-and-back is cut. A small loop round a block is kept, and so is
    /// a whole out-and-back route, because only stretches shorter than `maxSpur` are cut.
    public static func trimSpurs(_ line: [Point], maxSpur: Double = 1_000) -> [Point] {
        guard line.count >= 4 else { return line }
        var out = line
        var i = 0
        while i < out.count - 2 {
            var cut: Int?
            var walked = 0.0
            var j = i + 1
            while j < out.count {
                walked += RouteMatch.meters(out[j - 1], out[j])
                if walked > maxSpur { break }
                if walked > 40, RouteMatch.meters(out[i], out[j]) < 30, isThereAndBack(Array(out[i...j])) { cut = j }
                j += 1
            }
            if let cut {
                out.removeSubrange((i + 1)...cut)
            } else {
                i += 1
            }
        }
        return out
    }

    /// Whether a stretch goes out and comes back the same way: every point on the way out has a point on
    /// the way back within 30 m (the way back may use the other side of a divided road).
    static func isThereAndBack(_ s: [Point]) -> Bool {
        let half = s.count / 2
        guard half >= 1 else { return false }
        let way = Array(s[0...half]), back = Array(s[half...])
        return way.allSatisfy { p in back.contains { RouteMatch.meters(p, $0) < 30 } }
    }

    public static func meters(_ line: [Point]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + RouteMatch.meters($1.0, $1.1) }
    }

    static func offset(_ p: Point, _ m: Double, _ degrees: Double) -> Point {
        let r = degrees * .pi / 180
        return Point(lat: p.lat + m * cos(r) / 111_195,
                     lon: p.lon + m * sin(r) / (111_195 * cos(p.lat * .pi / 180)))
    }
}
