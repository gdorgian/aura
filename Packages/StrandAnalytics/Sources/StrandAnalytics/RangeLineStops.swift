import Foundation

/// Where a chart's line changes colour when each reading takes the colour of the range it falls in. The colour
/// follows the range, never the height, so a measure where lower is better needs no rule of its own.
public enum RangeLineStops {
    public struct Stop: Equatable, Sendable {
        /// Across the plot, 0 at the leading edge to 1 at the trailing one.
        public let location: Double
        /// The index of the range; nil for a value in none of them.
        public let zone: Int?

        public init(location: Double, zone: Int?) {
            self.location = location
            self.zone = zone
        }
    }

    /// The stops for `points` (in x order) over the plot's `domain`. Between two readings in ranges that do not
    /// touch, each range crossed gets its own stop, so poor to good passes through fair. `zones` run from low
    /// values to high. A stretch in one range keeps only its two ends.
    public static func stops(points: [(x: Double, value: Double)], zones: [Range<Double>], domain: ClosedRange<Double>) -> [Stop] {
        let span = domain.upperBound - domain.lowerBound
        guard span > 0, !zones.isEmpty else { return [] }
        func location(_ x: Double) -> Double { min(1, max(0, (x - domain.lowerBound) / span)) }

        var all: [Stop] = []
        var last: (x: Double, value: Double, zone: Int?)?
        for p in points where p.x.isFinite && p.value.isFinite {
            let zone = zones.firstIndex { $0.contains(p.value) }
            if let last, let from = last.zone, let to = zone, abs(to - from) > 1 {
                let between = from < to ? Array(from + 1 ..< to) : Array((to + 1 ..< from).reversed())
                for k in between {
                    let middle = (zones[k].lowerBound + zones[k].upperBound) / 2
                    let along = (middle - last.value) / (p.value - last.value)
                    all.append(Stop(location: location(last.x + (p.x - last.x) * along), zone: k))
                }
            }
            all.append(Stop(location: location(p.x), zone: zone))
            last = (p.x, p.value, zone)
        }
        return all.indices.filter { i in
            i == 0 || i == all.count - 1 || all[i - 1].zone != all[i].zone || all[i + 1].zone != all[i].zone
        }.map { all[$0] }
    }
}
