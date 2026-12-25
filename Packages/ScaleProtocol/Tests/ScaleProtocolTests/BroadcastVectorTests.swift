import Foundation
import XCTest
@testable import ScaleProtocol

/// Replays every recorded case of the protocol notes for the broadcast group. A recorded result is replaced only by
/// an entry in `corrections` (marked suspect in the file) or in `decisions` (where Aura's decisions page overrides
/// it). An entry without a case, or a suspect case without an entry, fails.
final class BroadcastVectorTests: XCTestCase {
    typealias JSON = [String: Any]

    /// How the wanted result differs from the recorded one.
    struct Change: Sendable {
        var kind: String?
        var set: [String: Double] = [:]
        var drop: [String] = []
        /// Fat-free mass that agrees with the body fat.
        var leanFromFat = false
        /// Only these values stay.
        var only: [String]?
        var matches: Bool?
        var finished: Bool?
        var wakeAfter: Double?
        /// Whatever was recorded, there is no reading, or just this one.
        var reading: [String: Double]??

        static let ignored = Change(kind: "ignored")
        static let lean = Change(leanFromFat: true)
        static func weight(_ kg: Double) -> Change { Change(kind: "finished", reading: ["weightKg": kg]) }
        static func live(_ kg: Double) -> Change { Change(kind: "measuring", set: ["live": kg]) }
        static let noReading = Change(reading: .some(nil))
    }

    /// By case and step, from `newBehaviour`.
    static let corrections: [String: [Int: Change]] = [
        "xiaomi-s400/decode/other-object": [0: .noReading],
        "xiaomi-s400/text/key-plus": [0: .noReading],
        "xiaomi-s400/session/stale-high": [1: .noReading],
        "xiaomi-s400/session/stale-weight-then-high": [1: Change(drop: ["highOhm"])],
        "xiaomi-s400/session/stale-weight": [1: .noReading],
        "xiaomi-s800/recognise-s800-nameless": [0: Change(matches: true)],
        "xiaomi-s800/s800-no-address": [0: .ignored],
        "xiaomi-s800/s200-repeat": [0: .ignored],
        "xiaomi-s800/key-with-space": [0: .weight(88.15)],
        "xiaomi-s800/wrong-key": [0: .ignored],
        "xiaomi-s800/foreign-address": [0: Change(kind: "ignored", matches: true), 1: .weight(88.15)],
        // Nameless, but with the product id of an S800, which `recognise-s800-nameless` now accepts.
        "xiaomi-s800/not-encrypted": [0: Change(kind: "ignored", matches: true)],
        // The visceral level is that of 2-mi-renpho.md, section 10.1. The recorded formula was wrong.
        "eufy-c20/full": [4: Change(set: ["visceralFat": 6.27419], leanFromFat: true)],
        "eufy-c20/one-frame": [0: Change(set: ["visceralFat": 15.74454], leanFromFat: true)],
        "eufy-c20/first-kept": [4: Change(set: ["visceralFat": 15.74454], leanFromFat: true)],
        "eufy-c20/quiet-no-heart": [1: Change(set: ["visceralFat": 15.74454], leanFromFat: true)],
        "okok/11ca-kg-tenths": [0: .live(88.1)],
        "okok/11ca-kg-units": [0: .live(88)],
        "okok/11ca-kg-hundredths": [0: .live(88.15)],
        "okok/11ca-kg-code-3": [0: .live(88.1)],
        "okok/11ca-jin": [0: .live(88.15)],
        "okok/11ca-jin-hundredths": [0: .live(88.15)],
        "okok/11ca-lb": [0: .live(88.13298237385712)],
        "okok/11ca-st-lb": [0: .live(88.1783498)],
        "okok/11ca-climbing": [0: .live(31.2), 1: .live(88.1)],
        "okok/f0ff": [0: .live(88.1)],
        "okok/f0ff-climbing": [0: .live(31.2), 1: .live(88.1)],
        "okok/c0-age-15": [0: Change(drop: ["waterPercent", "visceralFat"])],
        "okok/c0-impossible": [0: .ignored],
        "scaleup/foreign-00e0": [0: Change(matches: false)],
        "scaleup/foreign-06d0": [0: Change(matches: false)],
        "etekcity-esf551/no-resistance": [1: Change(wakeAfter: 4), 3: Change(finished: true, reading: ["weightKg": 63.45])],
        "yunmai-mini/own-fat-absurd": [1: Change(only: ["weightKg", "timestamp"])],
    ]

    /// Where the decisions page wins, over the recorded result or over `newBehaviour`.
    static let decisions: [String: [Int: Change]] = [
        // "Only for 200 to 1500 ohm: outside that, the resistance is not a body's and only weight is given."
        "etekcity-fit8s/absurd-resistance": [0: Change(only: ["weightKg"])],
        // The same sentence has 1500 inside the range, so this one frame at the very limit gets its composition.
        "etekcity-esf551/high-resistance": [2: Change(set: [
            "fatFreeMassKg": 44.08544, "bodyFatPercent": 30.51940, "waterPercent": 30.09645,
            "musclePercent": 15.20356, "boneKg": 2.46878, "basalMetabolismKcal": 1322.24550,
        ])],
        // "Height or age unknown (0): weight only." So the resistance goes as well; a heart rate is measured and stays.
        "etekcity-esf551/no-height": [1: Change(only: ["weightKg"])],
        "yunmai-x/no-height": [0: Change(only: ["weightKg"])],
        "okok/c0-no-height": [0: Change(only: ["weightKg"])],
        "eufy-c20/no-height": [0: Change(only: ["weightKg", "heartRate"])],
        // Not marked in the file, but it is a nameless S800 as in `recognise-s800-nameless`, so it is claimed now.
        "xiaomi-s800/other-object": [0: Change(matches: true)],
    ]

    static let formulaCorrections: [String: Change] = [
        "fatFreeMassKg = weight x (1 - bodyFatPercent / 100), the rest the same": .lean,
        "waterPercent and visceralFat empty, the rest the same": Change(drop: ["waterPercent", "visceralFat"]),
        "waterPercent, visceralFat and musclePercent empty, the rest the same":
            Change(drop: ["waterPercent", "visceralFat", "musclePercent"]),
        "fatFreeMassKg = weight x (1 - bodyFatPercent / 100); visceralFat empty":
            Change(drop: ["visceralFat"], leanFromFat: true),
        "fatFreeMassKg = weight x (1 - bodyFatPercent / 100)": .lean,
        "Composition left empty; weight, resistance and heart rate kept":
            Change(only: ["weightKg", "resistanceOhm", "heartRate"]),
        "fatFreeMassKg = weight x (1 - bodyFatPercent / 100); boneKg empty":
            Change(drop: ["boneKg"], leanFromFat: true),
    ]

    static let formulaDecisions: [String: Change] = [
        // The recorded value is the maker's limit: the formula gave one beyond it, which is now left empty.
        "okok/3": Change(drop: ["musclePercent"]),
        "okok/6": Change(drop: ["visceralFat"]),
        "okok/8": Change(drop: ["bodyFatPercent", "fatFreeMassKg", "boneKg"]),
        "okok/9": Change(drop: ["musclePercent"]),
        "okok/10": Change(drop: ["boneKg"]),
        "okok/11": Change(drop: ["musclePercent"]),
        "okok/15": Change(drop: ["boneKg"]),
        "okok/16": Change(drop: ["boneKg", "visceralFat"]),
        "okok/17": Change(drop: ["bodyFatPercent", "fatFreeMassKg", "boneKg"]),
        "yunmai/10": Change(drop: ["visceralFat"]),
        "yunmai/15": Change(drop: ["visceralFat"]),
        // The visceral level by 2-mi-renpho.md, section 10.1. The recorded formula was wrong.
        "eufy-c20/1": Change(set: ["visceralFat": 6.27419]),
        "eufy-c20/2": Change(set: ["visceralFat": 15.74454]),
        "eufy-c20/3": Change(set: ["visceralFat": 2.19953]),
        "eufy-c20/4": Change(set: ["visceralFat": 12.33664]),
        "eufy-c20/7": Change(set: ["visceralFat": 17.34505]),
        "eufy-c20/9": Change(set: ["visceralFat": 5.50577]),
        "eufy-c20/11": Change(set: ["visceralFat": 4.40664]),
        "eufy-c20/12": Change(set: ["visceralFat": 11.91136]),
        "eufy-c20/13": Change(set: ["visceralFat": 6.37164]),
        "eufy-c20/14": Change(set: ["visceralFat": 6.44164]),
        "eufy-c20/15": Change(set: ["visceralFat": 7.56410]),
    ]

    // MARK: The runner

    private var file: JSON = [:]
    private var used: Set<String> = []

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "1-broadcast.vectors", withExtension: "json", subdirectory: "Vectors"))
        file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON)
        XCTAssertEqual(file["format"] as? Int, 1)
    }

    func testEveryCase() throws {
        let cases = try XCTUnwrap(file["cases"] as? [JSON])
        XCTAssertEqual(cases.count, 177)
        for c in cases {
            let id = c["id"] as! String
            let isSuspect = c["suspect"] as? Bool == true
            XCTAssertEqual(isSuspect, Self.corrections[id] != nil || (isSuspect && Self.decisions[id] != nil), "\(id): unexplained")
            let changes = Self.decisions[id] ?? Self.corrections[id] ?? [:]
            if !changes.isEmpty { used.insert(id) }
            switch c["type"] as! String {
            case "recognise": recognise(c, id, changes)
            case "broadcast": broadcast(c, id, changes)
            case "connected": connected(c, id, changes)
            case "s400-session": session(c, id, changes)
            case "s400-decode":
                let packet = XiaomiS400Frame.decode(bytes(c["frame"]), mac: XiaomiBeaconSeal.address(text: c["address"] as! String)!,
                                                    key: XiaomiS400Frame.bindKey(hex: c["bindKey"] as! String)!)
                compare(packet.map(values), wanted(c["packet"] as? JSON, changes[0]), id)
            case "s400-address":
                XCTAssertEqual(XiaomiS400Frame.macFromPlainFrame(bytes(c["frame"])),
                               (c["address"] as? String).flatMap { XiaomiBeaconSeal.address(text: $0) }, id)
            case "s400-key-text", "s400-address-text":
                let text = c["text"] as! String
                let read = (c["type"] as! String) == "s400-key-text" ? XiaomiS400Frame.bindKey(hex: text) : XiaomiBeaconSeal.address(text: text)
                XCTAssertEqual(read, changes[0] == nil ? (c["bytes"] as? String).map { bytes($0) } : nil, id)
            default: XCTFail("\(id): unknown type")
            }
        }
        XCTAssertEqual(used, Set(Self.corrections.keys).union(Self.decisions.keys), "an entry without a case")
    }

    func testEveryFormulaRow() throws {
        let rows = try XCTUnwrap(file["formulas"] as? [JSON])
        XCTAssertEqual(rows.count, 85)
        let drivers = ["resistance-composition": "etekcity-fit8s", "yunmai": "yunmai-x", "okok": "okok", "eufy-c20": "eufy-c20"]
        for row in rows {
            let id = row["id"] as! String, formula = row["formula"] as! String, input = row["input"] as! JSON
            let person = user(input)
            var expected = (row["expected"] as? JSON).map { correctedEstimate($0, male: person.male) }
            if let text = row["newBehaviour"] as? String {
                expected = wanted(expected, try XCTUnwrap(Self.formulaCorrections[text], id))
            }
            if let change = Self.formulaDecisions[id] { expected = wanted(expected, change) }
            if let driverId = drivers[formula] {
                var driver = try XCTUnwrap(broadcastDriver(driverId, setup: nil), id)
                guard case .finished(let m) = driver.handle(advertisement(row["advertisement"] as! JSON), user: person)
                else { XCTFail("\(id): not finished"); continue }
                compare(values(m), expected, id)
                continue
            }
            let inputs = S400Inputs(age: person.age, male: person.male, heightCm: person.heightCm, weightKg: input["weightKg"] as! Double,
                                    lowOhm: input["lowOhm"] as! Double, highOhm: input["highOhm"] as? Double)
            // Decided otherwise: these rows hold the replaced version's choice of equations. The new choice is
            // Aura's own (see S400PublishedFormulas), and S400PublishedFormulaTests checks it.
            XCTAssertEqual(formula, "s400-published")
            XCTAssertNotNil(S400PublishedFormulas.compute(inputs), id)
        }
    }

    private func recognise(_ c: JSON, _ id: String, _ changes: [Int: Change]) {
        for (i, item) in (c["advertisements"] as! [JSON]).enumerated() {
            let ad = advertisement(item["advertisement"] as! JSON)
            XCTAssertEqual(claims(c["driver"] as! String, ad), changes[i]?.matches ?? (item["matches"] as! Bool), "\(id) #\(i)")
        }
    }

    private func claims(_ id: String, _ ad: ScaleAdvertisement) -> Bool? {
        broadcastDriver(id, setup: nil)?.matches(ad) ?? connectedDriver(id)?.matches(ad)
    }

    private func broadcast(_ c: JSON, _ id: String, _ changes: [Int: Change]) {
        let person = user(c["user"] as! JSON)
        guard var driver = broadcastDriver(c["driver"] as! String, setup: c["setup"] as? JSON) else { return XCTFail(id) }
        for (i, step) in (c["steps"] as! [JSON]).enumerated() {
            let at = "\(id) step \(i)", change = changes[i]
            if step["quiet"] as? Bool == true {
                compare(driver.flush(user: person).map(values), wanted(step["reading"] as? JSON, change), at)
                continue
            }
            let ad = advertisement(step["advertisement"] as! JSON), result = step["result"] as! JSON
            XCTAssertEqual(driver.matches(ad), change?.matches ?? (step["matches"] as! Bool), at)
            let kind = change?.kind ?? result["kind"] as! String
            switch driver.handle(ad, user: person) {
            case .ignored: XCTAssertEqual("ignored", kind, at)
            case .measuring(let kg):
                XCTAssertEqual("measuring", kind, at)
                compare(kg.map { ["live": $0] }, (change?.set["live"] ?? result["liveKg"] as? Double).map { ["live": $0] }, at)
            case .finished(let m):
                XCTAssertEqual("finished", kind, at)
                compare(values(m), wanted((result["reading"] as? JSON).map { correctedEstimate($0, male: person.male) }, change), at)
            }
        }
    }

    private func connected(_ c: JSON, _ id: String, _ changes: [Int: Change]) {
        guard var driver = connectedDriver(c["driver"] as! String) else { return XCTFail(id) }
        var context = ScaleGattContext(user: user(c["user"] as! JSON), characteristics: Set(c["characteristics"] as! [String]),
                                       saved: c["saved"] as! [String: String])
        for (i, step) in (c["steps"] as! [JSON]).enumerated() {
            let at = "\(id) step \(i)", change = changes[i], expected = step["output"] as! JSON
            context.now = Date(timeIntervalSince1970: step["now"] as! Double)
            let out: ScaleGattOutput
            switch step["event"] as! String {
            case "connected": out = driver.connected(context)
            case "notification":
                out = driver.received(characteristic: step["characteristic"] as! String, bytes: bytes(step["bytes"]), context)
            case "timer": out = driver.timerFired(context)
            default: out = driver.disconnected(context)
            }
            let commands = expected["commands"] as! [JSON]
            XCTAssertEqual(out.commands.count, commands.count, at)
            for (command, want) in zip(out.commands, commands) { compare(command, want, at) }
            compare(out.liveKg.map { ["live": $0] }, (expected["liveKg"] as? Double).map { ["live": $0] }, at)
            XCTAssertEqual(out.wakeAfter, change?.wakeAfter ?? expected["wakeAfter"] as? Double, at)
            XCTAssertEqual(out.finished, change?.finished ?? (expected["finished"] as! Bool), at)
            let save = (expected["save"] as! [String: String]).mapValues { $0 == "UID" ? String(Self.madeUpId) : $0 }
            XCTAssertEqual(out.save, save, at)
            context.saved.merge(out.save) { $1 }
            let readings = expected["readings"] as! [JSON]
            if change?.reading != nil {
                XCTAssertEqual(out.measurements.count, 1, at)
                compare(out.measurements.first.map(values), wanted(nil, change), at)
            } else {
                XCTAssertEqual(out.measurements.count, readings.count, at)
                for (m, want) in zip(out.measurements, readings) {
                    compare(values(m), wanted(correctedEstimate(want, male: context.user.male), change), at)
                }
            }
        }
    }

    private func session(_ c: JSON, _ id: String, _ changes: [Int: Change]) {
        XCTAssertEqual(c["timeout"] as? Double, 10)
        var session = XiaomiS400Session()
        for (i, step) in (c["steps"] as! [JSON]).enumerated() {
            let reading: XiaomiS400Session.Reading?
            if let p = step["packet"] as? JSON {
                let packet = XiaomiS400Packet(weightKg: p["weightKg"] as? Double, heartRate: p["heartRate"] as? Int,
                                              lowOhm: p["lowOhm"] as? Double, highOhm: p["highOhm"] as? Double)
                reading = session.ingest(packet, at: step["at"] as! Double)
            } else {
                reading = session.flush()
            }
            compare(reading.map(values), wanted(step["reading"] as? JSON, changes[i]), "\(id) step \(i)")
        }
    }

    // MARK: Making and comparing

    private static let madeUpId: UInt16 = 0xA17C

    private func broadcastDriver(_ id: String, setup: JSON?) -> (any ScaleBroadcastDriver)? {
        if id == "xiaomi-s800" {
            // The recorded weigh-ins are from February 2027.
            return XiaomiS800Driver(bindKeyHex: setup?["bindKey"] as? String, address: setup?["address"] as? String,
                                    lastStamp: setup?["lastStamp"] as? Int, now: { Date(timeIntervalSince1970: 1_803_214_775) })
        }
        guard case .broadcast(let driver)? = ScaleCatalog.entry(id: id)?.make() else { return nil }
        return driver
    }

    private func connectedDriver(_ id: String) -> (any ScaleGattDriver)? {
        switch id {
        case "yunmai-mini": return YunmaiMiniDriver(newUserId: { Self.madeUpId })
        case "yunmai-se": return YunmaiSEDriver(newUserId: { Self.madeUpId })
        case "etekcity-esf551": return EtekcityESF551Driver()
        default: return nil
        }
    }

    private func user(_ j: JSON) -> ScaleUser {
        ScaleUser(age: j["age"] as! Int, male: j["male"] as! Bool, heightCm: j["heightCm"] as! Double)
    }

    private func advertisement(_ j: JSON) -> ScaleAdvertisement {
        let manufacturer = (j["manufacturer"] as? [String: String] ?? [:]).map { (UInt16($0.key, radix: 16)!, bytes($0.value)) }
        return ScaleAdvertisement(name: j["name"] as? String ?? "", manufacturerData: Dictionary(uniqueKeysWithValues: manufacturer),
                                  serviceData: (j["serviceData"] as? [String: String] ?? [:]).mapValues { bytes($0) },
                                  serviceUUIDs: j["serviceUUIDs"] as? [String] ?? [])
    }

    private func bytes(_ hex: Any?) -> [UInt8] { ScaleBytes.hex(hex as? String ?? "") }

    private func compare(_ command: ScaleGattCommand, _ want: JSON, _ at: String) {
        let service = want["service"] as? String ?? "", characteristic = want["characteristic"] as? String ?? ""
        switch want["do"] as! String {
        case "subscribe": XCTAssertEqual(command, .subscribe(service: service, characteristic: characteristic), at)
        case "read": XCTAssertEqual(command, .read(service: service, characteristic: characteristic), at)
        case "disconnect": XCTAssertEqual(command, .disconnect, at)
        default:
            var text = want["bytes"] as! String
            if text.contains("UUUU") {
                text = text.replacingOccurrences(of: "UUUU", with: String(Self.madeUpId, radix: 16))
                text = text.replacingOccurrences(of: "XX", with: "")
                var filled = bytes(text)
                filled.append(filled.dropFirst().reduce(0, ^))
                XCTAssertEqual(command, .write(service: service, characteristic: characteristic, bytes: filled, withResponse: true), at)
            } else {
                XCTAssertEqual(command, .write(service: service, characteristic: characteristic, bytes: bytes(text),
                                               withResponse: want["withResponse"] as! Bool), at)
            }
        }
    }

    private func wanted(_ recorded: JSON?, _ change: Change?) -> JSON? {
        guard let change else { return recorded }
        if let reading = change.reading { return reading }
        guard var j = recorded else { return nil }
        if let only = change.only { j = j.filter { only.contains($0.key) } }
        for key in change.drop { XCTAssertNotNil(j.removeValue(forKey: key), "\(key) was not there") }
        if change.leanFromFat { j["fatFreeMassKg"] = (j["weightKg"] as! Double) * (1 - (j["bodyFatPercent"] as! Double) / 100) }
        for (key, value) in change.set { j[key] = value }
        return j
    }

    private func compare(_ got: [String: Double]?, _ want: JSON?, _ at: String) {
        guard let got, let want else { return XCTAssertTrue(got == nil && want == nil, "\(at): got \(got as Any), want \(want as Any)") }
        XCTAssertEqual(Set(got.keys), Set(want.keys), at)
        for (key, value) in want {
            guard let mine = got[key], let number = value as? Double else { XCTFail("\(at): \(key) missing"); continue }
            XCTAssertEqual(mine, number, accuracy: 0.001, "\(at): \(key)")
        }
    }

    private func values(_ m: ScaleMeasurement) -> [String: Double] {
        ["weightKg": m.weightKg, "resistanceOhm": m.resistanceOhm, "heartRate": m.heartRate.map(Double.init),
         "bodyFatPercent": m.bodyFatPercent, "waterPercent": m.waterPercent, "musclePercent": m.musclePercent,
         "boneKg": m.boneKg, "basalMetabolismKcal": m.basalMetabolismKcal, "fatFreeMassKg": m.fatFreeMassKg,
         "visceralFat": m.visceralFat, "timestamp": m.timestamp?.timeIntervalSince1970].compactMapValues { $0 }
    }

    private func values(_ p: XiaomiS400Packet) -> [String: Double] {
        ["weightKg": p.weightKg, "heartRate": p.heartRate.map(Double.init), "lowOhm": p.lowOhm, "highOhm": p.highOhm].compactMapValues { $0 }
    }

    private func values(_ r: XiaomiS400Session.Reading) -> [String: Double] {
        ["weightKg": r.weightKg, "heartRate": r.heartRate.map(Double.init), "lowOhm": r.lowOhm, "highOhm": r.highOhm].compactMapValues { $0 }
    }

    private func values(_ c: S400Composition) -> [String: Double] {
        var out: [String: Double] = [:]
        for child in Mirror(reflecting: c).children { if let v = child.value as? Double { out[child.label!] = v } }
        return out
    }
}
