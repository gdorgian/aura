#if os(iOS)
import Charts
import StrandAnalytics
import SwiftUI
import WhoopStore

/// One past day of daytime stress, kept so trends never score a day twice.
struct NoopStressDaySummary: Codable, Equatable {
    /// Mean level of the scored hours; nil when the day had too little heart rate to score.
    var average: Double?
    var low = 0, medium = 0, high = 0
    /// Means of the hours outside and inside the night. Missing in summaries kept before 19 Nov.
    var awake: Double?
    var asleep: Double?
    var split: Bool? = nil
}

/// The three stress trends: the whole day, the waking hours,
/// and the night.
enum NoopStressMeasure: String, Identifiable, CaseIterable {
    case day, awake, asleep
    var id: String { rawValue }

    var title: String {
        switch self {
        case .day: "Stress"
        case .awake: "Awake stress"
        case .asleep: "Sleep stress"
        }
    }

    var chip: String {
        switch self {
        case .day: "Stress"
        case .awake: "Awake"
        case .asleep: "Asleep"
        }
    }

    var about: String {
        switch self {
        case .day: "Each scored hour's heart rate against your own calm daytime level, on a 0 to 3 scale. Under 1 is low, 2 and over is high."
        case .awake: "The same score for your waking hours only. Time you were moving is left out, because exertion is not stress."
        case .asleep: "The same score for the hours of the night. Low here means the night let your body settle."
        }
    }

    var symbol: String {
        switch self {
        case .day: "gauge.with.dots.needle.50percent"
        case .awake: "sun.max.fill"
        case .asleep: "moon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .day: NoopStressPalette.medium
        case .awake: NoopHTMLColor.warm
        case .asleep: NoopHTMLColor.nightLight
        }
    }

    func value(_ s: NoopStressDaySummary) -> Double? {
        switch self {
        case .day: s.average
        case .awake: s.awake
        case .asleep: s.asleep
        }
    }

    func value(_ d: NoopStressDay) -> Double? {
        switch self {
        case .day: d.average
        case .awake: d.average(asleep: false)
        case .asleep: d.average(asleep: true)
        }
    }
}

/// Past days' stress summaries, kept on disk. A past day cannot change once it is a few days old, so
/// each is scored from raw heart rate once; a day with no reading is asked again until then, as a
/// strap can offload late.
@MainActor
@Observable
final class NoopStressTrendStore {
    static let shared = NoopStressTrendStore()

    private(set) var days: [String: NoopStressDaySummary] = [:]
    /// Days scored in this fill, and the fill's size, while one runs.
    private(set) var progress: (done: Int, of: Int)?

    private let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NoopStressDays.json")
    @ObservationIgnored private var filling = false
    /// Recent days a fill found empty, with the raw-change check and the refresh they were asked under. Such a
    /// day is asked again once a row of it changed or the data refreshed, not at every open of the sheet: there
    /// each ask set the progress, published nothing and cleared it, three redraws of the cards (11 Dec 2026).
    @ObservationIgnored private var askedEmpty: [String: (seq: Int, refresh: Int)] = [:]
    /// Saves in order, away from the main thread.
    private let writes = DispatchQueue(label: "aura.stressdays.write", qos: .utility)
    #if DEBUG
    private let demo = ProcessInfo.processInfo.arguments.contains("--noop-stress-demo")
    #else
    private let demo = false
    #endif

    private init() {
        guard !demo, let data = try? Data(contentsOf: url) else { return }
        days = (try? JSONDecoder().decode([String: NoopStressDaySummary].self, from: data)) ?? [:]
    }

    static func key(back: Int) -> String {
        Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -back, to: Date()) ?? Date())
    }

    /// The day's first and last second, as `NoopStressDays` checks its raw rows.
    private static func span(back: Int) -> (from: Int, to: Int)? {
        let calendar = Calendar.current
        guard let start = calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: Date())).map(calendar.startOfDay),
              let end = calendar.date(byAdding: .day, value: 1, to: start).map(calendar.startOfDay) else { return nil }
        return (Int(start.timeIntervalSince1970), Int(end.timeIntervalSince1970) - 1)
    }

    func record(back: Int, day: NoopStressDay?) {
        guard back > 0, let (key, summary) = Self.summary(back: back, day: day) else { return }
        // An equal write still tells every card that reads `days` to draw again.
        if days[key] != summary { days[key] = summary }
    }

    /// What is kept for one day, or nil when a recent empty day should be asked again.
    private static func summary(back: Int, day: NoopStressDay?) -> (String, NoopStressDaySummary)? {
        var summary = NoopStressDaySummary(average: day?.average, awake: day?.average(asleep: false),
                                           asleep: day?.average(asleep: true), split: true)
        if let bands = day?.bands, day?.average != nil {
            summary.low = bands.low
            summary.medium = bands.medium
            summary.high = bands.high
        }
        // An empty recent day may still fill in from a late offload; ask it again next time.
        if summary.average == nil && back <= 3 { return nil }
        return (key(back: back), summary)
    }

    /// Scores the missing days of the last `count`, newest first, saving as it goes. Stops when the view goes.
    func fill(count: Int, repo: Repository) async {
        guard !filling else { return }
        // A day kept before the awake/asleep split is scored again once.
        let missing = (1...count).filter { back in
            let key = Self.key(back: back)
            if let asked = askedEmpty[key], asked.refresh == repo.refreshSeq, let span = Self.span(back: back),
               !repo.rawChanged(from: span.from, to: span.to, since: asked.seq) { return false }
            return days[key].map { $0.average != nil && $0.split != true } ?? true
        }
        guard !missing.isEmpty else { return }
        if NoopAutoScroll.logsBodies { print("NoopStressTrendStore: fill asks \(missing.count) days") }
        filling = true
        progress = (0, missing.count)
        var changed = false
        defer { filling = false; progress = nil; if changed { save() } }
        // Taken before any day is read: a row landing during the fill is then seen as a later change.
        let stamp = await repo.rawChangeSeq().map { (seq: $0, refresh: repo.refreshSeq) }
        // Published in fives: each publish redraws every chart on the sheet.
        var scored: [String: NoopStressDaySummary] = [:]
        func publish(_ done: Int) {
            if NoopAutoScroll.logsBodies { print("NoopStressTrendStore: publish \(scored.count) days") }
            if !scored.isEmpty {
                days.merge(scored) { $1 }
                scored = [:]
                changed = true
            }
            progress = (done, missing.count)
        }
        for (i, back) in missing.enumerated() {
            if Task.isCancelled { publish(i); return }
            if let (key, summary) = Self.summary(back: back, day: await NoopStressHistory.score(back: back, repo: repo)) {
                scored[key] = summary
            } else if let stamp {
                askedEmpty[Self.key(back: back)] = stamp
            }
            if i % 5 == 4 { publish(i + 1) }
            if i % 10 == 9 { save() }
        }
        publish(missing.count)
    }

    /// Today so far, handed in by the stress sheet; never kept, as the day is still running.
    @ObservationIgnored var today: NoopStressDaySummary?

    /// Every kept day of one measure, today included, oldest first, for the metric sheet.
    func points(_ m: NoopStressMeasure) -> [NoopMetricPoint] {
        var all = days
        if let today { all[Repository.localDayKey(Date())] = today }
        return all.compactMap { key, s in
            guard let v = m.value(s), let date = NoopMetricSheet.dayDate(key) else { return nil }
            return NoopMetricPoint(date: date, value: v)
        }.sorted { $0.date < $1.date }
    }

    private func save() {
        guard !demo else { return }
        let days = days, url = url
        writes.async {
            guard let data = try? JSONEncoder().encode(days) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Day points and a normal range for the cards' small lines.
enum NoopStressTrendView {
    struct Point: Identifiable {
        let date: Date
        let level: Double
        let high: Int
        var id: Date { date }
    }

    /// The last `range` days of one measure, today included, oldest first.
    @MainActor
    static func daily(_ measure: NoopStressMeasure, range: Int, today: NoopStressDay,
                      store: NoopStressTrendStore) -> [Point] {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: Date())
        var daily: [Point] = (1..<range).reversed().compactMap { back in
            guard let s = store.days[NoopStressTrendStore.key(back: back)], let v = measure.value(s),
                  let date = calendar.date(byAdding: .day, value: -back, to: todayStart) else { return nil }
            return Point(date: date, level: v, high: s.high)
        }
        if let v = measure.value(today) { daily.append(Point(date: todayStart, level: v, high: today.bands.high)) }
        return daily
    }

    /// Mean and one spread either side, once there are a week of points to read it from.
    static func normal(_ pts: [Point]) -> ClosedRange<Double>? {
        guard pts.count >= 7 else { return nil }
        let levels = pts.map(\.level)
        let mean = levels.reduce(0, +) / Double(levels.count)
        let sd = (levels.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(levels.count)).squareRoot()
        return max(0, mean - sd)...min(3, mean + max(sd, 0.1))
    }
}

extension NoopMetric {
    /// The three stress measures in the app's shared metric sheet, as chips beside each other.
    static var stress: [NoopMetric] { NoopStressMeasure.allCases.map(stress) }

    static func stress(_ m: NoopStressMeasure) -> NoopMetric {
        NoopMetric(id: "stress." + m.rawValue, title: m.title, short: m.chip, unit: "", decimals: 1,
                   higherIsBetter: false,
                   zones: [.init(label: "Low", range: 0..<1, color: NoopStressPalette.low),
                           .init(label: "Medium", range: 1..<DaytimeStress.highBandFloor, color: NoopStressPalette.medium),
                           .init(label: "High", range: DaytimeStress.highBandFloor..<3.01, color: NoopStressPalette.high)],
                   scale: 0...3, about: m.about, value: { _ in nil },
                   points: { NoopStressTrendStore.shared.points(m) },
                   fill: { repo in await NoopStressTrendStore.shared.fill(count: 365, repo: repo) })
    }
}

/// Trend cards at the foot of the stress sheet: each measure's last 30 days on your normal
/// band, opening that measure's own trend sheet.
struct NoopStressTrendCards: View {
    let today: NoopStressDay
    private let store = NoopStressTrendStore.shared
    @Environment(Repository.self) private var repo
    @State private var open: NoopMetricSheetRequest?
    @AppStorage(NoopTrendStyle.key) private var trendStyle = ""
    @Environment(\.noopKit) private var kit

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if kit?.spaced == true { NoopKitHeading("Trends").padding(.top, NoopSpace.l) } else {
                Text("Trends").noopCardFont(.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                }
                Spacer()
                if let p = store.progress {
                    Text("Reading earlier days \(p.done) of \(p.of)")
                        .noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint).monospacedDigit()
                }
            }
            if let kit, kit.opens {
                NoopKitMeasures(recipe: kit, ids: NoopStressMeasure.allCases.map(\.rawValue), reading: { NoopStressMeasure(rawValue: $0).map { reading($0, kit) } }) {
                    open = NoopMetricSheetRequest(metricID: "stress." + $0, group: "stress")
                }
            } else {
                ForEach(NoopStressMeasure.allCases) { card($0) }
            }
        }
        .task {
            store.today = NoopStressDaySummary(average: today.average, awake: today.average(asleep: false),
                                               asleep: today.average(asleep: true), split: true)
            await store.fill(count: 30, repo: repo)
        }
        .sheet(item: $open) { request in
            NoopMetricSheet(metrics: request.metrics, selectedID: request.selectedID)
                .environment(repo)
                .noopPageAccent(NoopAccent(fill: NoopStressPalette.medium))
                .noopSheet()
        }
    }

    private func reading(_ m: NoopStressMeasure, _ kit: NoopThemeRecipe) -> NoopKitReading {
        let pts = NoopStressTrendView.daily(m, range: 30, today: today, store: store), latest = pts.last?.level
        let (words, color) = standing(pts.last, band: NoopStressTrendView.normal(pts), count: pts.count)
        return NoopKitReading(metric: .stress(m), title: m.title.noopLocalized, value: latest.map(spoken) ?? "\u{2014}", standing: words,
                              judged: latest == nil || color == NoopHTMLColor.faint ? nil : color == NoopHTMLColor.copy ? NoopHTMLColor.green : NoopHTMLColor.warm,
                              latest: latest, recent: pts.suffix(14).map { NoopMetricPoint(date: $0.date, value: $0.level) },
                              color: { $0.map { kit.said(NoopStressPalette.color($0)) } ?? .white }, limit: 3)
    }

    private func card(_ m: NoopStressMeasure) -> some View {
        let pts = NoopStressTrendView.daily(m, range: 30, today: today, store: store)
        let band = NoopStressTrendView.normal(pts)
        let latest = pts.last
        return Button { NoopHaptics.play(.tick); open = NoopMetricSheetRequest(metricID: "stress." + m.rawValue, group: "stress") } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: m.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(m.tint)
                        .frame(width: 26, height: 26).background(m.tint.opacity(0.16), in: Circle())
                    Text(m.title.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Spacer()
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let latest {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(NoopStressPalette.shown(latest.level).formatted(.number.precision(.fractionLength(1))))
                                    .noopCardFont(.outfit(NoopType.title2, weight: .light)).monospacedDigit()
                                    .foregroundStyle(NoopHTMLColor.ink)
                                Text(NoopStressPalette.name(latest.level).noopLocalized)
                                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                                    .foregroundStyle(NoopStressPalette.word(latest.level))
                            }
                        } else {
                            Text("No readings yet").noopCardFont(.title(NoopType.title3, weight: .light)).foregroundStyle(NoopHTMLColor.copy)
                        }
                        status(latest, band: band, count: pts.count)
                    }
                    Spacer(minLength: 0)
                    if pts.count >= 2 { spark(pts, band: band, tint: m.tint).frame(width: 150, height: 56).accessibilityHidden(true) }
                }
            }
            .padding(16)
            .noopCardGround(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(NoopThemeFade([m.tint.opacity(0.12)], from: .topLeading, to: .bottomTrailing)))
            .noopCardRim(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(m.tint.opacity(0.22), lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        // The card reads its level and where it sits against the normal; the month itself is the audio graph.
        .noopAudioGraph {
            NoopChartVoice(title: m.title.noopLocalized, dated: pts.map { ($0.date, $0.level) },
                           usual: band.map { NoopChartVoice.usualRange(spoken($0.lowerBound), spoken($0.upperBound)) }, value: spoken)
        }
    }

    private func spoken(_ level: Double) -> String { NoopStressPalette.shown(level).formatted(.number.precision(.fractionLength(1))) }

    private func standing(_ latest: NoopStressTrendView.Point?, band: ClosedRange<Double>?, count: Int) -> (String, Color) {
        guard let latest, let band else {
            return (count == 0 ? String(localized: "Fills in as days are scored")
                    : 7 - count == 1 ? String(localized: "1 more day to a normal range")
                    : String(localized: "\(max(0, 7 - count)) more days to a normal range"), NoopHTMLColor.faint)
        }
        if latest.level > band.upperBound { return (String(localized: "Above your normal"), NoopStressPalette.high) }
        if latest.level < band.lowerBound { return (String(localized: "Below your normal"), NoopStressPalette.low) }
        return (String(localized: "Within your normal"), NoopHTMLColor.copy)
    }

    private func status(_ latest: NoopStressTrendView.Point?, band: ClosedRange<Double>?, count: Int) -> some View {
        let (text, color) = standing(latest, band: band, count: count)
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopNeonInk(color))
        }
    }

    private func spark(_ pts: [NoopStressTrendView.Point], band: ClosedRange<Double>?, tint: Color) -> some View {
        let levels = pts.map(\.level) + [band?.lowerBound, band?.upperBound].compactMap { $0 }
        let lo = levels.min() ?? 0, hi = levels.max() ?? 3
        let pad = max(0.15, (hi - lo) * 0.2)
        let _ = NoopAutoScroll.logsBodies ? print("NoopStressTrendCards: spark built") : ()
        // One gradient for the line, the same for each of its points.
        let gradient = NoopStressSheet.levelGradient(pts.map(\.level))
        let domain = max(0, lo - pad)...min(3, hi + pad)
        return Chart {
            if let band {
                RectangleMark(yStart: .value("Low", band.lowerBound), yEnd: .value("High", band.upperBound))
                    .foregroundStyle(tint.opacity(0.18))
            }
            if trendStyle == NoopTrendStyle.bars {
                NoopTrendBars(points: pts.map { (date: $0.date, value: $0.level) }, domain: domain, color: NoopStressPalette.scale)
            } else {
                ForEach(pts) { p in
                    LineMark(x: .value("Day", p.date), y: .value("Stress", p.level))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(gradient)
                }
            }
        }
        // Fitted to its own month, as a glance at the shape, not a reading off an axis.
        .chartYScale(domain: domain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .allowsHitTesting(false)
    }
}

#endif
