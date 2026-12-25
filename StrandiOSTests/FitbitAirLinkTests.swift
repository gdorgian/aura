import XCTest
@testable import NOOP_Staging

/// Step 7b of the Fitbit work: the card shows the newer battery, Google's or the Fitbit's own.
@MainActor
final class FitbitAirLinkTests: XCTestCase {
    private let now = Date()

    func testTheNewerBatteryWins() {
        let own = FitbitAirLink.newest(google: 70, googleAt: now.addingTimeInterval(-3600),
                                       fitbit: 75, fitbitCharging: true, fitbitAt: now)
        XCTAssertEqual(own, .init(level: 75, charging: true, at: now, own: true))
        let google = FitbitAirLink.newest(google: 70, googleAt: now,
                                          fitbit: 75, fitbitCharging: false, fitbitAt: now.addingTimeInterval(-3600))
        XCTAssertEqual(google?.level, 70)
        XCTAssertEqual(google?.own, false)
    }

    func testEitherAloneIsShown() {
        XCTAssertEqual(FitbitAirLink.newest(google: 64, googleAt: nil, fitbit: nil, fitbitCharging: false, fitbitAt: nil)?.level, 64)
        XCTAssertEqual(FitbitAirLink.newest(google: nil, googleAt: nil, fitbit: 80, fitbitCharging: false, fitbitAt: now)?.own, true)
        XCTAssertNil(FitbitAirLink.newest(google: nil, googleAt: nil, fitbit: nil, fitbitCharging: false, fitbitAt: nil))
    }
}

/// Steps 8a and 8b of the Fitbit work: the wake buzz and when the Fitbit buzzes.
@MainActor
final class FitbitWakeTests: XCTestCase {
    func testTheWakeAlternatesAndEndsOnTheWearersStrength() {
        let low = FitbitAirLink.wakePattern(own: 2)
        XCTAssertEqual(low.first, 3)
        XCTAssertEqual(low.last, 2)
        XCTAssertEqual(low.count, 30, "30 changes, the last one back to low")
        XCTAssertTrue(zip(low, low.dropFirst()).allSatisfy { $0 != $1 }, "every step is a change, so a pulse")
        XCTAssertEqual(FitbitAirLink.wakePattern(own: 3, pulses: 4), [2, 3, 2, 3])
    }

    func testTheFitbitBuzzesOnlyWithoutAStrapAndOncePerWake() {
        XCTAssertFalse(FitbitAlarm.buzzes(strapBuzzes: true), "a strap holds the alarm itself")
        let wake = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(FitbitAlarm.pending(wake: wake, fired: nil), wake)
        XCTAssertNil(FitbitAlarm.pending(wake: wake, fired: wake), "already buzzed for this wake")
        XCTAssertEqual(FitbitAlarm.pending(wake: wake.addingTimeInterval(86_400), fired: wake), wake.addingTimeInterval(86_400))
        XCTAssertNil(FitbitAlarm.pending(wake: nil, fired: nil))
    }
}
