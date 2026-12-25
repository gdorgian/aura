#if os(iOS)
import SwiftUI
import MapKit
import WhoopStore

// MARK: - Routes

/// Every stored route as a thinned line with its session, for the heatmap. Read from the routes Aura already
/// keeps (recorded here, from Strava or from Apple Health); nothing new is stored.
@MainActor
@Observable
final class NoopHeatmapStore {
    static let shared = NoopHeatmapStore()

    enum Sport: String, CaseIterable, Identifiable {
        case all, run, ride, walk
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .run: "Running"
            case .ride: "Cycling"
            case .walk: "Walking"
            }
        }
        static func of(_ sport: String) -> Sport? {
            let s = sport.lowercased()
            if s.contains("run") || s.contains("jog") { return .run }
            if s.contains("cycl") || s.contains("ride") || s.contains("bik") { return .ride }
            if s.contains("walk") || s.contains("hik") { return .walk }
            return nil
        }
    }

    enum Range: String, CaseIterable, Identifiable {
        case all, year, quarter
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All time"
            case .year: "This year"
            case .quarter: "Last 90 days"
            }
        }
        func contains(_ date: Date, now: Date = Date()) -> Bool {
            switch self {
            case .all: return true
            case .year: return Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
            case .quarter: return date >= now.addingTimeInterval(-90 * 86_400)
            }
        }
    }

    struct Route: Identifiable {
        let row: WorkoutRow
        let line: [CLLocationCoordinate2D]
        let meters: Double
        var id: Int { row.startTs }
        var date: Date { Date(timeIntervalSince1970: TimeInterval(row.startTs)) }
        var sport: Sport? { Sport.of(row.sport) }
        /// The name the session carries: Strava's, when it came from there, else its sport.
        var title: String {
            if row.source == WorkoutSource.stravaSource, let note = row.notes, note.hasPrefix("Strava · ") {
                let name = note.dropFirst("Strava · ".count).components(separatedBy: " · ").first ?? ""
                if !name.isEmpty { return name }
            }
            return WorkoutSource.displaySport(row.sport)
        }
    }

    private(set) var routes: [Route] = []
    private(set) var loaded = false
    /// The data refresh the routes were built from; a later call with nothing new returns at once.
    @ObservationIgnored private var builtSeq: Int?
    @ObservationIgnored private var refreshing = false

    /// The Fitness card's still picture. `.failed` (no map tiles to draw from) puts the live map back.
    enum Still { case pending, picture(UIImage), failed }
    private(set) var still = Still.pending
    @ObservationIgnored private var stillKey: String?

    func makeStill(width: CGFloat, height: CGFloat, scale: CGFloat) async {
        guard width > 0, let region = Self.homeRegion(routes) else { return }
        let key = "\(routes.count)|\(routes.last?.id ?? 0)|\(Int(width))"
        guard key != stillKey else { return }
        stillKey = key
        let image = await NoopHeatStill.image(lines: routes.map(\.line), region: region,
                                              size: CGSize(width: width, height: height), scale: scale)
        guard key == stillKey else { return }
        still = image.map(Still.picture) ?? .failed
    }

    /// The same routes in points of the card's picture, for a theme that pours them. Those that never cross it are left out.
    private(set) var points: [[NoopSandPoint]] = []
    @ObservationIgnored private var pointsKey: String?

    func makePoints(width: CGFloat, height: CGFloat) async {
        guard width > 0, let region = Self.homeRegion(routes) else { return }
        let key = "\(routes.count)|\(routes.last?.id ?? 0)|\(Int(width))"
        guard key != pointsKey else { return }
        pointsKey = key
        let lines = routes.map(\.line)
        let made = await Task.detached(priority: .utility) { Self.points(lines, region: region, width: Double(width), height: Double(height)) }.value
        guard key == pointsKey else { return }
        points = made
    }

    /// Flat around the region's middle, which holds over one town.
    nonisolated static func points(_ lines: [[CLLocationCoordinate2D]], region: MKCoordinateRegion, width: Double, height: Double) -> [[NoopSandPoint]] {
        let middle = region.center, narrow = cos(middle.latitude * .pi / 180)
        let scale = min(width / (region.span.longitudeDelta * narrow), height / region.span.latitudeDelta)
        return lines.map { line in
            line.map { NoopSandPoint(x: Int((width / 2 + ($0.longitude - middle.longitude) * narrow * scale).rounded()),
                                     y: Int((height / 2 - ($0.latitude - middle.latitude) * scale).rounded())) }
        }
        .filter { $0.contains { (0...Int(width)).contains($0.x) && (0...Int(height)).contains($0.y) } }
    }

    func filtered(_ sport: Sport, _ range: Range) -> [Route] {
        routes.filter { (sport == .all || $0.sport == sport) && range.contains($0.date) }
    }

    func refresh(repo: Repository) async {
        guard !refreshing, builtSeq != NoopWorkoutList.seq(repo) else { return }
        refreshing = true
        defer { refreshing = false }
        let seq = NoopWorkoutList.seq(repo)
        let rows = await NoopWorkoutList.rows(repo)
        let map = RouteStore.loadMap()
        let built = await Task.detached(priority: .utility) {
            rows.compactMap { row -> Route? in
                guard let stored = map[RouteStore.key(startTs: row.startTs, sport: row.sport)] else { return nil }
                let points = RouteMath.decode(stored.polyline)
                guard points.count >= 2 else { return nil }
                let thin = Self.simplify(points, toleranceM: 6)
                return Route(row: row, line: thin.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) },
                             meters: row.distanceM.flatMap { $0 > 0 ? $0 : nil } ?? stored.distanceM)
            }
            .sorted { $0.row.startTs < $1.row.startTs }
        }.value
        routes = built
        loaded = true
        builtSeq = seq
    }

    #if DEBUG
    /// `--noop-heatmap-sample`: store about forty file-imported runs, rides and walks over the last seven
    /// months around a few shared streets, so the map shows heat building up. Debug builds only.
    func storeSample(repo: Repository) async {
        guard let store = await repo.storeHandle(), !UserDefaults.standard.bool(forKey: "noop.debug.heatmapSample") else { return }
        let base = CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
        let loops: [(sport: String, rx: Double, ry: Double, dx: Double, dy: Double)] = [
            ("Running", 0.010, 0.007, 0, 0), ("Running", 0.006, 0.010, 0.006, 0.004),
            ("Cycling", 0.030, 0.018, -0.01, 0.01), ("Walking", 0.004, 0.003, -0.004, -0.006),
            ("Running", 0.014, 0.009, 0.012, -0.004)]
        var rows: [WorkoutRow] = []
        var routes: [(route: WorkoutRoute, startTs: Int, sport: String)] = []
        let now = Int(Date().timeIntervalSince1970)
        for n in 0..<42 {
            let loop = loops[n % loops.count]
            let start = now - (n * 5 + 1) * 86_400 + 7 * 3600
            var points: [WorkoutRoutePoint] = []
            let jitter = Double((n * 7919) % 13) * 0.00004
            for i in 0...240 {
                let t = Double(i) / 240 * 2 * .pi
                let wobble = 1 + 0.12 * sin(3 * t + Double(n % 3))
                points.append(WorkoutRoutePoint(
                    lat: base.latitude + loop.dy + loop.ry * wobble * sin(t) + jitter,
                    lon: base.longitude + loop.dx + loop.rx * wobble * cos(t) - jitter,
                    accuracyM: 5, tMs: Int64(start + i * 8) * 1000))
            }
            let line = points.map { RouteMath.LatLng($0.lat, $0.lon) }
            let meters = RouteMath.totalMeters(line)
            rows.append(WorkoutRow(startTs: start, endTs: start + 240 * 8, sport: loop.sport, source: "activity-file",
                                   durationS: Double(240 * 8), energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                                   distanceM: meters, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil))
            routes.append((WorkoutRoute(polyline: RouteMath.encode(line), distanceM: meters, points: points), start, loop.sport))
        }
        _ = try? await store.upsertWorkouts(rows, deviceId: "activity-file")
        RouteStore.storeAll(routes)
        UserDefaults.standard.set(true, forKey: "noop.debug.heatmapSample")
        await repo.refresh()
    }
    #endif

    /// Douglas–Peucker thinning: drops points that sit within `toleranceM` of the line through their
    /// neighbours, so hundreds of routes draw fast and still look exactly like themselves.
    nonisolated static func simplify(_ points: [RouteMath.LatLng], toleranceM: Double) -> [RouteMath.LatLng] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        let mPerLat = 111_320.0
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let mPerLon = mPerLat * cos(points[a].lat * .pi / 180)
            let ax = points[a].lon * mPerLon, ay = points[a].lat * mPerLat
            let bx = points[b].lon * mPerLon, by = points[b].lat * mPerLat
            let dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy
            var far = 0.0, index = a
            for i in (a + 1)..<b {
                let px = points[i].lon * mPerLon, py = points[i].lat * mPerLat
                let t = len2 > 0 ? max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / len2)) : 0
                let d = hypot(px - (ax + t * dx), py - (ay + t * dy))
                if d > far { far = d; index = i }
            }
            if far > toleranceM {
                keep[index] = true
                stack.append((a, index))
                stack.append((index, b))
            }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }

    /// Where the camera opens: the area holding most of the routes, so one trip abroad does not zoom the
    /// map out over a continent. Routes are grouped by start into 25 km cells; the fullest cell wins.
    static func homeRegion(_ routes: [Route]) -> MKCoordinateRegion? {
        guard !routes.isEmpty else { return nil }
        let cell = 0.22 // about 25 km of latitude
        let groups = Dictionary(grouping: routes) { r -> String in
            guard let s = r.line.first else { return "" }
            return "\(Int((s.latitude / cell).rounded(.down)))|\(Int((s.longitude / cell).rounded(.down)))"
        }
        guard let home = groups.max(by: { $0.value.count < $1.value.count })?.value else { return nil }
        let all = home.flatMap(\.line)
        let lats = all.map(\.latitude), lons = all.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return nil }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(0.01, (maxLat - minLat) * 1.3),
                                   longitudeDelta: max(0.01, (maxLon - minLon) * 1.3)))
    }
}

// MARK: - Shared drawing

/// The heat: every route drawn faint and warm, so a street run once is a whisper and a street run every
/// week burns bright. Two passes, a soft wide glow and a thin core, read as light on the dark map.
struct NoopHeatLayer: MapContent {
    let routes: [NoopHeatmapStore.Route]
    var picked: Int? = nil

    var body: some MapContent {
        ForEach(routes) { r in
            MapPolyline(coordinates: r.line)
                .stroke(NoopHTMLColor.warm.opacity(0.09), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
        }
        ForEach(routes) { r in
            MapPolyline(coordinates: r.line)
                .stroke(NoopHTMLColor.warm.opacity(0.5), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        if let picked, let r = routes.first(where: { $0.id == picked }) {
            MapPolyline(coordinates: r.line)
                .stroke(NoopHTMLColor.blueLight.opacity(0.35), style: StrokeStyle(lineWidth: 10, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: r.line)
                .stroke(NoopHTMLColor.blueLight, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
        }
    }
}

/// The heat as one still picture, for the Fitness card. A live map there cost launch a 384 ms frame (the
/// page is built while hidden, and MapKit starts its engine on the main thread) and then kept drawing
/// (iPhone 11 Pro Max, 10 Dec 2026). The snapshotter and the line drawing both run off the main thread.
enum NoopHeatStill {
    @MainActor static func image(lines: [[CLLocationCoordinate2D]], region: MKCoordinateRegion, size: CGSize, scale: CGFloat) async -> UIImage? {
        let options = MKMapSnapshotter.Options()
        options.size = size
        options.region = region
        let map = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        map.pointOfInterestFilter = .excludingAll
        map.showsTraffic = false
        options.preferredConfiguration = map
        let dark = UITraitCollection { $0.userInterfaceStyle = .dark; $0.displayScale = scale }
        options.traitCollection = dark
        let warm = UIColor(NoopHTMLColor.warm).resolvedColor(with: dark)
        return await withCheckedContinuation { done in
            MKMapSnapshotter(options: options).start(with: .global(qos: .utility)) { snap, _ in
                guard let snap else { return done.resume(returning: nil) }
                let format = UIGraphicsImageRendererFormat()
                format.scale = scale
                format.opaque = true
                done.resume(returning: UIGraphicsImageRenderer(size: size, format: format).image { _ in
                    snap.image.draw(at: .zero)
                    let paths = lines.map { line in
                        let path = UIBezierPath()
                        path.lineCapStyle = .round
                        path.lineJoinStyle = .round
                        for (i, c) in line.enumerated() {
                            let p = snap.point(for: c)
                            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                        }
                        return path
                    }
                    // The same two passes as `NoopHeatLayer`. Each route is stroked alone, so overlaps add up.
                    for (alpha, width) in [(0.09, 8.0), (0.5, 1.6)] {
                        warm.withAlphaComponent(alpha).setStroke()
                        for path in paths {
                            path.lineWidth = width
                            path.stroke()
                        }
                    }
                })
            }
        }
    }
}

enum NoopHeatText {
    static func summary(_ routes: [NoopHeatmapStore.Route]) -> (count: String, km: String, since: String?) {
        let metres = routes.reduce(0) { $0 + $1.meters }
        return (routes.count == 1 ? String(localized: "1 route") : String(localized: "\(routes.count) routes"),
                NoopDistance.text(metres, decimals: NoopDistance.value(metres) >= 100 ? 0 : 1),
                routes.first.map { String(localized: "since \($0.date.formatted(.dateTime.month(.wide).year()))") })
    }
}

/// Glass for chrome floating over the map; a solid card where Liquid Glass is unavailable or transparency
/// is reduced.
private struct NoopMapChrome<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(NoopThemeFill(), in: shape)
                .overlay(shape.stroke(NoopHTMLColor.borderStrong, lineWidth: 0.5))
        }
    }
}

// MARK: - Page

/// "Your map": every route on one dark map, full screen. Sport and time filters float on glass at the
/// top; the bottom card carries the totals, or the route picked by tapping its line.
struct NoopFitnessHeatmapScreen: View {
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    private let store = NoopHeatmapStore.shared

    @State private var sport: NoopHeatmapStore.Sport = .all
    @State private var range: NoopHeatmapStore.Range = .all
    @State private var picked: Int?
    @State private var camera: MapCameraPosition = .automatic
    @State private var placed = false
    @State private var visibleSpan = 0.05
    @Environment(\.noopLiveBarInset) private var liveBarInset

    private var shown: [NoopHeatmapStore.Route] { store.filtered(sport, range) }
    private var pickedRoute: NoopHeatmapStore.Route? { picked.flatMap { id in shown.first { $0.id == id } } }

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                NoopHeatLayer(routes: shown, picked: picked)
            }
            // Muted, so the map recedes and the routes carry the colour.
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
            .mapControls { MapCompass().mapControlVisibility(.hidden) }
            .environment(\.colorScheme, .dark)
            .onMapCameraChange(frequency: .onEnd) { visibleSpan = $0.region.span.latitudeDelta }
            .onTapGesture { location in
                guard let tap = proxy.convert(location, from: .local) else { return }
                noopWithAnimation(NoopMotion.swap) { picked = nearest(to: tap) }
            }
            .opacity(store.loaded ? 1 : 0.96)
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            // A soft fade under the title and chips keeps them legible over any part of the map.
            LinearGradient(colors: [NoopHTMLColor.canvas.opacity(0.82), NoopHTMLColor.canvas.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 210)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) { topChrome }
        .overlay(alignment: .bottom) { bottomCard }
        .background(NoopCanvasFill())
        .sensoryFeedback(.selection, trigger: picked) { _, new in new != nil }
        .task {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--noop-heatmap-sample") { await store.storeSample(repo: repo) }
            #endif
            await store.refresh(repo: repo)
            placeCamera(animated: false)
        }
        .onChange(of: sport) { _, _ in picked = nil; placeCamera(animated: true) }
        .onChange(of: range) { _, _ in picked = nil; placeCamera(animated: true) }
    }

    // MARK: Chrome

    private var topChrome: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                NoopBackButton(label: "Back to Fitness") { navigation.back(or: .fitness) }
                NoopBackTitle("Your map", named: true)
                Spacer()
                Menu {
                    Picker("Period", selection: $range) {
                        ForEach(NoopHeatmapStore.Range.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(range.title.noopLocalized)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .modifier(NoopMapChrome(shape: Capsule()))
                    .noopHitTarget()
                }
                .accessibilityLabel("Period, \(range.title)")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(NoopHeatmapStore.Sport.allCases) { s in
                        NoopChip(title: s.title, isOn: sport == s) {
                            noopWithAnimation(NoopMotion.swap) { sport = s }
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, 58)
    }

    @ViewBuilder private var bottomCard: some View {
        Group {
            if let r = pickedRoute {
                Button { navigation.openSession(startTs: r.row.startTs) } label: {
                    HStack(spacing: 13) {
                        NoopSportIcon(sport: r.row.sport, size: 17, color: NoopHTMLColor.blueLight)
                            .frame(width: 44, height: 44)
                            .background(NoopHTMLColor.blueLight.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(1).minimumScaleFactor(0.85)
                            Text(r.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                        Spacer(minLength: 8)
                        Text(NoopDistance.text(r.meters))
                            .font(NoopHTMLFont.outfit(NoopType.title3))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit()
                        NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                    }
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .id(r.id)
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else {
                totals
                    .transition(.opacity)
            }
        }
        .modifier(NoopMapChrome(shape: RoundedRectangle(cornerRadius: 24, style: .continuous)))
        .padding(.horizontal, NoopSpace.l)
        // A split window (the iPhone Duo open): before the fold, off the crease and clear of the rail (Duo review,
        // 18 Dec 2026: "No routes yet" ran across both sides and under the rail).
        .modifier(NoopSecondPaneColumn(on: true, first: true))
        // Clear the floating tab bar (and the live session bar when one is running), as pages do.
        .padding(.bottom, 96 + liveBarInset)
        .noopAnimation(NoopMotion.swap, value: picked)
    }

    private var totals: some View {
        let s = NoopHeatText.summary(shown)
        return HStack(spacing: 14) {
            Image(systemName: "flame.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.warm)
                .frame(width: 44, height: 44)
                .background(NoopHTMLColor.warm.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                if !store.loaded {
                    Text("Reading your routes…")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                } else if shown.isEmpty {
                    Text(store.routes.isEmpty ? "No routes yet" : "Nothing here for this filter")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(store.routes.isEmpty
                         ? "Record a run, walk or ride with GPS and every one lands on this map."
                         : "Try another sport or a longer period.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(spacing: 6) {
                        Text(s.count.noopLocalized)
                        Text("·").foregroundStyle(NoopQuietInk())
                        Text(s.km.noopLocalized)
                    }
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    Text((s.since.map { $0.noopCapitalizedFirst } ?? "") + String(localized: " · tap a line to see it"))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .noopAnimation(NoopMotion.swap, value: shown.count)
    }

    // MARK: Behaviour

    private func placeCamera(animated: Bool) {
        guard let region = NoopHeatmapStore.homeRegion(shown) else { return }
        if animated, placed {
            noopWithAnimation(NoopMotion.drift) { camera = .region(region) }
        } else {
            camera = .region(region)
        }
        placed = true
        visibleSpan = region.span.latitudeDelta
    }

    /// The route whose line passes closest to the tap, if any passes within a finger's width at this zoom.
    private func nearest(to tap: CLLocationCoordinate2D) -> Int? {
        let threshold = visibleSpan * 111_000 * 0.035
        let mPerLon = 111_320 * cos(tap.latitude * .pi / 180)
        var best: (id: Int, d: Double)?
        for r in shown {
            for c in r.line {
                let d = hypot((c.latitude - tap.latitude) * 111_320, (c.longitude - tap.longitude) * mPerLon)
                if d < threshold, best == nil || d < best!.d { best = (r.id, d) }
            }
        }
        return best?.id
    }
}

// MARK: - Fitness card

/// The Fitness page's "Your map" card: a still preview of the heat with the totals, opening the full map.
struct NoopFitnessHeatmapCard: View {
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    @Environment(\.displayScale) private var displayScale
    @State private var width: CGFloat = 0
    private let store = NoopHeatmapStore.shared
    private static let mapHeight: CGFloat = 196
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopRecipe) private var recipe
    private var frame: RoundedRectangle { RoundedRectangle(cornerRadius: neon == nil ? NoopRadius.panel : NoopNeonGround.radius, style: .continuous) }

    var body: some View {
        Group {
            if store.loaded, store.routes.isEmpty {
                Text("Record a run, walk or ride with GPS and every one lands on one map, the streets you repeat glowing brightest.")
                    .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .modifier(NoopFitnessDashed())
            } else {
                NoopOriginCard(navigation: navigation) { open in
                    Button { open(.fitnessHeatmap) } label: { preview }
                        .buttonStyle(NoopHTMLPressStyle())
                }
            }
        }
        .padding(.bottom, 22)
        .task { await store.refresh(repo: repo) }
    }

    private var preview: some View {
        let s = NoopHeatText.summary(store.routes)
        return ZStack(alignment: .bottomLeading) {
            (recipe?.sand == nil ? NoopHTMLColor.card : .clear)
                .overlay {
                    if let recipe, recipe.sand != nil {
                        if width > 0, !store.points.isEmpty {
                            NoopSandImage(picture: .routes(width: Int(width), height: Int(Self.mapHeight), lines: store.points, color: recipe.scores.strain))
                        }
                    } else { switch store.still {
                    case .picture(let image):
                        Image(uiImage: image).resizable().scaledToFill()
                    case .failed:
                        if let region = NoopHeatmapStore.homeRegion(store.routes) {
                            Map(initialPosition: .region(region), interactionModes: []) {
                                NoopHeatLayer(routes: store.routes)
                            }
                            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
                            .environment(\.colorScheme, .dark)
                            .allowsHitTesting(false)
                        }
                    case .pending:
                        EmptyView()
                    } }
                }
                .frame(height: Self.mapHeight)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .task(id: [store.routes.count, store.routes.last?.id ?? 0, Int(width)]) {
                    if recipe?.sand != nil { await store.makePoints(width: width, height: Self.mapHeight) }
                    else { await store.makeStill(width: width, height: Self.mapHeight, scale: displayScale) }
                }
            LinearGradient(colors: [.clear, NoopHTMLColor.canvas.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.loaded ? "\(s.count) · \(s.km)" : "Reading your routes…")
                        .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .monospacedDigit()
                    if let since = s.since, store.loaded {
                        Text(since.noopCapitalizedFirst)
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                Spacer()
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.inkSoft)
            }
            .padding(16)
        }
        .clipShape(frame)
        .overlay(frame.strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        .contentShape(frame)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your map, \(s.count), \(s.km)")
        .accessibilityAddTraits(.isButton)
    }
}
#endif
