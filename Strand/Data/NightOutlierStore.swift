import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Unusual nights: what Aura knows took place around each night
//
// Shapes the logs, journal answers, nights and daily rows into `NightEvidence` for the measure sheets, and keeps
// the wearer's answers ("That fits" / "Not that") on the phone for good. The rules (the evening window, late,
// hard, warm) are `NightOutliers`, `PersonalInsights` and `LogTimeline`'s own; nothing is judged here.

enum NightOutlierStore {
    static let answersKey = "noop.night-answers.v1"
    /// How far back the evidence reaches: a year's chart and the 30 days its first normal needs.
    static let windowDays = 400

    /// The overnight measure behind a sheet id, own ("hrv") or catalogue ("my-whoop:hrv"); nil for anything that is
    /// not one night's reading (daytime HRV, stress, Charge, blood markers).
    static func measure(for id: String) -> NightMeasure? {
        let key = id.split(separator: ":").last.map(String.init) ?? id
        switch key {
        case "hrv": return .hrv
        case "rhr": return .restingPulse
        case "resp", "resp_rate": return .breathing
        case "temp", "skin_temp": return .skinTemp
        case "spo2": return .bloodOxygen
        case "asleep", "sleep_total_min": return .asleep
        case "deep", "sleep_deep_min": return .deep
        case "rem", "sleep_rem_min": return .rem
        case "efficiency", "sleep_efficiency": return .efficiency
        case "wakes": return .wakes
        default: return nil
        }
    }

    /// The wearer's own links for a sheet, from the findings it already shows: each habit's signed effect size.
    static func links(_ findings: [PersonalInsight]) -> [NightCause: Double] {
        var out: [NightCause: Double] = [:]
        for f in findings {
            guard let cause = cause(insightInput: f.input) else { continue }
            out[cause] = (f.delta < 0 ? -1 : 1) * abs(f.cohensD)
        }
        return out
    }

    /// The insight habit a cause is called in `PersonalInsightsStore`.
    private static func cause(insightInput name: String) -> NightCause? {
        switch name {
        case "Late bedtime": return .lateBedtime
        case "Late caffeine": return .lateCaffeine
        case "Last meal within 3 hours of bed": return .lateMeal
        case "Hard training day": return .hardDay
        default: return LogCatalog.items.first { $0.name == name }.flatMap { cause(item: $0.id) }
        }
    }

    /// The cause a log item stands for on its own, whatever its time.
    static func cause(item: String) -> NightCause? {
        switch item {
        case "alcohol": return .alcohol
        case "lateMeal": return .lateMeal
        case "lateCaffeine": return .lateCaffeine
        case PersonalInsightsStore.travelItem: return .travel
        default: return PersonalInsightsStore.sickItems.contains(item) ? .illness : nil
        }
    }

    // MARK: Answers

    static func answers(defaults: UserDefaults = .standard) -> [String: NightAnswer] {
        guard let data = defaults.data(forKey: answersKey) else { return [:] }
        return (try? JSONDecoder().decode([String: NightAnswer].self, from: data)) ?? [:]
    }

    /// Saves one night's answer; only a tap calls it. Answers are never removed.
    static func save(_ answer: NightAnswer, wakeDay: String, defaults: UserDefaults = .standard) {
        var all = answers(defaults: defaults)
        all[wakeDay] = answer
        if let data = try? JSONEncoder().encode(all) { defaults.setIfChanged(data, forKey: answersKey) }
    }

    // MARK: Pure shaping (unit-tested)

    /// Logged events and journal answers as causes. Caffeine counts by the app's own late rule; the last meal by
    /// `PersonalInsights.lateLastMeal` against that evening's bedtime.
    static func events(logs: [LogEntryRow], journal: [JournalEntry], bedtimes: [String: Int],
                       routine: (bedtime: Int, wake: Int), calendar: Calendar = .current) -> [NightEvidence.Event] {
        func minute(_ ts: Int) -> Int {
            let c = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        var out: [NightEvidence.Event] = []
        var lastMeal: [String: Int] = [:]
        for row in logs where row.answer != false {
            if let c = cause(item: row.item) {
                out.append(.init(cause: c, day: row.day, time: row.start))
            } else if LogCatalog.caffeineItems.contains(row.item), let t = row.start,
                      LogTimeline.isLateCaffeine(minute: minute(t), bedtime: routine.bedtime, wake: routine.wake) {
                out.append(.init(cause: .lateCaffeine, day: row.day, time: t))
            } else if row.item == "meal" || row.item == FoodLog.item, let t = row.start {
                lastMeal[row.day] = max(lastMeal[row.day] ?? 0, t)
            }
        }
        if let late = PersonalInsights.lateLastMeal(lastMealTs: lastMeal, bedTs: bedtimes)?.with {
            out += late.compactMap { day in lastMeal[day].map { .init(cause: .lateMeal, day: day, time: $0) } }
        }
        for e in journal where e.answeredYes {
            if let id = LogCatalog.item(forQuestion: e.question)?.id, let c = cause(item: id) {
                out.append(.init(cause: c, day: e.day))
            }
        }
        return out
    }

    /// Wake days whose skin temperature deviation sat above its own normal.
    static func warmNights(_ days: [DailyMetric]) -> Set<String> {
        let rows = days.compactMap { d -> (day: String, date: Date, value: Double)? in
            guard let v = d.skinTempDevC, !VitalBands.isAbsoluteSkinTemp(v), let date = Repository.dayKeyDate(d.day) else { return nil }
            return (d.day, date, v)
        }.sorted { $0.date < $1.date }
        let normals = PersonalNormal.rolling(dates: rows.map(\.date), values: rows.map(\.value))
        return Set(zip(rows, normals).compactMap { row, n in n.map { row.value > $0.high } == true ? row.day : nil })
    }
}

extension Repository {
    /// Everything `NightOutliers.happened` reads, over the last `NightOutlierStore.windowDays`. Read-only.
    func nightEvidence(now: Date = Date()) async -> NightEvidence {
        let days = NightOutlierStore.windowDays
        let today = Repository.localDayKey(now)
        let from = Repository.localDayKey(now.addingTimeInterval(-Double(days) * 86_400))
        let nights = await allSleepSessions(days: days)
        let journal = await journalEntries(days: days)
        let foodCaffeine = await foodDays(from: from, to: today).values.flatMap(LogBook.caffeineRows)
        let logs = await logEntries(from: from, to: today) + foodCaffeine
        let routine = await usualRoutine()
        let bedtimes = PersonalInsightsStore.bedtimes(nights)
        let cal = Calendar.current
        let minutes = bedtimes.mapValues { ts in
            let c = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        // A usual bedtime needs as many nights as the insights' own late-bedtime rule.
        let late = minutes.count >= 2 * PersonalInsights.minPairs ? PersonalInsights.bedtimeLateness(minutes) ?? [:] : [:]
        let window = self.days.filter { $0.day >= from }
        var strain: [String: Double] = [:]
        for d in window { if let v = d.strain, v > 0 { strain[d.day] = v } }
        return NightEvidence(
            events: NightOutlierStore.events(logs: logs, journal: journal, bedtimes: bedtimes, routine: routine),
            bedtimes: bedtimes, bedLateMin: late,
            hardDays: PersonalInsights.topThird(strain)?.with ?? [],
            warmNights: NightOutlierStore.warmNights(window),
            travelDays: Set(PersonalInsightsStore.tripDays(JetLagTrips.load())))
    }
}
