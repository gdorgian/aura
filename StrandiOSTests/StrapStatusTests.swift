import XCTest
@testable import NOOP_Staging

/// Pins what the Strap page and the Settings row say for each combination of the Bluetooth flags.
final class StrapStatusTests: XCTestCase {

    private func status(connected: Bool = false, bonded: Bool = false, encryptedBond: Bool = false,
                        backfilling: Bool = false, pairingHint: String? = nil,
                        reconnectGuide: String? = nil, needsReboot: Bool = false) -> StrapStatus {
        StrapStatus.resolve(connected: connected, bonded: bonded, encryptedBond: encryptedBond,
                            backfilling: backfilling, pairingHint: pairingHint,
                            reconnectGuide: reconnectGuide, needsReboot: needsReboot)
    }

    func testTheLinkAloneIsNotReading() {
        XCTAssertEqual(status(), .offline)
        XCTAssertEqual(status(connected: true), .connecting)
        XCTAssertEqual(status(connected: true, bonded: true), .liveHeartRateOnly)
        XCTAssertEqual(status(connected: true, bonded: true, encryptedBond: true), .ready)
    }

    func testARunningSyncShowsAsSyncing() {
        XCTAssertEqual(status(connected: true, bonded: true, encryptedBond: true, backfilling: true), .syncing)
    }

    func testAProblemThePersonMustFixWinsOverEverythingElse() {
        XCTAssertEqual(status(connected: false, reconnectGuide: "re-pair"), .needsYou(.pairingReset))
        XCTAssertEqual(status(connected: true, bonded: true, backfilling: true, pairingHint: "refused"),
                       .needsYou(.refusesToPair))
        XCTAssertEqual(status(connected: true, bonded: true, encryptedBond: true, needsReboot: true),
                       .needsYou(.behind))
    }

    func testAHeldHistoryWinsOverASyncWhileLinked() {
        let held = StrapStatus.resolve(connected: true, bonded: true, encryptedBond: true, backfilling: true,
                                       pairingHint: nil, reconnectGuide: nil, needsReboot: false, historyHeld: true)
        XCTAssertEqual(held, .needsYou(.historyHeld))
        XCTAssertTrue(held.isLinked)
        XCTAssertEqual(StrapStatus.resolve(connected: false, bonded: false, encryptedBond: false, backfilling: false,
                                           pairingHint: nil, reconnectGuide: nil, needsReboot: false, historyHeld: true),
                       .offline)
    }

    func testAStuckStrapOnlyCountsWhileLinked() {
        XCTAssertEqual(status(needsReboot: true), .offline)
    }

    func testEachPairingHintMapsToItsOwnProblem() {
        XCTAssertEqual(StrapProblem(pairingHint: BondRefusalGiveUp.helloSuppressedHint()), .handshakeOff)
        XCTAssertEqual(StrapProblem(pairingHint: BondRefusalGiveUp.pausedHintHandshakeUnanswered()), .handshakeUnanswered)
        XCTAssertEqual(StrapProblem(pairingHint: BondRefusalGiveUp.pausedHint()), .pairingPaused)
        XCTAssertEqual(StrapProblem(pairingHint: BondRefusalGiveUp.whoop4RefusedHint()), .whoop4Refused)
        XCTAssertEqual(StrapProblem(pairingHint: "anything else"), .refusesToPair)
    }

    /// A certificate that still runs keeps its countdown wherever it gates history, whatever this link has shown.
    func testARunningCertificateKeepsItsCountdown() {
        for reading in [StrapHistoryHold.Reading.readable, .locked, .held, .unknown] {
            XCTAssertTrue(NoopStrapCertificateAndBatteryFacts.certificateShown(secondsLeft: 86_400, firmware: "50.43.2.0", reading: reading))
            XCTAssertFalse(StrapHistoryHold.isUnlocked(reading: reading, certificateSecondsLeft: 86_400, firmware: "50.43.2.0"))
        }
    }

    /// "Expired" shows only while the strap holds its history; never beside a readable one, never on a guess.
    func testARunOutCertificateShowsOnlyWhileHistoryIsHeld() {
        for firmware in ["50.42.1.0", "50.43.2.0", nil] {
            func shown(_ reading: StrapHistoryHold.Reading) -> Bool {
                NoopStrapCertificateAndBatteryFacts.certificateShown(secondsLeft: 0, firmware: firmware, reading: reading)
            }
            XCTAssertTrue(shown(.locked))
            XCTAssertTrue(shown(.held))
            XCTAssertFalse(shown(.readable))
            XCTAssertFalse(shown(.unknown))
        }
    }

    /// Firmware that never locks shows no countdown while its history is readable.
    func testFirmwareThatCannotLockShowsNoCertificate() {
        XCTAssertFalse(NoopStrapCertificateAndBatteryFacts.certificateShown(secondsLeft: 86_400, firmware: "50.42.1.0", reading: .readable))
        XCTAssertFalse(NoopStrapCertificateAndBatteryFacts.certificateShown(secondsLeft: 86_400, firmware: "50.42.1.0", reading: .unknown))
    }

    func testUnlockedNeedsReadableHistoryARunOutCertificateAndLockingFirmware() {
        XCTAssertTrue(StrapHistoryHold.isUnlocked(reading: .readable, certificateSecondsLeft: 0, firmware: "50.43.2.0"))
        XCTAssertFalse(StrapHistoryHold.isUnlocked(reading: .readable, certificateSecondsLeft: nil, firmware: "50.43.2.0"))
        XCTAssertFalse(StrapHistoryHold.isUnlocked(reading: .readable, certificateSecondsLeft: 0, firmware: "50.42.1.0"))
        XCTAssertFalse(StrapHistoryHold.isUnlocked(reading: .readable, certificateSecondsLeft: 0, firmware: nil))
        for reading in [StrapHistoryHold.Reading.locked, .held, .unknown] {
            XCTAssertFalse(StrapHistoryHold.isUnlocked(reading: reading, certificateSecondsLeft: 0, firmware: "50.43.2.0"))
        }
    }

    /// The strap page's Certificate row, from the seconds the strap's hello reports.
    func testCertificateRowCountsWholeDays() {
        XCTAssertEqual(NoopStrapCertificateAndBatteryFacts.certificateValue(secondsLeft: 0), "Expired")
        XCTAssertEqual(NoopStrapCertificateAndBatteryFacts.certificateValue(secondsLeft: 3_600), "Expires today")
        XCTAssertEqual(NoopStrapCertificateAndBatteryFacts.certificateValue(secondsLeft: 86_400), "Expires in 1 day")
        XCTAssertEqual(NoopStrapCertificateAndBatteryFacts.certificateValue(secondsLeft: 3_888_000), "Expires in 45 days")
    }
}
