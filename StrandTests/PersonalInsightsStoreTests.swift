import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// Shaping of the on-phone insights run: which days count on each side, and which grants a finding needs.
final class PersonalInsightsStoreTests: XCTestCase {

    private func day(_ n: Int) -> String { CorrelationEngine.shiftDay("2026-03-01", by: n)! }

    private func row(_ item: String, _ day: String, start: Int? = nil, amount: Double? = nil) -> LogEntryRow {
        LogEntryRow(id: UUID().uuidString, deviceId: LogBook.deviceId, item: item, day: day, start: start,
                    amount: amount, source: "tap", createdAt: 0)
    }

    func testJournalUsesExplicitAnswersAndNames() {
        let entries = [
            JournalEntry(day: day(0), question: "Alcohol", answeredYes: true, notes: nil),
            JournalEntry(day: day(1), question: "Alcohol", answeredYes: false, notes: nil),
            JournalEntry(day: day(2), question: "Did you feel sick or ill?", answeredYes: true, notes: nil),
            JournalEntry(day: day(3), question: "Late caffeine", answeredYes: true, notes: nil),
        ]
        let inputs = Dictionary(uniqueKeysWithValues: PersonalInsightsStore.journalInputs(entries).map { ($0.name, $0) })
        XCTAssertEqual(inputs["Alcohol"]?.withDays, [day(0)])
        XCTAssertEqual(inputs["Alcohol"]?.controlDays, [day(1)])
        XCTAssertEqual(inputs["Alcohol"]?.tags, ["journal"])
        // Sick marks days as left out; it is not a habit.
        XCTAssertNil(inputs["Sick"])
        // Late caffeine has its own rule from timed logs; the journal copy is skipped.
        XCTAssertNil(inputs["Late caffeine"])
    }

    func testSickAndTravelDaysAreLeftOut() {
        let journal = [
            JournalEntry(day: day(0), question: "Did you feel sick or ill?", answeredYes: true, notes: nil),
            JournalEntry(day: day(5), question: "Did you feel sick or ill?", answeredYes: false, notes: nil),
        ]
        let logs = [row("fever", day(10)), row("travelling", day(20))]
        let left = PersonalInsightsStore.excludedDays(journal: journal, logs: logs, tripDays: [day(30)])
        XCTAssertEqual(left, [day(0), day(1), day(10), day(11), day(20), day(30)])
    }

    func testDoseInputsSumTheDayAndSkipMixedUnits() throws {
        let bed = Int(Repository.dayKeyDate(day(0))!.addingTimeInterval(23 * 3600).timeIntervalSince1970)
        var a = row("coffee", day(0), start: bed - 6 * 3600, amount: 80); a.unit = "mg"
        var b = row("coffee", day(0), start: bed - 3 * 3600, amount: 60); b.unit = "mg"
        var c = row("coffee", day(1), amount: 90); c.unit = "mg"
        let tap = row("coffee", day(1))
        let doses = PersonalInsightsStore.doseInputs([a, b, c, tap, row("headache", day(0))], bedtimes: [day(0): bed])
        let coffee = try XCTUnwrap(doses.first { $0.name == "Coffee" })
        XCTAssertEqual(coffee.unit, "mg")
        XCTAssertEqual(coffee.amountByDay, [day(0): 140], "day 1 mixes mg and a tap")
        XCTAssertEqual(coffee.hoursBeforeBedByDay[day(0)] ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(doses.count, 1, "a symptom is not a dose")
    }

    func testWaterAndCaffeine() throws {
        var logs: [LogEntryRow] = []
        for n in 0..<20 { logs.append(row("water", day(n), amount: Double(1000 + n * 100))) }
        let cal = Calendar.current
        func ts(_ n: Int, hour: Int) -> Int {
            let base = Repository.dayKeyDate(day(n))!
            return Int(cal.date(bySettingHour: hour, minute: 0, second: 0, of: base)!.timeIntervalSince1970)
        }
        logs.append(row("coffee", day(0), start: ts(0, hour: 8)))
        logs.append(row("coffee", day(1), start: ts(1, hour: 8)))
        logs.append(row("coffee", day(1), start: ts(1, hour: 18)))
        let inputs = PersonalInsightsStore.derivedInputs(logs: logs, days: [], bedtimes: [:],
                                                         routine: (bedtime: 23 * 60, wake: 7 * 60))
        let byName = Dictionary(uniqueKeysWithValues: inputs.map { ($0.name, $0) })
        let water = try XCTUnwrap(byName["Less water than usual"])
        XCTAssertEqual(water.withDays.count, 10)
        XCTAssertTrue(water.withDays.contains(day(0)))
        let late = try XCTUnwrap(byName["Late caffeine"])
        XCTAssertEqual(late.withDays, [day(1)])
        XCTAssertEqual(late.controlDays, [day(0)])
    }

    func testBedtimeIsKeyedByTheEveningAndTakesTheMainNight() {
        let wake = Repository.dayKeyDate(day(1))!.addingTimeInterval(7 * 3600)   // 07:00 on day 1
        let main = CachedSleepSession(startTs: Int(wake.timeIntervalSince1970) - 8 * 3600, endTs: Int(wake.timeIntervalSince1970),
                                      efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        let nap = CachedSleepSession(startTs: Int(wake.timeIntervalSince1970) + 6 * 3600, endTs: Int(wake.timeIntervalSince1970) + 7 * 3600,
                                     efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        XCTAssertEqual(PersonalInsightsStore.bedtimes([main, nap]), [day(0): main.startTs])
    }

    func testOutcomesDropEmptyValues() {
        let rows = [
            DailyMetric(day: day(0), totalSleepMin: 420, efficiency: nil, deepMin: 0, remMin: nil, lightMin: nil,
                        disturbances: nil, restingHr: 52, avgHrv: 61, recovery: 70, strain: nil, exerciseCount: nil),
        ]
        let byName = Dictionary(uniqueKeysWithValues: PersonalInsightsStore.outcomes(days: rows).map { ($0.name, $0) })
        XCTAssertEqual(byName["Deep sleep"]?.byDay, [:])
        XCTAssertEqual(byName["Resting pulse"]?.byDay, [day(0): 52])
        XCTAssertEqual(byName["Resting pulse"]?.higherIsBetter, false)
        XCTAssertEqual(byName["Charge"]?.tags, ["vitals"])
    }

    private func finding(_ input: String, _ outcome: String, unit: String, delta: Double, nWith: Int, nWithout: Int,
                         level: InsightLevel = .clear, tags: [String]) -> PersonalInsight {
        PersonalInsight(input: input, outcome: outcome, unit: unit, delta: delta, low: delta * 1.5, high: delta / 2,
                        meanWithout: 60, nWith: nWith, nWithout: nWithout, cohensD: -0.9, adjustedP: 0.01,
                        level: level, higherIsBetter: true, tags: tags)
    }

    func testAllowedNeedsEveryTag() {
        let f = finding("Alcohol", "HRV", unit: "ms", delta: -10, nWith: 12, nWithout: 30, tags: ["journal", "vitals"])
        XCTAssertEqual(PersonalInsightsStore.allowed([f], grants: ["journal", "vitals", "sleep"]).count, 1)
        XCTAssertTrue(PersonalInsightsStore.allowed([f], grants: ["vitals"]).isEmpty)
    }

    func testStoredRoundTrip() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "PersonalInsightsStoreTests"))
        defer { defaults.removePersistentDomain(forName: "PersonalInsightsStoreTests") }
        defaults.set(Data([1]), forKey: PersonalInsightsStore.oldStorageKey)
        let report = InsightReport(findings: [finding("Late bedtime", "Deep sleep", unit: "min", delta: -20, nWith: 15,
                                                      nWithout: 40, tags: ["sleep"])],
                                   progress: [InsightProgress(input: "Coffee", nWith: 9, nWithout: 0)])
        PersonalInsightsStore.save(.init(day: "2026-11-29", report: report), defaults: defaults)
        XCTAssertEqual(PersonalInsightsStore.load(defaults: defaults)?.report, report)
        XCTAssertNil(defaults.object(forKey: PersonalInsightsStore.oldStorageKey), "the v1 list is cleared")
    }

    func testSheetIdsMapToOutcomes() {
        XCTAssertEqual(NoopMetricSheet.patternOutcome(for: "hrv"), .hrv)
        XCTAssertEqual(NoopMetricSheet.patternOutcome(for: "my-whoop:hrv"), .hrv)
        XCTAssertEqual(NoopMetricSheet.patternOutcome(for: "xiaomi-band:sleep_deep_min"), .deep)
        XCTAssertEqual(NoopMetricSheet.patternOutcome(for: "my-whoop:recovery"), .charge)
        XCTAssertNil(NoopMetricSheet.patternOutcome(for: "my-whoop:spo2"))
    }

    func testSheetLine() {
        let f = finding("Late bedtime", "Deep sleep", unit: "min", delta: -20, nWith: 15, nWithout: 40, tags: ["sleep"])
        XCTAssertEqual(NoopMetricSheet.patternLine(f), "20 min lower the next morning · 15 days with, 40 without")
        let early = finding("Late bedtime", "Deep sleep", unit: "min", delta: -20, nWith: 8, nWithout: 9, level: .early,
                            tags: ["sleep"])
        XCTAssertEqual(NoopMetricSheet.patternLine(early), "Early sign · 20 min lower the next morning · 8 days with, 9 without")
        var weak = f
        weak.caution = .weekdays
        XCTAssertEqual(NoopMetricSheet.patternLine(weak),
                       "20 min lower the next morning · 15 days with, 40 without · weak data: mostly the same weekdays")
        weak.caution = .copied
        XCTAssertEqual(NoopMetricSheet.patternLine(weak),
                       "20 min lower the next morning · 15 days with, 40 without · weak data: many copied answers")
    }

    /// Night events of their own (24 Dec 2026) add habits of their own; a journal without them reads as it did.
    func testNightEventsLeaveTheOtherHabitsAsTheyWere() {
        func e(_ q: String, _ day: String, _ yes: Bool) -> JournalEntry { JournalEntry(day: day, question: q, answeredYes: yes, notes: nil) }
        let old = [e("Alcohol", "2026-12-01", true), e("Alcohol", "2026-12-02", false),
                   e("Woken in the night", "2026-12-01", true), e("Woken in the night", "2026-12-02", false)]
        func byName(_ entries: [JournalEntry]) -> [String: InsightInput] {
            Dictionary(uniqueKeysWithValues: PersonalInsightsStore.journalInputs(entries).map { ($0.name, $0) })
        }
        let before = byName(old)
        XCTAssertEqual(Set(before.keys), ["Alcohol", "Woken in the night"])
        XCTAssertEqual(before["Woken in the night"]?.withDays, ["2026-12-01"])
        XCTAssertEqual(before["Woken in the night"]?.tags, [SveaDataGrant.journal.rawValue])
        let after = byName(old + [e("Noise in the night", "2026-12-01", true), e("Woken by my partner", "2026-12-01", true)])
        for (name, input) in before { XCTAssertEqual(after[name], input, name) }
        XCTAssertEqual(after["Woken by my partner"]?.tags, [SveaDataGrant.tender.rawValue])
    }

    func testCopiedDaysUseTheHabitsName() {
        func row(_ item: String, _ day: String, _ source: LogBook.Source) -> LogEntryRow {
            LogEntryRow(id: "\(item)\(day)", deviceId: LogBook.deviceId, item: item, day: day, answer: true, source: source.rawValue, createdAt: 0)
        }
        let copied = PersonalInsightsStore.copiedDays([row("stress", "2026-12-01", .copy), row("stress", "2026-12-02", .tap),
                                                       row("q:Took creatine", "2026-12-01", .copy)])
        XCTAssertEqual(copied, [LogCatalog.item(id: "stress")!.name: ["2026-12-01"], "Took creatine": ["2026-12-01"]])
    }

    func testWaitingLineNamesTheShortSide() {
        XCTAssertEqual(NoopInstrumentCompareScreen.waitingLine(InsightProgress(input: "Coffee", nWith: 9, nWithout: 0)),
                       "Coffee needs 7 more days without for a first sign.")
    }

    /// One day left reads "1 more day", never "1 more days".
    func testWaitingLineSaysOneDayInTheSingular() {
        let one = PersonalInsights.earlyPairs - 1
        XCTAssertEqual(NoopInstrumentCompareScreen.waitingLine(InsightProgress(input: "Coffee", nWith: 9, nWithout: one)),
                       "Coffee needs 1 more day without for a first sign.")
        XCTAssertEqual(NoopInstrumentCompareScreen.waitingLine(InsightProgress(input: "Coffee", nWith: one, nWithout: 9)),
                       "Coffee needs 1 more day with for a first sign.")
        XCTAssertEqual(NoopInstrumentCompareScreen.waitingLine(InsightProgress(input: "Coffee", nWith: one, nWithout: 0)),
                       "Coffee needs 1 more day with and \(PersonalInsights.earlyPairs) without for a first sign.")
    }

    func testSymptomsBecomeOutcomes() {
        var entries: [JournalEntry] = []
        for n in 0..<24 { entries.append(JournalEntry(day: day(n), question: "Headache", answeredYes: n % 3 == 0, notes: nil)) }
        for n in 0..<5 { entries.append(JournalEntry(day: day(n), question: "Nausea", answeredYes: true, notes: nil)) }
        let outcomes = PersonalInsightsStore.symptomOutcomes(entries)
        XCTAssertEqual(outcomes.map(\.name), ["Headache"], "Nausea has too few answered days")
        XCTAssertEqual(outcomes.first?.byDay[day(0)], 100)
        XCTAssertEqual(outcomes.first?.byDay[day(1)], 0)
        XCTAssertEqual(outcomes.first?.higherIsBetter, false)
    }

    func testFrequentSportsBecomeHabits() {
        func run(_ n: Int, _ sport: String) -> WorkoutRow {
            let ts = Int(Repository.dayKeyDate(day(n))!.addingTimeInterval(9 * 3600).timeIntervalSince1970)
            return WorkoutRow(startTs: ts, endTs: ts + 1800, sport: sport, source: "strap", durationS: 1800, energyKcal: nil,
                              avgHr: nil, maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
        }
        let workouts = (0..<12).map { run($0 * 2, "running") } + (0..<3).map { run($0, "yoga") }
        let worn = Set((0..<30).map(day))
        let inputs = PersonalInsightsStore.workoutInputs(workouts, wornDays: worn)
        XCTAssertEqual(inputs.count, 1, "yoga has too few days")
        XCTAssertEqual(inputs.first?.withDays.count, 12)
        XCTAssertEqual(inputs.first?.controlDays.count, 18)
        XCTAssertEqual(inputs.first?.tags, ["effort"])
    }

    /// Nights inside a fast of the goal against nights after a shorter one, by the night each fast covered.
    func testOvernightFastHabitComparesLongAgainstShortFasts() throws {
        let base = 1_800_000_000
        func fast(endDay: Int, hours: Double) -> FastLog.Past {
            let end = base + endDay * 86_400
            return FastLog.Past(start: end - Int(hours * 3600), end: end, started: false)
        }
        // Each night ends three hours before its fast does.
        let sleeps = (0..<4).map { d in
            CachedSleepSession(startTs: base + d * 86_400 - 11 * 3600, endTs: base + d * 86_400 - 3 * 3600, efficiency: nil,
                               restingHr: nil, avgHrv: nil, stagesJSON: nil)
        }
        let history = [fast(endDay: 0, hours: 16.5), fast(endDay: 1, hours: 12), fast(endDay: 2, hours: 17), fast(endDay: 3, hours: 11)]
        let input = try XCTUnwrap(PersonalInsightsStore.fastInput(history: history, goalHours: 16, sleeps: sleeps))
        XCTAssertEqual(input.withDays.count, 2)
        XCTAssertEqual(input.controlDays.count, 2)
        XCTAssertTrue(input.withDays.isDisjoint(with: input.controlDays))
        XCTAssertNil(PersonalInsightsStore.fastInput(history: history.filter { $0.hours >= 16 }, goalHours: 16, sleeps: sleeps),
                     "no shorter fasts, nothing to compare")
    }
}
