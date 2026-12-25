import XCTest
@testable import NOOP_Staging

/// The smart alarm's per-weekday wake overrides, read from the key the removed wind-down screen wrote.
final class AlarmWakeOverridesTests: XCTestCase {
    private let key = "windDown.perDayWakeMinutes"

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: key)
        super.tearDown()
    }

    func testNoStoredValueMeansNoOverrides() {
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertTrue(AlarmWakeOverrides.perDay.isEmpty)
    }

    func testReadsClampsAndDropsBadWeekdays() throws {
        let stored = ["7": 9 * 60, "1": 5_000, "2": -100, "9": 480]
        UserDefaults.standard.set(try JSONEncoder().encode(stored), forKey: key)
        XCTAssertEqual(AlarmWakeOverrides.perDay, [7: 9 * 60, 1: 24 * 60 - 1, 2: 0])
    }
}
