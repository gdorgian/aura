import XCTest
@testable import ScaleProtocol

/// What the recorded cases do not cover: the decisions of 25 Dec 2026, and scales that send nonsense.
final class HuaweiQNDriverTests: XCTestCase {
    private let man = ScaleUser(age: 41, male: true, heightCm: 176)
    private let now = ISO8601DateFormatter().date(from: "2026-11-03T06:41:09Z")!

    override func setUp() { NSTimeZone.default = TimeZone(identifier: "UTC")! }
    override func tearDown() { NSTimeZone.default = NSTimeZone.system }

    private func writes(_ out: ScaleGattOutput) -> [(to: String, bytes: [UInt8])] {
        out.commands.compactMap { if case .write(_, let place, let bytes, _) = $0 { (place, bytes) } else { nil } }
    }

    // MARK: AH100

    private static let address = "A4:1B:7E:20:C9:5D"
    private var cipher: HuaweiAHCipher { HuaweiAHCipher(address: HuaweiSaved.address(Self.address)!, slot: 1)! }

    private func ahContext(_ user: ScaleUser? = nil, saved: [String: String] = [:]) -> ScaleGattContext {
        ScaleGattContext(user: user ?? man, now: now, characteristics: ["FAA1", "FAA2"], saved: saved.merging([HuaweiKeys.address: Self.address]) { $1 })
    }

    private func ahLoggedIn(_ context: ScaleGattContext) -> HuaweiAH100Driver {
        var driver = HuaweiAH100Driver()
        _ = driver.connected(context)
        _ = driver.received(characteristic: "FAA2", bytes: [0xBD, 0x02, 0x26] + cipher.plain([1]), context)
        return driver
    }

    private func ahWeighIn(slot: UInt8 = 1, tenths: Int = 764, date: [UInt8] = [0xEA, 0x07, 11, 3, 6, 41, 0], stored: Bool = false) -> [UInt8] {
        let body = [slot, UInt8(tenths & 0xFF), UInt8(tenths >> 8), 213, 0] + date + [2, 0, 2, 0x13]
        return [0xBC, 0x10, stored ? 0x10 : 0x0E] + cipher.seal(body)
    }

    func testAHWeighInOfAnotherSlotIsNotTheWearers() {
        let context = ahContext()
        for stored in [false, true] {
            var driver = ahLoggedIn(context)
            let out = driver.received(characteristic: "FAA2", bytes: ahWeighIn(slot: 2, stored: stored), context)
            XCTAssertEqual(writes(out).map(\.bytes[2]), stored ? [0x13, 0x0B] : [0x13])
            XCTAssertTrue(out.measurements.isEmpty)
            XCTAssertTrue(out.save.isEmpty)
        }
    }

    func testAHRecordsFromTheFuture() {
        let context = ahContext()
        var driver = ahLoggedIn(context)
        let inTwoDays: [UInt8] = [0xEA, 0x07, 11, 5, 6, 41, 0]
        let stored = driver.received(characteristic: "FAA2", bytes: ahWeighIn(date: inTwoDays, stored: true), context)
        XCTAssertEqual(writes(stored).map(\.bytes[2]), [0x13, 0x0B])
        XCTAssertTrue(stored.measurements.isEmpty)
        // A live weigh-in is real even when the scale's clock is wrong.
        let live = driver.received(characteristic: "FAA2", bytes: ahWeighIn(date: inTwoDays), context)
        XCTAssertEqual(live.measurements.map(\.weightKg), [76.4])
        XCTAssertNil(live.measurements[0].timestamp)
    }

    func testAHFatNeedsAKnownWearer() {
        for user in [ScaleUser(age: 0, male: true, heightCm: 176), ScaleUser(age: 41, male: true, heightCm: 0)] {
            let context = ahContext(user)
            var driver = ahLoggedIn(context)
            let reading = driver.received(characteristic: "FAA2", bytes: ahWeighIn(), context).measurements.first
            XCTAssertEqual(reading?.weightKg, 76.4)
            XCTAssertNil(reading?.bodyFatPercent)
        }
    }

    func testAHRegistersOnceWhateverTheScaleSays() {
        let context = ahContext()
        var driver = HuaweiAH100Driver()
        _ = driver.connected(context)
        var registrations = 0, ended = 0
        for round in 0..<60 {
            let message: [UInt8] = round % 3 == 0 ? [0xBD, 1, 0x00] : round % 3 == 1 ? [0xBD, 2, 0x26] + cipher.plain([0]) : [0xBD, 1, 0x27]
            let out = driver.received(characteristic: "FAA2", bytes: message, context)
            registrations += writes(out).filter { $0.bytes[2] == 0x25 }.count
            ended += out.finished ? 1 : 0
        }
        XCTAssertEqual(registrations, 1)
        XCTAssertEqual(ended, 1)
    }

    func testAHStopsAskingAScaleThatNeverEnds() {
        let context = ahContext()
        var driver = ahLoggedIn(context)
        var questions = 0
        for _ in 0..<1000 {
            questions += writes(driver.received(characteristic: "FAA2", bytes: ahWeighIn(stored: true), context)).filter { $0.bytes[2] == 0x0B }.count
        }
        XCTAssertEqual(questions, 200)
    }

    // MARK: WSP

    private static let wspKeys = [HuaweiKeys.address: "3C5A0F71E284", HuaweiKeys.cak: "9f27c4018be35d76a0f1142e6cb8d953",
                                  HuaweiKeys.c1: "5e0b93d7284fa66c1190e8c5723bfd04", HuaweiKeys.c2: "c83a1ef5704d926be7135ca9d0482f86"]
    private static let random = HuaweiWspRandom(ourNonce: Array(0..<16), workKey: Array(16..<32), workKeyIV: Array(32..<48),
                                                profileIV: Array(48..<64), managerId: "aurafresh")
    private static let everywhere = Set(HuaweiWspPlace.allCases.map(\.rawValue))

    private func frames(_ body: [UInt8]) -> [[UInt8]] {
        HuaweiWspFrame.cut(body, encrypted: false).map { frame in
            let start = [0xBD] + frame[1..<(frame.count - 2)]
            let sum = CRC16.modbus(start)
            return start + [UInt8(sum & 0xFF), UInt8(sum >> 8)]
        }
    }

    @discardableResult
    private func tell(_ driver: inout some ScaleGattDriver, _ place: HuaweiWspPlace, _ body: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        frames(body).map { driver.received(characteristic: place.rawValue, bytes: $0, context) }.last!
    }

    /// Up to the point where the scale has accepted the work key.
    private func logIn(_ driver: inout some ScaleGattDriver, _ context: ScaleGattContext) -> ScaleGattOutput {
        _ = driver.connected(context)
        let challenge = [UInt8](repeating: 9, count: 16)
        tell(&driver, .challenge, challenge, context)
        tell(&driver, .proof, HuaweiWspKeys(saved: context.saved)!.scaleProof(challenge: challenge, nonce: Self.random.ourNonce), context)
        return tell(&driver, .workKey, [0], context)
    }

    private func profileBody(_ out: ScaleGattOutput) -> [UInt8] {
        let sealed = writes(out).filter { $0.to == HuaweiWspPlace.profile.rawValue }.flatMap { $0.bytes[3..<($0.bytes.count - 2)] }
        return HuaweiWspCipher(key: Self.random.workKey)!.open(sealed) ?? []
    }

    func testWspManagerIdIsAurasOwnAndKept() {
        var context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere, saved: Self.wspKeys)
        for (saved, expected) in [(nil, "aurafresh"), ("auraearlier", "auraearlier")] as [(String?, String)] {
            context.saved[HuaweiKeys.managerId] = saved
            var driver = HuaweiScale2ProDriver(random: Self.random)
            _ = logIn(&driver, context)
            let out = driver.timerFired(context)
            XCTAssertEqual(HuaweiWspText.ended(profileBody(out).prefix(30)), Array(expected.utf8))
            XCTAssertEqual(out.save, saved == nil ? [HuaweiKeys.managerId: "aurafresh"] : [:])
        }
        let ids = (0..<20).map { _ in HuaweiWspRandom.fresh().managerId }
        XCTAssertEqual(Set(ids).count, 20)
        XCTAssertTrue(ids.allSatisfy { $0.hasPrefix("aura") && $0.utf8.count <= 30 })
    }

    func testWspManagerOfTheScaleIsPassedOn() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere, saved: Self.wspKeys)
        // An id that is no text counts as missing, so the scale gets one of Aura's own.
        for (id, expected) in [(Array("260086 ".utf8), "260086"), ([0x41, 0x9F], Self.random.managerId)] as [([UInt8], String)] {
            var driver = HuaweiScale3Driver(random: Self.random)
            _ = logIn(&driver, context)
            let out = tell(&driver, .manager, id + [UInt8](repeating: 0, count: 70 - id.count), context)
            XCTAssertEqual(HuaweiWspText.ended(profileBody(out).prefix(30)), Array(expected.utf8))
            XCTAssertEqual(out.save, id[0] == 0x41 ? [HuaweiKeys.managerId: expected] : [:])
        }
    }

    func testWspRandomValuesAreNewForEveryConnection() {
        let a = HuaweiWspRandom.fresh(), b = HuaweiWspRandom.fresh()
        for (x, y) in [(a.ourNonce, b.ourNonce), (a.workKey, b.workKey), (a.workKeyIV, b.workKeyIV), (a.profileIV, b.profileIV), (a.workKey, a.ourNonce)] {
            XCTAssertEqual(x.count, 16)
            XCTAssertNotEqual(x, y)
        }
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere, saved: Self.wspKeys)
        var driver = HuaweiScale3Driver()
        let proofs = (0..<2).map { _ in
            _ = driver.connected(context)
            return writes(tell(&driver, .challenge, [UInt8](repeating: 9, count: 16), context)).map(\.bytes)
        }
        XCTAssertNotEqual(proofs[0], proofs[1])
    }

    func testWspTakesTheModelFromTheAdvertisement() {
        var driver = HuaweiHagridGenericDriver()
        driver.prepare(advertisement: ScaleAdvertisement(name: "HUAWEI Scale 3"))
        XCTAssertEqual(driver.displayName, "HUAWEI Scale 3")
        XCTAssertEqual(driver.id, "huawei-hagrid-wsp")
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere)
        XCTAssertEqual(tell(&driver, .live, record(tenOhm: 4870), context).measurements.map(\.resistanceOhm), [487])
        // A name that says nothing, or a shared code, keeps what is known.
        driver.prepare(advertisement: ScaleAdvertisement(name: "M0CJ"))
        driver.prepare(advertisement: ScaleAdvertisement(name: ""))
        XCTAssertEqual(driver.displayName, "HUAWEI Scale 3")
    }

    private func record(hundredths: Int = 7640, day: UInt8 = 3, tenOhm: Int = 0, mark: [UInt8] = []) -> [UInt8] {
        [UInt8(hundredths & 0xFF), UInt8(hundredths >> 8), 200, 0, 0xEA, 0x07, 11, day, 6, 0, 0, 0, UInt8(tenOhm & 0xFF), UInt8(tenOhm >> 8)]
            + [UInt8](repeating: 0, count: 12) + mark
    }

    func testWspSkipsRecordsFromTheFutureAndAsksOn() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere)
        var driver = HuaweiScale3ProDriver()
        let future = tell(&driver, .memory, record(day: 5, mark: [0, 1]), context)
        XCTAssertTrue(future.measurements.isEmpty)
        XCTAssertEqual(writes(future).map(\.bytes), [[0xDB, 4, 0, 0, 0x10, 0xEE]])
        XCTAssertEqual(tell(&driver, .memory, record(mark: [0, 0]), context).measurements.count, 1)
        // The standard layout carries dates too.
        XCTAssertTrue(driver.received(characteristic: "2A9D", bytes: ScaleBytes.hex("02b43bea070b05060000"), context).measurements.isEmpty)
        XCTAssertEqual(driver.received(characteristic: "2A9D", bytes: ScaleBytes.hex("02b43bea070b03060000"), context).measurements.count, 1)
    }

    /// A Scale 3 may keep the weigh-in it has just shown. For the other models the stored record is the reading.
    func testWspReportsTheSameWeighInOnce() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere)
        func visit(_ driver: some ScaleGattDriver) -> [ScaleGattOutput] {
            var driver = driver
            return [tell(&driver, .live, record(), context), tell(&driver, .live, record(hundredths: 7641), context),
                    tell(&driver, .memory, record(mark: [0, 1]), context), tell(&driver, .memory, record(hundredths: 7641, mark: [0, 1]), context),
                    tell(&driver, .memory, record(hundredths: 7700, mark: [0, 0]), context)]
        }
        let scale3 = visit(HuaweiScale3Driver())
        XCTAssertEqual(scale3.map(\.measurements.count), [1, 0, 0, 0, 1])
        XCTAssertEqual(scale3.map { writes($0).count }, [0, 0, 1, 1, 0])
        XCTAssertEqual(visit(HuaweiScale3ProDriver()).map(\.measurements.count), [0, 0, 1, 1, 1])
    }

    func testWspGivesNoCompositionWithoutHeightOrAge() {
        for user in [ScaleUser(age: 0, male: false, heightCm: 163), ScaleUser(age: 34, male: false, heightCm: 0)] {
            let context = ScaleGattContext(user: user, now: now, characteristics: Self.everywhere)
            var driver = HuaweiScale3Driver()
            var want = ScaleMeasurement(weightKg: 76.4)
            want.resistanceOhm = 487
            XCTAssertEqual(tell(&driver, .live, record(tenOhm: 4870), context).measurements, [want])
        }
    }

    /// After the weigh-in the driver asks every three seconds whether somebody else steps on.
    func testWspStopsAskingWhenNobodyElseStepsOn() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere, saved: Self.wspKeys)
        var driver = HuaweiScale3Driver(random: Self.random)
        _ = logIn(&driver, context)
        tell(&driver, .manager, [], context)
        tell(&driver, .profile, [0], context)
        XCTAssertEqual(tell(&driver, .live, record(), context).measurements.count, 1)
        XCTAssertNotNil(tell(&driver, .status, [0], context).wakeAfter)
        var wakes = 0, last = ScaleGattOutput()
        repeat { last = driver.timerFired(context); wakes += 1 } while last.wakeAfter != nil && wakes < 1000
        XCTAssertTrue(last.finished)
        XCTAssertLessThan(wakes, 40)
        XCTAssertEqual(driver.timerFired(context), ScaleGattOutput())
    }

    func testWspWritesNothingAfterARefusedLogin() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere, saved: Self.wspKeys)
        var driver = HuaweiScale3Driver(random: Self.random)
        _ = driver.connected(context)
        tell(&driver, .challenge, [UInt8](repeating: 9, count: 16), context)
        tell(&driver, .proof, [UInt8](repeating: 1, count: 32), context)
        for place in HuaweiWspPlace.allCases {
            for body in [[], [0], [1], record(), record(mark: [0, 1]), [UInt8](repeating: 9, count: 32)] as [[UInt8]] {
                XCTAssertTrue(tell(&driver, place, body, context).commands.isEmpty)
                XCTAssertEqual(driver.timerFired(context), ScaleGattOutput())
            }
        }
    }

    func testWspWritesOnlyWhereTheScaleHasACharacteristic() {
        for missing in HuaweiWspPlace.allCases {
            let context = ScaleGattContext(user: man, now: now, characteristics: Self.everywhere.subtracting([missing.rawValue]), saved: Self.wspKeys)
            var driver = HuaweiScale3Driver(random: Self.random)
            var outputs = [driver.connected(context), logIn(&driver, context)]
            for _ in 0..<5 { outputs.append(driver.timerFired(context)) }
            outputs.append(tell(&driver, .live, record(), context))
            outputs.append(tell(&driver, .status, [0], context))
            for _ in 0..<5 { outputs.append(driver.timerFired(context)) }
            for command in outputs.flatMap(\.commands) {
                switch command {
                case .write(_, let place, _, _), .subscribe(_, let place): XCTAssertNotEqual(place, missing.rawValue)
                default: XCTFail("unexpected \(command)")
                }
            }
        }
    }

    func testClockAcceptsOnlyRealMoments() {
        func date(_ year: Int, _ rest: [UInt8]) -> Date? { HuaweiClock.date([UInt8(year & 0xFF), UInt8(year >> 8)] + rest, at: 0) }
        XCTAssertNotNil(date(2028, [2, 29, 23, 59, 59]))
        for (year, rest) in [(2026, [2, 29, 0, 0, 0]), (2026, [0, 1, 0, 0, 0]), (2026, [13, 1, 0, 0, 0]), (2026, [4, 31, 0, 0, 0]), (2026, [4, 0, 0, 0, 0]),
                             (2026, [4, 1, 24, 0, 0]), (2026, [4, 1, 0, 60, 0]), (2026, [4, 1, 0, 0, 60]), (1999, [4, 1, 0, 0, 0]), (65535, [4, 1, 0, 0, 0]),
                             (2026, [4, 1, 0, 0])] as [(Int, [UInt8])] {
            XCTAssertNil(date(year, rest), "\(year) \(rest)")
        }
        XCTAssertEqual(HuaweiClock.message(now), [0xEA, 0x07, 11, 3, 6, 41, 9, 2])
        XCTAssertEqual(HuaweiClock.message(now.addingTimeInterval(5 * 86_400)).last, 7)
    }

    // MARK: Eufy P2

    private var p2Advertisement: ScaleAdvertisement {
        ScaleAdvertisement(name: "eufy T9148", manufacturerData: [0xFF48: ScaleBytes.hex("7c2f80a1b3d4cf0000671b0000000000000000")])
    }

    func testEufyDeviceIdTooLongToAnswer() {
        let context = ScaleGattContext(user: man, now: now, characteristics: ["FFF1", "FFF2", "FFF4"])
        var driver = EufyP2Driver()
        driver.prepare(advertisement: p2Advertisement)
        _ = driver.connected(context)
        let text = EufyP2Cipher(address: "7C2F80A1B3D4")!.seal([UInt8](repeating: 0x41, count: 185))
        XCTAssertEqual(text.count, 256)
        // 187 id bytes do not fit the length byte of our answer, so nothing may be sent, and nothing may trap.
        XCTAssertTrue(EufyP2Pieces.cut(text, kind: 0xC2).isEmpty)
        let fits = EufyP2Cipher(address: "7C2F80A1B3D4")!.seal([UInt8](repeating: 0x41, count: 175))
        let outputs = EufyP2Pieces.cut(fits, kind: 0xC1).map { driver.received(characteristic: "FFF4", bytes: $0, context) }
        XCTAssertGreaterThan(outputs.count, 10)
        XCTAssertTrue(outputs.allSatisfy { $0 == ScaleGattOutput() })
    }

    func testEufyClientIdIsNewForEveryConnection() {
        let context = ScaleGattContext(user: man, now: now)
        var driver = EufyP2Driver()
        driver.prepare(advertisement: p2Advertisement)
        XCTAssertNotEqual(writes(driver.connected(context)).map(\.bytes), writes(driver.connected(context)).map(\.bytes))
    }

    // MARK: QN

    private static let qnPlaces: Set<String> = ["FFF1", "FFF2"]

    private func qn(_ name: String) -> QNDriver {
        var driver = QNDriver()
        driver.prepare(advertisement: ScaleAdvertisement(name: name, serviceUUIDs: ["FFF0"]))
        return driver
    }

    func testRenphoScaleNeverGetsTheFixedUser() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.qnPlaces)
        var driver = qn("Renpho-Scale")
        _ = driver.connected(context)
        let profiles = writes(driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("2105ff0025"), context)).map(\.bytes).filter { $0[0] == 0xA0 }
        XCTAssertEqual(profiles.count, 1)
        XCTAssertEqual(Array(profiles[0].prefix(6)), ScaleBytes.hex("a00d02feffee"))
    }

    func testQNAsksBeforeItStoresAProfile() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.qnPlaces)
        for number in ["15", "ff"] {
            var driver = qn("QN-Scale")
            _ = driver.connected(context)
            XCTAssertFalse(writes(driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("120f\(number)c0415f6c3e2202010000"), context)).isEmpty)
            let wanted = driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("2105\(number)003b"), context)
            XCTAssertEqual(wanted, ScaleGattOutput(needsProfileAnswer: true))
            // Without an answer nothing more is written.
            for hex in ["14\(number)00", "2306\(number)00003e", "100b\(number)1e0501020001f950", "2105\(number)003b"] {
                XCTAssertEqual(driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex(hex), context).commands, [], hex)
            }
            XCTAssertEqual(driver.timerFired(context).commands, [])

            var agreed = context
            agreed.saved = ["allowRegister": "true"]
            _ = driver.connected(agreed)
            let stored = driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("2105\(number)003b"), agreed)
            XCTAssertFalse(stored.needsProfileAnswer)
            XCTAssertEqual(writes(stored).filter { $0.bytes[0] == 0xA0 }.count, 2)
        }
    }

    func testARenphoIsNeverAskedAndMeasures() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.qnPlaces)
        // Protocol FF has its own profile message, an older number gets the two fixed ones as before.
        for (number, profiles) in [("ff", 1), ("15", 2)] {
            var driver = qn("Renpho-Scale")
            _ = driver.connected(context)
            let answer = driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("2105\(number)003b"), context)
            XCTAssertFalse(answer.needsProfileAnswer)
            XCTAssertEqual(writes(answer).filter { $0.bytes[0] == 0xA0 }.count, profiles)
            let final = driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("100b\(number)1e0501020001f950"), context)
            XCTAssertFalse(final.needsProfileAnswer)
            XCTAssertEqual(final.measurements.map(\.weightKg), [76.85])
        }
    }

    func testQNMemoryQuestionsHaveALimitInEveryPath() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.qnPlaces, saved: ["allowRegister": "true"])
        var driver = qn("QN-Scale")
        _ = driver.connected(context)
        var questions = 0
        for _ in 0..<50 {
            for out in [driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("210515003b"), context),
                        driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("23061500003e"), context), driver.timerFired(context)] {
                questions += writes(out).filter { $0.bytes[0] == 0x22 }.count
            }
        }
        XCTAssertEqual(questions, 10)
    }

    func testQNMemoryRecordFromTheFuture() {
        let context = ScaleGattContext(user: man, now: now, characteristics: Self.qnPlaces)
        let clock = Int(now.timeIntervalSince1970) - 946_702_800
        func answer(_ clock: Int) -> ScaleGattOutput {
            var driver = qn("QN-Scale")
            _ = driver.connected(context)
            let time = [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: clock >> $0) }
            return driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("2311150101fe") + time + ScaleBytes.hex("1e050200020200"), context)
        }
        XCTAssertEqual(answer(clock + 60).measurements.count, 1)
        XCTAssertTrue(answer(clock + 2 * 86_400).measurements.isEmpty)
        XCTAssertEqual(answer(clock + 2 * 86_400).wakeAfter, 5)
    }

    func testQNWithoutAgeGivesNoComposition() {
        let context = ScaleGattContext(user: ScaleUser(age: 0, male: true, heightCm: 176), now: now, characteristics: Self.qnPlaces)
        var want = ScaleMeasurement(weightKg: 76.85)
        want.resistanceOhm = 512
        var driver = qn("QN-Scale")
        _ = driver.connected(context)
        XCTAssertEqual(driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex("100b151e0501020001f950"), context).measurements, [want])
    }

    func testRenphoMixedBits() {
        XCTAssertEqual(QNDriver.unmixed(0x10E3), 474)
        for value in 0...0xFFFF where QNDriver.unmixed(QNDriver.unmixed(value)) != value { XCTFail("\(value)") }
    }

    // MARK: Hostile input

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ state >> 31
        }
    }

    private func check(_ out: ScaleGattOutput, _ context: ScaleGattContext, _ at: String) {
        XCTAssertLessThan(out.commands.count, 40, at)
        for command in out.commands {
            if case .write(_, let place, let bytes, _) = command {
                XCTAssertTrue(context.characteristics.contains(place), at)
                XCTAssertLessThanOrEqual(bytes.count, 20, at)
            }
        }
        for reading in out.measurements {
            XCTAssertTrue(reading.weightKg.isFinite && reading.weightKg > 0, at)
            if let fat = reading.bodyFatPercent { XCTAssertTrue((3...75).contains(fat), at) }
            for share in [reading.waterPercent, reading.musclePercent].compactMap({ $0 }) { XCTAssertTrue((0...100).contains(share), at) }
            if let bone = reading.boneKg { XCTAssertTrue(bone > 0 && bone <= 6, at) }
            if let lean = reading.fatFreeMassKg { XCTAssertTrue(lean > 0 && lean < reading.weightKg, at) }
            if let moment = reading.timestamp { XCTAssertLessThanOrEqual(moment.timeIntervalSince(context.now), 86_400, at) }
        }
    }

    /// Walks through every recorded visit. In each state on the way the next message arrives cut at every length,
    /// followed by random messages, half of them with the right envelope.
    func testCutAndRandomMessagesInEveryState() throws {
        var dice = Dice(state: 20261225)
        var states = 0
        for session in try XCTUnwrap(HuaweiQNVectorTests.vectors()["sessions"] as? [HuaweiQNVectorTests.Object]) {
            let id = session["id"] as! String
            var driver = try XCTUnwrap(HuaweiQNVectorTests.driver(session))
            if let ad = session["prepare"] as? HuaweiQNVectorTests.Object { driver.prepare(advertisement: HuaweiQNVectorTests.advertisement(ad)) }
            let user = session["user"] as! HuaweiQNVectorTests.Object
            var context = ScaleGattContext(user: ScaleUser(age: user["age"] as! Int, male: user["male"] as! Bool, heightCm: HuaweiQNVectorTests.number(user["heightCm"])!),
                                           now: now, characteristics: Set(session["characteristics"] as! [String]), saved: session["saved"] as! [String: String])
            let places = context.characteristics.sorted()
            for step in session["steps"] as! [HuaweiQNVectorTests.Object] {
                context.now = HuaweiQNVectorTests.date(step["now"])!
                states += 1
                if let text = step["bytes"] as? String, let place = step["characteristic"] as? String {
                    let bytes = ScaleBytes.hex(text)
                    for length in 0...bytes.count {
                        var copy = driver
                        check(copy.received(characteristic: place, bytes: Array(bytes.prefix(length)), context), context, id)
                        check(copy.timerFired(context), context, id)
                    }
                }
                var copy = driver
                for _ in 0..<12 {
                    let place = places.randomElement(using: &dice)!
                    let body = (0..<Int.random(in: 0...45, using: &dice)).map { _ in UInt8.random(in: 0...255, using: &dice) }
                    for bytes in Bool.random(using: &dice) ? [body] : envelope(body, place, &dice) {
                        check(copy.received(characteristic: place, bytes: bytes, context), context, id)
                    }
                    if Bool.random(using: &dice) { check(copy.timerFired(context), context, id) }
                }
                let out: ScaleGattOutput
                switch step["event"] as! String {
                case "connected": out = driver.connected(context)
                case "timer": out = driver.timerFired(context)
                default: out = driver.received(characteristic: step["characteristic"] as! String, bytes: ScaleBytes.hex(step["bytes"] as! String), context)
                }
                context.saved.merge(out.save) { $1 }
            }
        }
        XCTAssertGreaterThan(states, 500)
    }

    /// Gives random content the headers and checksums a driver looks for, so that it gets past the first checks.
    private func envelope(_ body: [UInt8], _ place: String, _ dice: inout Dice) -> [[UInt8]] {
        switch place {
        case "FAA1", "FAA2":
            return [[Bool.random(using: &dice) ? 0xBC : 0xBD, 0x10, [0, 0x26, 0x27, 0x20, 0x0E, 0x10].randomElement(using: &dice)!] + body]
        case "FFF4": return EufyP2Pieces.cut(body, kind: 0xC1)
        case "FFF2": return [[0xCF, 0, 0] + body.prefix(13)]
        case "FFE1", "FFF1":
            let kind: UInt8 = [0x10, 0x12, 0x14, 0x21, 0x23].randomElement(using: &dice)!
            return [[kind, UInt8(body.count + 3), Bool.random(using: &dice) ? 0xFF : 0x15] + body]
        default: return frames(body)
        }
    }

    func testOddWearersAndSavedTexts() {
        let numbers = ["", "nan", "inf", "-inf", "1e300", "-1", "99999999999999999999", "0x10"]
        let people = [ScaleUser(age: .max, male: true, heightCm: .nan), ScaleUser(age: .min, male: false, heightCm: .infinity),
                      ScaleUser(age: -1, male: true, heightCm: -1e300), ScaleUser(age: 1, male: true, heightCm: 1e300), ScaleUser(age: 1, male: true, heightCm: 1e-300)]
        for user in people {
            for text in numbers + [String(Int.max), String(Int.min)] {
                for moment in [Date.distantPast, now, Date.distantFuture] {
                    let saved = Self.wspKeys.merging([HuaweiKeys.lastWeight: text, HuaweiKeys.userSlot: text]) { $1 }
                    let ah = ScaleGattContext(user: user, now: moment, characteristics: ["FAA1", "FAA2"], saved: saved)
                    var old = HuaweiCH100Driver()
                    check(old.connected(ah), ah, text)
                    let address = HuaweiSaved.address(saved[HuaweiKeys.address])!
                    let accepted = old.received(characteristic: "FAA2", bytes: [0xBD, 2, 0x26, 1 ^ address[0]], ah)
                    XCTAssertEqual(accepted.commands.count, 4)
                    check(accepted, ah, text)

                    let wsp = ScaleGattContext(user: user, now: moment, characteristics: Self.everywhere, saved: saved)
                    var new = HuaweiScale3Driver(random: Self.random)
                    _ = logIn(&new, wsp)
                    XCTAssertEqual(profileBody(new.timerFired(wsp)).count, 69)
                    check(tell(&new, .live, record(tenOhm: 4870), wsp), wsp, text)

                    let plain = ScaleGattContext(user: user, now: moment, characteristics: Self.qnPlaces)
                    for name in ["QN-Scale", "Renpho-Scale"] {
                        var driver = qn(name)
                        for message in ["120fff314253647586090001020051", "14", "140bff", "2105ff0025", "100eff010217f7020b01ff01124e"] {
                            check(driver.received(characteristic: "FFF1", bytes: ScaleBytes.hex(message), plain), plain, name)
                        }
                    }
                }
            }
        }
    }

    // MARK: What the app relies on

    func testCatalogueNamesAndSavedKeys() {
        XCTAssertEqual([HuaweiKeys.address, HuaweiKeys.cak, HuaweiKeys.c1, HuaweiKeys.c2, HuaweiKeys.userSlot, HuaweiKeys.lastWeight],
                       ["huawei.address", "huawei.cak", "huawei.c1", "huawei.c2", "huawei.userSlot", "huawei.lastWeightKg"])
        XCTAssertEqual(HuaweiQNVectorTests.allDrivers.map(\.displayName),
                       ["Huawei AH100", "Huawei CH100", "HUAWEI Scale 3", "HUAWEI Scale 3 Pro", "HUAWEI Scale 2 Pro", "HONOR Scale 2",
                        "Huawei/Honor WSP Scale", "Eufy Smart Scale P2/P2 Pro", "QN Scale"])
        for driver in HuaweiQNVectorTests.allDrivers { XCTAssertNotNil(ScaleCatalog.entry(id: driver.id)) }
        XCTAssertEqual(ScaleCatalog.entry(id: "huawei-scale-3")?.setupFields.map(\.key), ["huawei.address", "huawei.cak", "huawei.c1", "huawei.c2"])
    }
}
