import XCTest
@testable import NOOP_Staging

/// A 5.0/MG on firmware 50.43 holds its history back without a WHOOP certificate (OpenStrap/edge#673).
/// Pins when Aura calls a strap held, and the console line it reads.
final class StrapHistoryHoldTests: XCTestCase {

    func testAStrapHandingHistoryOverIsNeverHeld() {
        XCTAssertFalse(StrapHistoryHold.isHeld(historyEmpty: false, firmware: "50.43.2.0", lockStatus: "LOCKED"))
    }

    func testEmptyHistoryOnLockingFirmwareIsHeld() {
        XCTAssertTrue(StrapHistoryHold.isHeld(historyEmpty: true, firmware: "50.43.1.0", lockStatus: nil))
        XCTAssertTrue(StrapHistoryHold.isHeld(historyEmpty: true, firmware: "51.0.0.0", lockStatus: nil))
    }

    func testEmptyHistoryOnOlderFirmwareIsNotHeld() {
        XCTAssertFalse(StrapHistoryHold.isHeld(historyEmpty: true, firmware: "50.42.1.0", lockStatus: nil))
        XCTAssertFalse(StrapHistoryHold.isHeld(historyEmpty: true, firmware: nil, lockStatus: nil))
        XCTAssertFalse(StrapHistoryHold.isHeld(historyEmpty: true, firmware: "unknown", lockStatus: nil))
    }

    func testTheStrapsOwnLockWordWinsOverFirmware() {
        XCTAssertFalse(StrapHistoryHold.isHeld(historyEmpty: true, firmware: "50.43.2.0", lockStatus: "UNLOCKED"))
        XCTAssertTrue(StrapHistoryHold.isHeld(historyEmpty: true, firmware: "50.42.1.0", lockStatus: "LOCKED"))
    }

    private func reading(rows: Bool = false, chunk: Bool = false, empty: Bool = false,
                         firmware: String? = "50.43.2.0", lock: String? = nil) -> StrapHistoryHold.Reading {
        StrapHistoryHold.reading(rowsLanded: rows, chunkEnded: chunk, historyEmpty: empty, firmware: firmware, lockStatus: lock)
    }

    func testTheHistoryRowClaimsOnlyWhatWasSeen() {
        XCTAssertEqual(reading(rows: true, empty: true, lock: "LOCKED"), .readable)
        XCTAssertEqual(reading(firmware: nil, lock: "UNLOCKED"), .readable)
        XCTAssertEqual(reading(empty: true, firmware: "50.42.1.0", lock: "LOCKED"), .locked)
        XCTAssertEqual(reading(empty: true), .held)
        XCTAssertEqual(reading(lock: "LOCKED"), .unknown)
        XCTAssertEqual(reading(empty: true, firmware: "50.42.1.0"), .unknown)
    }

    /// Console output and "nothing left" end a chunk too: no proof on firmware that can lock, enough elsewhere.
    func testAChunkWithoutRowsProvesNothingOnLockingFirmware() {
        XCTAssertEqual(reading(chunk: true), .unknown)
        XCTAssertEqual(reading(chunk: true, lock: "LOCKED"), .unknown)
        XCTAssertEqual(reading(chunk: true, firmware: "50.42.1.0"), .readable)
        XCTAssertEqual(reading(chunk: true, firmware: "41.17.6.0"), .readable)
        XCTAssertEqual(reading(chunk: true, firmware: nil), .readable)
    }

    /// History that lands ends an earlier "held" at once, and later empty offloads end the claim that it is readable.
    @MainActor func testTheNewestEvidenceOnALinkWins() {
        let live = LiveState()
        live.connected = true
        live.strapFirmware = "50.43.2.0"
        XCTAssertEqual(live.historyReading, .unknown)
        live.resetHistoryEvidence(empty: true)
        XCTAssertEqual(live.historyReading, .held)
        live.noteHistoryLanded()
        XCTAssertEqual(live.historyReading, .readable)
        XCTAssertFalse(live.historySyncExperimental)
        live.resetHistoryEvidence(empty: true)
        XCTAssertEqual(live.historyReading, .held)
        live.connected = false
        XCTAssertEqual(live.historyReading, .unknown)
    }

    func testTheConsoleLockLineIsRead() {
        XCTAssertEqual(FrameRouter.lockStatus(inConsole: "BLE: Lock status updated to UNLOCKED"), "UNLOCKED")
        XCTAssertEqual(FrameRouter.lockStatus(inConsole: "BLE: Lock status updated to LOCKED."), "LOCKED")
        XCTAssertNil(FrameRouter.lockStatus(inConsole: "Flash: certificate counter set to 3888000 sec"))
    }
}
