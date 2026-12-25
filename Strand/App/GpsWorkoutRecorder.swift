import Foundation
import Combine
import CoreLocation
#if os(iOS)
import CoreMotion
#endif
import Observation
import StrandAnalytics
import StrandFitness

// MARK: - GPS workout recording on Apple (#524)
//
// Android has recorded a GPS route for distance-type workouts (run / ride / walk / hike) since #215 via
// a process-level `GpsSession` + a foreground `LocationManager` stream; iOS and Mac never did, so a
// manually-started run banked HR + Effort but no route or GPS distance. This file is the Apple analogue,
// built ADDITIVELY alongside the existing manual-workout lifecycle — it never touches WHOOP, scoring,
// or the HR-window capture path.
//
// It splits into four pure-or-thin pieces so the geo math and the persist round-trip are unit-testable
// off any platform location stack:
//
//   • `RouteMath`   — pure Haversine distance, pace, and the Google "Encoded Polyline Algorithm Format"
//                     (precision 5). A byte-for-byte Swift port of Android `com.noop.analytics.RouteMath`
//                     so a route encoded on one platform decodes identically on the other (the polyline
//                     round-trips through the same local stores / exports as every other workout value).
//   • `TrackFilter` — pure, stateful fix gate: drops low-accuracy fixes and physically-impossible jumps,
//                     mirroring Android `TrackFilter` (50 m accuracy gate, ~12 m/s speed gate). Bounds the
//                     UNTRUSTED stream of OS location fixes before any of it reaches the stored route.
//   • `RouteStore`  — a tiny on-device side-store (UserDefaults) keyed by a workout's natural key
//                     (startTs + sport), holding the encoded polyline, distance, and captured point
//                     measurements for that session. `WorkoutRow` has no route column on Apple, so the
//                     route lives here and is read back by WorkoutDetailView — like `moments` / `sleepMarks` /
//                     the durable active-workout snapshot already persist on Apple. On-device only; never
//                     leaves the phone.
//   • `GpsWorkoutRecorder` — the thin CoreLocation wrapper. Requests When-In-Use, streams fixes through
//                     `TrackFilter` into an accumulating route, and exposes live distance/pace. FAILS
//                     SAFE everywhere: on a Mac with no location hardware, or when permission is denied /
//                     restricted, it simply records nothing rather than crashing, so the workout still
//                     banks HR + Effort without a route (parity with Android #101).

// MARK: - RouteMath (pure; Android parity)

/// Pure geo math for GPS workouts — no platform types, fully unit-testable. A Swift port of Android
/// `RouteMath`: Haversine distance, pace, and precision-5 encoded polylines, so a route is identical on
/// both platforms.
enum RouteMath {

    /// One geographic point. Plain `Double` lat/lon — not a `CLLocationCoordinate2D` — so the math stays
    /// platform-free and testable without CoreLocation.
    struct LatLng: Equatable {
        let lat: Double
        let lon: Double
        init(_ lat: Double, _ lon: Double) { self.lat = lat; self.lon = lon }
    }

    private static let earthR = 6_371_000.0 // metres

    /// Great-circle distance between two points, in metres (Haversine). Matches Android exactly.
    static func haversineMeters(_ a: LatLng, _ b: LatLng) -> Double {
        let dLat = (b.lat - a.lat) * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let s = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return earthR * 2 * atan2(sqrt(s), sqrt(1 - s))
    }

    /// Total route length in metres — the sum of consecutive Haversine legs. 0 for < 2 points. A point
    /// index in `breaks` starts a new stretch after a pause: the leg into it was not run, so it is left out.
    static func totalMeters(_ points: [LatLng], breaks: Set<Int> = []) -> Double {
        guard points.count > 1 else { return 0 }
        var sum = 0.0
        for i in 1..<points.count where !breaks.contains(i) { sum += haversineMeters(points[i - 1], points[i]) }
        return sum
    }

    /// Seconds per kilometre, or nil when distance is zero (pace undefined). Matches Android.
    static func paceSecPerKm(meters: Double, seconds: Double) -> Double? {
        meters <= 0 ? nil : seconds / (meters / 1000.0)
    }

    /// Wall-clock workout time minus completed pauses, in seconds. Kept pure so pause accounting used
    /// by the live GPS pace can be pinned without constructing a CoreLocation manager in tests.
    static func activeElapsedSeconds(startMs: Int64, nowMs: Int64, pausedDurationMs: Int64) -> Double {
        Double(nowMs - startMs - pausedDurationMs) / 1000.0
    }

    // MARK: Encoded Polyline Algorithm Format, precision 5

    /// Encode a route to a compact polyline string (Google precision-5 format). Identical output to
    /// Android `RouteMath.encode` for the same points, so the stored string is cross-platform.
    static func encode(_ points: [LatLng]) -> String {
        var out = ""
        var prevLat = 0, prevLon = 0
        for p in points {
            let lat = Int((p.lat * 1e5).rounded())
            let lon = Int((p.lon * 1e5).rounded())
            encodeSigned(lat - prevLat, into: &out)
            encodeSigned(lon - prevLon, into: &out)
            prevLat = lat
            prevLon = lon
        }
        return out
    }

    /// Decode a polyline string back to points. Bounds-checked: an untrusted / corrupt string yields the
    /// points it can parse and stops cleanly at the end (never reads past the buffer). Matches Android.
    static func decode(_ encoded: String) -> [LatLng] {
        var out: [LatLng] = []
        let chars = Array(encoded.unicodeScalars)
        var i = 0
        var lat = 0, lon = 0
        while i < chars.count {
            guard let dLat = decodeSigned(chars, &i) else { break }
            guard let dLon = decodeSigned(chars, &i) else { break }
            lat += dLat
            lon += dLon
            let p = LatLng(Double(lat) / 1e5, Double(lon) / 1e5)
            // Drop anything off the surface of the earth — a defensive gate on a decoded-from-disk value.
            if (-90...90).contains(p.lat) && (-180...180).contains(p.lon) { out.append(p) }
        }
        return out
    }

    private static func encodeSigned(_ v: Int, into out: inout String) {
        var value = v < 0 ? ~(v << 1) : (v << 1)
        while value >= 0x20 {
            out.unicodeScalars.append(Unicode.Scalar((0x20 | (value & 0x1f)) + 63)!)
            value >>= 5
        }
        out.unicodeScalars.append(Unicode.Scalar(value + 63)!)
    }

    /// Decode one signed varint starting at `i`, advancing `i`. Returns nil if the buffer ends mid-value
    /// (a truncated / corrupt string) so the caller stops rather than over-reading.
    private static func decodeSigned(_ chars: [Unicode.Scalar], _ i: inout Int) -> Int? {
        var result = 0, shift = 0, b = 0
        repeat {
            guard i < chars.count else { return nil }
            b = Int(chars[i].value) - 63
            // A byte must be a valid polyline character (>= 63 once 63 is subtracted, i.e. >= 0).
            guard b >= 0 else { return nil }
            i += 1
            result |= (b & 0x1f) << shift
            shift += 5
            // Guard against a maliciously long run inflating `shift` past Int width.
            if shift > 35 { return nil }
        } while b >= 0x20
        return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
    }
}

// MARK: - TrackFilter (pure; Android parity)

/// A raw GPS reading before filtering. Mirrors Android `RawFix`.
struct RawFix: Equatable {
    let lat: Double
    let lon: Double
    let accuracyM: Double   // horizontal accuracy radius; < 0 from CoreLocation means "invalid"
    let tMs: Int64          // fix time, ms since epoch
    /// GPS altitude above sea level, metres, when CoreLocation stated a usable vertical accuracy.
    var altM: Double? = nil
}

/// Pure, stateful fix gate: drops low-accuracy fixes and physically-impossible jumps, returning the
/// accepted point or nil. Keeps the last accepted fix to gate the next. A direct port of Android
/// `TrackFilter` (so a weak-signal run admits the same legitimate fixes and rejects the same teleports).
final class TrackFilter {
    // 50 m is the realistic consumer-GPS gate during activity (Strava-class apps use ~50 m). The speed
    // gate below still rejects teleports, so the looser accuracy gate admits legitimate running fixes
    // without letting GPS jumps inflate the track. Identical thresholds to Android (#324).
    private let maxAccuracyM: Double
    private let maxSpeedMps: Double   // ~43 km/h; well above running, below GPS teleports
    private var last: RawFix?

    init(maxAccuracyM: Double = 50, maxSpeedMps: Double = 12) {
        self.maxAccuracyM = maxAccuracyM
        self.maxSpeedMps = maxSpeedMps
    }

    /// The speed gate for a sport. A ride or a ski run goes well past 43 km/h, and a gate below the
    /// wearer's real speed rejects every fix after the first (the last accepted fix never moves).
    /// 30 m/s (108 km/h) still rejects GPS teleports.
    static func maxSpeedMps(sport: String) -> Double {
        ["Cycling", "Skiing", "Snowboarding", "Sailing"].contains(sport) ? 30 : 12
    }

    /// Accept a fix or reject it (nil). Rejects: an invalid / too-coarse accuracy, an out-of-range
    /// coordinate, or a jump from the last accepted fix faster than `maxSpeedMps`.
    func accept(_ fix: RawFix) -> RouteMath.LatLng? {
        // CoreLocation reports a negative horizontalAccuracy when the fix is invalid; treat that as a
        // drop, same as an over-coarse reading. (Android sees 0 for "no accuracy"; we treat < 0 as bad.)
        if fix.accuracyM < 0 || fix.accuracyM > maxAccuracyM { return nil }
        guard (-90...90).contains(fix.lat), (-180...180).contains(fix.lon) else { return nil }
        if let prev = last {
            let dt = Double(fix.tMs - prev.tMs) / 1000.0
            if dt > 0 {
                let d = RouteMath.haversineMeters(RouteMath.LatLng(prev.lat, prev.lon),
                                                  RouteMath.LatLng(fix.lat, fix.lon))
                if d / dt > maxSpeedMps { return nil }
            }
        }
        last = fix
        return RouteMath.LatLng(fix.lat, fix.lon)
    }

    /// After a pause the wearer may be anywhere (a lift home, a ferry): the first fix is not judged
    /// against the point before the pause, or every later fix would be dropped against it.
    func restart() { last = nil }

    /// Whether a fix could plausibly follow a point captured earlier, by the same speed rule `accept`
    /// applies between consecutive fixes.
    ///
    /// `accept` cannot answer this at the seam a restored route creates. Seeding `last` with the banked
    /// point would stall the track for good if the wearer resumed somewhere else, because a rejected fix
    /// deliberately does NOT advance `last`, so every later fix would be measured against the same stale
    /// point and dropped. This is the same arithmetic, asked once, without touching the filter's state.
    func couldFollow(_ fix: RawFix, from lat: Double, _ lon: Double, at fromMs: Int64) -> Bool {
        let dt = Double(fix.tMs - fromMs) / 1000.0
        guard dt > 0 else { return false }
        let d = RouteMath.haversineMeters(RouteMath.LatLng(lat, lon), RouteMath.LatLng(fix.lat, fix.lon))
        return d / dt <= maxSpeedMps
    }
}

// MARK: - RouteStore (on-device side-store)

/// A waypoint with the measurements captured by CoreLocation. Accuracy is horizontal metres and time is
/// milliseconds since epoch, matching `RawFix` without introducing CoreLocation into persisted data.
struct WorkoutRoutePoint: Equatable, Codable {
    var lat: Double
    var lon: Double
    var accuracyM: Double
    var tMs: Int64
    /// Height above sea level in metres: the barometer-fused absolute altitude where the phone has one,
    /// else GPS altitude, else the source's own (Strava, Apple Health). Draws the profile; never summed.
    var altM: Double? = nil
    /// Barometric height relative to the session's start, in metres. The only height climb is counted from.
    var baroM: Double? = nil
    /// The first point after a pause: the leg into it is not distance, time or a split. Absent otherwise.
    var afterPause: Bool? = nil
}

/// The route persisted for one finished workout: an encoded polyline, its GPS distance, and (when
/// available) the original per-point measurements. Legacy entries may not carry point metadata.
struct WorkoutRoute: Equatable, Codable {
    /// Google precision-5 polyline of the captured route (`RouteMath.encode`).
    var polyline: String
    /// Total GPS distance in metres (`RouteMath.totalMeters` of the captured points).
    var distanceM: Double
    /// Original filtered GPS measurements. `nil` for routes saved before this field existed.
    var points: [WorkoutRoutePoint]? = nil

    /// Whether this route has enough trustworthy per-point data to export as a HealthKit time series.
    /// Legacy routes remain drawable from their polyline but must never be exported with guessed values.
    var hasExportableMeasurements: Bool {
        guard let points, points.count >= 2 else { return false }
        var previousTimestamp: Int64?
        for point in points {
            guard point.lat.isFinite, (-90...90).contains(point.lat),
                  point.lon.isFinite, (-180...180).contains(point.lon),
                  point.accuracyM.isFinite, point.accuracyM >= 0, point.tMs > 0 else { return false }
            if let previousTimestamp, point.tMs <= previousTimestamp { return false }
            previousTimestamp = point.tMs
        }
        return true
    }
}

/// The route of a GPS workout WHILE it is running, so an OS kill mid-session cannot silently shorten it.
///
/// `ActiveWorkoutPersistence` already carries the HR side across a kill, and `rehydrateActiveWorkout`
/// re-arms this recorder so fixes resume — which is exactly what made the gap quiet rather than obvious.
/// The restored session ended with a route that began at relaunch and a `distanceM` to match, presented
/// as the whole thing: a short route and a short distance are worse than none, because both look real.
///
/// Only the points are stored. `track` and `routePoints` are appended in lockstep and `TrackFilter.accept`
/// returns the fix's own coordinates, so the track is derivable and storing both would be two copies of
/// one path that could disagree.
///
/// Written in batches of new points on a background queue, so a long route is never encoded again whole on the
/// main actor (15,000 points took 20 ms a write). Each batch keeps its points' pause marks. Never leaves the
/// device. Kept in the bookkeeping store: no view reads it, so a write redraws nothing.
enum ActiveRouteStore {

    /// The whole in-flight route as one value, as builds before the batches wrote it: read on restore, removed on clear.
    static let defaultsKey = "noop.activeWorkoutRoute"
    /// Batch `i` is under `batchKey + i`; `countKey` holds how many there are.
    private static let batchKey = "noop.activeWorkoutRoute.batch."
    private static let countKey = "noop.activeWorkoutRoute.batches"
    /// Set by a resume until the next batch is written: the first point after a relaunch starts a new stretch.
    private static let breakKey = "noop.activeWorkoutRoute.break"

    /// Points captured between writes. At `distanceFilter` 5 m that risks roughly 125 m of route to a
    /// kill, for one small batch per 25 fixes.
    static let pointsPerWrite = 25

    static let store = UserDefaults.bookkeeping(moving: [])
    /// One writer, so batches land in order and a clear lands after every batch written before it.
    private static let writer = DispatchQueue(label: "aura.active-route", qos: .utility)

    /// Pure codec, so the round-trip is unit-testable. An empty array reads back as nil: "nothing captured
    /// yet" and "no workout running" are the same absent answer to a caller.
    static func encode(_ points: [WorkoutRoutePoint]) -> Data? { try? JSONEncoder().encode(points) }

    static func decode(_ data: Data?) -> [WorkoutRoutePoint]? {
        guard let data, !data.isEmpty,
              let points = try? JSONDecoder().decode([WorkoutRoutePoint].self, from: data),
              !points.isEmpty else { return nil }
        return points
    }

    /// Adds `points` after the ones already written, off the main actor.
    static func append(_ points: [WorkoutRoutePoint], into defaults: UserDefaults = store) {
        guard !points.isEmpty else { return }
        writer.async {
            guard let data = encode(points) else { return }
            let n = defaults.integer(forKey: countKey)
            defaults.set(data, forKey: batchKey + String(n))
            defaults.set(n + 1, forKey: countKey)
            defaults.removeObject(forKey: breakKey)
        }
    }

    /// A resume: the next point starts a new stretch, also when the app is closed before it is written.
    static func markBreak(into defaults: UserDefaults = store) {
        writer.async { defaults.set(true, forKey: breakKey) }
    }

    static func breakPending(in defaults: UserDefaults = store) -> Bool {
        writer.sync { defaults.bool(forKey: breakKey) }
    }

    static func load(from defaults: UserDefaults = store) -> [WorkoutRoutePoint]? {
        writer.sync {
            let older = decode((defaults === store ? UserDefaults.standard : defaults).data(forKey: defaultsKey)) ?? []
            let batches = (0..<defaults.integer(forKey: countKey)).flatMap { decode(defaults.data(forKey: batchKey + String($0))) ?? [] }
            let points = older + batches
            return points.isEmpty ? nil : points
        }
    }

    static func clear(from defaults: UserDefaults = store) {
        writer.sync {
            for i in 0..<defaults.integer(forKey: countKey) { defaults.removeObject(forKey: batchKey + String(i)) }
            defaults.removeObject(forKey: countKey)
            defaults.removeObject(forKey: breakKey)
            (defaults === store ? UserDefaults.standard : defaults).removeIfPresent(forKey: defaultsKey)
        }
    }
}

/// Per-workout GPS point measurements, held in one `UserDefaults` key EACH rather than in `RouteStore`'s
/// map. Never leaves the device.
///
/// A point array is around thirteen times the size of the polyline that encodes the same path, roughly 75
/// bytes of JSON per fix against six, and with `distanceFilter` at 5 m a 10 km run is about 2000 fixes. Kept
/// in the routes map, 400 of those would be tens of megabytes that EVERY `RouteStore.load` decodes in full
/// to answer one key: the same cost `RouteStore.storeAll` already exists to avoid on the write side, and the
/// detail screen pays it just to draw a polyline it does not need points for. One key per workout keeps the
/// routes map the handful of bytes its cap assumes, and leaves the heavy series to the one reader that wants
/// it, a blob at a time.
enum RoutePointStore {

    /// `UserDefaults` key for one workout's points, suffixed with the same natural key `RouteStore` uses.
    static func defaultsKey(for mapKey: String) -> String { "noop.workoutRoutePoints." + mapKey }

    /// Encode / decode are pure so the round-trip is unit-testable. An empty array reads back as nil, so
    /// "recorded no points" and "saved before points existed" are the same absent answer to a caller.
    static func encode(_ points: [WorkoutRoutePoint]) -> Data? { try? JSONEncoder().encode(points) }

    static func decode(_ data: Data?) -> [WorkoutRoutePoint]? {
        guard let data, !data.isEmpty,
              let points = try? JSONDecoder().decode([WorkoutRoutePoint].self, from: data),
              !points.isEmpty else { return nil }
        return points
    }

    static func load(for mapKey: String, from defaults: UserDefaults = .standard) -> [WorkoutRoutePoint]? {
        decode(defaults.data(forKey: defaultsKey(for: mapKey)))
    }

    /// Persist or clear one workout's points. nil / empty removes the key rather than storing a placeholder.
    static func store(_ points: [WorkoutRoutePoint]?, for mapKey: String,
                      into defaults: UserDefaults = .standard) {
        guard let points, !points.isEmpty, let data = encode(points) else {
            defaults.removeObject(forKey: defaultsKey(for: mapKey))
            return
        }
        defaults.set(data, forKey: defaultsKey(for: mapKey))
    }

    static func remove(for mapKey: String, from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey(for: mapKey))
    }
}

/// On-device persistence for finished GPS routes, keyed by a workout's natural key (startTs + sport) so a
/// saved row can look its route back up. The shared `WhoopStore.WorkoutRow` carries no route column on
/// Apple, so the polyline lives here — mirroring how `moments` / `sleepMarks` / the active-workout
/// snapshot already persist to `UserDefaults`. Never leaves the device.
///
/// The codec (`encodeMap` / `decodeMap`) is pure (no `UserDefaults` dependency) so the persist round-trip
/// is unit-testable; `store` / `load` / `remove` just thread a `UserDefaults` through it. Bounded so a
/// long-lived install can't grow the blob without limit.
enum RouteStore {

    /// Single `UserDefaults` key holding a JSON `[key: WorkoutRoute]` map. Namespaced like `moments`.
    static let defaultsKey = "noop.workoutRoutes"

    /// Cap on stored routes — newest kept, oldest evicted (keys sort by the leading startTs). A route is
    /// a handful of bytes, but this keeps the map from growing unboundedly across an install's lifetime.
    static let maxRoutes = 400

    /// Natural key for a session's route: "<startTs>|<sport>". Stable across launches; matches the
    /// `WorkoutRow` natural key the detail screen reads. Sport is included so two sessions that share a
    /// start second (different sports) never collide.
    static func key(startTs: Int, sport: String) -> String { "\(startTs)|\(sport)" }

    /// Encode a route map to JSON. Drops any entry whose distance isn't a finite, non-negative number
    /// FIRST — JSON has no representation for NaN/Inf, so a single corrupt distance would otherwise make
    /// `JSONEncoder` throw and take the WHOLE map down with it (silently losing every valid route). We
    /// sanitise per-entry so one bad row can never poison the blob. Returns nil only if encoding the
    /// already-clean map fails (never expected for this shape).
    static func encodeMap(_ map: [String: WorkoutRoute]) -> Data? {
        let clean = map.filter { $0.value.distanceM.isFinite && $0.value.distanceM >= 0 }
        return try? JSONEncoder().encode(clean)
    }

    /// Decode a route map from JSON, dropping any entry whose distance isn't a finite, non-negative
    /// number — never trust the persisted blob to be clean (belt-and-braces with `encodeMap`'s sanitise).
    /// nil/garbage yields an empty map.
    static func decodeMap(_ data: Data?) -> [String: WorkoutRoute] {
        guard let data, !data.isEmpty,
              let raw = try? JSONDecoder().decode([String: WorkoutRoute].self, from: data) else { return [:] }
        return raw.filter { $0.value.distanceM.isFinite && $0.value.distanceM >= 0 }
    }

    /// Read the whole stored map (bound-checked).
    static func loadMap(from defaults: UserDefaults = .standard) -> [String: WorkoutRoute] {
        decodeMap(defaults.data(forKey: defaultsKey))
    }

    /// Whether a session has a stored route. The keys are read from the map once and kept until a route is
    /// stored or removed, so a list can ask per row without decoding every polyline each time.
    static func hasRoute(startTs: Int, sport: String, in defaults: UserDefaults = .standard) -> Bool {
        let k = key(startTs: startTs, sport: sport)
        guard defaults === UserDefaults.standard else { return loadMap(from: defaults)[k] != nil }
        return keyCache.keys { Set(loadMap(from: defaults).keys) }.contains(k)
    }

    private static let keyCache = RouteKeyCache()

    /// Forget the cached route keys, after routes arrived from outside `store` (a backup).
    static func resetKeyCache() { keyCache.reset() }

    /// Moves after every change to the stored routes, so a reader can tell that nothing came or went.
    static var changes: Int { keyCache.resets }

    /// The route for a finished workout, or nil if none was recorded.
    static func load(startTs: Int, sport: String, from defaults: UserDefaults = .standard) -> WorkoutRoute? {
        loadMap(from: defaults)[key(startTs: startTs, sport: sport)]
    }

    /// Persist `route` for a workout, evicting the oldest entries if the cap is exceeded. A no-op when the
    /// route has no usable polyline (so we never store an empty placeholder — honest "no route").
    static func store(_ route: WorkoutRoute, startTs: Int, sport: String,
                      into defaults: UserDefaults = .standard) {
        storeAll([(route, startTs, sport)], into: defaults)
    }

    /// Persist MANY routes in one blob rewrite.
    ///
    /// `store` reads, decodes, mutates, re-encodes and writes the whole map. That is right for the
    /// recorder, which calls it once when a workout ends. An IMPORT calls it per workout, and the map is
    /// capped at [maxRoutes], so N imported routes cost N full decode/encode cycles of a map that grows
    /// to 400 entries: at roughly 7 KB per polyline (an hour at 1 Hz) a 500-workout first import churns
    /// on the order of a gigabyte of JSON through `UserDefaults`, on a phone. Batching makes it one pass.
    ///
    /// Eviction is unchanged and applied ONCE after the whole batch, so an import that overflows the cap
    /// drops the oldest by `startTs` exactly as a sequence of single stores would have — and since
    /// imported history is older than anything recorded since, a large import evicts its own oldest
    /// entries rather than the routes this device recorded.
    ///
    /// `keepExisting` is for imports: a session that already has a route (the one Aura recorded) keeps it,
    /// so another app's copy of the same run never replaces it.
    static func storeAll(_ entries: [(route: WorkoutRoute, startTs: Int, sport: String)],
                         into defaults: UserDefaults = .standard, keepExisting: Bool = false) {
        let usable = entries.filter { !$0.route.polyline.isEmpty }
        guard !usable.isEmpty else { return }
        var map = loadMap(from: defaults)
        defer { keyCache.reset() }
        var summaries: [String: RouteTrophyStore.Summary] = [:]
        for e in usable {
            let k = key(startTs: e.startTs, sport: e.sport)
            if keepExisting, map[k] != nil { continue }
            summaries[k] = RouteTrophyStore.summary(e.route)
            // The map holds the polyline only. Points go to their own key (`RoutePointStore`), so the map
            // stays small enough for the every-read full decode its cap assumes.
            var light = e.route
            light.points = nil
            map[k] = light
            RoutePointStore.store(e.route.points, for: k, into: defaults)
        }
        if map.count > maxRoutes {
            // Keys lead with the startTs, so a lexicographic sort by the numeric prefix evicts the oldest.
            let ordered = map.keys.sorted { lhs, rhs in
                (Int(lhs.split(separator: "|").first ?? "") ?? 0)
                    < (Int(rhs.split(separator: "|").first ?? "") ?? 0)
            }
            for k in ordered.prefix(map.count - maxRoutes) {
                map.removeValue(forKey: k)
                // Evict the points with the route, or their keys would outlive it forever.
                RoutePointStore.remove(for: k, from: defaults)
            }
        }
        RouteTrophyStore.add(summaries, into: defaults)
        guard let data = encodeMap(map) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    /// Remove a workout's route (used when a session is deleted; keeps the side-store from leaking).
    static func remove(startTs: Int, sport: String, from defaults: UserDefaults = .standard) {
        defer { keyCache.reset() }
        var map = loadMap(from: defaults)
        RoutePointStore.remove(for: key(startTs: startTs, sport: sport), from: defaults)
        RouteTrophyStore.remove(key(startTs: startTs, sport: sport), from: defaults)
        guard map.removeValue(forKey: key(startTs: startTs, sport: sport)) != nil,
              let data = encodeMap(map) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    /// The route WITH its recorded point measurements, for the one caller that needs them (the HealthKit
    /// route export). Everything that only draws the path uses `load`, which never touches the points.
    /// A loop passes the map it decoded once (`loadMap`) as `map`, so each row does not decode it again.
    static func loadWithPoints(startTs: Int, sport: String,
                               from defaults: UserDefaults = .standard,
                               in map: [String: WorkoutRoute]? = nil) -> WorkoutRoute? {
        let k = key(startTs: startTs, sport: sport)
        guard var route = (map ?? loadMap(from: defaults))[k] else { return nil }
        route.points = RoutePointStore.load(for: k, from: defaults)
        return route
    }
}

/// Each route summarised once for the trophies (`TrophySources.RouteSummary`): its barometric climb and the map
/// squares it covered, worked out when the route is saved while its points are in memory. Kept apart from
/// `RouteStore` and never evicted with it, so a lifetime count does not shrink when an old route leaves the capped
/// map; a summary goes only with its session. Backed up in `routes.plist` (`BackupRoutes`), since an evicted route
/// cannot give it again.
enum RouteTrophyStore {
    static let defaultsKey = "noop.trophies.routes.v1"

    struct Summary: Codable, Equatable {
        var climbM: Double?
        var squares: [Int]
    }

    /// The climb counts the barometer only (GPS height is never summed); squares come from the points, else the
    /// polyline of a route saved before points existed.
    static func summary(_ route: WorkoutRoute) -> Summary {
        let path = route.points.map { $0.map { (lat: $0.lat, lon: $0.lon) } }
            ?? RouteMath.decode(route.polyline).map { (lat: $0.lat, lon: $0.lon) }
        let baro = route.points?.compactMap(\.baroM) ?? []
        return Summary(climbM: baro.count >= 2 ? ElevationProfile.climb(barometric: baro).gainM : nil,
                       squares: TrophySources.RouteSummary.squares(path))
    }

    static func load(from defaults: UserDefaults = .standard) -> [String: Summary] {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode([String: Summary].self, from: $0) } ?? [:]
    }

    /// Adds summaries in one write; a route saved again replaces its summary.
    static func add(_ new: [String: Summary], into defaults: UserDefaults = .standard) {
        guard !new.isEmpty else { return }
        let old = load(from: defaults)
        let all = old.merging(new) { _, saved in saved }
        guard all != old, let data = try? JSONEncoder().encode(all) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    static func remove(_ key: String, from defaults: UserDefaults = .standard) {
        var all = load(from: defaults)
        guard all.removeValue(forKey: key) != nil, let data = try? JSONEncoder().encode(all) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    /// A restore adds the backup's summaries to the phone's; the phone's own wins for the same session.
    static func merged(phone: Data?, backup: Data) -> Data? {
        let decoder = JSONDecoder()
        guard let theirs = try? decoder.decode([String: Summary].self, from: backup) else { return phone }
        guard let phone, let ours = try? decoder.decode([String: Summary].self, from: phone) else { return backup }
        return try? JSONEncoder().encode(ours.merging(theirs) { mine, _ in mine })
    }
}

/// The stored route keys, behind a lock: the workout list asks from any thread.
final class RouteKeyCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cached: Set<String>?
    private var count = 0

    var resets: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    func keys(_ load: () -> Set<String>) -> Set<String> {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let loaded = load()
        cached = loaded
        return loaded
    }

    func reset() {
        lock.lock(); cached = nil; count += 1; lock.unlock()
    }
}

// MARK: - GpsWorkoutRecorder (CoreLocation wrapper)

/// Records the route of an in-flight GPS workout from CoreLocation. Thin and fail-safe: requests
/// When-In-Use authorization, streams fixes through `TrackFilter`, and accumulates the route + live
/// distance/pace. The owning `AppModel` starts it when a distance-type sport is begun and reads the final
/// route on End.
///
/// Availability:
///   • iOS — full GPS. (The Info.plist must carry `NSLocationWhenInUseUsageDescription`, and the iOS
///     target's `UIBackgroundModes` should include `location` for the route to keep accruing while the
///     screen is off, mirroring Android's foreground service. See the lane's notes.)
///   • macOS — `CLLocationManager` exists but most Macs have no GPS; if no fixes arrive the route simply
///     stays empty. Either way nothing crashes.
///
/// `@MainActor` so its observed live values drive SwiftUI directly. CoreLocation delivers its
/// delegate callbacks on the run loop the manager was created on — here the main thread — so MainActor
/// isolation is sound; the `@preconcurrency CLLocationManagerDelegate` extension below lets this
/// `@MainActor` type satisfy the nonisolated delegate requirements (the same idiom `StandardHRSource`
/// uses for its CoreBluetooth delegate).
@MainActor
@Observable
final class GpsWorkoutRecorder: NSObject {

    /// True while a route is being recorded. The active-workout card can show a "GPS" pill off this.
    private(set) var isRecording = false
    /// Live route distance in metres (0 until two accepted fixes). Honest: 0 when nothing was captured.
    /// `distanceMChanges` is for the Live Activity: it sends before the value lands and replays the current value
    /// on subscribe.
    private(set) var distanceM: Double = 0 {
        willSet { distanceMChanges.send(newValue) }
    }
    let distanceMChanges = CurrentValueSubject<Double, Never>(0)
    /// Live pace in seconds per kilometre, or nil when distance is still zero (pace undefined).
    private(set) var paceSecPerKm: Double?
    /// Number of accepted route points so far (lets the UI distinguish "recording, no fix yet" from "off").
    private(set) var pointCount = 0

    /// Location and the barometer are asked for by the first workout with a route, not at every launch.
    @ObservationIgnored private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        // ~5 m between callbacks; TrackFilter still gates on accuracy + speed. Matches the cadence intent
        // of Android's 2 s / 0 m platform request (let the filter, not the platform, do the gating).
        manager.distanceFilter = 5
        #if os(iOS)
        // Keep the route accruing while the screen is off, matching Android's foreground-service capture.
        // Safe only because the iOS target declares the `location` UIBackgroundMode (project.yml); setting
        // this without that mode would crash when updates start.
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .fitness
        #endif
        knownStatus = manager.authorizationStatus
        return manager
    }()
    /// The location permission last acted on. iOS reports it once for every new manager, which is now during the
    /// first session: only a change may start the updates again.
    @ObservationIgnored private var knownStatus: CLAuthorizationStatus?
    #if os(iOS)
    /// The barometer, read beside the route so each point carries its height and the climb can be counted.
    @ObservationIgnored private lazy var altimeter = CMAltimeter()
    #endif
    /// Latest barometric height since the session started (offset across pauses) and latest absolute altitude.
    @ObservationIgnored private var baroM: Double?
    @ObservationIgnored private var baroOffset = 0.0
    @ObservationIgnored private var absoluteAltM: Double?
    @ObservationIgnored private var filter = TrackFilter()
    @ObservationIgnored private var track: [RouteMath.LatLng] = []
    /// Indexes in `track` of the first point after each pause (`RouteMath.totalMeters` leaves the leg into it out).
    @ObservationIgnored private var segmentStarts: Set<Int> = []
    /// Set by a resume: the next accepted point starts a new stretch.
    @ObservationIgnored private var breakNext = false
    @ObservationIgnored private var routePoints: [WorkoutRoutePoint] = []
    /// Points already written to `ActiveRouteStore`, so the throttle counts new ones rather than re-writing.
    @ObservationIgnored private var persistedPointCount = 0
    /// The last banked point a `restore` adopted, until the first fix after it has been judged against it.
    @ObservationIgnored private var restoredSeam: WorkoutRoutePoint?
    @ObservationIgnored private var startMs: Int64 = 0
    @ObservationIgnored private var pausedAtMs: Int64?
    @ObservationIgnored private var pausedDurationMs: Int64 = 0

    /// The tagged sink for the `.workouts` route lines, wired by AppModel to `live.append(log:domain:)`.
    /// Default nil (inert). Diagnostic only - it never changes the route.
    @ObservationIgnored var workoutsLog: ((String) -> Void)?
    /// Each fix's speed (m/s, negative when unknown) and time (seconds since the epoch), held or not: auto-pause
    /// watches it to see the wearer stop and start again.
    @ObservationIgnored var onSpeed: ((Double, Double) -> Void)?
    /// Every raw fix, for following a planned route on the phone.
    @ObservationIgnored var onFix: ((CLLocation) -> Void)?
    /// Auto-paused: location keeps running so a restart is seen, but no point is added to the route.
    @ObservationIgnored private(set) var holding = false

    /// Begin recording a fresh route for a workout started at `startMs` (unix milliseconds). Requests
    /// When-In-Use if not yet decided (on iOS, through `requestPermission` from the live screen); fails safe (records nothing) if denied /
    /// restricted / unavailable.
    /// A re-arm resets the track. Returns immediately — fixes arrive asynchronously via the delegate.
    func start(startMs: Int64, sport: String) {
        track.removeAll()
        routePoints.removeAll()
        segmentStarts.removeAll()
        breakNext = false
        // A fresh arm owns no earlier route. Clearing here also drops one left behind by a session that
        // was killed and never ended, so it cannot be adopted by the next workout.
        persistedPointCount = 0
        restoredSeam = nil
        ActiveRouteStore.clear()
        filter = TrackFilter(maxSpeedMps: TrackFilter.maxSpeedMps(sport: sport))
        self.startMs = startMs
        pausedAtMs = nil
        pausedDurationMs = 0
        distanceM = 0
        paceSecPerKm = nil
        pointCount = 0
        baroM = nil
        baroOffset = 0
        absoluteAltM = nil
        isRecording = true

        switch manager.authorizationStatus {
        case .notDetermined:
            // Updates begin in `locationManagerDidChangeAuthorization` once the user answers. On iOS the
            // live session screen asks through `requestPermission`, with the route's explanation behind it.
            break
        case .authorizedWhenInUse, .authorizedAlways:
            beginUpdates()
        default:
            // Denied / restricted: stay armed but capture nothing. The workout still banks HR + Effort,
            // and the saved row carries no route (honest "—"), exactly like Android when permission is
            // refused (#101). We do NOT re-prompt — that's the user's Settings choice to reverse.
            break
        }
    }

    /// Re-arm a route after restoring an in-flight workout from disk. Route points themselves are not
    /// persisted mid-session, but the original clock and pause accounting must survive so subsequent
    /// live pace excludes all time the workout spent paused before and across the relaunch.
    func restore(startMs: Int64, sport: String, pausedAtMs: Int64?, pausedDurationMs: Int64) {
        // Read before `start` clears the key, then seed, so a restored session continues the route it was
        // already drawing instead of beginning a second one at relaunch.
        let banked = ActiveRouteStore.load()
        let resumed = ActiveRouteStore.breakPending()
        start(startMs: startMs, sport: sport)
        if let banked {
            routePoints = banked
            track = banked.map { RouteMath.LatLng($0.lat, $0.lon) }
            segmentStarts = Set(banked.indices.filter { banked[$0].afterPause == true })
            persistedPointCount = banked.count
            // After a resume the next point starts a new stretch; it is not judged against the banked end.
            restoredSeam = resumed ? nil : banked.last
            breakNext = resumed
            pointCount = track.count
            distanceM = RouteMath.totalMeters(track, breaks: segmentStarts)
            ActiveRouteStore.append(banked)
            if resumed { ActiveRouteStore.markBreak() }
        }
        self.pausedDurationMs = max(0, pausedDurationMs)
        if let pausedAtMs {
            self.pausedAtMs = pausedAtMs
            manager.stopUpdatingLocation()
            isRecording = false
        }
    }

    /// Stop recording and return the final accumulated route. Safe to call when not recording (returns
    /// whatever was captured, possibly empty). Tears down location updates so no battery is spent after.
    @discardableResult
    func stop() -> [RouteMath.LatLng] {
        // Nothing runs outside a session, and asking would make the location manager only to stop it.
        if isRecording || isPaused {
            manager.stopUpdatingLocation()
            stopAltimeter()
        }
        pausedAtMs = nil
        holding = false
        isRecording = false
        // Both End and Discard come through here, so clearing once covers both. `track` is left alone, so
        // `capturedRoute()` still returns the whole route to whoever is saving it.
        ActiveRouteStore.clear()
        persistedPointCount = 0
        let final = track
        return final
    }

    /// A route session that is paused: still this session's route, just not taking points.
    var isPaused: Bool { pausedAtMs != nil && startMs > 0 }

    /// An armed route whose location question has not been asked yet: the live screen's cue to ask, with
    /// the route explained behind the question.
    var awaitsPermission: Bool { (isRecording || isPaused) && manager.authorizationStatus == .notDetermined }

    /// Called once when the question `requestPermission` put up has been answered.
    @ObservationIgnored private var permissionAnswered: (() -> Void)?

    /// Ask iOS for When-In-Use location; `answered` runs once the user has chosen. Updates begin if they
    /// allow it; either answer leaves the session running.
    func requestPermission(answered: @escaping () -> Void) {
        permissionAnswered = answered
        manager.requestWhenInUseAuthorization()
    }

    func pause() {
        guard isRecording else { return }
        flush()
        pausedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        manager.stopUpdatingLocation()
        stopAltimeter()
        isRecording = false
    }

    /// Auto-pause: stop adding points and stop the clock, but keep listening for movement.
    func hold() {
        guard isRecording, !holding, pausedAtMs == nil else { return }
        flush()
        pausedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        holding = true
    }

    /// Writes the points not written yet.
    private func flush() {
        guard routePoints.count > persistedPointCount else { return }
        ActiveRouteStore.append(Array(routePoints[persistedPointCount...]))
        persistedPointCount = routePoints.count
    }

    /// End an auto-pause: the held time is left out of the pace, and points are taken again.
    func release() {
        guard holding else { return }
        if let pausedAtMs {
            pausedDurationMs += Int64(Date().timeIntervalSince1970 * 1000) - pausedAtMs
            self.pausedAtMs = nil
        }
        holding = false
        breakNext = true
        ActiveRouteStore.markBreak()
        filter.restart()
        // The leg from the banked route is a pause leg now, not a jump to judge.
        restoredSeam = nil
    }

    func resume() {
        guard startMs > 0 else { return }
        holding = false
        if let pausedAtMs {
            pausedDurationMs += Int64(Date().timeIntervalSince1970 * 1000) - pausedAtMs
            self.pausedAtMs = nil
        }
        breakNext = true
        ActiveRouteStore.markBreak()
        filter.restart()
        // The leg from the banked route is a pause leg now, not a jump to judge.
        restoredSeam = nil
        isRecording = true
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            beginUpdates()
        default:
            break
        }
    }

    /// The encoded polyline + distance for the captured route, or nil when fewer than two points landed
    /// (honest: no route drawn unless points were actually captured). Used by `AppModel` to persist via
    /// `RouteStore` when the session ends.
    func capturedRoute() -> WorkoutRoute? {
        guard track.count >= 2 else { return nil }
        return WorkoutRoute(polyline: RouteMath.encode(track),
                            distanceM: RouteMath.totalMeters(track, breaks: segmentStarts),
                            points: routePoints)
    }

    // MARK: Updates

    fileprivate func beginUpdates() {
        // Wrapped: a Mac with no location services, or an OEM quirk, must never crash the app — just
        // record nothing. Mirrors Android's try/catch around requestLocationUpdates (#101).
        guard CLLocationManager.locationServicesEnabled() else { return }
        manager.startUpdatingLocation()
        startAltimeter()
    }

    /// Start the barometer. Relative heights restart at zero on every start, so a resume continues from the
    /// last height before the pause: what changed while paused is not counted, and nothing jumps.
    private func startAltimeter() {
        #if os(iOS)
        guard CMAltimeter.isRelativeAltitudeAvailable() else { return }
        baroOffset = baroM ?? 0
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            MainActor.assumeIsolated { self.baroM = self.baroOffset + data.relativeAltitude.doubleValue }
        }
        if CMAltimeter.isAbsoluteAltitudeAvailable() {
            altimeter.startAbsoluteAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let self, let data, data.accuracy > 0, data.accuracy <= 30 else { return }
                MainActor.assumeIsolated { self.absoluteAltM = data.altitude }
            }
        }
        #endif
    }

    private func stopAltimeter() {
        #if os(iOS)
        altimeter.stopRelativeAltitudeUpdates()
        altimeter.stopAbsoluteAltitudeUpdates()
        #endif
    }

    /// Fold a batch of (already bound-checked at the source) fixes into the route, updating live
    /// distance/pace. No-op when not recording.
    fileprivate func ingest(_ fixes: [RawFix]) {
        guard isRecording, !holding else { return }
        var changed = false
        for fix in fixes {
            if let pt = filter.accept(fix) {
                if let seam = restoredSeam {
                    restoredSeam = nil
                    if !filter.couldFollow(fix, from: seam.lat, seam.lon, at: seam.tMs) {
                        // The wearer is somewhere the banked route cannot reach at running speed, so
                        // joining would add that jump to `totalMeters` and draw a straight line across
                        // ground the strap never saw — the same lie `hrGapSegments` exists to refuse.
                        // Drop the banked prefix instead: that is what this session did before the route
                        // was banked at all, so the worst case is the old behaviour rather than a long
                        // invented one.
                        workoutsLog?("gps route: dropped the banked prefix, the first fix after restore "
                                     + "is further from it than running speed allows")
                        track.removeAll()
                        routePoints.removeAll()
                        segmentStarts.removeAll()
                        distanceM = 0
                        pointCount = 0
                        persistedPointCount = 0
                        ActiveRouteStore.clear()
                    }
                }
                var afterPause: Bool?
                if breakNext {
                    breakNext = false
                    if !track.isEmpty {
                        segmentStarts.insert(track.count)
                        afterPause = true
                    }
                }
                track.append(pt)
                routePoints.append(WorkoutRoutePoint(lat: fix.lat, lon: fix.lon,
                                                     accuracyM: fix.accuracyM, tMs: fix.tMs,
                                                     altM: absoluteAltM ?? fix.altM, baroM: baroM,
                                                     afterPause: afterPause))
                changed = true
            }
        }
        if routePoints.count - persistedPointCount >= ActiveRouteStore.pointsPerWrite { flush() }
        guard changed else { return }
        pointCount = track.count
        distanceM = RouteMath.totalMeters(track, breaks: segmentStarts)
        let elapsed = RouteMath.activeElapsedSeconds(
            startMs: startMs,
            nowMs: Int64(Date().timeIntervalSince1970 * 1000),
            pausedDurationMs: pausedDurationMs
        )
        paceSecPerKm = RouteMath.paceSecPerKm(meters: distanceM, seconds: elapsed)
    }
}

// MARK: - CLLocationManagerDelegate
//
// The queue-less manager (created on main) delivers callbacks on the main thread, so MainActor isolation
// is sound; `@preconcurrency` lets this `@MainActor` type satisfy the nonisolated delegate requirements
// (same pattern as `StandardHRSource`'s CoreBluetooth delegate).

extension GpsWorkoutRecorder: @preconcurrency CLLocationManagerDelegate {

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus != .notDetermined, let answered = permissionAnswered {
            permissionAnswered = nil
            answered()
        }
        guard manager.authorizationStatus != knownStatus else { return }
        knownStatus = manager.authorizationStatus
        guard isRecording else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            beginUpdates()
        case .denied, .restricted:
            // Revoked mid-session: stop streaming but keep whatever route was captured so far (honest).
            manager.stopUpdatingLocation()
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // CoreLocation hands us an UNTRUSTED batch — map to RawFix and let TrackFilter bound-check every
        // field (accuracy, coordinate range, speed) before any of it reaches the stored route.
        for l in locations {
            onSpeed?(l.speed, l.timestamp.timeIntervalSince1970)
            onFix?(l)
        }
        let fixes: [RawFix] = locations.map {
            RawFix(lat: $0.coordinate.latitude,
                   lon: $0.coordinate.longitude,
                   accuracyM: $0.horizontalAccuracy,
                   tMs: Int64($0.timestamp.timeIntervalSince1970 * 1000),
                   altM: $0.verticalAccuracy > 0 && $0.verticalAccuracy <= 30 ? $0.altitude : nil)
        }
        ingest(fixes)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // A transient failure (no fix yet) is normal and self-heals; we never tear down on it. A hard
        // denial arrives via the auth callback instead. Swallow so a GPS hiccup can't crash a workout.
    }
}
