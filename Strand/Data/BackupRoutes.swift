import Foundation

/// Workout GPS routes in a backup. They live in this phone's defaults (`RouteStore`'s map and each workout's timed
/// points in `RoutePointStore`), not in the database, so a backup without them came back with every map, split and
/// earlier run to race gone. One property list: the route map as stored, and each workout's points as stored.
enum BackupRoutes {
    static let entryName = "routes.plist"
    /// 400 routes at most (`RouteStore.maxRoutes`); a long run's points are a few hundred kilobytes.
    static let maxBytes: Int64 = 256 * 1024 * 1024

    private static let mapKey = "map"
    private static let pointsKey = "points"
    private static let plannedKey = "planned"
    /// Each route's summary for the trophies (`RouteTrophyStore`): kept past the route map's cap, so it grows with
    /// a lifetime of routes and rides here rather than in settings.json.
    private static let trophiesKey = "trophies"
    /// Where `NoopSavedRoutes` keeps the wearer's planned routes (JSON of `[NoopPlannedRoute]`).
    static let plannedDefaultsKey = "noop.plannedRoutes.v1"

    /// The routes in `defaults` as a property list, or nil when there are none. With `owned` (the backup's workout
    /// keys), a route whose session was deleted stays out.
    static func encode(from defaults: UserDefaults = .standard, owned: Set<String>? = nil) -> Data? {
        var plist: [String: Any] = [:]
        if var map = defaults.data(forKey: RouteStore.defaultsKey), !map.isEmpty {
            var routes = RouteStore.decodeMap(map)
            if let owned, routes.keys.contains(where: { !owned.contains($0) }) {
                routes = routes.filter { owned.contains($0.key) }
                map = RouteStore.encodeMap(routes) ?? Data()
            }
            var points: [String: Data] = [:]
            for key in routes.keys {
                if let data = defaults.data(forKey: RoutePointStore.defaultsKey(for: key)), !data.isEmpty { points[key] = data }
            }
            if !routes.isEmpty {
                plist[mapKey] = map
                plist[pointsKey] = points
            }
        }
        if let planned = defaults.data(forKey: plannedDefaultsKey), !planned.isEmpty { plist[plannedKey] = planned }
        if var trophies = defaults.data(forKey: RouteTrophyStore.defaultsKey), !trophies.isEmpty {
            if let owned {
                // A summary outlives the route map's cap, never its session: a deleted one's stays out.
                trophies = (try? JSONEncoder().encode(RouteTrophyStore.load(from: defaults).filter { owned.contains($0.key) })) ?? trophies
            }
            plist[trophiesKey] = trophies
        }
        guard !plist.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    }

    /// Joins the backup's routes with this phone's: a workout this phone already has a route for keeps its own,
    /// the rest come from the backup. An unreadable file changes nothing.
    static func apply(_ data: Data, to defaults: UserDefaults = .standard) {
        guard let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { return }
        if let planned = plist[plannedKey] as? Data { applyPlanned(planned, to: defaults) }
        if let trophies = plist[trophiesKey] as? Data,
           let joined = RouteTrophyStore.merged(phone: defaults.data(forKey: RouteTrophyStore.defaultsKey), backup: trophies) {
            defaults.set(joined, forKey: RouteTrophyStore.defaultsKey)
        }
        guard let mapData = plist[mapKey] as? Data else { return }
        let theirs = RouteStore.decodeMap(mapData)
        guard !theirs.isEmpty else { return }
        var ours = RouteStore.decodeMap(defaults.data(forKey: RouteStore.defaultsKey))
        let points = plist[pointsKey] as? [String: Data] ?? [:]
        for (key, route) in theirs where ours[key] == nil {
            ours[key] = route
            let slot = RoutePointStore.defaultsKey(for: key)
            if defaults.data(forKey: slot) == nil, let p = points[key] { defaults.set(p, forKey: slot) }
        }
        if ours.count > RouteStore.maxRoutes {
            // The same cap `RouteStore` keeps: the oldest go, with their points.
            let ordered = ours.keys.sorted { (Int($0.split(separator: "|").first ?? "") ?? 0) < (Int($1.split(separator: "|").first ?? "") ?? 0) }
            for key in ordered.prefix(ours.count - RouteStore.maxRoutes) {
                ours.removeValue(forKey: key)
                RoutePointStore.remove(for: key, from: defaults)
            }
        }
        if let merged = RouteStore.encodeMap(ours) { defaults.set(merged, forKey: RouteStore.defaultsKey) }
        RouteStore.resetKeyCache()
    }

    /// A Replace restore: this phone's workout routes, their points and trophy summaries go, and the backup's come
    /// in, also when it has none. Planned routes join as on Add.
    static func replace(with data: Data?, in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: RouteTrophyStore.defaultsKey)
        for key in RouteStore.decodeMap(defaults.data(forKey: RouteStore.defaultsKey)).keys {
            RoutePointStore.remove(for: key, from: defaults)
        }
        defaults.removeObject(forKey: RouteStore.defaultsKey)
        RouteStore.resetKeyCache()
        if let data { apply(data, to: defaults) }
    }

    /// Planned routes the phone does not have (by id) are added; the phone's own stay as they are.
    private static func applyPlanned(_ data: Data, to defaults: UserDefaults) {
        guard let theirs = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        var ours = defaults.data(forKey: plannedDefaultsKey)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        let have = Set(ours.compactMap { $0["id"] as? String })
        ours += theirs.filter { ($0["id"] as? String).map { !have.contains($0) } ?? false }
        if let merged = try? JSONSerialization.data(withJSONObject: ours) { defaults.set(merged, forKey: plannedDefaultsKey) }
    }
}
