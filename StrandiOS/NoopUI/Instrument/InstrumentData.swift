#if os(iOS)
import SwiftUI
import UIKit
import StrandAnalytics
import WhoopStore

struct NoopInstrumentData {
    static let prototype = NoopInstrumentData()
    static let empty = NoopInstrumentData(dayKeys: [], values: [:], drinkDoses: [])
    private static let count = 258

    let signals: [NoopInstrumentSignal]
    let historyCount: Int
    private let values: [String: [Double?]]
    private let contextValues: [String: [Double?]]
    private let contextDates: [Date?]
    private let sourceNames: [String: [String: String]]
    let hadReadFailure: Bool
    private let assessments: [String: NoopInstrumentAssessment]
    private let drinkDoses: [Double?]
    private let dayKeys: [String]
    let historyDates: [Date?]
    let isPrototype: Bool

    init() {
        let gaps = Set([3, 17, 34, 52, 61, 79, 96, 112, 130, 151, 177, 203].map { Self.count - 1 - $0 })
        var regularity: [Double] = []
        var drink: [Double] = []
        var drinks: [Double] = []
        var caffeine: [Double] = []
        var late: [Double] = []
        var screen: [Double] = []
        var walk: [Double] = []
        var hard: [Double] = []
        var load: [Double] = []

        for index in 0..<Self.count {
            let progress = Double(index) / Double(Self.count - 1)
            let reg = max(0.05, min(1, 0.33 + 0.53 * max(0, (progress - 0.22) / 0.78) + (Self.hash(index) - 0.5) * 0.16))
            regularity.append(reg)
            let hadDrink = Self.hash(index + 11) > 0.74 ? 1.0 : 0.0
            drink.append(hadDrink)
            let drinksHash = Self.hash(index + 12)
            drinks.append(hadDrink > 0 ? (drinksHash > 0.72 ? 3 : drinksHash > 0.42 ? 2 : 1) : 0)
            caffeine.append(Self.hash(index + 21) > 0.6 ? 1 : 0)
            late.append(Self.hash(index + 31) > 0.78 ? 1 : 0)
            screen.append(Self.hash(index + 41) > 0.72 - 0.24 * reg ? 1 : 0)
            walk.append(Self.hash(index + 51) > 0.44 ? 1 : 0)
            hard.append(Self.hash(index + 61) > 0.85 ? 1 : 0)
            load.append(hard[index] > 0 ? 68 + Self.hash(index + 62) * 42 : (Self.hash(index + 63) > 0.44 ? 16 + Self.hash(index + 64) * 32 : 0))
        }

        func previous(_ array: [Double], _ index: Int) -> Double { array[max(0, index - 1)] }
        func make(first: Int = 0, _ value: (Int) -> Double) -> [Double?] {
            (0..<Self.count).map { index in
                gaps.contains(index) || index < first ? nil : value(index)
            }
        }

        var generated: [String: [Double?]] = [:]
        generated["sleep"] = make { 6.34 + 1.18 * regularity[$0] - 0.44 * previous(drink, $0) - 0.24 * previous(late, $0) - 0.3 * previous(screen, $0) + (Self.hash($0 + 70) - 0.5) * 0.52 }
        generated["reg"] = make { 64 - 46 * regularity[$0] + (Self.hash($0 + 80) - 0.5) * 15 }
        generated["deep"] = make { 19.4 + 6.3 * regularity[$0] - 2.9 * previous(drinks, $0) - 0.9 * previous(late, $0) + (Self.hash($0 + 90) - 0.5) * 3.3 }
        generated["rem"] = make { 20.2 + 3.5 * regularity[$0] - 1.9 * previous(drink, $0) + (Self.hash($0 + 100) - 0.5) * 3.7 }
        generated["hrv"] = make { 33 + 17.2 * regularity[$0] - 7.2 * previous(drink, $0) - 0.034 * previous(load, $0) + (Self.hash($0 + 110) - 0.5) * 6.6 }
        generated["rhr"] = make { 62.4 - 5.2 * regularity[$0] + 2.4 * previous(drink, $0) + 0.014 * previous(load, $0) + (Self.hash($0 + 120) - 0.5) * 2.1 }
        generated["breath"] = make { 14.6 - 0.56 * regularity[$0] + 0.42 * previous(drink, $0) + (Self.hash($0 + 130) - 0.5) * 0.48 }
        generated["temp"] = make { -0.02 + 0.16 * previous(drink, $0) + (Self.hash($0 + 140) - 0.5) * 0.2 }
        generated["spo2"] = make(first: Self.count - 19) { 96.4 + 0.6 * regularity[$0] - 0.3 * previous(drink, $0) + (Self.hash($0 + 150) - 0.5) * 0.66 }
        generated["recovery"] = make { max(6, min(99, 54 + 31 * regularity[$0] - 15 * previous(drink, $0) - 0.12 * previous(load, $0) + (Self.hash($0 + 160) - 0.5) * 12)) }
        generated["stress"] = make { max(0, 74 - 34 * regularity[$0] + 17 * late[$0] + 0.055 * load[$0] + (Self.hash($0 + 170) - 0.5) * 28) }
        generated["steps"] = make { 4100 + 5600 * walk[$0] + 1800 * regularity[$0] + (Self.hash($0 + 180) - 0.5) * 2300 }
        generated["load"] = make { load[$0] }
        generated["cap"] = make { 40.3 + 3.9 * max(0, (Double($0) / Double(Self.count - 1) - 0.3) / 0.7) + (Self.hash($0 + 190) - 0.5) * 0.5 }
        generated["age"] = make { 38.6 - 4.4 * max(0, (Double($0) / Double(Self.count - 1) - 0.25) / 0.75) + (Self.hash($0 + 200) - 0.5) * 0.4 }
        generated["weight"] = make { 78.4 - 1.8 * max(0, (Double($0) / Double(Self.count - 1) - 0.2) / 0.8) + (Self.hash($0 + 210) - 0.5) * 0.66 }
        generated["b_drink"] = make { drink[$0] }
        generated["b_caff"] = make { caffeine[$0] }
        generated["b_late"] = make { late[$0] }
        generated["b_screen"] = make { screen[$0] }
        generated["b_walk"] = make { walk[$0] }
        generated["b_hard"] = make { hard[$0] }
        values = generated
        contextValues = generated
        sourceNames = [:]
        hadReadFailure = false
        assessments = [:]
        drinkDoses = drinks.map(Optional.some)
        dayKeys = (0..<Self.count).map { "prototype-\($0)" }
        let anchor = Calendar.current.startOfDay(for: Date())
        historyDates = (0..<Self.count).map { Calendar.current.date(byAdding: .day, value: $0 - (Self.count - 1), to: anchor) }
        contextDates = historyDates
        historyCount = Self.count
        isPrototype = true

        signals = [
            .init(key: "rhr", name: "Resting pulse", group: .night, unit: "bpm", decimals: 0, better: -1, threshold: 1.2),
            .init(key: "hrv", name: "HRV", group: .night, unit: "ms", decimals: 0, better: 1, threshold: 3.2),
            .init(key: "sleep", name: String(localized: "Time asleep"), group: .night, unit: String(localized: "hours"), decimals: 1, better: 1, threshold: 0.32, hours: true),
            .init(key: "reg", name: String(localized: "Bedtime drift"), group: .night, unit: String(localized: "minutes"), decimals: 0, better: -1, threshold: 7),
            .init(key: "deep", name: "Deep sleep", group: .night, unit: "% of the night", decimals: 1, better: 1, threshold: 1.4),
            .init(key: "rem", name: "REM", group: .night, unit: "% of the night", decimals: 1, better: 1, threshold: 1.6),
            .init(key: "breath", name: "Breathing rate", group: .night, unit: "breaths a minute", decimals: 1, better: -1, threshold: 0.32),
            .init(key: "temp", name: "Skin temperature", group: .night, unit: "°C from your own", decimals: 2, better: 0, threshold: 0.09),
            .init(key: "spo2", name: "Blood oxygen", group: .night, unit: "%", decimals: 1, better: 1, threshold: 0.4),
            .init(key: "recovery", name: "Readiness", group: .day, unit: "out of 100", decimals: 0, better: 1, threshold: 4),
            .init(key: "stress", name: String(localized: "Stress minutes"), group: .day, unit: String(localized: "minutes"), decimals: 0, better: -1, threshold: 9),
            .init(key: "steps", name: "Steps", group: .day, unit: "a day", decimals: 0, better: 1, threshold: 700, big: true),
            .init(key: "load", name: "Training load", group: .effort, unit: "a day", decimals: 0, better: 0, threshold: 8),
            .init(key: "cap", name: "Capacity", group: .body, unit: "ml/kg/min", decimals: 1, better: 1, threshold: 0.5),
            .init(key: "age", name: "Body age", group: .body, unit: "years", decimals: 1, better: -1, threshold: 0.4),
            .init(key: "weight", name: "Weight", group: .body, unit: "kg", decimals: 1, better: 0, threshold: 0.5),
            .init(key: "b_drink", name: String(localized: "A drink after \("20:00".noopClock)"), group: .logged, unit: String(localized: "days a week"), decimals: 1, better: 0, threshold: 0.4, behavior: true),
            .init(key: "b_caff", name: String(localized: "Caffeine after \("14:00".noopClock)"), group: .logged, unit: String(localized: "days a week"), decimals: 1, better: 0, threshold: 0.4, behavior: true),
            .init(key: "b_late", name: "A late meal", group: .logged, unit: "days a week", decimals: 1, better: 0, threshold: 0.4, behavior: true),
            .init(key: "b_screen", name: "Screen past midnight", group: .logged, unit: "days a week", decimals: 1, better: 0, threshold: 0.4, behavior: true),
            .init(key: "b_walk", name: "A walk over 8k steps", group: .logged, unit: "days a week", decimals: 1, better: 0, threshold: 0.4, behavior: true),
            .init(key: "b_hard", name: "A hard session", group: .logged, unit: "days a week", decimals: 1, better: 0, threshold: 0.3, behavior: true)
        ]
    }

    private init(
        dayKeys: [String],
        values: [String: [Double?]],
        drinkDoses: [Double?],
        signals: [NoopInstrumentSignal]? = nil,
        isPrototype: Bool = false,
        historyDates: [Date?]? = nil,
        contextValues: [String: [Double?]]? = nil,
        contextDates: [Date?]? = nil,
        sourceNames: [String: [String: String]] = [:],
        hadReadFailure: Bool = false,
        assessments: [String: NoopInstrumentAssessment] = [:]
    ) {
        self.signals = signals ?? Self.prototype.signals
        self.dayKeys = dayKeys
        self.historyDates = historyDates ?? dayKeys.map { HistoryDateWindow.date(dayKey: $0) }
        self.contextValues = contextValues ?? values
        self.contextDates = contextDates ?? self.historyDates
        self.sourceNames = sourceNames
        self.hadReadFailure = hadReadFailure
        self.assessments = assessments
        historyCount = dayKeys.count
        self.values = values
        self.drinkDoses = drinkDoses
        self.isPrototype = isPrototype
    }

    /// The latest range check for a signal, as its sheet shows it.
    func latestAssessment(_ key: String) -> NoopInstrumentAssessment? { assessments[key] }

    func adjustedForSchedule(isNightWorker: Bool) -> NoopInstrumentData {
        guard isNightWorker else { return self }
        let renamed = signals.map { signal in
            guard signal.key == "reg" else { return signal }
            return NoopInstrumentSignal(
                key: signal.key,
                name: "Anchor drift",
                group: signal.group,
                unit: signal.unit,
                decimals: signal.decimals,
                better: signal.better,
                threshold: signal.threshold,
                hours: signal.hours,
                big: signal.big,
                behavior: signal.behavior
            )
        }
        return NoopInstrumentData(
            dayKeys: dayKeys,
            values: values,
            drinkDoses: drinkDoses,
            signals: renamed,
            isPrototype: isPrototype,
            historyDates: historyDates, contextValues: contextValues, contextDates: contextDates, sourceNames: sourceNames,
            hadReadFailure: hadReadFailure, assessments: assessments
        )
    }

    func between(start: Date, end: Date) -> NoopInstrumentData {
        let calendar = Calendar.current
        guard let window = HistoryDateWindow(endingOn: end, dayCount: nil, firstDay: start, calendar: calendar) else { return .empty }
        let dates = window.calendarDays(calendar: calendar)
        let indexByDay = Dictionary(historyDates.enumerated().compactMap { index, date in
            date.map { (calendar.startOfDay(for: $0), index) }
        }, uniquingKeysWith: { _, last in last })
        func select(_ rows: [Double?]) -> [Double?] {
            dates.map { date in
                guard let index = indexByDay[date], rows.indices.contains(index) else { return nil }
                return rows[index]
            }
        }
        return NoopInstrumentData(dayKeys: dates.map(Repository.localDayKey),
                                  values: values.mapValues(select), drinkDoses: select(drinkDoses),
                                  signals: signals, isPrototype: isPrototype,
                                  historyDates: dates.map(Optional.some), contextValues: contextValues, contextDates: contextDates,
                                  sourceNames: sourceNames, hadReadFailure: hadReadFailure, assessments: assessments)
    }

    func ending(on date: Date) -> NoopInstrumentData {
        guard let first = historyDates.compactMap({ $0 }).first,
              let window = HistoryDateWindow(endingOn: date, dayCount: nil, firstDay: first, calendar: .current) else { return .empty }
        let indices = window.indices(in: historyDates)
        func select(_ rows: [Double?]) -> [Double?] { indices.map { rows.indices.contains($0) ? rows[$0] : nil } }
        return NoopInstrumentData(dayKeys: indices.map { dayKeys[$0] },
                                  values: values.mapValues(select), drinkDoses: select(drinkDoses),
                                  signals: signals, isPrototype: isPrototype,
                                  historyDates: indices.map { historyDates[$0] }, contextValues: contextValues, contextDates: contextDates, sourceNames: sourceNames, hadReadFailure: hadReadFailure, assessments: assessments)
    }

    fileprivate func signal(key: String) -> NoopInstrumentSignal? { signals.first { $0.key == key } }

    func indexNightCount(for range: NoopInstrumentRange) -> Int {
        let count = range.dayCount(total: historyCount)
        let nightSeries = signals
            .filter { $0.group == .night }
            .map { Array((values[$0.key] ?? []).suffix(count)) }
        guard !nightSeries.isEmpty else { return 0 }
        return (0..<count).reduce(into: 0) { total, index in
            if nightSeries.contains(where: { index < $0.count && $0[index] != nil }) {
                total += 1
            }
        }
    }

    func snapshots(group: NoopInstrumentGroup, range: NoopInstrumentRange) -> [NoopInstrumentSnapshot] {
        signals.filter { $0.group == group }.map { snapshot($0, range: range) }
    }

    private func snapshot(_ signal: NoopInstrumentSignal, range: NoopInstrumentRange) -> NoopInstrumentSnapshot {
        let shown = tail(values[signal.key] ?? [], count: range.dayCount(total: historyCount))
        let clean = shown.compactMap { $0 }
        let first = shown.compactMap { $0 }.first
        let last = shown.compactMap { $0 }.last
        let value: String
        let delta: String

        if signal.behavior {
            if clean.isEmpty {
                value = "—"
                delta = "no days yet"
            } else {
                let rate = clean.reduce(0, +) / Double(clean.count) * 7
                value = String(format: "%.1f", locale: AppLanguage.activeLocale, rate)
                let half = shown.count / 2
                let early = shown.prefix(half).compactMap { $0 }
                let late = shown.suffix(from: half).compactMap { $0 }
                let earlyRate = early.reduce(0, +) / Double(max(1, early.count))
                let lateRate = late.reduce(0, +) / Double(max(1, late.count))
                let movement = (lateRate - earlyRate) * 7
                let flat = abs(movement) < signal.threshold
                delta = flat ? "about the same" : (movement > 0 ? "+" : "−") + String(format: "%.1f a week".noopLocalized, locale: AppLanguage.activeLocale, abs(movement))
            }
        } else {
            value = Self.format(last, signal: signal)
            let movement = (last ?? 0) - (first ?? last ?? 0)
            if clean.count < 2 {
                delta = String(localized: "\(clean.count) recorded values")
            } else if movement == 0 {
                delta = String(localized: "unchanged")
            } else {
                let amount: String
                if signal.hours {
                    amount = String(localized: "\(Int((abs(movement) * 60).rounded())) min")
                } else {
                    amount = Self.format(abs(movement), signal: signal)
                }
                delta = (movement > 0 ? "+" : "−") + amount
            }
        }

        return NoopInstrumentSnapshot(
            signal: signal,
            value: value,
            unit: signal.hours ? "" : signal.key == "weight" ? UnitFormatter.massUnit(UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric) : signal.behavior ? "days a week" : signal.unit,
            delta: delta,
            points: Self.sparkPoints(shown, interpolate: isPrototype)
        )
    }

    private func tail(_ values: [Double?], count: Int) -> [Double?] {
        Array(values.suffix(min(count, values.count))).map { $0.flatMap { $0.isFinite ? $0 : nil } }
    }

    private static func hash(_ value: Int) -> Double {
        let raw = sin(Double(value) * 127.1 + 311.7) * 43_758.5453
        return raw - floor(raw)
    }

    static func axisLabel(_ value: Double, key: String) -> String {
        guard let signal = prototype.signal(key: key) else { return value.formatted() }
        return format(value, signal: signal)
    }
    // Axis positions can fall between whole-unit readings. Keep that precision on the grid,
    // while selected readings and records retain the metric's established display precision.
    static func chartTickLabel(_ value: Double, key: String) -> String {
        guard let signal = prototype.signal(key: key) else { return value.formatted() }
        if signal.big || signal.hours || key == "weight" { return format(value, signal: signal) }
        return value.formatted(.number.precision(.fractionLength(0...max(1, signal.decimals))))
    }
    private static func format(_ value: Double?, signal: NoopInstrumentSignal) -> String {
        guard let value, value.isFinite else { return "—" }
        if signal.key == "weight" {
            let system = UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric
            return decimal(system == .imperial ? UnitFormatter.kgToPounds(value) : value, places: 1)
        }
        if signal.big {
            return integerFormatter.string(from: NSNumber(value: value.rounded())) ?? String(format: "%.0f", locale: AppLanguage.activeLocale, value)
        }
        if signal.hours {
            guard value >= 0, value < Double(Int.max / 60) else { return "—" }
            let minutes = Int((value * 60).rounded())
            return NoopDurationText.short(minutes: minutes, padMinutes: true, showZeroHours: true)
        }
        return String(format: "%.*f", locale: AppLanguage.activeLocale, signal.decimals, value)
    }

    private static let integerFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    private static func sparkPoints(_ values: [Double?], interpolate: Bool) -> [CGPoint?] {
        let step = values.count > 46 ? Int(ceil(Double(values.count) / 46.0)) : 1
        // Keep every measured day in Release, even at subpixel spacing. Sampling could skip an
        // unmeasured day and falsely join the two adjacent readings in a tiny sparkline.
        let sampled: [Double?] = interpolate
            ? values.enumerated().filter { $0.offset.isMultiple(of: step) }.map(\.element)
            : values
        var chartValues = sampled
        if interpolate {
            var previous: Double?
            for index in chartValues.indices {
                if let value = chartValues[index] {
                    previous = value
                } else {
                    var nextIndex = index
                    while nextIndex < chartValues.count, chartValues[nextIndex] == nil { nextIndex += 1 }
                    let next = nextIndex < chartValues.count ? chartValues[nextIndex] : previous
                    chartValues[index] = previous == nil ? next : next == nil ? previous : ((previous ?? 0) + (next ?? 0)) / 2
                }
            }
        }
        let clean = chartValues.compactMap { $0 }
        guard !clean.isEmpty else { return [] }
        let low = clean.min() ?? 0
        let high = clean.max() ?? low + 1
        let span = high - low == 0 ? 1 : high - low
        return chartValues.enumerated().map { index, value in
            value.map {
                let x = CGFloat(index) / CGFloat(max(1, chartValues.count - 1)) * 86
                let y = 26 - CGFloat(($0 - low) / span) * 20 - 3
                return CGPoint(x: x, y: y)
            }
        }
    }
}

@MainActor
extension NoopInstrumentData {
    static func load(from repo: Repository) async -> NoopInstrumentData {
        typealias DaySeries = [String: Double]

        var otherSources: [String: [String: String]] = [:]
        var hadReadFailure = false
        func resolved(_ key: String, source: String = Repository.whoopSource) async -> DaySeries {
            let result = await repo.resolvedSeries(
                key: key,
                source: source,
                days: 4_000,
                fullHistory: true
            )
            hadReadFailure = hadReadFailure || result.readFailed
            otherSources[key] = Dictionary(result.points.map { ($0.day, NoopTrendDailyHistory.sourceLabel($0.source)) }, uniquingKeysWith: { _, last in last })
            return Dictionary(result.values.map { ($0.day, $0.value) }, uniquingKeysWith: { _, latest in latest })
        }

        var bySignal: [String: DaySeries] = [:]
        let trendPayload = await NoopTrendDailyHistory.loadWithSources(from: repo)
        let trendDaily = trendPayload.values
        hadReadFailure = hadReadFailure || trendPayload.readFailed
        var sourceNames = trendPayload.sources
        sourceNames["sleep"] = sourceNames["sleep_total_min"]
        bySignal["rhr"] = trendDaily["rhr"]
        bySignal["hrv"] = trendDaily["hrv"]
        bySignal["breath"] = await resolved("resp_rate")
        let skinTemperature = await resolved("skin_temp")
        // The Act 9 signal is explicitly a deviation "from your own". WHOOP CSV imports carry
        // absolute wrist temperature under the same legacy key, so those values stay absent here
        // rather than being mislabeled as deviations.
        bySignal["temp"] = skinTemperature.filter { !VitalBands.isAbsoluteSkinTemp($0.value) }
        // Stored in °C; a Fahrenheit reader sees the deviation in °F (a difference: ×9/5, no +32).
        let defaults = UserDefaults.standard
        let fahrenheit = UnitPrefs.resolveTemperature(
            system: UnitSystem(rawValue: defaults.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric,
            override: defaults.string(forKey: UnitPrefs.temperatureKey) ?? "") == .fahrenheit
        if fahrenheit { bySignal["temp"] = bySignal["temp"]?.mapValues(UnitFormatter.celsiusDeltaToFahrenheit) }
        bySignal["spo2"] = await resolved("spo2")
        bySignal["recovery"] = await resolved("recovery")
        let strapSteps = await resolved("steps")
        let appleSteps = await resolved("steps", source: Repository.appleHealthSource)
        // The product's default step source is Apple Health, but a measured strap total is still
        // a real signal and fills days Apple does not carry.
        bySignal["steps"] = strapSteps.merging(appleSteps) { _, apple in apple }
        bySignal["load"] = await resolved("strain")
        bySignal["cap"] = trendDaily["cap"]
        bySignal["age"] = await resolved("body_age")
        // One weight from every source, the newest of each day, each day naming its source.
        let weights = await NoopBodySeries.daily(.weight, repo: repo)
        bySignal["weight"] = Dictionary(weights.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
        otherSources["weight"] = Dictionary(weights.map { ($0.day, $0.source) }, uniquingKeysWith: { _, last in last })

        let sleepMinutes = trendDaily["sleep_total_min"] ?? [:]
        let deepMinutes = await resolved("sleep_deep_min")
        let remMinutes = await resolved("sleep_rem_min")
        bySignal["sleep"] = sleepMinutes.mapValues { $0 / 60.0 }
        bySignal["deep"] = ratioSeries(part: deepMinutes, total: sleepMinutes)
        bySignal["rem"] = ratioSeries(part: remMinutes, total: sleepMinutes)

        let sleepSessions = await repo.allSleepSessions(days: 4_000)
        bySignal["reg"] = bedtimeDriftSeries(sessions: sleepSessions)

        // The persisted `stress` metric is a 0...3 daily score (or /100 from Xiaomi), while this
        // design asks for measured stress MINUTES. Those quantities are not interchangeable, so the
        // row remains absent until a genuine minutes series exists.

        let journal = await repo.journalEntries(days: 4_000)
        let numericJournal = await repo.numericJournalSeries()

        let behaviorRules: [(key: String, matches: (String) -> Bool)] = [
            ("b_drink", { exactTimeQuestion($0, tokens: ["after 20", "after 8 pm", "after 8pm"]) && alcoholQuestion($0) }),
            ("b_caff", { exactTimeQuestion($0, tokens: ["after 14", "after 2 pm", "after 2pm"]) && caffeineQuestion($0) }),
            ("b_late", { normalized($0).contains("late meal") || normalized($0).contains("eat close to bedtime") }),
            ("b_screen", { normalized($0).contains("screen past midnight") || normalized($0).contains("screen after midnight") }),
            ("b_hard", {
                let value = normalized($0)
                return value.contains("hard session") || value.contains("hard workout") || value.contains("strenuous session")
            })
        ]

        var knownBehaviorDays: [String: Set<String>] = [:]
        var yesBehaviorDays: [String: Set<String>] = [:]
        for rule in behaviorRules {
            let matching = journal.filter { rule.matches($0.question) }
            if !matching.isEmpty {
                knownBehaviorDays[rule.key] = Set(matching.map(\.day))
                yesBehaviorDays[rule.key] = Set(matching.filter(\.answeredYes).map(\.day))
            }
        }

        var allDays = Set(bySignal.values.flatMap(\.keys))
        allDays.formUnion(journal.map(\.day))
        let today = Repository.localDayKey(Date())
        allDays = Set(allDays.filter { $0 <= today && HistoryDateWindow.date(dayKey: $0) != nil })
        if !allDays.isEmpty { allDays.insert(today) }
        let dayKeys = continuousDays(from: allDays)
        guard !dayKeys.isEmpty else { return .init(dayKeys: [], values: [:], drinkDoses: [], hadReadFailure: hadReadFailure) }

        var aligned: [String: [Double?]] = [:]
        for signal in Self.prototype.signals {
            let series = bySignal[signal.key] ?? [:]
            aligned[signal.key] = dayKeys.map { series[$0] }
        }

        for rule in behaviorRules {
            guard let knownDays = knownBehaviorDays[rule.key] else { continue }
            let yesDays = yesBehaviorDays[rule.key] ?? []
            aligned[rule.key] = dayKeys.map { day in
                guard knownDays.contains(day) else { return nil }
                return yesDays.contains(day) ? 1.0 : 0.0
            }
        }

        if let steps = bySignal["steps"], !steps.isEmpty {
            aligned["b_walk"] = dayKeys.map { day in
                steps[day].map { $0 >= 8_000 ? 1.0 : 0.0 }
            }
        }

        // Dose is genuinely "per drink", so a numeric alcohol item is usable even when the
        // journal wording does not establish the Act 9 ranking row's stricter after-20:00 claim.
        var alcoholDoseByDay: [String: Double] = [:]
        for (question, series) in numericJournal where alcoholQuestion(question) {
            for (day, dose) in series { alcoholDoseByDay[day] = max(alcoholDoseByDay[day] ?? 0, dose) }
        }
        for entry in journal where entry.answeredYes && alcoholQuestion(entry.question) {
            if alcoholDoseByDay[entry.day] == nil { alcoholDoseByDay[entry.day] = 1 }
        }
        let knownAlcoholDays = Set(journal.lazy.filter { alcoholQuestion($0.question) }.map(\.day))
        let doses: [Double?] = dayKeys.map { day in
            guard knownAlcoholDays.contains(day) else { return nil }
            return alcoholDoseByDay[day] ?? 0
        }

        for (key, sourceKey) in [("breath", "resp_rate"), ("spo2", "spo2"), ("recovery", "recovery"), ("weight", "weight"), ("age", "body_age"), ("temp", "skin_temp")] {
            sourceNames[key] = otherSources[sourceKey]
        }
        var assessments: [String: NoopInstrumentAssessment] = [:]
        let readings = BodyVitalSigns.readings(sourceRows: repo.vitalMetricRows, temperatureUnit: .celsius)
        for reading in readings {
            guard let day = reading.day, let value = reading.value, value.isFinite,
                  reading.caveat == nil, reading.banding.band != .noData else { continue }
            let key = reading.key == "resp" ? "breath" : reading.key
            let range: ClosedRange<Double>?
            if reading.banding.basis == .personal, let personal = reading.personal, personal.trusted {
                let width = Baselines.sigma(personal) * VitalBands.sigmaK
                range = (personal.baseline - width)...(personal.baseline + width)
            } else { range = nil }
            assessments[key] = .init(day: day, value: value,
                                     label: reading.banding.basis == .personal
                                        ? (reading.banding.band == .outOfRange ? "Off personal range" : "Within personal range")
                                        : (reading.banding.band == .outOfRange ? "Outside typical range" : "Within typical range"),
                                     outside: reading.banding.band == .outOfRange, personalRange: range)
        }
        let toF = UnitFormatter.celsiusDeltaToFahrenheit
        if fahrenheit, let temp = assessments["temp"] {
            assessments["temp"] = .init(day: temp.day, value: toF(temp.value), label: temp.label, outside: temp.outside,
                                        personalRange: temp.personalRange.map { toF($0.lowerBound)...toF($0.upperBound) },
                                        rangeCaption: temp.rangeCaption)
        }
        let signals = fahrenheit ? prototype.signals.map { signal in
            guard signal.key == "temp" else { return signal }
            return NoopInstrumentSignal(key: signal.key, name: signal.name, group: signal.group, unit: "°F from your own",
                                        decimals: signal.decimals, better: signal.better, threshold: toF(signal.threshold),
                                        hours: signal.hours, big: signal.big, behavior: signal.behavior)
        } : nil
        return NoopInstrumentData(dayKeys: dayKeys, values: aligned, drinkDoses: doses, signals: signals, sourceNames: sourceNames, hadReadFailure: hadReadFailure, assessments: assessments)
    }

    static func ratioSeries(part: [String: Double], total: [String: Double]) -> [String: Double] {
        var result: [String: Double] = [:]
        for (day, partValue) in part {
            guard let totalValue = total[day], totalValue > 0 else { continue }
            result[day] = partValue / totalValue * 100
        }
        return result
    }

    static func bedtimeDriftSeries(sessions: [CachedSleepSession]) -> [String: Double] {
        let calendar = Calendar.current
        var longestByWakeDay: [String: CachedSleepSession] = [:]
        for session in sessions where session.endTs > session.effectiveStartTs {
            let wakeDay = dayKey(for: session.endTs, calendar: calendar)
            let duration = session.endTs - session.effectiveStartTs
            if let current = longestByWakeDay[wakeDay], current.endTs - current.effectiveStartTs >= duration {
                continue
            }
            longestByWakeDay[wakeDay] = session
        }

        let starts: [(day: String, minute: Double)] = longestByWakeDay.map { day, session in
            let date = Date(timeIntervalSince1970: TimeInterval(session.effectiveStartTs))
            let components = calendar.dateComponents([.hour, .minute, .second], from: date)
            let minute = Double((components.hour ?? 0) * 60 + (components.minute ?? 0))
                + Double(components.second ?? 0) / 60
            return (day, minute)
        }
        guard !starts.isEmpty else { return [:] }

        let turn = 2 * Double.pi
        let sine = starts.reduce(0.0) { $0 + sin($1.minute / 1_440 * turn) }
        let cosine = starts.reduce(0.0) { $0 + cos($1.minute / 1_440 * turn) }
        var angle = atan2(sine, cosine)
        if angle < 0 { angle += turn }
        let anchorMinute = angle / turn * 1_440

        return Dictionary(uniqueKeysWithValues: starts.map { item in
            let direct = abs(item.minute - anchorMinute)
            return (item.day, min(direct, 1_440 - direct))
        })
    }

    static func continuousDays(from rawDays: Set<String>) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parsed = rawDays.compactMap { day -> Date? in
            let parts = day.split(separator: "-")
            guard parts.count == 3,
                  let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
            return calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        guard let first = parsed.min() else { return [] }
        let last = min(parsed.max() ?? Date(), calendar.startOfDay(for: Date()))
        guard first <= last else { return [] }

        var result: [String] = []
        var cursor = first
        while cursor <= last {
            let components = calendar.dateComponents([.year, .month, .day], from: cursor)
            if let year = components.year, let month = components.month, let day = components.day {
                result.append(String(format: "%04d-%02d-%02d", year, month, day))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return result
    }

    static func dayKey(for timestamp: Int, calendar: Calendar) -> String {
        let components = calendar.dateComponents(
            [.year, .month, .day],
            from: Date(timeIntervalSince1970: TimeInterval(timestamp))
        )
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .replacingOccurrences(of: ":", with: "")
    }

    static func exactTimeQuestion(_ value: String, tokens: [String]) -> Bool {
        let value = normalized(value)
        return tokens.contains { value.contains($0.replacingOccurrences(of: ":", with: "")) }
    }

    static func alcoholQuestion(_ value: String) -> Bool {
        let value = normalized(value)
        return value.contains("alcohol") || value.contains("drink")
    }

    static func caffeineQuestion(_ value: String) -> Bool {
        normalized(value).contains("caffeine")
    }
}

extension NoopInstrumentData {
    func axisLabels(for range: NoopInstrumentRange) -> [String] {
        let dates = Array(historyDates.suffix(range.dayCount(total: historyCount)))
        guard !dates.isEmpty else { return ["", "", "", ""] }
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("d MMM")
        return [0, dates.count / 3, dates.count * 2 / 3, dates.count - 1].map { i in
            dates[i].map { f.string(from: $0) } ?? ""
        }
    }

    static let lagWords = ["same night", "next morning", "two days on"]

    func comparison(firstKey: String, secondKey: String, shift: Int, range: NoopInstrumentRange) -> NoopInstrumentComparisonModel {
        let first = signal(key: firstKey) ?? signals.first(where: { $0.key == "hrv" })!
        let second = signal(key: secondKey) ?? signals.first(where: { $0.key == "reg" })!
        let safeShift = min(2, max(0, shift))
        let window = range.dayCount(total: historyCount)
        let firstRaw = tail(values[first.key] ?? [], count: window)
        let secondRaw = tail(values[second.key] ?? [], count: window)
        let fit = correlation(first: firstRaw, second: secondRaw, lag: safeShift)
        let clears = abs(fit.coefficient) >= 0.28 && fit.count >= 21
        let strength = abs(fit.coefficient) >= 0.6
            ? String(localized: "They move together.")
            : abs(fit.coefficient) >= 0.4
                ? String(localized: "They move together, loosely.")
                : abs(fit.coefficient) >= 0.28 ? "A weak relationship." : "No relationship worth drawing."
        let shiftPhrase = safeShift == 0 ? "" : String(localized: ", with \(Self.midSentence(second.name)) read \(safeShift) days later")
        let fitRead = clears
            ? String(localized: "\(strength) \(first.name.noopLocalized) and \(Self.midSentence(second.name))\(shiftPhrase). That is a tendency across \(fit.count) nights, not a rule about any one of them.")
            : String(localized: "At this length and this shift the two do not track each other closely enough to draw a line through. Aura leaves it off rather than drawing something faint and letting you read meaning into it.")

        let options = (0...2).map { lag -> NoopInstrumentShiftOption in
            let result = correlation(first: firstRaw, second: secondRaw, lag: lag)
            return .init(
                lag: lag,
                label: lag == 0 ? String(localized: "same day") : lag == 1 ? String(localized: "+1 day") : String(localized: "+2 days"),
                coefficient: !isPrototype && result.count == 0
                    ? "—" : Self.signed(result.coefficient, amount: Self.decimal(abs(result.coefficient), places: 2)),
                selected: lag == safeShift
            )
        }
        let best = (0...2)
            .map { correlation(first: firstRaw, second: secondRaw, lag: $0) }
            .max { abs($0.coefficient) < abs($1.coefficient) } ?? .init(coefficient: 0, count: 0, lag: 0)
        let bestName = best.lag == 0 ? String(localized: "same day") : String(localized: "+\(best.lag) days")
        let shiftRead: String
        if !isPrototype && best.count == 0 {
            shiftRead = "No paired readings are available for this window yet. A day shift cannot be compared."
        } else if isPrototype {
            shiftRead = best.lag == 0
                ? String(localized: "Shifting does not improve it: whatever these two share, they share it on the same day.")
                : String(localized: "Reading \(Self.midSentence(second.name)) \(best.lag) days later fits better than reading them together — the effect arrives after the day it was caused on, which is exactly what the lag treatment on the effects screen is for.")
        } else {
            shiftRead = best.lag == 0
                ? String(localized: "The strongest observed association is on the same day. This does not establish cause.")
                : String(localized: "The observed association is strongest when \(Self.midSentence(second.name)) is read \(best.lag) days later. Timing alone does not establish cause.")
        }

        // Dated, aligned values for the chart: B is read `safeShift` days later than A.
        let days: [Date] = {
            let keys = Array(dayKeys.suffix(firstRaw.count))
            if !isPrototype, keys.count == firstRaw.count, let dated = Optional(keys.compactMap(Repository.dayKeyDate)),
               dated.count == keys.count { return dated }
            let today = Calendar.current.startOfDay(for: Date())
            return (0..<firstRaw.count).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: today) }
        }()
        let shiftedSecond: [Double?] = (0..<secondRaw.count).map { i in i + safeShift < secondRaw.count ? secondRaw[i + safeShift] : nil }

        var model = NoopInstrumentComparisonModel(
            first: first,
            second: second,
            worn: fit.count,
            axis: axisLabels(for: range),
            secondLegend: second.name + (safeShift == 0 ? "" : String(localized: " · shifted \(safeShift) days")),
            fitCount: fit.count,
            fitCoefficient: !isPrototype && fit.count == 0
                ? "—" : Self.signed(fit.coefficient, amount: Self.decimal(abs(fit.coefficient), places: 2)),
            clears: clears,
            fitRead: fitRead,
            shifts: options,
            bestLabel: !isPrototype && best.count == 0 ? String(localized: "no paired readings") : String(localized: "strongest observed at \(bestName)"),
            shiftRead: shiftRead
        )
        model.days = days
        model.firstValues = firstRaw
        model.secondValues = shiftedSecond
        model.headline = Self.headline(first: first, second: second, a: firstRaw, b: shiftedSecond, shift: safeShift)
        model.format = { signal, value in Self.format(value, signal: signal) }
        return model
    }

    /// "On days with more X, Y was about N higher (14 of 20 times)": A's days split at its median, B
    /// compared between the halves; for a logged habit, days with it against days without.
    static func headline(first: NoopInstrumentSignal, second: NoopInstrumentSignal, a: [Double?], b: [Double?], shift: Int) -> String? {
        let pairs = zip(a, b).compactMap { x, y -> (Double, Double)? in
            guard let x, let y else { return nil }
            return (x, y)
        }
        guard pairs.count >= 10 else { return nil }
        let split: Double
        if first.behavior { split = 0.5 } else {
            let sorted = pairs.map(\.0).sorted()
            split = sorted[sorted.count / 2]
        }
        let high = pairs.filter { $0.0 >= split }, low = pairs.filter { $0.0 < split }
        guard high.count >= 4, low.count >= 4 else { return nil }
        let mean = { (xs: [(Double, Double)]) in xs.map(\.1).reduce(0, +) / Double(xs.count) }
        let diff = mean(high) - mean(low)
        let bMedian = pairs.map(\.1).sorted()[pairs.count / 2]
        let agree = high.filter { diff >= 0 ? $0.1 >= bMedian : $0.1 < bMedian }.count
        let when = shift == 0 ? String(localized: "the same day") : shift == 1 ? String(localized: "the next day") : String(localized: "two days later")
        let aWords = first.behavior ? String(localized: "On days with \(Self.midSentence(first.name))")
                                    : String(localized: "On days with higher \(Self.midSentence(first.name))")
        let amount = format(abs(diff), signal: second)
        if abs(diff) < max(second.threshold, 1e-9) * 0.5 || amount == format(0, signal: second) {
            return String(localized: "\(aWords), \(Self.midSentence(second.name)) \(when) was about the same (\(pairs.count) paired days).")
        }
        let measured = amount + (second.unit.isEmpty ? "" : " " + second.unit.noopLocalized)
        return diff >= 0
            ? String(localized: "\(aWords), \(Self.midSentence(second.name)) \(when) was about \(measured) higher (\(agree) of \(high.count) times).")
            : String(localized: "\(aWords), \(Self.midSentence(second.name)) \(when) was about \(measured) lower (\(agree) of \(high.count) times).")
    }

    func trailingWeeklyRate(_ values: [Double?]) -> [Double?] {
        values.indices.map { index in
            let lower = max(0, index - 6)
            let window = values[lower...index].compactMap { $0 }
            return window.isEmpty ? nil : window.reduce(0, +) / Double(window.count) * 7
        }
    }

    func firstAndLast(_ values: [Double?]) -> (first: Double?, last: Double?) {
        (values.compactMap { $0 }.first, values.compactMap { $0 }.last)
    }
    struct ChartScale {
        let low: Double
        let span: Double
        let count: Int
        let width: CGFloat
        let height: CGFloat
        let padding: CGFloat

        func point(value: Double, index: Int) -> CGPoint {
            let x = CGFloat(index) / CGFloat(max(1, count - 1)) * width
            let y = height - CGFloat((value - low) / span) * (height - padding * 2) - padding
            return CGPoint(x: x, y: y)
        }
    }
    func regression(values: [Double], scale: ChartScale) -> (start: CGPoint, end: CGPoint)? {
        guard !values.isEmpty else { return nil }
        var sumX = 0.0, sumY = 0.0, sumXX = 0.0, sumXY = 0.0
        for (index, value) in values.enumerated() {
            let x = Double(index)
            sumX += x
            sumY += value
            sumXX += x * x
            sumXY += x * value
        }
        let count = Double(values.count)
        let denominator = count * sumXX - sumX * sumX
        let slope = (count * sumXY - sumX * sumY) / (denominator == 0 ? 1 : denominator)
        let intercept = (sumY - slope * sumX) / count
        return (
            scale.point(value: intercept, index: 0),
            scale.point(value: intercept + slope * Double(values.count - 1), index: values.count - 1)
        )
    }

    func correlation(first: [Double?], second: [Double?], lag: Int) -> NoopInstrumentCorrelation {
        if !isPrototype {
            let count = min(dayKeys.count, min(first.count, second.count))
            guard lag >= 0, count > lag else {
                return .init(coefficient: 0, count: 0, lag: lag)
            }
            let keys = Array(dayKeys.suffix(count))
            let firstValues = Array(first.suffix(count))
            let secondValues = Array(second.suffix(count))
            let firstSeries = zip(keys, firstValues).compactMap { day, value in
                value.map { (day: day, value: $0) }
            }
            let secondSeries = zip(keys, secondValues).compactMap { day, value in
                value.map { (day: day, value: $0) }
            }
            let pairedCount = (0..<(count - lag)).reduce(into: 0) { result, index in
                if firstValues[index] != nil, secondValues[index + lag] != nil { result += 1 }
            }
            let result = CorrelationEngine.lagged(x: firstSeries, y: secondSeries, lagDays: lag)
            return .init(coefficient: result?.r ?? 0, count: result?.n ?? pairedCount, lag: lag)
        }

        var count = 0
        var sumA = 0.0, sumB = 0.0, sumAA = 0.0, sumBB = 0.0, sumAB = 0.0
        guard lag >= 0, first.count > lag else { return .init(coefficient: 0, count: 0, lag: lag) }
        for index in 0..<(first.count - lag) {
            guard let a = first[index], let b = second[index + lag] else { continue }
            count += 1
            sumA += a
            sumB += b
            sumAA += a * a
            sumBB += b * b
            sumAB += a * b
        }
        guard count >= 8 else { return .init(coefficient: 0, count: count, lag: lag) }
        let n = Double(count)
        let covariance = sumAB / n - (sumA / n) * (sumB / n)
        let varianceA = sumAA / n - pow(sumA / n, 2)
        let varianceB = sumBB / n - pow(sumB / n, 2)
        guard varianceA > 0, varianceB > 0 else { return .init(coefficient: 0, count: count, lag: lag) }
        return .init(coefficient: covariance / sqrt(varianceA * varianceB), count: count, lag: lag)
    }

    func bestLag(first: [Double?], second: [Double?]) -> NoopInstrumentCorrelation {
        (0...2)
            .map { correlation(first: first, second: second, lag: $0) }
            .max { abs($0.coefficient) < abs($1.coefficient) }
            ?? .init(coefficient: 0, count: 0, lag: 0)
    }

    /// Where the latest value sits against the wearer's own last 30 days, for metrics with no trusted
    /// vital assessment: mean ± 1 SD of at least fourteen recorded days, the band the chart already
    /// shades. Worded as position, never as healthy or poor, and never tints the line amber.
    static func observedRange(_ series: DatedChartSeries, through end: Date?, decimals: Int) -> NoopInstrumentAssessment? {
        let calendar = Calendar.current
        guard let end,
              let latest = series.samples.last(where: { $0.date <= end && $0.value != nil }),
              let value = latest.value, calendar.isDate(latest.date, inSameDayAs: end),
              let start = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: end)) else { return nil }
        let values = series.samples.filter { $0.date >= start && $0.date <= end }.compactMap(\.value)
        guard values.count >= 14 else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        let sd = (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count - 1)).squareRoot()
        guard mean.isFinite, sd.isFinite else { return nil }
        // Rounded to the signal's own precision, so a whole-number pulse reads 54–60, not 54–59.6.
        let scale = pow(10, Double(decimals))
        let range = ((mean - sd) * scale).rounded() / scale...((mean + sd) * scale).rounded() / scale
        let label = value > range.upperBound ? "Above your usual" : value < range.lowerBound ? "Below your usual" : "Within your usual"
        return .init(day: Repository.localDayKey(latest.date), value: value, label: label, outside: false,
                     personalRange: range, rangeCaption: "Last 30 days")
    }

    /// A signal's name inside a sentence: lowered unless it starts with an acronym ("HRV"). German keeps
    /// the capital, because every German noun has one.
    static func midSentence(_ name: String) -> String {
        let n = name.noopLocalized
        if (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("de") { return n }
        let w = n.split(separator: " ").first.map(String.init) ?? n
        return w.count > 1 && w.dropFirst().first?.isUppercase == true ? n : n.prefix(1).lowercased() + n.dropFirst()
    }

    static func signed(_ value: Double, amount: String) -> String {
        (value > 0 ? "+" : "−") + amount
    }

    static func decimal(_ value: Double, places: Int) -> String {
        String(format: "%.*f", locale: AppLanguage.activeLocale, places, value)
    }
}
#endif
