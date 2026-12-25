import XCTest
@testable import ScaleProtocol

/// Replays every case of the group's test data. The corrected result ("better") counts where there is one,
/// and the decisions page above both: those cases are listed here with the reason.
final class MiRenphoVectorTests: XCTestCase {
    typealias Object = [String: Any]

    private static let noVisceral = "a level that is negative or zero before the maker's limit stays empty, not 1"
    private static let noFat = "body fat outside 3 to 75 % before the maker's limit: nothing derived from it is kept"

    private static let noMuscle = "a muscle share above 100 % before the maker's limit stays empty, not 60"

    private static let atLimit = "the maker's limit was recorded: a value beyond it stays empty"
    private static let noBody = "a resistance outside 200 to 1500 ohm is not a body's"

    /// Formula cases, by family and person: keys that must be empty; nil means the whole composition.
    private static let formulaDecisions: [String: (empty: [String]?, reason: String)] = [
        "mi-default/p12": (["visceralFat"], noVisceral),
        "1byone-classic/p12": (["visceralFat"], noVisceral),
        "1byone-new/p12": (["visceralFat"], noVisceral),
        "mi-default/e07-toddler": (["visceralFat", "musclePercent"], atLimit),
        "renpho-es26bb/e07-toddler": (["boneKg"], atLimit),
        "1byone-classic/e04-short-very-heavy": (nil, atLimit),
        "1byone-classic/e05-low-resistance": (nil, noBody),
        "1byone-classic/e09-very-low-resistance": (nil, noBody),
        "1byone-classic/e07-toddler": (["visceralFat"], noVisceral),
        "1byone-new/e07-toddler": (["visceralFat"], noVisceral),
        "mi-default/e05-low-resistance": (["musclePercent"], noMuscle),
        "mi-default/e09-very-low-resistance": (["musclePercent"], noMuscle),
        "renpho-es26bb/e01-very-lean": (nil, noFat),
        "1byone-classic/e01-very-lean": (nil, noFat),
        "renpho-es26bb/e04-short-very-heavy": (nil, noFat),
        "renpho-es26bb/e08-child": (nil, noFat),
        "1byone-classic/e08-child": (nil, noFat),
    ]

    /// Session steps, by case and step number: the keys of the expected result that change.
    private static var sessionDecisions: [String: (step: Int, change: Object, reason: String)] { [
        "weightgurus/pairing-reclaims-own-slot": (4, [
            "commands": ["0301" + "4e6f6f70" + String(repeating: "20", count: 14), "511701012944d700", "02c14bc01f", "22"].map {
                ["do": "write", "service": "0D005750-C36B-11E3-9C1A-0800200C9A66", "characteristic": "8A81", "hex": $0, "withResponse": true] as Object
            },
            "saves": ["weightgurus/slot": "1"],
        ], "a slot is taken over only by its saved number, never by its name: slot 6 may be a family member's"),
        "weightgurus/composition-negative-and-exponents": (2, [
            "readings": [["weightKg": 94.74, "timestamp": 1_794_904_000.0] as Object],
        ], "a body fat of -0.5 % and a visceral level of 250 stay empty"),
        "mi/weight-only-history": (3, [
            "readings": [["weightKg": 177.6 * 0.45359237, "timestamp": 1_778_396_520.0] as Object],
        ], "a pound is 0.45359237 kg"),
        "1byone-classic/low-resistance": (1, [
            "readings": [["weightKg": 63.8] as Object],
        ], noBody),
    ] }

    private static func load() throws -> Object {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "2-mi-renpho.vectors", withExtension: "json", subdirectory: "Vectors"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Object)
    }

    private static func user(_ o: Object) throws -> ScaleUser {
        ScaleUser(age: try XCTUnwrap(o["age"] as? Int), male: try XCTUnwrap(o["male"] as? Bool),
                  heightCm: try XCTUnwrap(o["heightCm"] as? Double))
    }

    static func driver(_ id: String, zone: TimeZone, slotName: String = "Aura", account: Int? = nil) throws -> any ScaleGattDriver {
        switch id {
        case "mi-scale": MiScaleDriver(zone: zone)
        case "renpho-es-wbe28": RenphoESWBE28Driver(zone: zone)
        case "renpho-es26bb": RenphoES26BBDriver()
        case "1byone-classic": OneByoneDriver(zone: zone)
        case "eufy-c1-p1-a1": EufyC1P1A1Driver(zone: zone)
        case "1byone-new": OneByoneNewDriver()
        case "soehnle": SoehnleDriver(zone: zone)
        case "weightgurus-a3": WeightGurusA3Driver(zone: zone, slotName: slotName, accountNumber: account)
        default: throw CocoaError(.featureUnsupported)
        }
    }

    func testRecognition() throws {
        let cases = try XCTUnwrap(Self.load()["recognition"] as? [Object])
        XCTAssertEqual(cases.count, 66)
        for c in cases {
            let driver = try Self.driver(XCTUnwrap(c["driver"] as? String), zone: .gmt)
            let ad = ScaleAdvertisement(name: try XCTUnwrap(c["name"] as? String), serviceUUIDs: c["serviceUUIDs"] as? [String] ?? [])
            XCTAssertEqual(driver.matches(ad), c["matches"] as? Bool, "\(driver.id) \(ad.name) \(ad.serviceUUIDs)")
        }
    }

    // MARK: Formulas

    func testFormulas() throws {
        let cases = try XCTUnwrap(Self.load()["formulas"] as? [Object]).filter { $0["usedByApp"] as? Bool == true }
        XCTAssertEqual(cases.count, 110)
        var unused = Set(Self.formulaDecisions.keys)
        for c in cases {
            let family = try XCTUnwrap(c["family"] as? String), input = try XCTUnwrap(c["in"] as? Object)
            let name = "\(family)/\(c["person"] ?? "")"
            var want = try XCTUnwrap((c["better"] ?? c["expect"]) as? Object)
            want["bmi"] = nil // Only a by-product of the old Soehnle formula; no reading holds it.
            if let decision = Self.formulaDecisions[name] {
                unused.remove(name)
                let before = want.count
                for key in decision.empty ?? Array(want.keys) { want[key] = nil }
                XCTAssertLessThan(want.count, before, "\(name): the decision changes nothing")
            }
            let user = try Self.user(input)
            var got = ScaleMeasurement(weightKg: try XCTUnwrap(input["weightKg"] as? Double))
            let person = try XCTUnwrap(MiRenphoFormulas.Person(weightKg: got.weightKg, ohm: XCTUnwrap(input["ohm"] as? Double), user: user))
            switch family {
            case "mi-default": MiRenphoFormulas.xiaomi(person).write(to: &got)
            case "renpho-es26bb": MiRenphoFormulas.renphoES26BB(person).write(to: &got)
            case "1byone-classic": MiRenphoFormulas.oneByoneClassic(person).write(to: &got)
            case "1byone-new": MiRenphoFormulas.oneByoneNew(person).write(to: &got)
            case "soehnle": MiRenphoFormulas.soehnle(person, ohm5kHz: try XCTUnwrap(input["ohm5kHz"] as? Double)).write(to: &got)
            default: XCTFail("unknown family \(family)")
            }
            var have = Self.values(got)
            have["weightKg"] = nil
            compareReading(have, want, name)
        }
        XCTAssertEqual(unused, [], "decisions for cases that do not exist")
    }

    // MARK: Sessions

    func testSessions() throws {
        let cases = try XCTUnwrap(Self.load()["sessions"] as? [Object])
        XCTAssertEqual(cases.count, 94)
        var unused = Set(Self.sessionDecisions.keys), skipped = 0
        for c in cases {
            let name = try XCTUnwrap(c["id"] as? String)
            let options = c["options"] as? Object ?? [:]
            if options["composition"] as? String == "alternative" {
                skipped += 1 // The second formula set, which no version of the app ever selected, is left out.
                continue
            }
            let zone = try XCTUnwrap(TimeZone(identifier: XCTUnwrap(c["timeZone"] as? String)))
            let user = try Self.user(XCTUnwrap(c["user"] as? Object))
            var driver = try Self.driver(XCTUnwrap(c["driver"] as? String), zone: zone,
                                         slotName: options["slotName"] as? String ?? "Aura", account: options["accountNumber"] as? Int)
            var saved = c["savedBefore"] as? [String: String] ?? [:]
            var characteristics: Set<String> = []
            for (i, step) in try XCTUnwrap(c["steps"] as? [Object]).enumerated() {
                let label = "\(name) step \(i)"
                if let found = step["characteristics"] as? [String] { characteristics = Set(found) }
                let context = ScaleGattContext(user: user, now: Date(timeIntervalSince1970: try XCTUnwrap(step["now"] as? Double)),
                                               characteristics: characteristics, saved: saved)
                let out: ScaleGattOutput
                switch step["event"] as? String {
                case "connected": out = driver.connected(context)
                case "received": out = driver.received(characteristic: try XCTUnwrap(step["characteristic"] as? String),
                                                       bytes: ScaleBytes.hex(try XCTUnwrap(step["hex"] as? String)), context)
                case "timer": out = driver.timerFired(context)
                case "disconnected": out = driver.disconnected(context)
                default: XCTFail("\(label): unknown event"); continue
                }
                var want = try XCTUnwrap(step["expect"] as? Object)
                if let better = step["better"] as? Object { want.merge(better) { $1 } }
                if let decision = Self.sessionDecisions[name], decision.step == i {
                    unused.remove(name)
                    XCTAssertFalse(NSDictionary(dictionary: want).isEqual(to: want.merging(decision.change) { $1 }), "\(label): the decision changes nothing")
                    want.merge(decision.change) { $1 }
                }
                saved.merge(out.save) { $1 }
                compare(out, want, saved: saved, label)
            }
        }
        XCTAssertEqual(skipped, 1)
        XCTAssertEqual(unused, [], "decisions for cases that do not exist")
    }

    private func compare(_ out: ScaleGattOutput, _ want: Object, saved: [String: String], _ label: String) {
        XCTAssertEqual(out.finished, want["finished"] as? Bool, label)
        compareNumber(out.liveKg, want["liveKg"], 0.0001, "\(label) liveKg")
        compareNumber(out.wakeAfter, want["wakeAfter"], 0.001, "\(label) wakeAfter")

        let readings = want["readings"] as? [Object] ?? []
        XCTAssertEqual(out.measurements.count, readings.count, "\(label) readings")
        for (have, want) in zip(out.measurements, readings) { compareReading(Self.values(have), want, label) }

        let saves = want["saves"] as? Object ?? [:]
        XCTAssertEqual(Set(out.save.keys), Set(saves.keys), "\(label) saves")
        for (key, value) in saves {
            let have = out.save[key] ?? ""
            if let range = (value as? Object)?["integerTextBetween"] as? [Int] {
                XCTAssertTrue(Int(have).map { (range[0]...range[1]).contains($0) } ?? false, "\(label) \(key) = \(have)")
            } else if let text = value as? String, let a = Double(text), let b = Double(have) {
                XCTAssertEqual(b, a, accuracy: 0.001, "\(label) \(key)")
            } else {
                XCTAssertEqual(have, value as? String, "\(label) \(key)")
            }
        }

        let commands = want["commands"] as? [Object] ?? []
        XCTAssertEqual(out.commands.count, commands.count, "\(label) commands")
        for (have, want) in zip(out.commands, commands) { compareCommand(have, want, saved: saved, label) }
    }

    private func compareCommand(_ have: ScaleGattCommand, _ want: Object, saved: [String: String], _ label: String) {
        let service = want["service"] as? String ?? "", characteristic = want["characteristic"] as? String ?? ""
        switch (have, want["do"] as? String) {
        case let (.subscribe(s, c), "subscribe"), let (.read(s, c), "read"):
            XCTAssertEqual([s, c], [service, characteristic], label)
        case let (.write(s, c, bytes, withResponse), "write"):
            XCTAssertEqual([s, c], [service, characteristic], label)
            XCTAssertEqual(withResponse, want["withResponse"] as? Bool, label)
            let hex = Self.hex(bytes), pattern = want["hex"] as? String ?? ""
            XCTAssertTrue(hex.count == pattern.count && zip(hex, pattern).allSatisfy { $1 == "?" || $0 == $1 }, "\(label): \(hex) for \(pattern)")
            if pattern.contains("?"), c.hasPrefix("00002A2F") {
                // The same random number everywhere in the session.
                XCTAssertEqual(Int(hex.suffix(4), radix: 16).map(String.init), saved["mi-scale.historyId"], label)
            }
        case (.disconnect, "disconnect"): break
        default: XCTFail("\(label): \(have) for \(want)")
        }
    }

    private func compareReading(_ have: [String: Double], _ want: Object, _ label: String) {
        XCTAssertEqual(Set(have.keys), Set(want.keys), label)
        for (key, value) in want {
            compareNumber(have[key], value, key == "weightKg" ? 0.0001 : 0.001, "\(label) \(key)")
        }
    }

    private func compareNumber(_ have: Double?, _ want: Any?, _ accuracy: Double, _ label: String) {
        guard let have, let want = want as? Double else {
            XCTAssertTrue(have == nil && want == nil, "\(label): \(String(describing: have)) for \(String(describing: want))")
            return
        }
        XCTAssertEqual(have, want, accuracy: accuracy, label)
    }

    private static func values(_ m: ScaleMeasurement) -> [String: Double] {
        var all: [String: Double] = ["weightKg": m.weightKg]
        all["resistanceOhm"] = m.resistanceOhm
        all["heartRate"] = m.heartRate.map(Double.init)
        all["bodyFatPercent"] = m.bodyFatPercent
        all["waterPercent"] = m.waterPercent
        all["musclePercent"] = m.musclePercent
        all["boneKg"] = m.boneKg
        all["basalMetabolismKcal"] = m.basalMetabolismKcal
        all["fatFreeMassKg"] = m.fatFreeMassKg
        all["visceralFat"] = m.visceralFat
        all["timestamp"] = m.timestamp?.timeIntervalSince1970
        return all
    }

    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}
