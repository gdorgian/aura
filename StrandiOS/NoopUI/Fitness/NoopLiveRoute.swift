#if os(iOS)
import SwiftUI
import MapKit
import StrandAnalytics

/// The route a live session follows, as the live screen draws it.
struct NoopLiveRoute: Equatable {
    var name: String
    var line: [CLLocationCoordinate2D]
    var here: CLLocationCoordinate2D?
    var doneM: Double
    var totalM: Double
    /// Metres from the line, once off it long enough to say so; nil while on it.
    var offByM: Double?
    /// The streets back to the route while off it.
    var wayBack: [CLLocationCoordinate2D] = []
    /// Working out a new way to the finish.
    var replanning = false
    /// The fastest earlier run of this route at the same moment: its metres along, and seconds ahead of it
    /// (negative: behind). Nil without such a run.
    var ghostM: Double? = nil
    var ghostLeadS: Double? = nil

    static func == (a: Self, b: Self) -> Bool {
        a.name == b.name && a.doneM == b.doneM && a.offByM == b.offByM && a.line.count == b.line.count
            && a.wayBack.count == b.wayBack.count && a.replanning == b.replanning
            && a.ghostM == b.ghostM && a.ghostLeadS == b.ghostLeadS
            && a.here?.latitude == b.here?.latitude && a.here?.longitude == b.here?.longitude
    }
}

// MARK: - Follower

/// Follows the session's planned route on every GPS fix (``RouteFollowing``): progress for the card, and
/// when the wearer leaves the route, the voice, a phone haptic and a strap buzz, a way back drawn on the
/// map, and a new way to the finish if they ask. After two minutes off and moving away the voice offers
/// the new way once. Nothing switches on its own.
@MainActor
@Observable
final class NoopRouteFollower {
    static let shared = NoopRouteFollower()

    private(set) var live: NoopLiveRoute?

    @ObservationIgnored private var following: RouteFollowing?
    @ObservationIgnored private var route: NoopPlannedRoute?
    @ObservationIgnored private var cycling = false
    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var sessionStart: Date?
    @ObservationIgnored private var offAt: (t: Double, meters: Double)?
    @ObservationIgnored private var offered = false
    @ObservationIgnored private var declined = false
    @ObservationIgnored private var wayBackFrom: (coord: CLLocationCoordinate2D, t: Double)?
    @ObservationIgnored private var replanTask: Task<Void, Never>?
    @ObservationIgnored private var ghost: GhostRace?
    @ObservationIgnored private var ghostLead = GhostRace.Lead()
    @ObservationIgnored private var ghostTask: Task<Void, Never>?

    static let offerAfterSeconds = 120.0

    /// Start following when the session now running was started on a route; safe to call again.
    func attach(model: AppModel) {
        guard let w = model.activeWorkout, WorkoutCatalog.sport(named: w.sport)?.isDistanceSport ?? false else { detach(); return }
        if sessionStart == w.start, following != nil { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--noop-follow-sample"), let s = Self.sample { live = s; return }
        #endif
        guard let r = NoopSavedRoutes.shared.active(forSessionStartingAt: w.start) else { detach(); return }
        let points = r.coordinates.map { RouteFollowing.Point(lat: $0.latitude, lon: $0.longitude) }
        guard points.count >= 2 else { detach(); return }
        self.model = model
        route = r
        sessionStart = w.start
        cycling = NoopPlannedRoute.family(of: w.sport) == "ride"
        following = RouteFollowing(line: points)
        offAt = nil
        offered = false
        declined = false
        ghost = nil
        ghostLead = GhostRace.Lead()
        loadGhost(line: points, sport: w.sport)
        publish(here: nil)
        model.gpsRecorder.onFix = { [weak self] l in
            MainActor.assumeIsolated { self?.fix(l) }
        }
    }

    func detach() {
        model?.gpsRecorder.onFix = nil
        replanTask?.cancel()
        ghostTask?.cancel()
        ghost = nil
        following = nil
        route = nil
        sessionStart = nil
        live = nil
    }

    /// "Back to route": keep the way back, and do not offer a new way later.
    func keepWayBack() { declined = true }

    /// "New way": fresh streets from here to the route's finish, in place of what is left.
    func newWay() {
        guard let here = live?.here, let finish = following?.line.last, !(live?.replanning ?? false) else { return }
        live?.replanning = true
        replanTask = Task { [weak self] in
            guard let self else { return }
            let line = try? await NoopRoutePlanner.line(from: here, through: [CLLocationCoordinate2D(latitude: finish.lat, longitude: finish.lon)],
                                                        shape: .oneWay, cycling: cycling)
            guard !Task.isCancelled, var f = following else { return }
            if let line, line.count >= 2 {
                f.replaceRemaining(with: line.map { .init(lat: $0.latitude, lon: $0.longitude) })
                following = f
                offAt = nil
                model?.voiceCues.announce(VoiceCues.newWay)
                NoopHaptics.play(.backOnRoute)
            }
            live?.replanning = false
            publish(here: here)
        }
    }

    private func fix(_ l: CLLocation) {
        guard var f = following, l.horizontalAccuracy >= 0, l.horizontalAccuracy <= 50 else { return }
        let t = l.timestamp.timeIntervalSince1970
        let event = f.update(.init(lat: l.coordinate.latitude, lon: l.coordinate.longitude), at: t)
        following = f
        switch event {
        case .off(let m)?:
            offAt = (t, m)
            offered = false
            declined = false
            alert(VoiceCues.offRoute, phone: .offRoute, strapLoops: 2)
        case .back?:
            offAt = nil
            live?.wayBack = []
            wayBackFrom = nil
            alert(VoiceCues.backOnRoute, phone: .backOnRoute, strapLoops: 1)
        case nil:
            break
        }
        if f.isOff {
            if let off = offAt, !offered, !declined, t - off.t >= Self.offerAfterSeconds, f.fromLineM > off.meters + 30 {
                offered = true
                model?.voiceCues.announce(VoiceCues.newWayOffer)
            }
            refreshWayBack(from: l.coordinate, at: t)
        } else {
            raceGhost(f, at: t)
        }
        publish(here: l.coordinate)
    }

    /// The fastest earlier run of the same route and sport family that covered it, from the phone's own route
    /// store, to race. Matched and measured off the main thread.
    private func loadGhost(line: [RouteFollowing.Point], sport: String) {
        ghostTask?.cancel()
        let family = NoopPlannedRoute.family(of: sport)
        let start = sessionStart
        ghostTask = Task { [weak self] in
            let map = RouteStore.loadMap()
            let keys = map.keys.filter { key in
                guard let bar = key.firstIndex(of: "|") else { return false }
                return NoopPlannedRoute.family(of: String(key[key.index(after: bar)...])) == family
            }
            let polylines = keys.compactMap { key in map[key].map { (key: key, polyline: $0.polyline) } }
            // Match on the light polylines first; only the matches' timed points are read.
            let matched: [String] = await Task.detached(priority: .utility) {
                polylines.filter { t in
                    RouteMatch.same(line, RouteMath.decode(t.polyline).map { RouteMatch.Point(lat: $0.lat, lon: $0.lon) })
                }.map(\.key)
            }.value
            let best: GhostRace? = await Task.detached(priority: .utility) {
                matched.compactMap { RoutePointStore.load(for: $0) }.filter { $0.count >= 2 }.compactMap { points -> (GhostRace, Double)? in
                    guard let g = GhostRace.make(line: line, points: points.map { ($0.lat, $0.lon, $0.tMs) }),
                          let end = g.marks.last, let time = g.seconds(toReach: end.m) else { return nil }
                    return (g, time)
                }.min { $0.1 < $1.1 }?.0
            }.value
            guard let self, !Task.isCancelled, self.sessionStart == start else { return }
            self.ghost = best
        }
    }

    /// Active seconds of the session at `t`: pauses taken out.
    private func elapsed(at t: Double) -> Double? {
        guard let w = model?.activeWorkout else { return nil }
        let pausedNow = w.pausedAt.map { max(0, t - $0.timeIntervalSince1970) } ?? 0
        return t - w.start.timeIntervalSince1970 - w.pausedDuration - pausedNow
    }

    /// Ahead or behind the ghost; a change of side buzzes the strap once on taking the lead, twice on losing it.
    private func raceGhost(_ f: RouteFollowing, at t: Double) {
        guard let ghost, let e = elapsed(at: t), let lead = ghost.lead(doneM: f.doneM, elapsed: e) else { return }
        if let ahead = ghostLead.update(lead: lead, doneM: f.doneM) {
            NoopHaptics.play(ahead ? .backOnRoute : .offRoute)
            model?.buzz(loops: ahead ? 1 : 2, gate: HapticPrefs.workout)
        }
    }

    private func alert(_ line: VoiceCues.Line, phone: NoopHaptics.Kind, strapLoops: UInt8) {
        model?.voiceCues.announce(line)
        NoopHaptics.play(phone)
        model?.buzz(loops: strapLoops, gate: HapticPrefs.workout)
    }

    /// The streets back, worked out again every 50 m or 30 s while off.
    private func refreshWayBack(from c: CLLocationCoordinate2D, at t: Double) {
        if let last = wayBackFrom,
           CLLocation(latitude: last.coord.latitude, longitude: last.coord.longitude)
               .distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)) < 50, t - last.t < 30 { return }
        guard let f = following else { return }
        wayBackFrom = (c, t)
        let target = f.rejoin(from: .init(lat: c.latitude, lon: c.longitude))
        Task { [weak self, cycling] in
            let path = try? await NoopRoutePlanner.line(from: c, through: [.init(latitude: target.lat, longitude: target.lon)],
                                                        shape: .oneWay, cycling: cycling)
            guard let self, self.following?.isOff == true else { return }
            self.live?.wayBack = path ?? [c, .init(latitude: target.lat, longitude: target.lon)]
        }
    }

    private func publish(here: CLLocationCoordinate2D?) {
        guard let f = following, let r = route else { return }
        live = NoopLiveRoute(name: r.name, line: f.line.map { .init(latitude: $0.lat, longitude: $0.lon) },
                             here: here ?? live?.here, doneM: f.doneM, totalM: f.totalM,
                             offByM: f.isOff ? f.fromLineM : nil,
                             wayBack: f.isOff ? (live?.wayBack ?? []) : [], replanning: live?.replanning ?? false)
        let t = Date().timeIntervalSince1970
        if let ghost, let e = elapsed(at: t) {
            live?.ghostM = ghost.metres(at: e)
            live?.ghostLeadS = ghost.lead(doneM: f.doneM, elapsed: e)
        }
    }

    #if DEBUG
    /// `--noop-follow-sample`: a 4.8 km loop round Regent's Park, 42 % done (`--noop-follow-off`: 60 m off it).
    static var sample: NoopLiveRoute? {
        let args = ProcessInfo.processInfo.arguments
        let line: [CLLocationCoordinate2D] = (0...120).map { i in
            let t = Double(i) / 120 * 2 * .pi
            let r = 0.0068 + 0.0007 * sin(t * 3)
            return .init(latitude: 51.5313 + r * sin(t), longitude: -0.1570 + r * 1.61 * cos(t))
        }
        let i = Int(Double(line.count) * 0.42)
        let off = args.contains("--noop-follow-off")
        let here = off ? CLLocationCoordinate2D(latitude: line[i].latitude + 0.0006, longitude: line[i].longitude - 0.0004) : line[i]
        let ghost = args.contains("--noop-follow-ghost")
        return NoopLiveRoute(name: "Kolonaki loop", line: line, here: here, doneM: 2_010, totalM: 4_800,
                             offByM: off ? 60 : nil, wayBack: off ? [here, line[i + 1]] : [],
                             ghostM: ghost ? 1_950 : nil, ghostLeadS: ghost ? 14 : nil)
    }
    #endif
}

// MARK: - Views

/// The route ahead in full colour and behind dimmed, where the wearer is, and while off it the way back.
struct NoopLiveRouteMap: View {
    let route: NoopLiveRoute

    private var split: Int {
        guard let here = route.here else { return 0 }
        return route.line.indices.min { dist(route.line[$0], here) < dist(route.line[$1], here) } ?? 0
    }

    private func dist(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let dx = (a.longitude - b.longitude) * cos(a.latitude * .pi / 180), dy = a.latitude - b.latitude
        return dx * dx + dy * dy
    }

    /// You and the way back in view, with room around them.
    private var camera: MapCameraPosition {
        let pts = ([route.here].compactMap { $0 }) + route.wayBack
        guard !pts.isEmpty else { return .automatic }
        let r = MKPolyline(coordinates: pts, count: pts.count).boundingMapRect
        let pad = max(r.size.width, r.size.height) * 0.4 + 500
        return .rect(r.insetBy(dx: -pad, dy: -pad))
    }

    var body: some View {
        let s = split
        let behind = Array(route.line[...s]), ahead = Array(route.line[s...])
        Map(position: .constant(camera), interactionModes: []) {
            if behind.count >= 2 {
                MapPolyline(coordinates: behind)
                    .stroke(NoopHTMLColor.blueLight.opacity(0.35), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if ahead.count >= 2 {
                MapPolyline(coordinates: ahead)
                    .stroke(NoopHTMLColor.blueLight, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            }
            if route.wayBack.count >= 2 {
                MapPolyline(coordinates: route.wayBack)
                    .stroke(NoopHTMLColor.warm, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round, dash: [2, 7]))
            }
            if let here = route.here {
                Annotation("You", coordinate: here, anchor: .center) {
                    Circle().fill(route.offByM == nil ? NoopHTMLColor.ink : NoopHTMLColor.warm).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.55), lineWidth: 3))
                        .shadow(color: .black.opacity(0.4), radius: 4)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .allowsHitTesting(false)
        .accessibilityLabel("Map with the way back to the route")
    }
}

/// "On route" or how far off it.
struct NoopLiveRouteStatus: View {
    let route: NoopLiveRoute
    var body: some View {
        let off = route.offByM
        HStack(spacing: 6) {
            Image(systemName: off == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").font(.system(size: 12, weight: .semibold))
            Text(off.map { String(localized: "Off route · \(Int($0.rounded())) m") } ?? String(localized: "On route")).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(off == nil ? NoopHTMLColor.green : NoopHTMLColor.warm)
        .padding(.horizontal, 10).frame(minHeight: 28)
        .background((off == nil ? NoopHTMLColor.green : NoopHTMLColor.warm).opacity(0.14), in: Capsule())
        .contentTransition(.opacity)
        .accessibilityElement(children: .combine)
    }
}

/// The route as a line of progress; off the route it opens into a map with the way back and two choices.
struct NoopLiveRouteCard: View {
    let route: NoopLiveRoute
    let backToRoute: () -> Void
    let newWay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    name
                    Spacer(minLength: 8)
                    NoopLiveRouteStatus(route: route)
                }
                VStack(alignment: .leading, spacing: 6) {
                    name
                    NoopLiveRouteStatus(route: route)
                }
            }
            if route.offByM != nil {
                NoopLiveRouteMap(route: route)
                    .frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                    .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { backButton; newButton }
                    VStack(spacing: 8) { backButton; newButton }
                }
                .transition(.opacity)
            } else {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(NoopHTMLColor.blueLight)
                            .frame(width: g.size.width * min(1, route.doneM / max(1, route.totalM)))
                        if let ghostM = route.ghostM {
                            Capsule().fill(NoopHTMLColor.ink.opacity(0.75))
                                .frame(width: 3, height: 14)
                                .offset(x: max(0, g.size.width * min(1, ghostM / max(1, route.totalM)) - 1.5))
                        }
                    }
                }
                .frame(height: 8)
                .accessibilityHidden(true)
            }
            // Only what is left of the route: the goal chip above already counts what was run, detours included.
            Text(NoopDistance.miles ? "\(NoopCardioGoalText.distance(max(0, route.totalM - route.doneM))) mi of the route to go"
                 : "\(NoopCardioGoalText.distance(max(0, route.totalM - route.doneM))) km of the route to go")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            if let lead = route.ghostLeadS, route.offByM == nil {
                Text(Self.ghostLine(lead))
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(lead >= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    .contentTransition(.numericText(value: lead))
            }
        }
        .padding(14)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
            .strokeBorder(route.offByM == nil ? NoopHTMLColor.border : NoopHTMLColor.warm.opacity(0.5), lineWidth: route.offByM == nil ? 0.5 : 1))
        .noopAnimation(NoopMotion.swap, value: route.offByM == nil)
    }

    /// "14 s ahead of your best here", "1 min 5 s behind your best here", "Level with your best here".
    static func ghostLine(_ lead: Double) -> String {
        let s = Int(abs(lead).rounded())
        guard s >= 1 else { return String(localized: "Level with your best here") }
        let gap = s < 60 ? String(localized: "\(s) s") : String(localized: "\(s / 60) min \(s % 60) s")
        return lead > 0 ? String(localized: "\(gap) ahead of your best here") : String(localized: "\(gap) behind your best here")
    }

    private var name: some View {
        Text(route.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            .lineLimit(2)
    }

    private var backButton: some View {
        NoopActionButton(title: "Back to route", systemImage: "arrow.uturn.backward", variant: .secondary, size: .medium, action: backToRoute)
    }

    private var newButton: some View {
        NoopActionButton(title: route.replanning ? "Finding…" : "New way", systemImage: "arrow.triangle.branch",
                         variant: .secondary, size: .medium, enabled: !route.replanning, action: newWay)
    }
}
#endif
