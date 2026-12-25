#if os(iOS)
import SwiftUI
import WhoopStore

// MARK: - Sources: one colour and mark per place history comes from
//
// The same source looks the same everywhere it appears: the import list, a report, the coverage calendar
// and its legend. Colours come from the palette only; brand marks are the ones the import list already
// draws, tinted.

struct AuraSourceStyle: Hashable, Identifiable {
    let id: String
    let name: String
    let symbol: String
    let mark: String?
    let tint: Color
    /// Lower sorts first: the colour a day takes when several sources recorded it.
    let rank: Int

    static let strap = AuraSourceStyle(id: "strap", name: String(localized: "Your strap"), symbol: "waveform.path.ecg", mark: nil, tint: NoopHTMLColor.blue, rank: 0)
    static let backup = AuraSourceStyle(id: "backup", name: String(localized: "Noop backup"), symbol: "arrow.triangle.2.circlepath", mark: nil, tint: NoopHTMLColor.blueLight, rank: 1)
    static let apple = AuraSourceStyle(id: "apple", name: "Apple Health", symbol: "heart.fill", mark: nil, tint: NoopHTMLColor.red, rank: 2)
    static let google = AuraSourceStyle(id: "google", name: "Google or Fitbit", symbol: "chart.bar.fill", mark: "import-google", tint: NoopHTMLColor.aqua, rank: 3)
    static let garmin = AuraSourceStyle(id: "garmin", name: "Garmin", symbol: "triangle.fill", mark: "import-garmin", tint: NoopHTMLColor.night, rank: 4)
    static let oura = AuraSourceStyle(id: "oura", name: "Oura", symbol: "circle.circle", mark: "import-oura", tint: NoopHTMLColor.gold, rank: 5)
    static let mi = AuraSourceStyle(id: "mi", name: "Mi Band", symbol: "capsule.fill", mark: "import-xiaomi", tint: NoopHTMLColor.amber, rank: 6)
    static let samsung = AuraSourceStyle(id: "samsung", name: "Samsung Health", symbol: "s.circle.fill", mark: "import-samsung", tint: NoopHTMLColor.nightLight, rank: 7)
    static let withings = AuraSourceStyle(id: "withings", name: "Withings", symbol: "scalemass.fill", mark: "import-withings", tint: NoopHTMLColor.green, rank: 8)
    static let zepp = AuraSourceStyle(id: "zepp", name: "Zepp or Amazfit", symbol: "applewatch", mark: "import-zepp", tint: NoopHTMLColor.volt, rank: 9)
    static let polar = AuraSourceStyle(id: "polar", name: "Polar", symbol: "snowflake", mark: "import-polar", tint: NoopHTMLColor.blush, rank: 10)
    static let strava = AuraSourceStyle(id: "strava", name: "Strava", symbol: "figure.run", mark: "import-strava", tint: NoopHTMLColor.warm, rank: 11)

    static func other(_ id: String) -> AuraSourceStyle {
        AuraSourceStyle(id: "other-\(id)", name: id, symbol: "square.stack.3d.up.fill", mark: nil, tint: NoopHTMLColor.faint, rank: 50)
    }

    /// The source a stored row's `deviceId` belongs to. A computed sibling ("-noop") is its source's.
    static func of(deviceId raw: String) -> AuraSourceStyle {
        let id = raw.hasSuffix(DeviceRegistryStore.computedSuffix) ? String(raw.dropLast(DeviceRegistryStore.computedSuffix.count)) : raw
        if id == Repository.whoopSource || id.hasPrefix("whoop") { return .strap }
        if id == Repository.appleHealthSource { return .apple }
        if id.hasPrefix("google") || id.hasPrefix("fitbit") || id == Repository.healthConnectSource { return .google }
        if id.hasPrefix("garmin") { return .garmin }
        if id.hasPrefix("oura") { return .oura }
        if id.hasPrefix("xiaomi") || id.hasPrefix("mi-") { return .mi }
        if id.hasPrefix("samsung") { return .samsung }
        if id.hasPrefix("withings") { return .withings }
        if id.hasPrefix("zepp") { return .zepp }
        if id.hasPrefix("polar") { return .polar }
        if id.hasPrefix("strava") || id == "activity-file" { return .strava }
        return .other(id)
    }

    /// How an import is drawn: a backup as a backup, a file as the source it wrote.
    static func of(batch: ImportLog.Batch) -> AuraSourceStyle {
        if batch.kind != .file { return .backup }
        return batch.deviceIds.first.map(of(deviceId:)) ?? .other(batch.source)
    }

    /// The name an import shows. The log keeps a backup's name as it was written when it came in, and before 23 Dec
    /// 2026 that name said Noop, in the wearer's language. The stored name stays; the screen says Aura.
    static func title(kind: ImportLog.Kind, source: String) -> String {
        guard kind != .file, source.contains("Noop") else { return source }
        return oldBackupNames.contains(source) ? backup.name : String(localized: "Backup from another Noop app")
    }

    /// "Noop backup" as it was stored in en, de, es, ka and ru.
    private static let oldBackupNames: Set<String> = [
        "Noop backup",
        "Noop-Backup",
        "Copia de seguridad de Noop",
        "Noop\u{2011}ის სარეზერვო ასლი",
        "Копия Noop",
    ]
}

/// The source's tile: its mark, or its symbol, in its colour on a tinted ground.
struct AuraSourceTile: View {
    let style: AuraSourceStyle
    var size: CGFloat = 40

    var body: some View {
        Group {
            if let mark = style.mark {
                Image(mark).resizable().renderingMode(.template).scaledToFit().padding(size * 0.2)
            } else {
                Image(systemName: style.symbol).font(.system(size: size * 0.42, weight: .semibold))
            }
        }
        .foregroundStyle(style.tint)
        .frame(width: size, height: size)
        .background(style.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).strokeBorder(style.tint.opacity(0.22), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

// MARK: - The model behind the screens

@MainActor
@Observable
final class NoopImportsModel {
    static let shared = NoopImportsModel()

    struct Gap: Identifiable, Equatable {
        let from: Date
        let to: Date
        var id: Date { from }
        var days: Int { (Calendar.current.dateComponents([.day], from: from, to: to).day ?? 0) + 1 }
    }

    private(set) var batches: [ImportLog.Batch] = []
    /// Local day key ("2026-11-03") to the sources that recorded something that day, best first.
    private(set) var days: [String: [AuraSourceStyle]] = [:]
    private(set) var legend: [(style: AuraSourceStyle, days: Int)] = []
    private(set) var gaps: [Gap] = []
    private(set) var first: Date?
    private(set) var loaded = false
    /// Sources brought in from export files before imports were written down: their days, with no log to undo.
    private(set) var earlier: [(style: AuraSourceStyle, days: Int)] = []

    /// The sources only an export file writes. Apple Health and Google sync on their own, so their days are
    /// never "an earlier import".
    nonisolated static let fileOnlySources: Set<String> = [
        "oura-import", "fitbit-import", "garmin-import", "google-health-import", "samsung-import",
        "withings-import", "zepp-import", "xiaomi-band", "polar-import", "strava-import",
    ]

    /// The shortest stretch with nothing recorded that is worth pointing out.
    static let gapWorthNaming = 14

    func load(repo: Repository) async {
        guard let store = await repo.storeHandle() else { loaded = true; return }
        let batches = (try? await store.importBatches()) ?? []
        let coverage = (try? await store.coverage()) ?? Coverage()
        let built = await Task.detached(priority: .userInitiated) { Self.build(coverage) }.value
        self.batches = batches
        let logged = Set(batches.flatMap(\.deviceIds))
        self.earlier = coverage.days
            .filter { Self.fileOnlySources.contains($0.key) && !logged.contains($0.key) && !$0.value.isEmpty }
            .map { (style: AuraSourceStyle.of(deviceId: $0.key), days: $0.value.count) }
            .sorted { $0.style.rank < $1.style.rank }
        self.days = built.days
        self.legend = built.legend
        self.gaps = built.gaps
        self.first = built.first
        loaded = true
    }

    /// Removes what an import added and reloads everything that shows it. Nil when nothing could be removed.
    func undo(_ batch: ImportLog.Batch, model: AppModel) async -> Int? {
        guard let store = await model.repo.storeHandle(),
              let removed = try? await store.undoImport(batch.id) else { return nil }
        try? await store.checkpointWAL()
        await model.intelligence.analyzeRecent()
        await model.repo.refresh()
        await load(repo: model.repo)
        return removed
    }

    nonisolated private static func build(_ coverage: Coverage)
        -> (days: [String: [AuraSourceStyle]], legend: [(style: AuraSourceStyle, days: Int)], gaps: [Gap], first: Date?) {
        var byDay: [String: Set<AuraSourceStyle>] = [:]
        for (id, keys) in coverage.days {
            let style = AuraSourceStyle.of(deviceId: id)
            for key in keys { byDay[key, default: []].insert(style) }
        }
        for (id, ends) in coverage.nightEnds {
            let style = AuraSourceStyle.of(deviceId: id)
            for end in ends { byDay[Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(end))), default: []].insert(style) }
        }
        for (id, starts) in coverage.workoutStarts {
            let style = AuraSourceStyle.of(deviceId: id)
            for start in starts { byDay[Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(start))), default: []].insert(style) }
        }
        let days = byDay.mapValues { $0.sorted { $0.rank < $1.rank } }
        var counts: [AuraSourceStyle: Int] = [:]
        for styles in days.values { for style in styles { counts[style, default: 0] += 1 } }
        let legend = counts.map { (style: $0.key, days: $0.value) }.sorted { $0.style.rank < $1.style.rank }

        let keys = days.keys.sorted()
        let first = keys.first.flatMap(Self.date(of:))
        var gaps: [Gap] = []
        if let first, let todayStart = Calendar.current.startOfDay(for: Date()) as Date? {
            var day = first, runStart: Date?
            let calendar = Calendar.current
            while day <= todayStart {
                let recorded = days[Repository.localDayKey(day)] != nil
                if !recorded, runStart == nil { runStart = day }
                if recorded, let start = runStart {
                    let gap = Gap(from: start, to: calendar.date(byAdding: .day, value: -1, to: day)!)
                    if gap.days >= gapWorthNaming { gaps.append(gap) }
                    runStart = nil
                }
                day = calendar.date(byAdding: .day, value: 1, to: day)!
            }
        }
        return (days, legend, gaps.sorted { $0.days > $1.days }, first)
    }

    nonisolated static func date(of key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

// MARK: - The card on the import screen

/// "Your history": a year of coverage at a glance, and the way into every import.
struct NoopImportsCard: View {
    @Environment(Repository.self) private var repo
    private let imports = NoopImportsModel.shared
    var flow: NoopDataFlow
    @State private var showing = false

    var body: some View {
        // A container that is always there: a task on an empty group never runs, so nothing would load.
        VStack(spacing: 0) {
            if imports.loaded, !imports.days.isEmpty || !imports.batches.isEmpty {
                Button { showing = true } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Text("Your history")
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Spacer(minLength: 0)
                            Text(summary)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopQuietInk())
                                .monospacedDigit()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(NoopQuietInk())
                        }
                        NoopCoverageStrip(days: imports.days)
                            .frame(height: 34)
                        NoopSourceLegend(legend: imports.legend, compact: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Your history, \(summary)")
                .accessibilityHint("Shows every import, what it brought and the days with nothing recorded")
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(NoopMotion.enter, value: imports.loaded)
        .task { await imports.load(repo: repo) }
        // A finished import or restore changes what the card shows.
        .onChange(of: flow.batch.filter(\.isDone).count) { _, _ in Task { await imports.load(repo: repo) } }
        .sheet(isPresented: $showing) {
            NoopImportsSheet()
                .noopSheet([.large])
                // Outside the sheet style, so its glass takes Your data's colour too.
                .noopPageAccent(.yourData)
        }
        // `--noop-auto-shots` only: the walk opens the sheet by name, when the card is there to tap.
        .onReceive(NoopAutoScroll.shotSheets) { showing = $0 == "import-history" && imports.loaded && (!imports.days.isEmpty || !imports.batches.isEmpty) }
    }

    private var summary: String {
        let imported = imports.batches.filter { $0.undoneAt == nil }.count
        let since = imports.first.map { $0.formatted(.dateTime.month(.abbreviated).year()) }
        switch (imported, since) {
        case (0, let since?): return String(localized: "Since \(since)")
        case (1, let since?): return String(localized: "1 import · since \(since)")
        case (let n, let since?): return String(localized: "\(n) imports · since \(since)")
        case (1, nil): return String(localized: "1 import")
        case (let n, nil): return String(localized: "\(n) imports")
        }
    }
}

/// The last twelve months as twelve bars: how much of each month is covered, in its main source's colour.
struct NoopCoverageStrip: View {
    let days: [String: [AuraSourceStyle]]

    var body: some View {
        let months = Self.months(days)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(months, id: \.start) { month in
                VStack(spacing: 4) {
                    GeometryReader { geo in
                        let h = max(3, geo.size.height * month.covered)
                        VStack { Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                .fill(month.tint ?? NoopHTMLColor.border)
                                .frame(height: month.covered > 0 ? h : 3)
                        }
                    }
                    Text(month.start.formatted(.dateTime.month(.narrow)))
                        .font(NoopHTMLFont.sans(11))
                        .foregroundStyle(NoopQuietInk())
                }
            }
        }
        .accessibilityHidden(true)
    }

    struct Month { let start: Date; let covered: Double; let tint: Color? }

    static func months(_ days: [String: [AuraSourceStyle]]) -> [Month] {
        let calendar = Calendar.current
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: Date()))!
        return (0..<12).reversed().map { back in
            let start = calendar.date(byAdding: .month, value: -back, to: thisMonth)!
            let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
            var covered = 0
            var tally: [AuraSourceStyle: Int] = [:]
            for offset in 0..<count {
                let day = calendar.date(byAdding: .day, value: offset, to: start)!
                guard day <= Date(), let styles = days[Repository.localDayKey(day)], let main = styles.first else { continue }
                covered += 1
                tally[main, default: 0] += 1
            }
            let elapsed = back == 0 ? max(1, calendar.component(.day, from: Date())) : count
            return Month(start: start, covered: Double(covered) / Double(elapsed),
                         tint: tally.max { $0.value < $1.value }?.key.tint)
        }
    }
}

/// Which colour is which source, and how many days each recorded.
struct NoopSourceLegend: View {
    let legend: [(style: AuraSourceStyle, days: Int)]
    var compact = false

    var body: some View {
        FlowLayout(spacing: compact ? 10 : 12, lineSpacing: 8) {
            ForEach(legend, id: \.style.id) { entry in
                HStack(spacing: 6) {
                    Circle().fill(entry.style.tint).frame(width: 7, height: 7)
                    Text(entry.style.name)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: compact ? .regular : .semibold))
                        .foregroundStyle(compact ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    if !compact {
                        Text(NoopDataFormat.count(entry.days))
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopQuietInk())
                            .monospacedDigit()
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(entry.style.name), \(entry.days) days")
            }
        }
    }
}

/// Lays its children out in rows, wrapping when a row is full.
struct FlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { y += line + lineSpacing; x = 0; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { y += line + lineSpacing; x = bounds.minX; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

// MARK: - The sheet: coverage, gaps and every import

struct NoopImportsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.noopWindow) private var window
    private let imports = NoopImportsModel.shared
    @State private var path: [String] = []

    /// The side insets the stack's pages give back: none beside the closed iPhone Duo's status column, where a sheet
    /// ends at the column as the pages do (18 Dec 2026).
    private var ignoredSides: Edge.Set { window.column > 0 ? [] : .horizontal }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.xl) {
                    if imports.days.isEmpty {
                        emptyState
                    } else {
                        NoopCoverageCalendar(days: imports.days)
                        NoopSourceLegend(legend: imports.legend)
                        if !imports.gaps.isEmpty { gapsCard }
                    }
                    importsList
                }
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.top, NoopSpace.s)
                .padding(.bottom, NoopSpace.xxl)
            }
            .scrollIndicators(.hidden)
            .noopSheetHeader { NoopSheetHeader(title: "Your history") { dismiss() } }
            // The stack's pages take the window's side insets back from the sheet (`NoopSheetPlacement`): the
            // closed iPhone Duo's status column held the year card and every line left of centre (17 Dec 2026).
            .ignoresSafeArea(.container, edges: ignoredSides)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                Group {
                    if id.hasPrefix("month:") {
                        let parts = id.dropFirst(6).split(separator: "-").compactMap { Int($0) }
                        if parts.count == 2, let start = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)) {
                            NoopCoverageMonthView(start: start, days: imports.days)
                        }
                    } else if let batch = imports.batches.first(where: { $0.id == id }) {
                        NoopImportReportView(batch: batch)
                    }
                }
                .ignoresSafeArea(.container, edges: ignoredSides)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "calendar.badge.plus")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(NoopHTMLColor.blueLight)
            Text("Nothing recorded yet")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            Text("Wear your device tonight, or bring an export in. Every day it covers lights up here in its source's colour.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopHTMLColor.card(sky: !reduceTransparency), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private var gapsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Missing stretches")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .tracking(0.8)
                .foregroundStyle(NoopQuietInk())
            VStack(alignment: .leading, spacing: 10) {
                ForEach(imports.gaps.prefix(3)) { gap in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(NoopHTMLColor.warm.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                            .frame(width: 14, height: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(gap.from.formatted(.dateTime.day().month(.abbreviated).year()) + " – " + gap.to.formatted(.dateTime.day().month(.abbreviated).year()))
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text("\(gap.days) days with nothing recorded")
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopQuietInk())
                                .monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Text("If another app or device recorded these days, bring its export in and they fill in here.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopHTMLColor.card(sky: !reduceTransparency), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    @ViewBuilder
    private var importsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Imports")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .tracking(0.8)
                .foregroundStyle(NoopQuietInk())
            if imports.batches.isEmpty && imports.earlier.isEmpty {
                Text("Files and backups you bring in are listed here, each with what it added and a way to take it back.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(imports.batches.enumerated()), id: \.element.id) { index, batch in
                        NavigationLink(value: batch.id) { NoopImportRow(batch: batch) }
                            .buttonStyle(NoopPlainHitStyle())
                        if index < imports.batches.count - 1 {
                            Divider().overlay(NoopHTMLColor.border).padding(.leading, 66)
                        }
                    }
                }
                .background(NoopHTMLColor.card(sky: !reduceTransparency), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            }
            if !imports.earlier.isEmpty { earlierList }
        }
    }

    /// History brought in before imports were written down: shown, never offered for undo, since nothing
    /// records which of its rows it added.
    private var earlierList: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                ForEach(Array(imports.earlier.enumerated()), id: \.element.style.id) { index, entry in
                    HStack(spacing: 14) {
                        AuraSourceTile(style: entry.style)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.style.name)
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(String(localized: "\(entry.days) days · earlier import"))
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopQuietInk())
                                .monospacedDigit()
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    if index < imports.earlier.count - 1 {
                        Divider().overlay(NoopHTMLColor.border).padding(.leading, 66)
                    }
                }
            }
            .background(NoopHTMLColor.card(sky: !reduceTransparency), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            Text("Brought in before Aura kept a record of each import, so these show here without a way to take them back.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, imports.batches.isEmpty ? 0 : 6)
    }
}

struct NoopImportRow: View {
    let batch: ImportLog.Batch

    var body: some View {
        let style = AuraSourceStyle.of(batch: batch)
        HStack(spacing: 14) {
            AuraSourceTile(style: style)
                .saturation(batch.undoneAt == nil ? 1 : 0)
            VStack(alignment: .leading, spacing: 2) {
                Text(AuraSourceStyle.title(kind: batch.kind, source: batch.source))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(batch.undoneAt == nil ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(NoopQuietInk()))
                Text(NoopImportReportView.subtitle(batch))
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NoopQuietInk())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Coverage calendar: the year as twelve small months, each opening full size
//
// After the iOS Calendar year view: a month is read as a month, a weekday grid with room around it, never as
// a strip of 31 cells. A day takes its main source's colour; a month opens to day numbers and every source.

struct NoopCoverageCalendar: View {
    let days: [String: [AuraSourceStyle]]
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var year = Calendar.current.component(.year, from: Date())

    private var years: [Int] {
        let found = Set(days.keys.compactMap { Int($0.prefix(4)) })
        let now = Calendar.current.component(.year, from: Date())
        return Array(found.union([now])).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(year))
                    .font(NoopHTMLFont.outfit200(30))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .contentTransition(.numericText(value: Double(year)))
                Text(yearLine)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .monospacedDigit()
                Spacer(minLength: 0)
                if years.count > 1 {
                    HStack(spacing: 6) {
                        NoopIconButton(systemImage: "chevron.left", size: .small, label: "Previous year") { step(-1) }
                            .opacity(year > years.first! ? 1 : 0.3)
                            .disabled(year <= years.first!)
                        NoopIconButton(systemImage: "chevron.right", size: .small, label: "Next year") { step(1) }
                            .opacity(year < years.last! ? 1 : 0.3)
                            .disabled(year >= years.last!)
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 18) {
                ForEach(1...12, id: \.self) { month in
                    let start = Calendar.current.date(from: DateComponents(year: year, month: month, day: 1))!
                    NavigationLink(value: "month:\(year)-\(month)") {
                        NoopMiniMonth(start: start, days: days)
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .disabled(start > Date())
                }
            }
            .id(year)
            .transition(.opacity)
        }
        .padding(18)
        .background(NoopHTMLColor.card(sky: !reduceTransparency), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .sensoryFeedback(.selection, trigger: year)
    }

    private func step(_ by: Int) {
        guard let i = years.firstIndex(of: year), years.indices.contains(i + by) else { return }
        withAnimation(NoopMotion.swap) { year = years[i + by] }
    }

    private var yearLine: String {
        let recorded = days.keys.filter { $0.hasPrefix("\(year)-") }.count
        return String(localized: "\(recorded) days recorded")
    }
}

/// One month at year scale: its name, how much of it is covered, and a dot per day in a weekday grid.
struct NoopMiniMonth: View {
    let start: Date
    let days: [String: [AuraSourceStyle]]

    var body: some View {
        let calendar = Calendar.current
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let future = start > Date()
        let covered = (0..<count).filter { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: start)!
            return days[Repository.localDayKey(day)] != nil
        }.count
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(start.formatted(.dateTime.month(.abbreviated)))
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(future ? NoopHTMLColor.muted : NoopHTMLColor.ink)
                Spacer(minLength: 0)
                if covered > 0 {
                    Text("\(covered)")
                        .font(NoopHTMLFont.sans(11))
                        .foregroundStyle(NoopQuietInk())
                        .monospacedDigit()
                }
            }
            Canvas { context, size in
                let gap: CGFloat = 2.5
                let cell = (size.width - gap * 6) / 7
                for offset in 0..<count {
                    let slot = lead + offset
                    let rect = CGRect(x: CGFloat(slot % 7) * (cell + gap), y: CGFloat(slot / 7) * (cell + gap),
                                      width: cell, height: cell)
                    let date = calendar.date(byAdding: .day, value: offset, to: start)!
                    let dot = Path(ellipseIn: rect.insetBy(dx: cell * 0.06, dy: cell * 0.06))
                    if let main = days[Repository.localDayKey(date)]?.first {
                        context.fill(dot, with: .color(main.tint))
                    } else {
                        context.fill(dot, with: .color(Color.white.opacity(date > Date() ? 0.025 : 0.07)))
                    }
                }
            }
            .aspectRatio(7.0 / 6.0, contentMode: .fit)
        }
        .padding(10)
        .background(NoopThemeFill(part: .raised), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(start.formatted(.dateTime.month(.wide).year())), \(covered) of \(count) days recorded"))
        .accessibilityHint(future ? "" : String(localized: "Opens the month"))
    }
}

/// One month full size: day numbers in their source's colour, and every source of the day you tap.
struct NoopCoverageMonthView: View {
    let start: Date
    let days: [String: [AuraSourceStyle]]
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Date?

    var body: some View {
        let calendar = Calendar.current
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let symbols = (0..<7).map { NoopWeekdayText.initial((calendar.firstWeekday - 1 + $0) % 7 + 1, calendar: calendar, standalone: true) }
        let monthSources = Self.sources(start: start, count: count, days: days)
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.xl) {
                Button { dismiss() } label: {
                    Label("Your history", systemImage: "chevron.left")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .buttonStyle(NoopPlainHitStyle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(start.formatted(.dateTime.month(.wide).year()))
                        .font(NoopHTMLFont.sheetTitle)
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(String(localized: "\(monthSources.covered) of \(count) days recorded"))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                        .monospacedDigit()
                }
                VStack(spacing: 10) {
                    HStack(spacing: 0) {
                        ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in
                            Text(symbol)
                                .font(NoopHTMLFont.sans(11, weight: .semibold))
                                .foregroundStyle(NoopQuietInk())
                                .frame(maxWidth: .infinity)
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                        ForEach(0..<(lead + count), id: \.self) { slot in
                            if slot < lead {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                            } else {
                                dayCell(calendar.date(byAdding: .day, value: slot - lead, to: start)!)
                            }
                        }
                    }
                }
                .padding(16)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                dayDetail
                if !monthSources.legend.isEmpty {
                    NoopSourceLegend(legend: monthSources.legend)
                }
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.top, NoopSpace.xl)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(NoopHTMLColor.canvas)
        .toolbar(.hidden, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: picked)
    }

    private func dayCell(_ date: Date) -> some View {
        let styles = days[Repository.localDayKey(date)] ?? []
        let main = styles.first
        let future = date > Date()
        let isPicked = picked.map { Calendar.current.isDate($0, inSameDayAs: date) } ?? false
        return Button {
            withAnimation(NoopMotion.swap) { picked = isPicked ? nil : date }
        } label: {
            // The square comes first and the number sits on it, so every day is the same size.
            RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                .fill(main?.tint ?? Color.white.opacity(future ? 0.02 : 0.05))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Text("\(Calendar.current.component(.day, from: date))")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: main == nil ? .regular : .semibold))
                        .monospacedDigit()
                        .foregroundStyle(main != nil ? NoopHTMLColor.canvas : (future ? NoopHTMLColor.muted.opacity(0.5) : NoopHTMLColor.faint))
                }
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                    .strokeBorder(NoopHTMLColor.ink, lineWidth: isPicked ? 2 : 0))
                .scaleEffect(isPicked ? 1.06 : 1)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(future)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(styles.isEmpty ? String(localized: "Nothing recorded") : styles.map(\.name).joined(separator: ", "))
    }

    @ViewBuilder
    private var dayDetail: some View {
        if let picked {
            let styles = days[Repository.localDayKey(picked)] ?? []
            VStack(alignment: .leading, spacing: 10) {
                Text(picked.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                if styles.isEmpty {
                    Text("Nothing recorded this day.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                } else {
                    ForEach(styles) { style in
                        HStack(spacing: 12) {
                            AuraSourceTile(style: style, size: 30)
                            Text(style.name)
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
        } else {
            Text("Tap a day to see every source that recorded it.")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopQuietInk())
        }
    }

    static func sources(start: Date, count: Int, days: [String: [AuraSourceStyle]])
        -> (covered: Int, legend: [(style: AuraSourceStyle, days: Int)]) {
        let calendar = Calendar.current
        var covered = 0
        var tally: [AuraSourceStyle: Int] = [:]
        for offset in 0..<count {
            let day = calendar.date(byAdding: .day, value: offset, to: start)!
            guard let styles = days[Repository.localDayKey(day)] else { continue }
            covered += 1
            for style in styles { tally[style, default: 0] += 1 }
        }
        return (covered, tally.map { (style: $0.key, days: $0.value) }.sorted { $0.style.rank < $1.style.rank })
    }
}

// MARK: - One import's report

struct NoopImportReportView: View {
    let batch: ImportLog.Batch
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var undoing = false
    @State private var removed: Int?
    /// Said under the button: the imports sheet draws no toast.
    @State private var undoFailed = false

    private var style: AuraSourceStyle { AuraSourceStyle.of(batch: batch) }
    private var undone: Bool { batch.undoneAt != nil || removed != nil }
    /// A rebuild's import holds the whole record; taking it back would empty it.
    private var canUndo: Bool { !undone && batch.source != "Your record before the rebuild" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.xl) {
                Button { dismiss() } label: {
                    Label("Your history", systemImage: "chevron.left")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .buttonStyle(NoopPlainHitStyle())
                hero
                stats
                if let learned = baselineLine { learnedCard(learned) }
                if !undone, batch.alreadyHere > 0 || !batch.skipped.isEmpty { notesCard }
                undoArea
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.top, NoopSpace.xl)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .background(NoopHTMLColor.canvas)
        .toolbar(.hidden, for: .navigationBar)
        .sensoryFeedback(.success, trigger: removed)
        .confirmationDialog("Take back this import?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Take it back", role: .destructive) { Task { await undo() } }
            Button("Keep it", role: .cancel) { }
        } message: {
            Text("Everything this import added is removed. What Aura recorded itself, and what was already here, stays.")
        }
    }

    private var hero: some View {
        HStack(spacing: 16) {
            AuraSourceTile(style: style, size: 56)
                .saturation(undone ? 0 : 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(AuraSourceStyle.title(kind: batch.kind, source: batch.source))
                    .font(NoopHTMLFont.sheetTitle)
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(2)
                Text(Self.subtitle(batch))
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .monospacedDigit()
                if let name = batch.fileName {
                    Text(name)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var stats: some View {
        let c = batch.counts
        // Each stat in its own meaning, lit only when the import brought some: a zero stays quiet, and a
        // taken-back import is grey throughout, since none of it is in the record any more.
        let tiles: [(String, Int, String, Color)] = [
            (String(localized: "Nights"), c.nights, "moon.fill", NoopHTMLColor.night),
            (String(localized: "Days"), c.days, "sun.max.fill", NoopHTMLColor.warm),
            (String(localized: "Workouts"), c.workouts, "figure.run", NoopHTMLColor.green),
            (String(localized: "Heart readings"), c.heartRate, "heart.fill", NoopHTMLColor.red),
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(tiles, id: \.0) { title, value, symbol, tint in
                let lit = value > 0 && !undone
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(lit ? AnyShapeStyle(tint) : AnyShapeStyle(NoopQuietInk(.muted)))
                        .frame(width: 30, height: 30)
                        .background(lit ? tint.opacity(0.16) : Color.white.opacity(0.04), in: Circle())
                    Text(NoopImportReportView.short(value))
                        .font(NoopHTMLFont.outfit200(34))
                        .foregroundStyle(lit ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(NoopQuietInk(.muted)))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(value)))
                    Text(title)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(lit ? AnyShapeStyle(NoopHTMLColor.copy) : AnyShapeStyle(NoopQuietInk(.muted)))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                        .fill(NoopThemeFill())
                        .overlay(alignment: .topLeading) {
                            // A soft glow of the stat's colour behind its icon, only when it has something.
                            if lit {
                                RadialGradient(colors: [tint.opacity(0.18), .clear], center: .topLeading,
                                               startRadius: 0, endRadius: 140)
                                    .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                            }
                        }
                }
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                    .strokeBorder(lit ? tint.opacity(0.16) : .clear, lineWidth: 0.5))
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// What the import taught Aura, in one honest sentence; nil when there is too little to say it.
    private var baselineLine: String? {
        guard !undone, batch.counts.nights >= 14 || batch.counts.days >= 14,
              let from = batch.earliest, let to = batch.latest else { return nil }
        let months = max(1, Calendar.current.dateComponents([.month], from: from, to: to).month ?? 0)
        let span: String
        switch months {
        case 1: span = String(localized: "a month")
        case 2..<24: span = String(localized: "\(months) months")
        default: span = String(localized: "\(months / 12) years")
        }
        if batch.kind == .file {
            // Only a wearable brand's export is scored on arrival (`WearableImporter.scoreStoredHistory`);
            // a WHOOP or Apple Health file is stored as it came, so it makes no such claim.
            guard batch.deviceIds.contains(where: { Repository.wearableImportSources.contains($0) }) else { return nil }
            return String(localized: "Aura scored \(span) of this history against your own earlier days, so it reads on your scale, not someone else's.")
        }
        guard batch.counts.nights >= 14 else { return nil }
        return String(localized: "Your normal now draws on \(span) of your own nights, so Recovery and Sleep compare against you from day one.")
    }

    private func learnedCard(_ line: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(style.tint)
                .frame(width: 30, height: 30)
                .background(style.tint.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("Baselines learned")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(line)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            NoopThemeFade([style.tint.opacity(0.12)], from: .topLeading, to: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(style.tint.opacity(0.18), lineWidth: 0.5))
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if batch.alreadyHere > 0 {
                if batch.kind == .file {
                    note("arrow.triangle.2.circlepath", tint: NoopHTMLColor.blueLight,
                         title: String(localized: "\(NoopImportReportView.short(batch.alreadyHere)) refreshed"),
                         detail: String(localized: "Aura already had these dates from this source, so this file's values replaced them."))
                } else {
                    note("checkmark.seal.fill", tint: NoopHTMLColor.green,
                         title: String(localized: "\(NoopImportReportView.short(batch.alreadyHere)) already here"),
                         detail: String(localized: "Aura already had these, so it kept its own and changed nothing."))
                }
            }
            if !batch.skipped.isEmpty {
                note("tray.fill", tint: NoopHTMLColor.warm,
                     title: String(localized: "Not brought in yet"),
                     detail: batch.skipped.joined(separator: ", ") + ". " + String(localized: "Aura has no place for these yet; they stay in your file."))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func note(_ symbol: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var undoArea: some View {
        if undone {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(NoopQuietInk())
                Text(removed.map { String(localized: "Taken back. \(NoopImportReportView.short($0)) entries removed.") }
                     ?? String(localized: "Taken back"))
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
            }
            .transition(.opacity)
        } else if canUndo {
            NoopActionButton(title: undoing ? "Taking back…" : "Take back this import",
                             systemImage: "arrow.uturn.backward", variant: .secondary, enabled: !undoing) {
                confirming = true
            }
            if undoFailed {
                Text("The import could not be taken back. Try again.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopPageInk(NoopHTMLColor.red))
            }
        }
    }

    private func undo() async {
        undoing = true
        let count = await NoopImportsModel.shared.undo(batch, model: model)
        withAnimation(NoopMotion.enter) {
            undoing = false
            removed = count
            undoFailed = count == nil
        }
    }

    static func subtitle(_ batch: ImportLog.Batch) -> String {
        let style = Date.FormatStyle().month(.abbreviated).year()
        var parts: [String] = []
        if let from = batch.earliest, let to = batch.latest {
            let a = from.formatted(style), b = to.formatted(style)
            parts.append(a == b ? a : "\(a) – \(b)")
        }
        if batch.undoneAt != nil {
            parts.append(String(localized: "taken back"))
        } else {
            parts.append(String(localized: "added \(batch.createdAt.formatted(.dateTime.day().month(.abbreviated)))"))
        }
        return parts.joined(separator: " · ")
    }

    /// 1,284 · 12.4k · 2.7M: a count at a glance.
    static func short(_ value: Int) -> String {
        value >= 100_000 ? value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) : value.formatted()
    }
}
#endif
