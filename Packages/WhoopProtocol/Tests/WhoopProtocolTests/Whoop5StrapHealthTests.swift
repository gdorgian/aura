import XCTest
@testable import WhoopProtocol

/// The 5/MG history lock (GET_HELLO revision 3, SEND_HISTORICAL_DATA refusal) and battery wear (event 63, boot
/// health dump). Fixtures are CRC-valid frames built with the package's own framing; values are the ones OpenHoop
/// pinned against its MG, so no strap identity enters the tree. The PENDING hello is a real Aura capture.
final class Whoop5StrapHealthTests: XCTestCase {

    private func bytes(_ s: String) -> [UInt8] {
        var out = [UInt8](); var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!); i = j
        }
        return out
    }

    /// A COMMAND_RESPONSE (type 36) whose payload from frame index 11 is `pay`.
    private func response(cmd: UInt8, pay: [UInt8]) -> [UInt8] {
        puffinCommandFrame(cmd: cmd, seq: 0x40, payload: pay, type: 36)
    }

    /// A revision-3 hello payload: `[origin seq][result][rev 3]`, 111 body bytes, flags and counter set,
    /// firmware 50.43.2.0 at its known place. Everything else zero.
    private func hello3(result: UInt8 = 1, revision: UInt8 = 3, flags: UInt8, seconds: UInt32) -> [UInt8] {
        var pay = [UInt8](repeating: 0, count: 113)
        pay[0] = 0x07; pay[1] = result; pay[2] = revision
        pay[93] = 50; pay[94] = 43; pay[95] = 2; pay[96] = 0
        pay[105] = flags
        for k in 0..<4 { pay[109 + k] = UInt8((seconds >> (8 * UInt32(k))) & 0xFF) }
        return pay
    }

    // MARK: Hello revision 3

    /// The request frame is the static CLIENT_HELLO's twin: same framing, only the body byte differs.
    func testTheClientHelloIsThisFramingWithRevisionOne() {
        XCTAssertEqual(puffinCommandFrame(cmd: 145, seq: 1, payload: [1]), DeviceFamily.whoop5ClientHello)
        XCTAssertEqual(Whoop5HelloLock.requestBody, [3])
        XCTAssertEqual(verifyFrame(puffinCommandFrame(cmd: 145, seq: 9, payload: Whoop5HelloLock.requestBody),
                                   family: .whoop5).ok, true)
    }

    func testLockedHelloWithCertificateCountdown() {
        // 45 days left (3,888,000 s), lock bit set: the MG case.
        let f = parseFrame(response(cmd: 145, pay: hello3(flags: 0x40, seconds: 3_888_000)), family: .whoop5)
        XCTAssertEqual(f.crcOK, true)
        XCTAssertEqual(f.parsed["hello_lock"]?.stringValue, "LOCKED")
        XCTAssertEqual(f.parsed["cert_seconds_left"]?.intValue, 3_888_000)
        XCTAssertEqual(f.parsed["fw_version"]?.stringValue, "50.43.2.0")   // today's parse untouched
    }

    func testUnlockedAndExpiredHello() {
        let f = parseFrame(response(cmd: 145, pay: hello3(flags: 0x00, seconds: 0)), family: .whoop5)
        XCTAssertEqual(f.parsed["hello_lock"]?.stringValue, "UNLOCKED")
        XCTAssertEqual(f.parsed["cert_seconds_left"]?.intValue, 0)
    }

    /// Bit 0x80: the lock state is not set up, so bit 0x40 says nothing.
    func testNotSetUpOverridesTheLockBit() {
        let r = Whoop5HelloLock.decode(payload: hello3(flags: 0xC0, seconds: 10))
        XCTAssertEqual(r?.state, .notSetUp)
    }

    /// Only a SUCCESS reply of revision 3 or later, at full length, carries the lock fields.
    func testNothingIsReadFromOtherReplies() {
        XCTAssertNil(Whoop5HelloLock.decode(payload: hello3(result: 0, flags: 0x40, seconds: 5)))   // FAILURE
        XCTAssertNil(Whoop5HelloLock.decode(payload: hello3(result: 2, flags: 0x40, seconds: 5)))   // PENDING
        XCTAssertNil(Whoop5HelloLock.decode(payload: hello3(revision: 1, flags: 0x40, seconds: 5)))
        XCTAssertNil(Whoop5HelloLock.decode(payload: Array(hello3(flags: 0x40, seconds: 5).prefix(112))))
        XCTAssertNil(Whoop5HelloLock.decode(payload: []))
    }

    /// The 5/MG PENDING frame that precedes the SUCCESS hello, built here: body all zero. Read
    /// naively it would say "unlocked, certificate ran out"; it must say nothing.
    func testThePendingHelloSaysNothing() {
        let frame = response(cmd: 0x91, pay: [0x01, 0x02, 0x01] + [UInt8](repeating: 0, count: 106))
        let f = parseFrame(frame, family: .whoop5)
        XCTAssertEqual(f.crcOK, true)
        XCTAssertEqual(f.parsed["result"]?.stringValue, "PENDING(2)")
        XCTAssertNil(f.parsed["hello_lock"])
        XCTAssertNil(f.parsed["cert_seconds_left"])
    }

    // MARK: History refusal

    func testALockedStrapsHistoryRefusal() {
        let f = parseFrame(response(cmd: 22, pay: [0x05, 0x01, 0x0b]), family: .whoop5)
        XCTAssertEqual(f.crcOK, true)
        XCTAssertEqual(f.parsed["history_refused"]?.intValue, 1)
    }

    /// A 4.0 that offloads fine answers PENDING then `0x0b` (as straps do); and a 5/MG reply
    /// with another byte is no refusal.
    func testOtherHistoryRepliesAreNoRefusal() {
        XCTAssertFalse(Whoop5HelloLock.historyRefused(payload: [0x10, 0x02, 0x0b, 0x00, 0x00]))
        XCTAssertFalse(Whoop5HelloLock.historyRefused(payload: [0x05, 0x01, 0x00]))
        XCTAssertFalse(Whoop5HelloLock.historyRefused(payload: [0x05, 0x01]))
        let f = parseFrame(response(cmd: 22, pay: [0x05, 0x02, 0x0b]), family: .whoop5)
        XCTAssertNil(f.parsed["history_refused"])
    }

    // MARK: Event 63

    /// A 5/MG EVENT (type 48) frame carrying `payload` for event 63 at 2026-12-01.
    private func gaugeEvent(_ payload: [UInt8]) -> [UInt8] {
        let unix: UInt32 = 1_796_083_200
        var body: [UInt8] = [0x00]
        for k in 0..<4 { body.append(UInt8((unix >> (8 * UInt32(k))) & 0xFF)) }
        body += [0x00, 0x00, UInt8(payload.count), 0x00] + payload
        return puffinCommandFrame(cmd: 63, seq: 0x35, payload: body, type: 48, header: [0x01, 0x00])
    }

    func testFuelGaugeEventDecodes() {
        // OpenHoop's vector: running from the cell at -1.52 mA, 152.6 mAh left.
        let f = parseFrame(gaugeEvent(bytes("0368ffd0ff3a012e01f60500")), family: .whoop5)
        XCTAssertEqual(f.crcOK, true)
        XCTAssertEqual(f.parsed["event"]?.stringValue, "EXTENDED_BATTERY_INFORMATION(63)")
        XCTAssertEqual(f.parsed["gauge_current_mA"]?.doubleValue, -1.52)
        XCTAssertEqual(f.parsed["gauge_avg_current_mA"]?.doubleValue, -0.48)
        XCTAssertEqual(f.parsed["gauge_temp_byte5_C"]?.doubleValue, 31.4)
        XCTAssertEqual(f.parsed["gauge_temp_byte7_C"]?.doubleValue, 30.2)
        XCTAssertEqual(f.parsed["gauge_remaining_mAh"]?.doubleValue, 152.6)
        XCTAssertNil(f.parsed["battery_pct"])   // not a BATTERY_LEVEL
    }

    func testChargingGaugeReadsPositiveCurrent() {
        let g = Whoop5BatteryHealth.fuelGauge(payload: bytes("03762f1c2ea501a001e60300"))
        XCTAssertEqual(g?.currentMilliamps, 121.5)
        XCTAssertEqual(g?.averageCurrentMilliamps, 118.04)
        XCTAssertEqual(g?.remainingMilliampHours, 99.8)
    }

    func testWrongRevisionOrLengthDecodesNothing() {
        XCTAssertNil(Whoop5BatteryHealth.fuelGauge(payload: bytes("0268ffd0ff3a012e01f60500")))
        XCTAssertNil(Whoop5BatteryHealth.fuelGauge(payload: bytes("0368ffd0ff3a012e01f605")))
        let f = parseFrame(gaugeEvent(bytes("0268ffd0ff3a012e01f60500")), family: .whoop5)
        XCTAssertNil(f.parsed["gauge_remaining_mAh"])
    }

    func testFullChargeFromRemainingAndPercent() {
        XCTAssertEqual(Whoop5BatteryHealth.fullChargeMilliampHours(remaining: 152.6, percent: 80)!, 190.75, accuracy: 0.001)
        XCTAssertNil(Whoop5BatteryHealth.fullChargeMilliampHours(remaining: 30, percent: 15))   // under 20 %
        XCTAssertNil(Whoop5BatteryHealth.fullChargeMilliampHours(remaining: 1_900, percent: 50)) // not a strap cell
    }

    // MARK: Boot health dump

    /// The dump as OpenHoop's MG printed it, in one piece.
    private let dump = """
      0,   1740: SUPERVISOR: Listener enabled
    Health Register Value Dump :
      State of Health       -> 91 percent
      Full Charge Capacity  -> 185.20 mAh
      Cycle Count           -> 57 cycle(s)
      Max Vcell             -> 4.45 V
    """

    func testBootDumpIsRead() {
        XCTAssertEqual(Whoop5BatteryHealth.bootReport(in: dump),
                       .init(stateOfHealthPercent: 91, fullChargeMilliampHours: 185.2, cycleCount: 57))
    }

    func testCutOrImplausibleDumpIsNotRead() {
        XCTAssertNil(Whoop5BatteryHealth.bootReport(in: String(dump.prefix(while: { $0 != "C" }))))
        XCTAssertNil(Whoop5BatteryHealth.bootReport(in: dump.replacingOccurrences(of: "91 percent", with: "0 percent")))
        XCTAssertNil(Whoop5BatteryHealth.bootReport(in: dump.replacingOccurrences(of: "185.20", with: "9185.20")))
    }

    /// Console chunks as a WHOOP 5.0 sends them at boot, with made-up numbers: the dump splits mid-word
    /// and between the arrow and its value. Joined in arrival order it reads; once read, it is not read again.
    func testChunksAreJoinedBeforeReading() {
        let chunks = [
            "ed\n  0,   1200: SUPERVISOR: Listener enabled\nHealt",
            "h Register Value Dump :\n  State of Health       ->",
            " 100 percent \n  Full Charge Capacity  -> 190.00 mA",
            "h \n  Cycle Count           -> 0 cycle(s) \n  Max Vc",
            "ell             -> 4.47 V \n  Min Vcell            ",
        ]
        var tail = Whoop5BatteryHealth.ConsoleTail()
        var reports: [Whoop5BatteryHealth.BootReport] = []
        for chunk in chunks { if let r = tail.append(chunk) { reports.append(r) } }
        XCTAssertEqual(reports, [.init(stateOfHealthPercent: 100, fullChargeMilliampHours: 190, cycleCount: 0)])
    }

    func testHealthIsScaledOnlyWhenTheGaugeMoved() {
        let boot = Whoop5BatteryHealth.BootReport(stateOfHealthPercent: 91, fullChargeMilliampHours: 185.2, cycleCount: 57)
        XCTAssertTrue(Whoop5BatteryHealth.healthPercent(boot: boot, gaugedFullCharge: nil) == (91, false))
        XCTAssertTrue(Whoop5BatteryHealth.healthPercent(boot: boot, gaugedFullCharge: 186) == (91, false))   // within 1 %
        XCTAssertTrue(Whoop5BatteryHealth.healthPercent(boot: boot, gaugedFullCharge: 176) == (86, true))
        XCTAssertTrue(Whoop5BatteryHealth.healthPercent(boot: boot, gaugedFullCharge: 220) == (100, true))  // capped
    }
}
