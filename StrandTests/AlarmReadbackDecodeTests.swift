import XCTest
import WhoopProtocol
@testable import NOOP_Staging

/// Pins the WHOOP 4.0 GET_ALARM_TIME (cmd 67) arm-readback decode (#401 close-out).
///
/// armStrapAlarm follows every 4.0 arm with GET_ALARM_TIME so the strap log proves what the STRAP
/// believes is armed. The response layout is UNDOCUMENTED, so `FrameRouter.armedAlarmEpoch` is
/// deliberately defensive: it accepts the SET_ALARM_TIME-mirror shape (`[form 0x01][u32 LE epoch]…`)
/// or a bare leading u32 LE, plausibility-gated to a real wall-clock window; everything else decodes
/// to nil and the router logs raw hex instead. These tests pin BOTH the accepted shapes and the
/// fail-to-hex behaviour so a firmware variant can never silently log a misleading date.
final class AlarmReadbackDecodeTests: XCTestCase {

    /// Build a synthetic WHOOP 4.0 COMMAND_RESPONSE frame around `payload`:
    /// `[0xAA][len u16 LE][crc8][type=36][seq][cmd][origin_seq][result][payload…][crc32 x4]`.
    /// `len` marks where the crc32 trailer starts, exactly as `WhoopCommand.frame` lays it out. The
    /// decode helpers never check CRCs (parseFrame does that on the live path before the router runs),
    /// so fixed filler bytes stand in for crc8/crc32 here.
    private func responseFrame(cmd: UInt8 = 67, result: UInt8 = 1, payload: [UInt8]) -> [UInt8] {
        let inner: [UInt8] = [36, 0x29, cmd, 0x42, result] + payload
        let length = UInt16(inner.count + 4)
        return [0xAA, UInt8(length & 0xFF), UInt8(length >> 8), 0x57] + inner + [0xDE, 0xAD, 0xBE, 0xEF]
    }

    /// The SET-mirror shape, using the #535 capture epoch (1781912880 = 0x6A35D530 → LE 30 D5 35 6A):
    /// a strap echoing back the exact 9-byte payload we armed with decodes to that epoch.
    func testSetMirrorPayload_decodesCaptureEpoch() {
        let frame = responseFrame(payload: [0x01, 0x30, 0xD5, 0x35, 0x6A, 0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(FrameRouter.armedAlarmEpoch(in: frame), 1_781_912_880)
    }

    /// A bare leading u32 LE (no form byte) is the other plausible firmware answer; same epoch decodes.
    func testBareU32Payload_decodesCaptureEpoch() {
        let frame = responseFrame(payload: [0x30, 0xD5, 0x35, 0x6A])
        XCTAssertEqual(FrameRouter.armedAlarmEpoch(in: frame), 1_781_912_880)
    }

    /// The SET-mirror form wins over the bare read: a payload whose form byte is 0x01 decodes from
    /// offset 1, never from offset 0 (offset 0 would misread the form byte into the epoch). Bytes
    /// chosen so BOTH offsets yield plausible epochs - offset 1 reads 0x685E0060 = 1750990944
    /// (2025), offset 0 would read 0x5E000060|0x01 = 1577082881 (2019) - so this genuinely pins the
    /// precedence, not just the happy path.
    func testSetMirrorForm_takesPrecedenceOverBareRead() {
        let frame = responseFrame(payload: [0x01, 0x60, 0x00, 0x5E, 0x68])
        XCTAssertEqual(FrameRouter.armedAlarmEpoch(in: frame), 1_750_990_944)
    }

    /// The armed GET readback, captured verbatim on fw 41.17.6.0 (2026-08-26, #34/#1706): 11 bytes,
    /// `[form 0x01][stored 0x01][u32 LE epoch][00 00][04 00 20]`, epoch at OFFSET 2. The SET-mirror
    /// read at offset 1 decodes this very payload to 2_389_889_025 — 2045-09-24, inside the
    /// plausibility window — so the gate cannot catch the misread and only this fixture pins the
    /// offset. (The arm that produced it sent epoch 1_787_720_400; the strap stored it exactly.)
    func testGetReadbackPayload_decodesEpochAtOffsetTwo() {
        let frame = responseFrame(payload: [0x01, 0x01, 0xD0, 0x72, 0x8E, 0x6A, 0x00, 0x00, 0x04, 0x00, 0x20])
        XCTAssertEqual(FrameRouter.armedAlarmEpoch(in: frame), 1_787_720_400)
    }

    /// All three arm/readback pairs from the same capture set (2026-08-26..28): each readback carries
    /// exactly the epoch the arm sent, at offset 2. Three independent values rule out coincidence —
    /// under the offset-1 misread each decodes to the value the app actually logged (2389889025 /
    /// 2412007425 / 2434125825: the sent epoch's low three bytes shifted up a byte, plus the flag).
    func testGetReadback_allThreeCaptures_decodeTheSentEpoch() {
        let captures: [([UInt8], UInt32)] = [
            ([0x01, 0x01, 0xD0, 0x72, 0x8E, 0x6A, 0x00, 0x00, 0x04, 0x00, 0x20], 1_787_720_400),
            ([0x01, 0x01, 0x50, 0xC4, 0x8F, 0x6A, 0x00, 0x00, 0x04, 0x00, 0x20], 1_787_806_800),
            ([0x01, 0x01, 0xD0, 0x15, 0x91, 0x6A, 0x00, 0x00, 0x04, 0x00, 0x20], 1_787_893_200),
        ]
        for (payload, sentEpoch) in captures {
            XCTAssertEqual(FrameRouter.armedAlarmEpoch(in: responseFrame(payload: payload)), sentEpoch)
        }
    }

    /// An 11-byte readback whose epoch field is implausible falls to the raw-hex line, NOT to the
    /// mirror offsets — those are known-wrong for this shape (they fold the stored flag into the
    /// epoch's low byte), so trying them here could resurrect the misread this shape exists to kill.
    func testGetReadback_implausibleEpoch_fallsToRawHexNotMirrorRead() {
        let frame = responseFrame(payload: [0x01, 0x01, 0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x20])
        XCTAssertNil(FrameRouter.armedAlarmEpoch(in: frame))
        XCTAssertFalse(FrameRouter.readbackReportsNoAlarm(in: frame))
    }

    /// A result-style single byte (e.g. an UNSUPPORTED echo) must not decode; the router falls back to
    /// the raw-hex line.
    func testShortGarbagePayload_decodesNil() {
        let frame = responseFrame(payload: [0x03])
        XCTAssertNil(FrameRouter.armedAlarmEpoch(in: frame))
    }

    /// An implausible epoch (5 = 1970) is a disarmed/garbage answer, not an armed alarm - nil, raw hex.
    func testImplausibleEpoch_decodesNil() {
        let frame = responseFrame(payload: [0x01, 0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        XCTAssertNil(FrameRouter.armedAlarmEpoch(in: frame))
    }

    // MARK: - "No alarm stored" (epoch 0) detection (#34, issue comment 2026-07-12)

    /// The exact payload from the field report `01 00 00 00 00 00 00 00 04 00 20`: the SET-mirror epoch
    /// field is 0, so this is the strap's "nothing armed" sentinel — armedAlarmEpoch fails (epoch 0 is not
    /// plausible) AND readbackReportsNoAlarm is true, so the router logs "NO alarm stored", not "unrecognised".
    func testFieldReportPayload_reportsNoAlarm() {
        let frame = responseFrame(payload: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x20])
        XCTAssertNil(FrameRouter.armedAlarmEpoch(in: frame))
        XCTAssertTrue(FrameRouter.readbackReportsNoAlarm(in: frame))
    }

    /// A bare leading u32 = 0 (no form byte) is also the "no alarm" sentinel.
    func testBareZeroU32_reportsNoAlarm() {
        let frame = responseFrame(payload: [0x00, 0x00, 0x00, 0x00])
        XCTAssertTrue(FrameRouter.readbackReportsNoAlarm(in: frame))
    }

    /// A plausible armed epoch is NOT "no alarm" — the two branches are mutually exclusive, so a genuinely
    /// armed strap never mislogs as "no alarm stored".
    func testArmedEpoch_isNotReportedAsNoAlarm() {
        let frame = responseFrame(payload: [0x01, 0x30, 0xD5, 0x35, 0x6A, 0x00, 0x00, 0x00, 0x00])
        XCTAssertNotNil(FrameRouter.armedAlarmEpoch(in: frame))
        XCTAssertFalse(FrameRouter.readbackReportsNoAlarm(in: frame))
    }

    /// An armed 11-byte GET readback is NOT "no alarm" — same mutual exclusion, readback shape.
    func testArmedGetReadback_isNotReportedAsNoAlarm() {
        let frame = responseFrame(payload: [0x01, 0x01, 0xD0, 0x72, 0x8E, 0x6A, 0x00, 0x00, 0x04, 0x00, 0x20])
        XCTAssertEqual(FrameRouter.armedAlarmEpoch(in: frame), 1_787_720_400)
        XCTAssertFalse(FrameRouter.readbackReportsNoAlarm(in: frame))
    }

    /// A short result-style payload (0x03) is neither an armed epoch NOR the epoch-0 sentinel — it's
    /// genuinely unparseable, so it still falls through to the raw-hex "unrecognised" branch.
    func testShortGarbage_isNotReportedAsNoAlarm() {
        let frame = responseFrame(payload: [0x03])
        XCTAssertFalse(FrameRouter.readbackReportsNoAlarm(in: frame))
    }

    /// An empty payload (header-only response) decodes nil and yields no hex either.
    func testEmptyPayload_decodesNilAndNoHex() {
        let frame = responseFrame(payload: [])
        XCTAssertNil(FrameRouter.armedAlarmEpoch(in: frame))
        XCTAssertNil(FrameRouter.commandResponsePayloadHex(in: frame))
    }

    /// A truncated frame (shorter than its declared length) must decode nil, never read out of bounds.
    func testTruncatedFrame_decodesNil() {
        var frame = responseFrame(payload: [0x01, 0x30, 0xD5, 0x35, 0x6A, 0x00, 0x00, 0x00, 0x00])
        frame.removeLast(10)
        XCTAssertNil(FrameRouter.armedAlarmEpoch(in: frame))
    }

    /// The raw-hex fallback renders the payload bytes space-separated lowercase, exactly the payload
    /// (no envelope, no crc32), so a report reader sees the strap's answer verbatim.
    func testPayloadHexFallback_rendersPayloadBytes() {
        let frame = responseFrame(payload: [0x03, 0xAB])
        XCTAssertEqual(FrameRouter.commandResponsePayloadHex(in: frame), "03 ab")
    }

    /// Pins the plausibility window bounds (2017..2100, inclusive) so a tweak can't silently widen it.
    func testPlausibilityBounds() {
        XCTAssertTrue(FrameRouter.isPlausibleAlarmEpoch(1_500_000_000))
        XCTAssertFalse(FrameRouter.isPlausibleAlarmEpoch(1_499_999_999))
        XCTAssertTrue(FrameRouter.isPlausibleAlarmEpoch(4_102_444_800))
        XCTAssertFalse(FrameRouter.isPlausibleAlarmEpoch(4_102_444_801))
    }

    // MARK: - Dispatch (handle) coverage

    /// Build a crc32-valid WHOOP 4.0 COMMAND_RESPONSE (type 36) that parseFrame accepts, carrying the
    /// GET_ALARM_TIME cmd byte (67) and the given readback payload. frameFromPayload lays out
    /// [0xAA][len][crc8][type][seq][cmd][data…][crc32] with a real crc32, so handle() will not reject it
    /// on the crcOK gate. `data` is [origin_seq, result, payload…], matching the inner walk the decode
    /// helpers use.
    @MainActor
    private func alarmResponseFrame(cmd: UInt8 = 67, payload: [UInt8]) -> [UInt8] {
        frameFromPayload([0x42, 0x01] + payload, type: 36, seq: 0x29, cmd: cmd)
    }

    /// The dispatch regression the ship-blocker fixed: cmdName is "GET_ALARM_TIME(67)" (Schema.enumName
    /// appends the "(rawValue)" suffix), so an equality compare against "GET_ALARM_TIME" was dead code and
    /// nothing ever logged. With hasPrefix matching, a synthesized readback frame now fires the branch and
    /// writes the "strap reports armed" line - proving the branch is reachable, not just the pure decode.
    @MainActor
    func testHandle_alarmReadbackFrame_logsStrapReports() {
        let live = LiveState()
        let router = FrameRouter(state: live)
        router.family = .whoop4
        // SET-mirror payload with the #535 capture epoch (1781912880 = LE 30 D5 35 6A).
        router.handle(frame: alarmResponseFrame(payload: [0x01, 0x30, 0xD5, 0x35, 0x6A, 0x00, 0x00, 0x00, 0x00]))
        XCTAssertTrue(live.log.contains { $0.contains("strap reports armed") && $0.contains("1781912880") },
                      "GET_ALARM_TIME readback branch must fire via handle(): \(live.log)")
    }

    /// An unrecognised readback payload still fires the branch and logs the raw-hex fallback, proving the
    /// else arm is reachable too (not just the happy path).
    @MainActor
    func testHandle_unrecognisedReadbackPayload_logsRawHex() {
        let live = LiveState()
        let router = FrameRouter(state: live)
        router.family = .whoop4
        router.handle(frame: alarmResponseFrame(payload: [0x03, 0xAB]))
        XCTAssertTrue(live.log.contains { $0.contains("unrecognised payload") && $0.contains("03 ab") },
                      "unrecognised readback must log raw hex via handle(): \(live.log)")
    }

    /// The field-report readback (epoch 0) now fires the "NO alarm stored" branch, NOT the "unrecognised"
    /// one — proving the reframe is reachable via handle() and that the misleading label is gone.
    @MainActor
    func testHandle_noAlarmStoredReadback_logsNoAlarm() {
        let live = LiveState()
        let router = FrameRouter(state: live)
        router.family = .whoop4
        router.handle(frame: alarmResponseFrame(payload: [0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x20]))
        XCTAssertTrue(live.log.contains { $0.contains("NO alarm currently stored") && $0.contains("did not persist") },
                      "epoch-0 readback must log the 'no alarm stored' line: \(live.log)")
        XCTAssertFalse(live.log.contains { $0.contains("unrecognised payload") },
                       "epoch-0 readback must NOT log the misleading 'unrecognised' line: \(live.log)")
    }

    /// A SET_ALARM_TIME (cmd 66) COMMAND_RESPONSE now logs the strap's raw result byte — the accept/reject
    /// datum previously thrown away. No verdict is claimed (4.0 result-code meaning is unverified), so the
    /// test pins only that the raw byte is surfaced.
    @MainActor
    func testHandle_setAlarmResponse_logsResultByte() {
        let live = LiveState()
        let router = FrameRouter(state: live)
        router.family = .whoop4
        // frameFromPayload lays out [origin_seq, result, payload…] as `data`; result byte = 0x03 here.
        router.handle(frame: frameFromPayload([0x42, 0x03], type: 36, seq: 0x29, cmd: 66))
        XCTAssertTrue(live.log.contains { $0.contains("SET_ALARM_TIME") && $0.contains("result=0x03") },
                      "SET_ALARM_TIME response must log the raw result byte: \(live.log)")
    }

    // MARK: - What counts as held (`StrapAlarmHold`)

    /// The 4.0's 11-byte reply carries a stored flag: a second beside a cleared flag is not an alarm.
    func testHeldAlarmNeedsTheStoredFlag() {
        let epoch: [UInt8] = [0x30, 0xD5, 0x35, 0x6A]
        let tail: [UInt8] = [0x00, 0x00, 0x04, 0x00, 0x20]
        XCTAssertEqual(FrameRouter.heldAlarmEpoch(in: responseFrame(payload: [0x01, 0x01] + epoch + tail), family: .whoop4),
                       1_781_912_880)
        XCTAssertNil(FrameRouter.heldAlarmEpoch(in: responseFrame(payload: [0x01, 0x00] + epoch + tail), family: .whoop4))
    }

    /// A 5/MG answers with the record Aura wrote, read at that family's own offset, and the answer reaches the manager.
    @MainActor
    func testAFiveAnswerReachesTheManager() {
        let router = FrameRouter(state: LiveState())
        router.family = .whoop5
        var answers: [Int?] = []
        router.onAlarmReadback = { answers.append($0) }
        let stored = AlarmPayload.setAlarmRev4(wakeEpochMs: 1_781_912_880_000) + [0x00]
        router.handle(frame: puffinCommandFrame(cmd: 67, seq: 0x41, payload: [0x42, 0x01] + stored, type: 36))
        router.handle(frame: puffinCommandFrame(cmd: 67, seq: 0x42,
                                                payload: [0x42, 0x01, 0x04, 0x01] + [UInt8](repeating: 0, count: 19), type: 36))
        XCTAssertEqual(answers, [1_781_912_880, nil])
    }

    /// The payload ends before the crc32 and keeps the padding, whatever the record's length.
    func testAFivePayloadEndsBeforeTheChecksum() {
        for count in 1...24 {
            let body = [UInt8](repeating: 0xAB, count: count)
            let frame = puffinCommandFrame(cmd: 67, seq: 1, payload: [0x42, 0x01] + body, type: 36)
            let payload = FrameRouter.commandResponsePayload(in: frame, family: .whoop5)
            XCTAssertEqual(payload.map { Array($0.prefix(count)) }, body)
            XCTAssertEqual(payload.map { Array($0.dropFirst(count)) }, [UInt8](repeating: 0, count: frame.count - 17 - count))
            XCTAssertNil(FrameRouter.commandResponsePayload(in: Array(frame.dropLast(5)), family: .whoop5), "cut short")
        }
        // A recorded 5.0 answer (command 26): 16 bytes declared from the inner record on, crc32 included.
        let recorded: [UInt8] = [0xaa, 0x01, 0x10, 0x00, 0x01, 0x00, 0x20, 0x81, 0x24, 0x93, 0x1a, 0x02, 0x01,
                                 0x2f, 0, 0, 0, 0, 0, 0, 0xf1, 0xc1, 0x32, 0xcb]
        XCTAssertEqual(FrameRouter.commandResponsePayload(in: recorded, family: .whoop5), [0x2f, 0, 0, 0, 0, 0, 0])
    }

    /// Anything but a successful record with this alarm's id is a doubt, and a doubt is written.
    func testADoubtfulFiveAnswerIsNoAlarm() {
        let record = AlarmPayload.setAlarmRev4(wakeEpochMs: 1_781_912_880_000)
        func held(_ payload: [UInt8]) -> UInt32? {
            FrameRouter.heldAlarmEpoch(in: puffinCommandFrame(cmd: 67, seq: 1, payload: payload, type: 36), family: .whoop5)
        }
        XCTAssertEqual(held([0x42, 0x01] + record), 1_781_912_880, "the 20-byte record, padded")
        XCTAssertEqual(held([0x42, 0x01] + record + [0]), 1_781_912_880, "the 21-byte record, padded")
        XCTAssertNil(held([0x42, 0x00] + record), "failure")
        XCTAssertNil(held([0x42, 0x02] + record), "pending")
        XCTAssertNil(held([0x42, 0x01, 0x04, 0x02] + record.dropFirst(2)), "another slot")
        XCTAssertNil(held([0x42, 0x01] + record.prefix(12)), "cut short")
        XCTAssertNil(held([0x42, 0x01]), "empty")
    }

    /// A 4.0 reply without the stored flag may show a second the strap no longer holds.
    func testAFourAnswerWithoutTheFlagIsNoAlarm() {
        let epoch: [UInt8] = [0x30, 0xD5, 0x35, 0x6A]
        XCTAssertNil(FrameRouter.heldAlarmEpoch(in: responseFrame(payload: [0x01] + epoch + [0, 0, 0, 0]), family: .whoop4))
        XCTAssertNil(FrameRouter.heldAlarmEpoch(in: responseFrame(payload: epoch), family: .whoop4))
    }

    /// Set, run and off are reported to the manager; the wake itself has its own way.
    @MainActor
    func testTheAlarmEventsReachTheManager() {
        for family in [DeviceFamily.whoop4, .whoop5] {
            let router = FrameRouter(state: LiveState())
            router.family = family
            var touched = 0
            router.onAlarmTouched = { touched += 1 }
            for event in [UInt8(56), 57, 58, 59] {
                let body = [UInt8](repeating: 0, count: 12)
                router.handle(frame: family == .whoop5 ? puffinCommandFrame(cmd: event, seq: 1, payload: body, type: 48)
                                                       : frameFromPayload(body, type: 48, seq: 1, cmd: event))
            }
            XCTAssertEqual(touched, 3, "\(family)")
        }
    }
}
