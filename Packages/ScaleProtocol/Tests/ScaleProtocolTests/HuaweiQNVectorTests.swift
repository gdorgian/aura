import XCTest
@testable import ScaleProtocol

/// Replays every recorded case of the group. Where the decisions of 25 Dec 2026 or a marked mistake change the
/// result, `corrections` names the case, the reason and the new result. Nothing else may differ.
final class HuaweiQNVectorTests: XCTestCase {
    typealias Object = [String: Any]

    override func setUp() { NSTimeZone.default = TimeZone(identifier: "UTC")! }
    override func tearDown() { NSTimeZone.resetSystemTimeZone(); NSTimeZone.default = NSTimeZone.system }

    static func vectors() throws -> Object {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "3-huawei-qn.vectors", withExtension: "json", subdirectory: "Vectors"))
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Object)
    }

    // MARK: Corrections

    struct Correction: Sendable {
        let reason: String
        /// Changes the expected result of a step, counted from 0.
        let apply: @Sendable (_ step: Int, _ isLast: Bool, _ expect: inout Object, _ session: Object) -> Void
    }

    static let composition = ["bodyFatPercent", "waterPercent", "musclePercent", "boneKg", "basalMetabolismKcal", "fatFreeMassKg", "visceralFat"]

    static func edit(_ expect: inout Object, _ change: (inout Object) -> Void) {
        guard var list = expect["measurements"] as? [Object] else { return }
        for i in list.indices { change(&list[i]) }
        expect["measurements"] = list
    }

    static func without(_ keys: [String], only step: Int? = nil, _ reason: String) -> Correction {
        Correction(reason: reason) { index, _, expect, _ in
            if step == nil || step == index { edit(&expect) { for key in keys { $0[key] = nil } } }
        }
    }

    static func asMarked(_ reason: String) -> Correction {
        Correction(reason: reason) { _, isLast, expect, session in
            if isLast, let should = session["should"] as? Object { expect["measurements"] = should["measurements"] }
        }
    }

    static let ownManagerId = Correction(reason: "Decision: a random id of Aura's own, saved. Only bytes 0-29 of the profile differ.") { _, _, expect, _ in
        guard let commands = expect["commands"] as? [Object],
              commands.contains(where: { ($0["characteristic"] as? String) == HuaweiWspPlace.profile.rawValue && $0["do"] as? String == "write" }) else { return }
        expect["save"] = [HuaweiKeys.managerId: "aura0123456789abcdef"]
        expect["anyManagerId"] = true
    }

    static let noModel = "Decision: the coefficient table is not used, and the notes do not call the resistance that of the whole body."

    static let corrections: [String: Correction] = [
        "scale3-full-visit": without(composition, noModel),
        "scale3-done-before-weight": without(composition, noModel),
        "model-learned-later": without(composition, noModel),
        "model-shared-id": without(composition, noModel),
        "scale3-first-sample-empty": Correction(reason: "Marked: 352 ohm, not 3520. " + noModel) { _, _, expect, _ in
            edit(&expect) { $0 = ["weightKg": 76.4, "resistanceOhm": 352] }
        },
        "history-limits": without(["bodyFatPercent"], only: 3, "Decision: 79.9 % fat is above 75 and stays empty."),
        "renpho-fat-1": without(composition, "Decision: 0.1 % fat is impossible, and the rest is made from it."),
        "renpho-fat-999": without(composition, "Decision: 99.9 % fat is impossible, and the rest is made from it."),
        "ah100-no-fat": asMarked("Marked: fat 0 means not measured."),
        "qn-memory-resistance": asMarked("Marked: resistance 1 is at bytes 12-13."),
        "qn-memory-universal-tenths": asMarked("Marked: as qn-memory-resistance."),
        "qn-divisor-100-but-tenths": asMarked("Marked: the weight came in tenths."),
        "qn-tenths-taken-for-new-record": asMarked("Marked: the length tells the layouts apart."),
        "qn-no-height": asMarked("Marked and decided: no height, no composition."),
        "qn-divisor-100-too-heavy": Correction(reason: "Marked: the 250 kg as sent. Every formula result is impossible at that weight.") { _, _, expect, _ in
            edit(&expect) { $0 = ["weightKg": 250.0, "resistanceOhm": 512] }
        },
        "ah100-refused-without-end": Correction(reason: "Marked: register once per connection, then stop.") { step, _, expect, _ in
            if step == 5 { expect = ["finished": true] }
            if step == 6 { expect = [:] }
        },
        "ah100-bad-dates": Correction(reason: "Marked: no moment for a live weigh-in, no report of a stored one.") { step, _, expect, _ in
            if step == 3 { expect["measurements"] = nil; expect["save"] = nil } else { edit(&expect) { $0["timestamp"] = nil } }
        },
        "history-broken-record": Correction(reason: "Marked: ask for the record behind the broken one.") { step, _, expect, session in
            // Each record comes in two frames, so there is something to answer only at the second.
            if step % 2 == 1, var write = (session["should"] as? Object)?["everyStepWrites"] as? Object {
                write["do"] = "write"
                write["service"] = "181B"
                expect["commands"] = [write]
            }
        },
        "no-manager-answer": ownManagerId,
        "empty-manager-answer": ownManagerId,
        "no-manager-characteristic": ownManagerId,
        "frame-checksum": Correction(reason: "Marked: the standard checksum, given as standardBytes.") { _, _, _, _ in },
    ]

    func testEveryMarkedCaseHasACorrection() throws {
        let sessions = try XCTUnwrap(Self.vectors()["sessions"] as? [Object])
        XCTAssertEqual(sessions.count, 89)
        let ids = Set(sessions.compactMap { $0["id"] as? String })
        XCTAssertTrue(ids.isSuperset(of: Self.corrections.keys))
        for session in sessions where session["suspect"] as? Bool == true {
            XCTAssertNotNil(Self.corrections[session["id"] as! String], "\(session["id"]!)")
        }
    }

    // MARK: Sessions

    func testSessions() throws {
        var steps = 0
        for session in try XCTUnwrap(Self.vectors()["sessions"] as? [Object]) {
            steps += try replay(session)
        }
        XCTAssertGreaterThan(steps, 500)
    }

    private func replay(_ session: Object) throws -> Int {
        let id = session["id"] as! String
        var driver = try XCTUnwrap(Self.driver(session), id)
        if let ad = session["prepare"] as? Object { driver.prepare(advertisement: Self.advertisement(ad)) }
        let user = session["user"] as! Object
        var context = ScaleGattContext(
            user: ScaleUser(age: user["age"] as! Int, male: user["male"] as! Bool, heightCm: Self.number(user["heightCm"])!),
            characteristics: Set(session["characteristics"] as! [String]), saved: session["saved"] as! [String: String])
        // The recordings are of an app that did not ask before it stored a profile.
        if driver is QNDriver { context.saved[ScaleCatalogEntry.allowProfileKey] = "true" }
        let steps = session["steps"] as! [Object]
        for (index, step) in steps.enumerated() {
            context.now = Self.date(step["now"])!
            let out: ScaleGattOutput
            switch step["event"] as! String {
            case "connected": out = driver.connected(context)
            case "timer": out = driver.timerFired(context)
            default: out = driver.received(characteristic: step["characteristic"] as! String, bytes: ScaleBytes.hex(step["bytes"] as! String), context)
            }
            var expect = step["expect"] as? Object ?? [:]
            Self.corrections[id]?.apply(index, index == steps.count - 1, &expect, session)
            compare(out, expect, "\(id) step \(index)")
            context.saved.merge(out.save) { $1 }
        }
        return steps.count
    }

    private func compare(_ out: ScaleGattOutput, _ expect: Object, _ at: String) {
        compareCommands(out.commands, expect, at)
        let measurements = expect["measurements"] as? [Object] ?? []
        XCTAssertEqual(out.measurements.count, measurements.count, at)
        for (got, want) in zip(out.measurements, measurements) { compare(got, want, at) }
        compare(out.liveKg, Self.number(expect["liveKg"]), 0.0001, "liveKg", at)
        compare(out.wakeAfter, Self.number(expect["wakeAfter"]), 0.0001, "wakeAfter", at)
        XCTAssertEqual(out.finished, expect["finished"] as? Bool ?? false, at)
        let save = expect["save"] as? [String: String] ?? [:]
        XCTAssertEqual(Set(out.save.keys), Set(save.keys), at)
        for (key, want) in save { XCTAssertEqual(out.save[key], want, at) }
    }

    private func compareCommands(_ got: [ScaleGattCommand], _ expect: Object, _ at: String) {
        let anyManagerId = expect["anyManagerId"] as? Bool == true
        func write(_ service: String, _ characteristic: String, _ bytes: [UInt8]) -> (place: String, text: String) {
            var bytes = bytes
            if anyManagerId, characteristic == HuaweiWspPlace.profile.rawValue {
                // Counter mode keeps positions: 16 bytes of start block, then the 30 bytes in doubt, then the rest.
                let start = Int(bytes[2] & 0x0F) * 15
                for i in 3..<(bytes.count - 2) where (16..<46).contains(start + i - 3) {
                    bytes[i] = 0
                    bytes.replaceSubrange((bytes.count - 2)..., with: [0, 0])
                }
            }
            return ("\(service) \(characteristic)", HexText.upper(bytes))
        }
        let writes: [(place: String, text: String)] = got.compactMap {
            guard case .write(let service, let characteristic, let bytes, let answer) = $0 else { return nil }
            XCTAssertTrue(answer, at)
            return write(service, characteristic, bytes)
        }
        let wanted = expect["commands"] as? [Object] ?? []
        let wantedWrites = wanted.filter { $0["do"] as? String == "write" }.map {
            write($0["service"] as! String, $0["characteristic"] as! String, ScaleBytes.hex(($0["standardBytes"] ?? $0["bytes"]) as! String))
        }
        // The order counts among the messages to one characteristic.
        XCTAssertEqual(Dictionary(grouping: writes, by: \.place).mapValues { $0.map(\.text) },
                       Dictionary(grouping: wantedWrites, by: \.place).mapValues { $0.map(\.text) }, at)
        let subscriptions: [String] = got.compactMap { if case .subscribe(let s, let c) = $0 { "\(s) \(c)" } else { nil } }
        XCTAssertEqual(subscriptions.sorted(), wanted.filter { $0["do"] as? String == "subscribe" }
            .map { "\($0["service"]!) \($0["characteristic"]!)" }.sorted(), at)
        XCTAssertEqual(got.count, writes.count + subscriptions.count, at)
        if let firstWrite = got.firstIndex(where: { if case .write = $0 { true } else { false } }) {
            XCTAssertEqual(firstWrite, subscriptions.count, "subscriptions come first, \(at)")
        }
    }

    private func compare(_ got: ScaleMeasurement, _ want: Object, _ at: String) {
        compare(got.weightKg, Self.number(want["weightKg"]), 0.0001, "weight", at)
        compare(got.resistanceOhm, Self.number(want["resistanceOhm"]), 0.001, "resistance", at)
        XCTAssertEqual(got.heartRate, want["heartRate"] as? Int, at)
        compare(got.bodyFatPercent, Self.number(want["bodyFatPercent"]), 0.001, "fat", at)
        compare(got.waterPercent, Self.number(want["waterPercent"]), 0.001, "water", at)
        compare(got.musclePercent, Self.number(want["musclePercent"]), 0.001, "muscle", at)
        compare(got.boneKg, Self.number(want["boneKg"]), 0.001, "bone", at)
        compare(got.basalMetabolismKcal, Self.number(want["basalMetabolismKcal"]), 0, "metabolism", at)
        compare(got.fatFreeMassKg, Self.number(want["fatFreeMassKg"]), 0.001, "fat-free", at)
        compare(got.visceralFat, Self.number(want["visceralFat"]), 0, "visceral", at)
        XCTAssertEqual(got.timestamp, Self.date(want["timestamp"]), at)
    }

    private func compare(_ got: Double?, _ want: Double?, _ accuracy: Double, _ name: String, _ at: String) {
        guard let got, let want else { return XCTAssertEqual(got, want, "\(name), \(at)") }
        XCTAssertEqual(got, want, accuracy: accuracy, "\(name), \(at)")
    }

    // MARK: Recognising

    func testMatching() throws {
        let cases = try XCTUnwrap(Self.vectors()["matching"] as? [Object])
        XCTAssertEqual(cases.count, 50)
        for one in cases {
            let ad = Self.advertisement(one["advertisement"] as! Object)
            let want = (one["should"] ?? one["claimedBy"]) as! [String]
            XCTAssertEqual(Self.allDrivers.filter { $0.matches(ad) }.map(\.id).sorted(), want.sorted(), "\(ad)")
        }
    }

    // MARK: Keys and ciphers

    func testPrimitives() throws {
        let primitives = try XCTUnwrap(Self.vectors()["primitives"] as? [String: [String: String]])
        let old = primitives["huaweiOld"]!, wsp = primitives["huaweiWsp"]!, eufy = primitives["eufyP2"]!, crc = primitives["crc"]!
        func hex(_ text: String?) -> [UInt8] { ScaleBytes.hex(text!) }

        let cipher = HuaweiAHCipher(address: HuaweiSaved.address(old["address"])!, slot: 1)!
        XCTAssertEqual(cipher.token, hex(old["token"]))
        XCTAssertEqual(cipher.key, hex(old["aesKey"]))
        let other = HuaweiAHCipher(address: HuaweiSaved.address("02:4F:6A:91:D3:E8")!, slot: 3)!
        XCTAssertEqual(other.token, hex(old["tokenSlot3"]))
        XCTAssertEqual(other.key, hex(old["aesKeySlot3OtherAddress"]))

        let keys = HuaweiWspKeys(saved: [HuaweiKeys.cak: wsp["cak"]!, HuaweiKeys.c1: wsp["c1"]!, HuaweiKeys.c2: wsp["c2"]!])!
        let challenge = hex(wsp["scaleChallenge"]), nonce = hex(wsp["ourNonce"])
        XCTAssertEqual(keys.ourProof(challenge: challenge, nonce: nonce), hex(wsp["ourProof"]))
        XCTAssertEqual(keys.scaleProof(challenge: challenge, nonce: nonce), hex(wsp["scaleProof"]))
        let root = keys.rootKey(address: HuaweiSaved.address(wsp["address"])!)
        XCTAssertEqual(root, hex(wsp["rootKey"]))
        XCTAssertEqual(HuaweiWspCipher(key: root)!.seal(hex(wsp["workKey"]), iv: hex(wsp["workKeyIV"])),
                       hex(wsp["workKeyIV"]) + hex(wsp["workKeyCiphertext"]))

        XCTAssertEqual(EufyP2Cipher.key(address: eufy["address"]!), hex(eufy["aesKey"]))
        let p2 = EufyP2Cipher(address: eufy["address"]!)!
        XCTAssertEqual(p2.seal(Array(eufy["clientId"]!.utf8)), Array(eufy["clientIdBase64"]!.utf8))
        let answer = Array("\(eufy["clientId"]!)_\(eufy["deviceId"]!)".utf8)
        XCTAssertEqual(p2.seal(answer), Array(eufy["answerBase64"]!.utf8))
        XCTAssertEqual(p2.open(Array(eufy["answerBase64"]!.utf8)), answer)

        XCTAssertEqual(CRC16.modbus(hex("bd040000")), 0x8965)
        XCTAssertEqual(CRC16.xmodem(hex("db03000000")), 0x40C1)
        XCTAssertEqual(crc, ["modbusOf_bd040000": "8965", "xmodemOf_db0300_plus_0000": "40c1"])
    }

    // MARK: Formulas

    func testQNFormulas() throws {
        let formulas = try XCTUnwrap(Self.vectors()["formulas"] as? Object)
        for row in formulas["qnClassicAndUniversal"] as! [Object] {
            let weight = Self.number(row["weightKg"])!
            var got = ScaleMeasurement(weightKg: weight)
            let user = ScaleUser(age: row["age"] as! Int, male: row["male"] as! Bool, heightCm: Self.number(row["heightCm"])!)
            QNFormulas.addBody(to: &got, weightKg: weight, user: user, input: Float(Self.number(row["formulaOhm"])!))
            compare(got, row, "classic \(row)")
        }
        var changed = 0
        for row in formulas["qnRenpho"] as! [Object] {
            let weight = Self.number(row["weightKg"])!, fat = Self.number(row["scaleFatPercent"])!
            var got = ScaleMeasurement(weightKg: weight)
            QNFormulas.addRenphoBody(to: &got, weightKg: weight, user: ScaleUser(age: 40, male: row["male"] as! Bool, heightCm: 170), fatPercent: fat)
            var want = row
            want["bodyFatPercent"] = fat
            if !(3...75).contains(fat) {
                // Decision: impossible fat (0.1 % and 99.9 %) stays empty, and with it all that is made from it.
                for key in Self.composition { want[key] = nil }
                changed += 1
            } else if weight == 180 {
                // Decision: never clamped. The record held lean mass at 110 kg, bone at 7 kg and metabolism at 2500 kcal.
                want["boneKg"] = nil
                want["basalMetabolismKcal"] = nil
                changed += 1
            }
            compare(got, want, "renpho \(row)")
        }
        XCTAssertEqual(changed, 3)
    }

    func testAH100ProfileMessage() throws {
        let formulas = try XCTUnwrap(Self.vectors()["formulas"] as? Object)
        let token = ScaleBytes.hex("11223344551001")
        for row in formulas["huaweiOldProfileMessage"] as! [Object] {
            let text = row["savedLastWeightKg"] as! String
            let user = ScaleUser(age: row["age"] as! Int, male: row["male"] as! Bool, heightCm: Self.number(row["heightCm"])!)
            let weight = HuaweiAHProfile.tenthsKg(session: nil, saved: HuaweiSaved.lastWeightKg([HuaweiKeys.lastWeight: text]), heightCm: user.heightCm)
            XCTAssertEqual(HuaweiAHProfile.body(token: token, user: user, tenthsKg: weight), ScaleBytes.hex(row["body"] as! String), "\(row)")
        }
    }

    /// `formulas.huaweiScale3` is the coefficient table that the decisions rule out ("another project fitted it"), so
    /// its 22 rows have nothing to be compared with. This only keeps them from being forgotten.
    func testScale3TableIsLeftOutOnPurpose() throws {
        let formulas = try XCTUnwrap(Self.vectors()["formulas"] as? Object)
        XCTAssertEqual((formulas["huaweiScale3"] as? [Object])?.count, 22)
        XCTAssertEqual(formulas.count, 4)
    }

    // MARK: Reading the file

    static let allDrivers: [any ScaleGattDriver] = [
        HuaweiAH100Driver(), HuaweiCH100Driver(), HuaweiScale3Driver(), HuaweiScale3ProDriver(), HuaweiScale2ProDriver(),
        HonorScale2Driver(), HuaweiHagridGenericDriver(), EufyP2Driver(), QNDriver(),
    ]

    static func driver(_ session: Object) -> (any ScaleGattDriver)? {
        let values = session["random"] as? [String: String] ?? [:]
        let options = session["options"] as? [String: Bool] ?? [:]
        func bytes(_ key: String) -> [UInt8] { ScaleBytes.hex(values[key] ?? "") }
        let random = HuaweiWspRandom(ourNonce: bytes("ourNonce"), workKey: bytes("workKey"), workKeyIV: bytes("workKeyIV"),
                                     profileIV: bytes("profileIV"), managerId: "aura0123456789abcdef")
        switch session["driver"] as! String {
        case "huawei-ah100": return HuaweiAH100Driver()
        case "huawei-ch100": return HuaweiCH100Driver()
        case "huawei-scale-3": return HuaweiScale3Driver(random: random)
        case "huawei-scale-3-pro": return HuaweiScale3ProDriver(random: random)
        case "huawei-scale-2-pro": return HuaweiScale2ProDriver(random: random)
        case "honor-scale-2": return HonorScale2Driver(random: random)
        case "huawei-hagrid-wsp": return HuaweiHagridGenericDriver(random: random)
        case "eufy-p2": return EufyP2Driver(clientId: values["clientId"])
        case "qn": return QNDriver(displayInPounds: options["displayInPounds"] ?? false, athlete: options["athlete"] ?? false)
        default: return nil
        }
    }

    static func advertisement(_ object: Object) -> ScaleAdvertisement {
        let maker = object["manufacturerData"] as? [String: String] ?? [:]
        return ScaleAdvertisement(
            name: object["name"] as? String ?? "",
            manufacturerData: Dictionary(uniqueKeysWithValues: maker.map { (UInt16($0.key, radix: 16)!, ScaleBytes.hex($0.value)) }),
            serviceData: (object["serviceData"] as? [String: String] ?? [:]).mapValues(ScaleBytes.hex),
            serviceUUIDs: object["serviceUUIDs"] as? [String] ?? [])
    }

    static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    static func date(_ value: Any?) -> Date? { (value as? String).flatMap { ISO8601DateFormatter().date(from: $0) } }
}
