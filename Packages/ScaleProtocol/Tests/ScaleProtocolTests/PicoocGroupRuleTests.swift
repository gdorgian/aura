import XCTest
@testable import ScaleProtocol

/// Damaged and hostile input, and the decisions that the recorded sessions do not cover.
final class PicoocGroupRuleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_793_534_400)
    private let man = ScaleUser(age: 40, male: true, heightCm: 175)
    private let utc = TimeZone(identifier: "UTC")!

    // MARK: Building messages

    private func ihealthFrame(_ command: UInt8, _ payload: [UInt8]) -> [UInt8] {
        let content: [UInt8] = [0, 2, 0xA9, command] + payload
        return [0xA0, UInt8(truncatingIfNeeded: content.count)] + content + [content.reduce(0, &+)]
    }

    private func bytes(_ value: Int, _ count: Int) -> [UInt8] {
        (0..<count).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }

    /// An HS2S record: weight in 10 g, first impedance, body fat in 0.1 %, seconds since 1970 or nil.
    private func ihealthRecord(_ weight: Int, ohm: Int = 500, fat: Int? = 250, age: UInt8 = 40, height: UInt8 = 175,
                               time: Int?) -> [UInt8] {
        var record = [UInt8](repeating: 0, count: 56)
        record[0] = fat == nil ? 0 : 1
        record.replaceSubrange(1..<3, with: bytes(weight, 2))
        record.replaceSubrange(3..<5, with: bytes(ohm, 2))
        record[17] = age
        record[18] = height
        record.replaceSubrange(19..<23, with: bytes(time ?? 0, 4))
        record[23] = time == nil ? 0 : 1
        record.replaceSubrange(25..<27, with: bytes(fat ?? 0, 2))
        record.replaceSubrange(27..<29, with: bytes(300, 2))
        record[29] = 30
        record.replaceSubrange(30..<32, with: bytes(550, 2))
        record.replaceSubrange(38..<40, with: bytes(80, 2))
        return record
    }

    private func fitTrackFrame(_ kind: UInt8, _ a: UInt8, _ b: UInt8, _ c: UInt8 = 0, _ d: UInt8 = 0) -> [UInt8] {
        let content = [a, b, c, d, kind]
        return [0xAC, 0x02] + content + [content.reduce(0, &+)]
    }

    private func humeFrame(tenthsOfOhm: Int, weight: Int) -> [UInt8] {
        let content = [0xCF] + bytes(tenthsOfOhm, 2).reversed() + bytes(weight, 2).reversed() + [UInt8](repeating: 0, count: 5)
        return content + [content.reduce(0, ^)]
    }

    private func ihealth(saved: [String: String] = ["hs2s_user_id": "731"], at: Date? = nil) -> (IHealthHs2sDriver, ScaleGattContext) {
        let context = ScaleGattContext(user: man, now: at ?? now, characteristics: [IHealthHs2sModel.hs2s.notifications], saved: saved)
        var driver = IHealthHs2sDriver()
        _ = driver.connected(context)
        return (driver, context)
    }

    private func feed(_ driver: inout IHealthHs2sDriver, _ frame: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        driver.received(characteristic: IHealthHs2sModel.hs2s.notifications, bytes: frame, context)
    }

    private func written(_ output: ScaleGattOutput) -> [[UInt8]] {
        output.commands.compactMap { if case .write(_, _, let bytes, _) = $0 { return bytes } else { return nil } }
    }

    // MARK: Hostile input

    private struct Target {
        let name: String
        let driver: any ScaleGattDriver
        let advertisement: ScaleAdvertisement
        let characteristics: Set<String>
        let incoming: [String]
        /// Good messages, to be cut and damaged.
        let samples: [(characteristic: String, bytes: [UInt8])]
        /// Makes the checksum of a random message right, so that it gets past the first check.
        let seal: (inout [UInt8]) -> Void
        let mayWrite: ([UInt8]) -> Bool
        var saved: [String: String] = [:]
        /// How many commands and readings the undamaged samples bring at least. Shows that they get past the start.
        var depth = (commands: 0, readings: 0)
    }

    private func targets() -> [Target] {
        let hs2s = IHealthHs2sModel.hs2s, wyze = IHealthHs2sModel.wyze
        let omronKey = OmronWlcFakeScale.keyChannel, omronIn = OmronWlcDriver.receiveChannels
        func ihealthTarget(_ model: IHealthHs2sModel, _ name: String) -> Target {
            let live = Array(ihealthRecord(7100, time: 1_793_534_000).prefix(model.recordSize))
            let stored = Array(ihealthRecord(7000, time: 1_793_000_000).prefix(model.recordSize))
            let messages = [ihealthFrame(0xFD, []), ihealthFrame(0x10, []),
                            ihealthFrame(0x21, [0]), ihealthFrame(0x23, [0]), ihealthFrame(0x23, [1]), ihealthFrame(0x24, []),
                            ihealthFrame(0x31, [0, 0, 2] + stored + stored + [1]), ihealthFrame(0x40, [0, 1, 2]),
                            ihealthFrame(0x41, [0, 1, 2]), ihealthFrame(0x42, [0] + live),
                            // Last, because a wrong proof ends the session.
                            ihealthFrame(0xFB, [UInt8](repeating: 7, count: 52))]
            return Target(name: name, driver: IHealthHs2sDriver(), advertisement: ScaleAdvertisement(name: "HS2S"),
                          characteristics: [model.notifications], incoming: [model.notifications],
                          samples: messages.map { (model.notifications, $0) },
                          seal: { bytes in
                              guard bytes.count >= 7, bytes.count <= 258 else { return }
                              bytes[0] = 0xA0; bytes[1] = UInt8(bytes.count - 3); bytes[4] = 0xA9
                              let commands: [UInt8] = [0xFB, 0xFD, 0x10, 0x21, 0x23, 0x24, 0x31, 0x40, 0x41, 0x42]
                              bytes[5] = commands[Int(bytes[5]) % commands.count]
                              bytes[bytes.count - 1] = bytes[2..<(bytes.count - 1)].reduce(0, &+)
                          },
                          // Pieces after the first have no header. Command 32 would delete records.
                          mayWrite: { $0.count <= 20 && !($0.first == 0xB0 && $0.count > 5 && $0[4] == 0xA9 && $0[5] == 0x32) },
                          depth: (15, model == .hs2s ? 2 : 1))
        }
        return [
            Target(name: "picooc", driver: PicoocDriver(), advertisement: ScaleAdvertisement(name: "PICOOC-C1"),
                   characteristics: ["FFF1", "FFF2"], incoming: ["FFF1"],
                   samples: ["3a12010203040506070809114a0270112233", "39106aea000004cb16f2854800026400", "52106aea0000064111cb86e400026400",
                             "321404cb011202010a0b00310c0d05290000024c", "3c05004d02", "3002", "5102", "3502", "36020304"]
                       .map { ("FFF1", ScaleBytes.hex($0)) },
                   seal: { bytes in
                       let types: [UInt8] = [0x39, 0x52, 0x32, 0x3C, 0x30, 0x51, 0x3A]
                       if let first = bytes.first { bytes[0] = types[Int(first) % types.count] }
                   },
                   mayWrite: { [0xF1, 0xA1, 0x31].contains($0[0]) && ($0[0] == 0x31 ? $0.count == 6 : Int($0[1]) == $0.count) },
                   depth: (9, 1)),
            Target(name: "hume", driver: HumeDara2Driver(), advertisement: ScaleAdvertisement(name: "Dara 2.0"),
                   characteristics: ["FFF1", "FFF4"], incoming: ["FFF4"],
                   samples: [("FFF4", humeFrame(tenthsOfOhm: 0, weight: 7000)), ("FFF4", humeFrame(tenthsOfOhm: 5100, weight: 7000))],
                   seal: { bytes in
                       bytes = Array((bytes + [UInt8](repeating: 0, count: 11)).prefix(11))
                       bytes[0] = 0xCF
                       bytes[10] = bytes.prefix(10).reduce(0, ^)
                   },
                   mayWrite: { $0.count == 8 && $0[0] == 0xFE }, depth: (2, 1)),
            Target(name: "fittrack", driver: FitTrackDaraDriver(), advertisement: ScaleAdvertisement(name: "FitTrack"),
                   characteristics: ["FFB1", "FFB2"], incoming: ["FFB2"],
                   samples: [fitTrackFrame(0xCE, 2, 0x7A), fitTrackFrame(0xCA, 2, 0x7B), fitTrackFrame(0xCB, 0xFE, 2, 1, 0),
                             ScaleBytes.hex("ac02ff090909cb090909090902be0001012d0002"), ScaleBytes.hex("0100030a11181f262d343b424950575e656c737a")]
                       .map { ("FFB2", $0) },
                   seal: { bytes in
                       guard bytes.count >= 8 else { return }
                       bytes[0] = 0xAC
                       bytes[6] = [0xCE, 0xCA, 0xCB, 0xCB][Int(bytes[6]) % 4]
                       if bytes[6] == 0xCB { bytes[2] = 0xFE; bytes[3] %= 10 }
                       bytes[7] = bytes[2...6].reduce(0, &+)
                   },
                   mayWrite: { $0.count == 8 && $0[0] == 0xAC && $0[6] == 0xCC }, depth: (7, 1)),
            ihealthTarget(hs2s, "ihealth"),
            ihealthTarget(wyze, "wyze"),
            Target(name: "omron", driver: OmronWlcDriver(), advertisement: ScaleAdvertisement(name: "BLEsmart_00010009"),
                   characteristics: [omronKey], incoming: [omronKey, omronKey] + omronIn,
                   samples: [(omronKey, [0x81, 0]), (omronIn[0], ScaleBytes.hex("0880000000000088")),
                             (omronIn[0], ScaleBytes.hex("2881000a802000003b136a6051da410c")), (omronIn[1], ScaleBytes.hex("310af1e9000000000000000000000000")),
                             (omronIn[2], ScaleBytes.hex("62500000000000f6"))],
                   seal: { bytes in
                       guard bytes.count >= 2 else { return }
                       if bytes.count < 8 { bytes[0] = 0x80 | bytes[0] & 3; bytes[1] = 0; return }
                       bytes = Array(bytes.prefix(16))
                       bytes[0] = UInt8(bytes.count)
                       bytes[1] = bytes[1] & 1 == 0 ? 0x80 : 0x81
                       bytes[2] = 0
                       bytes[bytes.count - 1] = bytes.dropLast().reduce(0, ^)
                   },
                   mayWrite: { bytes in
                       if bytes.count == 17 { return bytes[0] <= 2 }
                       return bytes.count == 8 && [[0, 0], [1, 0], [0x0F, 0]].contains(Array(bytes[1...2]))
                   },
                   // The sample answer is about the first record of user 2. Subscriptions, unlock, open and two reads.
                   saved: ["pairingKey": String(repeating: "a1", count: 16), "userSlot": "2"], depth: (9, 0)),
        ]
    }

    private func check(_ output: ScaleGattOutput, _ target: Target, file: StaticString = #filePath, line: UInt = #line) {
        for bytes in written(output) { XCTAssertTrue(target.mayWrite(bytes), "\(target.name) wrote \(bytes)", file: file, line: line) }
        if let wake = output.wakeAfter { XCTAssertTrue((0...10).contains(wake), "\(target.name) \(wake)", file: file, line: line) }
        for reading in output.measurements {
            XCTAssertGreaterThan(reading.weightKg, 0)
            for (value, range) in [(reading.bodyFatPercent, 3.0...75.0), (reading.waterPercent, 0...100), (reading.musclePercent, 0...100),
                                   (reading.boneKg, 0.001...6), (reading.fatFreeMassKg, 0.001...reading.weightKg)] {
                if let value { XCTAssertTrue(range.contains(value), "\(target.name) \(reading)", file: file, line: line) }
            }
            if let visceral = reading.visceralFat { XCTAssertGreaterThan(visceral, 0) }
            if let time = reading.timestamp { XCTAssertLessThanOrEqual(time, now.addingTimeInterval(90_000)) }
        }
    }

    private func context(_ target: Target, user: ScaleUser? = nil, saved: [String: String] = [:]) -> ScaleGattContext {
        ScaleGattContext(user: user ?? man, now: now, characteristics: target.characteristics,
                         saved: target.saved.merging(saved) { $1 })
    }

    /// Without this, a session that ends at its first message would make the tests below prove nothing.
    private func checkSamplesReachDeep(_ target: Target) {
        var driver = target.driver
        let context = context(target)
        driver.prepare(advertisement: target.advertisement)
        var outputs = [driver.connected(context)]
        for sample in target.samples {
            outputs.append(driver.received(characteristic: sample.characteristic, bytes: sample.bytes, context))
        }
        outputs.append(driver.disconnected(context))
        XCTAssertGreaterThanOrEqual(outputs.flatMap(\.commands).count, target.depth.commands, target.name)
        XCTAssertGreaterThanOrEqual(outputs.flatMap(\.measurements).count, target.depth.readings, target.name)
    }

    func testEveryMessageCutAtEveryLength() {
        for target in targets() {
            checkSamplesReachDeep(target)
            for cut in target.samples.indices {
                for length in 0...target.samples[cut].bytes.count {
                    var driver = target.driver
                    let context = context(target)
                    driver.prepare(advertisement: target.advertisement)
                    check(driver.connected(context), target)
                    for (index, sample) in target.samples.enumerated() {
                        let bytes = index == cut ? Array(sample.bytes.prefix(length)) : sample.bytes
                        check(driver.received(characteristic: sample.characteristic, bytes: bytes, context), target)
                    }
                    check(driver.timerFired(context), target)
                    check(driver.disconnected(context), target)
                }
            }
        }
    }

    func testRandomBytes() {
        var random = SplitMix(state: 20_261_225)
        for target in targets() {
            for round in 0..<400 {
                var driver = target.driver
                let saved = round % 2 == 0 ? [:] : ["pairingKey": String(repeating: "a1", count: 16), "userSlot": "\(round % 4)",
                                                    "hs2s_device_key": String(repeating: "0f", count: 16)]
                var context = context(target, saved: saved)
                driver.prepare(advertisement: target.advertisement)
                check(driver.connected(context), target)
                // Three rounds in four start after a good unlock, or most would end there.
                if target.name == "omron", round % 4 != 0 {
                    check(driver.received(characteristic: OmronWlcFakeScale.keyChannel, bytes: [0x81, 0], context), target)
                    if round % 4 != 1 {
                        check(driver.received(characteristic: OmronWlcDriver.receiveChannels[0],
                                              bytes: ScaleBytes.hex("0880000000000088"), context), target)
                    }
                }
                var readings = 0
                for _ in 0..<60 {
                    var bytes = (0..<Int.random(in: 0...70, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
                    if Bool.random(using: &random) { target.seal(&bytes) }
                    let output = driver.received(characteristic: target.incoming.randomElement(using: &random)!, bytes: bytes, context)
                    check(output, target)
                    readings += output.measurements.count
                    if output.finished {
                        let after = driver.received(characteristic: target.incoming[0], bytes: target.samples[0].bytes, context)
                        XCTAssertEqual(after, ScaleGattOutput(), "\(target.name) speaks after the end")
                        break
                    }
                    context.now += Double.random(in: 0...0.5, using: &random)
                    if Int.random(in: 0..<8, using: &random) == 0 { check(driver.timerFired(context), target) }
                }
                if ["picooc", "hume", "fittrack"].contains(target.name) { XCTAssertLessThanOrEqual(readings, 1, target.name) }
                check(driver.disconnected(context), target)
                XCTAssertEqual(driver.timerFired(context), ScaleGattOutput(), "\(target.name) has work left after the link dropped")
            }
        }
    }

    func testImpossibleUsersClocksAndSavedTexts() {
        let users = [ScaleUser(age: .max, male: true, heightCm: .nan), ScaleUser(age: .min, male: false, heightCm: .infinity),
                     ScaleUser(age: 0, male: true, heightCm: -.infinity), ScaleUser(age: 30, male: false, heightCm: 1e300)]
        let clocks = [Date(timeIntervalSince1970: -1e18), Date(timeIntervalSince1970: 1e18), .distantPast, .distantFuture]
        let texts = ["nan", "inf", "-inf", "1e400", "-5", "", " ", "99999999999999999999999", "9223372036854775807", "ü"]
        for target in targets() {
            for user in users {
                for clock in clocks {
                    for text in texts {
                        var driver = target.driver
                        var context = context(target, user: user)
                        // Calendars give no sensible date there, which is not this driver's subject.
                        if target.name != "fittrack" || abs(clock.timeIntervalSince1970) < 1e12 { context.now = clock }
                        for key in ["hs2s_last_weight", "hs2s_last_epoch", "hs2s_user_id", "hs2s_user_name", "hs2s_device_key",
                                    "newestRecordTime", "newestRecordSlot"] { context.saved[key] = text }
                        driver.prepare(advertisement: target.advertisement)
                        _ = driver.connected(context)
                        for sample in target.samples {
                            _ = driver.received(characteristic: sample.characteristic, bytes: sample.bytes, context)
                        }
                        _ = driver.timerFired(context)
                        _ = driver.disconnected(context)
                    }
                }
            }
        }
    }

    /// Whole Omron sessions, so that records are decoded and marks compared under the same conditions.
    func testOmronSessionsWithImpossibleClocksAndSavedTexts() {
        for clock in [Date(timeIntervalSince1970: -1e18), Date(timeIntervalSince1970: 1e18), .distantPast, .distantFuture, now] {
            for text in ["nan", "inf", "-inf", "", "9223372036854775807", "4", "ü"] {
                for slot in ["1", text] {
                    var random = SplitMix(state: 7)
                    var memory: [Int: UInt8] = [:]
                    for address in 0x0100..<0x2000 { memory[address] = UInt8.random(in: 0...255, using: &random) }
                    let run = OmronWlcFakeScale(memory: memory).run(
                        OmronWlcDriver(newKey: nil, timeZone: utc), advertisement: ScaleAdvertisement(name: "HBF-702T"), user: man, now: clock,
                        saved: ["pairingKey": String(repeating: "a1", count: 16), "userSlot": slot,
                                "newestRecordTime": text, "newestRecordSlot": text])
                    XCTAssertTrue(run.total.finished)
                    XCTAssertEqual(run.requests.last, OmronWlcRequest.close)
                }
            }
        }
    }

    // MARK: Shared rules

    func testImpossibleValuesAreEmptiedNotClamped() {
        var reading = ScaleMeasurement(weightKg: 70)
        reading.bodyFatPercent = 2.9; reading.waterPercent = 100.1; reading.musclePercent = -1; reading.boneKg = 6.05
        reading.visceralFat = -1; reading.fatFreeMassKg = 70; reading.basalMetabolismKcal = .nan
        BodyLimits.removeImpossible(from: &reading)
        XCTAssertEqual(reading, ScaleMeasurement(weightKg: 70))

        reading.bodyFatPercent = 75; reading.waterPercent = 100; reading.boneKg = 6; reading.visceralFat = 1; reading.fatFreeMassKg = 69.9
        let possible = reading
        BodyLimits.removeImpossible(from: &reading)
        XCTAssertEqual(reading, possible)
    }

    func testEstimateNeedsABodysResistanceAndAKnownBody() {
        XCTAssertNil(StandardImpedance.reading(weightKg: 80, ohm: 199.9, user: man))
        XCTAssertNil(StandardImpedance.reading(weightKg: 80, ohm: 1500.1, user: man))
        XCTAssertNil(StandardImpedance.reading(weightKg: 80, ohm: 500, user: ScaleUser(age: 0, male: true, heightCm: 175)))
        XCTAssertNil(StandardImpedance.reading(weightKg: 80, ohm: 500, user: ScaleUser(age: 40, male: true, heightCm: 0)))
        XCTAssertNotNil(StandardImpedance.reading(weightKg: 80, ohm: 500, user: man))
    }

    func testUnknownAgeGivesWeightOnly() {
        let user = ScaleUser(age: 0, male: true, heightCm: 175)
        let context = ScaleGattContext(user: user, now: now, characteristics: [])

        var picooc = PicoocDriver()
        _ = picooc.connected(context)
        _ = picooc.received(characteristic: "FFF1", bytes: ScaleBytes.hex("321404cb011202010a0b00310c0d05290000024c"), context)
        XCTAssertEqual(picooc.disconnected(context).measurements, [ScaleMeasurement(weightKg: 61.35)])

        var hume = HumeDara2Driver()
        _ = hume.connected(context)
        let final = hume.received(characteristic: "FFF4", bytes: humeFrame(tenthsOfOhm: 5100, weight: 7000), context)
        XCTAssertEqual(final.measurements, [ScaleMeasurement(weightKg: 70)])

        var fitTrack = FitTrackDaraDriver()
        _ = fitTrack.connected(context)
        _ = fitTrack.received(characteristic: "FFB2", bytes: fitTrackFrame(0xCA, 2, 0x7B), context)
        _ = fitTrack.received(characteristic: "FFB2", bytes: fitTrackFrame(0xCB, 0xFE, 2, 1, 0), context)
        XCTAssertEqual(fitTrack.disconnected(context).measurements, [ScaleMeasurement(weightKg: 63.5)])
    }

    // MARK: Hume

    func testHumeKeepsResistanceWhenOnlyTheEstimateIsImpossible() {
        let tall = ScaleGattContext(user: ScaleUser(age: 25, male: true, heightCm: 215), now: now)
        var driver = HumeDara2Driver()
        _ = driver.connected(tall)
        var expected = ScaleMeasurement(weightKg: 60)
        expected.resistanceOhm = 310
        XCTAssertEqual(driver.received(characteristic: "fff4", bytes: humeFrame(tenthsOfOhm: 3100, weight: 6000), tall).measurements, [expected])
    }

    // MARK: FitTrack

    func testFitTrackSendsTheLocalGregorianDate() {
        var driver = FitTrackDaraDriver(timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        // 2026-12-31 20:05:09 UTC is already the next year in Tokyo.
        let late = ScaleGattContext(user: man, now: Date(timeIntervalSince1970: 1_798_747_509))
        let commands = written(driver.connected(late))
        XCTAssertEqual(Array(commands[3][2...5]), [0xFD, 27, 1, 1])
        XCTAssertEqual(Array(commands[4][2...5]), [0xFC, 5, 5, 9])
    }

    func testFitTrackWaitIsNotProlongedAndEndsWithoutAWeight() {
        var context = ScaleGattContext(user: man, now: now)
        var driver = FitTrackDaraDriver()
        _ = driver.connected(context)
        let packedWithoutWeight = ScaleBytes.hex("ac02ff090909cb090909090900000001012d0002")
        XCTAssertEqual(driver.received(characteristic: "FFB2", bytes: packedWithoutWeight, context).wakeAfter, 10)
        context.now += 6
        XCTAssertEqual(driver.received(characteristic: "FFB2", bytes: packedWithoutWeight, context).wakeAfter, 4)
        context.now += 4
        XCTAssertEqual(driver.timerFired(context), ScaleGattOutput())
        // The first settled weight after the wait still ends the session.
        let output = driver.received(characteristic: "FFB2", bytes: fitTrackFrame(0xCA, 2, 0x7B), context)
        XCTAssertTrue(output.finished)
        XCTAssertEqual(output.measurements.map(\.weightKg), [63.5])
        XCTAssertEqual(output.measurements.first?.bodyFatPercent, 30.1)
    }

    func testFitTrackKeepsTheSettledWeightWhenSomethingElseLiesOnTheScale() {
        var context = ScaleGattContext(user: man, now: now)
        var driver = FitTrackDaraDriver()
        _ = driver.connected(context)
        _ = driver.received(characteristic: "FFB2", bytes: fitTrackFrame(0xCA, 2, 0x7B), context)
        for _ in 0..<5 { _ = driver.received(characteristic: "FFB2", bytes: fitTrackFrame(0xCE, 0, 120), context) }
        context.now += 10
        XCTAssertEqual(driver.timerFired(context).measurements, [ScaleMeasurement(weightKg: 63.5)])
    }

    // MARK: Picooc

    func testPicoocGivesTheUnsettledWeightWhenTheScaleHangsUpAndStartsClean() {
        let context = ScaleGattContext(user: man, now: now)
        var driver = PicoocDriver()
        _ = driver.connected(context)
        _ = driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("39106aea000003c40000842600026401"), context)
        XCTAssertEqual(driver.disconnected(context).measurements, [ScaleMeasurement(weightKg: 48.2)])
        XCTAssertEqual(driver.disconnected(context), ScaleGattOutput())
        _ = driver.connected(context)
        XCTAssertEqual(driver.disconnected(context), ScaleGattOutput(), "the weight of the connection before is still there")
    }

    // MARK: iHealth

    func testIHealthKeepsTheEarlierLettersOnlyForAKnownNumber() {
        func save(_ saved: [String: String]) -> ([String: String], String) {
            var (driver, context) = ihealth(saved: saved)
            let connected = driver.connected(context).save
            let record = Array(written(feed(&driver, ihealthFrame(0x10, []), context)).joined())
            return (connected, String(decoding: record[6..<22], as: UTF8.self))
        }
        let earlier = String(decoding: IHealthHs2sDriver.earlierUserName, as: UTF8.self)
        XCTAssertEqual(save(["hs2s_user_id": "731"]).0, [:])
        XCTAssertEqual(save(["hs2s_user_id": "731"]).1, earlier + "0000731")
        XCTAssertEqual(save(["hs2s_user_id": "731", "hs2s_user_name": "AuraScale"]).1, "AuraScale0000731")
        // Letters that nobody registered are not taken over.
        XCTAssertEqual(save(["hs2s_user_id": "731", "hs2s_user_name": "x"]).1, earlier + "0000731")

        let new = save([:])
        XCTAssertEqual(new.0["hs2s_user_name"], "AuraScale")
        XCTAssertTrue((1...9_999_999).contains(Int(new.0["hs2s_user_id"] ?? "") ?? 0))
        XCTAssertTrue(new.1.hasPrefix("AuraScale"))
        // The next connection finds the same user.
        XCTAssertEqual(save(new.0).0, [:])
    }

    func testIHealthNewUserStaysTheSameOnReconnect() {
        var (driver, context) = ihealth(saved: [:])
        let first = driver.connected(context)
        context.saved.merge(first.save) { $1 }
        XCTAssertEqual(driver.connected(context).save, [:])
    }

    func testIHealthRandomChallengeIsDrawnAnew() {
        let (made, context) = ihealth()
        var driver = made
        let first = written(driver.connected(context)), second = written(driver.connected(context))
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(first.joined().dropFirst(6).prefix(16).allSatisfy { UnicodeScalar($0).properties.isAlphabetic || (48...57).contains($0) })
    }

    func testIHealthResultFromTheFutureIsGivenAsNowAndOnlyOnce() {
        var (driver, context) = ihealth()
        let frame = ihealthFrame(0x42, [0] + ihealthRecord(7000, time: 1_793_534_400 + 90_000))
        let output = feed(&driver, frame, context)
        XCTAssertEqual(output.measurements.map(\.weightKg), [70])
        XCTAssertNil(output.measurements.first?.timestamp)
        XCTAssertEqual(output.save, ["hs2s_last_weight": "70.0"])
        let repeated = feed(&driver, frame, context)
        XCTAssertEqual(repeated.measurements, [])
        XCTAssertEqual(repeated.save, [:])
        XCTAssertEqual(written(repeated).count, 1, "the repeat still needs its answer")
        XCTAssertEqual(repeated.wakeAfter, 1)
    }

    func testIHealthResultWithoutAClockIsGivenOnce() {
        var (driver, context) = ihealth()
        let frame = ihealthFrame(0x42, [0] + ihealthRecord(7000, time: nil))
        XCTAssertEqual(feed(&driver, frame, context).measurements.count, 1)
        XCTAssertEqual(feed(&driver, frame, context).measurements.count, 0)
        let other = ihealthFrame(0x42, [0] + ihealthRecord(7100, time: nil))
        XCTAssertEqual(feed(&driver, other, context).measurements.count, 1)
    }

    func testIHealthMarkFromTheFutureCountsAsNoneAndIsReplaced() {
        var (driver, context) = ihealth(saved: ["hs2s_user_id": "731", "hs2s_last_epoch": "1900000000"])
        let output = feed(&driver, ihealthFrame(0x31, [0, 0, 1] + ihealthRecord(7000, time: 1_793_000_000) + [0]), context)
        XCTAssertEqual(output.measurements.count, 1)
        XCTAssertEqual(output.save["hs2s_last_epoch"], "1793000000")
    }

    func testIHealthStopsAskingWhenTheCountCannotGrow() {
        var (driver, context) = ihealth(saved: ["hs2s_user_id": "731", "hs2s_last_epoch": "1793500000"])
        let more = ihealthFrame(0x31, [0, 0, 4] + (0..<4).flatMap { _ in ihealthRecord(7000, time: 1_793_000_000) } + [1])
        var questions = 0
        while !feed(&driver, more, context).commands.isEmpty {
            questions += 1
            if questions > 20_000 { return XCTFail("asks for ever") }
        }
        XCTAssertGreaterThan(questions, 16_000)
    }

    func testIHealthFindsTheNextFrameAfterALostPiece() {
        var (driver, context) = ihealth()
        let long = ihealthFrame(0x42, [0] + ihealthRecord(7000, time: 1_793_534_000))
        _ = feed(&driver, Array(long.prefix(20)), context)          // the rest is lost
        let output = feed(&driver, long, context)
        XCTAssertEqual(output.measurements.map(\.weightKg), [70])
    }

    func testIHealthImpossibleBodyFatTakesWhatFollowsFromIt() {
        var (driver, context) = ihealth()
        let output = feed(&driver, ihealthFrame(0x42, [0] + ihealthRecord(7000, fat: 800, time: 1_793_534_000)), context)
        let reading = output.measurements.first
        XCTAssertNil(reading?.bodyFatPercent)
        XCTAssertNil(reading?.fatFreeMassKg)
        XCTAssertNil(reading?.basalMetabolismKcal)
        XCTAssertEqual(reading?.boneKg, 3)
        XCTAssertEqual(reading?.resistanceOhm, 500)
    }

    func testIHealthUnknownHeightOrAgeInTheRecordGivesWeightOnly() {
        for (age, height) in [(0, 175), (40, 0)] as [(UInt8, UInt8)] {
            var (driver, context) = ihealth()
            let record = ihealthRecord(7000, age: age, height: height, time: nil)
            XCTAssertEqual(feed(&driver, ihealthFrame(0x42, [0] + record), context).measurements, [ScaleMeasurement(weightKg: 70)])
        }
    }

    func testWyzeGradeOutOfRangeStaysEmpty() {
        XCTAssertNil(IHealthHs2sRecord.visceralGrade(weightKg: 30, fatPercent: 40, heightCm: 180))
        XCTAssertNil(IHealthHs2sRecord.visceralGrade(weightKg: 300, fatPercent: 10, heightCm: 100))
        XCTAssertNil(IHealthHs2sRecord.visceralGrade(weightKg: 70, fatPercent: 20, heightCm: 0))
    }

    func testCipherRefusesDamagedInput() {
        let key = [UInt8](0..<16)
        let good = IHealthHs2sCipher.encrypt(Array(1...16), key: key)
        for length in 0..<good.count { XCTAssertNil(IHealthHs2sCipher.decrypt(Array(good.prefix(length)), key: key)) }
        XCTAssertNil(IHealthHs2sCipher.decrypt(good, key: Array(key.dropLast())))
        XCTAssertEqual(IHealthHs2sCipher.encrypt([], key: key), [])
    }

    // MARK: Omron

    /// A 32-byte record with weight, date and time only.
    private func omronRecord(_ weightKg: Int, day: Int, hour: Int = 8, minute: Int = 0) -> [UInt8] {
        var record = [UInt8](repeating: 0, count: 32)
        record[7] = 26
        record[9] = UInt8(minute)
        record[11] = 11
        record.replaceSubrange(12..<14, with: bytes(day << 11 | hour << 6, 2))
        record.replaceSubrange(26..<28, with: bytes(weightKg * 20 << 4, 2))
        return record
    }

    private func omronRun(_ records: [[UInt8]], slot: Int = 1, saved: [String: String] = [:]) -> ScaleGattOutput {
        var memory: [Int: UInt8] = [:]
        let start = [0x02C0, 0x06A0, 0x0A80, 0x0E60][slot]
        for (index, byte) in records.joined().enumerated() { memory[start + index] = byte }
        let all = ["pairingKey": String(repeating: "a1", count: 16), "userSlot": "\(slot)"].merging(saved) { $1 }
        return OmronWlcFakeScale(memory: memory).run(OmronWlcDriver(newKey: nil, timeZone: utc), advertisement: ScaleAdvertisement(name: "HBF-227T"),
                                                     user: man, now: now, saved: all).total
    }

    func testOmronMarkCountsOnlyForItsUser() {
        let records = [omronRecord(70, day: 20), omronRecord(71, day: 10)]
        let early = [omronRecord(72, day: 1, hour: 6), omronRecord(73, day: 1, hour: 5)]
        XCTAssertEqual(omronRun(records).measurements, [], "both are dated more than a day ahead")
        XCTAssertEqual(omronRun(early).measurements.map(\.weightKg), [73, 72])
        XCTAssertEqual(omronRun(early).save["newestRecordSlot"], "1")
        let mark = String(now.timeIntervalSince1970)
        XCTAssertEqual(omronRun(early, saved: ["newestRecordTime": mark]).measurements, [], "a mark without a user is trusted")
        XCTAssertEqual(omronRun(early, saved: ["newestRecordTime": mark, "newestRecordSlot": "1"]).measurements, [])
        XCTAssertEqual(omronRun(early, saved: ["newestRecordTime": mark, "newestRecordSlot": "0"]).measurements.count, 2)
        XCTAssertEqual(omronRun(early, saved: ["newestRecordTime": "1900000000.0"]).measurements.count, 2, "a mark from the future counts as none")
    }

    func testOmronTakesClockChangesAsTheScaleSawThem() throws {
        let model = try XCTUnwrap(OmronWlcModel(advertisedName: "HBF-227T"))
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        // 1 Nov 2026 has no change in Berlin, and the zone is one hour ahead.
        let plain = OmronWlcRecord.decode(omronRecord(70, day: 1), model: model, timeZone: berlin)
        XCTAssertEqual(plain?.timestamp?.timeIntervalSince1970, 1_793_516_400)
        // In New York 01:30 comes twice that night. The first one counts.
        let twice = OmronWlcRecord.decode(omronRecord(70, day: 1, hour: 1, minute: 30), model: model,
                                          timeZone: TimeZone(identifier: "America/New_York")!)
        XCTAssertEqual(twice?.timestamp?.timeIntervalSince1970, 1_793_511_000)
    }

    func testOmronNeverReadsAnUnknownModel() {
        var driver = OmronWlcDriver()
        let context = ScaleGattContext(user: man, now: now, characteristics: [OmronWlcFakeScale.keyChannel])
        XCTAssertEqual(driver.connected(context), ScaleGattOutput(save: ["status": "unknown-model"], finished: true))
        driver.prepare(advertisement: ScaleAdvertisement(name: "HBF-227T"))
        XCTAssertFalse(driver.connected(context).finished)
        driver.prepare(advertisement: ScaleAdvertisement(name: "HEM-7600T"))
        XCTAssertTrue(driver.connected(context).finished, "the model of an earlier scale is still used")
    }

    func testOmronMakesANewKeyForEachPairing() {
        func key() -> String? {
            var driver = OmronWlcDriver()
            let context = ScaleGattContext(user: man, now: now, characteristics: [OmronWlcFakeScale.keyChannel])
            driver.prepare(advertisement: ScaleAdvertisement(name: "HBF-227T"))
            _ = driver.connected(context)
            _ = driver.received(characteristic: OmronWlcFakeScale.keyChannel, bytes: [0x82, 0], context)
            return driver.received(characteristic: OmronWlcFakeScale.keyChannel, bytes: [0x80, 0], context).save["pairingKey"]
        }
        let first = key()
        XCTAssertEqual(first?.count, 32)
        XCTAssertNotNil(HexText.key(first))
        XCTAssertNotEqual(first, key())
    }

    func testDriversAreThoseOfTheCatalogue() {
        for (id, name) in [("picooc", "Picooc"), ("ihealth-hs2s", "iHealth HS2S / Wyze Scale"), ("hume-dara2", "Hume Health Dara 2.0"),
                           ("fittrack-dara", "FitTrack Dara 2.0"), ("omron-wlc", "Omron body composition monitor")] {
            guard let entry = ScaleCatalog.entry(id: id), case .gatt(let driver) = entry.make() else { return XCTFail(id) }
            XCTAssertEqual(driver.id, id)
            XCTAssertEqual(driver.displayName, name)
            XCTAssertEqual(entry.writes, .userProfile, "the owner is asked before a profile or key goes onto the scale")
        }
    }
}

/// A small repeatable generator, so that a failure can be run again.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
