#if os(iOS)
import XCTest
import WhoopProtocol
import StrandAnalytics

/// A heart-rate-only night starts at the phone lock that began it (issue 9): a 5/MG with no motion
/// can read a night as starting hours after the wearer fell asleep.
final class SleepPhoneBedOnsetTests: XCTestCase {
    private let day = "2026-12-18"
    private var t: Int { Int(DayFormat.utc.date(from: day)!.timeIntervalSince1970) }
    private var lock: Int { t + 4 * 3600 + 18 * 60 }

    /// Awake 85–110 bpm until 05:00, falling to about 60 by 10:00, asleep to 13:00, then awake again.
    private var hr: [HRSample] {
        stride(from: t - 30 * 3600, to: t + 24 * 3600, by: 10).map { ts in
            let m = Double(ts - t) / 60
            let bpm: Double
            if m < 300 { bpm = 97 + 12 * sin(m / 37) }
            else if m < 600 { bpm = 100 - 40 * (m - 300) / 300 + 2 * sin(m / 7) }
            else if m < 780 { bpm = 57 + 2 * sin(m / 11) }
            else { bpm = 95 + 8 * sin(m / 29) }
            return HRSample(ts: ts, bpm: Int(bpm.rounded()))
        }
    }

    /// The phone: used in the evening, a short lock at 01:46, then locked from 04:18 to 13:05.
    private var locks: [(lock: Int, nextUnlock: Int?)] {
        [(t + 106 * 60, t + 186 * 60), (t + 200 * 60, t + 250 * 60 - 1), (lock, t + 785 * 60)]
    }

    private func night(_ grav: [GravitySample] = [], locks: [(lock: Int, nextUnlock: Int?)] = []) -> SleepSession? {
        SleepStager.hrFallbackSessions(day: day, hr: hr, rr: [], resp: [], grav: grav, dayStart: t, phoneLocks: locks)
            .max { $0.end - $0.start < $1.end - $1.start }
    }

    func testTheNightStartsAtTheLastLongLock() throws {
        let before = try XCTUnwrap(night())
        XCTAssertGreaterThan(before.start, lock + 2 * 3600, "heart rate alone starts the night late")
        let after = try XCTUnwrap(night(locks: locks))
        XCTAssertEqual(after.start, lock)
        XCTAssertEqual(after.end, before.end)
    }

    /// A pulse that falls slowly reaches the sleep band over five hours after the lock (issue 9, 19 Dec 2026:
    /// locked at 04:53, heart-rate start 10:15); the lock still starts the night.
    func testASlowFallStillReachesTheLock() throws {
        let before = try XCTUnwrap(night())
        let early = before.start - 5 * 3600 - 22 * 60
        let after = try XCTUnwrap(night(locks: [(early, nil)]))
        XCTAssertEqual(after.start, early)
        XCTAssertEqual(after.end, before.end)
    }

    func testNoLockInReachOrNoFallLeavesTheStart() throws {
        let before = try XCTUnwrap(night())
        // A lock over six hours before the heart-rate start.
        XCTAssertEqual(try XCTUnwrap(night(locks: [(before.start - SleepStager.phoneBedMaxLeadS - 60, nil)])).start, before.start)
        // A lock followed by use within 40 minutes.
        XCTAssertEqual(try XCTUnwrap(night(locks: [(lock, lock + 30 * 60)])).start, before.start)
    }

    /// Hard rule: a night with motion in the span the day owns keeps the bounds it had.
    func testANightWithMotionIsUnchanged() throws {
        let afternoon = [0, 60].map { GravitySample(ts: t - 11 * 3600 + $0, x: 0, y: 0, z: 1) }
        let plain = try XCTUnwrap(night(afternoon))
        let withLocks = try XCTUnwrap(night(afternoon, locks: locks))
        XCTAssertEqual(withLocks.start, plain.start)
        XCTAssertEqual(withLocks.end, plain.end)
        XCTAssertEqual(withLocks.stages, plain.stages)
    }
}

/// The day's UTC midnight, as the engine's day start reads it.
private enum DayFormat {
    static let utc: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        return f
    }()
}
#endif
