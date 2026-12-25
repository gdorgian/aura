import XCTest
@testable import WhoopProtocol

final class StrapHourTallyTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_796_083_200)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    func testAnHour() {
        var t = StrapHourTally(now: t0)
        t.linkStarted(at: t0)
        for s in 0...120 { t.realtimeFrame(at: at(TimeInterval(s))) }
        for _ in 0..<6 { t.syncStarted() }
        t.alarmWritten()
        t.linkEnded(at: at(1800)); t.linkStarted(at: at(2400))
        t.gauge(milliamps: -1.52, average: -0.48)
        XCTAssertNil(t.line(at: at(3599), percent: 63, millivolts: 3841))
        XCTAssertEqual(t.line(at: at(3600), percent: 63, millivolts: 3841),
                       "Strap hour: connected 50 of 60 min, history syncs 6, realtime HR 2 min, alarm writes 1, "
                       + "battery 63.0%, 3841 mV, current -1.52 mA (average -0.48)")
        // The next window starts empty, still linked, and leaves out what the strap did not send.
        XCTAssertEqual(t.line(at: at(7200), percent: nil, millivolts: nil),
                       "Strap hour: connected 60 of 60 min, history syncs 0, realtime HR 0 min, alarm writes 0")
    }

    func testASleepingPhoneSaysHowLongTheWindowWas() {
        var t = StrapHourTally(now: t0)
        XCTAssertEqual(t.line(at: at(9000), percent: nil, millivolts: nil),
                       "Strap hour: connected 0 of 150 min, history syncs 0, realtime HR 0 min, alarm writes 0")
    }

    func testAGapInTheFramesIsNotStreaming() {
        var t = StrapHourTally(now: t0)
        t.realtimeFrame(at: t0); t.realtimeFrame(at: at(1500)); t.realtimeFrame(at: at(1501))
        XCTAssertTrue(t.line(at: at(3600), percent: nil, millivolts: nil)!.contains("realtime HR 0 min"))
    }
}
