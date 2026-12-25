import XCTest
@testable import NOOP_Staging

/// The year bar's one record: kept, carried in a backup, joined between two phones, and what it says about showing.
final class YearBarRecordTests: XCTestCase {
    private func fresh() throws -> UserDefaults {
        let name = "yearbar-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func locked(_ on: String = "2027-01-01", at: Double = 100, bar: Double? = 220) -> YearBarRecord {
        var r = YearBarRecord(year: 2027)
        r.goal = .fullNights
        r.bar = bar
        r.lockedOn = on
        r.lockedAt = at
        return r
    }

    func testTheRecordComesBackAsItWasKept() throws {
        let defaults = try fresh()
        XCTAssertNil(YearBarRecord.load(from: defaults))
        var r = locked()
        r.goal = .easyDays
        r.limit = YearBarLimit(hard: 14.2, easy: 6.1)
        r.moves = [.init(on: "2027-03-01", from: 220, to: 205)]
        r.lastCheckIn = "2027-03"
        r.save(to: defaults)
        XCTAssertEqual(YearBarRecord.load(from: defaults), r)
        defaults.set(Data("nothing".utf8), forKey: YearBarRecord.key)
        XCTAssertNil(YearBarRecord.load(from: defaults))
    }

    func testTheOneLockedFirstWinsAndCheckInsAreJoined() {
        var phone = locked("2027-01-05", at: 500, bar: 245)
        phone.lastCheckIn = "2027-04"
        var backup = locked("2027-01-01", at: 100, bar: 220)
        backup.lastCheckIn = "2027-02"
        for joined in [YearBarRecord.merged(phone, backup), YearBarRecord.merged(backup, phone)] {
            XCTAssertEqual(joined.bar, 220)
            XCTAssertEqual(joined.lockedOn, "2027-01-01")
            XCTAssertEqual(joined.lastCheckIn, "2027-04")
        }
    }

    func testALockedBarWinsOverAClosedSheetAndANewYearOverAnOld() {
        var closed = YearBarRecord(year: 2027)
        closed.closedOn = "2027-01-01"
        XCTAssertEqual(YearBarRecord.merged(closed, locked()).bar, 220)
        XCTAssertEqual(YearBarRecord.merged(locked(), closed).bar, 220)
        var next = YearBarRecord(year: 2028)
        next.closedOn = "2028-01-02"
        XCTAssertEqual(YearBarRecord.merged(locked(), next).year, 2028)
    }

    func testAMoveMadeOnOnePhoneIsKept() {
        var moved = locked()
        moved.bar = 205
        moved.moves = [.init(on: "2027-06-01", from: 220, to: 205)]
        XCTAssertEqual(YearBarRecord.merged(locked(), moved), moved)
        XCTAssertEqual(YearBarRecord.merged(moved, locked()), moved)
    }

    func testMergingData() throws {
        let data = try JSONEncoder().encode(locked())
        XCTAssertEqual(YearBarRecord.merged(phone: nil, backup: data), data)
        XCTAssertEqual(YearBarRecord.merged(phone: data, backup: Data("x".utf8)), data)
        XCTAssertEqual(YearBarRecord.decode(YearBarRecord.merged(phone: data, backup: data)), locked())
    }

    func testItOpensOnceInJanuary() {
        func due(_ m: Int, _ d: Int, waiting: Bool = false, _ record: YearBarRecord? = nil) -> Bool {
            YearBarMath.isDue(today: YearBarDay(2027, m, d), waiting: waiting, record: record)
        }
        XCTAssertTrue(due(1, 1))
        XCTAssertTrue(due(1, 17), "an update installed later")
        XCTAssertTrue(due(1, 31))
        XCTAssertFalse(due(2, 1), "never after January")
        XCTAssertFalse(due(12, 31))
        XCTAssertFalse(due(1, 1, waiting: true), "past midnight and not yet slept")
        var closed = YearBarRecord(year: 2027)
        closed.shownOn = "2027-01-01"
        XCTAssertFalse(due(1, 2, closed))
        XCTAssertFalse(due(1, 2, locked()))
        XCTAssertTrue(due(1, 2, YearBarRecord(year: 2026)), "last year's does not hold it back")
    }

    /// Last year's locked bar says nothing of what this January needs.
    func testANewJanuaryReadsEverythingAgain() {
        let january = YearBarDay(2028, 1, 1)
        XCTAssertTrue(YearBarMath.reads(today: january, record: locked()) == (true, true))
        XCTAssertTrue(YearBarMath.reads(today: january, record: nil) == (true, true))
        XCTAssertTrue(YearBarMath.reads(today: YearBarDay(2027, 1, 20), record: locked()) == (false, false))
        XCTAssertTrue(YearBarMath.reads(today: YearBarDay(2027, 2, 1), record: locked()) == (true, false), "a check-in waits")
    }

    /// A check-in left open over New Year must not begin the new year's record: the January sheet would never open.
    func testOnlyTheJanuarySheetBeginsAYear() {
        let january = YearBarDay(2028, 1, 1)
        XCTAssertNil(YearBarRecord.editing(locked(), on: january, begins: false))
        XCTAssertEqual(YearBarRecord.editing(locked(), on: january, begins: true), YearBarRecord(year: 2028))
        XCTAssertEqual(YearBarRecord.editing(locked(), on: YearBarDay(2027, 5, 1), begins: false), locked())
    }

    func testACheckInWaitsFromTheFirstOfTheMonth() {
        var r = locked("2027-01-05")
        func waits(_ m: Int, _ d: Int) -> String? { YearBarMath.checkIn(today: YearBarDay(2027, m, d), record: r) }
        XCTAssertNil(waits(1, 31))
        XCTAssertEqual(waits(2, 1), "2027-02")
        XCTAssertEqual(waits(2, 28), "2027-02")
        r.lastCheckIn = "2027-02"
        XCTAssertNil(waits(2, 28))
        XCTAssertEqual(waits(3, 1), "2027-03")
        // The number came on 1 March: the first check-in is April's.
        r.numberOn = "2027-03-01"
        XCTAssertNil(waits(3, 20))
        XCTAssertEqual(waits(4, 1), "2027-04")
        r.bar = nil
        XCTAssertNil(waits(4, 1), "no number, no check-in")
        XCTAssertNil(YearBarMath.checkIn(today: YearBarDay(2028, 1, 1), record: locked()))
    }
}
