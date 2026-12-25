#if os(iOS)
import SwiftUI
import MapKit
import CoreLocation
import StrandAnalytics

// MARK: - Saved routes

/// A route planned on the phone: where it goes, how long it is, and its name.
struct NoopPlannedRoute: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    /// "run" or "ride": the streets it was planned on.
    var family: String
    /// The line, as the route store keeps lines (encoded polyline).
    var polyline: String
    var meters: Double
    var created = Date()

    var coordinates: [CLLocationCoordinate2D] {
        RouteMath.decode(polyline).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }

    init(name: String, family: String, coordinates: [CLLocationCoordinate2D], meters: Double) {
        self.name = name
        self.family = family
        self.polyline = RouteMath.encode(coordinates.map { RouteMath.LatLng($0.latitude, $0.longitude) })
        self.meters = meters
    }

    static func family(of sport: String) -> String { BestEfforts.Family.of(sport: sport) == .ride ? "ride" : "run" }
}

/// The wearer's saved routes, and the one the current session follows. Kept on the phone only.
@MainActor
@Observable
final class NoopSavedRoutes {
    static let shared = NoopSavedRoutes()
    private static let key = "noop.plannedRoutes.v1"
    private static let activeKey = "noop.plannedRoutes.active"

    private(set) var routes: [NoopPlannedRoute]

    private init() {
        routes = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([NoopPlannedRoute].self, from: $0) } ?? []
    }

    func routes(for sport: String) -> [NoopPlannedRoute] {
        let f = NoopPlannedRoute.family(of: sport)
        return routes.filter { $0.family == f }.sorted { $0.created > $1.created }
    }

    func save(_ r: NoopPlannedRoute) {
        routes.removeAll { $0.id == r.id }
        routes.append(r)
        persist()
    }

    func delete(_ id: String) {
        routes.removeAll { $0.id == id }
        persist()
    }

    /// The route the session being started will follow; read by the live screen.
    var active: NoopPlannedRoute? {
        get { UserDefaults.standard.data(forKey: Self.activeKey).flatMap { try? JSONDecoder().decode(NoopPlannedRoute.self, from: $0) } }
        set {
            if let newValue, let d = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(d, forKey: Self.activeKey)
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.activeAtKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.activeKey)
            }
        }
    }

    /// The route chosen for the session that started at `start`: set within two minutes of it, so a route
    /// picked for an earlier run never attaches to one started another way.
    func active(forSessionStartingAt start: Date) -> NoopPlannedRoute? {
        let at = UserDefaults.standard.double(forKey: Self.activeAtKey)
        guard let r = active, abs(start.timeIntervalSince1970 - at) < 120 else { return nil }
        return r
    }
    private static let activeAtKey = "noop.plannedRoutes.activeAt"

    private func persist() {
        if let d = try? JSONEncoder().encode(routes) { UserDefaults.standard.set(d, forKey: Self.key) }
    }
}

// MARK: - Planning

/// Joins stops with Apple's walking or cycling directions, the way Maps does: the stops (never the
/// wearer's history) go to Apple's servers. Loops and out-and-backs of a chosen length get their stops
/// from ``RoutePlanning`` and are measured and corrected once.
enum NoopRoutePlanner {
    enum Shape: String, CaseIterable { case loop = "Loop", outAndBack = "Out and back", oneWay = "One way" }

    struct Failure: Error {}

    /// `trim` cuts dead-end spurs; only for stops Aura chose, since a stop the wearer tapped is where they
    /// mean to go.
    static func line(from start: CLLocationCoordinate2D, through stops: [CLLocationCoordinate2D], shape: Shape,
                     cycling: Bool, trim: Bool = false) async throws -> [CLLocationCoordinate2D] {
        guard !stops.isEmpty else { throw Failure() }
        let legs = shape == .loop ? [start] + stops + [start] : [start] + stops
        var line: [CLLocationCoordinate2D] = []
        for (a, b) in zip(legs, legs.dropFirst()) {
            let leg = try await directions(a, b, cycling: cycling)
            line += line.isEmpty ? leg : Array(leg.dropFirst())
        }
        let points = line.map { RoutePlanning.Point(lat: $0.latitude, lon: $0.longitude) }
        var trimmed = (trim ? RoutePlanning.trimSpurs(points) : points).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        // Trimmed before it is mirrored: the way back of a short out-and-back is not a spur.
        if shape == .outAndBack { trimmed += trimmed.reversed().dropFirst() }
        return trimmed
    }

    /// A loop or out-and-back of about `meters`, heading out toward `heading`.
    static func suggest(from start: CLLocationCoordinate2D, meters: Double, shape: Shape, heading: Double,
                        cycling: Bool) async throws -> (stops: [CLLocationCoordinate2D], line: [CLLocationCoordinate2D]) {
        let s = RoutePlanning.Point(lat: start.latitude, lon: start.longitude)
        var stops = shape == .outAndBack
            ? [RoutePlanning.turnaround(from: s, meters: meters, heading: heading)]
            : RoutePlanning.loopStops(from: s, meters: meters, heading: heading)
        func coords(_ p: [RoutePlanning.Point]) -> [CLLocationCoordinate2D] { p.map { .init(latitude: $0.lat, longitude: $0.lon) } }
        var line = try await self.line(from: start, through: coords(stops), shape: shape, cycling: cycling, trim: true)
        let got = length(line)
        if abs(got - meters) / meters > 0.1 {
            stops = RoutePlanning.rescale(stops, from: s, got: got, want: meters)
            if let second = try? await self.line(from: start, through: coords(stops), shape: shape, cycling: cycling, trim: true),
               abs(length(second) - meters) < abs(got - meters) {
                line = second
            }
        }
        return (coords(stops), line)
    }

    static func length(_ c: [CLLocationCoordinate2D]) -> Double {
        RoutePlanning.meters(c.map { RoutePlanning.Point(lat: $0.latitude, lon: $0.longitude) })
    }

    private static func directions(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, cycling: Bool) async throws -> [CLLocationCoordinate2D] {
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        req.transportType = cycling ? .cycling : .walking
        guard let route = try await MKDirections(request: req).calculate().routes.first else { throw Failure() }
        var coords = [CLLocationCoordinate2D](repeating: .init(), count: route.polyline.pointCount)
        route.polyline.getCoordinates(&coords, range: NSRange(location: 0, length: route.polyline.pointCount))
        return coords
    }

    /// Seconds per metre on the wearer's last ten runs or rides of a kilometre or more, the middle one;
    /// nil without any.
    @MainActor
    static func usualPace(sport: String, repo: Repository) async -> Double? {
        let family = BestEfforts.Family.of(sport: sport) ?? .run
        let paces = await NoopWorkoutList.rows(repo)
            .filter { BestEfforts.Family.of(sport: $0.sport) == family }
            .compactMap { r -> Double? in
                guard let m = r.distanceM, m >= 1_000 else { return nil }
                return (r.durationS ?? Double(r.endTs - r.startTs)) / m
            }
            .prefix(10).sorted()
        return paces.isEmpty ? nil : paces[paces.count / 2]
    }
}

// MARK: - Where the wearer is

/// One fix for the planner's start, asking for When In Use first if it was never asked.
@MainActor
@Observable
final class NoopHereLocation: NSObject, CLLocationManagerDelegate {
    enum State: Equatable { case finding, found(CLLocationCoordinate2D), denied
        static func == (a: State, b: State) -> Bool {
            switch (a, b) {
            case (.finding, .finding), (.denied, .denied): true
            case let (.found(x), .found(y)): x.latitude == y.latitude && x.longitude == y.longitude
            default: false
            }
        }
    }
    private(set) var state: State = .finding
    /// Made on first `locate()`: the screen's `@State` builds this object every time the view is made, and only
    /// the first one is kept.
    @ObservationIgnored private lazy var manager = CLLocationManager()

    func locate() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: state = .denied
        default:
            if let last = manager.location, -last.timestamp.timeIntervalSinceNow < 120 { state = .found(last.coordinate) }
            manager.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            switch m.authorizationStatus {
            case .denied, .restricted: state = .denied
            case .authorizedWhenInUse, .authorizedAlways: m.requestLocation()
            default: break
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        Task { @MainActor in if case .finding = state { state = .found(c) } }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}
#endif
