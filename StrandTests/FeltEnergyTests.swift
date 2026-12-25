import XCTest
import WhoopStore
@testable import NOOP_Staging

/// How the wearer says their energy is: the journal's one answer a day, the Energy sheet's timed points, the
/// curve's axis and the export the rates are fitted against.
@MainActor
final class FeltEnergyTests: XCTestCase {

    private func repo() async throws -> Repository {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        return repo
    }

    func testScoresMapOntoTheCurveAxis() {
        XCTAssertEqual(FeltEnergy.level(1), 10)
        XCTAssertEqual(FeltEnergy.level(3), 50)
        XCTAssertEqual(FeltEnergy.level(5), 90)
        XCTAssertEqual(FeltEnergy.level(0), 10, "out of range clamps")
        XCTAssertEqual(FeltEnergy.level(9), 90)
    }

    func testEnergyIsKnownButInNoPicker() {
        XCTAssertEqual(LogCatalog.item(id: "energy")?.kind, .scale)
        XCTAssertEqual(LogCatalog.energy.question, "How's your energy?")
        XCTAssertFalse(LogCatalog.items.contains { $0.id == "energy" })
        XCTAssertTrue(LogCatalog.defaultEnabled.contains("energy"))
    }

    func testASetJournalListGainsEnergyOnce() {
        XCTAssertNil(NoopJournalPrefs.addingEnergy(to: ""), "an unset list already has the defaults")
        XCTAssertEqual(NoopJournalPrefs.addingEnergy(to: "mood\nalcohol"), "mood\nalcohol\nenergy")
        XCTAssertNil(NoopJournalPrefs.addingEnergy(to: "mood\nenergy"))
    }

    func testSheetTapAddsAPointAndATapSoonAfterCorrectsIt() {
        let first = FeltEnergy.sheetRow(day: "2026-12-19", score: 3, now: 1_000, last: nil)
        XCTAssertTrue(first.id.hasPrefix("m-energy-"))
        XCTAssertEqual(first.start, 1_000)
        XCTAssertEqual(first.amount, 3)

        let fixed = FeltEnergy.sheetRow(day: "2026-12-19", score: 4, now: 1_200, last: first)
        XCTAssertEqual(fixed.id, first.id, "under ten minutes: the same point, corrected")
        XCTAssertEqual(fixed.start, 1_000)
        XCTAssertEqual(fixed.amount, 4)

        let later = FeltEnergy.sheetRow(day: "2026-12-19", score: 2, now: 1_000 + 3_600, last: fixed)
        XCTAssertNotEqual(later.id, first.id, "an hour on: a new point")
        XCTAssertEqual(later.start, 4_600)
    }

    func testJournalAnswerIsOneRowAndTimedOnlyOnItsDay() {
        let today = FeltEnergy.journalRow(day: "2026-12-19", score: 4, now: 500, onTheDay: true, source: .tap)
        XCTAssertEqual(today.id, "j-2026-12-19-energy")
        XCTAssertEqual(today.start, 500)
        let late = FeltEnergy.journalRow(day: "2026-12-17", score: 2, now: 500, onTheDay: false, source: .tap)
        XCTAssertNil(late.start, "a past day's answer has no invented time")
    }

    func testJournalReadsItsOwnAnswerNotTheSheetPoints() {
        let sheet = FeltEnergy.sheetRow(day: "d", score: 1, now: 10, last: nil)
        let journal = FeltEnergy.journalRow(day: "d", score: 5, now: 20, onTheDay: true, source: .tap)
        XCTAssertEqual(NoopJournalPrefs.answer(LogCatalog.energy, in: [sheet, journal]), .score(5))
        XCTAssertEqual(NoopJournalPrefs.answer(LogCatalog.energy, in: [sheet]), NoopJournalAnswer.none)
    }

    func testPointsAndExport() {
        let a = FeltEnergy.sheetRow(day: "2026-12-19", score: 2, now: 2_000, last: nil)
        let b = FeltEnergy.journalRow(day: "2026-12-19", score: 4, now: 1_000, onTheDay: true, source: .tap)
        let c = FeltEnergy.journalRow(day: "2026-12-18", score: 3, now: 3_000, onTheDay: false, source: .tap)
        XCTAssertEqual(FeltEnergy.points([a, b, c]).map(\.score), [4, 2], "timed answers only, oldest first")
        let lines = FeltEnergy.jsonl([a, b, c]).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0], #"{"day":"2026-12-19","t":1000,"logged":1000,"score":4,"from":"journal"}"#)
        XCTAssertEqual(lines[1], #"{"day":"2026-12-19","t":2000,"logged":2000,"score":2,"from":"sheet"}"#)
        XCTAssertEqual(lines[2], #"{"day":"2026-12-18","t":null,"logged":3000,"score":3,"from":"journal"}"#)
    }

    func testStoredAnswersRoundTrip() async throws {
        let repo = try await repo()
        let d = NoopCycleDay.day()
        await repo.saveFeltEnergy(day: d, score: 3, onTheDay: true)
        await repo.saveFeltEnergy(day: d, score: 4, onTheDay: true)
        let first = await repo.logFeltEnergyNow(day: d, score: 2)
        let corrected = await repo.logFeltEnergyNow(day: d, score: 1)
        XCTAssertEqual(first?.id, corrected?.id, "a second tap right away corrects the first")

        var rows = await repo.feltEnergy(from: d, to: d)
        XCTAssertEqual(rows.count, 2, "one journal answer, one sheet point")
        XCTAssertEqual(rows.first { $0.id == FeltEnergy.journalId(day: d) }?.amount, 4)
        XCTAssertEqual(rows.first { $0.id.hasPrefix("m-") }?.amount, 1)
        let journal = await repo.journalEntries(days: 2)
        XCTAssertFalse(journal.contains { $0.question == "How's your energy?" }, "the native journal is not touched")

        await repo.clearFeltEnergy(day: d)
        rows = await repo.feltEnergy(from: d, to: d)
        XCTAssertEqual(rows.map(\.amount), [1], "clearing the journal answer keeps the sheet's point")

        if let point = rows.first { await repo.deleteLogEntry(point) }
        rows = await repo.feltEnergy(from: d, to: d)
        XCTAssertTrue(rows.isEmpty)
    }
}
