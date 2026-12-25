import Foundation

/// Which points of a route may leave the phone: on a share card, in an exported file, or on Strava and
/// Intervals.icu. Aura's own maps always show the whole route; this only shapes what other people see.
///
/// Three rules for every session, any of which hides a point (`SessionRule` adds one session's own):
/// - the start and the finish: everything within a radius of the first and of the last point, so where a
///   run begins and ends never shows, wherever that is. The radius is varied per session (``varied``), so a
///   series of cut routes cannot be used to work out the circle's centre;
/// - the wearer's places (home, work): everything inside the circle, wherever on the route it falls;
/// - hide all: nothing is shown.
public enum RoutePrivacy {
    public struct Place: Sendable, Equatable, Codable, Identifiable {
        public var id: UUID
        public var name: String
        public var lat: Double
        public var lon: Double
        public var radiusM: Double
        public init(id: UUID = UUID(), name: String, lat: Double, lon: Double, radiusM: Double) {
            self.id = id
            self.name = name
            self.lat = lat
            self.lon = lon
            self.radiusM = radiusM
        }
    }

    /// What the wearer hid of one session, on top of the rules for every session.
    public enum SessionRule: String, Sendable, CaseIterable {
        /// The start and the finish.
        case ends
        /// The whole route.
        case map
    }

    /// The rules for every session with one session's own on top. It only ever hides more: a start and finish already
    /// hidden stay as they are, and `endsM` is the distance used where that rule is off for the others.
    public static func tightened(hideEndsM: Double, hideAll: Bool, by session: SessionRule?,
                                 endsM: Double) -> (hideEndsM: Double, hideAll: Bool) {
        switch session {
        case nil: (hideEndsM, hideAll)
        case .ends: (hideEndsM > 0 ? hideEndsM : endsM, hideAll)
        case .map: (hideEndsM, true)
        }
    }

    /// How far a session's start/finish radius strays from the setting, either way.
    public static let variation = 0.2

    /// The start/finish radius for one session: the setting moved by up to ±``variation``, fixed by the
    /// session's start time so the same session is always cut the same way.
    public static func varied(_ radiusM: Double, seed: Int) -> Double {
        var x = UInt64(bitPattern: Int64(seed)) &+ 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        let unit = Double(x >> 11) / Double(1 << 53)          // 0..<1
        return radiusM * (1 + variation * (unit * 2 - 1))
    }

    /// One flag per point: true when it may be shown. `endsRadiusM` is the radius already varied for the
    /// session; 0 turns the start/finish rule off.
    public static func visible(lats: [Double], lons: [Double], endsRadiusM: Double, places: [Place],
                               hideAll: Bool = false) -> [Bool] {
        let n = min(lats.count, lons.count)
        guard n > 0 else { return [] }
        if hideAll { return Array(repeating: false, count: n) }
        let start = RoutePoint(lat: lats[0], lon: lons[0])
        let finish = RoutePoint(lat: lats[n - 1], lon: lons[n - 1])
        return (0..<n).map { i in
            let p = RoutePoint(lat: lats[i], lon: lons[i])
            if endsRadiusM > 0 && (ActivityFileImporter.haversineMeters(p, start) <= endsRadiusM
                                   || ActivityFileImporter.haversineMeters(p, finish) <= endsRadiusM) { return false }
            return !places.contains { ActivityFileImporter.haversineMeters(p, RoutePoint(lat: $0.lat, lon: $0.lon)) <= $0.radiusM }
        }
    }

    /// The timed route with hidden points removed.
    public static func filter(_ route: [TCXExporter.RouteSample], endsRadiusM: Double, places: [Place],
                              hideAll: Bool = false) -> [TCXExporter.RouteSample] {
        let keep = visible(lats: route.map(\.lat), lons: route.map(\.lon), endsRadiusM: endsRadiusM, places: places,
                           hideAll: hideAll)
        return zip(route, keep).compactMap { $1 ? $0 : nil }
    }
}
