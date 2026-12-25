#if os(iOS)
import SwiftUI
import Charts
import WhoopStore
import StrandAnalytics

// NoopMetricSheet — the one template every metric opens in.
//
// Drawn in the handoff's vocabulary: a close button and a
// centred title; the selected value, its date and where it sits against your own normal; a chip per
// related measure; a chart of the period with your normal band, an average line and points coloured by
// zone; the period bar; then the same three cards for every metric — what the zones mean, how the
// trend has moved over 3 to 90 days, and what the number is. A new metric is a `NoopMetric` value, never a
// new screen.

// MARK: - Model

/// One measure the sheet can show.
struct NoopMetric: Identifiable {
    /// A named zone of the value: "Poor", "Normal", "Optimal".
    struct Zone {
        let label: String
        let range: Range<Double>
        let color: Color
    }

    let id: String
    let title: String
    /// Short chip label.
    var short: String
    let unit: String
    var decimals = 0
    /// True when up is good, false when down is good, nil when neither (it only matters to the arrows).
    var higherIsBetter: Bool? = true
    /// Fixed zones (Recovery). Empty: the sheet colours by your own normal instead.
    var zones: [Zone] = []
    /// The chart's fixed scale, when the measure has one (0–100 for a percentage).
    var scale: ClosedRange<Double>? = nil
    let about: String
    /// The daily value from a stored day.
    let value: (DailyMetric) -> Double?
    /// Durations in hours read as "7h 08m", the way the rest of the app writes them.
    var isDuration = false
    /// When set, readings come from this catalogue series instead of the daily rows.
    var series: Series? = nil
    /// Who the zones are standardized for, when they come from a population reference.
    var zoneCaption: String? = nil
    /// The zones are rungs, each better than the one before (VO₂ max): the card says how far the next one is.
    var zoneLadder = false
    /// Readings kept outside the repository (stress days), read on load and again after `fill`.
    var points: (@MainActor () -> [NoopMetricPoint])? = nil
    /// Scores what `points` is still missing; the sheet reads `points` again when it returns.
    var fill: (@MainActor (Repository) async -> Void)? = nil
    /// The periods the bar offers. Blood tests come months apart, so lab markers count in years.
    var ranges: [NoopMetricRange] = NoopMetricRange.standard
    /// For a blood marker outside its lab range: what usually moves it, and a question for Svea.
    var guidance: NoopMetricGuidance? = nil
    /// For a blood marker: the kept report its latest result came from, to open its pages.
    var report: NoopLabReports.Report? = nil

    struct Series {
        let key: String
        let source: String
        /// Stored value → shown value (minutes → hours for a duration).
        var transform: (Double) -> Double = { $0 }
    }

    func format(_ v: Double) -> String {
        if isDuration {
            let m = Int((v * 60).rounded())
            return NoopDurationText.short(minutes: m, padMinutes: true)
        }
        return decimals == 0 ? "\(Int(v.rounded()))" : String(format: "%.\(decimals)f", locale: AppLanguage.activeLocale, v)
    }

    /// The unit beside a value; a duration carries its own.
    var shownUnit: String { isDuration ? "" : unit.noopLocalized }
}

/// A dated reading.
struct NoopMetricPoint: Identifiable, Equatable {
    let date: Date
    let value: Double
    /// Where the reading came from, when the measure has more than one place it can come from.
    var source: String? = nil
    /// Another device's reading on its own scale (`Repository.CombinedPoint.ownScale`).
    var ownScale = false
    var id: Date { date }
}

/// Your own normal (`PersonalNormal`): the same band the unusual-night labels are judged against.
typealias NoopMetricNormal = PersonalNormal

/// How the 7-day average moved over a span: the latest week's mean against the week `days` ago.
struct NoopMetricTrend: Identifiable {
    let days: Int
    let change: Double?
    let line: [Double]
    /// The same move in the measure's own units.
    var delta: Double? = nil
    var id: Int { days }

    static func all(_ points: [NoopMetricPoint], spans: [Int] = [3, 7, 14, 30, 90]) -> [NoopMetricTrend] {
        let cal = Calendar.current
        let byDay = Dictionary(points.map { (cal.startOfDay(for: $0.date), $0.value) }, uniquingKeysWith: { a, _ in a })
        guard let last = byDay.keys.max() else { return spans.map { .init(days: $0, change: nil, line: []) } }
        // A daily measure averages the readings in the week; a sparse one (weigh-ins, body fat) has
        // fewer than three, so the week takes its latest reading in the four months before instead.
        let sortedDays = byDay.keys.sorted()
        func rolling(_ end: Date) -> Double? {
            let vs = (0..<7).compactMap { byDay[cal.date(byAdding: .day, value: -$0, to: end) ?? end] }
            if vs.count >= 3 { return vs.reduce(0, +) / Double(vs.count) }
            guard let floor = cal.date(byAdding: .day, value: -120, to: end),
                  let day = sortedDays.last(where: { $0 <= end && $0 > floor }) else { return nil }
            return byDay[day]
        }
        return spans.map { span in
            let line = (0...span).reversed().compactMap { rolling(cal.date(byAdding: .day, value: -$0, to: last) ?? last) }
            guard let now = rolling(last), let then = rolling(cal.date(byAdding: .day, value: -span, to: last) ?? last),
                  then != 0, line.count >= 2 else { return .init(days: span, change: nil, line: line) }
            return .init(days: span, change: (now - then) / abs(then), line: line, delta: now - then)
        }
    }
}

// MARK: - Metric catalogue

extension NoopMetric {
    /// The measure's own colour (a sheet wears its signal's colour, not its page's), the
    /// same one its Trends card wears.
    var hue: Color {
        switch id {
        case "recovery": return NoopHTMLColor.green
        case "hrv": return NoopHTMLColor.aqua
        case "rhr": return NoopHTMLColor.blush
        case "resp": return NoopHTMLColor.blue
        case "spo2": return NoopHTMLColor.red
        case "temp": return NoopHTMLColor.amber
        case "asleep": return NoopHTMLColor.night
        case "efficiency": return NoopHTMLColor.nightLight
        case "deep": return Color(hex: 0x6F7FE8)
        case "rem": return Color(hex: 0x58C4E8)
        case "wakes": return NoopHTMLColor.warm
        default:
            if id.hasPrefix("stress."), let m = NoopStressMeasure(rawValue: String(id.dropFirst(7))) { return m.tint }
            // Blood markers wear the Biomarkers page's warm gold.
            if id.hasPrefix("lab.") { return NoopLabTint.current }
            if let d = MetricCatalog.all.first(where: { $0.id == id }) { return NoopMarkerHue.of(d) }
            return NoopHTMLColor.aqua
        }
    }

    static let recovery = NoopMetric(
        id: "recovery", title: "Recovery", short: "Recovery", unit: "%",
        zones: [.init(label: "Poor", range: 0..<34, color: NoopHTMLColor.red),
                .init(label: "Normal", range: 34..<67, color: NoopHTMLColor.warm),
                .init(label: "Optimal", range: 67..<101, color: NoopHTMLColor.green)],
        scale: 0...100,
        about: "How ready your body is for strain today, from last night's heart rate variability, resting heart rate and sleep, each against your own recent baseline.",
        value: { $0.recovery })

    static let hrv = NoopMetric(
        id: "hrv", title: "Heart rate variability", short: "HRV", unit: "ms",
        about: "The beat-to-beat variation in your heart rhythm during sleep. Higher than your own normal usually means you are well recovered; a run of low nights often comes before illness or after hard training.",
        value: { $0.avgHrv },
        // The joined line across devices, each reading naming its device (`load`); the daily rows back it up.
        series: .init(key: "hrv", source: Repository.whoopSource))

    /// HRV from the day's still moments (`DaytimeHRV`): the same RMSSD as the night's, from five calm minutes
    /// in each two-hour stretch awake. Its own id, so the night-built cards (readiness, guidance) stay away.
    static let hrvDaytime = NoopMetric(
        id: "hrv.day", title: "Heart rate variability", short: "HRV", unit: "ms",
        about: "The beat-to-beat variation in your heart rhythm while you sat still during the day, from the calmest five minutes in each two-hour stretch. It runs lower than at night and moves with stress, caffeine and activity. Only part of the day's beats are recorded, so many days have one or two readings or none.",
        value: { _ in nil },
        series: .init(key: DaytimeHRV.dayKey, source: Repository.whoopSource))

    static let restingHR = NoopMetric(
        id: "rhr", title: "Resting heart rate", short: "Resting HR", unit: "bpm", higherIsBetter: false,
        about: "Your lowest sustained heart rate while asleep. It falls as fitness improves and rises with stress, illness, alcohol and late meals.",
        value: { $0.restingHr.map(Double.init) },
        series: .init(key: "rhr", source: Repository.whoopSource))

    static let respiration = NoopMetric(
        id: "resp", title: "Respiratory rate", short: "Respiration", unit: "/min", decimals: 1, higherIsBetter: nil,
        about: "Breaths per minute while asleep. It is very stable from night to night, so a rise of one or more breaths above your normal is worth noticing.",
        value: { $0.respRateBpm },
        series: .init(key: "resp_rate", source: Repository.whoopSource))

    static let spo2 = NoopMetric(
        id: "spo2", title: "Blood oxygen", short: "SpO₂", unit: "%", decimals: 1,
        about: "The average oxygen saturation of your blood during sleep. Most healthy readings sit between 95 and 100 %.",
        value: { $0.spo2Pct },
        series: .init(key: "spo2", source: Repository.whoopSource))

    /// Built on each use so both skin temperature sheets follow the Temperature setting; stored values stay in °C.
    static var skinTemp: NoopMetric {
        let fahrenheit = UnitPrefs.showsFahrenheit
        return NoopMetric(
        id: "temp", title: "Skin temperature", short: "Skin temp", unit: fahrenheit ? "°F" : "°C", decimals: 1, higherIsBetter: nil,
        about: "How far your skin temperature during sleep sat from your own baseline. A sustained rise can come with illness, the menstrual cycle or a warm room.",
        value: { $0.skinTempDevC.map { fahrenheit ? UnitFormatter.celsiusDeltaToFahrenheit($0) : $0 } })
    }

    /// The measures that open together, as chips on one sheet.
    /// The same sheet when the nights carry the measured temperature (imports, calibrating nights).
    static var skinTempAbsolute: NoopMetric {
        let fahrenheit = UnitPrefs.showsFahrenheit
        return NoopMetric(
        id: "temp", title: "Skin temperature", short: "Skin temp", unit: fahrenheit ? "°F" : "°C", decimals: 1, higherIsBetter: nil,
        about: "Your skin temperature during sleep. It moves with the room, the season and illness, so compare it with your own normal rather than a fixed number.",
        value: { $0.skinTempC.map { fahrenheit ? UnitFormatter.celsiusToFahrenheit($0) : $0 } })
    }

    /// The Vitals tile's rule (`SkinTempDisplay.leadReading`, the kind chosen in Settings first): the latest night
    /// carrying either reading decides which kind the sheet shows.
    static func skinLeadsAbsolute(_ days: [DailyMetric]) -> Bool {
        guard let latest = days.filter({ $0.skinTempC != nil || $0.skinTempDevC != nil }).max(by: { $0.day < $1.day })
        else { return false }
        return SkinTempDisplay.leadReading(absC: latest.skinTempC, devC: latest.skinTempDevC, prefer: UnitPrefs.skinTempLead)?.kind == .absolute
    }

    static var vitals: [NoopMetric] { [.recovery, .hrv, .restingHR, .respiration, .spo2, .skinTemp] }

    static let asleep = NoopMetric(
        id: "asleep", title: "Time asleep", short: "Asleep", unit: "h", decimals: 1,
        about: "Every minute staged as sleep in your main night, without the time awake in bed. Most adults need seven to nine hours; your own need is on Rest.",
        value: { $0.totalSleepMin.map { $0 / 60 } }, isDuration: true,
        series: .init(key: "sleep_total_min", source: Repository.whoopSource, transform: { $0 / 60 }))

    static let efficiency = NoopMetric(
        id: "efficiency", title: "Sleep efficiency", short: "Efficiency", unit: "%",
        zones: [.init(label: "Restless", range: 0..<80, color: NoopHTMLColor.warm),
                .init(label: "Normal", range: 80..<90, color: NoopHTMLColor.night),
                .init(label: "Efficient", range: 90..<101, color: NoopHTMLColor.green)],
        scale: 50...100,
        about: "The share of your time in bed spent asleep. Above 85 % is considered good; it falls with long wakes in the night and long lie-ins awake.",
        value: { $0.efficiency.map { $0 <= 1 ? $0 * 100 : $0 } })

    static let deep = NoopMetric(
        id: "deep", title: "Deep sleep", short: "Deep", unit: "h", decimals: 1,
        about: "The slowest, most restorative stage, mostly in the first half of the night. It shrinks with alcohol, late meals and a warm room.",
        value: { $0.deepMin.map { $0 / 60 } }, isDuration: true,
        series: .init(key: "sleep_deep_min", source: Repository.whoopSource, transform: { $0 / 60 }))

    static let rem = NoopMetric(
        id: "rem", title: "REM sleep", short: "REM", unit: "h", decimals: 1,
        about: "The dreaming stage, mostly in the second half of the night, so a short night cuts it first.",
        value: { $0.remMin.map { $0 / 60 } }, isDuration: true,
        series: .init(key: "sleep_rem_min", source: Repository.whoopSource, transform: { $0 / 60 }))

    static let disturbances = NoopMetric(
        id: "wakes", title: String(localized: "Disturbances"), short: String(localized: "Wakes"), unit: "", higherIsBetter: false,
        about: "How many times sleep was broken by a wake long enough to stage. A few a night is normal.",
        value: { $0.disturbances.map(Double.init) })

    static let sleep: [NoopMetric] = [.asleep, .efficiency, .deep, .rem, .disturbances, .respiration]
}

// MARK: - Sheet

/// Opens the shared sheet on one metric of a group: `navigation.metricSheet = .init(metricID: "hrv")`.
struct NoopMetricSheetRequest: Identifiable, Equatable {
    var metricID: String
    /// Which chips open beside it: "vitals" or "sleep".
    var group: String = "vitals"
    /// For group "marker": the other catalogue ids to offer as chips beside it, in order (a page's
    /// whole Trends list). Empty opens the one measure alone.
    var peers: [String] = []
    var id: String { group + "." + metricID }

    var metrics: [NoopMetric] {
        switch group {
        case "sleep": NoopMetric.sleep
        case "stress": Self.family(of: "my-whoop:stress") ?? NoopMetric.stress
        case "marker" where !peers.isEmpty:
            Self.unique(peers.flatMap { id in
                Self.family(of: id) ?? [Self.merged(id) ?? MetricCatalog.all.first { $0.id == id }.map(NoopMetric.init(marker:))].compactMap { $0 }
            })
        case "marker":
            Self.family(of: metricID) ?? Self.merged(metricID).map { [$0] }
                ?? MetricCatalog.all.first { $0.id == metricID }.map { [NoopMetric(marker: $0)] } ?? NoopMetric.vitals
        // Blood markers: the chosen one and the other recorded markers of its panel as chips.
        case "lab": MainActor.assumeIsolated { (peers.isEmpty ? [String(metricID.dropFirst("lab.".count))] : peers).compactMap { NoopMetric(lab: $0) } }
        default: NoopMetric.vitals
        }
    }

    /// The chip the sheet opens on.
    var selectedID: String { group == "marker" ? Self.merged(metricID)?.id ?? metricID : metricID }

    /// One sheet per measure from everywhere (two were confusing). HRV and resting heart
    /// rate open the vitals sheet whichever source was tapped: its series joins every device into one line, and
    /// it carries the readiness card. Markers in `joinedKeys` open one sheet from any device; the rest from the strap's.
    /// Skin temperature joins too: the one sheet shows whichever kind the latest night carries.
    static func merged(_ id: String) -> NoopMetric? {
        let parts = id.split(separator: ":").map(String.init)
        switch parts.last {
        case NoopMetric.hrv.id: return .hrv
        case NoopMetric.restingHR.id: return .restingHR
        default: break
        }
        guard parts.count == 2 else { return nil }
        if parts[0] == Repository.whoopSource { return parts[1] == "skin_temp" ? .skinTemp : strapMeasures[parts[1]] }
        // Another device's copy of a joined marker opens the same one sheet as the strap's.
        guard joinedKeys.contains(parts[1]) else { return nil }
        if let own = strapMeasures[parts[1]] { return own }
        return MetricCatalog.all.first { $0.source == Repository.whoopSource && $0.key == parts[1] }.map(NoopMetric.init(marker:))
    }

    /// Markers whose sources measure different things keep each source as its own chip on one sheet: measured and
    /// estimated VO₂ max; total and active energy; Aura's stress and imported scores.
    static let families: [[String]] = [
        ["apple-health:vo2max", "my-whoop:vo2max_est"],
        ["my-whoop:energy_kcal", "apple-health:active_kcal"],
        ["my-whoop:stress", "xiaomi-band:stress"],
        // Counted steps from every device as one line, and the WHOOP 4.0's estimate beside them.
        ["my-whoop:steps", "my-whoop:steps_est"],
    ]

    /// The whole family's chips when `id` belongs to one; stress leads with Aura's own measures.
    static func family(of id: String) -> [NoopMetric]? {
        // Another device's copy of a joined marker belongs to the strap's family (Mi Band calories).
        let parts = id.split(separator: ":").map(String.init)
        let strapID = parts.count == 2 && joinedKeys.contains(parts[1]) ? Repository.whoopSource + ":" + parts[1] : id
        guard let ids = families.first(where: { $0.contains(id) || $0.contains(strapID) }) else { return nil }
        let markers: [NoopMetric] = ids.compactMap { fid in
            MetricCatalog.all.first { $0.id == fid }.map { d in
                var m = NoopMetric(marker: d)
                if d.key == "stress" { m.short = d.sourceLabel }   // beside Aura's own stress chips
                return m
            }
        }
        return ids.contains("my-whoop:stress") ? NoopMetric.stress + markers : markers
    }

    /// Markers whose one sheet reads the joined line across devices (`Repository.combinedSeries`).
    static let joinedKeys: Set<String> = ["hrv", "rhr", "spo2", "resp_rate", "sleep_total_min", "sleep_deep_min",
                                          "sleep_rem_min", "sleep_light_min", "steps", "avg_hr", "max_hr", "energy_kcal"]

    private static let strapMeasures: [String: NoopMetric] = [
        "recovery": .recovery, "resp_rate": .respiration, "spo2": .spo2,
        "sleep_total_min": .asleep, "sleep_efficiency": .efficiency, "sleep_deep_min": .deep, "sleep_rem_min": .rem,
    ]

    /// Two sources of one merged measure make one chip.
    private static func unique(_ metrics: [NoopMetric]) -> [NoopMetric] {
        var seen = Set<String>()
        return metrics.filter { seen.insert($0.id).inserted }
    }
}

extension NoopMetric {
    /// Percent measures the store keeps as a 0–1 fraction; read back as a percentage.
    static let fractionKeys: Set<String> = ["sleep_efficiency"]

    /// Any catalogue measure as a sheet metric: Trends' pinned markers and their See all list.
    init(marker d: MetricDescriptor) {
        let minutes = d.unit == "min"
        let norms = NoopMarkerNorms.ranges(for: d.key, source: d.source, profile: .current)
        // Mass and temperature are stored in kg and °C; show them in the wearer's units. Neither has
        // norm zones, so only the values and the label change.
        let defaults = UserDefaults.standard
        let system = UnitSystem(rawValue: defaults.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
        let pounds = d.unit == "kg" && system == .imperial
        let toF = d.unit == "°C" && UnitPrefs.showsFahrenheit
        // Strain is stored out of 100 and read on the wearer's scale, like the Strain page itself.
        let effort = d.key == "strain", effortScale = noopEffortScale
        let unit = minutes ? "h" : pounds ? "lb" : toF ? "°F" : effort ? d.displayUnit(effortScale: effortScale) : d.unit
        let transform: (Double) -> Double = minutes ? { $0 / 60 }
            : effort ? { UnitFormatter.effortValue($0, scale: effortScale) }
            : d.unit == "%" && Self.fractionKeys.contains(d.key) ? { $0 <= 1 ? $0 * 100 : $0 }
            : pounds ? UnitFormatter.kgToPounds
            // Skin temperature is either an absolute wrist reading or a deviation; only the first takes +32.
            : toF ? { VitalBands.isAbsoluteSkinTemp($0) ? UnitFormatter.celsiusToFahrenheit($0) : UnitFormatter.celsiusDeltaToFahrenheit($0) }
            : { $0 }
        self.init(id: d.id, title: d.title, short: d.title, unit: unit, decimals: minutes ? 1 : d.decimals,
                  higherIsBetter: d.higherIsBetter, zones: norms?.zones ?? [], scale: norms?.scale,
                  about: d.description ?? String(localized: "\(d.title.noopLocalized), from \(NoopMarkers.sourceLabel(d).noopLocalized)."),
                  value: { _ in nil }, isDuration: minutes,
                  series: .init(key: d.key, source: d.source, transform: transform),
                  zoneCaption: norms?.caption)
        zoneLadder = norms?.ladder ?? false
    }
}

/// The period the chart shows.
enum NoopMetricRange: String, CaseIterable, Identifiable {
    case month = "30D", quarter = "3M", half = "6M", year = "1Y", twoYears = "2Y", fiveYears = "5Y", all = "All"
    var id: String { rawValue }
    /// For All, a span long enough to hold any history; the sheet draws it from the first reading.
    var days: Int {
        switch self {
        case .month: 30; case .quarter: 91; case .half: 182; case .year: 365
        case .twoYears: 730; case .fiveYears: 1826; case .all: 36_500
        }
    }
    static let standard: [NoopMetricRange] = [.month, .quarter, .half, .year]
    static let lab: [NoopMetricRange] = [.year, .twoYears, .fiveYears, .all]
}

struct NoopMetricSheet: View {
    let metrics: [NoopMetric]
    @State var selectedID: String
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noopInSheet) private var inSheet
    @Environment(AICoachEngine.self) private var coach
    @Environment(\.noopNavigation) private var appNavigation
    /// Svea's chat, opened as a sheet over this one from her note.
    @State private var sveaChatOpen = false

    @State private var days: [DailyMetric] = []
    @State private var range: NoopMetricRange = .month
    @State private var offset = 0
    @State private var picked: Date?
    /// Readings of a catalogue-series metric, loaded when it is selected.
    @State private var seriesPoints: [NoopMetricPoint] = []
    /// The measure whose readings have been read, so "none yet" is never said while they load.
    @State private var loadedID: String?
    /// The Readings list shows every reading of the period, not the latest three.
    @State private var allReadings = false
    /// A day chosen on the calendar: the period ends there instead of today.
    @State private var anchor: Date?
    @State private var choosingDay = false
    /// How far the figure has slid under the title, 0 to 1.
    @State private var collapse: CGFloat = 0
    /// `collapse` is past halfway; the Svea pill folds on it.
    @State private var folded = false
    /// Shown under the Steps chart until followed or closed.
    @State private var stepHint: StepHint?
    private struct StepHint {
        let strap: String
        /// What the wearer's own correction does to their number; nil when the strap's steps are far from the
        /// iPhone's and they have not said where they wear it (`StrapStepSettings.hints`).
        let own: String?
        var turnedOff = false
    }
    /// The period bar is holding at the top.
    @State private var pinned = false
    /// The 7-night readiness, read from `days` when the HRV sheet loads.
    @State private var readiness: NoopHRVReadiness?
    /// The sleep page's record, read when Sleep debt is shown: its need and night-by-night shortfalls.
    @State private var debtRecord: NoopRestRecord?
    /// Habits that line up with this measure, from the on-phone insights run.
    @State private var patterns: [PersonalInsight] = []
    /// What Aura knows about each evening and night, read once per data refresh for the overnight measures.
    @State private var nightEvidence: NightEvidence?
    @State private var nightEvidenceSeq: Int?
    /// The wearer's answers about unusual nights, by wake day.
    @State private var nightAnswers: [String: NightAnswer] = [:]
    @State private var nightAnswersRevision = 0
    /// The most unusual nights in view, labelled on the chart.
    @State private var nightLabels: [NoopNightLabel] = []
    @State private var openNight: NoopNightLabel?

    private var isDebt: Bool { metric.series?.key == "sleep_debt_min" }
    /// A blood marker from the Biomarkers page: judged by its lab's range, not by a 30-day normal.
    private var isLab: Bool { metric.id.hasPrefix("lab.") }

    private var metric: NoopMetric {
        let m = metrics.first { $0.id == selectedID } ?? metrics[0]
        if m.id == NoopMetric.hrv.id && hrvDaytime { return .hrvDaytime }
        return m.id == "temp" ? skinAbsolute ?? m : m
    }
    /// HRV shows the night's readings or the day's (`DaytimeHRV`), one kind at a time so the two never mix.
    @State private var hrvDaytime = false
    /// Skin temperature shows the absolute reading when the latest night has one, as the Vitals tile does;
    /// otherwise the deviation. One kind per sheet, so the chart never mixes the two scales.
    @State private var skinAbsolute: NoopMetric?
    /// The chosen measure's colour, for everything on the sheet; it changes with the chips.
    private var own: NoopAccent { NoopAccent(fill: metric.hue) }

    /// Every reading of the selected metric, oldest first.
    private var all: [NoopMetricPoint] {
        if metric.points != nil || (metric.series != nil && !seriesPoints.isEmpty) { return seriesPoints }
        // A series with nothing stored falls back to the daily rows the measure also reads.
        return days.compactMap { d in
            guard let v = metric.value(d), let date = Self.dayDate(d.day) else { return nil }
            return NoopMetricPoint(date: date, value: v)
        }.sorted { $0.date < $1.date }
    }

    private var window: ClosedRange<Date> {
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: -range.days * offset, to: cal.startOfDay(for: anchor ?? Date())) ?? Date()
        var start = cal.date(byAdding: .day, value: -(range.days - 1), to: end) ?? end
        // All runs from a month before the first reading, not from a century ago.
        if range == .all, let first = all.first?.date {
            start = min(cal.date(byAdding: .day, value: -30, to: cal.startOfDay(for: first)) ?? first,
                        cal.date(byAdding: .day, value: -364, to: end) ?? end)
        }
        return start...end.addingTimeInterval(86_399)
    }

    private var shown: [NoopMetricPoint] { all.filter { window.contains($0.date) } }

    /// Your normal as of the latest reading in view: the 30 days up to it, so an old period is judged
    /// against what was normal then, and a gap since the last reading does not empty it.
    private var normal: NoopMetricNormal? {
        if isLab { return nil }
        let anchor = shown.last?.date ?? all.last { $0.date <= window.upperBound }?.date ?? window.upperBound
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: anchor) ?? anchor
        return NoopMetricNormal(all.filter { $0.date > cutoff && $0.date <= anchor }.map(\.value))
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: NoopSpace.l, pinnedViews: [.sectionHeaders]) {
                NoopMetricFocusReader(picked: $picked, shown: shown) { focus, gap in hero(focus, gap: gap) }
                    // Beside the closed Duo's status items, as the header; the cards below run the full width.
                    .noopSheetShoulder()
                    .modifier(NoopCollapseFade(collapse: $collapse))
                    .noopSheetEntrance(0)
                if metrics.count > 1 { chips.noopSheetEntrance(1) }
                if selectedID == NoopMetric.hrv.id {
                    NoopTabs(options: [(String(localized: "Night"), false), (String(localized: "Daytime"), true)],
                             selection: $hrvDaytime)
                        .noopSheetEntrance(1)
                }
                chartCard.noopSheetEntrance(2)
                if let stepHint, metric.series?.key == "steps" { stepHintCard(stepHint) }
                if metric.id == NoopMetric.hrv.id, let readiness { NoopHRVReadinessCard(readiness: readiness).noopSheetEntrance(3) }
                // The period stays to hand while the cards below are read (27 Oct 2026).
                Section {
                    Group {
                        if !metric.zones.isEmpty {
                            NoopMetricFocusReader(picked: $picked, shown: shown) { focus, _ in zonesCard(focus) }
                        }
                        if isDebt, let debtRecord, !shown.isEmpty { debtFigures(debtRecord) }
                        if isLab { labChangeCard } else { trendsCard }
                        // Every reading, as the old one-signal sheet listed them (retired 29 Nov 2026).
                        if !all.isEmpty { readingsCard }
                        if let guidance = metric.guidance { NoopMetricGuidanceCard(guidance: guidance, origin: metric.title) }
                        if let key = metric.ageKey ?? metric.evidenceKey, !NoopMetricHowTo.improve(key).isEmpty { improveCard(key) }
                        if let speed = metric.ageKey.flatMap(NoopMetricHowTo.speed) ?? labSpeed { speedCard(speed) }
                        if let report = metric.report, !report.pages.isEmpty { NoopLabReportLink(report: report) }
                        if !patterns.isEmpty { patternsCard }
                        aboutCard
                    }
                    .noopSheetEntrance(4)
                } header: {
                    NoopMetricRangeBar(range: $range, offset: $offset, canGoBack: canGoBack, options: metric.ranges,
                                       anchored: anchor != nil, calendar: { choosingDay = true })
                        .padding(.vertical, NoopSpace.xs)
                        // Pinned at the top it stands beside the closed Duo's status items; below them it runs full width.
                        .noopSheetShoulder(pinned)
                        .background {
                            if pinned {
                                // The sheet's own background (its section tint over the canvas, as at the top
                                // of the sheet), so the band hides the cards without showing as a dark slab.
                                NoopSheetBand {
                                    ZStack {
                                        NoopHTMLColor.canvas
                                        if inSheet { own.fill.opacity(0.195) }
                                    }
                                }
                                    .padding(.horizontal, -NoopSpace.l)
                                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
                                                         startPoint: .top, endPoint: .bottom))
                                    .padding(.top, -200)
                            }
                        }
                        .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).minY <= 1 } action: { pinned = $0 }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            // Room for the Svea pill, so the last card can scroll clear of it.
            .padding(.bottom, hasSvea ? NoopSpace.xxl + 48 : NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .bottom) {
            if hasSvea { svea }
        }
        .animation(NoopMotion.swap, value: trendLine?.text)
        .modifier(NoopScrollCollapse(collapse: $collapse, folded: $folded))
        .noopSheetHeader {
            NoopSheetHeader(title: metric.title) { dismiss() }
        }
        // The measure's colour over the page tint the sheet style paints behind it, deeper at the top.
        .background(NoopCanvasFill())
        .background {
            if inSheet {
                NoopSheetGround {
                    ZStack {
                        // Solid: the owner preferred it to darkened glass (5 Dec 2026).
                        NoopHTMLColor.canvas
                        LinearGradient(colors: [own.fill.opacity(0.20), own.fill.opacity(0.07)], startPoint: .top, endPoint: .bottom)
                    }
                }
                .ignoresSafeArea()
            }
        }
        .environment(\.noopAccent, own)
        .animation(NoopMotion.swap, value: selectedID)
        .sheet(isPresented: $sveaChatOpen) {
            if let appNavigation {
                NoopSveaCoach(navigation: appNavigation)
                    .environment(\.noopSveaInSheet, true)
                    .environment(repo)
                    .presentationBackground { NoopSheetGround { NoopHTMLColor.canvas } }
                    .presentationCornerRadius(32)
                    .noopSheetPane()
            }
        }
        .sheet(isPresented: $choosingDay) {
            NoopMetricDayPicker(anchor: $anchor, range: range, earliest: all.first?.date)
                .noopFloatingSheet(height: 520)
        }
        .task(id: "\(repo.refreshSeq)|\(repo.bodySeq)|\(selectedID)|\(hrvDaytime)") {
            let id = selectedID
            await load()
            if !Task.isCancelled { loadedID = id }
        }
        .noopFrontTask(id: nightLabelKey) { placeNightLabels() }
        .task {
            guard appNavigation != nil, metrics.contains(where: { $0.series?.key == "steps" }), let model = AppModel.shared,
                  let id = await StrapSteps.activeStrap(model.deviceRegistry, store: repo.storeHandle()) else { return }
            let settings = StrapSteps.settings(id), manual = model.profile.stepTicksPerStep
            if let own = StrapSteps.ownCorrection(manual) {
                if settings.ownHintClosed != true { stepHint = StepHint(strap: id, own: own) }
            } else if settings.hints(manual: manual) {
                stepHint = StepHint(strap: id, own: nil)
            }
        }
        .sheet(item: $openNight) { label in
            NoopNightOutlierSheet(label: label, answer: { answer in
                NightOutlierStore.save(answer, wakeDay: label.wakeDay)
                nightAnswers[label.wakeDay] = answer
                nightAnswersRevision += 1
            }, openNight: appNavigation == nil ? nil : { openRest(label.date) })
            .noopFloatingSheet(height: NoopNightOutlierSheet.height)
        }
        // The last measure's readings go at once, so the new chip never shows them while its own readings load.
        .onChange(of: selectedID) { _, _ in picked = nil; seriesPoints = []; openOnLatest() }
        .onChange(of: range) { _, _ in picked = nil; offset = 0 }
        .onChange(of: offset) { _, _ in picked = nil }
        .onChange(of: anchor) { _, _ in picked = nil; offset = 0 }
        // The + menu in Svea's chat offers the last measure looked at, in the figures this sheet shows.
        .onChange(of: all, initial: true) { _, points in
            if let screen = CoachScreenContext.measure(metric, points: points) { coach.lastScreen = screen }
        }
    }

    private var canGoBack: Bool {
        guard let first = all.first?.date else { return false }
        return first < window.lowerBound
    }

    // MARK: Parts

    /// `gap` is the day under the finger when it has no reading.
    private func hero(_ focus: NoopMetricPoint?, gap: Date?) -> some View {
        let day = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()
        let noData = String(localized: "No data")
        let status = focus.flatMap { statusText($0.value) }
        return NoopMetricHero(
            value: focus.map { metric.format($0.value) } ?? "—",
            unit: focus == nil || metric.shownUnit.isEmpty ? nil : metric.shownUnit,
            caption: focus.map { p in
                let date = p.date.formatted(day)
                return p.source.map { "\(date) · \($0)" } ?? date
            }
                // Sleep debt says it on the line it always has there, so the chart keeps its place under the finger.
                ?? gap.map { isDebt ? $0.formatted(day) : "\($0.formatted(day)) · \(noData)" }
                ?? "No readings in this period",
            comparison: gap != nil && isDebt ? noData : debtLine(focus),
            status: status,
            range: status == nil ? nil : heroRange(focus?.value),
            years: focus == nil ? nil : metric.ageKey.flatMap { NoopAgesYears.shared.byKey[$0] })
    }

    /// The range beside the status word: a zone's own bounds when the status names a zone, so "Fit" never sits
    /// beside the wearer's 30-day normal; otherwise that normal. Open-ended zones read as "under" or "over".
    private func heroRange(_ v: Double?) -> String? {
        let unit = metric.unit == "%" ? "%" : ""
        if let v, let index = metric.zones.firstIndex(where: { $0.range.contains(v) }) {
            let zone = metric.zones[index]
            if index == 0 { return String(localized: "under \(metric.format(zone.range.upperBound))\(unit)") }
            if index == metric.zones.count - 1 { return String(localized: "\(metric.format(zone.range.lowerBound))\(unit) and over") }
            return "\(metric.format(zone.range.lowerBound))–\(metric.format(zone.range.upperBound))\(unit)"
        }
        return normal.map { "\(metric.format($0.low))–\(metric.format($0.high))\(unit)" }
    }

    private func statusText(_ v: Double) -> (text: String, color: Color)? {
        if let zone = metric.zones.first(where: { $0.range.contains(v) }) { return (zone.label, zone.color) }
        guard let normal else { return nil }
        switch normal.status(v) {
        case .within: return ("Normal range", NoopHTMLColor.green)
        case .below: return ("Below normal", tone(up: false))
        case .above: return ("Above normal", tone(up: true))
        }
    }

    /// Good moves green, bad moves amber, neutral ones stay quiet.
    private func tone(up: Bool) -> Color {
        guard let better = metric.higherIsBetter else { return NoopHTMLColor.blueLight }
        return up == better ? NoopHTMLColor.green : NoopHTMLColor.warm
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: NoopSpace.xs) {
                ForEach(metrics) { m in
                    NoopChip(title: m.short, isOn: m.id == selectedID) { selectedID = m.id }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    /// The chart sits on the sheet itself, full width and tall: the readings are the point of the sheet.
    private var chartCard: some View {
        let points = shown
        return NoopMetricChart(points: points, window: chartWindow, metric: metric, normal: normal, band: band, picked: $picked,
                               noDaytimeYet: metric.id == NoopMetric.hrvDaytime.id && all.isEmpty,
                               neverRead: points.isEmpty && loadedID == selectedID && all.isEmpty,
                               nightLabels: nightLabels, openNight: { openNight = $0 })
            .frame(height: 320)
            .padding(.top, NoopSpace.xs)
    }

    /// The period, started at the first reading when the record begins inside it, so ten nights fill
    /// the chart instead of its last third.
    private var chartWindow: ClosedRange<Date> {
        // A blood marker keeps the whole period: its results sit months apart.
        if isLab { return window }
        guard let first = all.first?.date, first > window.lowerBound, first < window.upperBound else { return window }
        let start = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: first)) ?? first
        return max(start, window.lowerBound)...window.upperBound
    }

    /// Your normal day by day: the 30 days up to each reading in view, so the band moves as you do.
    private var band: [NoopMetricBandPoint] {
        // A blood marker's band is the range its lab printed, across the whole period.
        if isLab {
            // Blood age shades the years under your real age, the way a marker shades its lab range.
            guard let inRange = metric.zones.first(where: {
                $0.label == String(localized: "In range") || $0.label == String(localized: "Younger")
                    || (metric.id.hasPrefix("lab.") && NoopLabBand.isNormal($0))
            }) else { return [] }
            let low = max(inRange.range.lowerBound, metric.scale?.lowerBound ?? inRange.range.lowerBound)
            let high = min(inRange.range.upperBound, metric.scale?.upperBound ?? inRange.range.upperBound)
            return [.init(date: chartWindow.lowerBound, low: low, high: high),
                    .init(date: chartWindow.upperBound, low: low, high: high)]
        }
        let cal = Calendar.current
        let points = all
        let normals = PersonalNormal.rolling(dates: points.map(\.date), values: points.map(\.value))
        return zip(points, normals).compactMap { p, n in
            guard let n, window.contains(p.date) else { return nil }
            return NoopMetricBandPoint(date: cal.startOfDay(for: p.date).addingTimeInterval(43_200), low: n.low, high: n.high)
        }
    }

    /// The range card: the zones as a segmented bar with your reading marked on it, the name of the
    /// zone it falls in, and who the zones are standardized for.
    private func zonesCard(_ focus: NoopMetricPoint?) -> some View {
        let reading = focus?.value
        let rung = reading.flatMap { v in metric.zones.firstIndex { $0.range.contains(v) } }
        let current = rung.map { metric.zones[$0] }
        let lo = metric.scale?.lowerBound ?? metric.zones.first?.range.upperBound ?? 0
        let hi = metric.scale?.upperBound ?? metric.zones.last?.range.lowerBound ?? 100
        func at(_ v: Double) -> CGFloat { CGFloat((min(max(v, lo), hi) - lo) / max(hi - lo, 0.0001)) }
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(Array(metric.zones.enumerated()), id: \.offset) { _, z in
                        let a = at(max(z.range.lowerBound, lo)), b = at(min(z.range.upperBound, hi))
                        let on = current?.label == z.label
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(z.color.opacity(on ? 0.9 : 0.22))
                            .frame(width: max(4, (b - a) * w - 4), height: 18)
                            .offset(x: a * w + 2, y: 8)
                    }
                    if let reading {
                        Image(systemName: "triangle.fill")
                            .font(.system(size: 10))
                            .rotationEffect(.degrees(180))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .offset(x: at(reading) * w - 5, y: 0)
                    }
                }
            }
            .frame(height: 28)
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    // Edges closer than a label's width to the last one drawn are skipped (seven VO₂ max rungs).
                    ForEach(Self.roomyEdges(metric.zones.dropFirst().map { at($0.range.lowerBound) * geo.size.width }), id: \.self) { i in
                        let z = metric.zones[i + 1]
                        let x = at(z.range.lowerBound) * geo.size.width
                        Text(zoneEdge(z.range.lowerBound, first: i == 0, last: i == metric.zones.count - 2))
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize()
                            .offset(x: min(max(0, x - 4), geo.size.width - 44))
                    }
                }
            }
            .frame(height: 18)
            // One line: the range in its colour, then who it is for. The reading's date is already on the hero.
            (Text(current?.label ?? String(localized: "Range not known yet")).foregroundColor(current?.color ?? NoopHTMLColor.muted)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
             + Text(metric.zoneCaption.map { "  ·  " + Self.zoneAudience($0) } ?? "").foregroundColor(NoopHTMLColor.copy)
                .font(NoopHTMLFont.sans(NoopType.footnote)))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, NoopSpace.xxs)
            if let line = ladderLine(rung: rung, reading: reading) {
                Text(line).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .modifier(NoopMetricSection(flat: true))
    }

    /// The indexes of the edges to label, left to right, each at least a label's width past the last kept.
    static func roomyEdges(_ xs: [CGFloat], gap: CGFloat = 36) -> [Int] {
        var kept: [Int] = []
        for (i, x) in xs.enumerated() where kept.last.map({ x - xs[$0] >= gap }) ?? true { kept.append(i) }
        return kept
    }

    /// On a ladder: how far the next rung is, and while Aura's own estimate is young, how long until it settles.
    private func ladderLine(rung: Int?, reading: Double?) -> String? {
        guard metric.zoneLadder else { return nil }
        var parts: [String] = []
        if let rung, let reading, rung + 1 < metric.zones.count {
            let next = metric.zones[rung + 1]
            let gap = metric.format(max(next.range.lowerBound - reading, 0.1))
            parts.append(String(localized: "vo2.toNextRung", defaultValue: "\(gap) to \(next.label)", comment: "Distance to the next VO2 max rung: 3.5 to Well trained"))
        }
        // The estimate is written once a week; the first few move as resting heart rate settles.
        if metric.series?.key == "vo2max_est", !all.isEmpty, let weeks = VO2MaxLadder.weeksToSettle(weeklyEstimates: all.count) {
            parts.append(weeks == 1 ? String(localized: "Still learning, settles after 1 more week")
                                    : String(localized: "Still learning, settles after \(weeks) more weeks"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
    }

    /// "Standardized for 26 - 35 females" reads "for 26 - 35 females" beside the range word.
    static func zoneAudience(_ caption: String) -> String {
        let text = caption.noopLocalized
        for lead in ["Standardized ", "Recommended "] where text.hasPrefix(lead) { return String(text.dropFirst(lead.count)) }
        return text
    }

    private func zoneEdge(_ v: Double, first: Bool, last: Bool) -> String {
        let unit = metric.unit == "%" ? "%" : ""
        return metric.format(v) + unit
    }

    /// Every reading in the period with the place it came from, newest first.
    private var readingsCard: some View {
        let rows = Array(shown.reversed())
        return NoopMetricCard(title: "Readings", flat: true, eyebrow: true) {
            if rows.isEmpty {
                Text("No readings in this period").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            // Lazy: "Show all" can be a year of readings, built as they scroll into view.
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.prefix(allReadings ? rows.count : 3).enumerated()), id: \.element.id) { index, p in
                    if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                        Text(p.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(metric.format(p.value) + (metric.shownUnit.isEmpty ? "" : metric.shownUnit == "%" ? "%" : " \(metric.shownUnit)"))
                            .monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                            .frame(maxWidth: .infinity, alignment: .center)
                        // Two lines, so a matched reading keeps what its device measured ("Fitbit Air · measured 26").
                        Text((p.source ?? "").noopLocalized)
                            .foregroundStyle(NoopHTMLColor.copy).lineLimit(2).multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(NoopHTMLFont.sans(NoopType.subhead))
                    .frame(minHeight: 44)
                }
            }
            if rows.count > 3 {
                // Quiet and centred, like "Edit page": there if you look for it.
                Button {
                    withAnimation(NoopMotion.arrive) { allReadings.toggle() }
                } label: {
                    Text(allReadings ? String(localized: "Show fewer") : String(localized: "Show all \(rows.count) readings"))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
        }
    }

    /// A blood marker's trend is test to test: how the latest result moved from the one before it.
    private var labChangeCard: some View {
        let results = all
        return NoopMetricCard(title: "Since your last test", flat: true, eyebrow: true) {
            if results.count >= 2, let last = results.last {
                let previous = results[results.count - 2]
                let change = last.value - previous.value
                let word = change > 0 ? String(localized: "trend.up", defaultValue: "Up", comment: "A value went up since last time") : change < 0 ? String(localized: "Down") : String(localized: "No change")
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                    Text(word).font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    if change != 0 {
                        Text("\(metric.format(abs(change))) \(metric.shownUnit)")
                            .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.ink)
                    }
                }
                Text("From \(metric.format(previous.value)) on \(previous.date.formatted(.dateTime.day().month(.abbreviated).year())), across \(results.count) results.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("This is your first result. Your next report shows how it moved.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var trendsCard: some View {
        NoopMetricTrendCard(points: all.filter { $0.date <= window.upperBound }, higherIsBetter: metric.higherIsBetter,
                            format: { metric.format($0) + (metric.shownUnit.isEmpty ? "" : (metric.shownUnit == "%" ? "%" : " \(metric.shownUnit)")) },
                            bounds: bounds, flat: true, eyebrow: true)
    }

    /// The values a reading can take: its scale, else 0–100 for a percentage, else nothing below zero.
    private var bounds: ClosedRange<Double>? {
        if let scale = metric.scale { return scale }
        if metric.unit == "%" { return 0...100 }
        return all.allSatisfy({ $0.value >= 0 }) ? 0...Double.greatestFiniteMagnitude : nil
    }

    /// Under the Sleep debt figure: what it is measured against.
    private func debtLine(_ focus: NoopMetricPoint?) -> String? {
        guard isDebt, let need = debtRecord?.needMin, need > 0, let v = focus?.value else { return nil }
        let needText = NoopRestRecord.duration(need)
        return v < 1.0 / 6 ? String(localized: "No debt against your need of \(needText) a night")
                           : String(localized: "Behind your need of \(needText) a night")
    }

    /// The period in view, read as nights: the need, the nights with no shortfall, what was paid back and
    /// the worst night (what the old Sleep debt page listed, 12 Nov 2026).
    private func debtFigures(_ record: NoopRestRecord) -> some View {
        let figures = record.debtFigures(in: chartWindow)
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("This period")
                .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: NoopSpace.m), GridItem(.flexible())], alignment: .leading,
                      spacing: NoopSpace.m) {
                ForEach(figures, id: \.label) { f in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(f.label.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text(f.value.noopLocalized)
                            .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.ink)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .modifier(NoopMetricSection(flat: true))
    }

    /// "Sleep" reads "About sleep", but "Vitamin D", "HbA1c" or "ALT" keep their capitals:
    /// lower only an ordinary capitalised first word, and leave the rest as written.
    static func aboutName(_ title: String) -> String {
        guard let first = title.split(separator: " ").first,
              first.dropFirst().allSatisfy(\.isLowercase) else { return title }
        return first.lowercased() + title.dropFirst(first.count)
    }

    /// A lab marker's speed: how long until a retest can show a change.
    private var labSpeed: NoopMetricHowTo.Speed? {
        isLab ? NoopMetricHowTo.labSpeed(String(metric.id.dropFirst("lab.".count))) : nil
    }

    /// Tips for a measure that feeds body age, each a plain tinted icon, a short title and one line. Where the
    /// evidence is strong it leads: one finding from a named study, then your latest reading and the next range up.
    private func improveCard(_ key: String) -> some View {
        NoopMetricCard(title: "How to improve", flat: true, eyebrow: true) {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                if let evidence = NoopMetricHowTo.evidence(key) {
                    VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                        Text(evidence.finding).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(evidence.source).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                            .fixedSize(horizontal: false, vertical: true)
                        if let line = stepUpLine(key) {
                            Text(line).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(metric.hue)
                                .monospacedDigit().padding(.top, NoopSpace.xxs)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Divider().overlay(NoopHTMLColor.border)
                }
                ForEach(NoopMetricHowTo.improve(key), id: \.title) { tip in
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                        Image(systemName: tip.symbol)
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(metric.hue)
                            .frame(width: 30)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tip.title).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            // The line under a tip steps back, so the eye reads the titles first.
                            Text(tip.body).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopQuietInk())
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    /// "You: 44.9 · One step up: 48.4": the latest reading and the edge of the next better range for your age
    /// and sex. Sleep points into the recommended band from either side, since too long is no better.
    private func stepUpLine(_ key: String) -> String? {
        guard let latest = all.last?.value else { return nil }
        let zones = !metric.zones.isEmpty ? metric.zones
            : NoopMarkerNorms.ranges(for: key == "sleep" ? "sleep_total_min" : key, source: metric.series?.source ?? "",
                                     profile: .current)?.zones ?? []
        guard let i = zones.firstIndex(where: { $0.range.contains(latest) }) else { return nil }
        let target: Double?
        switch key {
        case "rhr": target = i > 0 ? zones[i - 1].range.upperBound : nil
        case "sleep":
            let band = zones.firstIndex { $0.label == "Recommended" }
            target = band.flatMap { b in i < b ? zones[b].range.lowerBound : i > b ? zones[b].range.upperBound : nil }
        default: target = i + 1 < zones.count ? zones[i + 1].range.lowerBound : nil
        }
        let unit = metric.shownUnit.isEmpty ? "" : " " + metric.shownUnit
        let you = metric.format(latest) + unit
        guard let target else {
            return key == "sleep" ? String(localized: "You: \(you), within the recommended range")
                                  : String(localized: "You: \(you), already in the top range")
        }
        if key == "sleep" { return String(localized: "You: \(you). Recommended: \(metric.format(target))\(unit)") }
        return String(localized: "You: \(you). One step up: \(metric.format(target))\(unit)")
    }

    /// The sheet measure each insights outcome belongs to.
    static let patternOutcome: [String: PersonalInsightsStore.Outcome] = [
        NoopMetric.recovery.id: .charge, NoopMetric.hrv.id: .hrv, NoopMetric.restingHR.id: .restingPulse,
        NoopMetric.deep.id: .deep, NoopMetric.rem.id: .rem, NoopMetric.asleep.id: .total,
        // Catalogue keys, as the Trends sheet's "source:key" ids end.
        "sleep_deep_min": .deep, "sleep_rem_min": .rem, "sleep_total_min": .total,
    ]

    /// The insights outcome for a sheet id, own ("hrv") or catalogue ("my-whoop:hrv").
    static func patternOutcome(for id: String) -> PersonalInsightsStore.Outcome? {
        patternOutcome[id] ?? id.split(separator: ":").last.flatMap { patternOutcome[String($0)] }
    }

    /// Habits that line up with this measure in the wearer's own days, strongest first.
    private var patternsCard: some View {
        NoopMetricCard(title: "What lines up with it", flat: true, eyebrow: true) {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                ForEach(patterns, id: \.input) { p in
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                        Image(systemName: p.delta < 0 ? "arrow.down" : "arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(tone(up: p.delta > 0))
                            .frame(width: 30)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.input.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(Self.patternLine(p)).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopQuietInk())
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Text("From your own days. A link, not proof of cause.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
            }
        }
    }

    /// "20 min lower the next morning · 30 days with, 30 without", led by "Early sign" below 10 days a side and
    /// closed by the reason when those days are weak evidence.
    /// The size is the engine's adjusted difference, the same number that decided it is shown.
    static func patternLine(_ p: PersonalInsight) -> String {
        let size = PersonalInsight.format(abs(p.delta), unit: p.unit)
        let change = p.delta < 0 ? String(localized: "\(size) lower") : String(localized: "\(size) higher")
        let days = String(localized: "\(change) \(String(localized: "the next morning")) · \(p.nWith) days with, \(p.nWithout) without")
        let line = switch p.caution {
        case .copied: String(localized: "\(days) · weak data: many copied answers")
        case .weekdays: String(localized: "\(days) · weak data: mostly the same weekdays")
        case nil: days
        }
        return p.level == .early ? String(localized: "Early sign · \(line)") : line
    }

    /// The pace as a figure over a Days · Weeks · Months scale with a marker.
    private func speedCard(_ speed: NoopMetricHowTo.Speed) -> some View {
        NoopMetricCard(title: "How fast it changes", flat: true, eyebrow: true) {
            HStack(alignment: .center, spacing: NoopSpace.l) {
                Text(speed.headline).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize()
                VStack(spacing: NoopSpace.xs) {
                GeometryReader { geo in
                    let x = geo.size.width * min(max(speed.position / 2, 0), 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(NoopHTMLColor.border).frame(height: 4)
                        Capsule().fill(metric.hue.opacity(0.5)).frame(width: max(4, x), height: 4)
                        Circle().fill(metric.hue).frame(width: 12, height: 12).offset(x: max(0, min(x - 6, geo.size.width - 12)))
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 12)
                .accessibilityHidden(true)
                HStack {
                    Text("Days"); Spacer(); Text("Weeks"); Spacer(); Text("Months")
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .accessibilityHidden(true)
                }
            }
        }
    }

    /// About: the text first, then what it does to body age and your normal as two small figures side by side.
    private var aboutCard: some View {
        let why = metric.ageKey.flatMap(NoopMetricHowTo.why)
        return NoopMetricCard(title: String(localized: "About \(Self.aboutName(metric.title.noopLocalized))"), flat: true, eyebrow: true) {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                // A catalogue measure with no description reads "Time asleep, from Whoop.": it says nothing, so it hides.
                if !metric.about.hasPrefix(metric.title + ", from ") {
                    Text(metric.about.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                if why != nil || normal != nil {
                    HStack(alignment: .top, spacing: NoopSpace.m) {
                        if let why { stat(why.figure, why.per) }
                        if let normal {
                            stat("\(metric.format(normal.low))–\(metric.format(normal.high))\(metric.shownUnit.isEmpty ? "" : " " + metric.shownUnit)",
                                 String(localized: "your 30-day normal"))
                        }
                    }
                }
            }
        }
    }

    private func stat(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).monospacedDigit().foregroundStyle(metric.hue)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// One line on where the measure is heading over 30 days, for the Svea pill: "Resting HR rising".
    private var trendLine: (text: String, question: String)? {
        guard NoopAISwitches.companionOn, !isLab,
              let t = NoopMetricTrend.all(all.filter { $0.date <= window.upperBound }, spans: [30]).first,
              let change = t.change else { return nil }
        // "VO₂ max (estimated)" reads "VO₂ max": the pill stays one short line.
        let name = metric.short.components(separatedBy: " (").first ?? metric.short
        // The same 1 % the trend table calls flat, so the pill and the 30-day row never disagree.
        if abs(change) < 0.01 {
            return (String(localized: "\(name) holding steady"),
                    String(localized: "My \(metric.title.lowercased()) has held steady over the last 30 days. What does that say, and what could improve it?"))
        }
        let up = change > 0
        return (up ? String(localized: "\(name) rising") : String(localized: "\(name) easing down"),
                up ? String(localized: "My \(metric.title.lowercased()) has been rising over the last 30 days. Why, and what should I do?")
                   : String(localized: "My \(metric.title.lowercased()) has been easing down over the last 30 days. Why, and what should I do?"))
    }

    /// Svea on this measure, in her one look: her note's title when she can write one, the
    /// trend line when she cannot. Either opens her chat over this sheet.
    private var noteFigures: String { NoopSveaSheetNote.figures(metric, points: all) }
    private var hasSvea: Bool {
        // Speaks first off: the sheet carries no Svea pill.
        coach.proactiveLevel != .off && ((!noteFigures.isEmpty && NoopSveaSheetFloat.canWrite(coach)) || trendLine != nil)
    }

    private var svea: some View {
        NoopSveaSheetFloat(key: NoopSveaSheetNote.key(metric), label: metric.title, reading: metric.short, figures: noteFigures, folded: folded, fallback: trendLine,
                           open: { note in
            if appNavigation != nil {
                coach.openPageNote(note, label: metric.title)
                sveaChatOpen = true
            } else {
                dismiss()
                NotificationCenter.default.post(name: .noopOpenSveaNote, object: note, userInfo: ["origin": metric.title])
            }
        }, ask: { question in
            if appNavigation != nil {
                coach.newConversation(origin: metric.title)
                if let screen = coach.lastScreen, screen.label == metric.title { coach.screenContext = screen }
                coach.startSend(question)
                sveaChatOpen = true
            } else {
                dismiss()
                NotificationCenter.default.post(name: .noopAskSvea, object: question, userInfo: ["origin": metric.title])
            }
        })
        .padding(.bottom, NoopSpace.s)
        // The page dissolves into the sheet's own colour behind it: short and light.
        .background(alignment: .bottom) {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: NoopHTMLColor.canvas.opacity(0.7), location: 0.7)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 90)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }

    private func load() async {
        // `repo.days` is the app's merged daily list — the strap's computed days and imported history —
        // the same rows Today and Trends read. (`dailyMetrics(fromDay:)` reads imported rows only.)
        days = repo.days
        skinAbsolute = NoopMetric.skinLeadsAbsolute(days) ? .skinTempAbsolute : nil
        let outcome = Self.patternOutcome(for: selectedID)?.rawValue
        patterns = outcome == nil ? [] : await repo.personalInsights().findings.filter { $0.outcome == outcome }
        if NightOutlierStore.measure(for: selectedID) != nil, nightEvidenceSeq != repo.refreshSeq {
            let seq = repo.refreshSeq
            nightEvidence = await repo.nightEvidence()
            nightAnswers = NightOutlierStore.answers()
            nightEvidenceSeq = seq
        }
        readiness = metrics.contains { $0.id == NoopMetric.hrv.id } ? NoopHRVReadiness.build(days: days) : nil
        if !metrics.contains(where: { $0.id == selectedID }), let first = metrics.first { selectedID = first.id }
        if let points = metric.points {
            seriesPoints = points()
            openOnLatest()
            if let fill = metric.fill {
                await fill(repo)
                if !Task.isCancelled { seriesPoints = points() }
            }
            return
        }
        // One line across devices, every reading naming its device; HRV and resting HR
        // also bring another device's nights onto the strap's scale. One sheet per marker (29 Nov 2026).
        if let s = metric.series, s.source == Repository.whoopSource, NoopMetricSheetRequest.joinedKeys.contains(s.key) {
            let combined = await repo.combinedSeries(key: s.key, fullHistory: true, dropUnmatched: true)
            if !combined.points.isEmpty {
                let strap = await repo.activeDeviceBrand() ?? String(localized: "Strap")
                seriesPoints = combined.points.compactMap { p in
                    Self.dayDate(p.day).map {
                        NoopMetricPoint(date: $0, value: s.transform(p.value),
                                        source: NoopMarkerStore.readingSource(p, strap: strap), ownScale: p.ownScale)
                    }
                }
                openOnLatest()
                return
            }
        }
        if let s = metric.series, let kind = NoopBodySeries.measure(source: s.source, key: s.key) {
            seriesPoints = await NoopBodySeries.daily(kind, repo: repo).compactMap { r in
                Self.dayDate(r.day).map { NoopMetricPoint(date: $0, value: s.transform(r.value), source: r.source) }
            }
        } else if let s = metric.series, s.key == "vo2max" {
            // Apple Health's, and a Fitbit's own where it has none: each reading names the one it came from.
            seriesPoints = await repo.resolvedSeries(key: s.key, source: s.source, fullHistory: true).points.compactMap { p in
                Self.dayDate(p.day).map {
                    NoopMetricPoint(date: $0, value: s.transform(p.value), source: NoopTrendDailyHistory.sourceLabel(p.source))
                }
            }
        } else if let s = metric.series {
            let rows = await repo.exploreSeries(key: s.key, source: s.source, fullHistory: true)
            seriesPoints = rows.compactMap { r in Self.dayDate(r.day).map { NoopMetricPoint(date: $0, value: s.transform(r.value)) } }
            // Sleep debt and time in bed come from the sleep page's own record when no import holds them.
            if seriesPoints.isEmpty, s.source == "my-whoop", let derived = await NoopRestRecord.derivedPoints(key: s.key, repo: repo) {
                seriesPoints = derived.map { NoopMetricPoint(date: $0.date, value: s.transform($0.value)) }
            }
            debtRecord = s.key == "sleep_debt_min" ? await NoopRestRecord.current(repo) : nil
        }
        openOnLatest()
    }

    /// Everything the night labels are placed from.
    private var nightLabelKey: String {
        "\(metric.id)|\(range.rawValue)|\(offset)|\(anchor?.timeIntervalSince1970 ?? 0)|\(all.count)|\(all.last?.value ?? 0)"
            + "|\(nightEvidenceSeq ?? -1)|\(nightAnswersRevision)|\(patterns.count)"
    }

    /// Labels the most unusual nights in view (`NightOutliers.pick`) with what likely went with them.
    private func placeNightLabels() {
        guard let measure = NightOutlierStore.measure(for: metric.id), let evidence = nightEvidence else {
            if !nightLabels.isEmpty { nightLabels = [] }
            return
        }
        let points = all
        let normals = PersonalNormal.rolling(dates: points.map(\.date), values: points.map(\.value))
        let inView = points.indices.filter { window.contains(points[$0].date) }
        let links = NightOutlierStore.links(patterns)
        let labels = NightOutliers.pick(inView.map { (points[$0].value, normals[$0]) }).compactMap { k -> NoopNightLabel? in
            let i = inView[k]
            guard let normal = normals[i] else { return nil }
            let wakeDay = Repository.localDayKey(points[i].date)
            return NoopNightLabel(metric: metric, date: points[i].date, value: points[i].value, normal: normal, measure: measure,
                                  found: NightOutliers.happened(wakeDay: wakeDay, evidence: evidence),
                                  links: links, answer: nightAnswers[wakeDay])
        }
        if labels != nightLabels { nightLabels = labels }
    }

    /// One quiet line: the wearer's own correction and what it does, or a strap far from the iPhone.
    private func stepHintCard(_ hint: StepHint) -> some View {
        NoopHTMLCard {
            HStack(alignment: .top, spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    Text(hint.turnedOff ? String(localized: "Your own correction is off. Your steps count without it from tomorrow.")
                         : hint.own ?? String(localized: "Your strap and your iPhone count different steps. Where do you wear the strap?"))
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                    if hint.own != nil, !hint.turnedOff {
                        NoopActionButton(title: "Turn it off", variant: .plain, size: .small, fullWidth: false) {
                            guard let profile = AppModel.shared?.profile else { return }
                            profile.stepTicksPerStep = 1
                            StrapSteps.choose(hint.strap, manual: 1)
                            NoopHaptics.play(.tick)
                            noopWithAnimation(NoopMotion.swap) { stepHint?.turnedOff = true }
                        }
                    }
                    NoopActionButton(title: "Steps and placement", variant: .plain, size: .small, fullWidth: false) {
                        dismiss()
                        NoopSheetExit.then { appNavigation?.push(.settingsStrapSteps) }
                    }
                }
                Spacer(minLength: 0)
                NoopIconButton(systemImage: "xmark", size: .small, label: "Close") {
                    if !hint.turnedOff {
                        StrapSteps.update(hint.strap) { if hint.own != nil { $0.ownHintClosed = true } else { $0.hintClosed = true } }
                    }
                    noopWithAnimation(NoopMotion.swap) { stepHint = nil }
                }
            }
        }
    }

    /// The night on Rest, once this sheet has gone: Rest counts nights back from the one that ended today.
    private func openRest(_ date: Date) {
        guard let appNavigation else { return }
        let cal = Calendar.current
        let back = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: Date())).day ?? 0
        openNight = nil
        dismiss()
        NoopSheetExit.then {
            appNavigation.selectedRestDay = max(0, back)
            appNavigation.reset(to: .rest)
        }
    }

    /// Open on the shortest period that holds the latest reading, so the sheet never starts on an empty chart.
    private func openOnLatest() {
        guard let latest = all.last?.date else { return }
        let age = Calendar.current.dateComponents([.day], from: latest, to: Date()).day ?? 0
        offset = 0
        // A lab marker opens on the shortest period that holds every result, so the whole story shows.
        let oldest = metric.ranges == NoopMetricRange.lab
            ? Calendar.current.dateComponents([.day], from: all.first?.date ?? latest, to: Date()).day ?? age
            : age
        range = metric.ranges.first { $0.days > oldest } ?? metric.ranges.last ?? .year
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    /// A day key's date, parsed once. A page, and each note written for Svea, parsed the same few hundred keys
    /// again for every metric it reads: 143 ms of the main thread right after Today opened (phone, 8 Dec 2026).
    @MainActor static func dayDate(_ key: String) -> Date? {
        if let known = dayDates[key] { return known }
        let date = dayFormatter.date(from: key)
        dayDates[key] = .some(date)
        return date
    }
    @MainActor private static var dayDates: [String: Date?] = [:]
}

// MARK: - Pieces

/// The figure at the top of a metric: value and unit, its date or period, and on the right where it sits
/// (a status in its colour) with the range it is judged against.
struct NoopMetricHero: View {
    let value: String
    var unit: String? = nil
    let caption: String
    var comparison: String? = nil
    var status: (text: String, color: Color)? = nil
    /// The range beside the status, drawn with a swatch of the chart's band.
    var range: String? = nil
    /// A plain line under the status when there is no range.
    var trailing: String? = nil
    /// What the measure does to body age this week, in signed years (positive ages you), as the tile chip.
    var years: Double? = nil

    @Environment(\.noopAccent) private var accent

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value.noopLocalized)
                        .font(NoopHTMLFont.outfit(NoopType.title1 + 8, weight: .medium)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                        .contentTransition(.numericText())
                        .lineLimit(1).minimumScaleFactor(0.6)
                    if let unit {
                        Text(unit.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                Text(caption.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                if let comparison {
                    Text(comparison.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                }
            }
            Spacer(minLength: NoopSpace.s)
            VStack(alignment: .trailing, spacing: 4) {
                if let status {
                    // The years chip rides on the status line when both fit; a long status ("Below
                    // recommended") keeps one line and the chip drops under it.
                    let word = Text(status.text.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(status.color).lineLimit(1).minimumScaleFactor(0.85)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: NoopSpace.xs) {
                            word
                            if let years, abs(years) >= 0.05 { NoopAgeYearsTag(years: years) }
                        }
                        VStack(alignment: .trailing, spacing: 4) {
                            word
                            if let years, abs(years) >= 0.05 { NoopAgeYearsTag(years: years) }
                        }
                    }
                } else if let years, abs(years) >= 0.05 {
                    NoopAgeYearsTag(years: years)
                }
                if let range {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(accent.fill.opacity(0.25)).frame(width: 14, height: 10)
                        Text(range.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    .accessibilityLabel("Range \(range)")
                } else if let trailing {
                    Text(trailing.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .noopAnimation(NoopMotion.fadeShort, value: value)
    }
}

/// The trend table, for any dated series: the 7-day average now against the same span before.
struct NoopMetricTrendCard: View {
    let points: [NoopMetricPoint]
    var higherIsBetter: Bool? = true
    /// Given a formatter, changes read in the measure's own units and the card opens with the latest
    /// trend and a 30-day projection. Without one, changes are percents.
    var format: ((Double) -> String)? = nil
    /// The values a reading can take; the projection never leaves them (a sleep score never reaches 122%).
    var bounds: ClosedRange<Double>? = nil
    var flat = false
    /// Small caps title, three spans and the averaging note folded into the subtitle (the metric sheet).
    var eyebrow = false

    var body: some View {
        let trends = NoopMetricTrend.all(points, spans: eyebrow ? [7, 30, 90] : [3, 7, 14, 30, 90])
        let lastDay = points.last?.date
        NoopMetricCard(title: format == nil ? "Trend" : "Trends analysis",
                       subtitle: format == nil
                         ? (lastDay.map { String(localized: "Your 7-day average up to \($0.formatted(.dateTime.day().month(.abbreviated))), against the same span before") }
                            ?? String(localized: "Your 7-day average, against the same span before"))
                         : eyebrow
                           ? lastDay.map { String(localized: "7-day averages · last reading \($0.formatted(.dateTime.day().month(.abbreviated)))") }
                           : lastDay.map { String(localized: "Last reading on \($0.formatted(.dateTime.day().month(.abbreviated).year()))") },
                       flat: flat, eyebrow: eyebrow) {
            if let format {
                headline(format)
                    .padding(.bottom, NoopSpace.xs)
            }
            VStack(spacing: 0) {
                ForEach(Array(trends.enumerated()), id: \.element.id) { i, t in
                    HStack(spacing: NoopSpace.s) {
                        Text("\(t.days)-day").noopCardFont(.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                            .frame(width: 64, alignment: .leading)
                        changeLabel(t)
                        Spacer(minLength: NoopSpace.xs)
                        NoopSparkline(values: t.line,
                                      color: t.change.map { abs($0) < 0.01 ? NoopHTMLColor.muted : tone(up: $0 >= 0) } ?? NoopHTMLColor.muted)
                            .frame(width: 96, height: 28)
                    }
                    .frame(minHeight: 48)
                    .overlay(alignment: .top) {
                        if i > 0 { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5) }
                    }
                }
            }
            if format != nil, !eyebrow {
                Text("Based on 7-day rolling averages.")
                    .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
            }
        }
    }

    /// The latest 7-day average beside where a straight line through the last 30 days would put it
    /// 30 days on. No projection from fewer than ten readings, and never past a bound of the readings
    /// seen so far by more than their own span.
    private func headline(_ format: (Double) -> String) -> some View {
        let recentWeek = points.suffix(7).map(\.value)
        let last = recentWeek.isEmpty ? nil : recentWeek.reduce(0, +) / Double(recentWeek.count)
        let projected = Self.projection(points).map { v in bounds.map { min(max(v, $0.lowerBound), $0.upperBound) } ?? v }
        return HStack(alignment: .top, spacing: 0) {
            stat(String(localized: "7-day average"), last.map(format) ?? "\u{2014}")
            Rectangle().fill(NoopHTMLColor.border).frame(width: 0.5, height: 48)
                .padding(.horizontal, NoopSpace.m)
            stat("30-day projection", projected.map(format) ?? "\u{2014}")
        }
    }

    static func projection(_ points: [NoopMetricPoint]) -> Double? {
        guard let end = points.last?.date,
              let start = Calendar.current.date(byAdding: .day, value: -30, to: end) else { return nil }
        // Thirty days of a daily measure; a sparse one falls back to its readings of the last ninety.
        var recent = points.filter { $0.date > start }
        if recent.count < 10, let wide = Calendar.current.date(byAdding: .day, value: -90, to: end) {
            recent = points.filter { $0.date > wide }
            guard recent.count >= 4 else { return nil }
        }
        let xs = recent.map { $0.date.timeIntervalSince(end) / 86_400 }, ys = recent.map(\.value)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let sxx = xs.map { ($0 - mx) * ($0 - mx) }.reduce(0, +)
        guard sxx > 0 else { return my }
        let slope = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +) / sxx
        let value = my + slope * (30 - mx)
        let all = points.map(\.value)
        guard let lo = all.min(), let hi = all.max() else { return value }
        return min(max(value, lo - (hi - lo)), hi + (hi - lo))
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.replacingOccurrences(of: "  ", with: " "))
                .noopCardFont(.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(value.noopLocalized).noopCardFont(.outfit(NoopType.title2, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tone(up: Bool) -> Color {
        guard let better = higherIsBetter else { return NoopHTMLColor.blueLight }
        return up == better ? NoopHTMLColor.green : NoopHTMLColor.warm
    }

    @ViewBuilder
    private func changeLabel(_ t: NoopMetricTrend) -> some View {
        if let change = t.change, abs(change) < 0.01 {
            HStack(spacing: 6) {
                Image(systemName: "equal").font(.system(size: 11, weight: .bold)).foregroundStyle(NoopHTMLColor.canvas)
                    .frame(width: 20, height: 20).background(NoopHTMLColor.muted, in: Circle())
                Text("No change").noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
            }
        } else if let change = t.change {
            let up = change >= 0
            HStack(spacing: 6) {
                Image(systemName: up ? "arrow.up" : "arrow.down")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(NoopHTMLColor.canvas)
                    .frame(width: 20, height: 20).background(tone(up: up), in: Circle())
                Text(amount(t, up: up))
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
            }
        } else {
            Text("Not enough data").noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
        }
    }

    private func amount(_ t: NoopMetricTrend, up: Bool) -> String {
        if let format, let d = t.delta { return (up ? "+" : "\u{2212}") + format(abs(d)) }
        return "\(up ? "+" : "\u{2212}")\(Int((abs(t.change ?? 0) * 100).rounded()))%"
    }
}

/// A titled card below the chart; every section of the sheet is one.
/// A blood marker outside its lab range: which way, what usually moves it, when to retest, and whether
/// to see a doctor instead.
struct NoopMetricGuidance {
    let low: Bool
    let tips: [String]
    let urgent: Bool
    let retest: String?
    /// The question Svea is asked, with the result in it.
    let question: String
}

/// Asks the shell to open Svea and send a question (object: the question).
extension Notification.Name {
    static let noopAskSvea = Notification.Name("noop.svea.ask")
    /// A sheet's note from Svea was tapped: open it as a chat (`object` is the `SveaPageNote`).
    static let noopOpenSveaNote = Notification.Name("noop.svea.openNote")
    /// "Change with Svea" on something the person made (a routine): `object` is the `CoachScreenContext` that
    /// describes it, `userInfo["seed"]` the words the reply box starts with. Nothing is sent until they send.
    static let noopChangeWithSvea = Notification.Name("noop.svea.change")
}

struct NoopMetricGuidanceCard: View {
    let guidance: NoopMetricGuidance
    /// The measure it belongs to, which Svea's chat keeps as where the question came from.
    var origin: String? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NoopMetricCard(title: guidance.urgent ? "See a doctor" : "What moves it", flat: true, eyebrow: true) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                if guidance.urgent {
                    Text(guidance.low
                         ? "This marker being low can matter. Show this result to a doctor soon rather than changing anything yourself."
                         : "This marker being high can matter. Show this result to a doctor soon rather than changing anything yourself.")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.warm)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(guidance.tips, id: \.self) { tip in
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                        // Centred on the x-height of the first line, not hanging under the baseline.
                        Circle().fill(NoopHTMLColor.green).frame(width: 5, height: 5)
                            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + NoopType.footnote * 0.33 }
                        Text(tip.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let retest = guidance.retest {
                    Text(retest.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Text("General guidance, not medical advice. A doctor can tell you what this means for you.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                if NoopAISwitches.companionOn {
                    NoopActionButton(title: "Ask Svea about this", systemImage: "bubble.left.and.text.bubble.right",
                                     variant: .secondary, size: .medium) {
                        dismiss()
                        NotificationCenter.default.post(name: .noopAskSvea, object: guidance.question,
                                                        userInfo: origin.map { ["origin": $0] })
                    }
                    .padding(.top, NoopSpace.xxs)
                }
            }
        }
    }
}

struct NoopMetricCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    /// An open section under a hairline, as on the metric sheet, instead of a boxed card.
    var flat = false
    /// The title as Aura's small caps label ("PACE OF AGING"), so the sections read quietly (metric sheet).
    var eyebrow = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: eyebrow ? NoopSpace.m : NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                if eyebrow {
                    NoopSectionLabel(title)
                } else {
                    Text(title.noopLocalized).noopCardFont(.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                }
                if let subtitle {
                    Text(subtitle.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            content
        }
        .modifier(NoopMetricSection(flat: flat))
    }
}

/// A section below the chart: a boxed card, or on the metric sheet an open block under a hairline.
struct NoopMetricSection: ViewModifier {
    let flat: Bool

    func body(content: Content) -> some View {
        if flat {
            content
                .padding(.top, NoopSpace.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .top) { Rectangle().fill(NoopHTMLColor.borderStrong).frame(height: 0.5) }
        } else {
            content
                .padding(NoopSpace.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        }
    }
}

/// The period bar: earlier · 30D 3M 6M 1Y · later.
struct NoopMetricRangeBar: View {
    @Binding var range: NoopMetricRange
    @Binding var offset: Int
    var canGoBack: Bool
    var options: [NoopMetricRange] = NoopMetricRange.standard
    /// The period ends on a chosen day rather than today.
    var anchored = false
    /// Opens the calendar; nil leaves it out.
    var calendar: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            NoopIconButton(systemImage: "chevron.left", size: .small, label: "Earlier") { offset += 1 }
                .disabled(!canGoBack).opacity(canGoBack ? 1 : 0.35)
            NoopTabs(options: options.map { ($0.rawValue, $0) }, selection: $range)
            if let calendar {
                NoopIconButton(systemImage: anchored ? "calendar.badge.clock" : "calendar", size: .small,
                               label: "Choose a day", action: calendar)
            }
            NoopIconButton(systemImage: "chevron.right", size: .small, label: "Later") { offset -= 1 }
                .disabled(offset == 0).opacity(offset == 0 ? 0.35 : 1)
        }
        .sensoryFeedback(.selection, trigger: offset)
    }
}

/// The period bar's calendar: choose the day a period ends on, see the span it covers, Done or Reset.
struct NoopMetricDayPicker: View {
    @Binding var anchor: Date?
    let range: NoopMetricRange
    let earliest: Date?

    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()

    private var span: String {
        let start = Calendar.current.date(byAdding: .day, value: -(range.days - 1), to: day) ?? day
        let f = Date.FormatStyle().day().month(.abbreviated)
        return String(localized: "Last \(range.rawValue): \(start.formatted(f)) – \(day.formatted(f.year()))")
    }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            DatePicker("Period ends", selection: $day, in: (earliest ?? .distantPast)...Date(), displayedComponents: .date)
                .datePickerStyle(.graphical)
                .tint(NoopHTMLColor.blueLight)
                .labelsHidden()
            Text(span.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.copy)
                .contentTransition(.numericText())
                .noopAnimation(NoopMotion.reveal, value: span)
            NoopActionButton(title: "Done", variant: .secondary) {
                anchor = Calendar.current.isDateInToday(day) ? nil : day
                dismiss()
            }
            NoopActionButton(title: "Reset", variant: .plain, size: .small) {
                anchor = nil
                dismiss()
            }
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.bottom, NoopSpace.l)
        .onAppear { day = anchor ?? Date() }
        .sensoryFeedback(.selection, trigger: day)
    }
}

/// How far a sheet's figure has slid under its title, 0 to 1 over the first 70 points (iOS 18; still
/// before that).
struct NoopScrollCollapse: ViewModifier {
    @Binding var collapse: CGFloat
    /// Past halfway, written only when it flips, so a view reading it redraws twice a scroll, not every step.
    @Binding var folded: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in
                collapse = min(max(y / 70, 0), 1)
                if folded != (collapse > 0.5) { folded = collapse > 0.5 }
            }
        } else {
            content
        }
    }
}

/// The figure gives way as it slides under the title. It reads `collapse` alone, so a scroll step redraws
/// the figure, not the sheet (9 Dec 2026).
private struct NoopCollapseFade: ViewModifier {
    @Binding var collapse: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(1 - collapse)
            .scaleEffect(1 - 0.05 * collapse, anchor: .topLeading)
            .blur(radius: 4 * collapse)
    }
}

/// Reads the touched day alone, so a scrub redraws what shows the touched point, not the whole sheet
/// (9 Dec 2026).
private struct NoopMetricFocusReader<Content: View>: View {
    @Binding var picked: Date?
    let shown: [NoopMetricPoint]
    @ViewBuilder let content: (NoopMetricPoint?, Date?) -> Content

    /// The day you touched when it lies in a gap: the chart picks a day of its own only there.
    private var gap: Date? {
        guard let picked, NoopMetricChart.inGap(picked, shown) else { return nil }
        return picked
    }

    /// The point the hero reads: the one you touched, else the latest in the window.
    private var focus: NoopMetricPoint? {
        if let picked, let p = shown.min(by: { abs($0.date.timeIntervalSince(picked)) < abs($1.date.timeIntervalSince(picked)) }) { return p }
        return shown.last
    }

    var body: some View {
        let gap = self.gap
        content(gap == nil ? focus : nil, gap)
    }
}

/// A small line for a trend row.
struct NoopSparkline: View {
    let values: [Double]
    let color: Color
    @AppStorage(NoopTrendStyle.key) private var trendStyle = ""

    var body: some View {
        GeometryReader { geo in
            if values.count >= 2, let lo = values.min(), let hi = values.max() {
                let span = max(hi - lo, 0.0001)
                let pts = values.enumerated().map { i, v in
                    CGPoint(x: geo.size.width * CGFloat(i) / CGFloat(values.count - 1),
                            y: geo.size.height * (1 - CGFloat((v - lo) / span)) * 0.8 + geo.size.height * 0.1)
                }
                if trendStyle == NoopTrendStyle.bars {
                    let width = max(1, geo.size.width / CGFloat(pts.count) * 0.62)
                    Path { p in
                        for (i, point) in pts.enumerated() {
                            // The first and last bars stay inside the frame.
                            let x = width / 2 + (geo.size.width - width) * CGFloat(i) / CGFloat(pts.count - 1)
                            p.addPath(NoopTrendStyle.bar(x: x, y: point.y, base: geo.size.height, width: width))
                        }
                    }
                    .fill(color)
                } else {
                    ZStack {
                        Path { p in
                            p.move(to: CGPoint(x: pts[0].x, y: geo.size.height))
                            pts.forEach { p.addLine(to: $0) }
                            p.addLine(to: CGPoint(x: pts.last!.x, y: geo.size.height))
                        }
                        .fill(LinearGradient(colors: [color.opacity(0.22), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                        Path { p in p.addLines(pts) }
                            .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    }
                }
            } else {
                Rectangle().fill(NoopHTMLColor.muted.opacity(0.5)).frame(height: 1.5)
                    .frame(maxHeight: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The period chart: your normal as a band, the average as a dotted line with its value, the readings as
/// a line whose points take their zone's colour, and a touch to read any day.
/// One day of the wearer's normal, for the band behind the metric chart.
struct NoopMetricBandPoint: Identifiable {
    let date: Date
    let low: Double
    let high: Double
    var id: Date { date }
}

struct NoopMetricChart: View {
    let points: [NoopMetricPoint]
    let window: ClosedRange<Date>
    let metric: NoopMetric
    let normal: NoopMetricNormal?
    /// Your normal day by day; when empty, the single `normal` is drawn across the period.
    var band: [NoopMetricBandPoint] = []
    @Binding var picked: Date?
    /// Daytime HRV with no reading at all: say how one comes, not to step back through empty periods.
    var noDaytimeYet = false
    @Environment(AppModel.self) private var app: AppModel?
    /// No reading in any period: say when the first one comes, for the same reason.
    var neverRead = false
    /// The most unusual nights in view, each with its label (`NoopNightLabels`).
    var nightLabels: [NoopNightLabel] = []
    var openNight: (NoopNightLabel) -> Void = { _ in }

    @Environment(\.noopAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(NoopTrendStyle.key) private var trendStyle = ""
    /// How much of the line has been drawn, 0 to 1: it draws in from the left on arrival and on a new measure.
    @State private var drawn: CGFloat = 0
    /// The line's colours for a measure with ranges, each reading in its own range's; nil without ranges. Kept,
    /// because a finger reading the chart redraws it at every step.
    @State private var rangeGradient: LinearGradient?

    private var average: Double? {
        points.isEmpty ? nil : points.map(\.value).reduce(0, +) / Double(points.count)
    }

    private var yDomain: ClosedRange<Double> {
        // Fitted to your readings and your normal, not the population scale: a resting HR of 45 on a
        // 50–90 norm scale was squashed into a sliver under the dates. The scale stays on the bar below.
        let values = points.map(\.value)
        // A NaN or infinite value made the range's ends NaN, and a range built from them traps (Steps (estimated)).
        let vs = (values + [normal?.low, normal?.high].compactMap { $0 } + band.flatMap { [$0.low, $0.high] })
            .filter(\.isFinite)
        guard let lo = vs.min(), let hi = vs.max() else { return 0...1 }
        let pad = max((hi - lo) * 0.12, abs(hi) * 0.02, 1)
        // A duration is never below zero.
        // Nor below a fixed scale's floor: stress at 0.3 read "-0" on the axis.
        let floor = metric.isDuration ? 0 : metric.scale?.lowerBound ?? -.infinity
        // The floor holds only for readings at or above it: estimated steps under the steps scale's 2,500 lifted the
        // bottom past the top (a trap), then out of sight.
        let bottom = lo >= floor ? max(floor, lo - pad) : lo - pad
        return bottom...(hi + pad)
    }

    /// The axis values, less one sitting on the chart's top edge, where the clip cut it in half.
    private var yTicks: [Double] {
        let span = yDomain.upperBound - yDomain.lowerBound
        return NoopChartAxis.yValues(yDomain).filter { $0 < yDomain.upperBound - span * 0.04 }
    }

    /// An axis value: "1h 30m" for a duration, the number otherwise.
    private func axisLabel(_ v: Double) -> String {
        metric.isDuration ? metric.format(v) : v.formatted(.number.precision(.fractionLength(0...1)))
    }

    var body: some View {
        if points.isEmpty {
            VStack(spacing: 6) {
                Text(noDaytimeYet ? String(localized: "No daytime readings yet")
                     : neverRead ? String(localized: "No readings yet") : String(localized: "No readings in this period"))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(noDaytimeYet ? NoopStraps.fitbitOnly(app?.deviceRegistry?.devices ?? [])
                        ? String(localized: "This reading needs the time between heartbeats, and Aura gets only heart rate from your Fitbit.")
                        : String(localized: "Aura takes one when you sit still for five minutes with the strap snug.")
                     : neverRead ? String(localized: "Your readings appear here once Aura has measured or imported the first one.")
                                  : String(localized: "Step back with the arrows, or choose a longer span."))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            chart
                // The line draws in from the left on arrival and when the measure changes; with Reduce
                // Motion it only fades in.
                .mask(alignment: .leading) {
                    GeometryReader { g in
                        Rectangle().frame(width: reduceMotion ? g.size.width : g.size.width * drawn)
                    }
                }
                .opacity(reduceMotion ? Double(drawn) : 1)
                .onAppear { draw() }
                .onChange(of: metric.id) { _, _ in drawn = 0; draw() }
                .onChange(of: RangeKey(metric: metric.id, points: points, window: window), initial: true) { _, _ in
                    rangeGradient = makeRangeGradient()
                }
        }
    }

    private struct RangeKey: Equatable {
        let metric: String
        let points: [NoopMetricPoint]
        let window: ClosedRange<Date>
    }

    private func makeRangeGradient() -> LinearGradient? {
        let stops = RangeLineStops.stops(points: points.map { (x: midday($0.date).timeIntervalSinceReferenceDate, value: $0.value) },
                                         zones: metric.zones.map(\.range),
                                         domain: window.lowerBound.timeIntervalSinceReferenceDate...window.upperBound.timeIntervalSinceReferenceDate)
        guard !stops.isEmpty else { return nil }
        return LinearGradient(stops: stops.map { .init(color: $0.zone.map { metric.zones[$0].color } ?? accent.fill, location: $0.location) },
                              startPoint: .leading, endPoint: .trailing)
    }

    private func draw() {
        withAnimation(reduceMotion ? NoopMotion.fadeShort : .easeOut(duration: 0.7)) { drawn = 1 }
    }

    private func dotColor(_ v: Double) -> Color {
        metric.zones.first { $0.range.contains(v) }?.color ?? accent.fill
    }

    /// The reading under a finger at `x` in the plot's overlay.
    private func pick(_ x: CGFloat, proxy: ChartProxy, geo: GeometryProxy) {
        guard let frame = proxy.plotFrame, let d: Date = proxy.value(atX: x - geo[frame].origin.x) else { return }
        let near = points.min { abs($0.date.timeIntervalSince(d)) < abs($1.date.timeIntervalSince(d)) }
        let day = Self.midday(d)
        let dates = points.map { Self.midday($0.date) }
        let over = !dates.contains(day)
            && NoopChartGaps.inGap(d, among: dates, limit: NoopChartGaps.threshold(dates), reach: proxy.noopGapReach)
        let next = over ? day : near?.date
        if next != picked { picked = next }
    }

    /// Day marks sit at midday; the line and the band are placed to meet them.
    private func midday(_ d: Date) -> Date { Self.midday(d) }
    private static func midday(_ d: Date) -> Date { Calendar.current.startOfDay(for: d).addingTimeInterval(43_200) }

    /// Whether `date` is a day without a reading inside a gap the line draws as one.
    static func inGap(_ date: Date, _ points: [NoopMetricPoint]) -> Bool {
        let dates = points.map { midday($0.date) }, day = midday(date)
        return !dates.contains(day) && NoopChartGaps.inGap(day, among: dates, limit: NoopChartGaps.threshold(dates), reach: 0)
    }

    /// The first reading after a switch to or from a device on its own scale (a line across a
    /// switch shows each device's own values, marked).
    static func switches(_ points: [NoopMetricPoint]) -> [NoopMetricPoint] {
        points.indices.dropFirst().compactMap { i in
            let a = points[i - 1], b = points[i]
            return (a.ownScale || b.ownScale) && a.source != b.source ? b : nil
        }
    }

    private var chart: some View {
        let bars = trendStyle == NoopTrendStyle.bars
        let sparse = points.count <= 45 && !bars
        let last = points.last?.date
        let switches = Self.switches(points)
        let line = points.map { (date: midday($0.date), value: $0.value) }
        let breaks = Set(switches.map { midday($0.date) })
        return NoopChartZoomReader { zoom in Chart {
            if band.count >= 2 {
                ForEach(band) { b in
                    AreaMark(x: .value("Day", b.date), yStart: .value("Low", b.low), yEnd: .value("High", b.high),
                             series: .value("Band", "normal"))
                        .foregroundStyle(accent.fill.opacity(0.16))
                        .interpolationMethod(.monotone)
                }
            } else if let normal {
                RectangleMark(xStart: .value("Start", window.lowerBound), xEnd: .value("End", window.upperBound),
                              yStart: .value("Low", normal.low), yEnd: .value("High", normal.high))
                    .foregroundStyle(accent.fill.opacity(0.14))
            }
            if let rangeGradient, !bars {
                // The line's colours again under it, faded down by the shape that cuts them out.
                RectangleMark(xStart: .value("Start", window.lowerBound), xEnd: .value("End", window.upperBound),
                              yStart: .value("Low", yDomain.lowerBound), yEnd: .value("High", yDomain.upperBound))
                    .foregroundStyle(rangeGradient)
                    .accessibilityHidden(true)
                    .mask {
                        NoopGapAwareArea(points: line, floor: yDomain.lowerBound, breaks: breaks)
                    }
            }
            if bars {
                NoopTrendBars(points: line, domain: yDomain, span: window.upperBound.timeIntervalSince(window.lowerBound),
                              color: dotColor)
            } else {
                // The colours sit at places across the plot, so a line in several runs is measured against all of it.
                Plot {
                    NoopGapAwareLine(points: line, tint: accent.fill, lineWidth: 2.2,
                                     lineStyle: rangeGradient.map { AnyShapeStyle($0) }, breaks: breaks)
                }
                .alignsMarkStylesWithPlotArea()
            }
            ForEach(switches) { p in
                RuleMark(x: .value("Switch", midday(p.date)))
                    .foregroundStyle(NoopHTMLColor.inkSoft.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    // Inside the plot, beside the rule: the chart clips anything drawn above it.
                    .annotation(position: .trailing, alignment: .top, spacing: 4) {
                        Text("\((p.source ?? "").noopLocalized) from here")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                            .foregroundStyle(NoopQuietInk())
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .padding(.top, NoopSpace.xxs)
                    }
                    .accessibilityLabel(Text("\((p.source ?? "").noopLocalized) from here, on its own scale"))
            }
            ForEach(points) { p in
                let isLast = p.date == last, isPicked = p.date == picked
                if sparse || isPicked || isLast {
                    PointMark(x: .value("Day", midday(p.date)), y: .value(metric.short, p.value))
                        .symbol {
                            let size: CGFloat = isPicked || isLast ? 14 : 8
                            // The newest reading wears its range's colour too; a touched one stays white.
                            let ink = isPicked || (isLast && metric.zones.isEmpty)
                            Circle()
                                .fill(NoopHTMLColor.canvas)
                                .overlay(Circle().strokeBorder(ink ? NoopHTMLColor.ink : dotColor(p.value),
                                                               lineWidth: isPicked || isLast ? 3 : 1.8))
                                .frame(width: size, height: size)
                                .shadow(color: isLast ? dotColor(p.value).opacity(metric.zones.isEmpty ? 0.7 : 0.95) : .clear,
                                        radius: metric.zones.isEmpty ? 6 : 9)
                        }
                }
            }
            // A labelled night keeps its dot on a long period, where the other readings draw none.
            ForEach(nightLabels) { label in
                PointMark(x: .value("Day", midday(label.date)), y: .value(metric.short, label.value))
                    .symbol {
                        // A ring in the reading's colour, with a faint halo, so the night reads as marked.
                        Circle().fill(NoopHTMLColor.canvas)
                            .overlay(Circle().strokeBorder(dotColor(label.value), lineWidth: 2.5))
                            .frame(width: 12, height: 12)
                            .padding(3)
                            .overlay(Circle().strokeBorder(dotColor(label.value).opacity(0.35), lineWidth: 1))
                    }
            }
            if let average {
                RuleMark(y: .value("Average", average))
                    .foregroundStyle(accent.fill.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [2, 4]))
                    .annotation(position: .overlay, alignment: .center) {
                        Text("Avg \(metric.format(average))\(metric.unit == "%" ? "%" : "")").lineLimit(1).minimumScaleFactor(0.8)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.canvas)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(accent.fill, in: Capsule())
                    }
            }
            if let picked {
                RuleMark(x: .value("Picked", picked, unit: .day))
                    .foregroundStyle(NoopHTMLColor.inkSoft.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: window.lowerBound...window.upperBound)
        .chartYScale(domain: yDomain)
        .clipped()
        .chartYAxis {
            AxisMarks(position: .trailing, values: yTicks) { v in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel { Text(v.as(Double.self).map(axisLabel) ?? "") }
                    .font(NoopHTMLFont.sans(NoopType.eyebrow))
                    .foregroundStyle(zoom > 1.001 ? AnyShapeStyle(Color.clear) : AnyShapeStyle(NoopQuietInk(.muted)))
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: NoopChartAxis.ticks(4, zoom))) { _ in
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
        }
        .chartOverlay { proxy in
            NoopPinnedYAxisLabels(proxy: proxy, values: yTicks) { axisLabel($0) }
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    // Sideways reads the chart, up and down scrolls the sheet, as every other chart does.
                    .modifier(NoopScrubGesture(
                        began: { x in pick(x, proxy: proxy, geo: geo) },
                        changed: { x in pick(x, proxy: proxy, geo: geo) },
                        ended: {},
                        fallback: LongPressGesture(minimumDuration: 0.14, maximumDistance: 14)
                            .sequenced(before: DragGesture(minimumDistance: 0))
                            .onChanged { value in
                                guard case .second(true, let drag?) = value else { return }
                                pick(drag.location.x, proxy: proxy, geo: geo)
                            }))
                    .onTapGesture(coordinateSpace: .local) { pick($0.x, proxy: proxy, geo: geo) }
            }
            if !nightLabels.isEmpty { NoopNightLabels(proxy: proxy, labels: nightLabels, open: openNight) }
        }
        .sensoryFeedback(.selection, trigger: picked) { _, _ in MainActor.assumeIsolated { NoopHaptics.tickDue() } }
        }
        .noopChartZoom()
        .noopChartVoice(metric.title.noopLocalized) { voice }
        // The labelled nights stay in reach as actions, since the chart is one element.
        .accessibilityActions {
            ForEach(nightLabels) { label in
                Button(String(localized: "What happened on \(label.spokenDay)")) { openNight(label) }
            }
        }
    }

    private var voice: NoopChartVoice {
        func text(_ v: Double) -> String {
            metric.format(v) + (metric.shownUnit.isEmpty ? "" : metric.shownUnit == "%" ? "%" : " \(metric.shownUnit)")
        }
        let range = normal.map { NoopChartVoice.usualRange(text($0.low), text($0.high)) }
            ?? band.last.map { String(localized: "In range from \(text($0.low)) to \(text($0.high))") }
        var voice = NoopChartVoice(title: metric.title.noopLocalized, dated: points.map { ($0.date, $0.value) }, usual: range, value: text)
        voice.notes = Self.switches(points).map { String(localized: "\(($0.source ?? "").noopLocalized) from here, on its own scale") }
        return voice
    }
}

// MARK: - Body age: tips and speed (Body hub step 1, 27 Nov 2026)

extension NoopMetric {
    /// The body-age factor this measure feeds (`VitalityEngine.Contribution.key`), or nil.
    var ageKey: String? {
        switch id {
        case "hrv": return "hrv"
        case "rhr": return "rhr"
        case "asleep": return "sleep"
        default: break
        }
        switch series?.key {
        case "hrv": return "hrv"
        case "rhr": return "rhr"
        case "sleep_total_min": return "sleep"
        case "sleep_consistency": return "consistency"
        case "steps": return "steps"
        case "vo2max_est": return "vo2max"
        case "body_fat", "scale_body_fat": return "bodyfat"
        default: return nil
        }
    }

    /// The evidence line's key for a chip that feeds no body age but measures the same thing (Apple's measured
    /// VO₂ max, the WHOOP 4.0's step estimate), so every chip of the sheet carries it.
    var evidenceKey: String? {
        switch series?.key {
        case "vo2max": "vo2max"
        case "steps_est": "steps"
        default: nil
        }
    }
}

/// General guidance per measure: what moves it and how soon a change shows. Not medical advice.
enum NoopMetricHowTo {
    struct Tip { let symbol: String; let title: String; let body: String }
    /// How soon a change shows: a headline and its place on a 0 (days) · 1 (weeks) · 2 (months) scale.
    struct Speed { let headline: String; let position: Double }
    /// What one step off the reference does to body age: "0.9 yr" and what the step is.
    struct Why { let figure: String; let per: String }

    /// One finding from a named study, written in the direction the paper reports it.
    struct Evidence { let finding: String; let source: String }

    /// Only measures with strong outcome evidence. HRV is left out: the large studies measured short daytime
    /// recordings, not a night's RMSSD from a wrist strap.
    static func evidence(_ key: String) -> Evidence? {
        switch key {
        // Kodama S et al. JAMA 2009;301(19):2024-35: per 1 MET (3.5 mL/kg/min) higher fitness, all-cause
        // mortality RR 0.87 (95% CI 0.84-0.90); 33 studies, 102,980 participants.
        case "vo2max": Evidence(
            finding: String(localized: "Each 3.5 points more VO₂ max went with 13% lower risk of early death."),
            source: String(localized: "Kodama et al., JAMA 2009 · 33 studies, 102,980 people"))
        // Zhang D, Shen X, Qi X. CMAJ 2016;188(3):E53-63: per 10 beats/min higher resting heart rate, all-cause
        // mortality RR 1.09 (95% CI 1.07-1.12); 46 studies.
        case "rhr": Evidence(
            finding: String(localized: "Risk of early death rose 9% with every 10 bpm of resting heart rate, so lower pays off."),
            source: String(localized: "Zhang et al., CMAJ 2016 · 46 studies"))
        // Cappuccio FP et al. Sleep 2010;33(5):585-92: short sleep vs 7-8 h, all-cause mortality RR 1.12
        // (95% CI 1.06-1.18); 16 studies, 1,382,999 participants. Long sleep carried RR 1.30 as well.
        case "sleep": Evidence(
            finding: String(localized: "Short sleepers had 12% higher risk of early death than people sleeping 7 to 8 hours."),
            source: String(localized: "Cappuccio et al., Sleep 2010 · 16 studies, 1.4 million people"))
        // Saint-Maurice PF et al. JAMA 2020;323(12):1151-60: 8,000 vs 4,000 steps a day, all-cause mortality
        // HR 0.49 (95% CI 0.44-0.55); 4,840 US adults aged 40 and over.
        case "steps": Evidence(
            finding: String(localized: "8,000 steps a day went with half the risk of early death of 4,000."),
            source: String(localized: "Saint-Maurice et al., JAMA 2020 · 4,840 adults aged 40 and over"))
        default: nil
        }
    }

    static func improve(_ key: String) -> [Tip] {
        switch key {
        case "rhr": [
            Tip(symbol: "figure.run", title: String(localized: "Easy cardio most days"), body: String(localized: "30–45 minutes at a talking pace.")),
            Tip(symbol: "wineglass", title: String(localized: "Nothing heavy before bed"), body: String(localized: "No alcohol or big meals 3 h before.")),
            Tip(symbol: "bed.double", title: String(localized: "Keep a steady bedtime"), body: String(localized: "Short or late nights raise it."))]
        case "hrv": [
            Tip(symbol: "chart.line.flattrend.xyaxis", title: String(localized: "Keep training load steady"), body: String(localized: "An easy day after every hard one.")),
            Tip(symbol: "wineglass", title: String(localized: "Less alcohol in the evening"), body: String(localized: "Even two drinks lower it all night.")),
            Tip(symbol: "moon", title: String(localized: "Sleep a full, regular night"), body: String(localized: "Same bedtime, 7–8 hours asleep."))]
        case "vo2max": [
            Tip(symbol: "bolt.heart", title: String(localized: "One interval session a week"), body: String(localized: "4 × 4 min hard, 3 min easy between.")),
            Tip(symbol: "figure.outdoor.cycle", title: String(localized: "Two or three long, easy sessions"), body: String(localized: "45 minutes or more at a talking pace.")),
            Tip(symbol: "scalemass", title: String(localized: "Less body fat helps too"), body: String(localized: "It is counted per kg of body weight."))]
        case "sleep": [
            Tip(symbol: "bed.double", title: String(localized: "Protect 8 hours in bed"), body: String(localized: "Time in bed sets how much you sleep.")),
            Tip(symbol: "alarm", title: String(localized: "Same wake time every day"), body: String(localized: "Weekends too, within 30 minutes.")),
            Tip(symbol: "moon.stars", title: String(localized: "Cool, dark and quiet"), body: String(localized: "No light or noise keeps sleep deep."))]
        case "consistency": [
            Tip(symbol: "alarm", title: String(localized: "Wake at the same time"), body: String(localized: "Within the same 30 minutes, daily.")),
            Tip(symbol: "moon", title: String(localized: "Keep a steady bedtime"), body: String(localized: "Within an hour of your usual time.")),
            Tip(symbol: "sun.max", title: String(localized: "Morning daylight"), body: String(localized: "Go outside within an hour of waking."))]
        case "steps": [
            Tip(symbol: "fork.knife", title: String(localized: "Walk after meals"), body: String(localized: "10 minutes after each meal adds up.")),
            Tip(symbol: "phone", title: String(localized: "Walk while you talk"), body: String(localized: "Take calls and short trips on foot.")),
            Tip(symbol: "figure.walk", title: String(localized: "Aim for 7,000 to 11,000"), body: String(localized: "Gains stop at 11,000 a day."))]
        case "bodyfat": [
            Tip(symbol: "fork.knife", title: String(localized: "Eat enough protein"), body: String(localized: "About 1.6 g per kg of body weight.")),
            Tip(symbol: "dumbbell", title: String(localized: "Lift two or three times a week"), body: String(localized: "It keeps muscle while fat comes off.")),
            Tip(symbol: "tortoise", title: String(localized: "Lose slowly"), body: String(localized: "About 0.5 % of body weight a week."))]
        default: []
        }
    }

    static func speed(_ key: String) -> Speed? {
        switch key {
        case "rhr": Speed(headline: String(localized: "2–4 weeks"), position: 1)
        case "hrv": Speed(headline: String(localized: "4–8 weeks"), position: 1.3)
        case "vo2max": Speed(headline: String(localized: "6–12 weeks"), position: 1.5)
        case "sleep": Speed(headline: String(localized: "Tonight"), position: 0)
        case "consistency": Speed(headline: String(localized: "About a week"), position: 0.6)
        case "steps": Speed(headline: String(localized: "Today"), position: 0)
        case "bodyfat": Speed(headline: String(localized: "Weeks to months"), position: 1.6)
        default: nil
        }
    }

    /// How soon a blood marker's next result can differ, and when to retest.
    static func labSpeed(_ key: String) -> Speed? {
        switch key {
        case "hba1c": Speed(headline: String(localized: "3 months"), position: 2)
        case "rdw", "rdw_sd", "mcv", "mch", "mchc", "rbc", "haemoglobin", "hematocrit":
            Speed(headline: String(localized: "3–4 months"), position: 2)
        case "ldl", "hdl", "non_hdl", "total_cholesterol", "triglycerides", "vldl", "custom_apob":
            Speed(headline: String(localized: "6–12 weeks"), position: 1.5)
        case "fasting_glucose", "insulin":
            Speed(headline: String(localized: "Day to day"), position: 0.2)
        case "crp": Speed(headline: String(localized: "1–2 weeks"), position: 0.8)
        case "vitamin_d": Speed(headline: String(localized: "2–3 months"), position: 1.9)
        case "ferritin", "iron", "transferrin_saturation", "tibc", "transferrin":
            Speed(headline: String(localized: "2–3 months"), position: 1.9)
        case "vitamin_b12", "folate": Speed(headline: String(localized: "1–3 months"), position: 1.8)
        case "albumin", "total_protein": Speed(headline: String(localized: "Weeks"), position: 1.2)
        case "creatinine", "egfr", "urea", "bun":
            Speed(headline: String(localized: "Day to day"), position: 0.3)
        case "alt", "ast", "ggt", "alp":
            Speed(headline: String(localized: "2–6 weeks"), position: 1.2)
        case "wbc", "lymphocytes", "neutrophils", "monocytes", "eosinophils", "basophils":
            Speed(headline: String(localized: "Days"), position: 0.3)
        case "tsh", "free_t4", "free_t3", "total_t3", "total_t4":
            Speed(headline: String(localized: "6–8 weeks"), position: 1.5)
        case "testosterone", "free_testosterone":
            Speed(headline: String(localized: "Hour to hour"), position: 0)
        default: nil
        }
    }

    /// One step off the reference, worked out by the engine itself, so the figure always agrees with the model.
    static func why(_ key: String) -> Why? {
        func years(_ inputs: VitalityEngine.Inputs) -> String? {
            guard let c = VitalityEngine.contributions(inputs).first(where: { $0.key == key }) else { return nil }
            return abs(VitalityEngine.ageEffectYears(for: c)).formatted(.number.precision(.fractionLength(1))) + " yr"
        }
        switch key {
        case "rhr": return years(.init(chronoAge: 40, restingHR: 70, restingHRNorm: 60))
            .map { Why(figure: $0, per: String(localized: "per 10 bpm over your age norm")) }
        case "vo2max": return years(.init(chronoAge: 40, vo2max: 36.5, expectedVO2max: 40))
            .map { Why(figure: $0, per: String(localized: "per 3.5 ml/kg/min off your age norm")) }
        case "sleep": return years(.init(chronoAge: 40, sleepHours: 9))
            .map { Why(figure: $0, per: String(localized: "per hour outside 7–8 h")) }
        case "consistency": return years(.init(chronoAge: 40, sleepConsistency: 0.65))
            .map { Why(figure: $0, per: String(localized: "per 10 points off 75")) }
        case "hrv": return years(.init(chronoAge: 40, rmssd: 45, rmssdNorm: 50))
            .map { Why(figure: $0, per: String(localized: "per 10 % off your age norm")) }
        case "steps": return years(.init(chronoAge: 40, steps: 6000))
            .map { Why(figure: $0, per: String(localized: "per 1,000 steps a day off 7,000")) }
        case "bodyfat": return years(.init(chronoAge: 40, bodyFatPercent: 35, bodyFatReference: 25))
            .map { Why(figure: $0, per: String(localized: "per 10 points over the low-risk level")) }
        default: return nil
        }
    }
}
#endif
