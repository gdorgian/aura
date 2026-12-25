import XCTest
@testable import WhoopProtocol

/// type-47 HISTORICAL_DATA V24 — the 14-day biometric store record. Mirrors the Python
/// test at tests/test_historical_v24.py: a SYNTHETIC record (HR=63, one R-R, on-wrist) built
/// by scripts/gen_synthetic_fixtures.historical_v24(). No real on-device capture is embedded.
final class HistoricalV24Tests: XCTestCase {
    // A synthetic V24 record (unix anchored to 1700000000, gravity a synthetic ~1g unit vector).
    private let v24Hex =
        "aa5a008e2f18000000000000f153650000000000003f0152030000000000000000dc053075" +
        "000000cdcc4c3dcdcccc3d5a657e3f00000040cdcc4c3dcdcccc3d5a657e3f504668428403" +
        "200364006400b80bb80b000000000000c25c1a88"

    private func bytes(_ s: String) -> [UInt8] {
        var out = [UInt8](); out.reserveCapacity(s.count / 2); var i = s.startIndex
        while i < s.endIndex { let j = s.index(i, offsetBy: 2)
            out.append(UInt8(s[i..<j], radix: 16)!); i = j }
        return out
    }

    func testV24DecodesAsHistoricalData() {
        let out = parseFrame(bytes(v24Hex))
        XCTAssertTrue(out.ok)
        XCTAssertEqual(out.typeName, "HISTORICAL_DATA")
        XCTAssertEqual(out.crcOK, true)
        XCTAssertEqual(out.seq, 24)  // version byte
    }

    func testV24BiometricFields() {
        let p = parseFrame(bytes(v24Hex)).parsed
        XCTAssertEqual(p["hist_version"]?.intValue, 24)
        XCTAssertEqual(p["unix"]?.intValue, 1700000000)  // synthetic anchor epoch
        XCTAssertEqual(p["heart_rate"]?.intValue, 63)
        XCTAssertEqual(p["rr_count"]?.intValue, 1)
        XCTAssertEqual(p["rr_intervals"]?.intArrayValue, [850])
        XCTAssertEqual(p["packed_block_33"]?.intValue, 220)
        XCTAssertEqual(p["packed_block_34"]?.intValue, 5)
        XCTAssertEqual(p["quality_byte_35"]?.intValue, 48)
        XCTAssertNil(p["ppg_green"])                           // @33 and @34 carry a packed block, not green light
        XCTAssertNil(p["ppg_red_ir"])
        XCTAssertEqual(p["skin_contact"]?.intValue, 64)
        XCTAssertEqual(p["spo2_red"]?.intValue, 18000)
        XCTAssertEqual(p["spo2_ir"]?.intValue, 17000)
        XCTAssertEqual(p["skin_temp_raw"]?.intValue, 100)              // @76, tenths (gdorgian/aura#6)
        XCTAssertNil(p["unknown_72"])                                   // @72 is no temperature
        XCTAssertNil(p["resp_rate_raw"])                       // @80 is not respiration (gdorgian/aura#6)
        XCTAssertEqual(p["optical_ctrl_80"]?.intValue, 3000)
        XCTAssertEqual(p["optical_ctrl_82"]?.intValue, 3000)
        XCTAssertNil(p["signal_quality"])                      // @82 is an optical control word
        XCTAssertEqual(p["sleep_state_byte"]?.intValue, 0)
        XCTAssertEqual(p["sleep_state"]?.intValue, 0)
    }

    func testV24GravityIsF32UnitVector() {
        let p = parseFrame(bytes(v24Hex)).parsed
        // gravity is a 3xf32 vector stored unrounded as .double; magnitude must be ~1g.
        guard case .double(let gx)? = p["gravity_x"],
              case .double(let gy)? = p["gravity_y"],
              case .double(let gz)? = p["gravity_z"] else {
            return XCTFail("gravity components must decode as unrounded .double")
        }
        let mag = (gx * gx + gy * gy + gz * gz).squareRoot()
        XCTAssertGreaterThan(mag, 0.9)
        XCTAssertLessThan(mag, 1.1)
    }

    func testV24ExtractHistoricalStreams() {
        let out = parseFrame(bytes(v24Hex))
        let st = extractHistoricalStreams([out], deviceClockRef: 0, wallClockRef: 0, family: .whoop5)
        XCTAssertEqual(st.hr, [HRSample(ts: 1700000000, bpm: 63)])
        XCTAssertEqual(st.rr, [RRInterval(ts: 1700000000, rrMs: 850,
                                         srcChannel: .whoop5Historical)])
        XCTAssertEqual(st.spo2.first, SpO2Sample(ts: 1700000000, red: 18000, ir: 17000))
        XCTAssertEqual(st.skinTemp.first, SkinTempSample(ts: 1700000000, raw: 100))
        XCTAssertTrue(st.resp.isEmpty)
        let g = try! XCTUnwrap(st.gravity.first)
        XCTAssertEqual(g.ts, 1700000000)
        XCTAssertEqual(g.unit, "g")
    }

    /// The fixture with one gravity axis replaced by `bits` (an f32 pattern) and the CRC32 trailer resealed.
    private func v24Frame(gravityAxis axis: String, bits: UInt32) throws -> [UInt8] {
        var b = bytes(v24Hex)
        let value = try XCTUnwrap(parseFrame(b).parsed[axis]?.doubleValue)
        let old = Float(value).bitPattern
        let pattern = (0..<4).map { UInt8(truncatingIfNeeded: old >> (8 * UInt32($0))) }
        let at = try XCTUnwrap((0...(b.count - 4)).first { Array(b[$0..<$0 + 4]) == pattern })
        for k in 0..<4 { b[at + k] = UInt8(truncatingIfNeeded: bits >> (8 * UInt32(k))) }
        let payloadEnd = b.count - 4
        let c = crc32(b, 4, payloadEnd)
        for k in 0..<4 { b[payloadEnd + k] = UInt8(truncatingIfNeeded: c >> (8 * UInt32(k))) }
        XCTAssertEqual(parseFrame(b).crcOK, true, "the resealed frame must pass its CRC, or this tests nothing")
        return b
    }

    /// The fixture with the @84 state byte set to `byte` and the CRC32 trailer resealed.
    private func v24Frame(stateByte byte: UInt8) -> [UInt8] {
        var b = bytes(v24Hex)
        b[84] = byte
        let payloadEnd = b.count - 4
        let c = crc32(b, 4, payloadEnd)
        for k in 0..<4 { b[payloadEnd + k] = UInt8(truncatingIfNeeded: c >> (8 * UInt32(k))) }
        XCTAssertEqual(parseFrame(b).crcOK, true, "the resealed frame must pass its CRC, or this tests nothing")
        return b
    }

    /// @84 bits 4-5 are the strap's own state, with the 5/MG v18 codes; the other bits do not leak in.
    func testV24StateByteDecodesBits4To5() {
        for (byte, state) in [(UInt8(0x00), 0), (0x13, 1), (0x2C, 2), (0x30, 3), (0xE1, 2)] {
            let p = parseFrame(v24Frame(stateByte: byte)).parsed
            XCTAssertEqual(p["sleep_state_byte"]?.intValue, Int(byte))
            XCTAssertEqual(p["sleep_state"]?.intValue, state, "byte 0x\(String(byte, radix: 16))")
        }
    }

    /// A WHOOP 4.0 banks only asleep (2) and wake (0): its "up" (3) is not awake evidence, and "still"
    /// (1) is unchecked, so neither reaches the sleep chain.
    func testV24BanksOnlyAsleepAndWake() {
        for (byte, banked) in [(UInt8(0x00), [0]), (0x10, []), (0x20, [2]), (0x30, [])] {
            let st = extractHistoricalStreams([parseFrame(v24Frame(stateByte: byte))],
                                              deviceClockRef: 0, wallClockRef: 0, family: .whoop4)
            XCTAssertEqual(st.sleepState.map(\.state), banked, "byte 0x\(String(byte, radix: 16))")
            XCTAssertEqual(st.sleepState.first?.rawByte, banked.isEmpty ? nil : Int(byte))
            XCTAssertEqual(st.hr.count, 1, "the rest of the record still banks")
        }
    }

    /// @76 banks only 5-45 °C: under that it is no skin reading, and over it would read as a pre-fix @72 row.
    func testV24SkinTemperatureGate() {
        for (tenths, banked) in [(49, false), (50, true), (297, true), (450, true), (451, false), (826, false)] {
            var b = bytes(v24Hex)
            b[76] = UInt8(tenths & 0xFF); b[77] = UInt8(tenths >> 8)
            let payloadEnd = b.count - 4
            let c = crc32(b, 4, payloadEnd)
            for k in 0..<4 { b[payloadEnd + k] = UInt8(truncatingIfNeeded: c >> (8 * UInt32(k))) }
            let st = extractHistoricalStreams([parseFrame(b)], deviceClockRef: 0, wallClockRef: 0, family: .whoop4)
            XCTAssertEqual(st.skinTemp.map(\.raw), banked ? [tenths] : [], "@76 = \(tenths)")
            XCTAssertEqual(st.hr.count, 1, "the rest of the record still banks")
        }
    }

    func testGravityRowWithANonFiniteAxisIsNotStored() throws {
        for axis in ["gravity_x", "gravity_y", "gravity_z"] {
            for bits: UInt32 in [0x7FC0_0000, 0x7F80_0000, 0xFF80_0000] {   // NaN, +inf, -inf
                let frame = try v24Frame(gravityAxis: axis, bits: bits)
                let parsed = parseFrame(frame)
                let st = extractHistoricalStreams([parsed], deviceClockRef: 0, wallClockRef: 0, family: .whoop5)
                XCTAssertTrue(st.gravity.isEmpty, "\(axis) = \(String(bits, radix: 16))")
                XCTAssertEqual(st.hr, [HRSample(ts: 1700000000, bpm: 63)], "the rest of the record still banks")
            }
        }
        // A finite edit keeps the row: the gate is finiteness, not the value.
        let finite = try v24Frame(gravityAxis: "gravity_z", bits: Float(0.5).bitPattern)
        let st = extractHistoricalStreams([parseFrame(finite)], deviceClockRef: 0, wallClockRef: 0, family: .whoop5)
        XCTAssertEqual(st.gravity.first?.z, 0.5)
    }

    func testUnmappedVersionFallsBackGracefully() {
        var bad = bytes(v24Hex)
        bad[5] = 99  // flip version byte to an unmapped value
        let out = parseFrame(bad)
        // The flipped byte is inside the CRC32-covered inner record, so the frame is NOT intact and
        // `ok` says so — it used to report a positive verdict for exactly this deliberately corrupted
        // frame. Decoding stays defensive: the fields are still readable for an inspector.
        XCTAssertFalse(out.ok)
        XCTAssertEqual(out.rejectReason, .payloadCRCMismatch)
        XCTAssertEqual(out.crcOK, false)
        XCTAssertEqual(out.parsed["hist_version"]?.intValue, 99)
    }
}
