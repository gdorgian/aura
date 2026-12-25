import Foundation
import Observation
import StrandImport

/// The wearer's route privacy: hide where routes start and end (on unless turned off), any places they
/// add, or every map. Read by everything that sends a route off the phone (share cards, exported files, Strava,
/// Intervals.icu) through ``rule``; the settings screen edits it through the shared instance.
@MainActor
@Observable
final class RoutePrivacyStore {
    static let shared = RoutePrivacyStore()

    /// The distances the ends slider offers, in metres.
    static let endsRange: ClosedRange<Double> = 200...1600
    static let endsStep = 100.0
    static let defaultEndsM = 400.0

    var hideEnds: Bool { didSet { d.set(hideEnds, forKey: K.hideEnds) } }
    var endsM: Double { didSet { d.set(endsM, forKey: K.endsM) } }
    var hideAll: Bool { didSet { d.set(hideAll, forKey: K.hideAll) } }
    private(set) var places: [RoutePrivacy.Place]

    nonisolated static let placesKey = "routePrivacy.places"

    private let d = UserDefaults.standard
    private enum K {
        static let hideEnds = "routePrivacy.hideEnds"
        static let endsM = "routePrivacy.endsM"
        static let places = RoutePrivacyStore.placesKey
        static let hideAll = "routePrivacy.hideAll"
    }

    private init() {
        let rule = Self.rule()
        hideEnds = rule.hideEndsM > 0
        endsM = d.object(forKey: K.endsM) as? Double ?? Self.defaultEndsM
        hideAll = rule.hideAll
        places = rule.places
    }

    func save(_ place: RoutePrivacy.Place) {
        if let i = places.firstIndex(where: { $0.id == place.id }) { places[i] = place } else { places.append(place) }
        persistPlaces()
    }

    func remove(_ place: RoutePrivacy.Place) {
        places.removeAll { $0.id == place.id }
        persistPlaces()
    }

    /// The phone's places and the backup's, each once; the phone's version of a place wins.
    nonisolated static func mergedPlaces(phone: Data?, backup: Data) -> Data? {
        let read = { (data: Data) in try? JSONDecoder().decode([RoutePrivacy.Place].self, from: data) }
        guard let theirs = read(backup) else { return nil }
        let ours = phone.flatMap(read) ?? []
        return try? JSONEncoder().encode(ours + theirs.filter { place in !ours.contains { $0.id == place.id } })
    }

    private func persistPlaces() {
        if let data = try? JSONEncoder().encode(places) { d.set(data, forKey: K.places) }
    }

    /// What may leave the phone, read straight from storage so any caller can use it. With `sessionStart`, what the
    /// wearer hid of that one session too (`SessionRoutePrivacy`).
    nonisolated static func rule(_ d: UserDefaults = .standard, sessionStart: Int? = nil)
        -> (hideEndsM: Double, places: [RoutePrivacy.Place], hideAll: Bool) {
        let on = d.object(forKey: K.hideEnds) as? Bool ?? true
        let ends = d.object(forKey: K.endsM) as? Double ?? defaultEndsM
        let places = d.data(forKey: K.places).flatMap { try? JSONDecoder().decode([RoutePrivacy.Place].self, from: $0) } ?? []
        let all = RoutePrivacy.tightened(hideEndsM: on ? ends : 0, hideAll: d.bool(forKey: K.hideAll),
                                         by: sessionStart.flatMap { SessionRoutePrivacy.load(startTs: $0, from: d) }, endsM: ends)
        return (all.hideEndsM, places, all.hideAll)
    }

    /// The route's points as other people may see them. `sessionStart` fixes the session's varied radius.
    nonisolated static func shareable(_ points: [RouteMath.LatLng], sessionStart: Int) -> [RouteMath.LatLng] {
        let r = rule(sessionStart: sessionStart)
        let keep = RoutePrivacy.visible(lats: points.map(\.lat), lons: points.map(\.lon),
                                        endsRadiusM: RoutePrivacy.varied(r.hideEndsM, seed: sessionStart),
                                        places: r.places, hideAll: r.hideAll)
        return zip(points, keep).compactMap { $1 ? $0 : nil }
    }

    nonisolated static func shareable(_ route: [TCXExporter.RouteSample], sessionStart: Int) -> [TCXExporter.RouteSample] {
        let r = rule(sessionStart: sessionStart)
        return RoutePrivacy.filter(route, endsRadiusM: RoutePrivacy.varied(r.hideEndsM, seed: sessionStart),
                                   places: r.places, hideAll: r.hideAll)
    }
}
