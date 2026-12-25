import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// An awakening the night model finds survives the time merge (audit 2026-12-19).
final class SleepReplayAwakeningTests: XCTestCase {

    func testAnUnlockWithARisingPulseStaysAwake() {
        let n = SleepReplay.night()
        let seconds = 480
        let beat = n.hr.map { HRSample(ts: $0.ts, bpm: $0.bpm + ((n.mid..<n.mid + seconds).contains($0.ts) ? 15 : 0)) }
        let m = NightEvents.minutes(from: n.start - 7200, to: n.end + 10800, hr: beat, gravity: n.grav, band: n.band,
                                    steps: [], skinTemp: [], rr: [], phone: [(start: n.mid, end: n.mid + seconds)])
        let found = NightEvents.decode(m).awakenings.map(\.count).reduce(0, +)
        XCTAssertGreaterThan(found, 0, "fixture: the night model finds the awakening")
        XCTAssertGreaterThanOrEqual(SleepReplay.unlockWake(seconds, rise: 15, long: []), found * 60)
    }
}
