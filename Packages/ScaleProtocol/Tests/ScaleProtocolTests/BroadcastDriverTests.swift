import Foundation
import XCTest
@testable import ScaleProtocol

/// The decisions that concern the broadcast group, and what the recorded cases leave out.
final class BroadcastDriverTests: XCTestCase {
    private let man = ScaleUser(age: 52, male: true, heightCm: 174)
    private let noon = Date(timeIntervalSince1970: 1_803_214_775)

    private func ad(_ company: UInt16, _ hex: String, name: String = "") -> ScaleAdvertisement {
        ScaleAdvertisement(name: name, manufacturerData: [company: ScaleBytes.hex(hex)])
    }

    // MARK: OKOK boards without a settled flag

    func testThreeEqualFramesInARowSettleABoardWithoutAFlag() {
        let light = ad(0xF0FF, "5a013801", name: "ADV"), full = ad(0xF0FF, "5a017103", name: "ADV")
        var driver = OkOkDriver()
        for frame in [light, light, full, full] {
            guard case .measuring = driver.handle(frame, user: man) else { return XCTFail("settled too early") }
        }
        XCTAssertEqual(driver.handle(full, user: man), .finished(ScaleMeasurement(weightKg: 88.1)))
        XCTAssertEqual(driver.handle(full, user: man), .ignored)
        XCTAssertNil(driver.flush(user: man))
    }

    func testQuietHandsOverTheLastWeightOnce() {
        for frame in [ad(0x11CA, "a30217037161004c080000b3170000d24c5a31c70e942b"), ad(0xF0FF, "5a017103")] {
            var driver = OkOkDriver()
            XCTAssertEqual(driver.handle(frame, user: man), .measuring(liveKg: 88.1))
            XCTAssertEqual(driver.flush(user: man), ScaleMeasurement(weightKg: 88.1))
            XCTAssertNil(driver.flush(user: man))
        }
    }

    func testSteppingOffStartsTheCountAgain() {
        let full = ad(0xF0FF, "5a017103"), empty = ad(0xF0FF, "5a010000")
        var driver = OkOkDriver()
        _ = driver.handle(full, user: man)
        _ = driver.handle(full, user: man)
        XCTAssertEqual(driver.handle(empty, user: man), .ignored)
        XCTAssertEqual(driver.handle(full, user: man), .measuring(liveKg: 88.1))
    }

    // MARK: Values that cannot be true

    func testAnImpossibleValueIsLeftEmptyAndNotMovedToALimit() {
        // xxC0 board, 0.01 kg, final, 200 ohm: a tall, light man, for whom the maker's fat comes out below zero.
        let kg = 60.0
        let raw = Int(kg * 100)
        let record = [UInt8(raw >> 8), UInt8(raw & 0xFF), 0x07, 0xD0, 0, 0, 0x05, 0, 0, 0, 0, 0, 0]
        var driver = OkOkDriver()
        guard case .finished(let m) = driver.handle(ScaleAdvertisement(manufacturerData: [0x00C0: record]),
                                                    user: ScaleUser(age: 20, male: true, heightCm: 205)) else { return XCTFail() }
        XCTAssertEqual(m.weightKg, kg)
        XCTAssertEqual(m.resistanceOhm, 200)
        XCTAssertNil(m.bodyFatPercent)
        XCTAssertNil(m.fatFreeMassKg)
        XCTAssertNil(m.boneKg)
        XCTAssertNil(m.visceralFat)
    }

    func testDropImpossibleKeepsTheWeightAndWhatIsPossible() {
        var m = ScaleMeasurement(weightKg: 80)
        m.bodyFatPercent = 2.9; m.waterPercent = 101; m.musclePercent = -1; m.boneKg = 6.1; m.visceralFat = 0
        m.fatFreeMassKg = 80; m.basalMetabolismKcal = .nan
        BodyLimits.removeImpossible(from: &m)
        XCTAssertEqual(m, ScaleMeasurement(weightKg: 80))
        m.bodyFatPercent = 3; m.waterPercent = 55; m.musclePercent = 40; m.boneKg = 6; m.visceralFat = 1; m.fatFreeMassKg = 77.6
        let possible = m
        BodyLimits.removeImpossible(from: &m)
        XCTAssertEqual(m, possible)
    }

    // MARK: Unknown age

    func testAnUnknownAgeGivesTheWeightOnly() throws {
        let ageless = ScaleUser(age: 0, male: true, heightCm: 174)
        var fit = EtekcityFit8SDriver(), yunmai = YunmaiXDriver(), okok = OkOkDriver(), eufy = EufyC20Driver()
        let results = [
            fit.handle(ad(0x06D0, "06d0a1b2c3d4e5f60708565801d8010111223344"), user: ageless),
            yunmai.handle(ad(0x942B, "c70e942b0b74172c0318c90224d8"), user: ageless),
            okok.handle(ad(0x37C0, "18c9156b4e19055a31c70e942b"), user: ageless),
        ]
        for result in results {
            guard case .finished(let m) = result else { XCTFail(); continue }
            XCTAssertEqual(m, ScaleMeasurement(weightKg: m.weightKg))
        }
        guard case .finished(let m) = eufy.handle(ad(0xBC64, "cf51aa1093420712335bc102c9180149006b15"), user: ageless)
        else { return XCTFail() }
        var wanted = ScaleMeasurement(weightKg: 63.45)
        wanted.heartRate = 73
        XCTAssertEqual(m, wanted)
    }

    // MARK: Dates ahead

    func testAWeighInDatedMoreThanADayAhead() {
        let key = "9c41e7d2035b8fa6172ec4906bd83f55", mac = "5A:31:C7:0E:94:2B"
        let frame = ScaleAdvertisement(serviceData: ["FE95": ScaleBytes.hex("4859044c06ff8686b8fcc13c11b060134302000054cd60ba")])
        let fresh = noon
        var now = XiaomiS800Driver(bindKeyHex: key, address: mac, lastStamp: nil, now: { fresh })
        XCTAssertEqual(now.handle(frame, user: man), .finished(ScaleMeasurement(weightKg: 64.1)))
        var early = XiaomiS800Driver(bindKeyHex: key, address: mac, lastStamp: nil, now: { fresh.addingTimeInterval(-3 * 86_400) })
        XCTAssertEqual(early.handle(frame, user: man), .ignored)

        let bytes = ScaleBytes.hex("0d141202006b7adfaf00002e6118c902240000dd")
        // A live weigh-in only loses such a date.
        for (days, isDated) in [(0.0, true), (-0.9, true), (-1.1, false)] {
            var mini = YunmaiMiniDriver()
            let context = ScaleGattContext(user: man, now: noon.addingTimeInterval(days * 86_400), saved: ["yunmai/uid": "11873"])
            _ = mini.connected(context)
            let readings = mini.received(characteristic: "FFE4", bytes: bytes, context).measurements
            XCTAssertEqual(readings.map { $0.timestamp != nil }, [isDated])
        }
    }

    // MARK: S800 address

    func testAnIdleFrameOnlySuggestsAnAddress() {
        let key = "9c41e7d2035b8fa6172ec4906bd83f55"
        func frame(_ hex: String) -> ScaleAdvertisement { ScaleAdvertisement(serviceData: ["fe95": ScaleBytes.hex(hex)]) }
        let idle = frame("1059e251402b940ec7315a"), neighbour = frame("1059e2514009a963f01d88")
        let weighIn = frame("4859e25131f20e1c6a009efcbe49689ac107000075d984ab")
        var driver = XiaomiS800Driver(bindKeyHex: key)
        XCTAssertEqual(driver.handle(weighIn, user: man), .ignored)
        XCTAssertEqual(driver.handle(neighbour, user: man), .ignored)
        XCTAssertEqual(driver.handle(weighIn, user: man), .ignored)
        XCTAssertEqual(driver.handle(idle, user: man), .ignored)
        XCTAssertEqual(driver.handle(weighIn, user: man), .finished(ScaleMeasurement(weightKg: 88.15)))

        var known = XiaomiS800Driver(bindKeyHex: key, address: "5a31c70e942b", lastStamp: nil)
        XCTAssertEqual(known.handle(neighbour, user: man), .ignored)
        XCTAssertEqual(known.handle(weighIn, user: man), .finished(ScaleMeasurement(weightKg: 88.15)),
                       "a neighbour's idle frame does not replace the owner's address")
    }

    // MARK: S400 session

    func testAnotherPersonsBandNeverJoinsWithinTheTenSecondsEither() {
        var session = XiaomiS400Session()
        XCTAssertNil(session.ingest(XiaomiS400Packet(weightKg: 71.3, heartRate: 84, lowOhm: 486.7), at: 100))
        XCTAssertNil(session.ingest(XiaomiS400Packet(weightKg: 58.2), at: 105))
        XCTAssertEqual(session.flush(), .init(weightKg: 58.2, lowOhm: nil, highOhm: nil, heartRate: nil))
    }

    func testARepeatedSecondFrameDoesNotJoinTheNextPerson() {
        var session = XiaomiS400Session()
        XCTAssertNil(session.ingest(XiaomiS400Packet(weightKg: 71.3, heartRate: 84, lowOhm: 486.7), at: 100))
        XCTAssertNotNil(session.ingest(XiaomiS400Packet(highOhm: 441.9), at: 101))
        XCTAssertNil(session.ingest(XiaomiS400Packet(highOhm: 441.9), at: 102))
        XCTAssertNil(session.ingest(XiaomiS400Packet(weightKg: 58.2, heartRate: 77, lowOhm: 533.1), at: 106))
        XCTAssertEqual(session.ingest(XiaomiS400Packet(highOhm: 480.2), at: 107),
                       .init(weightKg: 58.2, lowOhm: 533.1, highOhm: 480.2, heartRate: 77))
    }

    func testASessionEndsAfterTheClockWasSetBack() {
        var session = XiaomiS400Session()
        let packet = XiaomiS400Packet(weightKg: 71.3)
        XCTAssertNil(session.ingest(packet, at: 5000))
        XCTAssertNil(session.ingest(packet, at: 100))
        XCTAssertNotNil(session.ingest(packet, at: 110))
    }

    func testTheTextsAcceptOnlyPlainHexDigits() {
        XCTAssertNil(XiaomiS400Frame.bindKey(hex: String(repeating: "\u{FF11}", count: 32)), "full-width digits")
        XCTAssertNil(XiaomiBeaconSeal.address(text: "5A:31:C7:0E:94:+B"))
        XCTAssertNil(XiaomiBeaconSeal.address(text: "5A:31:C7:0E:94:2B:00"))
    }

    // MARK: Etekcity ESF-551

    private let socks = ScaleBytes.hex("a5021c1000570161a100daf700000000000000000100")
    private let settled = ScaleBytes.hex("a5021c1000310161a100daf700240200000000000100")

    func testAWearerInSocksGetsTheWeightOnTheWakeUpAndOnlyOnce() {
        var driver = EtekcityESF551Driver()
        let context = ScaleGattContext(user: man, now: noon)
        XCTAssertEqual(driver.connected(context).commands, [.subscribe(service: "FFF0", characteristic: "FFF1")])
        XCTAssertEqual(driver.received(characteristic: "FFF1", bytes: socks, context).wakeAfter, 4)
        XCTAssertNil(driver.received(characteristic: "FFF1", bytes: socks, context).wakeAfter)
        XCTAssertEqual(driver.timerFired(context), ScaleGattOutput(measurements: [ScaleMeasurement(weightKg: 63.45)], finished: true))
        XCTAssertEqual(driver.disconnected(context), ScaleGattOutput())
    }

    func testAResistanceBeforeTheWakeUpFinishesAsUsual() {
        var driver = EtekcityESF551Driver()
        let context = ScaleGattContext(user: man, now: noon)
        _ = driver.received(characteristic: "FFF1", bytes: socks, context)
        let out = driver.received(characteristic: "0000fff1-0000-1000-8000-00805f9b34fb", bytes: settled, context)
        XCTAssertTrue(out.finished)
        XCTAssertEqual(out.measurements.first?.resistanceOhm, 548)
        XCTAssertEqual(driver.timerFired(context), ScaleGattOutput())
        XCTAssertEqual(driver.disconnected(context), ScaleGattOutput())
    }

    func testAHeldWeightDoesNotSurviveAReconnection() {
        var driver = EtekcityESF551Driver()
        let context = ScaleGattContext(user: man, now: noon)
        _ = driver.received(characteristic: "FFF1", bytes: socks, context)
        _ = driver.connected(context)
        XCTAssertEqual(driver.timerFired(context), ScaleGattOutput())
    }

    // MARK: Yunmai

    func testARandomUserIdIsSavedAndKept() throws {
        var first = YunmaiMiniDriver()
        let saved = first.connected(ScaleGattContext(user: man, now: noon)).save
        let id = try XCTUnwrap(Int(try XCTUnwrap(saved["yunmai/uid"])))
        XCTAssertTrue((1...65_535).contains(id))
        var second = YunmaiMiniDriver()
        XCTAssertEqual(second.connected(ScaleGattContext(user: man, now: noon, saved: saved)).save, [:])
        for bad in ["", "0", "+5", "65536", "x"] {
            var driver = YunmaiSEDriver(newUserId: { 7 })
            XCTAssertEqual(driver.connected(ScaleGattContext(user: man, now: noon, saved: ["yunmai/uid": bad])).save, ["yunmai/uid": "7"], bad)
        }
    }

    func testNothingIsGivenBeforeTheConversationStarts() {
        var driver = YunmaiMiniDriver()
        let bytes = ScaleBytes.hex("0d141202006b7adfaf00002e6118c902240000dd")
        XCTAssertEqual(driver.received(characteristic: "FFE4", bytes: bytes, ScaleGattContext(user: man, now: noon)), ScaleGattOutput())
    }

    func testAWeightOneStepAwayIsARepeatAndTwoStepsIsNot() {
        func weigh(_ hundredths: Int) -> Int {
            var driver = YunmaiSEDriver()
            let context = ScaleGattContext(user: man, now: noon, saved: ["yunmai/uid": "11873"])
            _ = driver.connected(context)
            var bytes = ScaleBytes.hex("0d141202006b7adfaf00002e6118c902240000dd")
            _ = driver.received(characteristic: "FFE4", bytes: bytes, context)
            bytes[13] = UInt8(hundredths >> 8); bytes[14] = UInt8(hundredths & 0xFF)
            return driver.received(characteristic: "FFE4", bytes: bytes, context).measurements.count
        }
        XCTAssertEqual(weigh(6345), 0)
        XCTAssertEqual(weigh(6346), 0)
        XCTAssertEqual(weigh(6347), 1)
    }

    func testOnlyTheConnectedYunmaiModelsWriteAndTheOwnerIsAskedFirst() throws {
        for id in ["yunmai-mini", "yunmai-se"] {
            let entry = try XCTUnwrap(ScaleCatalog.entry(id: id))
            XCTAssertEqual(entry.writes, .userProfile)
            XCTAssertFalse(entry.isReady(saved: [:]))
        }
        XCTAssertEqual(ScaleCatalog.entry(id: "etekcity-esf551")?.writes, .nothing)
    }

    // MARK: Names

    func testIdsAndNamesStay() {
        let names: [(any ScaleBroadcastDriver, String, String)] = [
            (XiaomiS800Driver(), "xiaomi-s800", "Xiaomi S800 / S200"), (EtekcityFit8SDriver(), "etekcity-fit8s", "Etekcity Fit 8S"),
            (EufyC20Driver(), "eufy-c20", "Eufy C20 (T9130)"), (YunmaiXDriver(), "yunmai-x", "Yunmai X"),
            (QNBroadcastDriver(), "qn-broadcast", "QN Scale (Broadcast)"), (OkOkDriver(), "okok", "OKOK scale"),
            (AiLinkBroadcastDriver(), "ailink", "AiLink Body Fat Scale"), (AAAxDriver(), "aaax", "AAA-series scale"),
            (ScaleUpDriver(), "scaleup", "Scale Up"),
        ]
        for (driver, id, name) in names { XCTAssertEqual([driver.id, driver.displayName], [id, name]) }
        let connected: [(any ScaleGattDriver, String, String)] = [
            (EtekcityESF551Driver(), "etekcity-esf551", "Etekcity ESF-551"),
            (YunmaiMiniDriver(), "yunmai-mini", "Yunmai Mini"), (YunmaiSEDriver(), "yunmai-se", "Yunmai SE"),
        ]
        for (driver, id, name) in connected { XCTAssertEqual([driver.id, driver.displayName], [id, name]) }
    }
}
