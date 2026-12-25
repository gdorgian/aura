import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Personal insights: what lines up with the wearer's own numbers
//
// Shapes the logs, nights and daily metrics into `PersonalInsights.find` inputs, runs it once a day and
// keeps the report on the phone. Svea, the measure sheets and Compare read the same stored report, so
// the app and Svea never disagree. All maths is in StrandAnalytics.
//
// Each finding carries the Svea data grants it needs as tags (the habit's and the outcome's), so a
// reader shows only what the wearer shared.

enum PersonalInsightsStore {
    /// v2: the adjusted engine's report (v1 held plain with/without findings).
    static let storageKey = "noop.personal-insights.v2"
    static let oldStorageKey = "noop.personal-insights.v1"
    /// How far back a run looks.
    static let windowDays = 365

    struct Stored: Codable {
        let day: String
        let report: InsightReport
        /// The newest day of data the run saw; a night that lands later the same day runs it again.
        var dataDay: String? = nil
        /// The log revision the run saw (`invalidate`); a log, food or journal write since runs it again.
        var revision: Int? = nil
        /// The nights the run saw (`metricsKey`); a corrected or reimported night runs it again.
        var metricsKey: String? = nil
    }

    static let revisionKey = "noop.personal-insights.revision"

    /// The log revision: every log, food and journal write and every backup merge moves it on.
    static func revision(defaults: UserDefaults = .standard) -> Int { defaults.integer(forKey: revisionKey) }

    /// Marks the stored report stale after a write it may have read.
    static func invalidate(defaults: UserDefaults = .standard) {
        defaults.set(revision(defaults: defaults) &+ 1, forKey: revisionKey)
    }

    /// A fingerprint of the nights' numbers the outcomes and the strain adjustment read: FNV-1a, so it is the same
    /// on every launch.
    static func metricsKey(_ days: [DailyMetric]) -> String {
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for d in days {
            let line = "\(d.day)|\(d.recovery ?? -1)|\(d.avgHrv ?? -1)|\(d.restingHr ?? -1)|\(d.deepMin ?? -1)|"
                + "\(d.remMin ?? -1)|\(d.totalSleepMin ?? -1)|\(d.strain ?? -1)|\(d.steps ?? -1);"
            for b in line.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3 }
        }
        return String(h, radix: 16)
    }

    /// Outcome ids, used by the measure sheets to pick their findings.
    enum Outcome: String, CaseIterable {
        case charge = "Charge", hrv = "HRV", restingPulse = "Resting pulse"
        case deep = "Deep sleep", rem = "REM sleep", total = "Total sleep"
    }

    static func load(defaults: UserDefaults = .standard) -> Stored? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }

    static func save(_ stored: Stored, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(stored) { defaults.set(data, forKey: storageKey) }
        defaults.removeIfPresent(forKey: oldStorageKey)
    }

    /// Findings the given grants allow: every tag must be granted.
    static func allowed(_ findings: [PersonalInsight], grants: Set<String>) -> [PersonalInsight] {
        findings.filter { Set($0.tags).isSubset(of: grants) }
    }

    // MARK: Pure shaping (unit-tested)

    /// Daily outcomes from the metrics rows, keyed by wake day.
    static func outcomes(days: [DailyMetric]) -> [InsightOutcome] {
        func series(_ value: (DailyMetric) -> Double?) -> [String: Double] {
            var out: [String: Double] = [:]
            for d in days { if let v = value(d), v.isFinite, v > 0 { out[d.day] = v } }
            return out
        }
        return [
            InsightOutcome(name: Outcome.charge.rawValue, unit: "", byDay: series { $0.recovery },
                           higherIsBetter: true, tags: [SveaDataGrant.vitals.rawValue]),
            InsightOutcome(name: Outcome.hrv.rawValue, unit: "ms", byDay: series { $0.avgHrv },
                           higherIsBetter: true, tags: [SveaDataGrant.vitals.rawValue]),
            InsightOutcome(name: Outcome.restingPulse.rawValue, unit: "bpm", byDay: series { $0.restingHr.map(Double.init) },
                           higherIsBetter: false, tags: [SveaDataGrant.vitals.rawValue]),
            InsightOutcome(name: Outcome.deep.rawValue, unit: "min", byDay: series { $0.deepMin },
                           higherIsBetter: true, tags: [SveaDataGrant.sleep.rawValue]),
            InsightOutcome(name: Outcome.rem.rawValue, unit: "min", byDay: series { $0.remMin },
                           higherIsBetter: true, tags: [SveaDataGrant.sleep.rawValue]),
            InsightOutcome(name: Outcome.total.rawValue, unit: "min", byDay: series { $0.totalSleepMin },
                           higherIsBetter: true, tags: [SveaDataGrant.sleep.rawValue]),
        ]
    }

    /// Symptoms as outcomes: on each day with an explicit answer, 100 when it was logged, else 0, so a
    /// finding reads as the share of days it showed up. Needs 20 answered days.
    static func symptomOutcomes(_ entries: [JournalEntry]) -> [InsightOutcome] {
        var byItem: [String: (name: String, sensitive: Bool, days: [String: Double])] = [:]
        for e in entries {
            guard let item = LogCatalog.item(forQuestion: e.question), LogCatalog.symptomItems.contains(item.id) else { continue }
            var row = byItem[item.id] ?? (item.name, CoachSensitiveJournalPolicy.isSensitive(label: item.name), [:])
            row.days[e.day] = e.answeredYes ? 100 : 0
            byItem[item.id] = row
        }
        return byItem.filter { $0.value.days.count >= 2 * PersonalInsights.minPairs }.map { id, row in
            InsightOutcome(name: row.name, unit: "%", byDay: row.days, higherIsBetter: false,
                           tags: [(row.sensitive ? SveaDataGrant.tender : SveaDataGrant.journal).rawValue],
                           excludable: !sickItems.contains(id))
        }
    }

    /// Per habit (named as `journalInputs` names it), the days answered with "Same as the day before".
    static func copiedDays(_ logs: [LogEntryRow]) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for r in logs where r.source == LogBook.Source.copy.rawValue {
            let name = LogCatalog.item(id: r.item)?.name ?? (r.item.hasPrefix("q:") ? String(r.item.dropFirst(2)) : r.item)
            out[name, default: []].insert(r.day)
        }
        return out
    }

    // MARK: Dose and timing

    /// Per day-log item: the day's total in its usual unit (a tap counts 1) and the hours from the day's
    /// last entry to that night's sleep onset. A day that mixes units is left out of the amount. Food,
    /// weight, mood, symptoms, the cycle log and the items that mark a day as left out are not doses.
    /// - `bedtimes`: evening day key → bedtime (unix seconds), as `bedtimes(_:)` gives.
    static func doseInputs(_ logs: [LogEntryRow], bedtimes: [String: Int]) -> [DoseInput] {
        let skip = Set(["food", "meal", "weight", "mood", FeltEnergy.item, "lateCaffeine", travelItem])
            .union(sickItems).union(LogCatalog.symptomItems).union(CycleLog.itemIds).union(DetoxLog.items)
        var byItem: [String: [LogEntryRow]] = [:]
        for r in logs where !skip.contains(r.item) { byItem[r.item, default: []].append(r) }
        return byItem.compactMap { item, rows in
            let yes = rows.filter { $0.answer != false }
            guard !yes.isEmpty else { return nil }
            let unitOf = { (r: LogEntryRow) in r.amount == nil ? "" : (r.unit ?? "") }
            // The unit most entries use; a tie goes to the first in alphabetical order.
            let unit = Dictionary(grouping: yes, by: unitOf)
                .max { $0.value.count != $1.value.count ? $0.value.count < $1.value.count : $0.key > $1.key }?.key ?? ""
            var amount: [String: Double] = [:], last: [String: Int] = [:]
            for (day, dayRows) in Dictionary(grouping: yes, by: \.day) {
                if dayRows.allSatisfy({ unitOf($0) == unit }) { amount[day] = dayRows.reduce(0) { $0 + LogBook.weight($1) } }
                if let t = dayRows.compactMap(\.start).max() { last[day] = t }
            }
            var hours: [String: Double] = [:]
            for (day, t) in last {
                guard let bed = bedtimes[day], bed >= t, bed - t <= 18 * 3600 else { continue }
                hours[day] = Double(bed - t) / 3600
            }
            let name = LogCatalog.items.first { $0.id == item }?.name ?? (item.hasPrefix("q:") ? String(item.dropFirst(2)) : item)
            let noDays = Set(rows.filter { $0.answer == false }.map(\.day)).subtracting(amount.keys)
            return DoseInput(name: name, amountByDay: amount, unit: unit, hoursBeforeBedByDay: hours, noDays: noDays,
                             tags: [(CoachSensitiveJournalPolicy.isSensitive(label: name) ? SveaDataGrant.tender
                                                                                       : SveaDataGrant.journal).rawValue])
        }
    }

    // MARK: Days left out

    /// A day with one of these, and the day after it, is on neither side of any comparison.
    static let sickItems: Set<String> = ["sick", "fever"]
    /// A day with this is on neither side.
    static let travelItem = "travelling"

    /// Days left out of every comparison: sick or fever days and the day after each, travelling days,
    /// and `tripDays` (the stored jet lag trip). Read from journal answers and the day log alike.
    static func excludedDays(journal: [JournalEntry], logs: [LogEntryRow], tripDays: [String] = []) -> Set<String> {
        var sick = Set<String>(), out = Set(tripDays)
        func mark(_ item: String, _ day: String) {
            if sickItems.contains(item) { sick.insert(day) } else if item == travelItem { out.insert(day) }
        }
        for e in journal where e.answeredYes {
            if let id = LogCatalog.item(forQuestion: e.question)?.id { mark(id, e.day) }
        }
        for r in logs where r.answer != false { mark(r.item, r.day) }
        for d in sick {
            out.insert(d)
            if let next = CorrelationEngine.shiftDay(d, by: 1) { out.insert(next) }
        }
        return out
    }

    /// Every local day from the trip's first plan day (or departure) to its last plan day. Only the one
    /// stored trip is known; older trips are not kept.
    static func tripDays(_ record: JetLagTripRecord?, calendar: Calendar = .current) -> [String] {
        guard let record else { return [] }
        let schedule = JetLagCoach.schedule(trip: record.trip, baseline: record.baseline)
        var day = calendar.startOfDay(for: min(schedule.days.first?.start ?? record.trip.departure, record.trip.departure))
        let last = max(schedule.days.last?.start ?? record.trip.arrival, record.trip.arrival)
        var out: [String] = []
        while day <= last {
            out.append(Repository.localDayKey(day))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }

    /// Journal items with explicit Yes and No answers. Items shaped below by their own rule (late
    /// caffeine), scales and amounts are left out, and so are the items that mark a day as left out (sick,
    /// fever, travelling). A sensitive label needs the sensitive-logs grant.
    static func journalInputs(_ entries: [JournalEntry]) -> [InsightInput] {
        let skip = Set(["lateCaffeine", "mood", "weight", "water", "food", travelItem]).union(sickItems)
        var answers: [String: (name: String, sensitive: Bool, yes: Set<String>, no: Set<String>)] = [:]
        for e in entries {
            let item = LogCatalog.item(forQuestion: e.question)
            if let id = item?.id, skip.contains(id) { continue }
            let name = item?.name ?? e.question
            var row = answers[name] ?? (name, CoachSensitiveJournalPolicy.isSensitive(label: name)
                                            || CoachSensitiveJournalPolicy.isSensitive(label: e.question), [], [])
            if e.answeredYes { row.yes.insert(e.day) } else { row.no.insert(e.day) }
            answers[name] = row
        }
        return answers.values.map {
            InsightInput(name: $0.name, withDays: $0.yes, controlDays: $0.no,
                         tags: [($0.sensitive ? SveaDataGrant.tender : SveaDataGrant.journal).rawValue])
        }
    }

    /// Nights inside an overnight fast of at least `goalHours` against nights after a shorter one. A fast's night is
    /// the sleep it overlaps (`FastLog.wakeDay`), as on the fasting sheet, keyed here by its evening; both sides are
    /// nights with food logged around them.
    static func fastInput(history: [FastLog.Past], goalHours: Int, sleeps: [CachedSleepSession]) -> InsightInput? {
        func evening(_ p: FastLog.Past) -> String? {
            FastLog.wakeDay(of: p, sleeps: sleeps).flatMap { CorrelationEngine.shiftDay($0, by: -1) }
        }
        let long = Set(history.filter { $0.hours >= Double(goalHours) }.compactMap(evening))
        let short = Set(history.filter { $0.hours < Double(goalHours) }.compactMap(evening)).subtracting(long)
        guard !long.isEmpty, !short.isEmpty else { return nil }
        return InsightInput(name: "Overnight fast of \(goalHours) h or more", withDays: long, controlDays: short,
                            tags: [SveaDataGrant.journal.rawValue])
    }

    /// Habits read from timed logs, nights and daily metrics.
    /// - `bedtimes`: evening day key → bedtime (unix seconds) of the main night that started that evening.
    static func derivedInputs(logs: [LogEntryRow], days: [DailyMetric], bedtimes: [String: Int],
                              routine: (bedtime: Int, wake: Int), workouts: [WorkoutRow] = [],
                              calendar: Calendar = .current) -> [InsightInput] {
        func minute(_ ts: Int) -> Int {
            let c = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        let journal = SveaDataGrant.journal.rawValue
        var out: [InsightInput] = []

        // Less water than usual: days with any water logged, split at their median.
        var water: [String: Double] = [:]
        for row in logs where row.item == "water" && NoopHydration.on { water[row.day, default: 0] += row.amount ?? 0 }
        if let s = PersonalInsights.belowUsual(water.filter { $0.value > 0 }) {
            out.append(InsightInput(name: "Less water than usual", withDays: s.with, controlDays: s.control, tags: [journal]))
        }

        // Late caffeine: days with timed caffeine, late by the app's own rule against earlier-only days.
        var late = Set<String>(), early = Set<String>()
        for row in logs where LogCatalog.caffeineItems.contains(row.item) {
            guard let start = row.start else { continue }
            if LogTimeline.isLateCaffeine(minute: minute(start), bedtime: routine.bedtime, wake: routine.wake) {
                late.insert(row.day)
            } else { early.insert(row.day) }
        }
        out.append(InsightInput(name: "Late caffeine", withDays: late, controlDays: early.subtracting(late), tags: [journal]))

        // Late last meal: within 3 hours of that evening's bedtime.
        var lastMeal: [String: Int] = [:]
        for row in logs where row.item == "meal" || row.item == "food" {
            guard let start = row.start else { continue }
            lastMeal[row.day] = max(lastMeal[row.day] ?? 0, start)
        }
        if let s = PersonalInsights.lateLastMeal(lastMealTs: lastMeal, bedTs: bedtimes) {
            out.append(InsightInput(name: "Last meal within 3 hours of bed", withDays: s.with, controlDays: s.control,
                                    tags: [journal, SveaDataGrant.sleep.rawValue]))
        }

        // Late bedtime: 45 minutes or more after the usual one.
        if let s = PersonalInsights.lateBedtime(bedtimes.mapValues(minute)) {
            out.append(InsightInput(name: "Late bedtime", withDays: s.with, controlDays: s.control,
                                    tags: [SveaDataGrant.sleep.rawValue]))
        }

        // Hard training day and low steps, from the strap's daily numbers. These are effort themselves, so
        // the engine does not correct them for strain.
        let effort = SveaDataGrant.effort.rawValue
        var strain: [String: Double] = [:], steps: [String: Double] = [:]
        for d in days {
            if let v = d.strain, v > 0 { strain[d.day] = v }
            if let v = d.steps, v > 0 { steps[d.day] = Double(v) }
        }
        if let s = PersonalInsights.topThird(strain) {
            out.append(InsightInput(name: "Hard training day", withDays: s.with, controlDays: s.control, tags: [effort],
                                    adjustForStrain: false))
        }
        if let s = PersonalInsights.belowUsual(steps) {
            out.append(InsightInput(name: "Fewer steps than usual", withDays: s.with, controlDays: s.control, tags: [effort],
                                    adjustForStrain: false))
        }
        out += workoutInputs(workouts, wornDays: Set(days.map(\.day)), calendar: calendar)
        return out
    }

    /// Each sport done on 10 or more days, against worn days without it; the five most frequent.
    static func workoutInputs(_ workouts: [WorkoutRow], wornDays: Set<String>, calendar: Calendar = .current) -> [InsightInput] {
        var daysBySport: [String: Set<String>] = [:]
        for w in workouts {
            let day = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(w.startTs)))
            daysBySport[WorkoutSource.displaySport(w.sport), default: []].insert(day)
        }
        return daysBySport.filter { $0.value.count >= PersonalInsights.minPairs }
            .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }
            .prefix(5)
            .map { sport, days in
                InsightInput(name: String(localized: "\(sport) day"), withDays: days,
                             controlDays: wornDays.subtracting(days), tags: [SveaDataGrant.effort.rawValue],
                             adjustForStrain: false)
            }
    }

    /// Evening day key → start of the main night (3 h or longer) that woke the next day.
    static func bedtimes(_ nights: [CachedSleepSession]) -> [String: Int] {
        var out: [String: (start: Int, length: Int)] = [:]
        for n in nights where n.endTs - n.startTs >= 3 * 3600 {
            let wake = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(n.endTs)))
            guard let evening = CorrelationEngine.shiftDay(wake, by: -1) else { continue }
            let length = n.endTs - n.startTs
            if (out[evening]?.length ?? 0) < length { out[evening] = (n.startTs, length) }
        }
        return out.mapValues(\.start)
    }
}

extension Repository {
    /// Today's report, from storage when today's run is done, else a fresh run.
    func personalInsights(now: Date = Date(), defaults: UserDefaults = .standard) async -> InsightReport {
        let today = Repository.localDayKey(now)
        let dataDay = days.last?.day
        let from = Repository.localDayKey(now.addingTimeInterval(-Double(PersonalInsightsStore.windowDays) * 86_400))
        let revision = PersonalInsightsStore.revision()
        let metricsKey = PersonalInsightsStore.metricsKey(days.filter { $0.day >= from })
        if let stored = PersonalInsightsStore.load(defaults: defaults), stored.day == today, stored.dataDay == dataDay,
           stored.revision == revision, stored.metricsKey == metricsKey {
            return stored.report
        }
        let nights = await allSleepSessions(days: PersonalInsightsStore.windowDays)
        let workouts = await workoutRows(days: PersonalInsightsStore.windowDays)
        // Answers Aura already holds go into the journal first, over the whole window, so every day reads the same.
        await fillJournal(from: from, to: today, workouts: workouts, sleeps: nights)
        let journal = await journalEntries(days: PersonalInsightsStore.windowDays)
        // Coffee and tea logged as food join the day log's own, under the food's id: each drink counts once.
        let foodCaffeine = await foodDays(from: from, to: today).values.flatMap(LogBook.caffeineRows)
        let logs = await logEntries(from: from, to: today) + foodCaffeine
        let routine = await usualRoutine()
        let window = days.filter { $0.day >= from }
        let goals = NutritionGoals.load()
        let fasts = await fastHistory(days: PersonalInsightsStore.windowDays, rule: goals.fastRule, now: now)
        let bedtimes = PersonalInsightsStore.bedtimes(nights)
        let inputs = PersonalInsightsStore.journalInputs(journal)
            + [PersonalInsightsStore.fastInput(history: fasts, goalHours: goals.fastGoalHours, sleeps: nights)].compactMap { $0 }
            + PersonalInsightsStore.derivedInputs(logs: logs, days: window, bedtimes: bedtimes, routine: routine,
                                                  workouts: workouts)
        let doses = PersonalInsightsStore.doseInputs(logs, bedtimes: bedtimes)
        let outcomes = PersonalInsightsStore.outcomes(days: window) + PersonalInsightsStore.symptomOutcomes(journal)
        var strain: [String: Double] = [:]
        for d in window { if let v = d.strain, v > 0 { strain[d.day] = v } }
        let excluded = PersonalInsightsStore.excludedDays(journal: journal, logs: logs,
                                                          tripDays: PersonalInsightsStore.tripDays(JetLagTrips.load()))
        let copied = PersonalInsightsStore.copiedDays(logs)
        let report = await Task.detached(priority: .utility) {
            PersonalInsights.find(inputs: inputs, outcomes: outcomes, doses: doses, strainByDay: strain,
                                  excludedDays: excluded)
                .cautioned(inputs: inputs, copied: copied)
        }.value
        PersonalInsightsStore.save(.init(day: today, report: report, dataDay: dataDay, revision: revision,
                                         metricsKey: metricsKey), defaults: defaults)
        return report
    }
}
