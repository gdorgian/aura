#if os(iOS)
import StrandAnalytics
import SwiftUI

// "You, a year ago": the slow drift a daily baseline cannot show, because that baseline moves with the
// person. One conclusion on top, then one line per measure with a marker that travels from where you were.
// The logic and its device rule live in `PastSelfComparison`.

/// The history the comparison reads, one device label per day.
@MainActor
@Observable
final class NoopThenNowStore {
    private(set) var results: [Int: PastSelfComparison.Result] = [:]
    private(set) var loaded = false

    static let periods = [12, 6, 3]

    private static let measures: [(key: String, metric: PastSelfComparison.Metric)] = [
        ("rhr", .init(id: "rhr", higherIsBetter: false, steadyWithin: 1, fullScale: 10)),
        ("hrv", .init(id: "hrv", higherIsBetter: true, steadyWithin: 2, fullScale: 15)),
        ("sleep_total_min", .init(id: "asleep", higherIsBetter: true, steadyWithin: 9, fullScale: 90, leastReading: 180)),
        ("steps", .init(id: "steps", higherIsBetter: true, steadyWithin: 500, fullScale: 4000)),
        ("strain", .init(id: "strain", higherIsBetter: nil, steadyWithin: 2, fullScale: 15)),
        ("weight", .init(id: "weight", higherIsBetter: nil, steadyWithin: 0.5, fullScale: 5, minDays: 1)),
    ]

    private nonisolated static func oneReadingPerDevicePerDay(_ samples: [PastSelfComparison.Sample]) -> [PastSelfComparison.Sample] {
        var seen = Set<String>()
        return samples.filter { seen.insert($0.day + "|" + $0.device).inserted }
    }

    func load(repo: Repository) async {
        var series: [(metric: PastSelfComparison.Metric, samples: [PastSelfComparison.Sample])] = []
        for measure in Self.measures {
            let resolved = await repo.resolvedSeries(key: measure.key, source: Repository.whoopSource, fullHistory: true)
            var samples = resolved.points.map {
                PastSelfComparison.Sample(day: $0.day, value: $0.value, device: NoopTrendDailyHistory.deviceGroup($0.source))
            }
            // Every device's own readings, not only each day's winner, so one that saw both periods can be found.
            for source in [Repository.appleHealthSource] + Repository.historyFillSources {
                let key = source == Repository.appleHealthSource ? Repository.appleCompatibleKey(forWhoopKey: measure.key) ?? measure.key : measure.key
                let rows = await repo.series(key: key, source: source, days: 0, fullHistory: true)
                samples += rows.map { .init(day: $0.day, value: $0.value, device: NoopTrendDailyHistory.deviceGroup(source)) }
            }
            series.append((measure.metric, samples))
        }
        let anchor = Repository.localDayKey(Date())
        let computed = await Task.detached(priority: .utility) { () -> [Int: PastSelfComparison.Result] in
            var out: [Int: PastSelfComparison.Result] = [:]
            let series = series.map { entry in
                (metric: entry.metric, samples: Self.oneReadingPerDevicePerDay(entry.samples))
            }
            for months in Self.periods {
                out[months] = PastSelfComparison.compare(series, anchorDay: anchor, monthsBack: months)
            }
            return out
        }.value
        if computed != results { results = computed }
        if !loaded { loaded = true }
    }
}

struct NoopThenNowCard: View {
    @Environment(Repository.self) private var repo
    @State private var store = NoopThenNowStore()
    @State private var months = NoopThenNowStore.periods[0]
    /// False until the card has been seen once, so the markers leave from "then" exactly one time.
    @State private var settled = false
    /// The period the card moved to by itself when its data loaded: no tick for that (Trends
    /// buzzed on open), only for a period the wearer picks.
    @State private var autoPicked: Int?
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit

    private var available: [Int] {
        NoopThenNowStore.periods.filter { !(store.results[$0]?.rows.isEmpty ?? true) }
    }

    private var result: PastSelfComparison.Result? { store.results[months] }

    var body: some View {
        Group {
            if store.loaded {
                if let result, !result.rows.isEmpty {
                    filled(result)
                } else {
                    empty
                }
            } else {
                placeholder
            }
        }
        .noopFrontTask(id: repo.refreshSeq) {
            await store.load(repo: repo)
            if let first = available.first, !available.contains(months) { autoPicked = first; months = first }
        }
        .sensoryFeedback(.selection, trigger: months) { _, new in new != autoPicked }
        // Once the wearer picks for themselves, every pick ticks again.
        .onChange(of: months) { _, new in if new != autoPicked { autoPicked = nil } }
    }

    // MARK: Filled

    private func filled(_ result: PastSelfComparison.Result) -> some View {
        let copy = Self.headline(result, months: months)
        return VStack(alignment: .leading, spacing: 0) {
            if kit?.spaced == true {
                NoopKitWords(text: Self.kicker(months)).contentTransition(.opacity)
            } else {
            Text(Self.kicker(months).noopCaps)
                .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                .noopCapsTracking(1.4)
                .foregroundStyle(neon == nil ? copy.tint : NoopHTMLColor.inkSoft)
                .contentTransition(.opacity)
            }
            Text(copy.title.noopLocalized)
                .noopCardFont(.title(NoopType.title2, weight: .light))
                .tracking(-0.8)
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .padding(.top, NoopSpace.xs)
            Text(copy.detail.noopLocalized)
                .noopCardFont(.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .padding(.top, NoopSpace.xs)

            if available.count > 1 {
                NoopTabs(options: available.map { (Self.tabLabel($0), $0) }, selection: $months)
                    .noopNeonTabs(neon)
                    .padding(.top, NoopSpace.m)
            }

            VStack(spacing: NoopSpace.l) {
                ForEach(Array(result.rows.enumerated()), id: \.element.id) { index, row in
                    NoopThenNowRow(row: row, settled: settled, order: index)
                }
            }
            .padding(.top, NoopSpace.l)

            Text(Self.footnote.noopLocalized)
                .noopCardFont(.sans(NoopType.eyebrow))
                .foregroundStyle(.noopCardFaint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, NoopSpace.l)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoopSpace.l)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous), inset: NoopSpace.l)
        .animation(NoopMotion.reveal, value: months)
        .onAppear { settled = true }
    }

    // MARK: Empty and loading

    private var empty: some View {
        emptyWords.noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private var emptyWords: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text("YOU, A YEAR AGO")
                .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                .noopCapsTracking(1.4)
                .foregroundStyle(.noopCardFaint)
            Text("Your past self is on the way.")
                .noopCardFont(.title(NoopType.title3, weight: .light))
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Once Aura has a week of readings from three months back, you can see how you've changed. Bringing in an old export gets you there today.")
                .noopCardFont(.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoopSpace.l)
    }

    /// Holds the height of the short state, so nothing under it jumps when the numbers arrive.
    private var placeholder: some View {
        emptyWords.hidden().accessibilityHidden(true)
    }

    // MARK: Words

    private static let footnote = "Four weeks ending today against the same four weeks then. A change is only called when one device measured both."

    private static func kicker(_ months: Int) -> String {
        months == 12 ? String(localized: "You, a year ago") : String(localized: "You, \(months) months ago")
    }

    private static func tabLabel(_ months: Int) -> String {
        months == 12 ? String(localized: "A year") : String(localized: "\(months) months")
    }

    private static func headline(_ result: PastSelfComparison.Result, months: Int) -> (title: String, detail: String, tint: Color) {
        let moved = result.rows.filter { $0.call == .better || $0.call == .worse }
            .sorted { abs($0.travel) > abs($1.travel) }
        let story = moved.prefix(2).map(phrase)
        let detail = story.isEmpty ? "" : sentence(story.formatted(.list(type: .and).locale(AppLanguage.activeLocale))) + "."
        // One measure can't carry a claim about the whole person.
        if moved.count == 1, let only = moved.first {
            return ("One real change.", detail, only.call == .better ? NoopHTMLColor.green : NoopHTMLColor.warm)
        }
        switch result.headline {
        case .better:
            return ("You're ahead.", detail, NoopHTMLColor.green)
        case .worse:
            return ("You've slipped a little.", detail, NoopHTMLColor.warm)
        case .mixed:
            return ("Some up, some down.", detail, NoopHTMLColor.blueLight)
        case .same:
            return ("Much the same.", "Nothing moved past its usual swing.", NoopHTMLColor.blueLight)
        case .roughGuide, .nothingYet:
            return ("New device since then.", "Different devices read these differently, so the numbers are a rough guide and Aura won't call a change.", NoopHTMLColor.faint)
        }
    }

    private static func sentence(_ text: String) -> String { text.noopCapitalizedFirst }

    private static func phrase(_ row: PastSelfComparison.Row) -> String {
        let up = row.change > 0, size = abs(row.change)
        switch row.metric.id {
        case "rhr":
            let beats = Int(size.rounded())
            return up ? String(localized: "resting pulse up \(beats) beats") : String(localized: "resting pulse down \(beats) beats")
        case "hrv": return up ? String(localized: "HRV up \(Int(size.rounded())) ms") : String(localized: "HRV down \(Int(size.rounded())) ms")
        case "asleep": return up ? String(localized: "\(NoopThenNowRow.duration(size)) more sleep a night") : String(localized: "\(NoopThenNowRow.duration(size)) less sleep a night")
        case "steps": return up ? String(localized: "\((Int((size / 100).rounded()) * 100).formatted()) more steps a day") : String(localized: "\((Int((size / 100).rounded()) * 100).formatted()) fewer steps a day")
        default: return up ? String(localized: "\(NoopThenNowRow.title(row.metric.id).noopLocalized.lowercased()) up") : String(localized: "\(NoopThenNowRow.title(row.metric.id).noopLocalized.lowercased()) down")
        }
    }
}

// MARK: - One measure

private struct NoopThenNowRow: View {
    let row: PastSelfComparison.Row
    let settled: Bool
    let order: Int
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit

    static func title(_ id: String) -> String {
        switch id {
        case "rhr": String(localized: "Resting heart rate")
        case "hrv": String(localized: "HRV")
        case "asleep": String(localized: "trends.asleep", defaultValue: "Asleep", comment: "Row label: hours slept")
        case "steps": String(localized: "Steps")
        case "strain": String(localized: "Daily effort")
        case "weight": String(localized: "Weight")
        default: id
        }
    }

    static func duration(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return NoopDurationText.short(minutes: total)
    }

    private func value(_ number: Double) -> String {
        switch row.metric.id {
        case "rhr": String(localized: "\(Int(number.rounded())) bpm")
        case "hrv": String(localized: "\(Int(number.rounded())) ms")
        case "asleep": Self.duration(number)
        case "steps": Int(number.rounded()).formatted()
        case "weight": UnitFormatter.massFromKilograms(number, system: UnitPrefs.massSystem)
        default: "\(Int(number.rounded()))"
        }
    }

    private var tint: Color {
        switch row.call {
        case .better: NoopHTMLColor.green
        case .worse: NoopHTMLColor.warm
        case .steady, .changed: kit?.dotted == true ? NoopHTMLColor.ink : NoopHTMLColor.blueLight
        case .differentDevices: neon == nil ? NoopHTMLColor.faint : NoopHTMLColor.copy
        }
    }

    /// Said in words too, so the meaning is never carried by colour alone.
    private var verdict: String {
        switch row.call {
        case .better: "Better"
        case .worse: "Slipped"
        case .steady: "Steady"
        case .changed: row.change > 0 ? String(localized: "trend.up", defaultValue: "Up", comment: "A value went up since last time") : "Down"
        case .differentDevices: "New device"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.title(row.metric.id))
                    .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.xs)
                if let kit, kit.spaced {
                    NoopKitVerdict(text: verdict.noopLocalized, color: kit.said(tint))
                } else {
                    Text(verdict.noopLocalized)
                        .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
                        .foregroundStyle(tint)
                        .contentTransition(.opacity)
                }
            }
            if let kit, kit.dotted {
                let now = 0.5 + row.travel / 2
                NoopKitDotRange(range: min(0.5, now)...max(0.5, now), value: now, color: kit.said(tint), ground: Color(hex: kit.card.fill), before: 0.5, lit: kit.said(tint))
            } else if let kit, kit.sand != nil {
                NoopKitDrift(travel: row.travel, color: row.call == .better ? kit.scores.high : row.call == .worse ? kit.scores.medium : kit.tones.neutral)
            } else {
                NoopThenNowTrack(travel: settled ? row.travel : 0, tint: tint, order: order)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(value(row.then))
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .contentTransition(.numericText())
                Text("then")
                    .noopCardFont(.sans(NoopType.eyebrow))
                    .foregroundStyle(.noopCardFaint)
                Spacer(minLength: NoopSpace.xs)
                Text(value(row.now))
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .contentTransition(.numericText())
                Text("now")
                    .noopCardFont(.sans(NoopType.eyebrow))
                    .foregroundStyle(.noopCardFaint)
            }
            .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Self.title(row.metric.id)), \(value(row.then)) then, \(value(row.now)) now, \(verdict)")
    }
}

/// A hairline with "then" fixed at its centre and "now" travelling out from it. Everything moves by
/// transform, so a change of period retargets mid-flight without touching layout.
private struct NoopThenNowTrack: View {
    let travel: Double
    let tint: Color
    let order: Int

    private let height: CGFloat = 14
    private let dot: CGFloat = 12
    @Environment(\.noopNeon) private var neon

    var body: some View {
        GeometryReader { proxy in
            let reach = max(0, proxy.size.width / 2 - dot / 2)
            let offset = reach * travel
            ZStack {
                Capsule().fill(Color.white.opacity(0.08)).frame(height: 2)
                Capsule()
                    .fill(tint.opacity(0.55))
                    .frame(width: reach, height: 2)
                    .scaleEffect(x: abs(travel), anchor: .leading)
                    .offset(x: reach / 2)
                    .scaleEffect(x: travel < 0 ? -1 : 1, anchor: .center)
                Circle()
                    .strokeBorder(.noopCardFaint, lineWidth: 1.5)
                    .frame(width: dot - 2, height: dot - 2)
                    .background(neon?.plain.calmLeft ?? NoopHTMLColor.card, in: Circle())
                Circle()
                    .fill(tint)
                    .frame(width: dot, height: dot)
                    .offset(x: offset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: height)
        .noopAnimation(.spring(duration: 0.55, bounce: 0.12).delay(Double(order) * 0.04), value: travel)
        .accessibilityHidden(true)
    }
}
#endif
