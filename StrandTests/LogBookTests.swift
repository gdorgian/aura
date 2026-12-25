import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// The day log's copy rules: what an old journal row becomes, and how a lowered count takes taps back.
final class LogBookTests: XCTestCase {

    private func tap(_ id: String, at: Int, amount: Double? = nil) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: "meal", day: "2026-10-30", start: at,
                    amount: amount, source: "tap", createdAt: at)
    }

    func testQuestionsMapToItemsAndUnknownTextIsKept() {
        XCTAssertEqual(LogBook.item(forQuestion: "Alcohol"), "alcohol")
        XCTAssertEqual(LogBook.item(forQuestion: "Screens in bed"), "deviceInBed")
        XCTAssertEqual(LogBook.item(forQuestion: "Took creatine?"), "q:Took creatine?")
    }

    func testEveryCatalogItemAnswersBackToItself() {
        for item in LogCatalog.items {
            XCTAssertEqual(LogBook.item(forQuestion: item.question), item.id, item.name)
        }
    }

    func testCountedJournalRowBecomesOneShelfEntryWithItsCount() {
        let rows = LogBook.entries(fromJournal: JournalEntry(day: "2026-10-29", question: "Alcohol", answeredYes: true,
                                                             notes: nil, numericValue: 3), now: 5)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].id, "j-2026-10-29-alcohol")
        XCTAssertEqual(rows[0].amount, 3)
        XCTAssertNil(rows[0].answer)
        XCTAssertNil(rows[0].start, "no time is invented")
    }

    func testCountedNoIsKeptAsAnAnswer() {
        let rows = LogBook.entries(fromJournal: JournalEntry(day: "2026-10-29", question: "Alcohol", answeredYes: false,
                                                             notes: nil), now: 5)
        XCTAssertEqual(rows.first?.answer, false)
        XCTAssertNil(rows.first?.amount)
    }

    func testCoffeeAndWaterJournalCountsAreNotCopiedTwice() {
        for q in ["Coffee", "Water"] {
            XCTAssertTrue(LogBook.entries(fromJournal: JournalEntry(day: "d", question: q, answeredYes: true, notes: nil,
                                                                    numericValue: 2), now: 0).isEmpty)
        }
    }

    func testYesNoRowKeepsAnswerAndValue() {
        let rows = LogBook.entries(fromJournal: JournalEntry(day: "d", question: "Hard day", answeredYes: true,
                                                             notes: "deadline"), now: 0)
        XCTAssertEqual(rows.first?.item, "stress")
        XCTAssertEqual(rows.first?.answer, true)
        XCTAssertEqual(rows.first?.note, "deadline")
    }

    func testShrinkTakesTheNewestTapsBackFirst() {
        let taps = [tap("a", at: 1), tap("b", at: 2), tap("c", at: 3)]
        let plan = LogBook.shrink(taps, to: 1)
        XCTAssertEqual(Set(plan.delete), ["b", "c"])
        XCTAssertTrue(plan.rewrite.isEmpty)
    }

    func testShrinkLowersACopiedCountInsteadOfDeletingIt() {
        let plan = LogBook.shrink([tap("j", at: 1, amount: 3)], to: 2)
        XCTAssertTrue(plan.delete.isEmpty)
        XCTAssertEqual(plan.rewrite.first?.amount, 2)
    }

    func testShrinkToZeroClearsEverything() {
        let plan = LogBook.shrink([tap("j", at: 1, amount: 2), tap("t", at: 9)], to: 0)
        XCTAssertEqual(Set(plan.delete), ["j", "t"])
    }

    func testCaffeineEntryKeepsTimeDayAndHealthSource() {
        let at = Date(timeIntervalSince1970: 1_793_000_000)
        let manual = LogBook.entry(fromCaffeine: CaffeineIntake(at: at, mg: 95), source: .svea)
        XCTAssertEqual(manual.start, 1_793_000_000)
        // A coffee is filed under the day that runs from one sleep to the next (be50cbe6a), which reads the
        // device's own nights, so the calendar day is only right on a device without sleep after `at`.
        XCTAssertEqual(manual.day, NoopCycleDay.day(for: at))
        XCTAssertEqual(LogBook.entry(fromCaffeine: CaffeineIntake(at: at, mg: 95), source: .svea, day: "2026-10-26").day,
                       "2026-10-26", "a day the caller knows is kept")
        XCTAssertEqual(manual.source, "svea")
        XCTAssertEqual(manual.unit, "mg")
        let imported = LogBook.entry(fromCaffeine: CaffeineIntake(at: at, externalId: "hk"), source: .tap)
        XCTAssertEqual(imported.source, "health")
        XCTAssertNil(imported.unit)
    }

    func testAClockTimeAfterMidnightStaysOnTheDayStillOpen() throws {
        let defaults = UserDefaults.standard
        let mode = defaults.string(forKey: DayCycleMode.storageKey)
        defaults.set(DayCycleMode.sleepOnset.rawValue, forKey: DayCycleMode.storageKey)
        defer { defaults.set(mode, forKey: DayCycleMode.storageKey) }
        let midnight = try XCTUnwrap(NoopCycleDay.date("2026-12-10"))
        func at(_ hours: Double, _ minutes: Int = 0) -> Int { Int(midnight.timeIntervalSince1970 + hours * 3600) + minutes * 60 }
        // Slept 23:00 to 7:00 into the 9th and the 10th, still awake at 00:30 on the 11th.
        let nights = NoopCycleDay.Nights([-24.0, 0].map {
            CachedSleepSession(startTs: at($0 - 1), endTs: at($0 + 7), efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        })
        func moment(_ minute: Int, now: Double) -> Int? {
            nights.moment(minute: minute, onDay: "2026-12-10", now: Date(timeIntervalSince1970: TimeInterval(at(now))))
                .map { Int($0.timeIntervalSince1970) }
        }
        XCTAssertEqual(moment(10, now: 24.5), at(24, 10), "0:10 is the night after the 10th")
        XCTAssertEqual(moment(22 * 60, now: 24.5), at(22), "an evening time stays on the 10th")
        XCTAssertEqual(moment(10, now: 15), at(0, 10), "tomorrow's 0:10 has not come yet")
        // Looking back from the 12th, 6:45 the next morning was slept through: the time stays on the 10th's own morning.
        let later = NoopCycleDay.Nights([-24.0, 0, 24].map {
            CachedSleepSession(startTs: at($0 - 1), endTs: at($0 + 7), efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        })
        XCTAssertEqual(later.moment(minute: 6 * 60 + 45, onDay: "2026-12-10", now: Date(timeIntervalSince1970: TimeInterval(at(48))))
            .map { Int($0.timeIntervalSince1970) }, at(6, 45))
    }
}

/// The write doors end to end: every old store's write lands in the log, and parity stays clean.
@MainActor
final class LogBookDoorTests: XCTestCase {

    /// The parity audit also reads the device's own water entries (UserDefaults) and caffeine list
    /// (`CaffeineLogStore.shared`), which sit outside this in-memory store. On a simulator that holds app
    /// data they report real entries the test never wrote, so the water entries are set aside for the test
    /// and put back after, and caffeine lines are left out of the audit.
    private var savedWater: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        let d = UserDefaults.standard
        savedWater = d.dictionaryRepresentation().filter { $0.key.hasPrefix(HydrationStore.entriesKeyPrefix) }
        for key in savedWater.keys { d.removeObject(forKey: key) }
    }

    override func tearDown() {
        let d = UserDefaults.standard
        for key in d.dictionaryRepresentation().keys where key.hasPrefix(HydrationStore.entriesKeyPrefix) {
            d.removeObject(forKey: key)
        }
        for (key, value) in savedWater { d.set(value, forKey: key) }
        super.tearDown()
    }

    private func audit(_ repo: Repository, days: Int = 3) async -> [String] {
        await repo.logBookParity(days: days).filter { !$0.hasPrefix("caffeine ") }
    }

    private func repo() async throws -> (Repository, WhoopStore) {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        return (repo, store)
    }

    private func day(_ offset: Int) -> String {
        Repository.localDayKey(Calendar.current.date(byAdding: .day, value: offset, to: Date())!)
    }

    func testCountedItemFollowsTheJournalUpDownAndToNo() async throws {
        let (repo, _) = try await repo()
        // Today is the day you are in, which runs until you sleep (be50cbe6a): at 2 AM it is still yesterday.
        let d = NoopCycleDay.day()
        await repo.saveJournalNumeric(day: d, question: "Alcohol", value: 1)
        await repo.saveJournalNumeric(day: d, question: "Alcohol", value: 2)
        var rows = await repo.logEntries(day: d).filter { $0.item == "alcohol" }
        XCTAssertEqual(rows.count, 2, "one entry per tap")
        XCTAssertTrue(rows.allSatisfy { $0.start != nil }, "today's taps carry their time")
        let parityAfterTaps = await audit(repo)
        XCTAssertEqual(parityAfterTaps, [])

        await repo.saveJournalNumeric(day: d, question: "Alcohol", value: 1)
        rows = await repo.logEntries(day: d).filter { $0.item == "alcohol" }
        XCTAssertEqual(rows.count, 1)

        await repo.saveJournalAnswer(day: d, question: "Alcohol", answeredYes: false)
        rows = await repo.logEntries(day: d).filter { $0.item == "alcohol" }
        XCTAssertEqual(rows.map(\.answer), [false], "taken back to zero keeps an explicit no")
        let parityAfterNo = await audit(repo)
        XCTAssertEqual(parityAfterNo, [])

        await repo.saveJournalNumeric(day: d, question: "Alcohol", value: 1)
        rows = await repo.logEntries(day: d).filter { $0.item == "alcohol" }
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows.first?.answer, "a tap after a no replaces the no")
    }

    func testSveaWritesAreTagged() async throws {
        let (repo, _) = try await repo()
        let d = day(-1)
        await LogBook.$source.withValue(.svea) {
            await repo.saveJournalAnswer(day: d, question: "Took creatine?", answeredYes: true)
        }
        let row = await repo.logEntries(day: d).first
        XCTAssertEqual(row?.item, "q:Took creatine?")
        XCTAssertEqual(row?.source, "svea")
        XCTAssertNil(row?.start, "a past day's answer has no invented time")

        await repo.clearJournalAnswer(day: d, question: "Took creatine?")
        let cleared = await repo.logEntries(day: d)
        XCTAssertTrue(cleared.isEmpty)
    }

    func testMoodSavesAndClears() async throws {
        let (repo, _) = try await repo()
        let d = day(-2)
        await repo.saveMood(day: d, value: 4)
        var rows = await repo.logEntries(day: d)
        XCTAssertEqual(rows.first?.amount, 4)
        let parity = await audit(repo, days: 5)
        XCTAssertEqual(parity, [])
        await repo.clearMood(day: d)
        rows = await repo.logEntries(day: d)
        XCTAssertTrue(rows.isEmpty)
    }

    func testWaterAddEditDeleteStayInStep() async throws {
        let (repo, _) = try await repo()
        let d = day(-3)
        defer { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: d)) }
        await repo.logHydration(amountMl: 250, day: d)
        await repo.logHydration(amountMl: 500, day: d)
        let entries = repo.hydrationEntries(day: d)
        XCTAssertEqual(entries.count, 2)
        await repo.updateHydrationEntry(id: entries[0].id, amountMl: 300, day: d)
        await repo.deleteHydrationEntry(id: entries[1].id, day: d)
        let rows = await repo.logEntries(day: d).filter { $0.item == "water" }
        XCTAssertEqual(rows.map(\.amount), [300])
        XCTAssertEqual(rows.first?.id, "water-\(entries[0].id.uuidString)")
        let parity = await audit(repo, days: 5)
        XCTAssertEqual(parity, [])
    }

    func testWaterAddGoesOnTopOfTheStoredDayTotal() async throws {
        let (repo, store) = try await repo()
        let d = day(-4)
        defer { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: d)) }
        try await store.upsertMetricSeries([MetricPoint(day: d, key: HydrationStore.key, value: 1500)],
                                           deviceId: HydrationStore.sourceId)
        await repo.logHydration(amountMl: 250, day: d)
        let total = await repo.hydrationManualTotal(day: d)
        XCTAssertEqual(total, 1750)
    }

    /// Undo after removing a drink on the water screen brings back its Timeline row as edited, not a default one.
    func testUndoAfterRemovingADrinkReturnsItsTimelineRowAsItWas() async throws {
        let (repo, _) = try await repo()
        let noon = Calendar.current.startOfDay(for: Date()).addingTimeInterval(12 * 3600)
        let at = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -5, to: noon))
        let d = NoopCycleDay.day(for: at)
        defer { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: d)) }
        let logged = await repo.logDrink(.beer, ml: 330, at: at)
        let entry = try XCTUnwrap(logged.entry)
        let row = try XCTUnwrap(logged.side.first)
        await repo.updateLogEntry(row, start: row.start, end: nil, amount: row.amount, note: "Beer, pale ale")

        let removed = await repo.deleteDrink(entry)
        XCTAssertTrue(repo.hydrationEntries(day: d).isEmpty, "the row takes its water with it")
        await repo.restoreDrink(removed)

        let back = await repo.logEntries(day: d).filter { $0.item == "alcohol" }
        XCTAssertEqual(back.map(\.note), ["Beer, pale ale"])
        XCTAssertEqual(back.first?.start, row.start)
        XCTAssertEqual(repo.hydrationEntries(day: d).map(\.id), [entry.id])
        XCTAssertEqual(repo.hydrationEntries(day: d).map(\.amountMl), [330])
    }

    func testImportedWaterIsOneHealthRowPerDay() async throws {
        let (repo, _) = try await repo()
        let d = day(-4)
        await repo.setImportedHydration([d: 900])
        var rows = await repo.logEntries(day: d)
        XCTAssertEqual(rows.map(\.source), ["health"])
        XCTAssertEqual(rows.first?.amount, 900)
        await repo.setImportedHydration([d: 0])
        rows = await repo.logEntries(day: d)
        XCTAssertTrue(rows.isEmpty, "water deleted in Health leaves the log too")
    }

    func testThreeDrinksInAnotherAppShowAsThree() async throws {
        let (repo, _) = try await repo()
        let d = day(-4)
        let noon = Int(HistoryDateWindow.date(dayKey: d)!.timeIntervalSince1970) + 12 * 3600
        // The day was kept as a sum before.
        await repo.setImportedHydration([d: 780])
        let drinks = [ImportedDrinks.Drink(id: "A", at: noon, ml: 250, app: "Bottle"),
                      .init(id: "B", at: noon + 3600, ml: 200, app: "Bottle", kind: "coffee"),
                      .init(id: "C", at: noon + 7200, ml: 330, app: "Bottle")]
        await repo.replaceImportedDrinks(drinks, from: d, to: d)
        var shown = await repo.importedDrinks(from: d, to: d)[d] ?? []
        XCTAssertEqual(shown.map(\.ml), [250, 200, 330])
        XCTAssertEqual(shown.map(\.kind), [.water, .coffee, .water])
        XCTAssertEqual(shown.map(\.app), ["Bottle", "Bottle", "Bottle"])
        XCTAssertEqual(shown.map(\.hour), [12, 13, 14])
        var rows = await repo.logEntries(day: d)
        XCTAssertEqual(rows.count, 3, "the day's older sum row is gone")
        var total = await repo.hydrationImportedTotal(day: d)
        XCTAssertEqual(total, 780)
        // One deleted in the other app.
        await repo.replaceImportedDrinks([drinks[0], drinks[2]], from: d, to: d)
        shown = await repo.importedDrinks(from: d, to: d)[d] ?? []
        rows = await repo.logEntries(day: d)
        total = await repo.hydrationImportedTotal(day: d)
        XCTAssertEqual(shown.count, 2)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(total, 580)
    }

    func testCaffeineMirrorAddsAndRemoves() async throws {
        let (repo, _) = try await repo()
        let a = CaffeineIntake(at: Date(), mg: 80), b = CaffeineIntake(at: Date(), mg: nil)
        await repo.mirrorCaffeine(old: [], new: [a, b], source: .tap)
        await repo.mirrorCaffeine(old: [a, b], new: [b], source: .tap)
        let rows = await repo.logEntries(day: NoopCycleDay.day()).filter { $0.item == "coffee" }
        XCTAssertEqual(rows.map(\.id), ["caffeine-\(b.id.uuidString)"])
    }

    func testMigrationCopiesHistoryOnceAndAgrees() async throws {
        let (repo, store) = try await repo()
        let suite = UserDefaults(suiteName: "LogBookDoorTests")!
        suite.removePersistentDomain(forName: "LogBookDoorTests")
        let d1 = day(-10), d2 = day(-9)
        _ = try await store.upsertJournal([
            JournalEntry(day: d1, question: "Meal", answeredYes: true, notes: nil, numericValue: 3),
            JournalEntry(day: d1, question: "Alcohol", answeredYes: false, notes: nil),
            JournalEntry(day: d2, question: "Screens in bed", answeredYes: true, notes: nil),
            JournalEntry(day: d2, question: "Coffee", answeredYes: true, notes: nil, numericValue: 2),
        ], deviceId: Repository.journalDeviceId)
        _ = try await store.upsertMetricSeries([MetricPoint(day: d2, key: MoodStore.moodKey, value: 2)],
                                               deviceId: MoodStore.moodDeviceId)

        await repo.migrateToLogBookIfNeeded(defaults: suite)
        await repo.migrateToLogBookIfNeeded(defaults: suite)
        suite.set(false, forKey: LogBook.migratedKey)
        await repo.migrateToLogBookIfNeeded(defaults: suite)

        let rows = await repo.logEntries(from: d1, to: d2)
        XCTAssertEqual(rows.filter { $0.item == "meal" }.map(\.amount), [3])
        XCTAssertEqual(rows.filter { $0.item == "alcohol" }.map(\.answer), [false])
        XCTAssertEqual(rows.filter { $0.item == "deviceInBed" }.map(\.answer), [true])
        XCTAssertEqual(rows.filter { $0.item == "coffee" }.map(\.amount), [2], "old coffee days survive as a count")
        XCTAssertEqual(rows.filter { $0.item == "mood" }.map(\.amount), [2])
        XCTAssertEqual(rows.count, 5, "running it again does not double anything")
        let parity = await audit(repo, days: 30)
        XCTAssertEqual(parity, [])
    }

    func testEditingAndDeletingFromTheTimelineKeepsOldStoresInStep() async throws {
        let (repo, _) = try await repo()
        let d = day(-5)
        let at = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970) + 9 * 3600
        await repo.addLogEntry(item: "alcohol", day: d, start: at)
        await repo.addLogEntry(item: "alcohol", day: d, start: at + 3600)
        var rows = await repo.logEntries(day: d)
        XCTAssertEqual(rows.compactMap(\.start), [at, at + 3600], "each copy keeps the chosen time")
        var parity = await audit(repo, days: 7)
        XCTAssertEqual(parity, [])

        await repo.deleteLogEntry(rows[0])
        rows = await repo.logEntries(day: d)
        XCTAssertEqual(rows.compactMap(\.start), [at + 3600], "the chosen one goes, not the newest")
        parity = await audit(repo, days: 7)
        XCTAssertEqual(parity, [])

        await repo.addLogEntry(item: "sauna", day: d, start: at)
        let sauna = await repo.logEntries(day: d).first { $0.item == "sauna" }
        XCTAssertEqual(sauna?.answer, true)
        XCTAssertEqual(sauna?.start, at)
        await repo.updateLogEntry(sauna!, start: at + 60, end: sauna!.end.map { $0 + 60 }, amount: nil, note: "hot")
        let moved = await repo.logEntries(day: d).first { $0.item == "sauna" }
        XCTAssertEqual(moved?.start, at + 60)
        XCTAssertEqual(moved?.note, "hot")
        await repo.updateLogEntry(moved!, start: at + 60, end: at + 1260, amount: nil, note: "hot")
        let timed = await repo.logEntries(day: d).first { $0.item == "sauna" }
        XCTAssertEqual(timed?.end, at + 1260, "an end after the start is kept")
        await repo.updateLogEntry(timed!, start: at + 60, end: at, amount: nil, note: "hot")
        let backwards = await repo.logEntries(day: d).first { $0.item == "sauna" }
        XCTAssertNil(backwards?.end, "an end before the start is dropped")
        await repo.deleteLogEntry(moved!)
        let journal = await repo.nativeJournalAnswers(day: d)
        XCTAssertNil(journal["Did you use a sauna?"], "the old journal forgets it too")
    }

    func testASecondSaunaTheSameDayAddsARowAndTheYesSurvivesRemovingOne() async throws {
        let (repo, _) = try await repo()
        let d = day(-5)
        let at = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970) + 9 * 3600
        await repo.addLogEntry(item: "sauna", day: d, start: at, end: at + 900)
        let first = await repo.logEntries(day: d).first!
        await repo.copyLogEntry(first, to: d, start: at + 3600)
        var rows = await repo.logEntries(day: d)
        XCTAssertEqual(rows.compactMap(\.start), [at, at + 3600], "the first keeps its time")

        await repo.deleteLogEntry(rows[0])
        rows = await repo.logEntries(day: d)
        XCTAssertEqual(rows.compactMap(\.start), [at + 3600])
        XCTAssertEqual(rows[0].end, at + 3600 + 900, "and keeps its end")
        XCTAssertEqual(rows[0].id, "j-\(d)-sauna", "the survivor carries the day's row, so the journal still finds it")
        var journal = await repo.nativeJournalAnswers(day: d)
        XCTAssertEqual(journal["Did you use a sauna?"], true)
        var parity = await audit(repo, days: 7)
        XCTAssertEqual(parity, [])

        await repo.deleteLogEntry(rows[0])
        journal = await repo.nativeJournalAnswers(day: d)
        XCTAssertNil(journal["Did you use a sauna?"])
        parity = await audit(repo, days: 7)
        XCTAssertEqual(parity, [])
    }

    func testLateCaffeineAnswersItselfAndLeavesWithTheLastLateCup() async throws {
        let (repo, _) = try await repo()
        let d = day(-5)
        let midnight = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970)
        await repo.addLogEntry(item: "tea", day: d, start: midnight + 9 * 3600)
        var late = await repo.logEntries(day: d).first { $0.item == "lateCaffeine" }
        XCTAssertNil(late, "a morning cup says nothing")

        await repo.addLogEntry(item: "tea", day: d, start: midnight + 18 * 3600)
        late = await repo.logEntries(day: d).first { $0.item == "lateCaffeine" }
        XCTAssertEqual(late?.answer, true)
        XCTAssertEqual(late?.source, "auto")
        var journal = await repo.nativeJournalAnswers(day: d)
        XCTAssertEqual(journal["Did you have caffeine late in the day?"], true)
        let shelved = await repo.logEntries(day: d)
        XCTAssertFalse(LogTimeline.shelf(shelved).contains { $0.item == "lateCaffeine" }, "it never sits on the shelf")

        let cup = await repo.logEntries(day: d).last { $0.item == "tea" && ($0.start ?? 0) > midnight + 12 * 3600 }!
        await repo.deleteLogEntry(cup)
        late = await repo.logEntries(day: d).first { $0.item == "lateCaffeine" }
        XCTAssertNil(late)
        journal = await repo.nativeJournalAnswers(day: d)
        XCTAssertNil(journal["Did you have caffeine late in the day?"])
    }

    func testAHeldOptionKeepsItsLengthAndNote() async throws {
        let (repo, _) = try await repo()
        let d = day(-5)
        let at = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970) + 9 * 3600
        await repo.addLogEntry(item: "sauna", day: d, start: at, end: at + 1200)
        let sauna = await repo.logEntries(day: d).first { $0.item == "sauna" }
        XCTAssertEqual(sauna?.end, at + 1200)
        await repo.addLogEntry(item: "alcohol", day: d, start: at, note: "Wine")
        let wine = await repo.logEntries(day: d).first { $0.item == "alcohol" }
        XCTAssertEqual(wine?.note, "Wine")
    }

    func testEveryLogHandsBackWhatAnUndoTakesAway() async throws {
        let (repo, _) = try await repo()
        let d = day(-5)
        let at = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970) + 9 * 3600
        var made = await repo.addLogEntry(item: "tea", day: d, start: at)
        XCTAssertEqual(made.count, 1)
        made = await repo.addLogEntry(item: "tea", day: d, start: at + 60)
        XCTAssertEqual(made.count, 1, "a second tea is its own row, so it can be undone alone")
        for row in made { await repo.deleteLogEntry(row) }
        var teas = await repo.logEntries(day: d).filter { $0.item == "tea" }
        XCTAssertEqual(teas.map(\.start), [at])

        // A journal answer with no time, then a tap: the tap takes the row, and undo clears it.
        await repo.saveJournalAnswer(day: d, question: "Did you take magnesium?", answeredYes: true)
        made = await repo.addLogEntry(item: "magnesium", day: d, start: at)
        XCTAssertEqual(made.map(\.item), ["magnesium"])
        teas = await repo.logEntries(day: d).filter { $0.item == "magnesium" }
        XCTAssertEqual(teas.first?.start, at)

        let cup = await repo.addLogEntry(item: "coffee", day: day(0), start: Int(Date().timeIntervalSince1970))
        XCTAssertEqual(cup.map(\.item), ["coffee"], "coffee is on the log by the time this returns")
        let saved = await repo.logEntries(day: day(0)).filter { $0.id == cup[0].id }
        XCTAssertEqual(saved.count, 1)
        for row in cup { await repo.deleteLogEntry(row) }
        let gone = await repo.logEntries(day: day(0)).filter { $0.id == cup[0].id }
        XCTAssertTrue(gone.isEmpty)
    }

    func testCoffeeAndWaterCountsReachTheJournalForInsights() async throws {
        let (repo, _) = try await repo()
        let d = day(-5)
        defer { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: d)) }
        let at = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970) + 9 * 3600
        let first = await repo.addLogEntry(item: "water", day: d, start: at, amount: 250, unit: "ml")
        await repo.addLogEntry(item: "water", day: d, start: at + 60, amount: 250, unit: "ml")
        var numbers = await repo.nativeJournalNumeric(day: d)
        XCTAssertEqual(numbers["Water"], 2)
        for row in first { await repo.deleteLogEntry(row) }
        numbers = await repo.nativeJournalNumeric(day: d)
        XCTAssertEqual(numbers["Water"], 1)
    }

    func testAnOlderHandAnsweredLateCaffeineStays() async throws {
        let (repo, _) = try await repo()
        let d = day(-6)
        await repo.saveJournalAnswer(day: d, question: "Did you have caffeine late in the day?", answeredYes: true)
        await repo.syncLateCaffeine(day: d)
        let late = await repo.logEntries(day: d).first { $0.item == "lateCaffeine" }
        XCTAssertEqual(late?.answer, true)
    }

    func testAnEntryMovesDayWithWhatBelongsToIt() async throws {
        let (repo, _) = try await repo()
        let from = day(-6), to = day(-8)
        defer { for k in [from, to] { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: k)) } }
        let at = Int(Repository.dayKeyDate(from)!.timeIntervalSince1970) + 9 * 3600
        let then = Int(Repository.dayKeyDate(to)!.timeIntervalSince1970) + 9 * 3600

        // Water keeps its row, and the day totals follow it.
        let water = await repo.addLogEntry(item: "water", day: from, start: at, amount: 300, unit: "ml")[0]
        let moved = await repo.moveLogEntry(water, to: to, start: then, end: nil, amount: 300, note: nil)
        XCTAssertEqual(moved?.id, water.id)
        XCTAssertEqual(moved?.day, to)
        XCTAssertEqual(moved?.start, then)
        var left = await repo.hydrationManualTotal(day: from), there = await repo.hydrationManualTotal(day: to)
        XCTAssertEqual(left, 0)
        XCTAssertEqual(there, 300)

        // A sauna is a journal answer: yes on the new day, nothing on the old one, its length kept.
        let sauna = await repo.addLogEntry(item: "sauna", day: from, start: at, end: at + 1200)[0]
        await repo.moveLogEntry(sauna, to: to, start: then, end: then + 1200, amount: nil, note: "hot")
        let old = await repo.logEntries(day: from), new = await repo.logEntries(day: to).first { $0.item == "sauna" }
        XCTAssertTrue(old.isEmpty)
        XCTAssertEqual(new?.end, then + 1200)
        XCTAssertEqual(new?.note, "hot")
        let before = await repo.nativeJournalAnswers(day: from), after = await repo.nativeJournalAnswers(day: to)
        XCTAssertNil(before["Did you use a sauna?"])
        XCTAssertEqual(after["Did you use a sauna?"], true)

        let parity = await audit(repo, days: 9)
        XCTAssertEqual(parity, [])

        // A tea takes the water it brought.
        let tea = await repo.addLogEntry(item: "tea", day: from, start: at)[0]
        let brought = await repo.hydrationManualTotal(day: from)
        XCTAssertGreaterThan(brought, 0)
        await repo.moveLogEntry(tea, to: to, start: then, end: nil, amount: tea.amount, note: nil)
        left = await repo.hydrationManualTotal(day: from)
        there = await repo.hydrationManualTotal(day: to)
        XCTAssertEqual(left, 0)
        XCTAssertEqual(there, 300 + brought)
    }

    func testWaterFromTheTimelineMovesAndCopies() async throws {
        let (repo, _) = try await repo()
        let d = day(-6), other = day(-7)
        defer { for k in [d, other] { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: k)) } }
        let at = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970) + 8 * 3600
        await repo.addLogEntry(item: "water", day: d, start: at, amount: 300, unit: "ml")
        let row = await repo.logEntries(day: d).first!
        XCTAssertEqual(row.start, at)
        await repo.copyLogEntry(row, to: other, start: nil)
        let copied = await repo.logEntries(day: other).first
        XCTAssertEqual(copied?.amount, 300)
        XCTAssertEqual(copied?.source, "copy")
        await repo.updateLogEntry(row, start: at + 600, end: nil, amount: 500, note: nil)
        let total = await repo.hydrationManualTotal(day: d)
        XCTAssertEqual(total, 500)
        XCTAssertEqual(Int(repo.hydrationEntries(day: d).first!.loggedAt.timeIntervalSince1970), at + 600)
    }

    // MARK: 12.3.1 audit

    /// B06: an edited weigh-in moves its own measurement; deleting it never takes another reading.
    func testEditedWeighInKeepsItsMeasurement() async throws {
        let (repo, store) = try await repo()
        let d = day(-11)
        let at = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970) + 8 * 3600
        await repo.addLogEntry(item: "weight", day: d, start: at, amount: 80, unit: "kg")
        _ = try await store.upsertBodyMeasurements([BodyMeasurementRow(id: "body-weight-\(at + 900)", deviceId: "my-whoop",
                                                                       ts: at + 900, kind: .weight, value: 81)])
        let rowRows = await repo.logEntries(day: d)
        let row = try XCTUnwrap(rowRows.first { $0.item == "weight" })
        await repo.updateLogEntry(row, start: at + 900, end: nil, amount: 79, note: nil)
        var body = try await store.bodyMeasurements(deviceId: "my-whoop").map(\.value).sorted()
        XCTAssertEqual(body, [79, 81], "Body shows the edit, beside the other reading")

        let editedRows = await repo.logEntries(day: d)
        let edited = try XCTUnwrap(editedRows.first { $0.item == "weight" })
        await repo.deleteLogEntry(edited)
        body = try await store.bodyMeasurements(deviceId: "my-whoop").map(\.value)
        XCTAssertEqual(body, [81], "only the edited weigh-in goes")
    }

    /// B11: a restored day's water (a total with no drinks behind it) survives an add and its undo.
    func testUndoKeepsRestoredWater() async throws {
        let (repo, store) = try await repo()
        let d = day(-9)
        defer { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: d)) }
        _ = try await store.upsertMetricSeries([MetricPoint(day: d, key: HydrationStore.key, value: 800)],
                                               deviceId: HydrationStore.sourceId)
        await repo.logHydration(amountMl: 200, day: d, at: Repository.dayKeyDate(d)!.addingTimeInterval(10 * 3600))
        var total = await repo.hydrationManualTotal(day: d)
        XCTAssertEqual(total, 1000)
        let entry = try XCTUnwrap(repo.hydrationEntries(day: d).first)
        await repo.deleteHydrationEntry(id: entry.id, day: d)
        total = await repo.hydrationManualTotal(day: d)
        XCTAssertEqual(total, 800)
    }

    /// B15: a glass moved to the day a late night gives it takes its Timeline row along.
    func testMovedWaterTakesItsTimelineRow() async throws {
        let (repo, _) = try await repo()
        let old = day(-13), new = day(-12)
        defer { for k in [old, new] { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: k)) } }
        await repo.logHydration(amountMl: 330, day: old, at: Repository.dayKeyDate(new)!.addingTimeInterval(7 * 3600))
        let entry = try XCTUnwrap(repo.hydrationEntries(day: old).first)
        await repo.moveHydrationEntries([entry], from: old, to: new)
        let oldRows = await repo.logEntries(day: old)
        XCTAssertTrue(oldRows.filter { $0.item == "water" }.isEmpty)
        let rowRows = await repo.logEntries(day: new)
        let row = try XCTUnwrap(rowRows.first { $0.item == "water" })
        await repo.deleteLogEntry(row)
        XCTAssertTrue(repo.hydrationEntries(day: new).isEmpty)
        let total = await repo.hydrationManualTotal(day: new)
        XCTAssertEqual(total, 0)
    }

    /// B16: a coffee moved on the Timeline takes its water along, and both go on delete.
    func testRetimedCoffeeKeepsItsWater() async throws {
        let (repo, _) = try await repo()
        let at = Repository.dayKeyDate(day(-14))!.addingTimeInterval(9 * 3600)
        let d = NoopCycleDay.day(for: at)
        defer { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: d)) }
        let logged = await repo.logDrink(.coffee, ml: 350, at: at)
        let row = try XCTUnwrap(logged.side.first)
        let later = Int(at.timeIntervalSince1970) + 900
        await repo.updateLogEntry(row, start: later, end: nil, amount: row.amount, note: row.note)
        XCTAssertEqual(repo.hydrationEntries(day: d).map { Int($0.loggedAt.timeIntervalSince1970) }, [later])
        let movedRows = await repo.logEntries(day: d)
        let moved = try XCTUnwrap(movedRows.first { $0.id == row.id })
        await repo.deleteLogEntry(moved)
        XCTAssertTrue(repo.hydrationEntries(day: d).isEmpty, "the coffee's water goes with it")
    }

    /// B17: Undo or Copy on the Timeline brings juice back as juice.
    func testTimelineUndoKeepsTheDrink() async throws {
        let (repo, _) = try await repo()
        let at = Repository.dayKeyDate(day(-15))!.addingTimeInterval(11 * 3600)
        let d = NoopCycleDay.day(for: at)
        defer { UserDefaults.standard.removeObject(forKey: HydrationStore.entriesKey(forDay: d)) }
        _ = await repo.logDrink(.juice, ml: 500, at: at)
        let rowRows = await repo.logEntries(day: d)
        let row = try XCTUnwrap(rowRows.first { $0.item == "water" })
        await repo.deleteLogEntry(row)
        // What the Timeline's Undo does.
        await repo.addLogEntry(item: row.item, day: row.day, start: row.start, amount: row.amount, unit: row.unit,
                               answer: row.answer, note: row.note, source: .sheet)
        XCTAssertEqual(repo.hydrationEntries(day: d).map(\.kind), [.juice])
        let total = await repo.hydrationManualTotal(day: d)
        XCTAssertEqual(total, 450)
    }

    // MARK: Timeline Undo puts back the same record (audit recheck)

    /// What the Timeline does: keep the row as it was, delete it, Undo.
    private func deleteAndUndo(_ repo: Repository, _ row: LogEntryRow) async {
        let kept = repo.deletedLogEntry(row)
        await repo.deleteLogEntry(row)
        await repo.restoreLogEntry(kept)
    }

    /// B06: a weigh-in moved onto another reading's time, deleted and undone: both readings stay.
    func testUndoOfAMovedWeighInKeepsTheOtherReading() async throws {
        let (repo, store) = try await repo()
        let d = day(-11)
        let at = Int(Repository.dayKeyDate(d)!.timeIntervalSince1970) + 8 * 3600
        await repo.addLogEntry(item: "weight", day: d, start: at, amount: 80, unit: "kg")
        await repo.addLogEntry(item: "weight", day: d, start: at + 900, amount: 81, unit: "kg")
        let got1 = await repo.logEntries(day: d)
        let first = try XCTUnwrap(got1.first { $0.item == "weight" && $0.amount == 80 })
        await repo.updateLogEntry(first, start: at + 900, end: nil, amount: 79, note: nil)
        let got2 = await repo.logEntries(day: d)
        let moved = try XCTUnwrap(got2.first { $0.id == first.id })
        await deleteAndUndo(repo, moved)
        let body = try await store.bodyMeasurements(deviceId: "my-whoop").map(\.value).sorted()
        XCTAssertEqual(body, [79, 81])
        let rows = await repo.logEntries(day: d).filter { $0.item == "weight" }.compactMap(\.amount).sorted()
        XCTAssertEqual(rows, [79, 81])
    }

    /// A completed fast deleted and undone stays closed.
    func testUndoOfACompletedFastKeepsItsEnd() async throws {
        let (repo, _) = try await repo()
        let d = day(-17)
        let start = Repository.dayKeyDate(d)!.addingTimeInterval(8 * 3600)
        let got3 = await repo.startFast(day: d, start: start)
        let fast = try XCTUnwrap(got3)
        await repo.endFast(fast, at: start.addingTimeInterval(12 * 3600))
        let got4 = await repo.logEntries(day: d)
        let ended = try XCTUnwrap(got4.first { $0.id == fast.id })
        await deleteAndUndo(repo, ended)
        let got5 = await repo.logEntries(day: d)
        let back = try XCTUnwrap(got5.first { $0.item == FastLog.item })
        XCTAssertEqual(back.id, fast.id)
        XCTAssertEqual(back.end, Int(start.timeIntervalSince1970) + 12 * 3600)
    }

    /// B17: a 350 ml coffee deleted and undone brings back 350 ml, not a usual cup.
    func testUndoOfACoffeeBringsBackItsWater() async throws {
        let (repo, _) = try await repo()
        let at = Repository.dayKeyDate(day(-18))!.addingTimeInterval(9 * 3600)
        let d = NoopCycleDay.day(for: at)
        let got6 = await repo.logDrink(.coffee, ml: 350, at: at)
        let row = try XCTUnwrap(got6.side.first)
        await deleteAndUndo(repo, row)
        XCTAssertEqual(repo.hydrationEntries(day: d).map(\.amountMl), [350])
        let got7 = await repo.logEntries(day: d)
        XCTAssertTrue(got7.contains { $0.id == row.id }, "the coffee keeps its id")
    }

    /// B16: a coffee moved half a second from another, then deleted: the other keeps its water.
    func testDeletingAMovedCoffeeLeavesTheNearbyOnesWater() async throws {
        let (repo, _) = try await repo()
        let at = Repository.dayKeyDate(day(-19))!.addingTimeInterval(9 * 3600)
        let d = NoopCycleDay.day(for: at)
        let got8 = await repo.logDrink(.coffee, ml: 350, at: at)
        let row = try XCTUnwrap(got8.side.first)
        _ = await repo.logDrink(.coffee, ml: 120, at: at.addingTimeInterval(900.5))
        await repo.updateLogEntry(row, start: Int(at.timeIntervalSince1970) + 900, end: nil, amount: row.amount, note: row.note)
        let got9 = await repo.logEntries(day: d)
        let moved = try XCTUnwrap(got9.first { $0.id == row.id })
        await repo.deleteLogEntry(moved)
        XCTAssertEqual(repo.hydrationEntries(day: d).map(\.amountMl), [120])
    }

    /// B17: a juice whose note was edited, deleted and undone, is juice again: 450 ml of 500 counted.
    func testUndoOfARenamedJuiceKeepsItsCredit() async throws {
        let (repo, _) = try await repo()
        let at = Repository.dayKeyDate(day(-20))!.addingTimeInterval(11 * 3600)
        let d = NoopCycleDay.day(for: at)
        _ = await repo.logDrink(.juice, ml: 500, at: at)
        let got10 = await repo.logEntries(day: d)
        let row = try XCTUnwrap(got10.first { $0.item == "water" })
        await repo.updateLogEntry(row, start: row.start, end: nil, amount: row.amount, note: "Orange juice")
        let got11 = await repo.logEntries(day: d)
        let renamed = try XCTUnwrap(got11.first { $0.id == row.id })
        await deleteAndUndo(repo, renamed)
        XCTAssertEqual(repo.hydrationEntries(day: d).map(\.kind), [.juice])
        let total = await repo.hydrationManualTotal(day: d)
        XCTAssertEqual(total, 450)
        let got12 = await repo.logEntries(day: d)
        XCTAssertEqual(got12.first { $0.id == row.id }?.note, "Orange juice")
    }

    /// B11: a restored day's water counts on the water screen as in the history.
    func testTheWaterScreenCountsRestoredWater() {
        let day = HydrationDay(entries: [], importedMl: 0, foodMl: 0, need: HydrationEngine.need(body: .init(age: 35, sex: "", weightKg: 70), pal: nil, weather: nil),
                               window: HydrationEngine.window(todayWake: nil, recentWakes: [], recentBeds: []), shape: [],
                               glassMl: 250, usuals: [], restoredMl: 800)
        XCTAssertEqual(day.drankMl, 800)
    }

    func testHealthRowsAreReadOnly() async throws {
        let (repo, _) = try await repo()
        let d = day(-8)
        await repo.setImportedHydration([d: 900])
        let row = await repo.logEntries(day: d).first!
        let removed = await repo.deleteLogEntry(row)
        XCTAssertFalse(removed)
    }
}

final class LogTimelineTests: XCTestCase {
    private func row(_ id: String, _ item: String, at: Int?, amount: Double? = nil, unit: String? = nil, answer: Bool? = nil) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: "d", item: item, day: "x", start: at, amount: amount, unit: unit, answer: answer, source: "tap", createdAt: 0)
    }

    func testCloseEntriesClusterAndTheirTotalsAdd() {
        let rows = [row("a", "water", at: 1000, amount: 250, unit: "ml"), row("b", "water", at: 1600, amount: 500, unit: "ml"),
                    row("c", "coffee", at: 2000)]
        let nodes = LogTimeline.nodes(rows: rows, spans: [], now: nil)
        XCTAssertEqual(nodes.count, 1)
        guard case .cluster(let group) = nodes[0] else { return XCTFail() }
        XCTAssertEqual(LogTimeline.summary(group) { $0 == "water" ? "Water" : "Coffee" }, "Water 750 ml · Coffee")
    }

    func testFoodsGatherIntoMealsApartFromOtherEntries() {
        let rows = [row("a", "food", at: 1000, amount: 180, unit: "kcal"), row("b", "coffee", at: 1200),
                    row("c", "food", at: 1000 + 40 * 60, amount: 150, unit: "kcal"),
                    row("d", "food", at: 5 * 3600, amount: 610, unit: "kcal")]
        let nodes = LogTimeline.nodes(rows: rows, spans: [], now: nil)
        XCTAssertEqual(nodes.map(\.id), ["meal-a", "b", "meal-d"])
        guard case .meal(let breakfast) = nodes[0] else { return XCTFail() }
        XCTAssertEqual(breakfast.map(\.id), ["a", "c"])
    }

    func testTonightMarksAreOnlyThoseStillAhead() {
        let h = 3600
        // Usual bedtime 23:15; at 17:30 both are ahead, at 21:00 only bed, after midnight none.
        XCTAssertEqual(LogTimeline.ahead(bedtime: 23 * 60 + 15, dayStart: 0, now: 17 * h + 1800, eats: true).map(\.kind), ["kitchen", "bedtime"])
        XCTAssertEqual(LogTimeline.ahead(bedtime: 23 * 60 + 15, dayStart: 0, now: 21 * h, eats: true).map(\.kind), ["bedtime"])
        XCTAssertEqual(LogTimeline.ahead(bedtime: 23 * 60 + 15, dayStart: 0, now: 17 * h, eats: false).map(\.kind), ["bedtime"])
        // A 00:30 bedtime belongs to tonight, not to this morning.
        XCTAssertEqual(LogTimeline.ahead(bedtime: 30, dayStart: 0, now: 20 * h, eats: true).map(\.at), [21 * h + 1800, 24 * h + 1800])
    }

    func testEveryEmptyHourGetsARowAndBusyOnesDoNot() {
        let h = 3600
        let nodes = LogTimeline.nodes(rows: [row("a", "tea", at: 8 * h + 600)], spans: [], now: 10 * h + 300, dayStart: 0)
        let ids = nodes.map(\.id)
        XCTAssertEqual(ids.prefix(5), ["hour-\(6 * h)", "hour-\(7 * h)", "a", "hour-\(9 * h)", "now"])
        XCTAssertEqual(ids.last, "hour-\(23 * h)")
        XCTAssertFalse(ids.contains("hour-\(10 * h)"), "the hour we are in shows as now")
        XCTAssertEqual(LogTimeline.nodeID(at: 9 * h + 60, in: nodes), "hour-\(9 * h)")
    }

    func testSomethingThatLastsHoldsItsHoursAndStandsAlone() {
        let h = 3600
        var sauna = row("s", "sauna", at: 13 * h)
        sauna.end = 15 * h + 1800
        let rows = [row("w", "water", at: 13 * h + 600, amount: 250, unit: "ml"), sauna]
        let ids = LogTimeline.nodes(rows: rows, spans: [], now: nil, dayStart: 0).map(\.id)
        XCTAssertTrue(ids.contains("s") && ids.contains("w"), "a timed entry never folds into a cluster")
        for hour in [13, 14, 15] { XCTAssertFalse(ids.contains("hour-\(hour * h)"), "\(hour):00 is inside the sauna") }
        XCTAssertTrue(ids.contains("hour-\(16 * h)"))
    }

    func testAPlanTakesItsPlaceAndItsHours() {
        let h = 3600
        let nodes = LogTimeline.nodes(rows: [], spans: [], now: nil, dayStart: 0, plans: [(id: "p", start: 17 * h, end: 18 * h + 900)])
        let ids = nodes.map(\.id)
        XCTAssertTrue(ids.contains("plan-p"))
        XCTAssertFalse(ids.contains("hour-\(17 * h)"))
        XCTAssertFalse(ids.contains("hour-\(18 * h)"))
        XCTAssertEqual(ids.firstIndex(of: "plan-p"), ids.firstIndex(of: "hour-\(16 * h)").map { $0 + 1 })
    }

    func testAnEarlyEntryStartsTheRailEarlier() {
        let nodes = LogTimeline.nodes(rows: [row("a", "tea", at: 3 * 3600)], spans: [], now: nil, dayStart: 0)
        XCTAssertEqual(nodes.first?.id, "a")
    }

    func testLateCaffeineFollowsYourRoutine() {
        // Asleep 23:00, up 07:00: late from 15:00.
        XCTAssertFalse(LogTimeline.isLateCaffeine(minute: 14 * 60, bedtime: 23 * 60, wake: 7 * 60))
        XCTAssertTrue(LogTimeline.isLateCaffeine(minute: 18 * 60, bedtime: 23 * 60, wake: 7 * 60))
        XCTAssertTrue(LogTimeline.isLateCaffeine(minute: 2 * 60, bedtime: 23 * 60, wake: 7 * 60))
        XCTAssertFalse(LogTimeline.isLateCaffeine(minute: 8 * 60, bedtime: 23 * 60, wake: 7 * 60))
        XCTAssertEqual(LogTimeline.caffeineCutoff(bedtime: 23 * 60), 15 * 60)
        XCTAssertEqual(LogTimeline.caffeineCutoff(bedtime: 3 * 60 + 39), 19 * 60 + 39, "a bedtime past midnight")
        // Asleep 05:00, up 14:00: late from 21:00.
        XCTAssertFalse(LogTimeline.isLateCaffeine(minute: 15 * 60, bedtime: 5 * 60, wake: 14 * 60))
        XCTAssertFalse(LogTimeline.isLateCaffeine(minute: 18 * 60, bedtime: 5 * 60, wake: 14 * 60))
        XCTAssertTrue(LogTimeline.isLateCaffeine(minute: 22 * 60, bedtime: 5 * 60, wake: 14 * 60))
        XCTAssertTrue(LogTimeline.isLateCaffeine(minute: 3 * 60, bedtime: 5 * 60, wake: 14 * 60))
    }

    func testUsualMinuteWrapsAroundMidnight() {
        XCTAssertEqual(LogTimeline.usualMinute([23 * 60 + 50, 10]), 0)
        XCTAssertEqual(LogTimeline.usualMinute([60, 120]), 90)
        XCTAssertNil(LogTimeline.usualMinute([]))
    }

    func testHoldOptionsExistForTheTilesThatNeedThem() {
        XCTAssertEqual(LogCatalog.options(for: "sauna").first?.minutes, 10)
        XCTAssertEqual(LogCatalog.options(for: "coffee").first?.unit, "mg")
        XCTAssertEqual(LogCatalog.options(for: "alcohol").first?.note, "Beer")
        XCTAssertTrue(LogCatalog.options(for: "zinc").isEmpty)
    }

    func testNoAnswersAndUntimedStayOffTheRail() {
        let rows = [row("n", "alcohol", at: nil, answer: false), row("s", "sauna", at: nil, answer: true)]
        XCTAssertTrue(LogTimeline.nodes(rows: rows, spans: [], now: nil).isEmpty)
        XCTAssertEqual(LogTimeline.shelf(rows).map(\.id), ["s"])
    }

    func testASpanHoldsTheRailOpenUntilItEnds() {
        let h = 3600
        let span = LogTimeline.Span(id: "w", kind: .workout, title: "Run", symbol: "figure.run", start: 8 * h, end: 10 * h)
        let nodes = LogTimeline.nodes(rows: [row("a", "tea", at: 11 * h)], spans: [span], now: nil)
        XCTAssertEqual(nodes.map(\.id), ["w", "a"], "an hour after the run ends is no gap")
    }

    func testHeadlineSaysTheDayInOneLine() {
        let h = 3600
        let sleep = LogTimeline.Span(id: "s", kind: .sleep, title: "Sleep", symbol: "moon", start: 0, end: 7 * h, began: -h / 2)
        let rows = [row("a", "water", at: 1, amount: 750, unit: "ml"), row("b", "coffee", at: 2), row("c", "coffee", at: 3),
                    row("d", "sauna", at: nil, answer: true), row("n", "alcohol", at: nil, answer: false)]
        XCTAssertEqual(LogTimeline.headline(rows: rows, spans: [sleep]), "7h 30m asleep · 750 ml water · 2 coffees · 1 more")
        XCTAssertEqual(LogTimeline.headline(rows: [], spans: []), "")
    }

    func testUsualsPreferWhatYouLogNearThisHourThenStarters() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let at8 = 8 * 3600, at20 = 20 * 3600
        let history = [row("a", "wine", at: at20), row("b", "wine", at: at20), row("c", "tea", at: at8)]
        XCTAssertEqual(LogTimeline.usuals(history: history, minute: 8 * 60, weekday: 2, calendar: cal, limit: 3), ["tea", "wine", "water"])
        XCTAssertEqual(LogTimeline.usuals(history: history, minute: 20 * 60, weekday: 2, calendar: cal, limit: 2), ["wine", "tea"])
        XCTAssertEqual(LogTimeline.usuals(history: [], minute: 8 * 60, weekday: 2, calendar: cal, limit: 2), ["water", "coffee"])
    }

    func testWithTwoWeeksOfHistoryTheMomentDecidesNotTheTotal() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        var history: [LogEntryRow] = []
        for d in 0..<30 {
            history.append(row("w\(d)", "wine", at: d * 86_400 + 20 * 3600))
            history.append(row("x\(d)", "wine", at: d * 86_400 + 21 * 3600))
            history.append(row("c\(d)", "coffee", at: d * 86_400 + 8 * 3600))
        }
        XCTAssertEqual(LogTimeline.usuals(history: history, minute: 8 * 60, weekday: 3, calendar: cal, limit: 1), ["coffee"], "wine is logged twice as often, but not at 8")
        XCTAssertEqual(LogTimeline.usuals(history: history, minute: 20 * 60, weekday: 3, calendar: cal, limit: 1), ["wine"])
    }

    func testStagesDecodeAndBadJsonIsNothing() {
        XCTAssertEqual(LogTimeline.stages(json: #"[{"start":1,"end":2,"stage":"deep"}]"#).first?.stage, "deep")
        XCTAssertTrue(LogTimeline.stages(json: "nope").isEmpty)
    }

    func testAMomentOnTheRibbonSaysWhatHappenedThere() {
        let h = 3600
        let sleep = LogTimeline.Span(id: "s", kind: .sleep, title: "Sleep", symbol: "moon", start: 0, end: 7 * h)
        let rows = [row("a", "water", at: 8 * h, amount: 250, unit: "ml")]
        let name: (String) -> String = { $0 == "water" ? "Water" : $0 }
        XCTAssertEqual(LogTimeline.moment(at: 3 * h, rows: rows, spans: [sleep], name: name), "Sleep")
        XCTAssertEqual(LogTimeline.moment(at: 8 * h + 600, rows: rows, spans: [sleep], name: name), "Water 250 ml")
        XCTAssertEqual(LogTimeline.moment(at: 12 * h, rows: rows, spans: [sleep], name: name), "")
    }

    func testAutomaticItemsAreNeverOffered() {
        let rows = [row("a", "lateCaffeine", at: nil, answer: true), row("b", "tea", at: nil)]
        XCTAssertFalse(LogTimeline.usuals(history: rows, minute: 8 * 60, weekday: 2).contains("lateCaffeine"))
    }

    func testIdenticalEntriesStackAndDifferentOnesDoNot() {
        let rows = [row("a", "alcohol", at: 1), row("b", "alcohol", at: 2), row("c", "water", at: 3, amount: 250, unit: "ml"),
                    row("d", "water", at: 4, amount: 330, unit: "ml"), row("e", "alcohol", at: 5)]
        XCTAssertEqual(LogTimeline.stacks(rows).map { $0.map(\.id) }, [["a", "b", "e"], ["c"], ["d"]])
    }

    func testDockPutsPinsFirstThenWaterThenLearned() {
        XCTAssertEqual(LogTimeline.dock(pinned: ["sauna"], learned: ["tea", "water"], limit: 3), ["sauna", "water", "tea"])
        XCTAssertEqual(LogTimeline.dock(pinned: [], learned: ["tea"], limit: 2), ["water", "tea"])
    }
}

final class LogInputTests: XCTestCase {
    private func top(_ text: String, now: Int = 12 * 60) -> LogInput.Parsed? { LogInput.results(text, items: LogCatalog.items, nowMinute: now).first?.parsed }
    private func ids(_ text: String) -> [String] { LogInput.results(text, items: LogCatalog.items, nowMinute: 12 * 60).map(\.item.id) }

    /// The word lists live in `NearWordTests`; this is the field itself.
    func testMisspeltWordsFindTheItemAndRealWordsDoNot() {
        for (typed, id) in [("cofee", "coffee"), ("wter", "water"), ("magnesuim", "magnesium"), ("cold showr", "coldShower"),
                            ("ice baht", "iceBath"), ("migrane", "headache"), ("protien shake", "protein")] {
            XCTAssertEqual(ids(typed).first, id, typed)
        }
        for typed in ["cake", "steak", "metal", "message", "creative", "cooking"] { XCTAssertEqual(ids(typed), [], typed) }
    }

    func testAliasesAndPrefixesFindTheItem() {
        XCTAssertEqual(ids("esp").first, "coffee")
        XCTAssertEqual(ids("flat white").first, "coffee")
        XCTAssertEqual(ids("sau").first, "sauna")
        XCTAssertEqual(ids("beers").first, "alcohol")
    }

    func testASlipOfOneLetterStillLands() {
        XCTAssertEqual(ids("saunna").first, "sauna")
    }

    func testQuantitiesAreRead() {
        XCTAssertEqual(top("2 beers")?.count, 2)
        XCTAssertEqual(top("20 min sauna")?.minutes, 20)
        XCTAssertEqual(top("1.5 h sauna")?.minutes, 90)
        XCTAssertEqual(top("500 ml")?.amount, 500)
        XCTAssertEqual(ids("500 ml"), ["water"])
        XCTAssertEqual(top("1.5 l water")?.amount, 1500)
        XCTAssertEqual(top("coffee 95 mg")?.unit, "mg")
    }

    func testABareWeightFollowsTheUnitSetting() {
        XCTAssertEqual(LogInput.parse("weight 80", nowMinute: 0, pounds: false).amount, 80)
        let lb = LogInput.parse("weight 180", nowMinute: 0, pounds: true)
        XCTAssertEqual(lb.unit, "kg")
        XCTAssertEqual(UnitFormatter.kgToPounds(lb.amount ?? 0), 180, accuracy: 1e-9, "stored in kg, reads back as typed")
        // A unit typed wins over the setting.
        XCTAssertEqual(LogInput.parse("weight 80 kg", nowMinute: 0, pounds: true).amount, 80)
        XCTAssertEqual(UnitFormatter.kgToPounds(LogInput.parse("weight 180 lb", nowMinute: 0, pounds: false).amount ?? 0),
                       180, accuracy: 1e-9)
    }

    func testTheWeightLineSaysTheWearersUnit() {
        var p = LogInput.Parsed()
        p.amount = 80
        p.unit = "kg"
        XCTAssertEqual(LogInput.describe(p, clock: { _ in "" }, pounds: false), "80 kg")
        XCTAssertEqual(LogInput.describe(p, clock: { _ in "" }, pounds: true), "176.4 lb")
    }

    func testTimesTakeTheOneThatHasJustBeen() {
        XCTAssertEqual(top("coffee at 9", now: 10 * 60)?.atMinute, 9 * 60)
        XCTAssertEqual(top("coffee at 9", now: 22 * 60)?.atMinute, 21 * 60)
        XCTAssertEqual(top("coffee at 7pm", now: 22 * 60)?.atMinute, 19 * 60)
    }

    func testSeveralThingsGiveOneRowEach() {
        XCTAssertEqual(ids("coffee and magnesium"), ["coffee", "magnesium"])
    }

    func testQuestionsAreNotLogs() {
        XCTAssertTrue(LogInput.isQuestion("why am I tired"))
        XCTAssertTrue(LogInput.isQuestion("coffee?"))
        XCTAssertFalse(LogInput.isQuestion("coffee"))
        XCTAssertTrue(ids("why am I tired").isEmpty)
    }

    func testNothingMatchesNonsense() {
        XCTAssertTrue(ids("zzzqq").isEmpty)
    }

    private func checked(_ g: [LogGuess], _ text: String) -> [(item: LogItem, parsed: LogInput.Parsed)] {
        LogInput.checked(g, text: text, items: LogCatalog.items)
    }

    func testAModelCannotInventANumber() {
        let rows = checked([LogGuess(thing: "coffee", count: 2, milligrams: 200, minutes: 45)], "two flat whites after the gym")
        XCTAssertEqual(rows.first?.item.id, "coffee")
        XCTAssertEqual(rows.first?.parsed.count, 2, "two was said")
        XCTAssertNil(rows.first?.parsed.amount, "200 mg was not")
        XCTAssertNil(rows.first?.parsed.minutes, "45 minutes was not")
    }

    func testNumbersThatWereSaidSurvive() {
        let rows = checked([LogGuess(thing: "water", millilitres: 500), LogGuess(thing: "sauna", minutes: 20, hour24: 21)],
                           "drank 500ml then 20 min sauna at 9pm")
        XCTAssertEqual(rows.map(\.item.id), ["water", "sauna"])
        XCTAssertEqual(rows[0].parsed.amount, 500)
        XCTAssertEqual(rows[1].parsed.minutes, 20)
        XCTAssertEqual(rows[1].parsed.atMinute, 21 * 60, "21:00 is the 9pm that was said")
    }

    func testAThingTheCatalogDoesNotKnowIsDropped() {
        XCTAssertTrue(checked([LogGuess(thing: "unicorn tears")], "had unicorn tears").isEmpty)
    }

    func testTheModelIsOnlyAskedWhenItCanAddSomething() {
        XCTAssertFalse(LogInput.worthAsking("coffee", ruleResults: 1))
        XCTAssertFalse(LogInput.worthAsking("why am I tired", ruleResults: 0))
        XCTAssertTrue(LogInput.worthAsking("had a nice stroll", ruleResults: 0))
        XCTAssertTrue(LogInput.worthAsking("two coffees after the gym", ruleResults: 1))
    }
}

final class LogModelAnswerTests: XCTestCase {
    /// Sports are the app's own items and not in the catalog, so only what the catalog holds is checked here.
    func testCatalogNamesTheModelKnowsFindTheirItem() {
        let catalog = Set(LogCatalog.items.map(\.name))
        for name in LogModelAnswer.names where catalog.contains(name) {
            XCTAssertEqual(LogInput.checked([LogGuess(thing: name, kilograms: 80, moodScore: 3)], text: "\(name) 80", items: LogCatalog.items).first?.item.name, name)
        }
    }

    func testGrammarOffersEveryName() {
        XCTAssertEqual(LogModelAnswer.names.filter { !LogModelAnswer.grammar.contains("\"\\\"\($0)\\\"\"") }, [])
    }
}

final class LogInputCheckedTests: XCTestCase {
    private func read(_ guess: LogGuess, _ text: String) -> LogInput.Parsed? {
        LogInput.checked([guess], text: text, items: LogCatalog.items).first?.parsed
    }

    func testMinutesSaidInOtherWordsSurvive() {
        for (text, minutes) in [("ran for 2 hours", 120), ("run 1h20", 80), ("half an hour run", 30),
                                ("an hour and a half run", 90), ("ran for two hours", 120), ("run 1.5 hours", 90),
                                ("ran for twenty minutes", 20)] {
            XCTAssertEqual(read(LogGuess(thing: "Stretching", minutes: minutes), text)?.minutes, minutes, text)
        }
    }

    func testMillilitresSaidInOtherWordsSurvive() {
        for (text, ml) in [("had a pint of water", 568), ("2 pints of water", 1136), ("half a litre of water", 500),
                           ("1.5 l of water", 1500)] {
            XCTAssertEqual(read(LogGuess(thing: "Water", millilitres: ml), text)?.amount, Double(ml), text)
        }
    }

    func testACountOnlyLandsOnACountedItem() {
        XCTAssertEqual(read(LogGuess(thing: "Coffee", count: 2), "2 coffees")?.count, 2)
        XCTAssertEqual(read(LogGuess(thing: "Stretching", count: 3), "3 sets of stretches")?.count, 1)
    }

    func testNumbersNobodySaidStayDropped() {
        XCTAssertNil(read(LogGuess(thing: "Stretching", minutes: 45), "did some stretching")?.minutes)
        XCTAssertNil(read(LogGuess(thing: "Water", millilitres: 500), "had some water")?.amount)
    }
}

final class LogSuggestionTests: XCTestCase {
    private func ids(_ text: String, _ habits: LogHabits = LogHabits()) -> [String] {
        LogInput.results(text, items: LogCatalog.items, nowMinute: 12 * 60, habits: habits).map(\.item.id)
    }
    private func item(_ id: String) -> LogItem { LogCatalog.items.first { $0.id == id }! }

    func testFirstLettersFindItAndCarryTheNumber() {
        let hit = LogInput.results("2 cof", items: LogCatalog.items, nowMinute: 720).first
        XCTAssertEqual(hit?.item.id, "coffee")
        XCTAssertEqual(hit?.parsed.count, 2)
    }

    func testAMinuteWordHalfTypedIsStillMinutes() {
        XCTAssertEqual(LogInput.parse("20 mi", nowMinute: 0).minutes, 20)
        XCTAssertEqual(LogInput.parse("1 ho", nowMinute: 0).minutes, 60)
        XCTAssertEqual(LogInput.parse("500 m", nowMinute: 0).unit, "ml")
    }

    func testWordsInFrontDoNotHideIt() {
        XCTAssertEqual(ids("had a cof").first, "coffee")
        XCTAssertEqual(LogInput.results("had 2 cof", items: LogCatalog.items, nowMinute: 720).first?.parsed.count, 2)
    }

    func testWhatYouUseMostComesFirstWithinAMatchKind() {
        let first = ids("c")
        XCTAssertGreaterThan(first.count, 1)
        let other = first[1]
        var habits = LogHabits()
        habits.usage[other] = 5
        XCTAssertEqual(ids("c", habits).first, other)
    }

    func testOnePickTeachesAndUndoForgets() {
        let coffee = item("coffee")
        XCTAssertFalse(ids("morning fuel").contains("coffee"))
        var habits = LogHabits()
        habits.picked(coffee, query: "morning fuel")
        XCTAssertEqual(ids("morning fuel", habits).first, "coffee")
        XCTAssertEqual(ids("morn", habits).first, "coffee")
        habits.undo(coffee, query: "morning fuel")
        XCTAssertFalse(ids("morning fuel", habits).contains("coffee"))
    }

    func testAPickDoesNotTeachItsOwnName() {
        var habits = LogHabits()
        habits.picked(item("coffee"), query: "coffee")
        XCTAssertTrue(habits.words.isEmpty)
    }

    func testANumberAloneOffersWhatYouUseMost() {
        var habits = LogHabits()
        habits.usage["coffee"] = 3
        XCTAssertEqual(ids("20 min", habits), ["coffee"])
    }
}

final class LogSheetLearningTests: XCTestCase {
    private let hour = 3600
    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    private let base = 1_780_000_000 - 1_780_000_000 % 86_400

    private func row(_ item: String, _ start: Int) -> LogEntryRow {
        LogEntryRow(id: "\(item)\(start)", deviceId: LogBook.deviceId, item: item, day: "d", start: start,
                    source: "sheet", createdAt: start)
    }

    func testTilesFollowWakingNotTheClock() {
        // Wakes at 16:00, has a coffee an hour later, and melatonin twelve hours after that.
        var wakes: [Int] = [], history: [LogEntryRow] = []
        for day in 0..<20 {
            let wake = base + day * 86_400 + 16 * hour
            wakes.append(wake)
            history.append(row("coffee", wake + hour))
            history.append(row("melatonin", wake + 12 * hour))
        }
        let now = base + 20 * 86_400 + 17 * hour
        wakes.append(now - hour)
        let first = LogTimeline.usuals(history: history, minute: 17 * 60, weekday: 2, now: now, wakes: wakes, calendar: utc).first
        XCTAssertEqual(first, "coffee")
    }

    func testWeighInIsOfferedAfterWakingUntilDone() {
        var wakes: [Int] = [], weighIns: [Int] = []
        for day in 0..<10 {
            let wake = base + day * 86_400 + 7 * hour
            wakes.append(wake)
            weighIns.append(wake + 600)
        }
        let wake = base + 10 * 86_400 + 7 * hour
        wakes.append(wake)
        XCTAssertTrue(LogTimeline.weighInDue(weighIns: weighIns, wakes: wakes, now: wake + 300, calendar: utc))
        XCTAssertFalse(LogTimeline.weighInDue(weighIns: weighIns + [wake + 300], wakes: wakes, now: wake + 900, calendar: utc))
        XCTAssertFalse(LogTimeline.weighInDue(weighIns: weighIns, wakes: wakes, now: wake + 6 * hour, calendar: utc))
    }

    func testNobodyWhoNeverWeighsIsAsked() {
        XCTAssertFalse(LogTimeline.weighInDue(weighIns: [base], wakes: [base - 600], now: base + 60, calendar: utc))
    }

    func testTypedSentencesNeverBecomeTiles() {
        let dock = LogTimeline.dock(pinned: ["q:My mom was sick all week", "q:10 min running", "q:Padel"], learned: [])
        XCTAssertEqual(dock, ["q:Padel", "water"])
    }

    func testPlacesAreFoundByWhatYouCallThem() {
        XCTAssertEqual(LogDestination.found(in: "blood work"), [.bloodwork])
        XCTAssertEqual(LogDestination.found(in: "blo"), [.bloodwork])
        XCTAssertEqual(LogDestination.found(in: "open my labs"), [.bloodwork])
        XCTAssertEqual(LogDestination.found(in: "timeline"), [.timeline])
        XCTAssertEqual(LogDestination.found(in: "coffee"), [])
        XCTAssertTrue(LogDestination.isNamed(in: "Blood work"))
        XCTAssertFalse(LogDestination.isNamed(in: "blo"))
    }
}
