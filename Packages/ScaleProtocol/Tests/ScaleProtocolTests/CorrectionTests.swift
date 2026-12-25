import XCTest
@testable import ScaleProtocol

/// The corrections of the evening of 25 Dec 2026.
final class CorrectionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private let man = ScaleUser(age: 40, male: true, heightCm: 180)
    private let ahead: UInt32 = 1_900_000_000

    private func context(_ user: ScaleUser? = nil, _ found: Set<String> = [], saved: [String: String] = [:]) -> ScaleGattContext {
        ScaleGattContext(user: user ?? man, now: now, characteristics: found, saved: saved)
    }

    private func send(_ driver: inout some ScaleGattDriver, _ place: String, _ hex: String, _ context: ScaleGattContext) -> ScaleGattOutput {
        driver.received(characteristic: place, bytes: ScaleBytes.hex(hex), context)
    }

    // MARK: Eufy C20

    private func c20(_ kg: Double, _ ohm: Double, _ user: ScaleUser) -> ScaleMeasurement? {
        var record = [UInt8](repeating: 0, count: 19)
        record[10] = 0xC1
        record.replaceSubrange(12..<14, with: ScaleNumber.littleEndian16(Int(kg * 100)))
        record[15] = 71
        record.replaceSubrange(17..<19, with: ScaleNumber.littleEndian16(Int(ohm * 10)))
        var driver = EufyC20Driver()
        guard case .finished(let m) = driver.handle(ScaleAdvertisement(manufacturerData: [0xBC64: record]), user: user) else { return nil }
        return m
    }

    func testC20VisceralLevel() throws {
        XCTAssertEqual(try XCTUnwrap(c20(90, 500, man)?.visceralFat), 13.44977, accuracy: 0.0001)
        // By hand: 50 × (0.691 − 0.0024 × 160) − 0.027 × 160 + 0.07 × 40 − 10.5. The old formula was far below zero here.
        XCTAssertEqual(try XCTUnwrap(c20(50, 550, ScaleUser(age: 40, male: false, heightCm: 160))?.visceralFat), 3.33, accuracy: 0.0001)
    }

    // MARK: Older Beurer

    private let id = "000001C72B904D3E", number = "1954940996926"

    private func beurerRecord(_ time: UInt32) -> [String] {
        let record = String(format: "%08X", time) + "0640" + "01F4" + "00C8" + "0226" + "0190" + "0106" + "06A408FC00F0"
        return [String(record.prefix(22)), String(record.dropFirst(22).prefix(22))]
    }

    private func live(_ time: UInt32, for owner: String) -> [String] {
        ["E759030101" + owner, "E7590302" + beurerRecord(time)[0], "E7590303" + beurerRecord(time)[1]]
    }

    private func storedTwo(_ first: UInt32, _ second: UInt32) -> [String] {
        let a = beurerRecord(first), b = beurerRecord(second)
        return ["E7F04104", "E7420401" + a[0], "E7420402" + a[1], "E7420403" + b[0], "E7420404" + b[1]]
    }

    private func beurer(_ driver: inout BeurerSanitasDriver, _ frames: [String], _ context: ScaleGattContext) -> ScaleGattOutput {
        var output = driver.connected(context)
        for frame in frames { output = send(&driver, "FFE1", frame, context) }
        return output
    }

    private var known: [String] { ["E600", "E7F04F005A141401", "E7F0330001", "E7340101" + id + "4F545454"] }

    func testALiveWeighInIsHandedOverWhenTheScaleHangsUp() {
        let linked = context(saved: ["remoteUserId": number])
        var driver = BeurerSanitasDriver()
        _ = beurer(&driver, known + ["E7F04100"] + live(1_794_999_990, for: id), linked)
        let output = driver.disconnected(linked)
        XCTAssertEqual(output.measurements.map(\.weightKg), [80])
        XCTAssertNil(output.save["lastTimestamp"], "older stored weigh-ins must still count as new")
        XCTAssertEqual(driver.disconnected(linked), ScaleGattOutput())
        // The scale's own copy comes in the next connection, with an older weigh-in that is new.
        var later = linked
        later.saved.merge(output.save) { $1 }
        driver = BeurerSanitasDriver()
        XCTAssertEqual(beurer(&driver, known + storedTwo(1_794_900_000, 1_794_999_990), later).measurements.map(\.timestamp),
                       [Date(timeIntervalSince1970: 1_794_900_000)])
    }

    func testOnlyALiveWeighInOfTheConfirmedWearerSurvivesTheHangUp() {
        let linked = context(saved: ["remoteUserId": number])
        let stored = beurerRecord(1_794_999_990)
        let guessed = ScaleDriverFactory.make(ScaleCatalog.entry(id: "beurer-sanitas")!, user: man, saved: [:], now: now)
        guard case .gatt(let made) = guessed, let guessing = made as? BeurerSanitasDriver else { return XCTFail() }
        // Initials "AUR" and birth year 1986 fit the profile, but so could another person's.
        let namesake = Array(known.dropLast()) + ["E7340101" + id + "41555256"]
        for (start, frames, context) in [
            (BeurerSanitasDriver(), known + ["E7F04100"] + live(1_794_999_990, for: "000001C72B904D3F"), linked),
            (BeurerSanitasDriver(), known + ["E7F04104", "E7420401" + stored[0], "E7420402" + stored[1]], linked),
            (guessing, namesake + ["E7F04100"] + live(1_794_999_990, for: id), self.context()),
            (BeurerSanitasDriver(), Array(known.dropLast(2)) + live(1_794_999_990, for: id), linked),
        ] {
            var driver = start
            _ = beurer(&driver, frames, context)
            XCTAssertNil(driver.pendingInteraction)
            XCTAssertEqual(driver.disconnected(context), ScaleGattOutput())
        }
    }

    func testAnImpossibleBirthYearClosesTheQuestion() {
        let agreed = context(ScaleUser(age: 140, male: true, heightCm: 180), saved: ["allowRegister": "true"])
        guard case .gatt(let made) = ScaleDriverFactory.make(ScaleCatalog.entry(id: "beurer-sanitas")!, user: agreed.user, saved: agreed.saved, now: now),
              var driver = made as? BeurerSanitasDriver else { return XCTFail() }
        _ = beurer(&driver, ["E600", "E7F04F005A141401", "E7F0330000"], agreed)
        XCTAssertEqual(driver.answerPendingUserQuestion(agreed), ScaleGattOutput())
        XCTAssertEqual(driver.issue, .profileRequired)
        XCTAssertNil(driver.answerPendingUserQuestion(agreed))
    }

    // MARK: A scale's clock that is ahead

    func testALiveBeurerWeighInKeepsItsWeightWithoutTheDate() {
        let linked = context(saved: ["remoteUserId": number])
        var driver = BeurerSanitasDriver()
        let output = beurer(&driver, known + ["E7F04100", "E7F03600", "E7F04000"] + live(ahead, for: id), linked)
        XCTAssertEqual(output.measurements.map(\.weightKg), [80])
        XCTAssertNil(output.measurements.first?.timestamp)
        XCTAssertNil(output.save["lastTimestamp"])
        XCTAssertTrue(output.finished)
        // Its stored copy is no longer dated ahead some years later, and is still the same weigh-in.
        var later = linked
        later.saved.merge(output.save) { $1 }
        later.now = Date(timeIntervalSince1970: Double(ahead) + 60)
        driver = BeurerSanitasDriver()
        XCTAssertEqual(beurer(&driver, known + storedTwo(ahead - 100, ahead), later).measurements.map(\.timestamp),
                       [Date(timeIntervalSince1970: Double(ahead) - 100)])
    }

    private static let miHistory = "00002A2F-0000-3512-2118-0009AF100700"

    func testALiveMiWeighInKeepsItsWeightWithoutTheDate() {
        // The clock stands at 18 November 2026, 11:06:40 UTC. The record says a day and 20 seconds later.
        let record = "22703fea070b130b0700"
        let found = context(nil, [Self.miHistory, "2A9D"])
        var driver = MiScaleDriver(zone: .gmt)
        _ = driver.connected(found)
        XCTAssertEqual(send(&driver, Self.miHistory, record, found).measurements, [], "a stored one")
        _ = send(&driver, Self.miHistory, "03", found)
        let output = send(&driver, Self.miHistory, record, found)
        XCTAssertEqual(output.measurements, [ScaleMeasurement(weightKg: 81.2)])
        XCTAssertNil(output.save["mi-scale.lastImported"])
        XCTAssertEqual(send(&driver, "2A9D", record, found).measurements, [], "the same weigh-in")
        // Neither does a true date have to wait, nor does the scale's repeat count in the next connection.
        XCTAssertEqual(send(&driver, "2A9D", "22703fea070b120b0600", found).measurements.count, 1)
        let later = context(nil, ["2A9D"], saved: output.save)
        _ = driver.connected(later)
        XCTAssertEqual(send(&driver, "2A9D", record, later).measurements, [])
        // Two days on, the scale sends its stored copy, whose date no longer lies ahead.
        var muchLater = context(nil, [Self.miHistory], saved: output.save)
        muchLater.now += 2 * 86_400
        driver = MiScaleDriver(zone: .gmt)
        _ = driver.connected(muchLater)
        XCTAssertEqual(send(&driver, Self.miHistory, record, muchLater).measurements, [])
    }

    func testAnS200WithAClockAheadGivesTheNextWeighIn() {
        func frame(_ hex: String) -> ScaleAdvertisement { ScaleAdvertisement(serviceData: ["FE95": ScaleBytes.hex(hex)]) }
        let first = frame("4859044c053ab7f44acf1131f580e092a2020000f5c91650"), second = frame("4859044c06ff8686b8fcc13c11b060134302000054cd60ba")
        var driver = XiaomiS800Driver(bindKeyHex: "9c41e7d2035b8fa6172ec4906bd83f55", address: "5A:31:C7:0E:94:2B", lastStamp: nil,
                                      now: { Date(timeIntervalSince1970: 1_803_214_700 - 3 * 86_400) })
        // It repeats its last weigh-in for long, so the first one heard may be old.
        XCTAssertEqual(driver.handle(first, user: man), .ignored)
        XCTAssertEqual(driver.handle(first, user: man), .ignored)
        XCTAssertEqual(driver.handle(second, user: man), .finished(ScaleMeasurement(weightKg: 64.1)))
    }

    func testTheMiResistanceStillFollowsAWeightDatedAhead() {
        let found = context(nil, [Self.miHistory, "2A9C"])
        var driver = MiScaleDriver(zone: .gmt)
        _ = driver.connected(found)
        _ = send(&driver, Self.miHistory, "03", found)
        let weights = ["0224f707050e062a1e0000703f", "0226f707050e062a211502703f", "0226f707050e062a221502703f"]
            .map { send(&driver, Self.miHistory, $0, found).measurements }
        XCTAssertEqual(weights.map(\.count), [1, 1, 0])
        XCTAssertEqual(weights[1].first?.resistanceOhm, 533)
        XCTAssertNil(weights[1].first?.timestamp)
    }

    func testALive1byoneWeighInKeepsItsWeightWithoutTheDate() {
        let dated = "cfd214c21f2143650000d307f70205070e09"
        func check(_ start: some ScaleGattDriver) {
            var driver = start
            _ = driver.connected(context())
            let output = send(&driver, "FFF4", dated, context())
            XCTAssertEqual(output.measurements.map(\.weightKg), [81.3], driver.id)
            XCTAssertNil(output.measurements.first?.timestamp)
            XCTAssertEqual(output.save, [:])
            // While stored records arrive the same frame is one of them.
            _ = driver.connected(context())
            _ = send(&driver, "FFF4", "f100", context())
            XCTAssertEqual(send(&driver, "FFF4", dated, context()), ScaleGattOutput())
        }
        check(OneByoneDriver(zone: .gmt))
        check(EufyC1P1A1Driver(zone: .gmt))
    }

    func testAStored1byoneRecordOfMonth13IsNotMovedToDecember() {
        var driver = OneByoneDriver(zone: .gmt)
        _ = driver.connected(context())
        _ = send(&driver, "FFF4", "f100", context())
        XCTAssertEqual(send(&driver, "FFF4", "cfd214c21f2143650000d307e90d01070e09", context()), ScaleGattOutput())
        XCTAssertEqual(send(&driver, "FFF4", "cfd214c21f2143650000d307e90c01070e09", context()).measurements.count, 1, "December")
    }

    func testALiveYunmaiWeighInKeepsItsWeightWithoutTheDate() {
        let frame = "0d14120200" + String(format: "%08x", ahead) + "00002e6118c902240000dd"
        let linked = context(saved: ["yunmai/uid": "11873"])
        func check(_ start: some ScaleGattDriver) {
            var driver = start
            _ = driver.connected(linked)
            let output = send(&driver, "FFE4", frame, linked)
            XCTAssertEqual(output.measurements.map(\.weightKg), [63.45], driver.id)
            XCTAssertNil(output.measurements.first?.timestamp)
            var later = linked
            later.now += 30
            XCTAssertEqual(send(&driver, "FFE4", frame, later).measurements, [], "a repeat of the same frame")
        }
        check(YunmaiMiniDriver())
        check(YunmaiSEDriver())
    }

    // MARK: Values beyond a limit

    private func okok(_ kg: Double, _ ohm: Double, _ user: ScaleUser, attributes: UInt8 = 0x05) -> ScaleMeasurement? {
        let raw = attributes == 0x05 ? Int((kg * 100).rounded()) : Int(kg)
        let record = ScaleNumber.bigEndian16(raw) + ScaleNumber.bigEndian16(Int((ohm * 10).rounded()))
            + [0, 0, attributes] + [UInt8](repeating: 0, count: 6)
        var driver = OkOkDriver()
        guard case .finished(let m) = driver.handle(ScaleAdvertisement(name: "ADV", manufacturerData: [0x01C0: record]), user: user) else { return nil }
        return m
    }

    func testOkOkMovesNothingToALimit() throws {
        let heavy = try XCTUnwrap(okok(104.05, 419.5, ScaleUser(age: 46, male: false, heightCm: 172)))
        XCTAssertNil(heavy.bodyFatPercent, "over 45 %")
        XCTAssertNil(heavy.fatFreeMassKg)
        XCTAssertNil(heavy.boneKg)
        XCTAssertNotNil(heavy.waterPercent)
        let lean = try XCTUnwrap(okok(59.25, 566.4, ScaleUser(age: 19, male: true, heightCm: 181)))
        XCTAssertNotNil(lean.bodyFatPercent)
        XCTAssertNil(lean.visceralFat, "under level 1")
    }

    func testBodyValuesNeedABodysResistance() throws {
        for ohm in [61, 199.9, 1500.1] {
            XCTAssertEqual(okok(80, ohm, man), ScaleMeasurement(weightKg: 80), "\(ohm)")
            var driver = OneByoneDriver(zone: .gmt)
            _ = driver.connected(context())
            var frame: [UInt8] = [0xCF] + ScaleNumber.littleEndian16(Int(ohm * 10)) + ScaleNumber.littleEndian16(8000) + [0, 0, 0, 0, 0]
            frame.append(frame.reduce(0, ^))
            XCTAssertEqual(driver.received(characteristic: "FFF4", bytes: frame, context()).measurements, [ScaleMeasurement(weightKg: 80)], "\(ohm)")
        }
        XCTAssertNotNil(try XCTUnwrap(okok(80, 500, man)).bodyFatPercent)
    }

    func testYunmaiAndC20MoveNothingToALimit() {
        var m = ScaleMeasurement(weightKg: 121.8)
        YunmaiFormula.apply(to: &m, fat: 50, user: ScaleUser(age: 24, male: true, heightCm: 177))
        XCTAssertEqual(m.bodyFatPercent, 50)
        XCTAssertNil(m.visceralFat, "over level 30")
        // A low resistance makes nearly the whole body muscle.
        let c20 = c20(72, 200, ScaleUser(age: 25, male: true, heightCm: 178))
        XCTAssertNotNil(c20?.bodyFatPercent)
        XCTAssertNil(c20?.musclePercent)
    }

    func testMiRenphoFormulasMoveNothingToALimit() throws {
        func person(_ kg: Double, _ ohm: Double, _ user: ScaleUser) throws -> MiRenphoFormulas.Person {
            try XCTUnwrap(MiRenphoFormulas.Person(weightKg: kg, ohm: ohm, user: user))
        }
        let woman = ScaleUser(age: 52, male: false, heightCm: 160)
        // 47 % fat: the classic formula ends at 45 %, the newer one goes on.
        XCTAssertEqual(MiRenphoFormulas.oneByoneClassic(try person(100, 520, woman)), .init())
        XCTAssertNotNil(MiRenphoFormulas.xiaomi(try person(100, 520, woman)).fat)
        // Water under 35 %, and the muscle worked out from it.
        let water = MiRenphoFormulas.oneByoneNew(try person(130, 500, woman))
        XCTAssertNotNil(water.fat)
        XCTAssertNil(water.water)
        XCTAssertNil(water.muscle)
        // Fat over 60 %.
        XCTAssertEqual(MiRenphoFormulas.renphoES26BB(try person(130, 500, woman)), .init())
        // A visceral level between 0 and 1.
        XCTAssertNil(MiRenphoFormulas.xiaomi(try person(39.6, 735, ScaleUser(age: 12, male: true, heightCm: 148))).visceral)
    }

    // MARK: The shared estimate

    func testBoneShareAndWaterOfTheSharedEstimate() throws {
        for (user, lean, litres) in [(man, 62.24, 44.76), (ScaleUser(age: 40, male: false, heightCm: 180), 58.782, 41.71)] {
            var m = ScaleMeasurement(weightKg: 80)
            StandardImpedance.apply(to: &m, resistance: 500, user: user)
            XCTAssertEqual(try XCTUnwrap(m.boneKg), 0.056 * lean, accuracy: 1e-9)
            XCTAssertEqual(try XCTUnwrap(m.waterPercent), 100 * litres / 80, accuracy: 1e-9)
        }
    }

    // MARK: Units

    func testPoundsAndStonesAreExact() throws {
        // 180 lb; 12 st 5 lb.
        XCTAssertEqual(try XCTUnwrap(okok(180, 500, man, attributes: 0x13)).weightKg, 180 * 0.45359237, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(okok(Double(12 << 8 | 5), 500, man, attributes: 0x1B)).weightKg, 12 * 6.35029318 + 5 * 0.45359237, accuracy: 1e-9)
        var driver = MiScaleDriver(zone: .gmt)
        let found = context(nil, ["2A9D"])
        _ = driver.connected(found)
        let kg = send(&driver, "2A9D", "235046ea070b120b0600", found).measurements.first?.weightKg
        XCTAssertEqual(try XCTUnwrap(kg), 180 * 0.45359237, accuracy: 1e-9)
    }

    // MARK: Names that come only once

    func testOmronKeepsTheModelWhenAnAdvertisementHasNoName() {
        var driver = OmronWlcDriver()
        driver.prepare(advertisement: ScaleAdvertisement(name: "HBF-227T"))
        driver.prepare(advertisement: ScaleAdvertisement(name: ""))
        XCTAssertFalse(driver.connected(context(nil, [OmronWlcFakeScale.keyChannel])).finished)
    }

    func testRenphoIsRememberedWhenAnAdvertisementHasNoName() {
        var driver = QNDriver()
        driver.prepare(advertisement: ScaleAdvertisement(name: "Renpho-Scale"))
        driver.prepare(advertisement: ScaleAdvertisement(name: ""))
        let places = context(nil, ["FFF1", "FFF2"])
        _ = driver.connected(places)
        guard case .write(_, _, let bytes, _)? = send(&driver, "FFF1", "2105ff0025", places).commands.first else { return XCTFail() }
        XCTAssertEqual(bytes.prefix(4), [0xA0, 0x0D, 0x02, 0xFE])
    }
}
