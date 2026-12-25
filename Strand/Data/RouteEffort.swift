import Foundation
import StrandAnalytics
import WhoopProtocol

/// A route split into runs by heart-rate zone (after OpenStrap's "route coloured by effort"; built the Aura way).
///
/// Each recorded point takes the zone of the heart-rate sample nearest its time, within `maxGapSeconds`; a point
/// with no sample that close keeps the zone before it. Consecutive points in one zone make one run, and each run
/// starts on the last point of the run before, so the line has no gaps.
enum RouteEffort {
    struct Run: Equatable {
        let zone: Int
        let points: [(lat: Double, lon: Double)]
        static func == (a: Run, b: Run) -> Bool {
            a.zone == b.zone && a.points.count == b.points.count
                && zip(a.points, b.points).allSatisfy { $0.lat == $1.lat && $0.lon == $1.lon }
        }
    }

    static let maxGapSeconds = 10

    /// `points` as (lat, lon, unix seconds) in time order; `hr` in time order. Empty when there is no heart rate
    /// near any point, so the caller draws the plain line.
    static func runs(points: [(lat: Double, lon: Double, ts: Int)], hr: [HRSample], zones: HRZoneSet) -> [Run] {
        guard points.count >= 2, !hr.isEmpty else { return [] }
        var zoneAt: [Int?] = []
        var j = 0
        for p in points {
            while j + 1 < hr.count, abs(hr[j + 1].ts - p.ts) <= abs(hr[j].ts - p.ts) { j += 1 }
            zoneAt.append(abs(hr[j].ts - p.ts) <= maxGapSeconds ? zones.zoneNumber(forBPM: Double(hr[j].bpm)) : nil)
        }
        guard let firstKnown = zoneAt.firstIndex(where: { $0 != nil }) else { return [] }
        var current = zoneAt[firstKnown]!
        var out: [Run] = []
        var line: [(lat: Double, lon: Double)] = [(points[0].lat, points[0].lon)]
        for i in 1..<points.count {
            let zone = zoneAt[i] ?? current
            let p = (lat: points[i].lat, lon: points[i].lon)
            if zone != current {
                line.append(p)
                out.append(Run(zone: current, points: line))
                line = [p]
                current = zone
            } else {
                line.append(p)
            }
        }
        if line.count >= 2 { out.append(Run(zone: current, points: line)) }
        return out
    }
}
