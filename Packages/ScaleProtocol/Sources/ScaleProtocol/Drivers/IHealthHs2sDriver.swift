import Foundation

/// iHealth HS2S, HS2S Pro and the Wyze Scale. Source: protocol notes, section 4.
///
/// Both sides prove they know the key, the phone names its user, then the scale hands over stored weigh-ins and
/// the live one. Each phone message answers the scale's message before it.
public struct IHealthHs2sDriver: ScaleGattDriver {
    public let id = "ihealth-hs2s"
    public let displayName = "iHealth HS2S / Wyze Scale"

    enum SavedKey {
        /// Entered by the owner of a Wyze scale.
        static let deviceKey = "hs2s_device_key"
        static let userNumber = "hs2s_user_id"
        static let userName = "hs2s_user_name"
        static let lastWeight = "hs2s_last_weight"
        static let lastTime = "hs2s_last_epoch"
    }

    /// The nine letters before the user number. The scale keeps its records under both together.
    static let newUserName = "AuraScale"
    /// Letters registered by earlier versions. A wearer who has them keeps them: other ones would make a second
    /// user on the scale and lose the first one's records.
    static let earlierUserName: [UInt8] = [0x6F, 0x70, 0x65, 0x6E, 0x53, 0x63, 0x61, 0x6C, 0x65]

    /// The link has to live long enough to carry the last answer. The scale files an unanswered result as unread.
    private static let finishDelay: TimeInterval = 1

    private struct Session {
        let model: IHealthHs2sModel
        let challenge: [UInt8]
        let userId: [UInt8]
        /// The saved mark as it was when the connection began, or nil when none can be trusted.
        let earlierMark: Int?
        var newestTime: Int?
        var lastWeight: Double
        var nextSequence: UInt16 = 1
        var joiner = IHealthHs2sFrame.Joiner()
        var isScaleBusy = false
        var storedCount = 0
        var given: Set<[UInt8]> = []
        var finishAt: Date?
    }

    /// Nil before a connection and after it is over: nothing is answered then.
    private var session: Session?
    private let fixedChallenge: [UInt8]?
    private let fixedUserNumber: Int?

    public init() { self.init(challenge: nil, userNumber: nil) }

    /// Tests set the values that are otherwise drawn at random.
    init(challenge: [UInt8]?, userNumber: Int?) {
        fixedChallenge = challenge
        fixedUserNumber = userNumber
    }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        let name = ad.name.uppercased()
        if name == "WHSCL1" || name.hasPrefix("HS2S") { return true }
        let offered = Set(ad.serviceUUIDs.map { $0.uppercased() })
        return IHealthHs2sModel.allCases.contains { offered.contains($0.service) }
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        session = nil
        let present = Set(context.characteristics.map { $0.uppercased() })
        guard let model = IHealthHs2sModel.allCases.first(where: { present.contains($0.notifications) }) else {
            return ScaleGattOutput(finished: true)
        }
        var output = ScaleGattOutput(commands: [.subscribe(service: model.service, characteristic: model.notifications)])
        let userId = self.userId(context.saved, save: &output.save)
        let mark = Self.trustedMark(context)
        let savedWeight = context.saved[SavedKey.lastWeight].flatMap(Double.init) ?? 0
        session = Session(model: model, challenge: fixedChallenge ?? Self.randomChallenge(), userId: userId,
                          earlierMark: mark, newestTime: mark, lastWeight: savedWeight)
        if let challenge = session?.challenge { send(0xFA, challenge, into: &output) }
        return output
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        var output = ScaleGattOutput()
        guard let notifications = session?.model.notifications, characteristic.uppercased() == notifications else { return output }
        for frame in session?.joiner.add(bytes) ?? [] {
            answer(frame, context, into: &output)
            if output.finished { return output }
        }
        output.wakeAfter = session?.finishAt.map { max(0, $0.timeIntervalSince(context.now)) }
        return output
    }

    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput {
        guard let finishAt = session?.finishAt else { return ScaleGattOutput() }
        let left = finishAt.timeIntervalSince(context.now)
        guard left <= 0 else { return ScaleGattOutput(wakeAfter: left) }
        session = nil
        return ScaleGattOutput(finished: true)
    }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput {
        session = nil
        return ScaleGattOutput()
    }

    // MARK: Conversation

    private mutating func answer(_ frame: IHealthHs2sFrame, _ context: ScaleGattContext, into output: inout ScaleGattOutput) {
        guard let model = session?.model else { return }
        switch frame.command {
        case 0xFB:
            guard let proof = proof(for: frame.payload, saved: context.saved) else { return finish(&output) }
            send(0xFC, proof, into: &output)
        case 0xFE:
            finish(&output)
        case 0xFD:
            send(0x10, ScaleNumber.bigEndian32(ScaleNumber.unixSeconds(context.now)), into: &output)
        case 0x10:
            send(0x21, userRecord(context), into: &output)
        case 0x21:
            announceUser(context, into: &output)
        case 0x23:
            let isReady = frame.payload.first == 0
            session?.isScaleBusy = !isReady
            if isReady { askForStoredRecords(into: &output) }
        case 0x24:
            send(0x24, [], into: &output)
            if session?.isScaleBusy == true { announceUser(context, into: &output) }
        case 0x31:
            takeStored(IHealthHs2sStoredRecords(frame.payload, model: model), now: context.now, into: &output)
        case 0x41:
            send(0x41, [], into: &output)
        case 0x42:
            send(0x42, [], into: &output)
            if frame.payload.first == 0, let record = IHealthHs2sRecord(Array(frame.payload.dropFirst()), model: model) {
                give(record, now: context.now, into: &output)
            }
            session?.finishAt = context.now.addingTimeInterval(Self.finishDelay)
        default:
            // 40 is the live weight, whose layout is not certain. 32 would delete records: never sent.
            break
        }
    }

    private mutating func finish(_ output: inout ScaleGattOutput) {
        session = nil
        output.finished = true
    }

    /// The scale's challenge encrypted, once the scale has shown that it holds the same key.
    private func proof(for payload: [UInt8], saved: [String: String]) -> [UInt8]? {
        guard let session, payload.count >= 52 else { return nil }
        let ownerKey = HexText.key(saved[SavedKey.deviceKey])
        guard let key = session.model.sessionKey(seed: Array(payload[36..<52]), ownerKey: ownerKey),
              IHealthHs2sCipher.decrypt(Array(payload[16..<36]), key: key) == session.challenge else { return nil }
        return IHealthHs2sCipher.encrypt(Array(payload[0..<16]), key: key)
    }

    private mutating func announceUser(_ context: ScaleGattContext, into output: inout ScaleGattOutput) {
        send(0x23, [0x01] + userRecord(context), into: &output)
    }

    private mutating func askForStoredRecords(into output: inout ScaleGattOutput) {
        guard let session else { return }
        send(0x31, session.userId + ScaleNumber.bigEndian16(session.storedCount), into: &output)
    }

    private mutating func send(_ command: UInt8, _ payload: [UInt8], into output: inout ScaleGattOutput) {
        guard let model = session?.model, let sequence = session?.nextSequence else { return }
        session?.nextSequence = sequence &+ 2
        output.commands += IHealthHs2sFrame(command: command, payload: payload).pieces(sequence: sequence).map {
            .write(service: model.service, characteristic: model.writes, bytes: $0, withResponse: false)
        }
    }

    // MARK: Weigh-ins

    private mutating func takeStored(_ stored: IHealthHs2sStoredRecords, now: Date, into output: inout ScaleGattOutput) {
        guard let session else { return }
        let new = stored.records.filter { record in
            guard let time = record.time else { return false }   // cannot be told from one already taken
            return time > session.earlierMark ?? -1 && !RecordTime.isTooFarAhead(time, now: now)
        }
        for record in new.sorted(by: { ($0.time ?? 0) < ($1.time ?? 0) }) { give(record, now: now, into: &output) }

        // Records that were skipped count too: the scale numbers what it sent, not what was kept.
        let count = min(session.storedCount + stored.records.count, 0xFFFF)
        self.session?.storedCount = count
        // Without progress the same question would be asked for ever.
        if stored.hasMore, count > session.storedCount { askForStoredRecords(into: &output) }
    }

    /// Hands a weigh-in to the app once, and saves what the next connection needs.
    private mutating func give(_ record: IHealthHs2sRecord, now: Date, into output: inout ScaleGattOutput) {
        var reading = record.measurement
        guard BodyLimits.weightKg.contains(reading.weightKg), session?.given.insert(record.identity).inserted == true else { return }
        if let time = record.time, !RecordTime.isTooFarAhead(time, now: now) {
            reading.timestamp = Date(timeIntervalSince1970: Double(time))
            let newest = max(time, session?.newestTime ?? time)
            session?.newestTime = newest
            output.save[SavedKey.lastTime] = String(newest)
        }
        output.measurements.append(reading)
        session?.lastWeight = reading.weightKg
        output.save[SavedKey.lastWeight] = String(reading.weightKg)
    }

    /// A mark from a wrong clock would hide every later record, so it counts as none.
    private static func trustedMark(_ context: ScaleGattContext) -> Int? {
        guard let mark = context.saved[SavedKey.lastTime].flatMap(Int.init),
              !RecordTime.isTooFarAhead(mark, now: context.now) else { return nil }
        return mark
    }

    // MARK: User

    private func userId(_ saved: [String: String], save: inout [String: String]) -> [UInt8] {
        let name: [UInt8], number: Int
        if let known = saved[SavedKey.userNumber].flatMap(Int.init), (0...9_999_999).contains(known) {
            number = known
            name = saved[SavedKey.userName] == Self.newUserName ? Array(Self.newUserName.utf8) : Self.earlierUserName
        } else {
            // Random, because two phones on one scale must not have the same number.
            number = fixedUserNumber ?? Int.random(in: 1...9_999_999)
            name = Array(Self.newUserName.utf8)
            save[SavedKey.userNumber] = String(number)
            save[SavedKey.userName] = Self.newUserName
        }
        let digits = Array(String(number).utf8)
        return name + [UInt8](repeating: UInt8(ascii: "0"), count: max(0, 7 - digits.count)) + digits
    }

    private func userRecord(_ context: ScaleGattContext) -> [UInt8] {
        guard let session else { return [] }
        let user = context.user
        let weight = ScaleNumber.whole((session.lastWeight * 100).rounded(), in: 0...0xFFFF)
        let height = ScaleNumber.whole(user.heightCm, in: 0...255)
        let record = session.userId + ScaleNumber.bigEndian32(ScaleNumber.unixSeconds(context.now)) + ScaleNumber.bigEndian16(weight)
            + [user.male ? 1 : 0, UInt8(min(max(user.age, 0), 255)), UInt8(height), 0x01, 0x00]
        return session.model.sendsHeartRateFlag ? record + [0x00] : record
    }

    private static func randomChallenge() -> [UInt8] {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789".utf8)
        return (0..<16).map { _ in letters[Int.random(in: 0..<letters.count)] }
    }
}
