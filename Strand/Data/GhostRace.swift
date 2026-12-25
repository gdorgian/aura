import Foundation
import StrandAnalytics

/// Racing an earlier run of the same route: where that run was at the same moment, measured along the planned
/// line the same way the live run is (``RouteFollowing``), so a detour or GPS wobble in either run is not
/// counted as distance.
struct GhostRace: Equatable {
    struct Mark: Equatable {
        /// Seconds since the earlier run started.
        let t: Double
        /// Metres along the route, never going back.
        let m: Double
    }

    let marks: [Mark]

    /// The earlier run must have covered this share of the route to race it.
    static let minimumCover = 0.9

    /// The ghost from an earlier run's timed GPS points (`tMs` in milliseconds), or nil when that run did not
    /// cover most of the route.
    static func make(line: [RouteFollowing.Point], points: [(lat: Double, lon: Double, tMs: Int64)]) -> GhostRace? {
        guard line.count >= 2, points.count >= 2, let start = points.first?.tMs else { return nil }
        var follow = RouteFollowing(line: line)
        var marks: [Mark] = []
        var best = 0.0
        for p in points {
            _ = follow.update(.init(lat: p.lat, lon: p.lon), at: Double(p.tMs) / 1000)
            best = max(best, follow.doneM)
            marks.append(Mark(t: Double(p.tMs - start) / 1000, m: best))
        }
        guard follow.totalM > 0, best >= minimumCover * follow.totalM else { return nil }
        // A loop run the other way round matches the route too, but its progress along the planned line jumps
        // to the far end at once; a run that went with the line reaches halfway near the middle of its time.
        let race = GhostRace(marks: marks)
        guard let half = race.seconds(toReach: best / 2), let end = marks.last?.t, end > 0,
              (0.25...0.75).contains(half / end) else { return nil }
        return race
    }

    /// Metres the ghost had covered `elapsed` seconds in.
    func metres(at elapsed: Double) -> Double {
        guard let first = marks.first, let last = marks.last else { return 0 }
        if elapsed <= first.t { return first.m }
        if elapsed >= last.t { return last.m }
        let i = marks.firstIndex { $0.t >= elapsed } ?? marks.count - 1
        let a = marks[i - 1], b = marks[i]
        return b.t == a.t ? b.m : a.m + (b.m - a.m) * (elapsed - a.t) / (b.t - a.t)
    }

    /// Seconds the ghost took to reach `m` metres; nil when it never got that far.
    func seconds(toReach m: Double) -> Double? {
        guard let i = marks.firstIndex(where: { $0.m >= m }) else { return nil }
        guard i > 0 else { return marks[0].t }
        let a = marks[i - 1], b = marks[i]
        return b.m == a.m ? b.t : a.t + (b.t - a.t) * (m - a.m) / (b.m - a.m)
    }

    /// Seconds ahead of the ghost (negative: behind) at `doneM` metres after `elapsed` seconds. Past the ghost's
    /// finish it is how long ago the ghost finished, as a lead to beat.
    func lead(doneM: Double, elapsed: Double) -> Double? {
        if let t = seconds(toReach: doneM) { return t - elapsed }
        guard let last = marks.last else { return nil }
        return last.t - elapsed
    }

    /// Ahead or behind, changing only once the gap is at least `margin` seconds the other way, so a run that
    /// stays level with the ghost does not buzz back and forth.
    struct Lead: Equatable {
        static let margin = 3.0
        /// Metres run before the first change counts; the start is too close to call.
        static let settleM = 100.0
        private(set) var ahead: Bool?

        /// The new side when it changed; nil when it stayed or was first set.
        mutating func update(lead: Double, doneM: Double) -> Bool? {
            guard abs(lead) >= Self.margin else { return nil }
            let now = lead > 0
            defer { ahead = now }
            guard let was = ahead, doneM >= Self.settleM, was != now else { return nil }
            return now
        }
    }
}
