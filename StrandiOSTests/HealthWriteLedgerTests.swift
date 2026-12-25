import XCTest
@testable import NOOP_Staging

/// Pins the record that keeps Apple Health writes to what is new or changed.
final class HealthWriteLedgerTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "HealthWriteLedgerTests")!
        defaults.removePersistentDomain(forName: "HealthWriteLedgerTests")
    }

    func testANewOrChangedItemIsWrittenAndAnUnchangedOneIsNot() {
        let ledger = HealthWriteLedger(kind: "sleep", defaults: defaults)
        XCTAssertTrue(ledger.changed("night-1", "a"))
        ledger.record(["night-1": "a"], keeping: ["night-1"])
        XCTAssertFalse(ledger.changed("night-1", "a"))
        XCTAssertTrue(ledger.changed("night-1", "b"))
        XCTAssertTrue(ledger.wrote("night-1"))
    }

    func testItemsLeavingTheWindowAreForgotten() {
        let ledger = HealthWriteLedger(kind: "vitals", defaults: defaults)
        ledger.record(["day-1": "60", "day-2": "58"], keeping: ["day-1", "day-2"])
        ledger.record([:], keeping: ["day-2"])
        XCTAssertFalse(ledger.wrote("day-1"))
        XCTAssertTrue(ledger.wrote("day-2"))
    }

    func testAFullPassIsDueOnceADay() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(HealthWriteLedger.fullPassDue(now: start, defaults: defaults))
        HealthWriteLedger.fullPassDone(now: start, defaults: defaults)
        XCTAssertFalse(HealthWriteLedger.fullPassDue(now: start.addingTimeInterval(3600), defaults: defaults))
        XCTAssertTrue(HealthWriteLedger.fullPassDue(now: start.addingTimeInterval(86_400), defaults: defaults))
        // A clock set back is treated as due, so passes never stall.
        XCTAssertTrue(HealthWriteLedger.fullPassDue(now: start.addingTimeInterval(-60), defaults: defaults))
    }
}
