import Foundation
import HealthKit
import StrandImport
import WhoopStore

/// One finished session as a file: TCX (the file Strava gets), FIT or GPX. Built from the stored heart
/// rate and, when one was recorded, the route with its per-point times and altitude, plus power and
/// cadence read from Apple Health for the session's window. Shared by Strava sync and the session sheet's
/// "Export file", so both send the same points.
enum SessionExport {
    private static let store = HKHealthStore()

    enum Format: String, CaseIterable, Identifiable {
        case fit, tcx, gpx
        var id: String { rawValue }
        var label: String { rawValue.uppercased() }
    }

    /// The session's heart-rate samples and its timed route (empty when none was recorded), cut by the
    /// wearer's route privacy: everything built from these leaves the phone.
    static func inputs(_ row: WorkoutRow, repo: Repository) async
        -> (hr: [ActivityHRSample], route: [TCXExporter.RouteSample]) {
        let hr = await repo.hrSamples(from: row.startTs, to: row.endTs, limit: 40_000)
            .map { ActivityHRSample(ts: $0.ts, bpm: $0.bpm) }
        // A legacy route has no points; the exporters drop any point outside the session or not finite.
        let route = (RouteStore.loadWithPoints(startTs: row.startTs, sport: row.sport)?.points ?? []).map {
            TCXExporter.RouteSample(ts: Int($0.tMs / 1000), lat: $0.lat, lon: $0.lon, altM: $0.altM)
        }
        return (hr, RoutePrivacyStore.shareable(route, sessionStart: row.startTs))
    }

    /// How much of the route route privacy keeps out of an export, in metres: the legs between two hidden
    /// points, so an app that measures the file's points (Strava does) shows a shorter session. 0 without a
    /// route or with nothing hidden.
    static func hiddenMeters(_ row: WorkoutRow) -> Double {
        let points: [RouteMath.LatLng]
        if let timed = RouteStore.loadWithPoints(startTs: row.startTs, sport: row.sport)?.points, timed.count >= 2 {
            points = timed.map { RouteMath.LatLng($0.lat, $0.lon) }
        } else if let legacy = RouteStore.load(startTs: row.startTs, sport: row.sport) {
            points = RouteMath.decode(legacy.polyline)
        } else { return 0 }
        guard points.count >= 2 else { return 0 }
        let r = RoutePrivacyStore.rule(sessionStart: row.startTs)
        let keep = RoutePrivacy.visible(lats: points.map(\.lat), lons: points.map(\.lon),
                                        endsRadiusM: RoutePrivacy.varied(r.hideEndsM, seed: row.startTs),
                                        places: r.places, hideAll: r.hideAll)
        return hiddenMeters(points, keep: keep)
    }

    /// The legs that touch a hidden point: what leaves the file.
    static func hiddenMeters(_ points: [RouteMath.LatLng], keep: [Bool]) -> Double {
        guard points.count >= 2, keep.count >= 2 else { return 0 }
        var hidden = 0.0
        for i in 1..<min(points.count, keep.count) where !(keep[i - 1] && keep[i]) {
            hidden += RouteMath.haversineMeters(points[i - 1], points[i])
        }
        return hidden
    }

    /// Power and cadence from Apple Health inside the session, in the units ``TCXExporter/SensorSample``
    /// describes. Power comes from an Apple Watch on a run or a power meter on a ride. Bike cadence is
    /// Health's cycling cadence; on foot it is worked out from step samples, which an iPhone in a pocket
    /// also records. Samples this app wrote are left out, and each series keeps the one source with the
    /// most readings, so a watch and a phone counting the same steps do not interleave.
    static func sensors(_ row: WorkoutRow) async
        -> (power: [TCXExporter.SensorSample], cadence: [TCXExporter.SensorSample]) {
        let type = StravaSport.type(for: row.sport)
        let bike = type == "Ride"
        let onFoot = ["Run", "TrailRun", "Walk", "Hike"].contains(type)
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs))
        let end = Date(timeIntervalSince1970: TimeInterval(row.endTs))

        let power = await power(row)
        let cadence: [TCXExporter.SensorSample]
        if bike {
            cadence = await readings(.cyclingCadence, start, end) { sample, _ in
                Int(sample.quantity.doubleValue(for: .count().unitDivided(by: .minute())).rounded())
            }
        } else if onFoot {
            cadence = await readings(.stepCount, start, end) { sample, seconds in
                guard seconds >= 10 else { return nil }
                let perMinute = sample.quantity.doubleValue(for: .count()) / seconds * 60
                // Steps per minute to strides per minute; anything outside walking-to-sprinting is noise.
                return (40...260).contains(perMinute) ? Int((perMinute / 2).rounded()) : nil
            }
        } else {
            cadence = []
        }
        return (power, cadence)
    }

    /// Watt readings from Apple Health: cycling power on a ride, running power otherwise. With
    /// `lookbackDays`, the window also reaches that many days before the session, for critical power.
    static func power(_ row: WorkoutRow, lookbackDays: Int = 0) async -> [TCXExporter.SensorSample] {
        let bike = StravaSport.type(for: row.sport) == "Ride"
        let start = Date(timeIntervalSince1970: TimeInterval(row.startTs - lookbackDays * 86_400))
        let end = Date(timeIntervalSince1970: TimeInterval(row.endTs))
        return await readings(bike ? .cyclingPower : .runningPower, start, end) { sample, _ in
            Int(sample.quantity.doubleValue(for: .watt()).rounded())
        }
    }

    /// One Health series in the window, each reading at its sample's midpoint.
    private static func readings(_ id: HKQuantityTypeIdentifier, _ start: Date, _ end: Date,
                                 value: @escaping (HKQuantitySample, Double) -> Int?) async
        -> [TCXExporter.SensorSample] {
        guard let type = HKQuantityType.quantityType(forIdentifier: id) else { return [] }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate),
            HealthKitBridge.notNoopAuthored,
        ])
        let samples: [HKQuantitySample] = await withCheckedContinuation { cont in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                                      sortDescriptors: nil) { _, samples, _ in
                cont.resume(returning: samples as? [HKQuantitySample] ?? [])
            }
            store.execute(query)
        }
        let bySource = Dictionary(grouping: samples) { $0.sourceRevision.source.bundleIdentifier }
        guard let chosen = bySource.values.max(by: { $0.count < $1.count }) else { return [] }
        return chosen.compactMap { sample in
            let seconds = sample.endDate.timeIntervalSince(sample.startDate)
            guard let v = value(sample, seconds) else { return nil }
            let mid = sample.startDate.timeIntervalSince1970 + seconds / 2
            return TCXExporter.SensorSample(ts: Int(mid.rounded()), value: v)
        }
        .sorted { $0.ts < $1.ts }
    }

    /// The file, or nil when the session has neither heart rate nor a route (the file would be empty).
    static func file(_ row: WorkoutRow, format: Format, repo: Repository) async -> Data? {
        let (hr, route) = await inputs(row, repo: repo)
        let (power, cadence) = await sensors(row)
        // A legacy route has only its polyline; the exporter spreads its times across the session.
        let legacy = route.isEmpty
            ? RouteStore.load(startTs: row.startTs, sport: row.sport).map { RoutePrivacyStore.shareable(RouteMath.decode($0.polyline), sessionStart: row.startTs) } ?? []
            : []
        switch format {
        case .tcx:
            // TCX carries only a timed route; a legacy polyline has no times to give it.
            guard hr.count >= 2 || route.count >= 2 else { return nil }
            return TCXExporter.render(startTs: row.startTs, endTs: row.endTs,
                                      sport: StravaSport.tcx(for: StravaSport.type(for: row.sport)),
                                      distanceM: row.distanceM, energyKcal: row.energyKcal,
                                      avgHr: row.avgHr, maxHr: row.maxHr, hr: hr, route: route,
                                      power: power, cadence: cadence)
        case .fit, .gpx:
            let hasRoute = route.count >= 2 || legacy.count >= 2
            guard hasRoute || (format == .fit && hr.count >= 2) else { return nil }
            return RouteExporter.render(format == .fit ? .fit : .gpx,
                                        route: legacy.map { RoutePoint(lat: $0.lat, lon: $0.lon) },
                                        startTs: row.startTs, endTs: row.endTs, sport: row.sport,
                                        distanceM: row.distanceM, energyKcal: row.energyKcal,
                                        avgHr: row.avgHr, maxHr: row.maxHr,
                                        timed: route.count >= 2 ? route : nil, hr: hr,
                                        power: power, cadence: cadence,
                                        legs: format == .fit ? WorkoutLegStore.load(startTs: row.startTs, sport: row.sport) : [])
        }
    }
}
