import XCTest
@testable import NOOP_Staging
import WhoopProtocol

/// What the router makes of a 5/MG's GET_HELLO revision 3, its SEND_HISTORICAL_DATA refusal, and its battery
/// reports. Frames are built with the protocol package's own framing, so they pass every gate a real one does.
@MainActor
final class StrapLockAndBatteryTests: XCTestCase {

    private func router() -> (LiveState, FrameRouter) {
        let live = LiveState()
        let router = FrameRouter(state: live)
        router.family = .whoop5
        return (live, router)
    }

    private func hello3(flags: UInt8, seconds: UInt32) -> [UInt8] {
        var pay = [UInt8](repeating: 0, count: 113)
        pay[0] = 0x07; pay[1] = 1; pay[2] = 3
        pay[93] = 50; pay[94] = 43; pay[95] = 2
        pay[105] = flags
        for k in 0..<4 { pay[109 + k] = UInt8((seconds >> (8 * UInt32(k))) & 0xFF) }
        return puffinCommandFrame(cmd: 145, seq: 0x40, payload: pay, type: 36)
    }

    func testHelloRevision3SetsTheLockWordAndCountdown() {
        let (live, r) = router()
        r.handle(frame: hello3(flags: 0x40, seconds: 3_888_000))
        XCTAssertEqual(live.strapLockStatus, "LOCKED")
        XCTAssertEqual(live.strapCertificateSecondsLeft, 3_888_000)
        XCTAssertEqual(live.strapFirmware, "50.43.2.0")
    }

    /// A lock state the strap has not set up says nothing about the lock, so the word stays unset.
    func testNotSetUpLeavesTheLockWordAlone() {
        let (live, r) = router()
        r.handle(frame: hello3(flags: 0xC0, seconds: 0))
        XCTAssertNil(live.strapLockStatus)
        XCTAssertEqual(live.strapCertificateSecondsLeft, 0)
    }

    /// The hello's word never beats history that arrived: a locked flag on a strap that hands history over is
    /// "Readable" and not held. OpenHoop saw the flag set on a 5.0 (50.42.1.0) like the owner's, which offloads.
    func testTheHelloFlagNeverOverridesHistoryThatLanded() {
        XCTAssertEqual(StrapHistoryHold.reading(rowsLanded: true, chunkEnded: true, historyEmpty: false, firmware: "50.42.1.0",
                                                lockStatus: "LOCKED"), .readable)
        XCTAssertFalse(StrapHistoryHold.isHeld(historyEmpty: false, firmware: "50.42.1.0", lockStatus: "LOCKED"))
    }

    func testARefusedHistoryRequestIsNoted() {
        let (live, r) = router()
        r.handle(frame: puffinCommandFrame(cmd: 22, seq: 0x41, payload: [0x05, 0x01, 0x0b], type: 36))
        XCTAssertTrue(live.historyRefusedThisLink)
        XCTAssertTrue(live.log.contains { $0.contains("History request reply: SUCCESS(1), first body byte 0x0b") })
    }

    func testAnOrdinaryHistoryReplyIsNotARefusal() {
        let (live, r) = router()
        r.handle(frame: puffinCommandFrame(cmd: 22, seq: 0x41, payload: [0x05, 0x02, 0x0b], type: 36))
        XCTAssertFalse(live.historyRefusedThisLink)
    }

    /// Held at once only when both hold: the refusal and an offload that brought nothing.
    func testRefusalCountsOnlyBesideAnEmptyOffload() {
        XCTAssertTrue(BLEManager.historyRefusedAndEmpty(refused: true, bankedThisOffload: false))
        XCTAssertFalse(BLEManager.historyRefusedAndEmpty(refused: true, bankedThisOffload: true))
        XCTAssertFalse(BLEManager.historyRefusedAndEmpty(refused: false, bankedThisOffload: false))
    }

    func testBootReportStorageRoundTrips() {
        let report = Whoop5BatteryHealth.BootReport(stateOfHealthPercent: 91, fullChargeMilliampHours: 185.2, cycleCount: 57)
        XCTAssertEqual(FrameRouter.stored(report), "91|185.2|57")
        XCTAssertEqual(FrameRouter.bootReport(stored: FrameRouter.stored(report)), report)
        XCTAssertNil(FrameRouter.bootReport(stored: nil))
        XCTAssertNil(FrameRouter.bootReport(stored: "91|x|57"))
    }

    /// The console chunks of a boot reach the strap page as health and cycles.
    func testBootDumpInTheConsoleReachesTheStrapPage() {
        let (live, r) = router()
        let chunks = ["  0,   1849: SUPERVISOR: Listener enabled\nHealt",
                      "h Register Value Dump :\n  State of Health       ->",
                      " 91 percent \n  Full Charge Capacity  -> 185.20 mA",
                      "h \n  Cycle Count           -> 57 cycle(s) \n  Max Vc"]
        for (i, chunk) in chunks.enumerated() {
            let text = Array(chunk.utf8)
            // CONSOLE_LOGS (50): seq @9, header byte @10 (2), unix u32 @12, subsec @16, length @18, channel @20,
            // text from @21. The body below starts at @11.
            let body: [UInt8] = [0, 0x00, 0x80, 0x0E, 0x6B, 0, 0, UInt8(text.count + 1), 0, 0] + text
            r.mirrorStrapConsoleIfPresent(frame: puffinCommandFrame(cmd: 2, seq: UInt8(i), payload: body, type: 50))
        }
        XCTAssertEqual(live.strapBatteryHealth, StrapBatteryHealth(percent: 91, estimated: false, cycles: 57))
    }
}
