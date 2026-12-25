import Foundation

/// Following a planned route on a live session: how far along it the wearer is, and whether they have left
/// it. Off means more than ``offMeters`` from the line for ``offSeconds`` (city GPS wanders 10–20 m, so a
/// moment's drift never counts); back means within ``backMeters`` for ``backSeconds``. Progress only moves
/// forward and searches ahead first, so a loop's finish, which lies on its start, is not reached at the start.
/// Pure: the app feeds it fixes and acts on the events.
public struct RouteFollowing: Sendable {
    public typealias Point = RouteMatch.Point

    public enum Event: Sendable, Equatable { case off(meters: Double), back }

    public static let offMeters = 40.0
    public static let offSeconds = 10.0
    public static let backMeters = 25.0
    public static let backSeconds = 5.0
    /// How far ahead a way back may join the route.
    public static let rejoinWindowM = 1_500.0

    public private(set) var line: [Point]
    private var along: [Double]
    /// Metres done on routes this one replaced ("New way to the finish"), so progress never goes backwards.
    public private(set) var doneBefore = 0.0
    public private(set) var progressM = 0.0
    public private(set) var isOff = false
    /// The last fix's distance from the line.
    public private(set) var fromLineM = 0.0
    private var farSince: Double?
    private var nearSince: Double?
    private var segment = 0

    public init(line: [Point]) {
        self.line = line
        self.along = Self.cumulative(line)
    }

    public var lengthM: Double { along.last ?? 0 }
    public var totalM: Double { doneBefore + lengthM }
    public var doneM: Double { doneBefore + progressM }

    /// One GPS fix at `t` seconds. Returns an event when the wearer leaves the route or comes back to it.
    public mutating func update(_ p: Point, at t: Double) -> Event? {
        guard line.count >= 2 else { return nil }
        let hit = nearest(to: p)
        fromLineM = hit.meters
        if hit.meters <= Self.backMeters {
            segment = hit.segment
            progressM = max(progressM, hit.along)
        }
        if isOff {
            guard hit.meters <= Self.backMeters else { nearSince = nil; return nil }
            nearSince = nearSince ?? t
            guard t - (nearSince ?? t) >= Self.backSeconds else { return nil }
            isOff = false
            farSince = nil
            return .back
        } else {
            guard hit.meters > Self.offMeters else { farSince = nil; return nil }
            farSince = farSince ?? t
            guard t - (farSince ?? t) >= Self.offSeconds else { return nil }
            isOff = true
            nearSince = nil
            return .off(meters: hit.meters)
        }
    }

    /// Where to head back to: the nearest point of the route in the next ``rejoinWindowM`` ahead.
    public func rejoin(from p: Point) -> Point {
        var best = (point: line[line.count - 1], meters: Double.infinity)
        // Only the next stretch: on a loop the last leg runs past the start too, and heading there would skip
        // the whole route.
        for i in max(0, segment)..<(line.count - 1) where along[i + 1] >= progressM && along[i] <= progressM + Self.rejoinWindowM {
            // On the segment being run, only the part not yet done.
            let a = along[i] < progressM ? point(at: progressM, on: i) : line[i]
            let q = project(p, a, line[i + 1])
            let m = RouteMatch.meters(p, q.point)
            if m < best.meters { best = (q.point, m) }
        }
        return best.point
    }

    /// Swap what is left for a new line from here to the finish; what was done stays done.
    public mutating func replaceRemaining(with newLine: [Point]) {
        doneBefore += progressM
        line = newLine
        along = Self.cumulative(newLine)
        progressM = 0
        segment = 0
        isOff = false
        farSince = nil
        nearSince = nil
    }

    // MARK: - Geometry

    private func point(at m: Double, on i: Int) -> Point {
        let span = along[i + 1] - along[i]
        let f = span > 0 ? (m - along[i]) / span : 0
        return Point(lat: line[i].lat + (line[i + 1].lat - line[i].lat) * f, lon: line[i].lon + (line[i + 1].lon - line[i].lon) * f)
    }

    private func nearest(to p: Point) -> (meters: Double, along: Double, segment: Int) {
        // Ahead first, a stretch at a time; the whole line only when nothing ahead is close.
        let ahead = search(p, from: segment, to: min(line.count - 1, segment + 80))
        if ahead.meters <= Self.backMeters { return ahead }
        let all = search(p, from: segment, to: line.count - 1)
        return all.meters < ahead.meters ? all : ahead
    }

    private func search(_ p: Point, from a: Int, to b: Int) -> (meters: Double, along: Double, segment: Int) {
        var best = (meters: Double.infinity, along: 0.0, segment: a)
        guard a < b else { return best }
        for i in a..<b {
            let q = project(p, line[i], line[i + 1])
            let m = RouteMatch.meters(p, q.point)
            if m < best.meters {
                best = (m, along[i] + (along[i + 1] - along[i]) * q.f, i)
            }
        }
        return best
    }

    /// The point of segment a–b closest to p, and how far along the segment it lies (0…1).
    private func project(_ p: Point, _ a: Point, _ b: Point) -> (point: Point, f: Double) {
        let k = cos(a.lat * .pi / 180)
        let bx = (b.lon - a.lon) * k, by = b.lat - a.lat
        let px = (p.lon - a.lon) * k, py = p.lat - a.lat
        let len = bx * bx + by * by
        let f = len > 0 ? max(0, min(1, (px * bx + py * by) / len)) : 0
        return (Point(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f), f)
    }

    private static func cumulative(_ line: [Point]) -> [Double] {
        var out = [0.0]
        for (a, b) in zip(line, line.dropFirst()) { out.append(out[out.count - 1] + RouteMatch.meters(a, b)) }
        return out
    }
}
