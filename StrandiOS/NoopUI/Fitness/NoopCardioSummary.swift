#if os(iOS)
import SwiftUI
import MapKit
import Charts
import WhoopStore

// MARK: - Route

/// The route on a quiet dark map: the line in Aura blue, a dot where it started and a ring where it ended.
/// Not interactive — a glance, not a map app — so it never fights the sheet's scroll.
struct NoopRouteCard: View {
    let points: [RouteMath.LatLng]
    let distanceM: Double
    /// The route by heart-rate zone; empty draws the plain blue line.
    var effort: [RouteEffort.Run] = []
    /// Where the elevation scrub is, drawn as a marker on the line.
    var marker: CLLocationCoordinate2D? = nil
    /// A climb picked on the elevation card, drawn over the line in its grade colour.
    var highlight: [CLLocationCoordinate2D] = []
    var highlightColor: Color = NoopHTMLColor.warm
    /// What the wearer hid of this session's route, set on the card's last row.
    @Binding var hidden: SessionRoutePrivacy.Rule?

    private var coordinates: [CLLocationCoordinate2D] {
        points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
    }

    private var region: MKCoordinateRegion {
        let lats = points.map(\.lat), lons = points.map(\.lon)
        let center = CLLocationCoordinate2D(latitude: ((lats.min() ?? 0) + (lats.max() ?? 0)) / 2,
                                            longitude: ((lons.min() ?? 0) + (lons.max() ?? 0)) / 2)
        // Room around the line, and never closer than a few streets.
        let span = MKCoordinateSpan(latitudeDelta: max(0.004, ((lats.max() ?? 0) - (lats.min() ?? 0)) * 1.5),
                                    longitudeDelta: max(0.004, ((lons.max() ?? 0) - (lons.min() ?? 0)) * 1.5))
        return MKCoordinateRegion(center: center, span: span)
    }

    var body: some View {
        NoopSessionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    NoopSessionCardTitle(symbol: "map.fill", title: "Route")
                    Spacer()
                    Text(NoopCardioGoalText.withUnit(distanceM))
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                }
                Map(initialPosition: .region(region), interactionModes: []) {
                    MapPolyline(coordinates: coordinates)
                        .stroke(NoopHTMLColor.blueLight.opacity(0.35), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                    if effort.isEmpty {
                        MapPolyline(coordinates: coordinates)
                            .stroke(NoopHTMLColor.blueLight, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    } else {
                        // Coloured by the heart-rate zone at each point, in the zone colours the heart sheet uses.
                        ForEach(Array(effort.enumerated()), id: \.offset) { _, run in
                            MapPolyline(coordinates: run.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) })
                                .stroke(NoopSessionHeart.zoneColors[min(max(run.zone, 0), 5)],
                                        style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        }
                    }
                    if highlight.count >= 2 {
                        MapPolyline(coordinates: highlight)
                            .stroke(highlightColor, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                    if let first = coordinates.first {
                        Annotation(String(localized: "point.start", defaultValue: "Start", comment: "Noun: when or where something starts, beside its end"), coordinate: first, anchor: .center) {
                            Circle().fill(NoopHTMLColor.green).frame(width: 12, height: 12)
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 2))
                        }
                        .annotationTitles(.hidden)
                    }
                    if let last = coordinates.last, coordinates.count > 1 {
                        Annotation("Finish", coordinate: last, anchor: .center) {
                            Circle().strokeBorder(NoopHTMLColor.ink, lineWidth: 3).frame(width: 14, height: 14)
                                .background(Circle().fill(Color.black.opacity(0.7)))
                        }
                        .annotationTitles(.hidden)
                    }
                    if let marker {
                        Annotation("Here", coordinate: marker, anchor: .center) {
                            Circle().fill(NoopHTMLColor.ink).frame(width: 13, height: 13)
                                .overlay(Circle().strokeBorder(Color.black.opacity(0.65), lineWidth: 3))
                                .shadow(color: .black.opacity(0.4), radius: 4)
                        }
                        .annotationTitles(.hidden)
                    }
                }
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
                .environment(\.colorScheme, .dark)
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .allowsHitTesting(false)
                .accessibilityLabel(NoopDistance.miles ? "Route map, \(NoopCardioGoalText.distance(distanceM)) miles" : "Route map, \(NoopCardioGoalText.distance(distanceM)) kilometres")
                if !effort.isEmpty { effortKey }
                NoopRouteOthersRow(hidden: $hidden)
            }
        }
    }
}

extension NoopRouteCard {
    /// One line under the map: the zones the route passed through, in their colours.
    fileprivate var effortKey: some View {
        let zones = Array(Set(effort.map(\.zone))).sorted()
        return HStack(spacing: NoopSpace.xs) {
            Text("By heart-rate zone".noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            Spacer(minLength: 0)
            ForEach(zones, id: \.self) { zone in
                HStack(spacing: 4) {
                    Capsule().fill(NoopSessionHeart.zoneColors[min(max(zone, 0), 5)]).frame(width: 12, height: 4)
                    Text(zone == 0 ? String(localized: "Easy") : String(localized: "Z\(zone)"))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What other people get of this one route: a menu on the route card's last row. This page's own map stays whole.
/// Route privacy's rules for every session are the first choice, so this can only hide more.
private struct NoopRouteOthersRow: View {
    @Binding var hidden: SessionRoutePrivacy.Rule?

    var body: some View {
        let all = RoutePrivacyStore.rule()
        // Where every route already loses its ends, this session's own "no start or finish" is that same first choice.
        let chosen = Binding(get: { all.hideEndsM > 0 && hidden == .ends ? nil : hidden }, set: { hidden = $0 })
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Divider().overlay(NoopHTMLColor.border)
            if all.hideAll {
                label(Self.noMap, menu: false)
            } else {
                Menu {
                    Picker("What others see", selection: chosen) {
                        Text(Self.usual(all.hideEndsM)).tag(SessionRoutePrivacy.Rule?.none)
                        // Offered only where it hides more than Route privacy already does.
                        if all.hideEndsM == 0 {
                            Text(Self.noEnds).tag(SessionRoutePrivacy.Rule?.some(.ends))
                        }
                        Text(Self.noMap).tag(SessionRoutePrivacy.Rule?.some(.map))
                    }
                } label: {
                    label(hidden == .map ? Self.noMap : hidden == .ends ? Self.noEnds : Self.usual(all.hideEndsM), menu: true)
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            if hidden != nil || all.hideAll {
                Text("For share cards, exported files, Strava and Intervals.icu. A copy already sent stays as it is.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .noopAnimation(NoopMotion.swap, value: hidden)
    }

    /// The two sides in one line; the choice goes under its name at large text.
    private func label(_ value: String, menu: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: NoopSpace.xs) { name; Spacer(minLength: NoopSpace.xs); choice(value, menu: menu) }
            VStack(alignment: .leading, spacing: NoopSpace.xxs) { name; choice(value, menu: menu) }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text("What others see").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
    }

    private func choice(_ value: String, menu: Bool) -> some View {
        HStack(spacing: 5) {
            Text(verbatim: value).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.leading)
            if menu {
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.chevronDim).accessibilityHidden(true)
            }
        }
    }

    private static var noMap: String { String(localized: "No map") }
    private static var noEnds: String { String(localized: "No start or finish") }
    /// What Route privacy leaves of every route.
    private static func usual(_ hideEndsM: Double) -> String { hideEndsM > 0 ? noEnds : String(localized: "The whole route") }
}

// MARK: - Splits

/// One bar per kilometre, longest for the slowest, so the shape of the session reads at once; the fastest
/// whole kilometre is lit.
struct NoopSplitsCard: View {
    let splits: [RouteSplits.Split]

    /// A whole kilometre or mile, not the part at the end.
    private static func whole(_ s: RouteSplits.Split) -> Bool { s.meters >= NoopDistance.metres - 1 }

    /// The fastest whole kilometre, lit only when it really was quicker than the rest (by two seconds).
    private var fastest: Int? {
        let whole = splits.filter(Self.whole)
        guard let best = whole.min(by: { $0.pace < $1.pace }),
              let next = whole.filter({ $0.index != best.index }).map(\.pace).min(),
              next - best.pace >= 2 else { return nil }
        return best.index
    }

    var body: some View {
        let slowest = max(1, splits.map(\.pace).max() ?? 1)
        let quickest = splits.map(\.pace).min() ?? 0
        NoopSessionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    NoopSessionCardTitle(symbol: "flag.2.crossed.fill", title: "Splits")
                    Spacer()
                    Text(NoopDistance.miles ? "per mile" : "per km").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                VStack(spacing: 7) {
                    ForEach(splits, id: \.index) { s in
                        let lit = s.index == fastest
                        HStack(spacing: 10) {
                            Text(Self.whole(s) ? "\(s.index)" : "\(NoopCardioGoalText.distance(s.meters))")
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(NoopHTMLColor.copy)
                                .frame(width: 30, alignment: .leading)
                            GeometryReader { g in
                                // Scaled between the quickest and slowest so differences of seconds still show.
                                let span = max(1, slowest - quickest * 0.85)
                                let f = (s.pace - quickest * 0.85) / span
                                Capsule()
                                    .fill(lit ? NoopHTMLColor.blueLight : NoopHTMLColor.blueLight.opacity(0.35))
                                    .frame(width: max(12, g.size.width * min(1, max(0.08, f))))
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(height: 10)
                            Text(NoopCardioGoalText.clock(Int(NoopDistance.pace(s.pace).rounded())))
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: lit ? .bold : .semibold)).monospacedDigit()
                                .foregroundStyle(lit ? NoopHTMLColor.blueLight : NoopHTMLColor.ink)
                                .frame(width: 52, alignment: .trailing)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(NoopDistance.miles
                                            ? "Mile \(s.index), \(NoopCardioGoalText.clock(Int(NoopDistance.pace(s.pace).rounded()))) per mile\(lit ? ", fastest" : "")"
                                            : "Kilometre \(s.index), \(NoopCardioGoalText.clock(Int(s.pace.rounded()))) per kilometre\(lit ? ", fastest" : "")")
                    }
                }
            }
        }
    }
}

// MARK: - Against your recent sessions

/// This session beside the last few of the same sport: longer or shorter, a lower or higher heart rate, a
/// faster or slower pace. Only differences big enough to mean something are said.
struct NoopCompareCard: View {
    struct Line: Identifiable {
        let id: String
        let symbol: String
        let text: String
        /// True when the change is the good direction for most people (longer, faster, lower heart rate at
        /// the same work), which only sets the arrow's colour.
        let good: Bool
    }

    let sport: String
    let count: Int
    let lines: [Line]

    var body: some View {
        NoopSessionCard {
            VStack(alignment: .leading, spacing: 12) {
                NoopSessionCardTitle(symbol: "chart.line.uptrend.xyaxis",
                                     title: String(localized: "Against your last \(count) sessions"))
                ForEach(lines) { l in
                    HStack(spacing: 10) {
                        Image(systemName: l.symbol).font(.system(size: 11, weight: .bold))
                            .foregroundStyle(l.good ? NoopHTMLColor.green : NoopHTMLColor.warm)
                            .frame(width: 24, height: 24)
                            .background((l.good ? NoopHTMLColor.green : NoopHTMLColor.warm).opacity(0.13), in: Circle())
                        Text(l.text.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit()
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private static func paceChange(_ secPerKm: Double) -> String {
        let clock = NoopCardioGoalText.clock(Int(abs(NoopDistance.pace(secPerKm)).rounded()))
        return switch (NoopDistance.miles, secPerKm < 0) {
        case (false, true): String(localized: "\(clock) /km faster")
        case (false, false): String(localized: "\(clock) /km slower")
        case (true, true): String(localized: "\(clock) /mi faster")
        case (true, false): String(localized: "\(clock) /mi slower")
        }
    }

    /// The lines worth saying, or none. `recent` are earlier sessions of the same sport, newest first.
    static func lines(for row: WorkoutRow, recent: [WorkoutRow]) -> [Line] {
        guard !recent.isEmpty else { return [] }
        var out: [Line] = []
        func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }
        // Moving time, as saved: a paused stretch is not part of the session.
        func moving(_ r: WorkoutRow) -> Double { r.durationS ?? Double(r.endTs - r.startTs) }
        let duration = moving(row)
        if let avg = mean(recent.map(moving)) {
            let d = (duration - avg) / 60
            if abs(d) >= 2 {
                out.append(.init(id: "time", symbol: d > 0 ? "arrow.up" : "arrow.down",
                                 text: d > 0 ? String(localized: "\(Int(abs(d).rounded())) min longer than usual") : String(localized: "\(Int(abs(d).rounded())) min shorter than usual"), good: d > 0))
            }
        }
        if let m = row.distanceM, m > 200, duration > 0,
           let avgPace = mean(recent.compactMap { r in
               guard let rm = r.distanceM, rm > 200 else { return nil }
               return moving(r) / (rm / 1000)
           }) {
            let pace = duration / (m / 1000)
            let d = pace - avgPace
            if abs(d) >= 5 {
                out.append(.init(id: "pace", symbol: d < 0 ? "hare.fill" : "tortoise.fill",
                                 text: paceChange(d), good: d < 0))
            }
        }
        if let hr = row.avgHr, let avgHr = mean(recent.compactMap { $0.avgHr.map(Double.init) }) {
            let d = Double(hr) - avgHr
            if abs(d) >= 3 {
                out.append(.init(id: "hr", symbol: d < 0 ? "heart" : "heart.fill",
                                 text: d < 0 ? String(localized: "Heart rate \(Int(abs(d).rounded())) bpm lower on average") : String(localized: "Heart rate \(Int(abs(d).rounded())) bpm higher on average"), good: d < 0))
            }
        }
        return out
    }
}
// MARK: - Charts

/// The session's charts on one page, each taller than on the summary: heart rate, and pace when the phone
/// recorded a timed route. Pace is the distance covered in each minute, so a stop reads as a gap, not as
/// a crawl.
struct NoopSessionChartsSheet: View {
    let row: WorkoutRow

    @Environment(\.dismiss) private var dismiss
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @State private var pace: [(at: Date, secPerKm: Double)] = []
    @State private var loaded = false

    private var units: UnitSystem {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                NoopSessionHeart(start: row.startTs, end: row.endTs, source: row.source, sourceAvgHr: row.avgHr, sourcePeakHr: row.maxHr, chartOnly: true, chartHeight: 300)
                if pace.count >= 2 {
                    paceCard
                } else if loaded {
                    Text("Pace shows when the session recorded a route on this phone.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "Charts") { dismiss() }
        }
        .task(id: row.startTs) { load() }
    }

    private var paceCard: some View {
        // Pace is shown per the chosen distance unit; faster sits higher, so the axis runs from slow to fast.
        let perUnit = pace.map { units == .imperial ? $0.secPerKm / UnitFormatter.milesPerKilometer : $0.secPerKm }
        let average = perUnit.reduce(0, +) / Double(perUnit.count)
        let fastest = perUnit.min() ?? 0
        let slowest = perUnit.max() ?? 0
        return NoopSessionCard {
            VStack(alignment: .leading, spacing: 14) {
                NoopSessionCardTitle(symbol: "figure.run", title: "Pace")
                HStack(spacing: 0) {
                    figure("Avg", average)
                    figure("Fastest", fastest)
                    figure("Slowest", slowest)
                }
                Chart {
                    ForEach(Array(zip(pace, perUnit).enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Time", p.0.at), y: .value("Pace", p.1))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(NoopHTMLColor.blueLight)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false, reversed: true))
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisValueLabel {
                            if let v = value.as(Double.self) { Text(Self.clock(v)) }
                        }
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                        AxisValueLabel(format: .dateTime.hour().minute())
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .frame(height: 220)
                .noopChartVoice(String(localized: "Pace")) {
                    let unit = UnitFormatter.distanceUnit(units) == "mi" ? "/mi" : "/km"
                    return NoopChartVoice(title: String(localized: "Pace"), dated: zip(pace, perUnit).map { ($0.at, $1) }) {
                        Self.clock($0) + " " + unit
                    }
                }
            }
        }
    }

    private func figure(_ label: String, _ secs: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(Self.clock(secs)).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                Text(UnitFormatter.distanceUnit(units) == "mi" ? "/mi" : "/km")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func clock(_ secs: Double) -> String {
        let s = Int(secs.rounded())
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }

    private func load() {
        defer { loaded = true }
        let key = RouteStore.key(startTs: row.startTs, sport: row.sport)
        let points = (RoutePointStore.load(for: key) ?? []).sorted { $0.tMs < $1.tMs }
        pace = Self.minutePace(points)
    }

    /// Distance covered in each whole minute of the route, as seconds per kilometre. A minute that moved
    /// under 20 m is a stop and is left out rather than drawn as a very slow pace.
    static func minutePace(_ points: [WorkoutRoutePoint]) -> [(at: Date, secPerKm: Double)] {
        guard let first = points.first else { return [] }
        var meters: [Int: Double] = [:]
        for (a, b) in zip(points, points.dropFirst()) {
            let minute = Int((b.tMs - first.tMs) / 60_000)
            meters[minute, default: 0] += RouteMath.haversineMeters(.init(a.lat, a.lon), .init(b.lat, b.lon))
        }
        return meters.keys.sorted().compactMap { m in
            guard let d = meters[m], d >= 20 else { return nil }
            let at = Date(timeIntervalSince1970: TimeInterval(first.tMs) / 1000 + Double(m * 60 + 30))
            return (at, 60 / (d / 1000))
        }
    }
}

#endif
