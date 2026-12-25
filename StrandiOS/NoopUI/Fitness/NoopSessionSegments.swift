#if os(iOS)
import SwiftUI
import Charts
import MapKit
import WhoopStore
import StrandAnalytics
import StrandFitness

// MARK: - Store

/// Personal segments (``PersonalSegments``): stretches the wearer runs or rides again and again, found on the
/// phone from their own routes and timed on every pass. Segments, once found, are kept, so a segment and its
/// name stay put while new sessions arrive; only new stretches are added. Times are worked out again from the
/// routes, never stored, so a deleted session drops its times with it.
@MainActor
@Observable
final class NoopSegmentsStore {
    static let shared = NoopSegmentsStore()

    struct Effort: Identifiable, Equatable, Sendable {
        let sessionStart: Int
        let seconds: Double
        var id: Int { sessionStart }
        var date: Date { Date(timeIntervalSince1970: TimeInterval(sessionStart)) }
    }

    struct Item: Identifiable, Equatable {
        let segment: PersonalSegments.Segment
        let family: BestEfforts.Family
        let name: String
        /// Oldest first.
        let efforts: [Effort]
        var id: String { segment.id }
        var best: Effort? { efforts.min { $0.seconds < $1.seconds } }
        var average: Double { efforts.map(\.seconds).reduce(0, +) / Double(max(1, efforts.count)) }
        /// 1 = fastest.
        func rank(of sessionStart: Int) -> Int? {
            efforts.first { $0.sessionStart == sessionStart }.map { e in efforts.filter { $0.seconds < e.seconds }.count + 1 }
        }
        var detail: String { NoopSegmentsStore.detail(segment) }
        var coordinates: [CLLocationCoordinate2D] {
            segment.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        }
    }

    private(set) var items: [Item] = []
    private(set) var loaded = false

    private struct Stored: Codable, Sendable {
        let family: String
        let segment: PersonalSegments.Segment
    }
    private struct Name: Codable {
        let lat0, lon0, lat1, lon1: Double
        let name: String
    }

    private static let segmentsKey = "noop.segments.v1"
    private static let namesKey = "noop.segments.names.v1"
    /// Newest routes read per sport family: enough for every stretch run this year and more.
    private static let maxTracks = 200
    @ObservationIgnored private var stored: [Stored]
    private var names: [Name]
    @ObservationIgnored private var refreshing = false
    @ObservationIgnored private var builtSeq: Int?

    private init() {
        let d = UserDefaults.standard
        stored = d.data(forKey: Self.segmentsKey).flatMap { try? JSONDecoder().decode([Stored].self, from: $0) } ?? []
        names = d.data(forKey: Self.namesKey).flatMap { try? JSONDecoder().decode([Name].self, from: $0) } ?? []
    }

    func item(_ id: String) -> Item? { items.first { $0.id == id } }

    /// The segments one session passed, best results first.
    func passes(sessionStart: Int) -> [NoopSegmentPass] {
        items.compactMap { item -> NoopSegmentPass? in
            guard let rank = item.rank(of: sessionStart),
                  let mine = item.efforts.first(where: { $0.sessionStart == sessionStart }),
                  let best = item.best else { return nil }
            return NoopSegmentPass(id: item.id, name: item.name, detail: item.detail, seconds: mine.seconds,
                                   rank: rank, passes: item.efforts.count, bestSeconds: best.seconds)
        }
        .sorted { ($0.rank, -$0.passes) < ($1.rank, -$1.passes) }
    }

    func refresh(repo: Repository) async {
        guard !refreshing, builtSeq != NoopWorkoutList.seq(repo) else { return }
        refreshing = true
        defer { refreshing = false }
        let seq = NoopWorkoutList.seq(repo)
        let rows = await NoopWorkoutList.rows(repo)
        var tracks: [BestEfforts.Family: [(start: Int, fixes: [PersonalSegments.Fix])]] = [:]
        let routes = RouteStore.loadMap()
        for row in rows {
            guard let family = BestEfforts.Family.of(sport: row.sport),
                  (tracks[family]?.count ?? 0) < Self.maxTracks,
                  let points = RouteStore.loadWithPoints(startTs: row.startTs, sport: row.sport, in: routes)?.points,
                  points.count >= 2 else { continue }
            let fixes = points.map { PersonalSegments.Fix(t: Double($0.tMs) / 1000, lat: $0.lat, lon: $0.lon, alt: $0.altM) }
            tracks[family, default: []].append((row.startTs, fixes))
        }
        let known = stored
        let result = await Task.detached(priority: .utility) { () -> (segments: [Stored], efforts: [String: [Effort]]) in
            var segments = known
            for (family, list) in tracks {
                let mine = segments.filter { $0.family == family.rawValue }.map(\.segment)
                for found in PersonalSegments.find(list.map(\.fixes)) where !mine.contains(where: { Self.same($0, found) }) {
                    segments.append(Stored(family: family.rawValue, segment: found))
                }
            }
            var efforts: [String: [Effort]] = [:]
            for s in segments {
                guard let family = BestEfforts.Family(rawValue: s.family) else { continue }
                let start = s.segment.points[0]
                for t in tracks[family] ?? [] where Self.passesNear(t.fixes, start) {
                    if let secs = PersonalSegments.time(t.fixes, on: s.segment) {
                        efforts[s.segment.id, default: []].append(Effort(sessionStart: t.start, seconds: secs))
                    }
                }
            }
            return (segments, efforts)
        }.value
        stored = result.segments
        if let data = try? JSONEncoder().encode(stored) { UserDefaults.standard.set(data, forKey: Self.segmentsKey) }
        build(efforts: result.efforts)
        loaded = true
        builtSeq = seq
    }

    /// The name the wearer gave the segment, or nil to go back to its own.
    func rename(_ id: String, to name: String?) {
        guard let seg = items.first(where: { $0.id == id })?.segment, let a = seg.points.first, let b = seg.points.last else { return }
        names.removeAll { Self.near($0, a, b) }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { names.append(Name(lat0: a.lat, lon0: a.lon, lat1: b.lat, lon1: b.lon, name: String(trimmed.prefix(40)))) }
        if let data = try? JSONEncoder().encode(names) { UserDefaults.standard.set(data, forKey: Self.namesKey) }
        items = items.map { $0.id == id ? Item(segment: $0.segment, family: $0.family, name: self.name(for: $0.segment), efforts: $0.efforts) : $0 }
    }

    func hasOwnName(_ id: String) -> Bool {
        guard let seg = item(id)?.segment, let a = seg.points.first, let b = seg.points.last else { return false }
        return names.contains { Self.near($0, a, b) }
    }

    private func build(efforts: [String: [Effort]]) {
        items = stored.compactMap { s -> Item? in
            guard let family = BestEfforts.Family(rawValue: s.family),
                  let list = efforts[s.segment.id], list.count >= 2 else { return nil }
            return Item(segment: s.segment, family: family, name: name(for: s.segment),
                        efforts: list.sorted { $0.sessionStart < $1.sessionStart })
        }
        .sorted { $0.efforts.count > $1.efforts.count }
        // Home Turf counts every pass once, kept past the routes the capped route map later drops.
        TrophyHistoryLog.record { h in
            let have = Set(h.segmentPasses.compactMap(\.group))
            for item in items {
                for e in item.efforts where !have.contains("\(item.id)|\(e.sessionStart)") {
                    h.segmentPasses.append(TrophyEvent(date: e.date, group: "\(item.id)|\(e.sessionStart)"))
                }
            }
        }
    }

    private func name(for seg: PersonalSegments.Segment) -> String {
        if let a = seg.points.first, let b = seg.points.last, let own = names.first(where: { Self.near($0, a, b) }) { return own.name }
        return Self.defaultName(seg)
    }

    static func defaultName(_ seg: PersonalSegments.Segment) -> String {
        if let c = seg.category { return c == .hc ? String(localized: "HC climb") : String(localized: "Cat \(c.rawValue) climb") }
        let g = seg.grade ?? 0
        if g >= 0.03 { return "Climb" }
        if g <= -0.03 { return "Descent" }
        return "Flat stretch"
    }

    /// "1.7 km · 5 %", the grade left out where the stretch is flat or heights are missing.
    nonisolated static func detail(_ seg: PersonalSegments.Segment) -> String {
        let km = NoopDistance.text(seg.meters)
        guard let g = seg.grade, abs(g) >= 0.02 else { return km }
        return km + " · " + String(format: "%@%.0f %%", locale: AppLanguage.activeLocale, g < 0 ? "−" : "", abs(g) * 100)
    }

    private nonisolated static func same(_ a: PersonalSegments.Segment, _ b: PersonalSegments.Segment) -> Bool {
        meters(a.points[0], b.points[0]) < 2 * PersonalSegments.gateMeters
            && meters(a.points[a.points.count - 1], b.points[b.points.count - 1]) < 2 * PersonalSegments.gateMeters
    }

    /// A cheap first look before timing: does the track come anywhere near the segment's start?
    private nonisolated static func passesNear(_ track: [PersonalSegments.Fix], _ p: PersonalSegments.Segment.Point) -> Bool {
        track.contains { abs($0.lat - p.lat) < 0.001 && abs($0.lon - p.lon) < 0.0015 }
    }

    private static func near(_ n: Name, _ a: PersonalSegments.Segment.Point, _ b: PersonalSegments.Segment.Point) -> Bool {
        meters(.init(lat: n.lat0, lon: n.lon0), a) < 2 * PersonalSegments.gateMeters
            && meters(.init(lat: n.lat1, lon: n.lon1), b) < 2 * PersonalSegments.gateMeters
    }

    private nonisolated static func meters(_ a: PersonalSegments.Segment.Point, _ b: PersonalSegments.Segment.Point) -> Double {
        RouteMatch.meters(.init(lat: a.lat, lon: a.lon), .init(lat: b.lat, lon: b.lon))
    }
}

/// One segment this session passed: its name, this pass's time and how it ranks among every pass.
struct NoopSegmentPass: Identifiable, Equatable {
    let id: String
    let name: String
    let detail: String
    let seconds: Double
    /// 1 = fastest of all passes.
    let rank: Int
    let passes: Int
    let bestSeconds: Double

    var rankLine: String {
        if passes == 1 { return "First time, your best so far" }
        switch rank {
        case 1: return "Personal record"
        case 2: return "Second best time"
        case 3: return "Third best time"
        default: return String(localized: "\(NoopEffortText.clock(seconds - bestSeconds)) off your best")
        }
    }
}

// MARK: - Session card

/// The segments a session passed, under its route map: a medal and a verdict for each, in the words of
/// Best efforts. A tap lights the stretch up on the map and opens its history.
struct NoopSessionSegmentsCard: View {
    let passes: [NoopSegmentPass]
    let selected: String?
    let onTap: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showAll = false
    private static let shown = 3

    var body: some View {
        NoopSessionCard {
            VStack(alignment: .leading, spacing: 12) {
                let prs = passes.filter { $0.rank == 1 && $0.passes > 1 }.count
                let badge = Text(prs == 1 ? String(localized: "1 record") : String(localized: "\(prs) records")).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.gold).lineLimit(1).minimumScaleFactor(0.85)
                    .padding(.horizontal, 9).frame(minHeight: 24)
                    .background(NoopHTMLColor.gold.opacity(0.14), in: Capsule())
                if typeSize.isAccessibilitySize {
                    NoopSessionCardTitle(symbol: "road.lanes", title: "Your segments")
                    if prs > 0 { badge }
                } else {
                    HStack {
                        NoopSessionCardTitle(symbol: "road.lanes", title: "Your segments")
                        Spacer()
                        if prs > 0 { badge }
                    }
                }
                VStack(spacing: 0) {
                    let list = showAll ? passes : Array(passes.prefix(Self.shown))
                    ForEach(list) { p in
                        row(p)
                            .overlay(alignment: .bottom) {
                                if p.id != list.last?.id { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5) }
                            }
                    }
                }
                if passes.count > Self.shown {
                    NoopActionButton(title: showAll ? String(localized: "Show fewer") : String(localized: "Show all \(passes.count)"), variant: .plain, size: .small,
                                     fullWidth: false) {
                        noopWithAnimation(NoopMotion.swap) { showAll.toggle() }
                    }
                }
            }
        }
    }

    private func row(_ p: NoopSegmentPass) -> some View {
        let medal = p.rank <= 3 && p.passes > 1
        let words = VStack(alignment: .leading, spacing: 1) {
            Text(p.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            Text(p.detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            Text(p.rankLine.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(medal ? NoopEffortMedal.color(p.rank) : NoopHTMLColor.copy)
        }
        let time = Text(NoopEffortText.clock(p.seconds)).font(NoopHTMLFont.outfit(NoopType.title3))
            .foregroundStyle(NoopHTMLColor.ink).monospacedDigit().lineLimit(1).fixedSize()
        return Button { onTap(p.id) } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    // The largest text sizes: the words get the full width and the time its own line.
                    VStack(alignment: .leading, spacing: 6) {
                        if medal { NoopEffortMedal(rank: p.rank) }
                        words
                        HStack { time; Spacer(); NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 12) {
                        if medal { NoopEffortMedal(rank: p.rank) } else { Color.clear.frame(width: 34, height: 34) }
                        words
                        Spacer(minLength: 8)
                        time
                        NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 58)
            .background(alignment: .leading) {
                // The row whose stretch is lit on the map carries a thin bar in the map's colour.
                Capsule().fill(NoopHTMLColor.warm).frame(width: 3).padding(.vertical, 10).offset(x: -18)
                    .opacity(selected == p.id ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows it on the map and opens its times")
    }
}

// MARK: - Segment sheet

/// One segment: where it is, every pass over time, the fastest three, and its name to change.
struct NoopSegmentSheet: View {
    let id: String
    /// The session the sheet was opened from, marked among the passes.
    var sessionStart: Int? = nil
    /// Opens a pass's session; nil where the sheet sits on a session already.
    var openSession: ((Int) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    private let store = NoopSegmentsStore.shared
    @State private var renaming = false
    @State private var draft = ""
    private let tint = NoopHTMLColor.blueLight

    var body: some View {
        Group {
            if let item = store.item(id) { content(item) } else { Color.clear }
        }
        .noopSheetHeader {
            NoopSheetHeader(title: store.item(id)?.name ?? "Segment", subtitle: store.item(id)?.detail) { dismiss() } trailing: {
                NoopSheetAction(title: "Rename") {
                    draft = store.hasOwnName(id) ? (store.item(id)?.name ?? "") : ""
                    renaming = true
                }
            }
        }
        .alert("Name this segment", isPresented: $renaming) {
            TextField(store.item(id).map { NoopSegmentsStore.defaultName($0.segment) } ?? "", text: $draft)
            Button("Save") { store.rename(id, to: draft) }
            if store.hasOwnName(id) { Button("Use its own name") { store.rename(id, to: nil) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A name you will know it by, like the street or the hill.")
        }
    }

    private func content(_ item: NoopSegmentsStore.Item) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                map(item)
                HStack(spacing: 0) {
                    figure("Best", item.best.map { NoopEffortText.clock($0.seconds) })
                    figure("Average", NoopEffortText.clock(item.average))
                    figure(item.family == .run ? "Runs" : "Rides", "\(item.efforts.count)")
                }
                if item.efforts.count >= 2 { chart(item) }
                NoopSessionHeading(title: "Fastest")
                VStack(spacing: 0) {
                    let ranked = item.efforts.sorted { $0.seconds < $1.seconds }
                    ForEach(Array(ranked.enumerated()), id: \.element.id) { i, e in
                        effortRow(e, rank: i + 1)
                        if e.id != ranked.last?.id { Divider().overlay(NoopHTMLColor.border) }
                    }
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
    }

    private func map(_ item: NoopSegmentsStore.Item) -> some View {
        let c = item.coordinates
        let lats = c.map(\.latitude), lons = c.map(\.longitude)
        let region = MKCoordinateRegion(
            center: .init(latitude: ((lats.min() ?? 0) + (lats.max() ?? 0)) / 2, longitude: ((lons.min() ?? 0) + (lons.max() ?? 0)) / 2),
            span: .init(latitudeDelta: max(0.003, ((lats.max() ?? 0) - (lats.min() ?? 0)) * 1.6),
                        longitudeDelta: max(0.003, ((lons.max() ?? 0) - (lons.min() ?? 0)) * 1.6)))
        return Map(initialPosition: .region(region), interactionModes: []) {
            MapPolyline(coordinates: c)
                .stroke(NoopHTMLColor.warm.opacity(0.35), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: c)
                .stroke(NoopHTMLColor.warm, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            if let first = c.first {
                Annotation(String(localized: "point.start", defaultValue: "Start", comment: "Noun: when or where something starts, beside its end"), coordinate: first, anchor: .center) {
                    Circle().fill(NoopHTMLColor.green).frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 2))
                }
                .annotationTitles(.hidden)
            }
            if let last = c.last {
                Annotation("Finish", coordinate: last, anchor: .center) {
                    Circle().strokeBorder(NoopHTMLColor.ink, lineWidth: 3).frame(width: 14, height: 14)
                        .background(Circle().fill(Color.black.opacity(0.7)))
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .accessibilityLabel("Map of the segment")
    }

    private func chart(_ item: NoopSegmentsStore.Item) -> some View {
        NoopSessionCard {
            VStack(alignment: .leading, spacing: 12) {
                NoopSessionCardTitle(symbol: "chart.xyaxis.line", title: "Every pass")
                Chart {
                    ForEach(item.efforts) { e in
                        LineMark(x: .value("Date", e.date), y: .value("Time", e.seconds / 60))
                            .foregroundStyle(tint.opacity(0.35)).interpolationMethod(.monotone)
                        PointMark(x: .value("Date", e.date), y: .value("Time", e.seconds / 60))
                            .symbolSize(e.sessionStart == sessionStart ? 110 : 40)
                            .foregroundStyle(e.sessionStart == sessionStart ? tint : NoopHTMLColor.copy)
                    }
                    if let best = item.best {
                        RuleMark(y: .value("Best", best.seconds / 60))
                            .foregroundStyle(NoopHTMLColor.gold.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    }
                }
                // Faster is higher, as on the route card.
                .chartYScale(domain: .automatic(includesZero: false, reversed: true))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine().foregroundStyle(NoopHTMLColor.border)
                        AxisValueLabel { if let m = v.as(Double.self) { Text(NoopEffortText.clock(m * 60)) } }
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                    }
                }
                .frame(height: 140)
                .noopChartVoice(String(localized: "Every pass")) {
                    NoopChartVoice(title: String(localized: "Every pass"), dated: item.efforts.map { ($0.date, $0.seconds) },
                                   usual: item.best.map { String(localized: "Best \(NoopEffortText.clock($0.seconds))") }, value: NoopEffortText.clock)
                }
            }
        }
    }

    private func effortRow(_ e: NoopSegmentsStore.Effort, rank: Int) -> some View {
        let this = e.sessionStart == sessionStart
        let label = HStack(spacing: 12) {
            if rank <= 3 { NoopEffortMedal(rank: rank) } else {
                Text("\(rank)").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(NoopQuietInk()).frame(width: 34)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(e.date.formatted(.dateTime.day().month(.abbreviated).year()))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                if this {
                    Text("This session").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(tint)
                }
            }
            Spacer()
            Text(NoopEffortText.clock(e.seconds)).font(NoopHTMLFont.outfit(NoopType.title3))
                .foregroundStyle(NoopHTMLColor.ink).monospacedDigit().lineLimit(1).fixedSize()
            if openSession != nil { NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim) }
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        return Group {
            if let openSession {
                Button { dismiss(); openSession(e.sessionStart) } label: { label }.buttonStyle(NoopHTMLPressStyle())
            } else {
                label.accessibilityElement(children: .combine)
            }
        }
    }

    private func figure(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            Text(value ?? "—").font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Fitness section

/// Every segment on the Fitness page, the most-run first, each with its best time.
struct NoopFitnessSegmentsSection: View {
    var navigation: NoopNavigation
    @Environment(Repository.self) private var repo
    private let store = NoopSegmentsStore.shared
    @State private var family: BestEfforts.Family = .run
    @State private var open: String?
    @State private var showAll = false
    @Environment(\.dynamicTypeSize) private var typeSize
    private static let shown = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let families = BestEfforts.Family.allCases.filter { f in store.items.contains { $0.family == f } }
            if families.count > 1 {
                HStack(spacing: 8) {
                    ForEach(families, id: \.self) { f in
                        NoopChip(title: f == .run ? "Running" : "Cycling", isOn: family == f) {
                            noopWithAnimation(NoopMotion.swap) { family = f }
                        }
                    }
                }
            }
            let chosen = families.count == 1 ? families[0] : family
            let list = store.items.filter { $0.family == chosen }
            if list.isEmpty {
                Text(store.loaded ? "Run or ride the same stretch three times and it becomes a segment, timed every time you pass it."
                                  : "Reading your routes…")
                    .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .modifier(NoopFitnessDashed())
            } else {
                let rows = showAll ? list : Array(list.prefix(Self.shown))
                VStack(spacing: 0) {
                    ForEach(rows) { item in
                        row(item)
                        if item.id != rows.last?.id { Divider().overlay(NoopHTMLColor.border) }
                    }
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                .transition(.opacity)
                if list.count > Self.shown {
                    NoopActionButton(title: showAll ? String(localized: "Show fewer") : String(localized: "Show all \(list.count)"), variant: .plain, size: .small,
                                     fullWidth: false) {
                        noopWithAnimation(NoopMotion.swap) { showAll.toggle() }
                    }
                }
            }
        }
        .padding(.bottom, 22)
        .task {
            await store.refresh(repo: repo)
        }
        .sheet(item: Binding(get: { open.map(SheetID.init) }, set: { open = $0?.id })) { s in
            NoopSegmentSheet(id: s.id) { navigation.openSession(startTs: $0) }.noopSheet()
        }
    }

    private struct SheetID: Identifiable { let id: String }

    private func row(_ item: NoopSegmentsStore.Item) -> some View {
        let words = VStack(alignment: .leading, spacing: 1) {
            Text(item.name.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Text(item.family == .run ? String(localized: "\(item.detail) · \(item.efforts.count) runs") : String(localized: "\(item.detail) · \(item.efforts.count) rides"))
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
        }
        let best = Text(item.best.map { "Best " + NoopEffortText.clock($0.seconds) } ?? "—")
            .noopCardFont(.outfit(NoopType.title3)).foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink)).monospacedDigit().lineLimit(1)
        return Button { open = item.id } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) {
                        words
                        HStack { best; Spacer(); NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 12) {
                        words
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(item.best.map { NoopEffortText.clock($0.seconds) } ?? "—").noopCardFont(.outfit(NoopType.title3))
                                .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink)).monospacedDigit().lineLimit(1).fixedSize()
                            Text("Best").noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}
#endif
