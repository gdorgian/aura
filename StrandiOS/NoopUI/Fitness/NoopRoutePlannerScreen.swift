#if os(iOS)
import SwiftUI
import MapKit
import StrandAnalytics

/// Plan a run or ride on the map. With no stops Aura makes a loop or an out-and-back of the chosen length
/// from where the wearer stands, and "Another" turns it to a new direction; a tap on the map adds a stop
/// and the route goes through the stops instead, with Undo and Clear. Start begins the session on it.
struct NoopRoutePlannerScreen: View {
    let sport: String
    let onStart: (NoopPlannedRoute) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.noopWindow) private var window
    @Environment(Repository.self) private var repo
    @State private var here = NoopHereLocation()
    private let saved = NoopSavedRoutes.shared
    @State private var shape: NoopRoutePlanner.Shape = .loop
    @State private var km: Double
    @State private var heading = Double.random(in: 0..<360)
    /// Stops the wearer tapped; empty means Aura chooses them.
    @State private var stops: [CLLocationCoordinate2D] = []
    @State private var line: [CLLocationCoordinate2D] = []
    @State private var finding = false
    @State private var failed = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var pace: Double?
    @State private var panelHeight: CGFloat = 320
    /// The screen's height, for the panel that scrolls at the largest text sizes.
    @State private var screenHeight: CGFloat = 0
    @State private var naming = false
    @State private var name = ""
    @State private var savedID: String?
    @State private var otherOpen = false
    @State private var otherText = ""
    @State private var tapCount = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    init(sport: String, onStart: @escaping (NoopPlannedRoute) -> Void) {
        self.sport = sport
        self.onStart = onStart
        _km = State(initialValue: Self.presets(sport)[1])
    }

    private static func cycling(_ sport: String) -> Bool { BestEfforts.Family.of(sport: sport) == .ride }
    private var cycling: Bool { Self.cycling(sport) }
    /// Kilometres, on whole kilometres or whole miles.
    private static func presets(_ sport: String) -> [Double] {
        (NoopDistance.miles ? (cycling(sport) ? [6, 12, 25] : [2, 3, 6]) : (cycling(sport) ? [10, 20, 40] : [3, 5, 10]))
            .map { $0 * NoopDistance.metres / 1000 }
    }
    private var presets: [Double] { Self.presets(sport) }
    private var start: CLLocationCoordinate2D? { if case .found(let c) = here.state { c } else { nil } }
    private var meters: Double { NoopRoutePlanner.length(line) }
    private var auto: Bool { stops.isEmpty }
    private var verb: String { cycling ? String(localized: "ride") : sport.lowercased() }

    /// What the route depends on; a change plans it again.
    private var planKey: String {
        let s = start.map { "\($0.latitude),\($0.longitude)" } ?? "-"
        return "\(s)|\(shape.rawValue)|\(km)|\(heading)|" + stops.map { "\($0.latitude),\($0.longitude)" }.joined(separator: ";")
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            map
            panel
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
        .overlay(alignment: .topLeading) {
            NoopCloseButton { dismiss() }.padding(.leading, NoopSpace.l).padding(.top, NoopSpace.s)
        }
        .background(NoopCanvasFill())
        .noopPageAccent(NoopAccent(fill: NoopHTMLColor.blueLight, ink: NoopHTMLColor.blueInk))
        .task { here.locate() }
        .task { pace = await NoopRoutePlanner.usualPace(sport: sport, repo: repo) }
        .task(id: planKey) { await plan() }
        .sensoryFeedback(.selection, trigger: km)
        .sensoryFeedback(.selection, trigger: shape)
        .sensoryFeedback(.impact(weight: .light), trigger: tapCount)
        .alert("Name this route", isPresented: $naming) {
            TextField(defaultName, text: $name)
            Button("Save") { save() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Distance", isPresented: $otherOpen) {
            TextField(NoopDistance.unit, text: $otherText).keyboardType(.decimalPad)
            Button("Use") {
                if let v = Double(otherText.replacingOccurrences(of: ",", with: ".")), (1...200).contains(v) { km = v * NoopDistance.metres / 1000 }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(NoopDistance.miles ? "How far, in miles." : "How far, in kilometres.")
        }
    }

    // MARK: Map

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                if line.count >= 2 {
                    MapPolyline(coordinates: line)
                        .stroke(NoopHTMLColor.blueLight.opacity(0.35), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: line)
                        .stroke(NoopHTMLColor.blueLight, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                if let start {
                    Annotation(String(localized: "point.start", defaultValue: "Start", comment: "Noun: when or where something starts, beside its end"), coordinate: start, anchor: .center) {
                        Circle().fill(NoopHTMLColor.green).frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 2))
                    }
                    .annotationTitles(.hidden)
                }
                ForEach(Array(stops.enumerated()), id: \.offset) { i, c in
                    Annotation(String(localized: "Stop \(i + 1)"), coordinate: c, anchor: .center) {
                        Text("\(i + 1)").font(NoopHTMLFont.sans(NoopType.caption, weight: .bold)).foregroundStyle(NoopHTMLColor.blueInk)
                            .frame(width: 24, height: 24).background(NoopHTMLColor.blueLight, in: Circle())
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.5), lineWidth: 1.5))
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .mapControls { MapCompass() }
            .safeAreaPadding(.bottom, panelHeight)
            .safeAreaPadding(.top, 50)
            // The closed iPhone Duo's status column: the compass keeps left of the clock and the Wi-Fi.
            .safeAreaPadding(.trailing, window.column)
            // Full screen before the tap is read, so the tap and the map measure from the same corner.
            .ignoresSafeArea()
            .onTapGesture { point in
                guard start != nil, let c = proxy.convert(point, from: .local) else { return }
                stops.append(c)
                tapCount += 1
            }
        }
    }

    // MARK: Panel

    private var panel: some View {
        VStack(spacing: 14) {
            if typeSize.isAccessibilitySize {
                // The largest text sizes: the choices scroll within a third of the screen, so the map stays in
                // view and Start stays in reach.
                ScrollView { panelContent }.frame(maxHeight: screenHeight > 0 ? screenHeight * 0.32 : nil)
            } else {
                panelContent
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { saveButton; startButton }
                VStack(spacing: 10) { startButton; saveButton }
            }
        }
        .padding(20)
        .noopPageCard(NoopRadius.panel)
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
        .noopAnimation(NoopMotion.swap, value: auto)
        .noopAnimation(NoopMotion.swap, value: shape)
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { titleBlock; Spacer(minLength: 6); tools }
                VStack(alignment: .leading, spacing: 10) { titleBlock; tools }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(NoopRoutePlanner.Shape.allCases, id: \.self) { s in
                        NoopChip(title: s.rawValue, isOn: shape == s) { shape = s }
                    }
                }
            }
            if auto && shape != .oneWay {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(presets, id: \.self) { d in
                            NoopChip(title: NoopDistance.text(d * 1000, decimals: 0), isOn: km == d) { km = d }
                        }
                        NoopChip(title: presets.contains(km) ? "Other" : NoopCardioGoalText.withUnit(km * 1000), isOn: !presets.contains(km)) {
                            otherText = ""
                            otherOpen = true
                        }
                    }
                }
                .transition(.opacity)
            }
            Divider().overlay(NoopHTMLColor.border)
            result
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(auto ? "New route" : "Your route").font(NoopHTMLFont.outfit(NoopType.title3, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            Text(auto ? (shape == .oneWay ? "Tap where you want to finish" : "Tap the map to add a stop")
                      : "Tap to add another stop")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
        }
    }

    @ViewBuilder private var tools: some View {
        if !auto {
            HStack(spacing: 8) {
                NoopActionButton(title: "Undo", systemImage: "arrow.uturn.backward", variant: .secondary, size: .small, fullWidth: false) {
                    _ = stops.popLast()
                }
                NoopActionButton(title: "Clear", systemImage: "xmark", variant: .secondary, size: .small, fullWidth: false) {
                    stops.removeAll()
                }
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder private var result: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                switch here.state {
                case .denied:
                    Text("Aura plans from where you are. Allow location for Aura in Settings.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                case .finding:
                    Text("Finding where you are…").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                case .found:
                    if failed {
                        Text("No route here. Try another distance or tap the map.")
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if line.count < 2 {
                        Text(finding ? "Finding a route…" : "Tap where you want to finish")
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    } else {
                        Text(NoopCardioGoalText.withUnit(meters))
                            .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit().contentTransition(.numericText()).lineLimit(1).fixedSize()
                            .opacity(finding ? 0.4 : 1)
                        if let pace {
                            Text("about \(Self.minutes(meters * pace)) at your pace")
                                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 6) }
            if here.state == .denied {
                NoopActionButton(title: "Settings", variant: .secondary, size: .small, fullWidth: false) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else if auto && shape != .oneWay && start != nil {
                NoopActionButton(title: "Another", systemImage: "arrow.triangle.2.circlepath", variant: .secondary,
                                 size: .small, fullWidth: false, enabled: !finding) {
                    heading = (heading + 120 + Double.random(in: -20...20)).truncatingRemainder(dividingBy: 360)
                }
            }
        }
        .frame(minHeight: 52)
    }

    /// "40 min" or "1 h 25 min": "40m" would read as metres beside a distance.
    static func minutes(_ seconds: Double) -> String {
        let m = Int((seconds / 60).rounded())
        return m < 60 ? String(localized: "\(m) min") : String(localized: "\(m / 60) h \(String(format: "%02d", m % 60)) min")
    }

    private var ready: Bool { line.count >= 2 && !finding && !failed }

    private var saveButton: some View {
        NoopActionButton(title: savedID == nil ? "Save" : "Saved", systemImage: savedID == nil ? nil : "checkmark",
                         variant: .secondary, enabled: ready && savedID == nil) {
            name = ""
            naming = true
        }
    }

    private var startButton: some View {
        NoopActionButton(title: String(localized: "Start \(verb)"), systemImage: "play.fill", enabled: ready) {
            let route = saved.routes.first { $0.id == savedID } ?? draft(named: defaultName)
            NoopSavedRoutes.shared.active = route
            onStart(route)
        }
    }

    private var defaultName: String {
        let k = NoopCardioGoalText.withUnit(meters)
        switch shape {
        case .loop: return String(localized: "\(k) loop")
        case .outAndBack: return String(localized: "\(k) out and back")
        case .oneWay: return String(localized: "\(k) route")
        }
    }

    private func draft(named n: String) -> NoopPlannedRoute {
        NoopPlannedRoute(name: n, family: NoopPlannedRoute.family(of: sport), coordinates: line, meters: meters)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = draft(named: trimmed.isEmpty ? defaultName : String(trimmed.prefix(40)))
        saved.save(r)
        noopWithAnimation(NoopMotion.swap) { savedID = r.id }
    }

    // MARK: Planning

    private func plan() async {
        guard let start else { return }
        savedID = nil
        failed = false
        if auto && shape == .oneWay {
            line = []
            fit(around: start)
            return
        }
        finding = true
        defer { finding = false }
        do {
            let next: [CLLocationCoordinate2D]
            if auto {
                next = try await NoopRoutePlanner.suggest(from: start, meters: km * 1000, shape: shape, heading: heading, cycling: cycling).line
            } else {
                next = try await NoopRoutePlanner.line(from: start, through: stops, shape: shape, cycling: cycling)
            }
            guard !Task.isCancelled else { return }
            noopWithAnimation(NoopMotion.swap) { line = next }
            // Tapping stops keeps the map still, so the next tap lands where the eye is.
            if auto { fit(line: next) }
        } catch {
            guard !Task.isCancelled else { return }
            noopWithAnimation(NoopMotion.fade) { failed = true }
        }
    }

    private func fit(line c: [CLLocationCoordinate2D]) {
        let poly = MKPolyline(coordinates: c, count: c.count)
        let r = poly.boundingMapRect
        let pad = max(r.size.width, r.size.height) * 0.15 + 200
        noopWithAnimation(NoopMotion.swap) { camera = .rect(r.insetBy(dx: -pad, dy: -pad)) }
    }

    private func fit(around c: CLLocationCoordinate2D) {
        noopWithAnimation(NoopMotion.swap) {
            camera = .region(MKCoordinateRegion(center: c, latitudinalMeters: 3_000, longitudinalMeters: 3_000))
        }
    }
}
#endif
