import Foundation

/// The characteristics of the WSP family that Aura knows.
enum HuaweiWspPlace: String, CaseIterable, Sendable {
    case challenge = "02B2A08E-F8B0-4047-B1FD-F4E0EFEEE679"
    case proof = "32330A04-15D9-421A-91C5-2A2D5C7525C9"
    case workKey = "A3D330F8-B84F-4F48-A78C-F8D1E33B597A"
    case binding = "42596CBE-D291-4DA3-8CA6-D1AE5D1C9174"
    case profile = "8CC61D7D-66C0-4802-89C3-38C5A163592E"
    case manager = "4338C65E-ED8E-4085-BBEA-A25E33CA6B54"
    case clock = "2A2B"
    case modelId = "75143E79-F878-4A00-A628-EDC40509DE7E"
    case version = "1F5D3D5C-496D-4290-AF03-C7A8D5419741"
    case unit = "7E6DBC73-42E7-45B9-A6EC-6AA2D7834695"
    case poll = "BFC36F6E-4150-4A4B-9052-3D359E52962E"
    case status = "BA216311-1787-472B-BEF6-3EB29E62293E"
    case body = "2A9C"
    case weight = "2A9D"
    case live = "46797C17-D639-488D-9476-4789E8472878"
    case memory = "0212F42A-5F19-4BC1-BA52-D7EC7CCB71A4"

    var service: String {
        switch self {
        case .challenge, .proof, .workKey, .binding, .profile, .manager: "181C"
        case .clock, .modelId, .version, .unit, .poll, .status: "1805"
        case .body, .live, .memory: "181B"
        case .weight: "181D"
        }
    }

    /// Where the scale may send a message without a frame. The login never does.
    var allowsBareMessage: Bool {
        switch self {
        case .challenge, .proof, .workKey, .clock, .version, .unit: false
        default: true
        }
    }
}

/// One connection to a WSP scale: login, then the weigh-in and the scale's memory.
struct HuaweiWspSession: Sendable {
    private enum Phase { case idle, withoutKeys, challenge, proof, workKey, manager, profile, measuring, refused }
    /// What the wake-up asked for last was meant for. Cleared once it is no longer needed, so a late one does nothing.
    private enum Wake { case managerTimeout, profileTimeout, repeatStatus, readMemory, watch }

    private static let mostStatusQuestions = 30
    private static let mostRecordsPerQuestion = 64

    private(set) var model: HuaweiWspModel
    /// Set by tests. Otherwise every connection draws its own values.
    private let fixedRandom: HuaweiWspRandom?

    private var random: HuaweiWspRandom
    private var phase = Phase.idle
    private var wake: Wake?
    private var keys: HuaweiWspKeys?
    private var scaleChallenge: [UInt8] = []
    private var workCipher: HuaweiWspCipher?
    private var managerId: String?
    private var joiners: [HuaweiWspPlace: HuaweiWspJoiner] = [:]

    private var statusQuestions = 0
    private var askedForLiveWithoutKeys = false
    private var weighIn = WeighIn()
    private var askedMemory = false
    private var recordsSinceQuestion = 0
    private var seenRecords: Set<HuaweiWspRecord> = []

    /// A weigh-in on a Scale 3 is over when both parts have come, in either order.
    private struct WeighIn: Sendable {
        var hasReading = false
        var isDone = false
        var isFinished = false
        var askedAgain = false
    }

    init(model: HuaweiWspModel, random: HuaweiWspRandom? = nil) {
        self.model = model
        fixedRandom = random
        self.random = random ?? .fresh()
    }

    // MARK: Events

    mutating func prepare(_ ad: ScaleAdvertisement) { model = model.replaced(by: .recognise(ad)) }

    mutating func start(_ context: ScaleGattContext) -> ScaleGattOutput {
        self = HuaweiWspSession(model: model, random: fixedRandom)
        var out = ScaleGattOutput()
        out.commands = HuaweiWspPlace.allCases.filter { context.characteristics.contains($0.rawValue) }
            .map { .subscribe(service: $0.service, characteristic: $0.rawValue) }
        keys = HuaweiWspKeys(saved: context.saved)
        ask(.challenge, &out, context)
        if keys == nil {
            phase = .withoutKeys
            send(HuaweiClock.message(context.now), to: .clock, &out, context)
        } else {
            phase = .challenge
        }
        return out
    }

    mutating func wakeUp(_ context: ScaleGattContext) -> ScaleGattOutput {
        var out = ScaleGattOutput()
        guard let reason = wake else { return out }
        wake = nil
        switch reason {
        case .managerTimeout: sendProfile(&out, context)
        case .profileTimeout: beginMeasuring(&out, context)
        case .repeatStatus: repeatStatus(&out, context)
        case .readMemory:
            askMemory(&out, context)
            statusQuestions = 0
            sleep(2.75, .watch, &out)
        case .watch:
            statusQuestions += 1
            ask(.poll, &out, context)
            // Nobody else steps on any more. Without an end the questions would go on until the battery is empty.
            if statusQuestions < Self.mostStatusQuestions { sleep(3, .watch, &out) } else { out.finished = true }
        }
        return out
    }

    mutating func receive(_ characteristic: String, _ bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        var out = ScaleGattOutput()
        guard let place = HuaweiWspPlace(rawValue: characteristic.uppercased()), let first = bytes.first else { return out }
        if first == 0xBD || first == 0xCD {
            guard let message = joiners[place, default: HuaweiWspJoiner()].add(bytes) else { return out }
            if !message.encrypted {
                handle(message.body, at: place, &out, context)
            } else if let body = workCipher?.open(message.body) {
                handle(body, at: place, &out, context)
            }
        } else if place == .weight || place == .body {
            handleStandard(bytes, at: place, &out, context)
        } else if place.allowsBareMessage {
            handle(bytes, at: place, &out, context)
        }
        // After a refused login the scale is not the owner's, or the keys are wrong: write nothing more.
        if phase == .refused { out.commands = [] }
        return out
    }

    private mutating func handle(_ body: [UInt8], at place: HuaweiWspPlace, _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        switch place {
        case .challenge: handleChallenge(body, &out, context)
        case .proof: handleProof(body, &out, context)
        case .workKey: handleWorkKeyAnswer(body, &out, context)
        case .manager: handleManager(body, &out, context)
        case .profile: if phase == .profile { beginMeasuring(&out, context) }
        case .modelId: model = model.replaced(by: .fromModelId(body))
        case .poll, .status: handleStatus(body, &out, context)
        case .live, .binding, .weight, .body: handleLive(body, &out, context)
        case .memory: handleStored(body, &out, context)
        case .clock, .version, .unit: break
        }
    }

    // MARK: Login

    private mutating func handleChallenge(_ body: [UInt8], _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard body.count >= 16 else { return }
        if phase == .withoutKeys, !askedForLiveWithoutKeys {
            // Without keys there is no answer to it. The live record may still come unencrypted.
            askedForLiveWithoutKeys = true
            ask(.live, &out, context)
        }
        guard phase == .challenge, let keys else { return }
        scaleChallenge = Array(body.prefix(16))
        phase = .proof
        send(random.ourNonce + keys.ourProof(challenge: scaleChallenge, nonce: random.ourNonce), to: .proof, &out, context)
    }

    private mutating func handleProof(_ body: [UInt8], _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard phase == .proof, body.count >= 32, let keys else { return }
        guard Array(body.prefix(32)) == keys.scaleProof(challenge: scaleChallenge, nonce: random.ourNonce),
              let address = HuaweiSaved.address(context.saved[HuaweiKeys.address]),
              let rootCipher = HuaweiWspCipher(key: keys.rootKey(address: address)),
              let workCipher = HuaweiWspCipher(key: random.workKey) else {
            phase = .refused
            return
        }
        self.workCipher = workCipher
        phase = .workKey
        send(rootCipher.seal(random.workKey, iv: random.workKeyIV), to: .workKey, encrypted: true, &out, context)
    }

    private mutating func handleWorkKeyAnswer(_ body: [UInt8], _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard phase == .workKey, let answer = body.first else { return }
        guard answer == 0 else { phase = .refused; return }
        send(HuaweiClock.message(context.now), to: .clock, &out, context)
        guard context.characteristics.contains(HuaweiWspPlace.manager.rawValue) else { return sendProfile(&out, context) }
        phase = .manager
        ask(.manager, &out, context)
        sleep(2.5, .managerTimeout, &out)
    }

    private mutating func handleManager(_ body: [UInt8], _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        if body.count > 30 {
            managerId = HuaweiWspText.ended(body.prefix(30)).flatMap(HuaweiWspText.ascii)
        } else if !body.isEmpty {
            return
        }
        if phase == .manager { sendProfile(&out, context) }
    }

    private mutating func sendProfile(_ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard context.characteristics.contains(HuaweiWspPlace.profile.rawValue), let workCipher else { return beginMeasuring(&out, context) }
        phase = .profile
        let body = HuaweiWspProfile.body(managerId: managerId ?? ownManagerId(&out, context), user: context.user, model: model, saved: context.saved)
        send(workCipher.seal(body, iv: random.profileIV), to: .profile, encrypted: true, &out, context)
        sleep(3, .profileTimeout, &out)
    }

    private func ownManagerId(_ out: inout ScaleGattOutput, _ context: ScaleGattContext) -> String {
        if let saved = context.saved[HuaweiKeys.managerId], !saved.isEmpty { return saved }
        out.save[HuaweiKeys.managerId] = random.managerId
        return random.managerId
    }

    // MARK: Measuring

    private mutating func beginMeasuring(_ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        phase = .measuring
        askWeighIn(&out, context)
        for place in [HuaweiWspPlace.modelId, .manager, .version, .unit] { ask(place, &out, context) }
    }

    /// Asks for the live record and starts the questions for the status.
    private mutating func askWeighIn(_ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        weighIn = WeighIn()
        wake = nil
        ask(.live, &out, context)
        if context.characteristics.contains(HuaweiWspPlace.poll.rawValue) {
            statusQuestions = 1
            ask(.poll, &out, context)
            sleep(3, .repeatStatus, &out)
        } else {
            askMemory(&out, context)
        }
    }

    private mutating func repeatStatus(_ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        statusQuestions += 1
        ask(.poll, &out, context)
        if statusQuestions < Self.mostStatusQuestions {
            sleep(3, .repeatStatus, &out)
        } else {
            readWithoutWaiting(&out, context)
        }
    }

    private mutating func handleStatus(_ body: [UInt8], _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard phase == .measuring, let status = body.first else { return }
        if status == 1, model == .scale3, weighIn.isFinished {
            // Somebody else steps on.
            askWeighIn(&out, context)
        } else if status == 0, !weighIn.isFinished {
            weighIn.isDone = true
            if wake == .repeatStatus { wake = nil }
            if model == .scale3, weighIn.hasReading { finishWeighIn(&out, context) } else { readWithoutWaiting(&out, context) }
        }
    }

    /// The scale is done, or silent for too long. A Scale 3 may still owe its live record, the others keep the
    /// weigh-in in the memory.
    private mutating func readWithoutWaiting(_ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        if model == .scale3 {
            guard !weighIn.askedAgain else { return }
            weighIn.askedAgain = true
            if !weighIn.hasReading { ask(.live, &out, context) }
            askMemory(&out, context)
        } else if !askedMemory {
            askMemory(&out, context)
        }
    }

    private mutating func finishWeighIn(_ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        weighIn.isFinished = true
        ask(.poll, &out, context)
        // Protocol notes: the memory is asked for a quarter of a second after the status.
        sleep(0.25, .readMemory, &out)
    }

    private mutating func askMemory(_ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        askedMemory = true
        recordsSinceQuestion = 0
        ask(.memory, &out, context)
    }

    // MARK: Records

    private mutating func handleLive(_ body: [UInt8], _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard let record = HuaweiWspRecord.live(body), BodyLimits.weightKg.contains(record.weightKg) else { return }
        out.liveKg = record.weightKg
        guard model == .scale3 else { return }
        // The memory may hold this weigh-in too, with the first or a later weight. It must not come out twice.
        if !weighIn.isFinished { seenRecords.insert(record) }
        guard !weighIn.hasReading else { return }
        weighIn.hasReading = true
        // Without its date: the scale's clock can be behind, and the weigh-in is happening now.
        out.measurements = [record.measurement(model, user: context.user)]
        out.save[HuaweiKeys.lastWeight] = String(record.weightKg)
        if phase == .measuring, weighIn.isDone { finishWeighIn(&out, context) }
    }

    private mutating func handleStored(_ body: [UInt8], _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard let (record, isLast) = HuaweiWspRecord.stored(body) else { return }
        recordsSinceQuestion += 1
        // An unusable or repeated record is asked past too. Newer ones may be behind it.
        if !isLast, recordsSinceQuestion < Self.mostRecordsPerQuestion { send([0], to: .memory, &out, context) }
        guard BodyLimits.weightKg.contains(record.weightKg), let moment = record.moment, !RecordTime.isTooFarAhead(moment, now: context.now),
              seenRecords.insert(record).inserted else { return }
        var reading = record.measurement(model, user: context.user)
        reading.timestamp = moment
        out.measurements = [reading]
    }

    private func handleStandard(_ bytes: [UInt8], at place: HuaweiWspPlace, _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        let reading = place == .weight ? HuaweiWspStandardRecord.weight(bytes) : HuaweiWspStandardRecord.body(bytes, user: context.user)
        guard let reading else { return }
        if let moment = reading.timestamp, RecordTime.isTooFarAhead(moment, now: context.now) { return }
        out.measurements = [reading]
        // A record with a date may be an old one, so it does not become the last weight.
        if place == .weight, reading.timestamp == nil { out.save[HuaweiKeys.lastWeight] = String(reading.weightKg) }
    }

    // MARK: Sending

    private mutating func sleep(_ seconds: TimeInterval, _ reason: Wake, _ out: inout ScaleGattOutput) {
        wake = reason
        out.wakeAfter = seconds
    }

    /// A question is a message without a body.
    private func ask(_ place: HuaweiWspPlace, _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        send([], to: place, &out, context)
    }

    private func send(_ body: [UInt8], to place: HuaweiWspPlace, encrypted: Bool = false,
                      _ out: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard context.characteristics.contains(place.rawValue) else { return }
        out.commands += HuaweiWspFrame.cut(body, encrypted: encrypted).map {
            .write(service: place.service, characteristic: place.rawValue, bytes: $0, withResponse: true)
        }
    }
}
