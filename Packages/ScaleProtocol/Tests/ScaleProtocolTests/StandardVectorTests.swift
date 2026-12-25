import XCTest
@testable import ScaleProtocol

/// Replays the group's acceptance data. The vectors file stays as it came; every place where another result
/// is right is listed here with its reason.
final class StandardVectorTests: XCTestCase {
    private typealias Object = [String: Any]

    // MARK: Results that differ from the recording

    /// Whole steps, by case and step number.
    private static let corrected: [String: (reason: String, steps: [Int: String])] = [
        "std-connect-no-code": ("suspect: a lost code leaves only registering again", [
            0: #"{"commands":["subscribe 181D/2A9D","subscribe 181B/2A9C","subscribe 181C/2A9F","write 1805/2A2B EA070B120B0628030000"],"question":{"chooseUser":[]},"save":{"slot":"-1"}}"#,
            1: #"{"question":{"chooseUser":[]}}"#]),
        "std-consent-rejected": ("suspect: a refused code leaves only registering again", [
            1: #"{"issue":"consentRejected","question":{"chooseUser":[]},"save":{"slot":"-1","consent.2":"-1"}}"#,
            2: #"{"issue":"consentRejected","commands":["write 181C/2A9F 01{code}"]}"#]),
        "std-body-first": ("suspect: lean mass and bone do not depend on the order", [
            1: #"{"readings":[{"bodyFatPercent":22.4,"takenAt":1794999980,"waterPercent":56.740614,"weightKg":82.04,"fatFreeMassKg":63.66304,"boneKg":3.06304}]}"#]),
        "std-body-weight-kept": ("its compare text: worked out from the weight that is handed over", [
            1: #"{"readings":[{"bodyFatPercent":20,"boneKg":4.0,"fatFreeMassKg":64.0,"takenAt":1794999980,"weightKg":80}]}"#]),
        "std-unmeasured-weight": ("suspect: FFFF is no weight", [1: "{}"]),
        "std-unmeasured-fat": ("suspect: FFFF is no body fat", [
            1: #"{"readings":[{"takenAt":1794999980,"weightKg":75}]}"#]),
        "std-two-weights": ("suspect: two weights are two weigh-ins", [
            1: #"{"wakeAfter":5,"readings":[{"takenAt":1794901509,"weightKg":70.5}]}"#,
            2: #"{"readings":[{"takenAt":1794999980,"weightKg":70.9}]}"#]),
        "std-other-then-mine": ("suspect: a relative's weight must not take the wearer's with it", [
            1: #"{"wakeAfter":5}"#,
            2: #"{"readings":[{"takenAt":1794999980,"weightKg":70.5}]}"#]),
        "std-leap-day": ("decision 3: the record is dated 2028, more than a day ahead", [1: "{}"]),
        "sbs-double-question": ("suspect: one person must not take two slots", [3: "{}", 4: "{}", 6: "{}"]),
        "sbs-list-reconnect": ("suspect: the list and its question belong to one connection", [
            4: #"{"commands":["subscribe 181D/2A9D","subscribe 181B/2A9C","subscribe 181C/2A9F","write 1805/2A2B EA070B120B0628030000","write 181C/2A9F 04","subscribe FFFF/0001","write FFFF/0001 00"]}"#,
            5: "{}",
            6: #"{"question":{"chooseUser":[{"birthYear":1981,"index":1,"initials":"OLE"}]}}"#]),
        "sbs-model-from-advert": ("suspect: as sbs-connect-bf720", [
            1: #"{"commands":["subscribe 181D/2A9D","subscribe 181B/2A9C","subscribe 181C/2A9F","write 1805/2A2B EA070B120B0628030000","write 181C/2A9F 04","subscribe FFFF/0001","write FFFF/0001 00"]}"#]),
        "old-match-nameless": ("suspect: an empty name matches nobody", [
            4: #"{"commands":["write FFE0/FFE1 E7F1340101"],"question":{"chooseUser":[{"index":1,"birthYear":1984,"initials":"","remoteId":"1954940996926"}]}}"#]),
        "old-unknown-live": ("the notes: after the last 59 frame the session ends, whoever it was for", [
            11: #"{"commands":["write FFE0/FFE1 E7F1590303"],"finished":true}"#]),
        "old-early-other": ("suspect: a relative's weigh-in is not the wearer's, so measuring starts", [
            11: #"{"commands":["write FFE0/FFE1 E740000001C72B904D3E"]}"#]),
        "old-f7-from-advert": ("suspect: the family comes from the advertisement", [
            1: #"{"commands":["subscribe FFE0/FFE1","write FFE0/FFE1 F601"]}"#]),
        "med-epoch-old": ("suspect: these scales did not exist before 2010", [
            1: #"{"save":{"epochMode":"2010"}}"#,
            2: #"{"readings":[{"bodyFatPercent":19.9,"boneKg":3.1,"musclePercent":42.2,"takenAt":1787137600,"waterPercent":58,"weightKg":71.1}]}"#]),
        "med-guest": ("suspect: zero is not measured", [2: #"{"readings":[{"takenAt":1794999995,"weightKg":71.1}]}"#]),
        "med-zero-weight": ("suspect: no weight, no reading", [2: "{}"]),
        "med-weight-then-drop": ("suspect: a weight alone is a weigh-in", [2: #"{"readings":[{"takenAt":1794999995,"weightKg":71.1}]}"#]),
        "med-two-weights": ("suspect: the first weight is a weigh-in of its own", [
            2: #"{"readings":[{"takenAt":1794913595,"weightKg":71.1}]}"#,
            3: #"{"readings":[{"bodyFatPercent":19.9,"boneKg":3.1,"musclePercent":42.2,"takenAt":1794999995,"waterPercent":58,"weightKg":71.4}]}"#]),
        "med-epoch-from-advert": ("suspect: as med-connect-bs444", [
            1: #"{"commands":["subscribe 78B2/8A22","subscribe 78B2/8A21","write 78B2/8A81 02C04BC01F"]}"#]),
        "sbs-register-bf720": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            2: #"{"commands":["write 181C/2A85 C5070B17","write 181C/2A8C 01","write 181C/2A8E A600","write 181C/2A99 01000000","write FFFF/0004 01","write FFFF/0002 4D4952","write FFFF/0006 00"],"question":"stepOn"}"#]),
        "sbs-register-bf1000": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            2: #"{"commands":["write 181C/2A85 C5070B17","write 181C/2A8C 01","write 181C/2A8E A600","write 181C/2A99 01000000","write FFFF/0004 01","write FFFF/0002 4D4952","write FFFF/0006 00"],"question":"stepOn"}"#]),
        "sbs-register-sbf77": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            2: #"{"commands":["write 181C/2A85 C5070B17","write 181C/2A8C 01","write 181C/2A8E A600","write 181C/2A99 01000000","write FFFF/0004 01","write FFFF/0002 4D4952","write FFFF/0006 00"],"question":"stepOn"}"#]),
        "sbs-register-bf500": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            2: #"{"commands":["write 181C/2A85 C5070B17","write 181C/2A8C 01","write 181C/2A8E A600","write 181C/2A99 01000000","write FFFF/FFF2 01","write FFFF/FFF4 00"],"question":"stepOn"}"#]),
        "sbs-register-bf850": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            2: #"{"commands":["write 181C/2A85 C5070B17","write 181C/2A8C 01","write 181C/2A8E A600","write 181C/2A99 01000000","write FFF0/FFF3 01","write FFF0/FFF6 4D4952","write FFF0/FFF4 00"],"question":"stepOn"}"#]),
        "sbs-names": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            2: #"{"commands":["write 181C/2A85 B2070102","write 181C/2A8C 00","write 181C/2A8E 2C01","write 181C/2A99 01000000","write FFFF/0004 01","write FFFF/0002 374B41","write FFFF/0006 00"],"question":"stepOn"}"#]),
        "old-add-first": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            4: #"{"commands":["write FFE0/FFE1 E73100000000000000654B494D61001FA601"]}"#]),
        "old-add-next": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            6: #"{"commands":["write FFE0/FFE1 E731000001C72B904D404B494D61001FA601"]}"#]),
        "old-add-refused": ("Aura asks for no activity and no goal: the lowest activity is written, and no goal", [
            6: #"{"commands":["write FFE0/FFE1 E731000001C72B904D404B494D61001FB281"]}"#]),
        "old-add-no-profile": ("no answer can help, so the question closes", [
            6: #"{"issue":"profileRequired"}"#]),
        "old-add-symbols": ("no answer can help, so the question closes", [
            6: #"{"issue":"profileRequired"}"#]),
        "old-unit": ("Aura leaves the scale's display unit alone", [
            2: #"{"commands":["write FFE0/FFE1 E733"]}"#,
            3: #"{}"#]),
    ]

    /// Readings and saved values are right, but come in another step. Compared over the whole session, readings
    /// oldest first.
    private static let anyStep: [String: String] = [
        "old-stored-e7": "old-stored-newest-first asks for the whole transfer to be sorted, so it is handed over at its end",
        "old-stored-f7": "as old-stored-e7",
        "old-stored-newest-first": "suspect: both records, oldest first, then the newest date",
        "old-early-mine": "its compare text: at the latest after the last step",
    ]

    /// The recording has only the first of the two records here.
    private static let newestFirst = #"[{"bodyFatPercent":23.3,"musclePercent":41.1,"resistanceOhm":466,"takenAt":1794740800,"waterPercent":55.5,"weightKg":82.5},{"bodyFatPercent":22.9,"musclePercent":41.3,"resistanceOhm":480,"takenAt":1794913600,"waterPercent":55.8,"weightKg":81.9}]"#

    // MARK: Tests

    func testMatching() throws {
        for item in try list("matching") {
            let ad = advertisement(item["advertisement"] as! Object)
            var expected = Set(item["matches"] as! [String])
            // Suspect: the 128-bit form of 78B2 counts too.
            if item["suspect"] as? Bool == true { expected.insert("medisana-bs44x") }
            let found = Self.ids.filter { make($0, nil).matches(ad) }
            XCTAssertEqual(Set(found), expected, "\(ad)")
        }
    }

    func testDisplayNames() throws {
        for item in try list("displayNames") {
            var driver = make(item["driver"] as! String, nil)
            driver.prepare(advertisement: ScaleAdvertisement(name: item["connectedName"] as! String))
            XCTAssertEqual(driver.displayName, item["displayName"] as? String)
        }
    }

    func testSessions() throws {
        let sessions = try list("sessions")
        XCTAssertEqual(sessions.count, 140)
        let ids = Set(sessions.map { $0["id"] as! String })
        var typedCodes = 0
        XCTAssertEqual(Set(Self.corrected.keys).union(Self.anyStep.keys).subtracting(ids), [], "unknown cases listed")
        for session in sessions {
            if (session["steps"] as! [Object]).contains(where: { $0["do"] as? String == "enterConsent" }) {
                typedCodes += 1 // Aura has no place to type a scale's code, so there is no function for it.
                continue
            }
            if session["suspect"] as? Bool == true {
                let id = session["id"] as! String
                XCTAssertTrue(Self.corrected[id] != nil || Self.anyStep[id] != nil, "\(id) is suspect and has no corrected result")
            }
            try replay(session)
        }
        XCTAssertEqual(typedCodes, 4)
    }

    func testFormulas() throws {
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let context = ScaleGattContext(user: ScaleUser(age: 37, male: true, heightCm: 178), now: now)
        let formulas = try list("formulas")
        XCTAssertEqual(formulas.count, 38)
        for item in formulas {
            let input = item["input"] as! Object, name = item["formula"] as! String
            var readings: [ScaleMeasurement] = []
            switch name {
            case "standard-composition":
                func raw(_ key: String) -> [UInt8] { ScaleNumber.littleEndian16(input[key] as! Int) }
                var driver = StandardWeightDriver()
                let flags: [UInt8] = [item["unit"] as? String == "lb" ? 0x81 : 0x80, 0x05]
                let bytes = flags + raw("fatRaw") + raw("softLeanRaw") + raw("waterRaw") + raw("weightRaw")
                _ = driver.received(characteristic: "2A9C", bytes: bytes, context)
                readings = driver.timerFired(context).measurements
            case "older-beurer-record":
                let raw = try XCTUnwrap(BeurerOlderWeighIn.read(ScaleBytes.hex(input["record"] as! String))).reading
                readings = [try XCTUnwrap(StandardScaleReading.checked(raw, user: context.user, now: now))]
            case "medisana-record":
                var driver = MedisanaBs44xDriver()
                _ = driver.received(characteristic: "8A21", bytes: ScaleBytes.hex(input["weightFrame"] as! String), context)
                readings = driver.received(characteristic: "8A22", bytes: ScaleBytes.hex(input["compositionFrame"] as! String), context).measurements
            default:
                XCTFail("unknown formula \(name)")
            }
            compare(readings, [item["expect"] as! Object], "\(name) \(input)", olderBeurer: name == "older-beurer-record")
        }
    }

    // MARK: Replaying a session

    private func replay(_ session: Object) throws {
        let id = session["id"] as! String, driverId = session["driver"] as! String
        let person = session["user"] as! Object
        let user = ScaleUser(age: person["age"] as! Int, male: person["male"] as! Bool,
                             heightCm: (person["heightCm"] as! NSNumber).doubleValue)
        let zone = TimeZone(identifier: session["timeZone"] as! String)!
        var driver = make(driverId, (session["profile"] as? Object).map(profile), zone: zone)
        if let name = session["connectedName"] as? String { driver.prepare(advertisement: ScaleAdvertisement(name: name)) }
        var context = ScaleGattContext(user: user, now: Date(timeIntervalSince1970: (session["now"] as! NSNumber).doubleValue),
                                       characteristics: Set(session["characteristics"] as? [String] ?? []),
                                       saved: session["saved"] as? [String: String] ?? [:])
        let lastStep = (session["steps"] as! [Object]).count - 1
        XCTAssertLessThanOrEqual(Self.corrected[id]?.steps.keys.max() ?? 0, lastStep, id)
        let wholeSession = Self.anyStep[id] != nil
        var allReadings: [ScaleMeasurement] = [], allSaved: [String: String] = [:]
        var expectedReadings: [Object] = [], expectedSaved: [String: String] = [:]

        for (number, step) in (session["steps"] as! [Object]).enumerated() {
            let label = "\(id) step \(number)"
            let output = try run(step, &driver, context, label)
            context.saved.merge(output.save) { $1 }

            var expected = step["expect"] as! Object
            if let text = Self.corrected[id]?.steps[number] { expected = try json(text) as! Object }
            let readings = expected["readings"] as? [Object] ?? []
            let saved = (expected["save"] as? [String: String] ?? [:]).mapValues { $0 == "{code}" ? "\(Self.code)" : $0 }
            if wholeSession {
                allReadings += output.measurements
                allSaved.merge(output.save) { $1 }
                expectedReadings += readings
                expectedSaved.merge(saved) { $1 }
            } else {
                compare(output.measurements, readings, label, olderBeurer: driverId == "beurer-sanitas")
                var got = output.save
                // Its compare text: forgetting the code as well is fine.
                if id == "std-list-empty" { got["consent.4"] = nil }
                XCTAssertEqual(got, saved, label)
            }
            XCTAssertEqual(output.commands.compactMap(text).sorted(),
                           (expected["commands"] as? [String] ?? []).filter { !isOptional($0) }.map(filled).sorted(), label)
            XCTAssertEqual(output.liveKg, (expected["liveKg"] as? NSNumber)?.doubleValue, label)
            XCTAssertEqual(output.wakeAfter, (expected["wakeAfter"] as? NSNumber)?.doubleValue, label)
            XCTAssertEqual(output.finished, expected["finished"] as? Bool ?? false, label)
            XCTAssertEqual(question(driver), normal(shown(expected["question"])), label)
            XCTAssertEqual(issue(driver), normal(expected["issue"]), label)
            checkOrder(output.commands, label)
        }
        if wholeSession {
            if id == "old-stored-newest-first" { expectedReadings = try json(Self.newestFirst) as! [Object] }
            compare(allReadings, expectedReadings, id, olderBeurer: true)
            XCTAssertEqual(allSaved, expectedSaved, id)
        }
    }

    private func run(_ step: Object, _ driver: inout any ScaleGattDriver, _ context: ScaleGattContext,
                     _ label: String) throws -> ScaleGattOutput {
        switch step["do"] as! String {
        case "connected": return driver.connected(context)
        case "disconnected": return driver.disconnected(context)
        case "timerFired": return driver.timerFired(context)
        case "received":
            return driver.received(characteristic: step["characteristic"] as! String,
                                   bytes: ScaleBytes.hex(step["bytes"] as! String), context)
        case "prepare":
            driver.prepare(advertisement: advertisement(step["advertisement"] as! Object))
            return ScaleGattOutput()
        case "answerPendingUserQuestion":
            let answer = answerPending(&driver, context)
            // Turned round by the corrected results: the second list finds no question open, and a refused
            // code now leaves one that Aura can answer.
            let turned = ["sbs-double-question step 4", "std-consent-rejected step 2"].contains(label)
            let nothing = (step["nothingPending"] as? Bool ?? false) != turned
            XCTAssertEqual(answer == nil, nothing, label)
            return answer ?? ScaleGattOutput()
        case "chooseUser":
            if var beurer = driver as? BeurerSanitasDriver {
                defer { driver = beurer }
                return beurer.chooseUser(remoteId: (step["remoteId"]).flatMap { UInt64("\($0)") }, context)
            }
            let slot = step["slot"].flatMap { Int("\($0)") }
            if var standard = driver as? StandardWeightDriver {
                defer { driver = standard }
                return standard.chooseUser(slot: slot, context)
            }
            var newer = driver as! StandardBeurerSanitasDriver
            defer { driver = newer }
            return newer.chooseUser(slot: slot, context)
        case let other:
            XCTFail("\(label): unknown step \(other)")
            return ScaleGattOutput()
        }
    }

    /// Orders the notes demand; everything else is compared without order.
    private func checkOrder(_ commands: [ScaleGattCommand], _ label: String) {
        let texts = commands.compactMap(text)
        func place(_ prefix: String) -> Int? { texts.firstIndex { $0.hasPrefix(prefix) } }
        func inOrder(_ first: String, _ second: String) {
            if let a = place(first), let b = place(second) { XCTAssertLessThan(a, b, "\(label): \(first) before \(second)") }
        }
        for write in texts.filter({ $0.hasPrefix("write") }) {
            let channel = write.split(separator: " ")[1]
            inOrder("subscribe \(channel)", "write \(channel)")
        }
        for detail in ["2A85", "2A8C", "2A8E"] { inOrder("write 181C/\(detail)", "write 181C/2A99") }
        for subscription in ["8A21", "8A22", "8A82"] { inOrder("subscribe 78B2/\(subscription)", "write 78B2/8A81") }
        for start in ["FFFF/0006 00", "FFFF/FFF4 00", "FFF0/FFF4 00"] where place("write \(start)") != nil {
            XCTAssertEqual(place("write \(start)"), texts.count - 1, "\(label): the start command is last")
        }
    }

    // MARK: Reading the file

    private func list(_ key: String) throws -> [Object] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "5-standard.vectors", withExtension: "json", subdirectory: "Vectors"))
        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! Object
        return file[key] as! [Object]
    }

    private func json(_ text: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(text.utf8)) }

    private func advertisement(_ item: Object) -> ScaleAdvertisement {
        ScaleAdvertisement(name: item["name"] as? String ?? "", serviceUUIDs: item["serviceUUIDs"] as? [String] ?? [])
    }

    private func profile(_ item: Object) -> ScaleUserProfile {
        ScaleUserProfile(name: item["name"] as! String, birthday: .init(
            year: item["birthYear"] as! Int, month: item["birthMonth"] as! Int, day: item["birthDay"] as! Int))
    }

    // MARK: Drivers

    private static let ids = ["standard-weight", "standard-beurer-sanitas", "beurer-sanitas", "medisana-bs44x"]
    private static let code = 4660

    private func make(_ id: String, _ profile: ScaleUserProfile?, zone: TimeZone? = nil) -> any ScaleGattDriver {
        switch id {
        case "standard-weight":
            var driver = StandardWeightDriver(profile: profile)
            driver.session.timeZone = zone
            driver.session.randomCode = { Self.code }
            return driver
        case "standard-beurer-sanitas":
            var driver = StandardBeurerSanitasDriver(profile: profile)
            driver.session.timeZone = zone
            driver.session.randomCode = { Self.code }
            return driver
        case "beurer-sanitas": return BeurerSanitasDriver(profile: profile)
        default: return MedisanaBs44xDriver()
        }
    }

    private func answerPending(_ driver: inout any ScaleGattDriver, _ context: ScaleGattContext) -> ScaleGattOutput? {
        func answer(_ opened: some ScaleGattDriver) -> (any ScaleGattDriver, ScaleGattOutput?) {
            var opened = opened
            let output = opened.answerPendingUserQuestion(context)
            return (opened, output)
        }
        let (after, output) = answer(driver)
        driver = after
        return output
    }

    // MARK: Comparing

    /// Nothing uses what these bring, so the drivers leave them out.
    private func isOptional(_ command: String) -> Bool {
        ["read 180F/2A19", "read 180A/2A24", "read 180A/2A29", "subscribe 180F/2A19", "subscribe 181C/2A99"].contains(command)
    }

    private func filled(_ command: String) -> String {
        command.replacingOccurrences(of: "{code}", with: hex(ScaleNumber.littleEndian16(Self.code)))
    }

    private func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02X", $0) }.joined() }

    private func text(_ command: ScaleGattCommand) -> String? {
        switch command {
        case .subscribe(let service, let characteristic): return "subscribe \(service)/\(characteristic)"
        case .read(let service, let characteristic): return "read \(service)/\(characteristic)"
        case .write(let service, let characteristic, let bytes, let withResponse):
            XCTAssertTrue(withResponse)
            return "write \(service)/\(characteristic) \(hex(bytes))"
        case .disconnect: return "disconnect"
        }
    }

    /// Any JSON value as text with sorted keys, numbers and number texts alike.
    private func normal(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "none" }
        if let object = value as? Object {
            return "{" + object.sorted { $0.key < $1.key }.map { "\($0.key):\(normal($0.value))" }.joined(separator: ",") + "}"
        }
        if let array = value as? [Any] { return "[" + array.map { normal($0) }.joined(separator: ",") + "]" }
        return "\(value)"
    }

    /// Aura tells the owner a listed user's initials and birth year. The other recorded details are left out.
    private func shown(_ question: Any?) -> Any? {
        guard let users = (question as? Object)?["chooseUser"] as? [Object] else { return question }
        return ["chooseUser": users.map { $0.filter { ["index", "remoteId", "initials", "birthYear"].contains($0.key) } }]
    }

    private func question(_ driver: any ScaleGattDriver) -> String {
        let open = (driver as? StandardWeightDriver)?.pendingInteraction
            ?? (driver as? StandardBeurerSanitasDriver)?.pendingInteraction
            ?? (driver as? BeurerSanitasDriver)?.pendingInteraction
        switch open {
        case nil: return normal(nil)
        case .stepOn?: return "stepOn"
        case .chooseUser(let users)?:
            return normal(["chooseUser": users.map { user -> Object in
                var item: Object = ["index": user.slot]
                item["remoteId"] = user.beurerId.map { "\($0)" }
                item["initials"] = user.initials
                item["birthYear"] = user.birthYear
                return item
            }])
        }
    }

    private func issue(_ driver: any ScaleGattDriver) -> String {
        let open = (driver as? StandardWeightDriver)?.session.issue
            ?? (driver as? StandardBeurerSanitasDriver)?.session.issue
            ?? (driver as? BeurerSanitasDriver)?.issue
        switch open {
        case nil: return normal(nil)
        case .profileRequired?: return "profileRequired"
        case .consentRejected?: return "consentRejected"
        case .registerFailed(let code)?: return normal(["registerFailed": code])
        }
    }

    private func compare(_ readings: [ScaleMeasurement], _ expected: [Object], _ label: String, olderBeurer: Bool) {
        XCTAssertEqual(readings.count, expected.count, label)
        for (reading, item) in zip(readings, expected) {
            var want = item.compactMapValues { ($0 as? NSNumber)?.doubleValue }
            // Decision 1: values that cannot be a living person's, and the older Beurer bone whatever it is.
            if let fat = want["bodyFatPercent"], fat < 3 || fat > 75 { want["bodyFatPercent"] = nil }
            if let muscle = want["musclePercent"], muscle > 100 { want["musclePercent"] = nil }
            if olderBeurer { want["boneKg"] = nil }
            func check(_ value: Double?, _ key: String, _ accuracy: Double) {
                guard let value, let goal = want[key] else { return XCTAssertEqual(value, want[key], "\(label) \(key)") }
                XCTAssertEqual(value, goal, accuracy: accuracy, "\(label) \(key)")
            }
            check(reading.weightKg, "weightKg", 0.001)
            check(reading.boneKg, "boneKg", 0.001)
            check(reading.fatFreeMassKg, "fatFreeMassKg", 0.001)
            check(reading.bodyFatPercent, "bodyFatPercent", 0.01)
            check(reading.waterPercent, "waterPercent", 0.01)
            check(reading.musclePercent, "musclePercent", 0.01)
            check(reading.resistanceOhm, "resistanceOhm", 0.1)
            check(reading.visceralFat, "visceralFat", 0.01)
            check(reading.timestamp?.timeIntervalSince1970, "takenAt", 0.001)
            XCTAssertNil(reading.basalMetabolismKcal, label)
            XCTAssertNil(reading.heartRate, label)
        }
    }
}
