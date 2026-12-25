import XCTest
@testable import ScaleProtocol

/// Replays every case of `4-picooc-omron.vectors.json`.
///
/// Where the decisions page overrides a recorded result, `overrides` holds the change and its reason.
final class PicoocGroupVectorTests: XCTestCase {
    typealias Object = [String: Any]

    // MARK: Decisions that win over the recorded result

    private struct Override {
        let reason: String
        let change: (inout Object) -> Void
    }

    private static func inReading(_ change: @escaping (inout Object) -> Void) -> (inout Object) -> Void {
        { expect in
            var readings = expect["readings"] as! [Object]
            change(&readings[0])
            expect["readings"] = readings
        }
    }

    /// Case id and step number.
    private static var overrides: [String: Override] { [
        "picooc/scale-composition-fat-3.0#2": Override(reason: "Decision 1: 85.0 % water was sent, and nothing is clamped to 80.",
                                                       change: inReading { $0["waterPercent"] = 85.0 }),
        "picooc/scale-composition-fat-75.0#2": Override(reason: "Decision 1: 11 kg of bone was sent, clamped to 10. Above 6 kg it stays empty.",
                                                        change: inReading { $0["boneKg"] = nil }),
        "picooc/impedance-100.0#2": Override(reason: "Shared estimate: below 200 ohm the resistance is not a body's, weight only.",
                                             change: inReading { $0["resistanceOhm"] = nil }),
        "picooc/no-height#2": Override(reason: "Decision 2: height unknown, weight only.",
                                       change: inReading { $0["resistanceOhm"] = nil }),
        "hume-dara2/height-zero#1": Override(reason: "Decision 2: height unknown, weight only.",
                                             change: inReading { $0["resistanceOhm"] = nil }),
        "ihealth-hs2s/new-user-number#0": Override(reason: "iHealth user id: a new wearer gets the new letters, saved beside the number.",
                                                   change: saveNewName),
        "ihealth-hs2s/bad-user-number#0": Override(reason: "iHealth user id: a new wearer gets the new letters, saved beside the number.",
                                                   change: saveNewName),
        "ihealth-hs2s/new-user-number#1": Override(reason: "iHealth user id: a new wearer gets the new letters.",
                                                   change: useNewName),
    ] }

    private static func saveNewName(_ expect: inout Object) {
        var save = expect["save"] as! Object
        save["hs2s_user_name"] = "AuraScale"
        expect["save"] = save
    }

    /// Puts the new nine letters into the recorded frame, sums it again and cuts it as before.
    private static func useNewName(_ expect: inout Object) {
        var commands = expect["commands"] as! [Object]
        var frame = commands.flatMap { ScaleBytes.hex($0["bytes"] as! String) }
        frame.replaceSubrange(6..<15, with: Array("AuraScale".utf8))
        frame[frame.count - 1] = frame[2..<(frame.count - 1)].reduce(0, &+)
        var start = 0
        for index in commands.indices {
            let size = (commands[index]["bytes"] as! String).count / 2
            commands[index]["bytes"] = Self.hex(Array(frame[start..<(start + size)]))
            start += size
        }
        expect["commands"] = commands
    }

    private var usedOverrides: Set<String> = []

    // MARK: Data

    private var tolerance: Object = [:]

    private func cases(_ kind: String) throws -> [Object] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "4-picooc-omron.vectors", withExtension: "json", subdirectory: "Vectors"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Object)
        tolerance = file["tolerance"] as! Object
        return (file["cases"] as! [Object]).filter { $0["kind"] as? String == kind }
    }

    private func user(_ object: Any?) -> ScaleUser {
        let user = object as! Object
        return ScaleUser(age: user["age"] as! Int, male: user["male"] as! Bool, heightCm: (user["heightCm"] as! NSNumber).doubleValue)
    }

    private func advertisement(_ object: Any?) -> ScaleAdvertisement {
        let ad = object as! Object
        return ScaleAdvertisement(name: ad["name"] as? String ?? "", serviceUUIDs: ad["serviceUUIDs"] as? [String] ?? [])
    }

    private func driver(_ test: Object) -> any ScaleGattDriver {
        let zone = TimeZone(identifier: test["timeZone"] as? String ?? "UTC")!
        let random = test["random"] as? Object ?? [:]
        switch test["driver"] as! String {
        case "picooc": return PicoocDriver()
        case "hume-dara2": return HumeDara2Driver()
        case "fittrack-dara": return FitTrackDaraDriver(timeZone: zone)
        case "ihealth-hs2s":
            return IHealthHs2sDriver(challenge: (random["challenge"] as? String).map(ScaleBytes.hex),
                                     userNumber: (random["userNumber"] as? String).flatMap(Int.init))
        case "omron-wlc":
            return OmronWlcDriver(newKey: (random["pairingKey"] as? String).map(ScaleBytes.hex), timeZone: zone)
        default: fatalError("unknown driver")
        }
    }

    // MARK: Tests

    func testMatches() throws {
        let tests = try cases("match")
        XCTAssertEqual(tests.count, 5)
        for test in tests {
            XCTAssertEqual(driver(test).displayName, test["displayName"] as? String)
            for row in test["rows"] as! [Object] {
                let ad = advertisement(row["advertisement"])
                var driver = self.driver(test)
                XCTAssertEqual(driver.matches(ad), row["expect"] as! Bool, "\(test["id"]!) \(ad)")
                driver.prepare(advertisement: ad)
                XCTAssertEqual(driver.id, test["driverId"] as? String ?? driver.id)
                if let name = row["displayNameWhenKnown"] as? String { XCTAssertEqual(driver.displayName, name) }
                let model = (driver as? OmronWlcDriver)?.model
                XCTAssertEqual(model?.recordSize, row["recordBytes"] as? Int)
                XCTAssertEqual(model?.visceralStep, (row["visceralStep"] as? NSNumber)?.doubleValue)
            }
        }
    }

    func testSessions() throws {
        let tests = try cases("session")
        XCTAssertGreaterThan(tests.count, 100)
        for test in tests { replay(test) }
        XCTAssertEqual(usedOverrides, Set(Self.overrides.keys), "an override names no case")
    }

    private func replay(_ test: Object) {
        let id = test["id"] as! String
        var driver = self.driver(test)
        var saved = test["saved"] as? [String: String] ?? [:]
        for (number, step) in (test["steps"] as! [Object]).enumerated() {
            let key = "\(id)#\(number)"
            let context = ScaleGattContext(user: user(test["user"]),
                                           now: Date(timeIntervalSince1970: (step["at"] as! NSNumber).doubleValue),
                                           characteristics: Set(test["characteristics"] as? [String] ?? []), saved: saved)
            let output: ScaleGattOutput
            switch step["event"] as! String {
            case "prepare":
                driver.prepare(advertisement: advertisement(step["advertisement"]))
                output = ScaleGattOutput()
            case "connected": output = driver.connected(context)
            case "received":
                output = driver.received(characteristic: step["characteristic"] as! String,
                                         bytes: ScaleBytes.hex(step["bytes"] as! String), context)
            case "timer": output = driver.timerFired(context)
            case "disconnected": output = driver.disconnected(context)
            default: return XCTFail("unknown event in \(key)")
            }
            var expect = (step["suspect"] as? Bool == true ? step["correct"] : step["expect"]) as! Object
            if let override = Self.overrides[key] {
                usedOverrides.insert(key)
                override.change(&expect)
            }
            if let readings = expect["readings"] as? [Object] {
                expect["readings"] = readings.map { correctedEstimate($0, male: context.user.male) }
            }
            check(output, expect, key, anyOrder: step["anyCommandOrder"] as? Bool == true)
            saved.merge(output.save) { $1 }
        }
    }

    func testMemorySessions() throws {
        let tests = try cases("memory-session")
        XCTAssertGreaterThan(tests.count, 10)
        for test in tests {
            let id = test["id"] as! String
            var memory: [Int: UInt8] = [:]
            for (address, bytes) in test["memory"] as! [String: String] {
                for (offset, byte) in ScaleBytes.hex(bytes).enumerated() { memory[Int(address, radix: 16)! + offset] = byte }
            }
            let run = OmronWlcFakeScale(memory: memory).run(
                driver(test) as! OmronWlcDriver, advertisement: advertisement(test["advertisement"]),
                user: user(test["user"]), now: Date(timeIntervalSince1970: (test["at"] as! NSNumber).doubleValue),
                saved: test["saved"] as? [String: String] ?? [:])
            var expect = (test["suspect"] as? Bool == true ? test["correct"] : test["expect"]) as! Object
            XCTAssertEqual(run.requests.map(Self.hex), expect["requests"] as! [String], id)
            expect["requests"] = nil
            var output = run.total
            output.commands = []
            output.wakeAfter = nil
            check(output, expect, id, anyOrder: false)
        }
    }

    func testFormulas() throws {
        let tests = Dictionary(uniqueKeysWithValues: try cases("formula").map { ($0["id"] as! String, $0["rows"] as! [Object]) })
        XCTAssertEqual(Set(tests.keys), ["shared/impedance-composition", "picooc/profile-message", "omron-wlc/record",
                                         "ihealth-hs2s/visceral-grade-and-metabolism", "ihealth-hs2s/xxtea", "ihealth-hs2s/session-key"])
        for row in tests["shared/impedance-composition"]! {
            let weight = (row["weightKg"] as! NSNumber).doubleValue, ohm = (row["ohm"] as! NSNumber).doubleValue
            let expect = correctedEstimate(row["expect"] as! Object, male: user(row["user"]).male)
            let estimate = StandardImpedance.reading(weightKg: weight, ohm: ohm, user: user(row["user"]))
            if BodyLimits.fatPercent.contains((expect["bodyFatPercent"] as! NSNumber).doubleValue) {
                check(estimate ?? ScaleMeasurement(weightKg: 0), expect, "estimate \(row)")
            } else {
                // Decision 1: these rows show the raw maths, and an impossible body fat empties the whole estimate.
                XCTAssertNil(estimate)
            }
        }
        for row in tests["picooc/profile-message"]! {
            XCTAssertEqual(Self.hex(PicoocDriver.profile(user(row["user"]))), row["expectBytes"] as! String)
        }
        for row in tests["ihealth-hs2s/xxtea"]! {
            let plain = ScaleBytes.hex(row["plain"] as! String), key = ScaleBytes.hex(row["key"] as! String)
            let cipher = IHealthHs2sCipher.encrypt(plain, key: key)
            XCTAssertEqual(Self.hex(cipher), row["expectCipher"] as! String)
            XCTAssertEqual(IHealthHs2sCipher.decrypt(cipher, key: key), plain)
        }
        for row in tests["ihealth-hs2s/session-key"]! {
            let model: IHealthHs2sModel = row["model"] as! String == "HS2S" ? .hs2s : .hs2sPro
            let key = model.sessionKey(seed: ScaleBytes.hex(row["seed"] as! String), ownerKey: nil)
            XCTAssertEqual(key.map(Self.hex), row["expectSessionKey"] as? String)
        }
        for row in tests["ihealth-hs2s/visceral-grade-and-metabolism"]! {
            let weight = (row["weightKg"] as! NSNumber).doubleValue, fat = (row["fatPercent"] as! NSNumber).doubleValue
            let height = (row["heightCm"] as! NSNumber).intValue, expect = row["expect"] as! Object
            let grade = IHealthHs2sRecord.visceralGrade(weightKg: weight, fatPercent: fat, heightCm: height)
            let raw = 0.142 * weight * (100 - fat) / 100 - 11.218 + 0.433 * weight / pow(Double(height) / 100, 2)
            if raw < 0.49 || raw > 59.51 {
                XCTAssertNil(grade, "Decision 1: a grade out of range stays empty, it is not clamped. \(row)")
            } else {
                XCTAssertEqual(grade, expect["grade"] as? Int, "\(row)")
            }
            XCTAssertEqual(IHealthHs2sRecord.restingEnergy(weightKg: weight, fatPercent: fat),
                           (expect["kcal"] as! NSNumber).doubleValue, accuracy: 0.01)
        }
        for row in tests["omron-wlc/record"]! {
            let model = try XCTUnwrap(OmronWlcModel(advertisedName: row["model"] as! String))
            var expect = row["expect"] as! Object
            expect["timestamp"] = expect["timestampUTC"]
            expect["timestampUTC"] = nil
            let record = OmronWlcRecord.decode(ScaleBytes.hex(row["record"] as! String), model: model, timeZone: TimeZone(identifier: "UTC")!)
            check(try XCTUnwrap(record), expect, "record \(row)")
        }
    }

    // MARK: Comparing

    private func check(_ output: ScaleGattOutput, _ expect: Object, _ key: String, anyOrder: Bool) {
        let known: Set = ["commands", "readings", "liveKg", "wakeAfter", "save", "finished"]
        XCTAssertTrue(known.isSuperset(of: expect.keys), key)
        var commands = output.commands.map(Self.text)
        var expected = (expect["commands"] as? [Object] ?? []).map(Self.text)
        if anyOrder { commands.sort(); expected.sort() }
        XCTAssertEqual(commands, expected, key)
        same(output.liveKg, expect["liveKg"], "liveKg", key)
        same(output.wakeAfter, expect["wakeAfter"], "wakeAfter", key)
        XCTAssertEqual(output.finished, expect["finished"] as? Bool ?? false, key)
        checkSave(output.save, expect["save"] as? [String: String] ?? [:], key)
        let readings = expect["readings"] as? [Object] ?? []
        guard output.measurements.count == readings.count else {
            return XCTFail("\(key): \(output.measurements.count) readings, not \(readings.count)")
        }
        for (reading, expected) in zip(output.measurements, readings) { check(reading, expected, key) }
    }

    private func checkSave(_ save: [String: String], _ expect: [String: String], _ key: String) {
        var save = save
        // The description allows this key wherever the vectors do not name it.
        if expect["newestRecordSlot"] == nil { save["newestRecordSlot"] = nil }
        XCTAssertEqual(Set(save.keys), Set(expect.keys), key)
        for (name, value) in expect {
            guard ["slotPreviews", "newestRecordTime", "hs2s_last_weight"].contains(name) else {
                XCTAssertEqual(save[name], value, "\(key) \(name)")
                continue
            }
            let numbers = { (text: String) in text.split(whereSeparator: { ";,".contains($0) }).map { Double($0) ?? .nan } }
            let actual = numbers(save[name] ?? "?"), wanted = numbers(value)
            XCTAssertEqual(actual.count, wanted.count, "\(key) \(name)")
            for (a, b) in zip(actual, wanted) { XCTAssertEqual(a, b, accuracy: 1e-6, "\(key) \(name)") }
        }
    }

    private func check(_ reading: ScaleMeasurement, _ expect: Object, _ key: String) {
        let fields: [String: Double?] = [
            "weightKg": reading.weightKg, "resistanceOhm": reading.resistanceOhm, "heartRate": reading.heartRate.map(Double.init),
            "bodyFatPercent": reading.bodyFatPercent, "waterPercent": reading.waterPercent, "musclePercent": reading.musclePercent,
            "boneKg": reading.boneKg, "basalMetabolismKcal": reading.basalMetabolismKcal, "fatFreeMassKg": reading.fatFreeMassKg,
            "visceralFat": reading.visceralFat, "timestamp": reading.timestamp?.timeIntervalSince1970,
        ]
        XCTAssertTrue(Set(fields.keys).isSuperset(of: expect.keys), key)
        for (name, value) in fields { same(value, expect[name], name, key) }
    }

    private func same(_ actual: Double?, _ expected: Any?, _ field: String, _ key: String) {
        let expected = (expected as? NSNumber)?.doubleValue
        guard let actual, let expected else {
            return XCTAssertEqual(actual, expected, "\(key) \(field)")
        }
        let allowed = (tolerance[field] ?? tolerance["other"]) as! NSNumber
        XCTAssertEqual(actual, expected, accuracy: allowed.doubleValue, "\(key) \(field)")
    }

    private static func text(_ command: Object) -> String {
        let place = "\(command["service"]!)/\(command["characteristic"]!)"
        return command["do"] as! String == "write"
            ? "write \(place) \(command["bytes"]!) \(command["withResponse"] as! Bool)" : "\(command["do"]!) \(place)"
    }

    private static func text(_ command: ScaleGattCommand) -> String {
        switch command {
        case .subscribe(let service, let characteristic): return "subscribe \(service)/\(characteristic)"
        case .read(let service, let characteristic): return "read \(service)/\(characteristic)"
        case .write(let service, let characteristic, let bytes, let withResponse):
            return "write \(service)/\(characteristic) \(hex(bytes)) \(withResponse)"
        case .disconnect: return "disconnect"
        }
    }

    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}

/// Answers an `OmronWlcDriver` from a memory that is FF wherever nothing is set.
struct OmronWlcFakeScale {
    var memory: [Int: UInt8]
    static let keyChannel = "B305B680-AEE7-11E1-A730-0002A5D5C51B"

    /// Every request after the unlock, and all outputs merged into one.
    func run(_ driver: OmronWlcDriver, advertisement: ScaleAdvertisement, user: ScaleUser, now: Date,
             saved: [String: String]) -> (requests: [[UInt8]], total: ScaleGattOutput) {
        var driver = driver, total = ScaleGattOutput(), requests: [[UInt8]] = []
        let context = ScaleGattContext(user: user, now: now, characteristics: [Self.keyChannel], saved: saved)
        driver.prepare(advertisement: advertisement)
        _ = driver.connected(context)
        var output = driver.received(characteristic: Self.keyChannel, bytes: [0x81, 0x00], context)
        while requests.count < 100 {
            total.commands += output.commands
            total.measurements += output.measurements
            total.save.merge(output.save) { $1 }
            total.finished = total.finished || output.finished
            guard case .write(_, _, let request, _)? = output.commands.last, request.count == 8 else { break }
            requests.append(request)
            let answer = self.answer(request)
            for start in stride(from: 0, to: answer.count, by: 16) {
                output = driver.received(characteristic: OmronWlcDriver.receiveChannels[start / 16],
                                         bytes: Array(answer[start..<min(start + 16, answer.count)]), context)
            }
        }
        return (requests, total)
    }

    func answer(_ request: [UInt8]) -> [UInt8] {
        let address = Int(request[3]) << 8 | Int(request[4])
        let data = request[1] == 0x01 ? (0..<Int(request[5])).map { memory[address + $0] ?? 0xFF } : []
        let content = [UInt8(8 + data.count), request[1] | 0x80, request[2], request[3], request[4], UInt8(data.count)] + data + [0]
        return content + [content.reduce(0, ^)]
    }
}
