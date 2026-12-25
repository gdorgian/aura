import XCTest
@testable import ScaleProtocol

/// Faults found when all drivers were read again after they were joined.
final class ReviewTests: XCTestCase {
    private let man = ScaleUser(age: 52, male: true, heightCm: 174)
    private let now = Date(timeIntervalSince1970: 1_803_214_775)
    private var context: ScaleGattContext { ScaleGattContext(user: man, now: now) }

    // MARK: Values that cannot be true

    private func es26bb(_ command: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let frame = [0x55, 0xAA, command] + ScaleNumber.bigEndian16(payload.count) + payload
        return frame + [frame.reduce(0, &+)]
    }

    func testADamagedWeightIsNoReading() {
        for (hundredths, count) in [(8_815, 1), (50_000, 1), (50_001, 0), (0xFFFF_FFFF, 0)] {
            var renpho = RenphoES26BBDriver()
            _ = renpho.connected(context)
            let live = es26bb(0x14, [0x01] + ScaleNumber.bigEndian32(hundredths) + [0, 0])
            XCTAssertEqual(renpho.received(characteristic: "2A10", bytes: live, context).measurements.count, count)
            let stored = renpho.received(characteristic: "2A10", bytes: es26bb(0x15, ScaleNumber.bigEndian32(hundredths) + [0, 0, 0, 0, 0, 60]), context)
            XCTAssertEqual(stored.measurements.count, count)
            // Answered all the same, or the scale sends it for ever.
            XCTAssertEqual(stored.commands.count, 1)
        }

        var etekcity = EtekcityFit8SDriver()
        var record = [UInt8](repeating: 0, count: 20)
        record.replaceSubrange(10...12, with: [0xFF, 0xFF, 0xFF])
        record[15] = 1
        let ad = ScaleAdvertisement(manufacturerData: [0x06D0: record], serviceUUIDs: ["FFD0"])
        XCTAssertEqual(etekcity.handle(ad, user: man), .measuring(liveKg: nil))

        let wbe28 = RenphoESWBE28Driver()
        _ = wbe28.connected(context)
        XCTAssertEqual(wbe28.received(characteristic: "2A9D", bytes: [0x2E, 0xFF, 0xFF], context).measurements, [])
        XCTAssertEqual(QNWeightRecord.kilograms(0xFFFF, inTenths: true), nil)
        XCTAssertEqual(QNWeightRecord.kilograms(0xFFFF, inTenths: false), nil)
    }

    func testFitTrackHandsOverNoImpossibleWeight() {
        for (tenths, count) in [(881, 1), (5_001, 0)] {
            var driver = FitTrackDaraDriver()
            _ = driver.connected(context)
            let content = ScaleNumber.bigEndian16(tenths) + [0, 0, 0xCA]
            let frame = [0xAC, 0x02] + content + [content.reduce(0, &+)]
            _ = driver.received(characteristic: "FFB2", bytes: frame, context)
            XCTAssertEqual(driver.disconnected(context).measurements.count, count)
        }
    }

    func testARecordOfUnknownAgeIsNoReading() {
        var driver = RenphoES26BBDriver()
        _ = driver.connected(context)
        let out = driver.received(characteristic: "2A10", bytes: es26bb(0x15, ScaleNumber.bigEndian32(8_815) + [0, 0, 0xFF, 0xFF, 0xFF, 0xFF]), context)
        XCTAssertEqual(out.measurements, [])
        XCTAssertEqual(out.commands.count, 1)
    }

    // MARK: Another person's values

    /// The S200 repeats its last weigh-in for long. It must neither count nor hide the one that follows.
    func testAnOldS200WeighInIsSkippedAndTheNextOneTaken() {
        var driver = XiaomiS800Driver(bindKeyHex: "9c41e7d2035b8fa6172ec4906bd83f55", address: "5A:31:C7:0E:94:2B", lastStamp: nil,
                                      now: { [now] in now.addingTimeInterval(7200) })
        func frame(_ hex: String) -> ScaleAdvertisement { ScaleAdvertisement(serviceData: ["FE95": ScaleBytes.hex(hex)]) }
        let old = frame("4859044c053ab7f44acf1131f580e092a2020000f5c91650")
        XCTAssertEqual(driver.handle(old, user: man), .ignored)
        XCTAssertEqual(driver.handle(old, user: man), .ignored)
        XCTAssertEqual(driver.handle(frame("4859044c06ff8686b8fcc13c11b060134302000054cd60ba"), user: man),
                       .finished(ScaleMeasurement(weightKg: 64.1)))
    }

    private func c20(_ kg: Double, tenthsOfOhm: Int = 0, heartRate: UInt8 = 0) -> ScaleAdvertisement {
        var record = [UInt8](repeating: 0, count: 19)
        record[10] = 0x01 | (tenthsOfOhm > 0 ? 0x40 : 0) | (heartRate > 0 ? 0x80 : 0)
        record.replaceSubrange(12...13, with: ScaleNumber.littleEndian16(Int((kg * 100).rounded())))
        record[15] = heartRate
        record.replaceSubrange(17...18, with: ScaleNumber.littleEndian16(tenthsOfOhm))
        return ScaleAdvertisement(manufacturerData: [0xBC64: record])
    }

    func testEufyC20DoesNotMixTwoPeople() {
        var driver = EufyC20Driver()
        _ = driver.handle(c20(88.15, tenthsOfOhm: 4716), user: man)
        // Within one weigh-in the weight still moves a little.
        _ = driver.handle(c20(88.05), user: man)
        var same = driver
        XCTAssertEqual(same.flush(user: man)?.resistanceOhm, 471.6)
        XCTAssertEqual(driver.handle(c20(61.3, heartRate: 66), user: man), .measuring(liveKg: 61.3))
        let reading = driver.flush(user: man)
        XCTAssertEqual(reading?.weightKg, 61.3)
        XCTAssertEqual(reading?.heartRate, 66)
        XCTAssertNil(reading?.resistanceOhm)
        XCTAssertNil(reading?.bodyFatPercent)
    }

    private func picooc(_ kg: Double, tenthsOfOhm: Int, settled: Bool) -> [UInt8] {
        [0x39, 0x10, 0, 0, 0, 0] + ScaleNumber.bigEndian16(Int(kg * 20)) + ScaleNumber.bigEndian16(tenthsOfOhm) + [0, 0, 0, 0, 0, settled ? 0 : 1]
    }

    func testPicoocKeepsTheSettledWeightWhenTheWearerStepsOff() {
        var driver = PicoocDriver()
        _ = driver.connected(context)
        for frame in [picooc(88, tenthsOfOhm: 4700, settled: true), picooc(31, tenthsOfOhm: 0, settled: false)] {
            _ = driver.received(characteristic: "FFF1", bytes: frame, context)
        }
        let reading = driver.disconnected(context).measurements.first
        XCTAssertEqual(reading?.weightKg, 88)
        XCTAssertEqual(reading?.resistanceOhm, 470)
    }

    func testPicoocDoesNotMixTwoPeople() {
        var driver = PicoocDriver()
        _ = driver.connected(context)
        for frame in [picooc(88, tenthsOfOhm: 4700, settled: true), [0x3C, 5, 0, 66, 0], picooc(61, tenthsOfOhm: 0, settled: true)] {
            _ = driver.received(characteristic: "FFF1", bytes: frame, context)
        }
        XCTAssertEqual(driver.disconnected(context).measurements, [ScaleMeasurement(weightKg: 61)])
    }

    // MARK: Nobody registers twice

    /// Earlier versions stored the wearer as "NOO", and a user found by name was never saved by id.
    func testOlderBeurerFindsAWearerRegisteredUnderTheOldName() throws {
        let stored = try XCTUnwrap(BeurerOlderUser(ScaleBytes.hex("E7340101000001C72B904D3E4E4F4F59")))
        func profile(_ name: String, _ year: Int = 1989) -> ScaleUserProfile {
            ScaleUserProfile(name: name, birthday: .init(year: year, month: 7, day: 1))
        }
        XCTAssertTrue(stored.looksLike(profile("Aura")))
        XCTAssertFalse(stored.looksLike(profile("Aura", 1990)))
        XCTAssertFalse(stored.looksLike(profile("Maria")))

        // In the conversation: the scale is asked for this user's records, nobody is added and nothing is asked.
        let agreed = ScaleGattContext(user: man, now: now, saved: [ScaleCatalogEntry.allowProfileKey: "true"])
        var driver = BeurerSanitasDriver(profile: profile("Aura"))
        var written = driver.connected(agreed).commands
        for frame in ["E600", "E7F04F005A141401", "E7F0330001", "E7340101000001C72B904D3E4E4F4F59"] {
            written += driver.received(characteristic: "FFE1", bytes: ScaleBytes.hex(frame), agreed).commands
            written += driver.answerPendingUserQuestion(agreed)?.commands ?? []
        }
        let bytes = written.compactMap { command -> [UInt8]? in
            if case .write(_, _, let bytes, _) = command { return bytes } else { return nil }
        }
        XCTAssertEqual(bytes.last, ScaleBytes.hex("E741000001C72B904D3E"))
        XCTAssertFalse(bytes.contains { $0.starts(with: [0xE7, 0x31]) })
        XCTAssertNil(driver.pendingInteraction)
    }
}
