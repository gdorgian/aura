#if os(iOS)
import StrandAnalytics
import XCTest
@testable import NOOP_Staging

final class NoopEnergyCalendarTests: XCTestCase {
    func testOnlyWhatIsStillAheadGoesInEachOnce() throws {
        let wake = Date(timeIntervalSince1970: 1_797_984_000 + 7 * 3600)
        let ahead = DayAhead(wake: wake, asleepMin: 480, needMin: 480, nappedMin: 0, bedtime: nil, usualWake: wake,
                             usualBed: wake.addingTimeInterval(16 * 3600), now: wake)
        let r = try XCTUnwrap(ahead.rhythm)
        let all = NoopEnergyCalendar.blocks(r, now: wake)
        XCTAssertEqual(all.map(\.start), [r.morningPeak, r.dip, r.eveningPeak].map { $0.addingTimeInterval(-1800) })
        XCTAssertEqual(NoopEnergyCalendar.blocks(r, now: r.dip).map(\.start), [r.eveningPeak.addingTimeInterval(-1800)])
        XCTAssertTrue(NoopEnergyCalendar.blocks(r, now: r.eveningPeak).isEmpty)
    }
}
#endif
