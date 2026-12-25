import Foundation

/// A characteristic with the service it is in.
struct StandardScaleChannel: Equatable, Sendable {
    let service: String
    let characteristic: String

    static let weight = Self(service: "181D", characteristic: "2A9D")
    static let composition = Self(service: "181B", characteristic: "2A9C")
    static let userControl = Self(service: "181C", characteristic: "2A9F")
    static let userDataChanged = Self(service: "181C", characteristic: "2A99")
    static let birthDate = Self(service: "181C", characteristic: "2A85")
    static let gender = Self(service: "181C", characteristic: "2A8C")
    static let height = Self(service: "181C", characteristic: "2A8E")
    static let currentTime = Self(service: "1805", characteristic: "2A2B")
}

/// The Bluetooth SIG weight, body composition and user data services, shared by every driver that uses them.
/// Source: the standard's service descriptions and the protocol notes.
struct StandardScaleSession: Sendable {
    enum Key {
        static let slot = "slot"
        static func consent(_ slot: Int) -> String { "consent.\(slot)" }
    }

    /// Set in the step in which the scale accepts the wearer's code.
    enum Accepted: Equatable { case knownUser, newUser }

    private struct Consent: Equatable, Sendable {
        let slot: Int
        let code: Int
    }

    private enum Request {
        static let register: UInt8 = 1, consent: UInt8 = 2, listUsers: UInt8 = 4
        static let answer: UInt8 = 0x20
    }

    private enum Result {
        static let success = 1, notAuthorised = 5
    }

    /// The scale sends a weigh-in's packets within moments of each other.
    private static let packetWait: TimeInterval = 5
    /// FF stands for "unknown user" and is never a slot.
    private static let slots = 0...254

    var profile: ScaleUserProfile?
    /// Tests set these two.
    var timeZone: TimeZone?
    var randomCode: @Sendable () -> Int = { Int.random(in: 0...9999) }

    private(set) var question: ScaleUserInteraction?
    private(set) var issue: StandardScaleIssue?
    /// Sent apart from the weigh-in by some models. Belongs to the next weigh-in that ends, whoever's it is.
    var visceralFat: Double?

    private var memory = StandardScaleMemory()
    private var weighIn = StandardScaleWeighIn()
    private var registeringCode: Int?
    private var consent: Consent?
    private var consentAccepted = false
    /// The scale has answered a registration. Asking again could fill every slot of a shared scale, because
    /// the app answers each question with a new user.
    private var registrationAnswered = false
    /// A user Aura has just added and whose details the scale does not have yet.
    private var slotWithoutDetails: Int?

    init(profile: ScaleUserProfile?) { self.profile = profile }

    // MARK: Events

    mutating func connected(alsoSubscribe extra: [StandardScaleChannel] = [], _ context: ScaleGattContext) -> ScaleGattOutput {
        forgetConnection()
        var output = ScaleGattOutput()
        for channel in [.weight, .composition, .userControl] + extra {
            subscribe(channel, &output, context)
        }
        write(StandardScaleClock.currentTime(context.now, timeZone: timeZone ?? .current), to: .currentTime, &output, context)
        guard has(.userControl, context) else { return output }
        if let known = linkedUser(context) {
            send(known, &output, context)
        } else if savedSlot(context) != nil {
            // Nobody can type the lost code in Aura, so the wearer registers again.
            forgetWearer(&output, context)
            ask([], context)
        } else {
            write([Request.listUsers], to: .userControl, &output, context)
        }
        return output
    }

    mutating func received(characteristic: String, bytes: [UInt8],
                           _ context: ScaleGattContext) -> (output: ScaleGattOutput, accepted: Accepted?) {
        let zone = timeZone ?? .current
        switch ScaleUUID.short(characteristic) {
        case StandardScaleChannel.weight.characteristic:
            return (take(StandardScalePacket.weight(bytes, timeZone: zone), context), nil)
        case StandardScaleChannel.composition.characteristic:
            return (take(StandardScalePacket.composition(bytes, timeZone: zone), context), nil)
        case StandardScaleChannel.userControl.characteristic:
            return controlAnswer(bytes, context)
        default:
            return (ScaleGattOutput(), nil)
        }
    }

    /// The wait is over or the link is gone: what has arrived is all there is.
    mutating func endWeighIn(_ context: ScaleGattContext) -> ScaleGattOutput {
        ScaleGattOutput(measurements: closeWeighIn(context))
    }

    private mutating func forgetConnection() {
        weighIn = StandardScaleWeighIn()
        visceralFat = nil
        registeringCode = nil
        consent = nil
        consentAccepted = false
        question = nil
        issue = nil
    }

    // MARK: Weigh-ins

    private mutating func take(_ packet: StandardScalePacket?, _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let packet else { return ScaleGattOutput() }
        var output = ScaleGattOutput()
        if !weighIn.belongs(packet) { output.measurements += closeWeighIn(context) }
        weighIn.add(packet)
        if weighIn.isComplete {
            output.measurements += closeWeighIn(context)
        } else {
            output.wakeAfter = Self.packetWait
        }
        return output
    }

    private mutating func closeWeighIn(_ context: ScaleGattContext) -> [ScaleMeasurement] {
        guard !weighIn.isEmpty else { return [] }
        let ended = weighIn
        let visceral = visceralFat
        weighIn = StandardScaleWeighIn()
        // Also for a relative's weigh-in: the value was theirs.
        visceralFat = nil
        guard !ended.isSomeoneElse(than: savedSlot(context)), var reading = ended.reading else { return [] }
        reading.visceralFat = visceral
        return StandardScaleReading.checked(reading, user: context.user, now: context.now).map { [$0] } ?? []
    }

    // MARK: Who the wearer is

    func isLinked(_ context: ScaleGattContext) -> Bool { linkedUser(context) != nil }

    private func savedSlot(_ context: ScaleGattContext) -> Int? {
        memory.number(Key.slot, context).flatMap { Self.slots.contains($0) ? $0 : nil }
    }

    private func savedCode(_ slot: Int, _ context: ScaleGattContext) -> Int? {
        memory.number(Key.consent(slot), context).flatMap { $0 <= 0xFFFF ? $0 : nil }
    }

    private func linkedUser(_ context: ScaleGattContext) -> Consent? {
        guard let slot = savedSlot(context), let code = savedCode(slot, context) else { return nil }
        return Consent(slot: slot, code: code)
    }

    private mutating func forgetWearer(_ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard let slot = savedSlot(context) else { return }
        if savedCode(slot, context) != nil {
            memory.save(StandardScaleMemory.forgotten, for: Key.consent(slot), in: &output)
        }
        memory.save(StandardScaleMemory.forgotten, for: Key.slot, in: &output)
        consent = nil
    }

    private func mayAsk(_ context: ScaleGattContext) -> Bool {
        registeringCode == nil && !registrationAnswered && !consentAccepted && has(.userControl, context)
    }

    private mutating func ask(_ users: [ScaleListedUser], _ context: ScaleGattContext) {
        guard mayAsk(context) else { return }
        switch question {
        case .chooseUser(let shown)? where users.isEmpty && !shown.isEmpty: return
        case .stepOn?: return
        default: question = .chooseUser(users)
        }
    }

    /// A list of users has arrived. A linked wearer needs no question.
    mutating func listed(_ users: [ScaleListedUser], _ context: ScaleGattContext) {
        if !isLinked(context) { ask(users, context) }
    }

    /// The scale has no users at all, so the saved one is gone too.
    mutating func listedNobody(_ context: ScaleGattContext) -> ScaleGattOutput {
        var output = ScaleGattOutput()
        guard mayAsk(context) else { return output }
        forgetWearer(&output, context)
        ask([], context)
        return output
    }

    /// Nil registers a new user, which the owner must have agreed to.
    mutating func chooseUser(slot: Int?, _ context: ScaleGattContext) -> ScaleGattOutput {
        var output = ScaleGattOutput()
        guard registeringCode == nil, has(.userControl, context) else { return output }
        guard let slot else {
            register(&output, context)
            return output
        }
        // Without a saved code the scale would refuse, and Aura has no place to type one.
        guard Self.slots.contains(slot), let code = savedCode(slot, context) else { return output }
        memory.save(String(slot), for: Key.slot, in: &output)
        question = nil
        send(Consent(slot: slot, code: code), &output, context)
        return output
    }

    private mutating func register(_ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        // A user stored without height or age would get wrong body values for good: details are sent only once.
        guard let profile, profile.birthday.isPlausible, BodyLimits.knowsBody(context.user) else {
            issue = .profileRequired
            // The app answers an open question after every output, and the answer would stay the same.
            question = nil
            return
        }
        let code = min(max(randomCode(), 0), 9999)
        registeringCode = code
        question = nil
        write([Request.register] + ScaleNumber.littleEndian16(code), to: .userControl, &output, context)
    }

    private mutating func send(_ user: Consent, _ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        consent = user
        write([Request.consent, UInt8(user.slot)] + ScaleNumber.littleEndian16(user.code), to: .userControl, &output, context)
    }

    // MARK: Answers of the User Control Point

    private mutating func controlAnswer(_ bytes: [UInt8],
                                        _ context: ScaleGattContext) -> (output: ScaleGattOutput, accepted: Accepted?) {
        guard bytes.count >= 3, bytes[0] == Request.answer else { return (ScaleGattOutput(), nil) }
        let result = Int(bytes[2])
        switch bytes[1] {
        case Request.register: return (registerAnswer(result, slot: bytes.count > 3 ? Int(bytes[3]) : nil, context), nil)
        case Request.consent: return consentAnswer(result, context)
        case Request.listUsers: return (listAnswer(result, Array(bytes[3...]), context), nil)
        default: return (ScaleGattOutput(), nil)
        }
    }

    private mutating func registerAnswer(_ result: Int, slot: Int?, _ context: ScaleGattContext) -> ScaleGattOutput {
        var output = ScaleGattOutput()
        // An answer nobody waits for must not move the wearer to another slot.
        guard let code = registeringCode else { return output }
        registeringCode = nil
        registrationAnswered = true
        guard result == Result.success, let slot, Self.slots.contains(slot) else {
            issue = .registerFailed(result)
            return output
        }
        memory.save(String(slot), for: Key.slot, in: &output)
        memory.save(String(code), for: Key.consent(slot), in: &output)
        slotWithoutDetails = slot
        send(Consent(slot: slot, code: code), &output, context)
        return output
    }

    private mutating func consentAnswer(_ result: Int, _ context: ScaleGattContext) -> (output: ScaleGattOutput, accepted: Accepted?) {
        var output = ScaleGattOutput()
        guard let asked = consent else { return (output, nil) }
        consent = nil
        switch result {
        case Result.success:
            consentAccepted = true
            issue = nil
            question = nil
            guard slotWithoutDetails == asked.slot else { return (output, .knownUser) }
            slotWithoutDetails = nil
            writeDetails(&output, context)
            question = .stepOn
            return (output, .newUser)
        case Result.notAuthorised:
            // Aura has no place to type a code, so the wearer can only register again.
            forgetWearer(&output, context)
            issue = .consentRejected
            question = nil
            ask([], context)
        default:
            break
        }
        return (output, nil)
    }

    private mutating func listAnswer(_ result: Int, _ data: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        if result == Result.success, data.first == 0 { return listedNobody(context) }
        var users: [ScaleListedUser] = []
        if result == Result.success, let count = data.first, data.count > Int(count) {
            users = data[1...Int(count)].map { ScaleListedUser(slot: Int($0)) }
        }
        // Refused or cut short: the list is unknown, which leaves registering.
        listed(users, context)
        return ScaleGattOutput()
    }

    private func writeDetails(_ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        if let birthday = profile?.birthday, birthday.isPlausible {
            write(ScaleNumber.littleEndian16(birthday.year) + [UInt8(birthday.month), UInt8(birthday.day)], to: .birthDate, &output, context)
        }
        write([context.user.male ? 0 : 1], to: .gender, &output, context)
        let height = ScaleNumber.whole(context.user.heightCm, in: 0...300)
        write(ScaleNumber.littleEndian16(height), to: .height, &output, context)
        // Last: it tells the scale that the user's data above has changed.
        write([1, 0, 0, 0], to: .userDataChanged, &output, context)
    }

    // MARK: Commands

    /// An empty list means the app does not know what the scale has.
    func has(_ channel: StandardScaleChannel, _ context: ScaleGattContext) -> Bool {
        context.characteristics.isEmpty
            || context.characteristics.contains { ScaleUUID.short($0) == channel.characteristic }
    }

    func subscribe(_ channel: StandardScaleChannel, _ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard has(channel, context) else { return }
        output.commands.append(.subscribe(service: channel.service, characteristic: channel.characteristic))
    }

    func write(_ bytes: [UInt8], to channel: StandardScaleChannel, _ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard has(channel, context) else { return }
        output.commands.append(.write(service: channel.service, characteristic: channel.characteristic,
                                      bytes: bytes, withResponse: true))
    }
}
