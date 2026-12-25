import XCTest
@testable import ScaleProtocol

final class MiRenphoDriverTests: XCTestCase {
    private let man = ScaleUser(age: 41, male: true, heightCm: 186)
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private static let ids = ["mi-scale", "renpho-es-wbe28", "renpho-es26bb", "1byone-classic", "eufy-c1-p1-a1", "1byone-new", "soehnle", "weightgurus-a3"]
    private static let miHistory = "00002A2F-0000-3512-2118-0009AF100700", soehnleRecords = "352E3001-28E9-40B8-A361-6DB4CCA4147C"
    /// Where each scale sends from, and what else this group listens to.
    private static let senders = [miHistory, "2A9D", "2A9C", "2A10", "FFF4", "FFB2", "2A9F", soehnleRecords, "8A82", "8A24", "8A22", "2A19", "0000"]

    private func context(_ user: ScaleUser? = nil, _ found: Set<String> = [], saved: [String: String] = [:], after seconds: Double = 0) -> ScaleGattContext {
        ScaleGattContext(user: user ?? man, now: now.addingTimeInterval(seconds), characteristics: found, saved: saved)
    }

    private func bytes(_ command: ScaleGattCommand) -> [UInt8]? {
        if case .write(_, _, let bytes, _) = command { bytes } else { nil }
    }

    private func composition(_ m: ScaleMeasurement) -> [Double?] {
        [m.resistanceOhm, m.bodyFatPercent, m.waterPercent, m.musclePercent, m.boneKg, m.basalMetabolismKcal, m.fatFreeMassKg, m.visceralFat]
    }

    // MARK: Catalogue

    func testNamesAndCatalogue() throws {
        let names = ["Xiaomi Mi Scale", "RENPHO ES-WBE28", "RENPHO ES-26BB-B / Elis Solar", "1byone (classic)", "Eufy C1 / P1 / A1",
                     "1byone (new)", "Soehnle Scale", "Weight Gurus Smart Scale 0376"]
        for (id, name) in zip(Self.ids, names) {
            let entry = try XCTUnwrap(ScaleCatalog.entry(id: id))
            guard case .gatt(let driver) = entry.make() else { return XCTFail(id) }
            XCTAssertEqual(driver.id, id)
            XCTAssertEqual(driver.displayName, name)
        }
    }

    // MARK: Decisions

    /// Age or height unknown: weight only, from every scale that reports more.
    func testUnknownAgeOrHeightGivesWeightOnly() throws {
        for user in [ScaleUser(age: 0, male: true, heightCm: 186), ScaleUser(age: 41, male: true, heightCm: 0),
                     ScaleUser(age: 41, male: false, heightCm: .nan), ScaleUser(age: -3, male: false, heightCm: .infinity)] {
            var readings: [ScaleMeasurement] = [], saves: [String: String] = [:]
            func run(_ id: String, saved: [String: String] = [:], _ frames: [(String, String)]) throws {
                var driver = try MiRenphoVectorTests.driver(id, zone: .gmt)
                let context = context(user, [Self.miHistory, "2A9C"], saved: saved)
                _ = driver.connected(context)
                for (characteristic, hex) in frames {
                    let out = driver.received(characteristic: characteristic, bytes: ScaleBytes.hex(hex), context)
                    readings += out.measurements
                    saves.merge(out.save) { $1 }
                }
            }
            try run("mi-scale", [(Self.miHistory, "0226ea07050e062b01bf01fc49")])
            try run("renpho-es26bb", [("2A10", "55aa140007010000250201bf02")])
            try run("1byone-classic", [("FFF4", "cf7611fe24214365000075")])
            try run("eufy-c1-p1-a1", [("FFF4", "cfd214b81f2143650002ab")])
            try run("1byone-new", [("FFB2", "ab2a800172140000000000000000000000000000"), ("FFB2", "ab2a010001bf0000000000000000000000000000")])
            try run("soehnle", saved: ["scaleIndex": "2"], [(Self.soehnleRecords, "090207ea081607060503b301fc01bf")])
            try run("weightgurus-a3", saved: ["weightgurus/slot": "3"], [("8A24", "15b81f00fec0d4be1fd21400ff10"), ("8A22", "7fc0d4be1f0372060cf117f20d009cf127f0")])
            XCTAssertEqual(readings.count, 7)
            for reading in readings {
                XCTAssertGreaterThan(reading.weightKg, 80)
                XCTAssertTrue(composition(reading).allSatisfy { $0 == nil }, "\(reading)")
            }
            XCTAssertEqual(Set(saves.keys), ["mi-scale.lastImported"])
        }
    }

    /// Any body, any resistance: what comes out is possible for a living person, or empty.
    func testNoImpossibleValueForAnyBody() {
        for male in [true, false] {
            for age in [1, 7, 18, 49, 50, 90, 130] {
                for height in [1.0, 26, 60, 120, 160, 161, 200, 260, 1e6] {
                    for weight in [0.01, 3, 20, 49.9, 50, 60, 61, 100, 262, 655.35, 4e7] {
                        for ohm in [0.1, 1, 40, 88, 200, 500, 1200, 3000, 65535] {
                            let person = MiRenphoFormulas.Person(weightKg: weight, ohm: ohm, user: ScaleUser(age: age, male: male, heightCm: height))!
                            for r in [MiRenphoFormulas.xiaomi(person), .init(), MiRenphoFormulas.renphoES26BB(person), MiRenphoFormulas.oneByoneClassic(person),
                                      MiRenphoFormulas.oneByoneNew(person), MiRenphoFormulas.soehnle(person, ohm5kHz: ohm * 1.1)] {
                                let label = "\(person) \(r)"
                                if let fat = r.fat { XCTAssertTrue((3...75).contains(fat), label) } else { XCTAssertEqual(r, .init(), label) }
                                for share in [r.water, r.muscle] { XCTAssertTrue(share.map { (0...100).contains($0) } ?? true, label) }
                                if let bone = r.bone { XCTAssertTrue(bone > 0 && bone <= 6, label) }
                                if let lean = r.fatFreeMass { XCTAssertTrue(lean > 0 && lean < weight, label) }
                                if let level = r.visceral { XCTAssertTrue((1...50).contains(level), label) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// A limit of the maker's formula must not turn an impossible muscle share into a real-looking one.
    func testImpossibleMuscleIsNotLimitedToSixty() throws {
        let person = try XCTUnwrap(MiRenphoFormulas.Person(weightKg: 63.8, ohm: 88, user: ScaleUser(age: 33, male: false, heightCm: 164.5)))
        XCTAssertNotNil(MiRenphoFormulas.xiaomi(person).fat)
        XCTAssertNil(MiRenphoFormulas.xiaomi(person).muscle)
    }

    func testRecordsUpToOneDayAheadAreTaken() {
        func readings(_ hex: String) -> Int {
            var driver = MiScaleDriver(zone: .gmt)
            _ = driver.connected(context(nil, [Self.miHistory]))
            return driver.received(characteristic: Self.miHistory, bytes: ScaleBytes.hex(hex), context()).measurements.count
        }
        // The clock stands at 18 November 2026, 11:06:40 UTC.
        XCTAssertEqual(readings("22703fea070b130b0600"), 1)
        XCTAssertEqual(readings("22703fea070b130b0700"), 0)
    }

    /// Mi records name no person: only the same weight completes the weigh-in of that minute.
    func testAnotherWeightInTheSameMinuteDoesNotCompleteAWeighIn() {
        var driver = MiScaleDriver(zone: .gmt)
        let context = context(nil, [Self.miHistory, "2A9C"])
        _ = driver.connected(context)
        func readings(_ hex: String) -> Int { driver.received(characteristic: Self.miHistory, bytes: ScaleBytes.hex(hex), context).measurements.count }
        XCTAssertEqual(readings("0224ea07050e062a1e0000703f"), 1)
        XCTAssertEqual(readings("0226ea07050e062a201502d831"), 0)
        XCTAssertEqual(readings("0226ea07050e062a211502703f"), 1)
        XCTAssertEqual(readings("0226ea07050e062a221502703f"), 0)
    }

    // MARK: Weight Gurus

    private func pair(saved: [String: String] = [:], names: [Int: String]) -> ScaleGattOutput {
        var driver = WeightGurusA3Driver()
        _ = driver.connected(context(saved: saved))
        _ = driver.received(characteristic: "8A82", bytes: [0xA0, 1, 2, 3, 4], context(saved: saved))
        var out = ScaleGattOutput()
        for slot in 1...8 {
            let name = Array((names[slot] ?? "").utf8)
            out = driver.received(characteristic: "8A82", bytes: [0x83, UInt8(slot)] + name + Array(repeating: 0x20, count: 18 - name.count), context(saved: saved))
        }
        return out
    }

    func testNewPairingWritesAuraIntoAFreeSlot() {
        let out = pair(names: [1: "Maria", 2: "Noop", 3: "Aura"])
        XCTAssertEqual(out.commands.first.flatMap(bytes), [0x03, 4] + Array("Aura".utf8) + Array(repeating: 0x20, count: 14))
        XCTAssertEqual(out.save, ["weightgurus/slot": "4"])
    }

    func testEarlierNoopSlotIsKeptByItsSavedNumber() {
        let out = pair(saved: ["weightgurus/slot": "2"], names: [2: "Noop"])
        XCTAssertEqual(out.commands.first.flatMap(bytes)?.prefix(6), [0x03, 2] + Array("Aura".utf8))
        XCTAssertEqual(out.save, ["weightgurus/slot": "2"])
    }

    /// The saved number is the only thing that says a slot is ours.
    func testFullScaleWithOurNameButNoSavedNumberIsLeftAlone() {
        let out = pair(names: Dictionary(uniqueKeysWithValues: (1...8).map { ($0, $0 == 5 ? "Aura" : "Maria") }))
        XCTAssertEqual(out, ScaleGattOutput(commands: [.disconnect], finished: true))
    }

    func testSlotsAreNotWrittenOutsidePairing() {
        var driver = WeightGurusA3Driver()
        let saved = ["weightgurus/password": "01020304", "weightgurus/slot": "3"]
        _ = driver.connected(context(saved: saved))
        for slot in 1...8 {
            XCTAssertEqual(driver.received(characteristic: "8A82", bytes: [0x83, UInt8(slot)] + Array(repeating: 0, count: 18), context(saved: saved)), ScaleGattOutput())
        }
    }

    func testWeighInOfAnotherSlotIsNotTheWearers() {
        let saved = ["weightgurus/password": "01020304", "weightgurus/slot": "2"]
        var driver = WeightGurusA3Driver(zone: .gmt)
        _ = driver.connected(context(saved: saved))
        // The weight message names slot 3.
        XCTAssertEqual(driver.received(characteristic: "8A24", bytes: ScaleBytes.hex("1f022500fec0d4be1f0c0000ff761100ff0300"), context()), ScaleGattOutput())
        // Only the composition names slot 3.
        XCTAssertEqual(driver.received(characteristic: "8A24", bytes: ScaleBytes.hex("15b81f00fec0d4be1fd21400ff10"), context()).wakeAfter, 5)
        XCTAssertEqual(driver.received(characteristic: "8A22", bytes: ScaleBytes.hex("7fc0d4be1f0372060cf117f20d009cf127f0"), context()), ScaleGattOutput())
        XCTAssertEqual(driver.timerFired(context(after: 5)), ScaleGattOutput())
    }

    func testReservedShortNumbersAreEmpty() {
        for reserved in [0x7FF, 0x800, 0x7FE, 0x802, 0x801] {
            var driver = WeightGurusA3Driver(zone: .gmt)
            _ = driver.connected(context())
            _ = driver.received(characteristic: "8A24", bytes: ScaleBytes.hex("11022500fec0d4be1f10"), context())
            let out = driver.received(characteristic: "8A22", bytes: ScaleBytes.hex("14c0d4be1f") + ScaleNumber.littleEndian16(reserved) + [13, 0], context())
            XCTAssertEqual(out.measurements.count, 1)
            XCTAssertNil(out.measurements.first?.bodyFatPercent)
            XCTAssertEqual(out.measurements.first?.visceralFat, 13)
        }
    }

    func testWeightTimerDoesNotStopThePairingLimit() {
        var driver = WeightGurusA3Driver(zone: .gmt)
        _ = driver.connected(context())
        _ = driver.received(characteristic: "8A82", bytes: [0xA0, 1, 2, 3, 4], context())
        _ = driver.received(characteristic: "8A24", bytes: ScaleBytes.hex("11022500fec0d4be1f10"), context(after: 2))
        let first = driver.timerFired(context(after: 7))
        XCTAssertEqual(first.measurements.count, 1)
        XCTAssertEqual(try XCTUnwrap(first.wakeAfter), 8, accuracy: 0.001)
        XCTAssertTrue(driver.timerFired(context(after: 15)).finished)
        XCTAssertEqual(driver.timerFired(context(after: 30)), ScaleGattOutput())
    }

    // MARK: Soehnle

    /// After "no longer known", that place's records are no longer the wearer's, and only one new place is taken.
    func testSoehnlePlaceLostAndTakenOnce() {
        let saved = ["allowRegister": "true", "scaleIndex": "2"]
        var driver = SoehnleDriver(zone: .gmt)
        let record = ScaleBytes.hex("090207ea081607060503b301fc01bf")
        _ = driver.connected(context(saved: saved))
        XCTAssertEqual(driver.received(characteristic: "2A9F", bytes: [0x20, 0x02, 0x05], context(saved: saved)).commands.compactMap(bytes), [[1, 0, 0]])
        XCTAssertEqual(driver.received(characteristic: "2A9F", bytes: [0x20, 0x02, 0x05], context(saved: saved)), ScaleGattOutput())
        XCTAssertEqual(driver.received(characteristic: Self.soehnleRecords, bytes: record, context(saved: saved)), ScaleGattOutput())
        XCTAssertEqual(driver.received(characteristic: "2A9F", bytes: [0x20, 0x01, 0x01, 0x03], context(saved: saved)).save["scaleIndex"], "3")
        XCTAssertEqual(driver.received(characteristic: "2A9F", bytes: [0x20, 0x01, 0x01, 0x04], context(saved: saved)), ScaleGattOutput())
        XCTAssertEqual(driver.received(characteristic: Self.soehnleRecords, bytes: record, context(saved: saved)), ScaleGattOutput())
    }

    // MARK: 1byone

    func testRefusedDatedFrameDoesNotUseUpTheLiveReading() {
        var driver = OneByoneDriver(zone: .gmt)
        _ = driver.connected(context())
        XCTAssertEqual(driver.received(characteristic: "FFF4", bytes: ScaleBytes.hex("cfd214c21f2143650000d307ea0b1f070e09"), context()), ScaleGattOutput(), "31 November")
        XCTAssertEqual(driver.received(characteristic: "FFF4", bytes: ScaleBytes.hex("cf7611fe24214365000075"), context()).measurements.count, 1)
    }

    /// Saved text that holds no usable number counts as not saved and never traps.
    func testUnusableSavedNumbers() {
        func request(_ kg: String, _ lean: String?) -> [UInt8] {
            var saved = ["1byone-new.lastKg": kg]
            saved["1byone-new.lastLbm"] = lean
            var driver = OneByoneNewDriver()
            return driver.connected(context(saved: saved)).commands.compactMap(bytes)[0]
        }
        for kg in ["nan", "inf", "-inf", "1e300", "-80", "0", "", "eighty"] {
            XCTAssertEqual(Array(request(kg, "60")[10...14]), [0, 0, 0xA9, 0, 0], kg)
        }
        for lean in [nil, "nan", "inf", "1e300", "-1e300", "", "x"] {
            XCTAssertEqual(Array(request("94.74", lean)[10...14]), [0x24, 0xFE, 0xA9, 0, 0], lean ?? "nil")
        }
    }

    // MARK: Local time

    func testLocalTimeRoundTripsAndRefusesWhatNoCalendarHas() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        for seconds in stride(from: -70_000_000_000, to: 30_000_000_000, by: 86_400 * 97 + 12_345) {
            let time = WallClock(Date(timeIntervalSince1970: Double(seconds)), in: .gmt)
            XCTAssertEqual(time.unixSeconds(in: .gmt), seconds)
        }
        func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0, _ zone: TimeZone = .gmt) -> Int? {
            WallClock(year: y, month: mo, day: d, hour: h, minute: mi, second: s).unixSeconds(in: zone)
        }
        XCTAssertEqual(at(1970, 1, 1), 0)
        XCTAssertEqual(at(2024, 2, 29), 1_709_164_800)
        for bad in [at(2026, 2, 29), at(2100, 2, 29), at(2026, 13, 1), at(2026, 0, 1), at(2026, 1, 0), at(2026, 4, 31), at(2026, 1, 1, 24), at(2026, 1, 1, 0, 60),
                    at(2026, 1, 1, 0, 0, 60), at(2026, 3, 8, 2, 30, 0, newYork)] { XCTAssertNil(bad) }
        XCTAssertNotNil(at(0, 1, 1))
        XCTAssertNotNil(at(65_535, 12, 31))
    }

    // MARK: Hostile input

    private static let everySaved = ["allowRegister": "true", "scaleIndex": "2", "weightgurus/password": "5c07e19a", "weightgurus/slot": "3", "mi-scale.historyId": "48879"]

    private func check(_ out: ScaleGattOutput, sent size: Int, _ label: String) {
        XCTAssertLessThanOrEqual(out.commands.count, 16, label)
        XCTAssertLessThanOrEqual(out.measurements.count, size / 10 + 2, label)
        for reading in out.measurements {
            XCTAssertTrue(reading.weightKg > 0 && reading.weightKg.isFinite, label)
            XCTAssertLessThanOrEqual(reading.timestamp ?? now, now.addingTimeInterval(86_401 + 60), label)
            XCTAssertTrue(reading.bodyFatPercent.map { (3...75).contains($0) } ?? true, label)
            XCTAssertTrue(composition(reading).allSatisfy { $0?.isFinite ?? true }, label)
        }
        for command in out.commands {
            guard case .write(_, let characteristic, let bytes, let withResponse) = command else { continue }
            XCTAssertTrue(withResponse, label)
            // The erase and reset commands, and the upload of a whole user table.
            XCTAssertFalse(characteristic == "FFF1" && bytes == [0xF2, 0x01], label)
            XCTAssertFalse(characteristic.hasPrefix("352E3002") && bytes.first != 0x09, label)
            XCTAssertFalse(characteristic == "FFB1" && bytes.contains(0xD4) && bytes[18] != 0xD7, label)
        }
    }

    /// Every message of the test data, cut at every length, on a scale in the middle of its session.
    func testEveryMessageCutAtEveryLength() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "2-mi-renpho.vectors", withExtension: "json", subdirectory: "Vectors"))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var cuts = 0
        for session in try XCTUnwrap(all["sessions"] as? [[String: Any]]) {
            let id = try XCTUnwrap(session["driver"] as? String)
            var driver = try MiRenphoVectorTests.driver(id, zone: .gmt)
            let context = context(nil, Set(Self.senders + ["2A2B"]), saved: Self.everySaved)
            _ = driver.connected(context)
            for step in try XCTUnwrap(session["steps"] as? [[String: Any]]) {
                guard let characteristic = step["characteristic"] as? String, let hex = step["hex"] as? String else { continue }
                let whole = ScaleBytes.hex(hex)
                for length in 0...whole.count {
                    var copy = driver
                    check(copy.received(characteristic: characteristic, bytes: Array(whole.prefix(length)), context), sent: length, "\(id) \(hex) \(length)")
                    _ = copy.timerFired(context)
                    _ = copy.disconnected(context)
                    cuts += 1
                }
                _ = driver.received(characteristic: characteristic, bytes: whole, context)
            }
        }
        XCTAssertGreaterThan(cuts, 2000)
    }

    func testRandomBytes() throws {
        struct Dice: RandomNumberGenerator {
            var state: UInt64
            mutating func next() -> UInt64 {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return (state ^ state >> 33) &* 0xFF51_AFD7_ED55_8CCD
            }
        }
        // Real message starts, so that more than the first check is reached.
        let starts: [[UInt8]] = [[], [0x02, 0x26], [0x22], [0x01], [0x2E], [0x55, 0xAA, 0x14, 0, 7], [0x55, 0xAA, 0x15, 0, 12], [0xCF], [0xF1, 0], [0xF2, 0],
                                 [0xAB, 0x2A, 0x80], [0xAB, 0x2A, 0x01], [0xAB, 0x2A, 0x00], [0x20, 1, 1], [0x20, 2], [0x09, 2], [0xA0], [0xA1], [0x83], [0xC0], [0x1F], [0x7F]]
        var dice = Dice(state: 20_261_225)
        let users = [man, ScaleUser(age: .max, male: false, heightCm: 1e300), ScaleUser(age: .min, male: true, heightCm: -.infinity), ScaleUser(age: 30, male: false, heightCm: .nan)]
        for id in Self.ids {
            var driver = try MiRenphoVectorTests.driver(id, zone: .gmt)
            for round in 0..<12_000 {
                let context = context(users[round / 97 % users.count], Set(Self.senders), saved: Self.everySaved, after: Double(round))
                // The first rounds come before any connection.
                if round % 400 == 399 { check(driver.connected(context), sent: 0, id) }
                var bytes = starts.randomElement(using: &dice)!
                bytes += (0..<Int.random(in: 0...24, using: &dice)).map { _ in UInt8.random(in: 0...255, using: &dice) }
                if bytes.first == 0x55, bytes.count > 5 {
                    bytes = Array(bytes.prefix(5 + Int(bytes[4]))) // Give the check sum a chance.
                    bytes.append(bytes.reduce(0, &+))
                }
                // Limits of `check` for the reading's time follow the clock of the round.
                let out = driver.received(characteristic: Self.senders.randomElement(using: &dice)!, bytes: bytes, context)
                XCTAssertTrue(out.measurements.allSatisfy { ($0.timestamp ?? context.now) <= context.now.addingTimeInterval(86_400) }, id)
                check(ScaleGattOutput(commands: out.commands, measurements: out.measurements.map { var m = $0; m.timestamp = nil; return m }), sent: bytes.count, "\(id) \(bytes)")
                if round % 50 == 0 { _ = driver.timerFired(context) }
                if round % 399 == 0 { _ = driver.disconnected(context) }
            }
        }
    }
}
