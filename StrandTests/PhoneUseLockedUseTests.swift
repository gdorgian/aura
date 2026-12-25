import XCTest
@testable import NOOP_Staging

/// Every unlock that ended with a lock reaches the phone pass at full length, so one second more unlocked adds
/// one second of wake (audit 2026-12-19).
final class PhoneUseLockedUseTests: XCTestCase {
    private let t0 = 1_794_000_000

    private func spans(_ seconds: Int) -> [(start: Int, end: Int)] {
        PhoneUse.lockedUse([(t: t0, unlock: true), (t: t0 + seconds, unlock: false)], from: t0 - 3600, to: t0 + 3600)
    }

    func testShortAndLongUnlocksAreBothKept() {
        for seconds in [20, 480, 600, 601, 3000] {
            let s = spans(seconds)
            XCTAssertEqual(s.count, 1, "\(seconds) s")
            XCTAssertEqual(s.first?.end, t0 + seconds)
        }
    }

    func testAnUnlockWithoutALockIsLeftToTheNightModel() {
        XCTAssertTrue(PhoneUse.lockedUse([(t: t0, unlock: true)], from: t0 - 3600, to: t0 + 3600).isEmpty)
        let missed = PhoneUse.lockedUse([(t: t0, unlock: true), (t: t0 + 900, unlock: true), (t: t0 + 960, unlock: false)],
                                        from: t0 - 3600, to: t0 + 3600)
        XCTAssertEqual(missed.map(\.start), [t0 + 900])
    }

    func testARepeatedUnlockInTheSameSecondKeepsTheFirst() {
        let s = PhoneUse.lockedUse([(t: t0, unlock: true), (t: t0 + 1, unlock: true), (t: t0 + 300, unlock: false)],
                                   from: t0 - 3600, to: t0 + 3600)
        XCTAssertEqual(s.map(\.start), [t0])
    }
}
