import Foundation
import ScaleProtocol
import XCTest

/// Everything the two apps call, through a plain import: it stops compiling when a name or a signature changes.
final class PublicInterfaceTests: XCTestCase {
    private let user = ScaleUser(age: 41, male: false, heightCm: 167)

    func testCatalogue() throws {
        let find: (String) -> ScaleCatalogEntry? = ScaleCatalog.entry(id:)
        let brands: [(brand: String, entries: [ScaleCatalogEntry])] = ScaleCatalog.byBrand
        XCTAssertEqual(brands.flatMap(\.entries).count, ScaleCatalog.all.count)
        XCTAssertEqual(brands.first?.brand, "Xiaomi")
        XCTAssertNil(find("no such scale"))

        let entry = try XCTUnwrap(find("xiaomi-s800"))
        let texts: [String] = [entry.id, entry.brand, entry.model]
        XCTAssertEqual(texts, ["xiaomi-s800", "Xiaomi", "S200 / S800"])
        let setup: ScaleCatalogEntry.Setup = entry.setup
        switch setup {
        case .none, .ownerAddress: XCTFail()
        case .ownerKey: break
        }
        XCTAssertTrue(setup == .ownerKey)
        let writes: ScaleCatalogEntry.ScaleWrites = entry.writes
        XCTAssertTrue(writes != .userProfile)
        let flags: [Bool] = [entry.composition, entry.mixesPeople]
        XCTAssertEqual(flags, [false, false])

        let fields: [ScaleSetupField] = entry.setupFields
        let field = try XCTUnwrap(fields.first)
        let shown: (String, String, String, Bool) = (field.key, field.title, field.hint, field.secret)
        XCTAssertFalse(shown.0.isEmpty || shown.1.isEmpty || shown.2.isEmpty)
        XCTAssertTrue(shown.3)
        let ready: Bool = entry.isReady(saved: [field.key: "x"])
        XCTAssertTrue(ready)
        let allow: String = ScaleCatalogEntry.allowProfileKey
        XCTAssertEqual(allow, "allowRegister")
    }

    func testFactoryAndPendingQuestion() throws {
        let entry = try XCTUnwrap(ScaleCatalog.entry(id: "standard-weight"))
        let instance: ScaleDriverInstance = ScaleDriverFactory.make(entry, user: user, saved: [:])
        guard case .gatt(let made) = instance else { return XCTFail() }
        guard case .gatt = ScaleDriverFactory.make(entry, user: user, saved: [:], now: Date()) else { return XCTFail() }
        var driver: any ScaleGattDriver = made
        let context = ScaleGattContext(user: user, now: Date(), characteristics: [], saved: [:])
        driver.prepare(advertisement: ScaleAdvertisement(name: "", serviceUUIDs: ["181D"]))
        let output: ScaleGattOutput = driver.connected(context)
        XCTAssertFalse(output.commands.isEmpty)
        let asks: Bool = output.needsProfileAnswer
        XCTAssertFalse(asks)
        XCTAssertTrue(ScaleGattOutput(finished: true, needsProfileAnswer: true).needsProfileAnswer)
        let answer: ScaleGattOutput? = driver.answerPendingUserQuestion(context)
        XCTAssertNil(answer)
        let huawei: [String] = [HuaweiKeys.address, HuaweiKeys.cak, HuaweiKeys.c1, HuaweiKeys.c2]
        XCTAssertEqual(huawei, ["huawei.address", "huawei.cak", "huawei.c1", "huawei.c2"])
        let slot: String = OmronWlcDriver.slotKey
        XCTAssertFalse(slot.isEmpty)
    }

    func testMeasurement() {
        var m = ScaleMeasurement(weightKg: 63.45)
        let kg: Double = m.weightKg
        let values: [WritableKeyPath<ScaleMeasurement, Double?>] = [
            \.resistanceOhm, \.bodyFatPercent, \.waterPercent, \.musclePercent, \.boneKg, \.basalMetabolismKcal,
            \.fatFreeMassKg, \.visceralFat]
        for value in values {
            XCTAssertNil(m[keyPath: value])
            m[keyPath: value] = 1
        }
        m.weightKg = kg
        let heartRate: Int? = m.heartRate, timestamp: Date? = m.timestamp
        XCTAssertNil(heartRate)
        XCTAssertNil(timestamp)
    }

    func testS400() throws {
        let reading = XiaomiS400Session.Reading(weightKg: 63.45, lowOhm: 548, highOhm: nil, heartRate: 71)
        let parts: (Double, Double?, Double?, Int?) = (reading.weightKg, reading.lowOhm, reading.highOhm, reading.heartRate)
        XCTAssertEqual(parts.0, 63.45)
        var session = XiaomiS400Session()
        XCTAssertNil(session.ingest(XiaomiS400Packet(weightKg: 63.45), at: 0))
        let rest: XiaomiS400Session.Reading? = session.flush()
        XCTAssertEqual(rest?.weightKg, 63.45)

        let key: [UInt8] = try XCTUnwrap(XiaomiS400Frame.bindKey(hex: "9c41e7d2035b8fa6172ec4906bd83f55"))
        let mac: [UInt8]? = XiaomiS400Frame.macFromPlainFrame([])
        XCTAssertNil(mac)
        let packet: XiaomiS400Packet? = XiaomiS400Frame.decode([], mac: [1, 2, 3, 4, 5, 6], key: key)
        XCTAssertNil(packet)

        let inputs = S400Inputs(age: 41, male: false, heightCm: 167, weightKg: 63.45, lowOhm: 548, highOhm: 490)
        for composition in [S400XiaomiFit.compute(inputs) ?? S400PublishedFormulas.compute(inputs), S400PublishedFormulas.compute(inputs)] as [S400Composition?] {
            let c = try XCTUnwrap(composition)
            let values: [Double?] = [c.bodyFatPercent, c.fatMassKg, c.fatFreeMassKg, c.waterKg, c.waterPercent, c.skeletalMuscleKg,
                                     c.proteinKg, c.boneKg, c.visceralFatLevel, c.basalMetabolismKcal, c.bodyAge, c.score]
            XCTAssertNotNil(values[0])
        }
    }

    func testGuest() {
        let earlier = ScaleGuest.Earlier(weightKg: 70)
        XCTAssertEqual(earlier, ScaleGuest.Earlier(weightKg: 70, ohm: nil))
        func name(_ verdict: ScaleGuest.Verdict) -> String {
            switch verdict {
            case .wearer: return "wearer"
            case .tooLight: return "light"
            case .ask(let reason):
                switch reason {
                case .first: return "first"
                case .weight: return "weight"
                case .resistance: return "resistance"
                }
            }
        }
        XCTAssertEqual(name(ScaleGuest.check(weightKg: 70, ohm: 500, earlier: earlier)), "wearer")
        XCTAssertEqual(name(ScaleGuest.check(weightKg: 9, ohm: nil, earlier: earlier)), "light")
        XCTAssertEqual(name(ScaleGuest.check(weightKg: 70, ohm: nil, earlier: nil)), "first")
        XCTAssertEqual(name(ScaleGuest.check(weightKg: 80, ohm: nil, earlier: earlier)), "weight")
        XCTAssertEqual(name(ScaleGuest.check(weightKg: 70, ohm: 900, earlier: ScaleGuest.Earlier(weightKg: 70, ohm: 500))), "resistance")
    }

    func testScanCalibration() throws {
        let made: ScanCalibration? = ScanCalibration(day: "2027-02-21", scanFatPercent: 25, scaleFat: ["xiaomi-s400/published": 27])
        let calibration = try XCTUnwrap(made)
        let day: String = calibration.day, fat: Double = calibration.scanFatPercent, offsets: [String: Double] = calibration.offsets
        XCTAssertEqual(day, "2027-02-21")
        XCTAssertEqual(fat, 25)
        XCTAssertEqual(offsets, [ScanCalibration.key(scale: "xiaomi-s400", formula: "published"): -2])
        XCTAssertEqual(try JSONDecoder().decode(ScanCalibration.self, from: JSONEncoder().encode(calibration)), calibration)
    }
}
