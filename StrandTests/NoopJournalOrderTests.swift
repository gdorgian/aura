import XCTest
import WhoopStore
@testable import NOOP_Staging

/// The journal's items stand most used first until the wearer places them (`NoopJournalPrefs.Order`).
final class NoopJournalOrderTests: XCTestCase {
    private func fresh() throws -> UserDefaults {
        let name = "journal-order-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }

    private func row(_ item: String, _ day: String) -> LogEntryRow {
        LogEntryRow(id: "\(item)-\(day)", deviceId: LogBook.deviceId, item: item, day: day, answer: true, source: "tap", createdAt: 0)
    }

    func testUsesAreKeptForTheNextOpenAndCountedOnceAWeek() throws {
        let settings = try fresh(), book = try fresh()
        XCTAssertEqual(NoopJournalPrefs.order(settings, book: book).ids("mood\nalcohol"), ["mood", "alcohol"])

        NoopJournalPrefs.noteUses([row("alcohol", "2026-12-20")], today: "2026-12-21", book: book)
        XCTAssertEqual(NoopJournalPrefs.order(settings, book: book).ids("mood\nalcohol"), ["alcohol", "mood"])

        NoopJournalPrefs.noteUses([row("mood", "2026-12-22")], today: "2026-12-23", book: book)
        XCTAssertEqual(NoopJournalPrefs.order(settings, book: book).ids("mood\nalcohol"), ["alcohol", "mood"], "same week")
        NoopJournalPrefs.noteUses([row("mood", "2026-12-22")], today: "2026-12-28", book: book)
        XCTAssertEqual(NoopJournalPrefs.order(settings, book: book).ids("mood\nalcohol"), ["mood", "alcohol"])
    }

    func testAPlacedListStaysAsPlaced() throws {
        let settings = try fresh(), book = try fresh()
        NoopJournalPrefs.noteUses([row("alcohol", "2026-12-20")], today: "2026-12-21", book: book)
        settings.set(true, forKey: NoopJournalPrefs.ownOrderKey)
        XCTAssertEqual(NoopJournalPrefs.order(settings, book: book).ids("mood\nalcohol"), ["mood", "alcohol"])
    }
}
