import XCTest
@testable import ScaleProtocol

/// The decisions that concern this group, people sharing a scale, and hostile input.
final class StandardDriverTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private let mira = ScaleUserProfile(name: "Mira Voss", birthday: .init(year: 1989, month: 7, day: 1))
    private let wearerId = "000001C72B904D3E", wearerNumber = "1954940996926"

    private func context(_ saved: [String: String] = [:], age: Int = 37, height: Double = 178, male: Bool = true,
                         characteristics: Set<String> = []) -> ScaleGattContext {
        ScaleGattContext(user: ScaleUser(age: age, male: male, heightCm: height), now: now,
                         characteristics: characteristics, saved: saved)
    }

    private func standard(_ profile: ScaleUserProfile? = nil) -> StandardWeightDriver {
        var driver = StandardWeightDriver(profile: profile)
        driver.session.timeZone = TimeZone(identifier: "UTC")
        driver.session.randomCode = { 4660 }
        return driver
    }

    private func newer(_ name: String, _ profile: ScaleUserProfile? = nil) -> StandardBeurerSanitasDriver {
        var driver = StandardBeurerSanitasDriver(profile: profile)
        driver.session.timeZone = TimeZone(identifier: "UTC")
        driver.session.randomCode = { 4660 }
        driver.prepare(advertisement: ScaleAdvertisement(name: name))
        return driver
    }

    private func writes(_ output: ScaleGattOutput) -> [[UInt8]] {
        output.commands.compactMap { if case .write(_, _, let bytes, _) = $0 { return bytes } else { return nil } }
    }

    private func send<Driver: ScaleGattDriver>(_ driver: inout Driver, _ characteristic: String, _ hex: String,
                                               _ context: ScaleGattContext) -> ScaleGattOutput {
        driver.received(characteristic: characteristic, bytes: ScaleBytes.hex(hex), context)
    }

    // MARK: Decision 1, values that cannot be true

    func testImpossibleValuesAreEmptyAndTheWeightStays() {
        // 80 kg, 90 % fat, 150 % muscle, soft lean 1 kg, water 90 kg.
        var driver = standard()
        _ = send(&driver, "2A9D", "00803E", context())
        let output = send(&driver, "2A9C", "90018403DC05C8005046", context())
        XCTAssertEqual(output.measurements, [ScaleMeasurement(weightKg: 80)])
    }

    func testBoneAboveSixKilogramsIsEmptyButLeanMassStays() {
        // 80 kg, 20 % fat, soft lean 50 kg would leave 14 kg of bone.
        var driver = standard()
        _ = send(&driver, "2A9D", "00803E", context())
        let reading = send(&driver, "2A9C", "8000C8001027", context()).measurements.first
        XCTAssertEqual(reading?.fatFreeMassKg ?? 0, 64, accuracy: 0.001)
        XCTAssertNil(reading?.boneKg)
    }

    func testMedisanaImpossibleValuesAreEmpty() {
        var driver = MedisanaBs44xDriver()
        _ = send(&driver, "8A21", "1D401F00FEC086FD6A", context())
        // 2.9 % fat, 409.5 % water, 40 % muscle, 6.1 kg bone.
        let reading = send(&driver, "8A22", "6F000000000000001D00FF0F90013D00", context()).measurements.first
        XCTAssertEqual(reading?.weightKg, 80)
        XCTAssertNil(reading?.bodyFatPercent)
        XCTAssertNil(reading?.waterPercent)
        XCTAssertEqual(reading?.musclePercent, 40)
        XCTAssertNil(reading?.boneKg)
    }

    // MARK: Decision 2, height or age unknown

    func testUnknownHeightOrAgeGivesWeightOnly() {
        for unknown in [context(age: 0), context(height: 0), context(height: .nan)] {
            var driver = standard()
            _ = send(&driver, "2A9D", "02803EEA070B120B0614", unknown)
            var expected = ScaleMeasurement(weightKg: 80)
            expected.timestamp = Date(timeIntervalSince1970: 1_794_999_980)
            XCTAssertEqual(send(&driver, "2A9C", "9003E000B01D7301582F5E24", unknown).measurements, [expected])

            var medisana = MedisanaBs44xDriver()
            _ = send(&medisana, "8A21", "1D401F00FEC086FD6A", unknown)
            var record = ScaleMeasurement(weightKg: 80)
            record.timestamp = now
            XCTAssertEqual(send(&medisana, "8A22", "6F00000000000000C80026029001" + "2300", unknown).measurements, [record])
        }
    }

    func testNobodyIsRegisteredWithoutHeightOrAge() {
        for unknown in [context(age: 0), context(height: 0), context(height: .infinity)] {
            var driver = standard(mira)
            XCTAssertEqual(driver.chooseUser(slot: nil, unknown), ScaleGattOutput())
            XCTAssertEqual(driver.session.issue, .profileRequired)
            XCTAssertNil(BeurerOlderDetails(profile: mira, user: unknown.user))
        }
    }

    /// The app may answer for as long as a question is open.
    func testARefusedRegistrationClosesTheQuestion() {
        func answers<Driver: ScaleGattDriver>(_ start: Driver, _ characteristic: String, _ frames: [String],
                                              _ context: ScaleGattContext) -> Int {
            var driver = start, count = 0
            _ = driver.connected(context)
            for frame in frames { _ = send(&driver, characteristic, frame, context) }
            while count < 10, let answer = driver.answerPendingUserQuestion(context) {
                XCTAssertEqual(answer, ScaleGattOutput())
                count += 1
            }
            return count
        }
        let agreed = ["allowRegister": "true"]
        let hello = ["E600", "E7F04F005A141401"]
        for unknown in [context(agreed, age: 0), context(agreed, height: 0)] {
            XCTAssertEqual(answers(standard(mira), "2A9F", ["20040100"], unknown), 1)
            XCTAssertEqual(answers(newer("BF720", mira), "0001", ["02"], unknown), 1)
            XCTAssertEqual(answers(BeurerSanitasDriver(profile: mira), "FFE1", hello + ["E7F0330000"], unknown), 1)
        }
        let highest = hello + ["E7F0330001", "E7340101FFFFFFFFFFFFFFFF4F545454"]
        XCTAssertEqual(answers(BeurerSanitasDriver(profile: mira), "FFE1", highest, context(agreed)), 1)
    }

    // MARK: Decision 3, records from the future

    func testRecordsMoreThanADayAheadAreSkipped() {
        // One day and one second ahead, then one day ahead.
        for (date, count) in [("EA070B130B0629", 0), ("EA070B130B0628", 1)] {
            var driver = standard()
            _ = send(&driver, "2A9D", "02803E" + date, context())
            XCTAssertEqual(driver.timerFired(context()).measurements.count, count, date)
        }
        for (raw, count) in [("41D8FE6A", 0), ("40D8FE6A", 1)] {
            var driver = MedisanaBs44xDriver()
            _ = send(&driver, "8A21", "1D401F00FE" + raw, context())
            XCTAssertEqual(driver.disconnected(context()).measurements.count, count, raw)
        }
    }

    func testPastLeapDayIsADate() {
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(StandardScaleClock.date([0xE8, 0x07, 2, 29, 12, 0, 0], at: 0, timeZone: utc)?.timeIntervalSince1970, 1_709_208_000)
        XCTAssertNil(StandardScaleClock.date([0xE9, 0x07, 2, 29, 12, 0, 0], at: 0, timeZone: utc))
        XCTAssertNil(StandardScaleClock.date([0xE9, 0x07, 2, 28, 24, 0, 0], at: 0, timeZone: utc))
    }

    // MARK: Whose weigh-in it is, standard services

    func testVisceralFatOfARelativeDoesNotReachTheWearer() {
        let mine = context(["slot": "2", "consent.2": "7"])
        var driver = newer("BF1000")
        _ = send(&driver, "0009", "7E49AB00A8000601F000E900", mine)
        _ = send(&driver, "2A9D", "04803E03", mine)
        XCTAssertEqual(send(&driver, "2A9C", "0000C800", mine).measurements, [])
        _ = send(&driver, "2A9D", "04003C02", mine)
        let reading = send(&driver, "2A9C", "0000C800", mine).measurements.first
        XCTAssertEqual(reading?.weightKg, 76.8)
        XCTAssertNil(reading?.visceralFat)
    }

    func testARelativesCompositionIsNotJoinedToTheWearersWeight() {
        let mine = context(["slot": "2", "consent.2": "7"])
        var driver = standard()
        _ = send(&driver, "2A9C", "0400C80003", mine)
        XCTAssertEqual(send(&driver, "2A9D", "04803E02", mine).measurements, [])
        XCTAssertEqual(driver.timerFired(mine).measurements, [ScaleMeasurement(weightKg: 80)])

        _ = send(&driver, "2A9D", "04803E02", mine)
        XCTAssertEqual(send(&driver, "2A9C", "0400C80003", mine).measurements, [ScaleMeasurement(weightKg: 80)])
        XCTAssertEqual(driver.timerFired(mine).measurements, [])
    }

    func testASplitCompositionAfterAWeightStaysOneWeighIn() {
        var driver = standard()
        _ = send(&driver, "2A9D", "00803E", context())
        let first = send(&driver, "2A9C", "0010C800", context())
        XCTAssertEqual(first.measurements, [])
        XCTAssertEqual(first.wakeAfter, 5)
        let readings = send(&driver, "2A9C", "00160000" + "8813" + "803E", context()).measurements
        XCTAssertEqual(readings.count, 1)
        XCTAssertEqual(readings.first?.bodyFatPercent, 20)
        XCTAssertEqual(readings.first?.resistanceOhm, 500)
        XCTAssertEqual(driver.timerFired(context()).measurements, [])
    }

    func testAPendingWeighInDoesNotReachTheNextConnection() {
        var driver = standard()
        _ = send(&driver, "2A9D", "00803E", context())
        _ = driver.connected(context())
        XCTAssertEqual(driver.timerFired(context()).measurements, [])
    }

    // MARK: Registering

    /// The app answers every open question with a new user, so a scale must not be able to raise them for ever.
    func testAScaleThatRefusesEveryCodeGetsOneRegistrationAtMost() {
        var saved = ["allowRegister": "true"], registrations = 0
        var driver = newer("BF720", mira)
        func handle(_ output: ScaleGattOutput) {
            saved.merge(output.save) { $1 }
            registrations += writes(output).filter { $0.first == 1 && $0.count == 3 }.count
            if let answer = driver.answerPendingUserQuestion(context(saved)) {
                saved.merge(answer.save) { $1 }
                registrations += writes(answer).filter { $0.first == 1 && $0.count == 3 }.count
            }
        }
        for _ in 0..<5 {
            handle(driver.connected(context(saved)))
            for frame in ["20040100", "20010103", "200205", "20040100", "20010104", "200205", "20040100"] {
                handle(send(&driver, "2A9F", frame, context(saved)))
                handle(send(&driver, "0001", "02", context(saved)))
            }
        }
        XCTAssertEqual(registrations, 1)
    }

    func testAnAnswerNobodyAskedForDoesNotMoveTheWearer() {
        let mine = context(["slot": "2", "consent.2": "7"])
        var driver = standard(mira)
        _ = driver.connected(mine)
        XCTAssertEqual(send(&driver, "2A9F", "20010105", mine), ScaleGattOutput())
        _ = send(&driver, "2A9F", "200201", mine)
        // Accepted: a list that comes late, or a second acceptance, changes nothing.
        XCTAssertEqual(send(&driver, "2A9F", "20040100", mine), ScaleGattOutput())
        XCTAssertEqual(send(&driver, "2A9F", "200201", mine), ScaleGattOutput())
        XCTAssertNil(driver.pendingInteraction)
    }

    func testDetailsFollowAfterTheLinkDroppedDuringRegistration() {
        var driver = standard(mira)
        _ = driver.connected(context())
        _ = driver.chooseUser(slot: nil, context())
        let saved = send(&driver, "2A9F", "20010103", context()).save
        XCTAssertEqual(saved, ["slot": "3", "consent.3": "4660"])
        _ = driver.disconnected(context(saved))
        _ = driver.connected(context(saved))
        XCTAssertEqual(writes(send(&driver, "2A9F", "200201", context(saved))).count, 4)
        // Once only.
        _ = driver.connected(context(saved))
        XCTAssertEqual(writes(send(&driver, "2A9F", "200201", context(saved))), [])
    }

    func testASlotIsRememberedBeforeTheAppHasStoredIt() {
        var driver = standard(mira)
        _ = driver.chooseUser(slot: nil, context())
        _ = send(&driver, "2A9F", "20010103", context())
        _ = send(&driver, "2A9D", "04803E04", context())
        XCTAssertEqual(driver.timerFired(context()).measurements, [])
    }

    func testAScaleWithoutUserControlIsNotAskedForAUser() {
        let bare = context(["slot": "2"], characteristics: ["2A9D"])
        var driver = standard(mira)
        XCTAssertEqual(driver.connected(bare), ScaleGattOutput(commands: [.subscribe(service: "181D", characteristic: "2A9D")]))
        XCTAssertNil(driver.pendingInteraction)
        XCTAssertEqual(driver.chooseUser(slot: nil, bare), ScaleGattOutput())
    }

    /// The factory's new name. A wearer registered as "Noop" keeps the saved slot and code.
    func testAWearerRegisteredUnderTheOldNameIsNotRegisteredAgain() {
        let linked = context(["allowRegister": "true", "slot": "2", "consent.2": "7031"])
        var driver = standard(ScaleUserProfile(name: "Aura", birthday: .init(year: 1989, month: 7, day: 1)))
        XCTAssertEqual(writes(driver.connected(linked)).last, [2, 2, 0x77, 0x1B])
        XCTAssertEqual(send(&driver, "2A9F", "200201", linked), ScaleGattOutput())
        XCTAssertNil(driver.answerPendingUserQuestion(linked))

        var older = BeurerSanitasDriver(profile: ScaleUserProfile(name: "Aura", birthday: .init(year: 1989, month: 7, day: 1)))
        let known = context(["allowRegister": "true", "remoteUserId": wearerNumber])
        _ = beurer(&older, ["E600", "E7F04F005A141401", "E7F0330001"], known)
        // The user is stored as "NOO".
        XCTAssertEqual(writes(send(&older, "FFE1", "E7340101" + wearerId + "4E4F4F59", known)).last,
                       ScaleBytes.hex("E741" + wearerId))
        XCTAssertNil(older.pendingInteraction)
    }

    func testRandomCodesStayInRange() {
        let session = StandardScaleSession(profile: nil)
        for _ in 0..<1000 { XCTAssertTrue((0...9999).contains(session.randomCode())) }
    }

    func testAnUnnamedAdvertisementKeepsTheModel() {
        var driver = newer("BF720")
        driver.prepare(advertisement: ScaleAdvertisement(name: "", serviceUUIDs: ["181D"]))
        XCTAssertTrue(writes(driver.connected(context())).contains([0]))
    }

    // MARK: Older Beurer

    /// Connects and sends the frames; returns the last output.
    @discardableResult
    private func beurer(_ driver: inout BeurerSanitasDriver, _ frames: [String], _ context: ScaleGattContext) -> ScaleGattOutput {
        var output = driver.connected(context)
        for frame in frames { output = send(&driver, "FFE1", frame, context) }
        return output
    }

    private func toStored(_ user: String) -> [String] {
        ["E600", "E7F04F005A141401", "E7F0330001", "E7340101" + wearerId + user]
    }

    /// A stored weigh-in of 80 kg with 20 % fat, taken at this time, as frames `first` and `first + 1`.
    private func storedFrames(_ time: UInt32, first: Int, of count: Int) -> [String] {
        let record = String(format: "%08X", time) + "0640" + "01F4" + "00C8" + "0226" + "0190" + "0106" + "06A408FC00F0"
        return [0, 1].map { half in
            String(format: "E742%02X%02X", count, first + half) + String(record.dropFirst(22 * half).prefix(22))
        }
    }

    func testARecordFromTheFutureIsSkippedAndDoesNotMoveTheMark() {
        let linked = context(["remoteUserId": wearerNumber])
        var driver = BeurerSanitasDriver()
        beurer(&driver, toStored("4F545454") + ["E7F04104"] + storedFrames(1_900_000_000, first: 1, of: 4), linked)
        var output = send(&driver, "FFE1", storedFrames(1_794_000_000, first: 3, of: 4)[0], linked)
        output = send(&driver, "FFE1", storedFrames(1_794_000_000, first: 3, of: 4)[1], linked)
        XCTAssertEqual(output.measurements.map(\.timestamp), [Date(timeIntervalSince1970: 1_794_000_000)])
        XCTAssertEqual(output.save, ["lastTimestamp": "1794000000"])
    }

    func testAMarkFromTheFutureDoesNotHoldBackNewWeighIns() {
        let linked = context(["remoteUserId": wearerNumber, "lastTimestamp": "1900000000"])
        var driver = BeurerSanitasDriver()
        let output = beurer(&driver, toStored("4F545454") + ["E7F04102"] + storedFrames(1_794_000_000, first: 1, of: 2), linked)
        XCTAssertEqual(output.measurements.count, 1)
        XCTAssertNil(output.measurements.first?.boneKg)
    }

    func testAnUnknownHeightGivesWeightOnlyOnTheOlderModels() {
        let linked = context(["remoteUserId": wearerNumber], height: 0)
        var driver = BeurerSanitasDriver()
        let reading = beurer(&driver, toStored("4F545454") + ["E7F04102"] + storedFrames(1_794_000_000, first: 1, of: 2), linked).measurements.first
        var expected = ScaleMeasurement(weightKg: 80)
        expected.timestamp = Date(timeIntervalSince1970: 1_794_000_000)
        XCTAssertEqual(reading, expected)
    }

    func testAnEarlyWeighInAndItsStoredCopyAreOne() {
        let linked = context(["remoteUserId": wearerNumber])
        var driver = BeurerSanitasDriver()
        let stored = storedFrames(1_794_999_990, first: 1, of: 2)
        let live = ["E759030101" + wearerId, "E7590302" + stored[0].dropFirst(8), "E7590303" + stored[1].dropFirst(8)]
        beurer(&driver, ["E600", "E7F04F005A141401"] + live + toStored("4F545454").dropFirst(), linked)
        _ = send(&driver, "FFE1", "E7F04102", linked)
        _ = send(&driver, "FFE1", stored[0], linked)
        XCTAssertEqual(send(&driver, "FFE1", stored[1], linked).measurements.count, 1)
        XCTAssertTrue(send(&driver, "FFE1", "E7F03600", linked).finished)
    }

    /// Two people can share initials and birth year. The details then tell them apart.
    func testAUserFoundByNameIsDroppedWhenTheDetailsDiffer() {
        let profile = ScaleUserProfile(name: "Otto", birthday: .init(year: 1984, month: 7, day: 1))
        let frames = toStored("4F545454") + ["E7F04102"] + storedFrames(1_794_000_000, first: 1, of: 2)
        // Height 178 cm; male, then female.
        for (sexByte, isWearer) in [("82", true), ("02", false)] {
            var driver = BeurerSanitasDriver(profile: profile)
            XCTAssertEqual(beurer(&driver, frames, context()).measurements, [])
            let output = send(&driver, "FFE1", "E7F036004F5454540311B2" + sexByte, context())
            XCTAssertEqual(output.measurements.count, isWearer ? 1 : 0)
            XCTAssertEqual(output.finished, isWearer)
            XCTAssertEqual(driver.pendingInteraction == nil, isWearer)
        }
    }

    func testPartsWithoutAnOwnerAreNobodys() {
        let linked = context(["remoteUserId": wearerNumber])
        var driver = BeurerSanitasDriver()
        beurer(&driver, toStored("4F545454") + ["E7F04100", "E7F03600", "E7F04000"], linked)
        let stored = storedFrames(1_794_999_990, first: 1, of: 2)
        _ = send(&driver, "FFE1", "E7590302" + stored[0].dropFirst(8), linked)
        let output = send(&driver, "FFE1", "E7590303" + stored[1].dropFirst(8), linked)
        XCTAssertEqual(output.measurements, [])
        XCTAssertTrue(output.finished)
    }

    func testAScaleThatRefusesToMeasureEndsTheSession() {
        let linked = context(["remoteUserId": wearerNumber])
        var driver = BeurerSanitasDriver()
        beurer(&driver, toStored("4F545454") + ["E7F04100"], linked)
        var rounds = 0, output = ScaleGattOutput()
        while !output.finished, rounds < 10 {
            _ = send(&driver, "FFE1", "E7F03600", linked)
            output = send(&driver, "FFE1", "E7F04001", linked)
            rounds += 1
        }
        XCTAssertEqual(rounds, 3)
        XCTAssertEqual(output.commands, [])
    }

    func testTheHighestPossibleIdDoesNotOverflow() {
        var driver = BeurerSanitasDriver(profile: mira)
        beurer(&driver, ["E600", "E7F04F005A141401", "E7F0330001", "E7340101FFFFFFFFFFFFFFFF4F545454"], context())
        XCTAssertEqual(driver.chooseUser(remoteId: nil, context()), ScaleGattOutput())
        XCTAssertEqual(driver.issue, .profileRequired)
    }

    func testAnEarlyWeighInNeverRepeatsAddingAUser() {
        var driver = BeurerSanitasDriver(profile: mira)
        beurer(&driver, ["E600", "E7F04F005A141401", "E7F0330000"], context())
        XCTAssertEqual(writes(driver.chooseUser(remoteId: nil, context())).first?.prefix(2), [0xE7, 0x31])
        let stored = storedFrames(1_794_999_990, first: 1, of: 2)
        var sent: [[UInt8]] = []
        for frame in ["E759030101" + wearerId, "E7590302" + stored[0].dropFirst(8), "E7590303" + stored[1].dropFirst(8)] {
            sent += writes(send(&driver, "FFE1", frame, context()))
        }
        XCTAssertEqual(sent.map { $0[1] }, [0xF1, 0xF1, 0xF1])
    }

    // MARK: Medisana

    func testAClockThatWasNeverSetDoesNotChangeTheChoice() {
        var driver = MedisanaBs44xDriver()
        driver.prepare(advertisement: ScaleAdvertisement(name: "0203B7"))
        XCTAssertEqual(send(&driver, "8A21", "1D401F00FEA00F0000", context()).save, [:])
    }

    func testAnOldUnixRecordCorrectsA2010Choice() {
        // 200 days old.
        let raw = UInt32(1_795_000_000 - 200 * 86_400)
        let time = (0..<4).map { String(format: "%02X", UInt8(truncatingIfNeeded: raw >> (8 * $0))) }.joined()
        var driver = MedisanaBs44xDriver()
        XCTAssertEqual(send(&driver, "8A21", "1D401F00FE" + time, context(["epochMode": "2010"])).save, ["epochMode": "unix"])
    }

    // MARK: Hostile input

    private var states: [(name: String, driver: any ScaleGattDriver, context: ScaleGattContext, characteristics: [String])] {
        let profile = ScaleUserProfile(name: "Mira", birthday: .init(year: .max, month: .min, day: .max))
        let all = ["2A9D", "2A9C", "2A9F", "0001", "0006", "0009", "000A", "FFE1", "8A21", "8A22", "FFF1"]
        var states: [(String, any ScaleGattDriver, ScaleGattContext, [String])] = []
        for profile in [mira, profile] {
            for saved in [["allowRegister": "true"],
                          ["allowRegister": "true", "slot": "2", "consent.2": "7", "remoteUserId": wearerNumber],
                          ["slot": "99999999999999999999", "consent.2": "x", "remoteUserId": "-1", "lastTimestamp": "x", "epochMode": "?"]] {
                states.append(("standard", standard(profile), context(saved), all))
                for name in ["BF720", "BF1000", "BF500"] {
                    states.append((name, newer(name, profile), context(saved), all))
                }
                states.append(("older", BeurerSanitasDriver(profile: profile), context(saved, height: .infinity), all))
                states.append(("older", BeurerSanitasDriver(profile: profile), context(saved), all))
                states.append(("medisana", MedisanaBs44xDriver(), context(saved), all))
            }
        }
        return states
    }

    /// Feeds a frame the way the app does, and checks what must hold whatever arrives.
    private func feed<Driver: ScaleGattDriver>(_ driver: inout Driver, _ characteristic: String, _ bytes: [UInt8],
                                               _ context: ScaleGattContext) {
        check(driver.received(characteristic: characteristic, bytes: bytes, context), Driver.self)
        if let answer = driver.answerPendingUserQuestion(context) { check(answer, Driver.self) }
    }

    private func check(_ output: ScaleGattOutput, _ driver: any ScaleGattDriver.Type) {
        XCTAssertLessThan(output.commands.count, 12)
        for bytes in writes(output) where driver == BeurerSanitasDriver.self {
            XCTAssertNotEqual(bytes.dropFirst().first, 0x43, "never deletes")
        }
        for reading in output.measurements {
            XCTAssertGreaterThan(reading.weightKg, 0)
            XCTAssertLessThanOrEqual(reading.timestamp ?? now, now.addingTimeInterval(86_400))
            if let fat = reading.bodyFatPercent { XCTAssertTrue((3...75).contains(fat)) }
            if let bone = reading.boneKg { XCTAssertTrue(bone > 0 && bone <= 6) }
            for share in [reading.waterPercent, reading.musclePercent].compactMap({ $0 }) { XCTAssertTrue(share > 0 && share <= 100) }
            if let lean = reading.fatFreeMassKg { XCTAssertTrue(lean > 0 && lean < reading.weightKg) }
        }
    }

    func testRandomBytes() {
        var random = SplitMix(state: 20_261_225)
        let starts: [[UInt8]] = [[], [0x20], [0x20, 1, 1], [0x20, 4, 1], [0xE7], [0xE7, 0xF0], [0xE7, 0x34], [0xE7, 0x42],
                                 [0xE7, 0x59], [0xE6], [0xFF, 0xFF], [0, 1], [1, 0], [0x7E], [0x1D]]
        for state in states {
            func run<Driver: ScaleGattDriver>(_ driver: Driver) {
                var driver = driver
                check(driver.connected(state.context), Driver.self)
                for round in 0..<3000 {
                    let characteristic = state.characteristics.randomElement(using: &random)!
                    let tail = (0..<Int.random(in: 0...24, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
                    feed(&driver, characteristic, starts.randomElement(using: &random)! + tail, state.context)
                    if round % 97 == 0 { check(driver.timerFired(state.context), Driver.self) }
                    if round % 211 == 0 {
                        check(driver.disconnected(state.context), Driver.self)
                        check(driver.connected(state.context), Driver.self)
                    }
                }
            }
            run(state.driver)
        }
    }

    /// Every message of the recorded kinds, cut at every length, in the state a real one arrives in.
    func testEveryMessageCutAtEveryLength() {
        let stored = storedFrames(1_794_999_990, first: 1, of: 2)
        let half = [String(stored[0].dropFirst(8)), String(stored[1].dropFirst(8))]
        let conversations: [(String, [(String, String)])] = [
            ("standard", [("2A9F", "200401020306"), ("2A9F", "20010102"), ("2A9F", "200201"),
                          ("2A9D", "0E1840EA070B120B0614010301F406"),
                          ("2A9C", "FE1FB700EA070B11072D0902F41C92017C2E9C31222F29230314803DF406")]),
            ("BF1000", [("0001", "00014F4C45BD07060EB80004"), ("0001", "01004F4C45BD07060EB80004"), ("0001", "01"),
                        ("0009", "7E49AB00A8000601F000E900"), ("000A", "3E7D017B0191016E010000")]),
            ("BF720", [("0001", "0001544F4DBB07051EB50002"), ("0001", "02")]),
            ("older", [("FFE1", "E600"), ("FFE1", "E7F04F005A14140400000005"), ("FFE1", "E7F04D00"), ("FFE1", "E7F0330001"),
                       ("FFE1", "E7340101" + wearerId + "4D495259"), ("FFE1", "E7F04102"), ("FFE1", stored[0]), ("FFE1", stored[1]),
                       ("FFE1", "E7F036004D4952590001B282"), ("FFE1", "E7F04000"), ("FFE1", "E758010640"),
                       ("FFE1", "E759030101" + wearerId), ("FFE1", "E7590302" + half[0]), ("FFE1", "E7590303" + half[1])]),
            ("medisana", [("8A21", "1D2B2000FE8486FD6A0000000001"), ("8A22", "6F8486FD6A01F406ECF024F295F122F0")]),
        ]
        for state in states {
            func run<Driver: ScaleGattDriver>(_ start: Driver, _ messages: [(String, String)]) {
                for (place, message) in messages.enumerated() {
                    let bytes = ScaleBytes.hex(message.1)
                    for length in 0...bytes.count {
                        var driver = start
                        _ = driver.connected(state.context)
                        for earlier in messages[..<place] { feed(&driver, earlier.0, ScaleBytes.hex(earlier.1), state.context) }
                        feed(&driver, message.0, Array(bytes.prefix(length)), state.context)
                        for later in messages[place...] { feed(&driver, later.0, ScaleBytes.hex(later.1), state.context) }
                        check(driver.timerFired(state.context), Driver.self)
                        check(driver.disconnected(state.context), Driver.self)
                    }
                }
            }
            for (name, messages) in conversations where name == state.name { run(state.driver, messages) }
        }
    }

    func testAbsurdClocks() {
        for time in [-1e12, 0, 1e12] {
            let odd = ScaleGattContext(user: context().user, now: Date(timeIntervalSince1970: time))
            for state in states {
                var driver = state.driver
                _ = driver.connected(odd)
                _ = driver.received(characteristic: "FFE1", bytes: [0xE6, 0], odd)
            }
        }
    }
}

/// Repeatable random numbers for the tests.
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
