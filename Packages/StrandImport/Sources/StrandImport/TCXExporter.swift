import Foundation

/// Write a finished session as a Garmin Training Center (TCX v2) file: the format Strava's upload endpoint
/// reads with heart rate per second and, when there is one, the GPS track. The sibling of ``RouteExporter``
/// (whose FIT/GPX carry no per-sample heart rate) and the inverse of ``ActivityFileImporter``'s TCX reader,
/// which is how the tests check it.
///
/// Heart-rate samples and route points are merged onto one timeline. A trackpoint in the same second as a
/// heart-rate sample carries both; a route point with no sample within a few seconds carries position only.
/// Route points carry their altitude and the cumulative GPS distance; a heart-rate point between two fixes
/// gets both by linear interpolation, so Strava's pace and elevation streams have no holes. A route of
/// 1 km or more is split into a lap per kilometre, the way a Garmin's auto-lap writes it. Power and
/// cadence, when given, join the same timeline: bike cadence as `Cadence`, running cadence and power in
/// Garmin's `TPX` extension, which is where Strava reads them.
/// A session with neither still writes one lap with its totals, which Strava files as a manual-style entry.
public enum TCXExporter {
    /// One GPS fix: seconds since the epoch and degrees.
    public struct RouteSample: Sendable, Equatable {
        public var ts: Int
        public var lat: Double
        public var lon: Double
        /// Height above sea level in metres, when the recording had one.
        public var altM: Double?
        public init(ts: Int, lat: Double, lon: Double, altM: Double? = nil) {
            self.ts = ts
            self.lat = lat
            self.lon = lon
            self.altM = altM
        }
    }

    /// One reading of a sensor series: seconds since the epoch and a whole value. Power is in watts.
    /// Cadence is in the unit the file stores: revolutions per minute on a bike, strides per minute
    /// (steps ÷ 2) on foot, as Garmin writes it.
    public struct SensorSample: Sendable, Equatable {
        public var ts: Int
        public var value: Int
        public init(ts: Int, value: Int) {
            self.ts = ts
            self.value = value
        }
    }

    /// TCX's own sport vocabulary. Strava refines the type afterwards; this only needs to be close.
    public enum Sport: String, Sendable {
        case running = "Running", biking = "Biking", other = "Other"
    }

    /// A point borrows the heart rate, power or cadence of a reading this close in time.
    static let hrMatchSeconds = 5

    /// Auto-lap distance.
    static let lapMeters = 1000.0

    struct Point {
        var lat: Double?
        var lon: Double?
        var altM: Double?
        var distM: Double?
        var bpm: Int?
        var watts: Int?
        var cad: Int?
    }

    public static func render(
        startTs: Int,
        endTs: Int,
        sport: Sport,
        distanceM: Double? = nil,
        energyKcal: Double? = nil,
        avgHr: Int? = nil,
        maxHr: Int? = nil,
        notes: String? = nil,
        hr: [ActivityHRSample],
        route: [RouteSample],
        power: [SensorSample] = [],
        cadence: [SensorSample] = []
    ) -> Data {
        let samples = hr.filter { $0.ts >= startTs && $0.ts <= endTs && $0.bpm > 0 }.sorted { $0.ts < $1.ts }
        let fixes = route.filter { $0.ts >= startTs && $0.ts <= endTs && $0.lat.isFinite && $0.lon.isFinite }
            .sorted { $0.ts < $1.ts }

        let (order, points, fixDist) = timeline(samples: samples, fixes: fixes,
                                                power: clean(power, startTs, endTs), cadence: clean(cadence, startTs, endTs))

        // Lap starts: the session start, then the first point at or past each whole kilometre.
        var lapStarts = [startTs]
        var nextKm = lapMeters
        for ts in order {
            guard let d = points[ts]?.distM, d >= nextKm else { continue }
            if ts > lapStarts.last! { lapStarts.append(ts) }
            while d >= nextKm { nextKm += lapMeters }
        }

        let kcal = energyKcal.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0
        let duration = max(0, endTs - startTs)

        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        x += "<TrainingCenterDatabase xmlns=\"http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2\">\n"
        x += "<Activities>\n<Activity Sport=\"\(sport.rawValue)\">\n"
        x += "<Id>\(iso(startTs))</Id>\n"
        for (i, lapStart) in lapStarts.enumerated() {
            let isLast = i == lapStarts.count - 1
            let lapEnd = isLast ? endTs : lapStarts[i + 1]
            let inLap = { (ts: Int) in ts >= lapStart && (isLast ? ts <= endTs : ts < lapEnd) }
            let lapPoints = order.filter(inLap)
            let lapBpm = samples.filter { inLap($0.ts) }.map(\.bpm)
            let lapSeconds = max(0, lapEnd - lapStart)

            let lapDistance: Double?
            let lapAvg: Int?
            let lapMax: Int?
            let lapKcal: Double
            if lapStarts.count == 1 {
                lapDistance = distanceM
                lapAvg = avgHr ?? (lapBpm.isEmpty ? nil : lapBpm.reduce(0, +) / lapBpm.count)
                lapMax = maxHr ?? lapBpm.max()
                lapKcal = kcal
            } else {
                let from = i == 0 ? 0 : (points[lapStart]?.distM ?? 0)
                let to = isLast ? (fixDist.last ?? from) : (points[lapEnd]?.distM ?? from)
                lapDistance = to - from
                lapAvg = lapBpm.isEmpty ? nil : lapBpm.reduce(0, +) / lapBpm.count
                lapMax = lapBpm.max()
                lapKcal = duration > 0 ? kcal * Double(lapSeconds) / Double(duration) : 0
            }

            x += "<Lap StartTime=\"\(iso(lapStart))\">\n"
            x += "<TotalTimeSeconds>\(lapSeconds)</TotalTimeSeconds>\n"
            if let d = lapDistance, d.isFinite, d > 0 { x += "<DistanceMeters>\(String(format: "%.1f", d))</DistanceMeters>\n" }
            x += "<Calories>\(Int(lapKcal.rounded()))</Calories>\n"
            if let a = lapAvg, a > 0 { x += "<AverageHeartRateBpm><Value>\(a)</Value></AverageHeartRateBpm>\n" }
            if let m = lapMax, m > 0 { x += "<MaximumHeartRateBpm><Value>\(m)</Value></MaximumHeartRateBpm>\n" }
            x += "<Intensity>Active</Intensity>\n<TriggerMethod>\(lapStarts.count == 1 ? "Manual" : "Distance")</TriggerMethod>\n"
            if !lapPoints.isEmpty {
                x += "<Track>\n"
                for ts in lapPoints {
                    let p = points[ts]!
                    x += "<Trackpoint><Time>\(iso(ts))</Time>"
                    if let lat = p.lat, let lon = p.lon {
                        x += "<Position><LatitudeDegrees>\(String(format: "%.6f", lat))</LatitudeDegrees>"
                        x += "<LongitudeDegrees>\(String(format: "%.6f", lon))</LongitudeDegrees></Position>"
                    }
                    if let a = p.altM { x += "<AltitudeMeters>\(String(format: "%.1f", a))</AltitudeMeters>" }
                    if let d = p.distM { x += "<DistanceMeters>\(String(format: "%.1f", d))</DistanceMeters>" }
                    if let bpm = p.bpm { x += "<HeartRateBpm><Value>\(bpm)</Value></HeartRateBpm>" }
                    let runCad = sport == .biking ? nil : p.cad
                    if sport == .biking, let c = p.cad { x += "<Cadence>\(c)</Cadence>" }
                    if runCad != nil || p.watts != nil {
                        x += "<Extensions><TPX xmlns=\"http://www.garmin.com/xmlschemas/ActivityExtension/v2\">"
                        if let c = runCad { x += "<RunCadence>\(c)</RunCadence>" }
                        if let w = p.watts { x += "<Watts>\(w)</Watts>" }
                        x += "</TPX></Extensions>"
                    }
                    x += "</Trackpoint>\n"
                }
                x += "</Track>\n"
            }
            x += "</Lap>\n"
        }
        if let notes, !notes.isEmpty { x += "<Notes>\(escape(notes))</Notes>\n" }
        x += "</Activity>\n</Activities>\n</TrainingCenterDatabase>\n"
        return Data(x.utf8)
    }

    /// Readings inside the session with a usable value, in time order.
    static func clean(_ xs: [SensorSample], _ startTs: Int, _ endTs: Int) -> [SensorSample] {
        xs.filter { $0.ts >= startTs && $0.ts <= endTs && $0.value > 0 }.sorted { $0.ts < $1.ts }
    }

    /// Heart-rate samples, GPS fixes and sensor readings on one per-second timeline, with the cumulative
    /// GPS distance at each fix. Shared with ``RouteExporter``, so a FIT or GPX file carries the same
    /// points as the TCX. Every input must be sorted by time.
    static func timeline(samples: [ActivityHRSample], fixes: [RouteSample],
                         power: [SensorSample] = [], cadence: [SensorSample] = [])
        -> (order: [Int], points: [Int: Point], fixDist: [Double]) {
        // Cumulative GPS distance at each fix.
        var fixDist: [Double] = []
        for (i, f) in fixes.enumerated() {
            let step = i == 0 ? 0 : ActivityFileImporter.haversineMeters(
                RoutePoint(lat: fixes[i - 1].lat, lon: fixes[i - 1].lon), RoutePoint(lat: f.lat, lon: f.lon))
            fixDist.append((fixDist.last ?? 0) + step)
        }
        let altFixes = fixes.filter { $0.altM?.isFinite == true }

        // One point per second: a sample's bpm, a fix's position, or both.
        var points: [Int: Point] = [:]
        for s in samples { points[s.ts] = Point(bpm: s.bpm) }
        for (i, f) in fixes.enumerated() {
            let own = points[f.ts]?.bpm
            points[f.ts] = Point(lat: f.lat, lon: f.lon, altM: f.altM?.isFinite == true ? f.altM : nil,
                                 distM: fixDist[i], bpm: own)
        }
        for r in power { points[r.ts, default: Point()].watts = r.value }
        for r in cadence { points[r.ts, default: Point()].cad = r.value }
        let order = points.keys.sorted()
        for ts in order {
            guard var p = points[ts] else { continue }
            if p.lat == nil {
                p.distM = interpolate(ts, fixes.map(\.ts), fixDist)
                p.altM = interpolate(ts, altFixes.map(\.ts), altFixes.compactMap(\.altM))
            }
            if p.bpm == nil { p.bpm = nearestBpm(to: ts, in: samples) }
            if p.watts == nil { p.watts = nearest(to: ts, in: power) }
            if p.cad == nil { p.cad = nearest(to: ts, in: cadence) }
            points[ts] = p
        }
        return (order, points, fixDist)
    }

    static func nearestBpm(to ts: Int, in samples: [ActivityHRSample]) -> Int? {
        nearest(to: ts, count: samples.count, ts: { samples[$0].ts }, value: { samples[$0].bpm })
    }

    static func nearest(to ts: Int, in readings: [SensorSample]) -> Int? {
        nearest(to: ts, count: readings.count, ts: { readings[$0].ts }, value: { readings[$0].value })
    }

    /// The value of the reading closest to `ts`, if one is within ``hrMatchSeconds``. Readings are sorted.
    private static func nearest(to ts: Int, count: Int, ts at: (Int) -> Int, value: (Int) -> Int) -> Int? {
        // Binary search for the first reading at or after ts, then compare it with its predecessor.
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if at(mid) < ts { lo = mid + 1 } else { hi = mid }
        }
        var best: Int?
        for i in [lo - 1, lo] where i >= 0 && i < count {
            if best == nil || abs(at(i) - ts) < abs(at(best!) - ts) { best = i }
        }
        guard let best, abs(at(best) - ts) <= hrMatchSeconds else { return nil }
        return value(best)
    }

    /// The value at `ts` on the line through the two surrounding samples. Nil outside `xs`'s range.
    static func interpolate(_ ts: Int, _ xs: [Int], _ ys: [Double]) -> Double? {
        guard let first = xs.first, let last = xs.last, ts >= first, ts <= last else { return nil }
        var lo = 0, hi = xs.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if xs[mid] < ts { lo = mid + 1 } else { hi = mid }
        }
        if xs[lo] == ts || lo == 0 { return ys[lo] }
        let t = Double(ts - xs[lo - 1]) / Double(xs[lo] - xs[lo - 1])
        return ys[lo - 1] + (ys[lo] - ys[lo - 1]) * t
    }

    private static let isoFormatter = SharedISO8601Formatter([.withInternetDateTime])

    private static func iso(_ ts: Int) -> String {
        isoFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
