import XCTest
@testable import ScaleProtocol

/// The shared helpers against the known answers of the standards that define them.
final class StandardAlgorithmTests: XCTestCase {
    private func hex(_ text: String) -> [UInt8] { ScaleBytes.hex(text) }

    // MARK: Ciphers

    /// FIPS 197, appendix C.1.
    func testAESBlock() throws {
        let aes = try XCTUnwrap(AES128(key: Array(0..<16)))
        XCTAssertEqual(aes.encryptBlock(hex("00112233445566778899aabbccddeeff")), hex("69c4e0d86a7b0430d8cdb78070b4c55a"))
        XCTAssertNil(AES128(key: Array(0..<15)))
    }

    /// NIST SP 800-38A, F.2.1 and F.5.1.
    func testAESModes() throws {
        let aes = try XCTUnwrap(AES128(key: hex("2b7e151628aed2a6abf7158809cf4f3c")))
        let text = hex("6bc1bee22e409f96e93d7e117393172a ae2d8a571e03ac9c9eb76fac45af8e51 30c81c46a35ce411e5fbc1191a0a52ef f69f2445df4f9b17ad2b417be66c3710")
        let iv = hex("000102030405060708090a0b0c0d0e0f")
        XCTAssertEqual(Array(aes.chainedEncrypt(text, iv: iv).prefix(64)), hex("7649abac8119b246cee98e9b12e9197d 5086cb9b507219ee95db113a917678b2 73bed6b8e3c1743b7116e69e22229516 3ff1caa1681fac09120eca307586e1a7"))
        XCTAssertEqual(aes.counterMode(text, firstBlock: hex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")), hex("874d6191b620e3261bef6864990db6ce 9806f66b7970fdff8617187bb9fffdff 5ae4df3edbd5d35e5b4f09020db03eab 1e031dda2fbe03d1792170a0f3009cee"))
        for count in 0...33 {
            let text = [UInt8](repeating: 7, count: count)
            XCTAssertEqual(aes.chainedDecrypt(aes.chainedEncrypt(text, iv: iv), iv: iv), text)
        }
        XCTAssertNil(aes.chainedDecrypt([1, 2, 3], iv: iv))
    }

    /// NIST SP 800-38C, example 3.
    func testAESCCM() {
        let cipher = hex("e3b201a9f5b71a7a9b1ceaeccd97e70b6176aad9a4428aa5")
        var tag = hex("484392fbc1b09951")
        func open() -> [UInt8]? {
            AESCCM.open(ciphertext: cipher, tag: tag, nonce: hex("101112131415161718191a1b"), aad: Array(0x00...0x13), key: Array(0x40...0x4F))
        }
        XCTAssertEqual(open(), Array(0x20...0x37))
        tag[7] ^= 1
        XCTAssertNil(open())
    }

    // MARK: Digests

    /// FIPS 180-4 examples and RFC 4231, cases 2 and 6.
    func testSHA256() {
        XCTAssertEqual(SHA256.digest(Array("abc".utf8)), hex("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))
        XCTAssertEqual(SHA256.digest(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)),
                       hex("248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"))
        XCTAssertEqual(SHA256.hmac(Array("what do ya want for nothing?".utf8), key: Array("Jefe".utf8)),
                       hex("5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843"))
        XCTAssertEqual(SHA256.hmac(Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8), key: [UInt8](repeating: 0xAA, count: 131)),
                       hex("60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54"))
    }

    /// RFC 1321, appendix A.5.
    func testMD5() {
        for (text, digest) in [("", "d41d8cd98f00b204e9800998ecf8427e"), ("abc", "900150983cd24fb0d6963f7d28e17f72"),
                               ("message digest", "f96b697d7cb7938d525a2f31aaf161d0"),
                               ("12345678901234567890123456789012345678901234567890123456789012345678901234567890", "57edf4a22be3c955ac49da2e2107b67a")] {
            XCTAssertEqual(HexText.lower(MD5.digest(Array(text.utf8))), digest)
        }
    }

    /// The usual check value of a CRC is that of these nine digits.
    func testCRC16() {
        XCTAssertEqual(CRC16.xmodem(Array("123456789".utf8)), 0x31C3)
        XCTAssertEqual(CRC16.modbus(Array("123456789".utf8)), 0x4B37)
    }

    // MARK: Numbers and text

    func testByteOrder() {
        XCTAssertEqual(ScaleNumber.littleEndian16(0x1234), [0x34, 0x12])
        XCTAssertEqual(ScaleNumber.bigEndian16(0x1234), [0x12, 0x34])
        XCTAssertEqual(ScaleNumber.littleEndian32(0x1234_5678), [0x78, 0x56, 0x34, 0x12])
        XCTAssertEqual(ScaleNumber.bigEndian32(0x1234_5678), [0x12, 0x34, 0x56, 0x78])
        XCTAssertEqual(ScaleNumber.whole(.nan, in: 1...9), 1)
        XCTAssertEqual(ScaleNumber.whole(.infinity, in: 1...9), 9)
        XCTAssertEqual(ScaleNumber.saved("7", in: 1...7), 7)
        for bad in ["8", "", "x", nil] { XCTAssertNil(ScaleNumber.saved(bad, in: 1...7)) }
    }

    func testHexText() {
        XCTAssertEqual(HexText.lower([0, 0xAB, 0xFF]), "00abff")
        XCTAssertEqual(HexText.upper([0, 0xAB, 0xFF]), "00ABFF")
        XCTAssertEqual(HexText.bytes("00aBff", count: 3), [0, 0xAB, 0xFF])
        XCTAssertEqual(HexText.key(" 000102030405060708090a0b0c0d0e0f\n"), Array(0..<16))
        for bad in ["", "00abf", "00abffff", "00abfg", "+1+2+3"] { XCTAssertNil(HexText.bytes(bad, count: 3), bad) }
        XCTAssertNil(HexText.key(nil))
    }

    func testShortUUID() {
        XCTAssertEqual(ScaleUUID.short("0000fff1-0000-1000-8000-00805f9b34fb"), "FFF1")
        XCTAssertEqual(ScaleUUID.short("2a9d"), "2A9D")
        XCTAssertEqual(ScaleUUID.short("352E3000-28E9-40B8-A361-6DB4CCA4147C"), "352E3000-28E9-40B8-A361-6DB4CCA4147C")
    }

    // MARK: Dates

    func testWallClockTakesOnlyRealDates() throws {
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        func seconds(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Int? {
            WallClock(year: y, month: m, day: d, hour: h, minute: 0, second: 0).unixSeconds(in: utc)
        }
        XCTAssertEqual(seconds(1970, 1, 1), 0)
        XCTAssertEqual(seconds(2028, 2, 29), 1_835_395_200)
        for bad in [seconds(2027, 2, 29), seconds(2100, 2, 29), seconds(2027, 0, 1), seconds(2027, 13, 1), seconds(2027, 4, 31), seconds(2027, 4, 0), seconds(2027, 4, 1, 24)] {
            XCTAssertNil(bad)
        }
        let moment = Date(timeIntervalSince1970: 1_835_395_200)
        XCTAssertEqual(WallClock(moment, in: utc), WallClock(year: 2028, month: 2, day: 29, hour: 0, minute: 0, second: 0))
    }

    func testWallClockAtClockChanges() throws {
        // On 28 March 2027 Athens goes from 03:00 (+2) to 04:00 (+3), on 31 October from 04:00 back to 03:00.
        let athens = try XCTUnwrap(TimeZone(identifier: "Europe/Athens"))
        let skipped = WallClock(year: 2027, month: 3, day: 28, hour: 3, minute: 30, second: 0)
        XCTAssertNil(skipped.unixSeconds(in: athens))
        XCTAssertEqual(skipped.unixSeconds(in: athens, skippedHour: .oldOffset), 1_806_197_400)
        let twice = WallClock(year: 2027, month: 10, day: 31, hour: 3, minute: 30, second: 0)
        let seconds = try XCTUnwrap(twice.unixSeconds(in: athens))
        XCTAssertTrue([1_824_942_600, 1_824_946_200].contains(seconds), "\(seconds)")
        XCTAssertEqual(WallClock(RecordTime.date(seconds), in: athens), twice)
    }

    func testRecordsMoreThanADayAheadAreRefused() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(RecordTime.isTooFarAhead(1_800_086_400, now: now))
        XCTAssertTrue(RecordTime.isTooFarAhead(1_800_086_401, now: now))
    }

    // MARK: Body limits

    func testImpossibleValuesAreEmptiedNotMoved() {
        var reading = ScaleMeasurement(weightKg: 70)
        reading.bodyFatPercent = 2.9; reading.waterPercent = 100.1; reading.musclePercent = 0; reading.boneKg = 6.1
        reading.visceralFat = -1; reading.fatFreeMassKg = 70; reading.basalMetabolismKcal = .nan; reading.resistanceOhm = 0
        BodyLimits.removeImpossible(from: &reading)
        XCTAssertEqual(reading, ScaleMeasurement(weightKg: 70))
        reading.bodyFatPercent = 3; reading.waterPercent = 100; reading.musclePercent = 0.1; reading.boneKg = 6
        reading.visceralFat = 60; reading.fatFreeMassKg = 69.9
        let possible = reading
        BodyLimits.removeImpossible(from: &reading)
        XCTAssertEqual(reading, possible)
        XCTAssertFalse(BodyLimits.weightKg.contains(500.1))
        XCTAssertFalse(BodyLimits.weightKg.contains(0))
    }
}
