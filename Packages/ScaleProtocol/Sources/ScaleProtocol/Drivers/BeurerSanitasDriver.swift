import Foundation

/// Beurer BF700, BF710 and BF800, Runtastic Libra, Sanitas SBF70, SilverCrest SBF75 and Crane. One private
/// characteristic carries everything, and each request waits for its answer. Source: protocol notes.
///
/// The scale is shared: Aura adds a user only when told to, deletes nothing, and hands over only weigh-ins
/// that carry the wearer's own id.
public struct BeurerSanitasDriver: ScaleGattDriver {
    public let id = "beurer-sanitas"

    private static let service = "FFE0", characteristic = "FFE1"
    static let userKey = "remoteUserId", newestKey = "lastTimestamp", givenKey = "beurer.given"
    /// The id the first user of a scale gets.
    private static let firstUserId: UInt64 = 101
    private static let startAttempts = 3
    /// Frames are short, but a scale that never stops must not fill the memory.
    private static let heldLimit = 256

    /// What the driver waits for.
    private enum Stage: Equatable, Sendable {
        case notConnected, hello, status, users
        /// The owner has to say who the wearer is.
        case choosing
        case adding(UInt64)
        case stored, details, starting, measuring
        case ended
    }

    /// How sure it is that the wearer is this user of the scale.
    private struct Wearer: Equatable, Sendable {
        let id: UInt64
        /// Found by initials and birth year only, which two people can share.
        var isGuess = false
    }

    private let profile: ScaleUserProfile?
    private var model: BeurerOlderModel?
    private(set) var issue: StandardScaleIssue?
    public private(set) var pendingInteraction: ScaleUserInteraction?

    private var memory = StandardScaleMemory()
    private var stage = Stage.notConnected
    private var users: [BeurerOlderUser] = []
    private var wearer: Wearer?
    private var refusedStarts = 0
    private var handedOver = false
    private var held: [BeurerOlderWeighIn] = []
    private var storedHalves = BeurerOlderHalves()
    private var liveHalves = BeurerOlderHalves()
    private var liveOwner: UInt64?

    public init(profile: ScaleUserProfile? = nil) { self.profile = profile }

    public var displayName: String { model?.displayName ?? "Beurer / Sanitas" }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { BeurerOlderModel(name: ad.name) != nil }

    /// Only the name tells which start byte the scale listens to.
    public mutating func prepare(advertisement ad: ScaleAdvertisement) {
        model = BeurerOlderModel(name: ad.name) ?? model
    }

    // MARK: Events

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        forgetConnection()
        stage = .hello
        var output = ScaleGattOutput(commands: [.subscribe(service: Self.service, characteristic: Self.characteristic)])
        sendHello(&output)
        return output
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        var output = ScaleGattOutput()
        guard stage != .notConnected, stage != .ended, ScaleUUID.short(characteristic) == Self.characteristic,
              let frame = BeurerOlderFrame(bytes, startByte: startByte) else { return output }
        switch frame {
        case .hello:
            guard stage == .hello else { break }
            sendClock(context.now, &output)
            askStatus(&output)
        case .answer(let command, let data):
            answered(command, data, &output, context)
        case .liveWeight(let kg, let isSettling):
            if isSettling { output.liveKg = BodyLimits.possible(kg, BodyLimits.weightKg) }
        case .user(let part, let user):
            acknowledge(bytes, &output)
            guard stage == .users else { break }
            note(user)
            if part.isLast { findWearer(&output, context) }
        case .stored(let part, let half):
            acknowledge(bytes, &output)
            guard stage == .stored, let wearer else { break }
            if part.number % 2 == 1 {
                storedHalves.start(part, half)
            } else if let record = storedHalves.finish(part, half) {
                hold(BeurerOlderWeighIn(owner: wearer.id, isLive: false, record: record))
            }
            if part.isLast { storedEnded(&output, context) }
        case .live(let part, let body):
            livePart(part, body, bytes, &output, context)
        }
        return output
    }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput {
        // Stored ones are not lost: the date of the newest weigh-in has not moved, so they count as new next time.
        held.removeAll { !$0.isLive }
        stage = .notConnected
        var output = ScaleGattOutput()
        // Early live ones wait here for the end of the questions. Who the wearer is must be certain by now.
        // Older stored ones may still be on the scale, so the date stays where it is.
        if wearer?.isGuess == false { handOver(&output, context, movesDate: false) }
        held = []
        return output
    }

    /// Answers the open question. Nil adds a new user, which the owner must have agreed to.
    public mutating func chooseUser(remoteId: UInt64?, _ context: ScaleGattContext) -> ScaleGattOutput {
        var output = ScaleGattOutput()
        guard stage == .choosing else { return output }
        guard let remoteId else {
            addUser(&output, context)
            return output
        }
        guard users.contains(where: { $0.id == remoteId }) else { return output }
        link(remoteId, &output)
        issue = nil
        pendingInteraction = nil
        askDetails(&output)
        return output
    }

    private mutating func forgetConnection() {
        users = []
        wearer = nil
        refusedStarts = 0
        handedOver = false
        held = []
        storedHalves = BeurerOlderHalves()
        liveHalves = BeurerOlderHalves()
        liveOwner = nil
        issue = nil
        pendingInteraction = nil
    }

    // MARK: Answers

    /// Only the answer to the open request moves the conversation on.
    private mutating func answered(_ command: UInt8, _ data: [UInt8], _ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        switch (stage, command) {
        case (.status, BeurerOlderCommand.status):
            if data.count >= 5 { askUsers(&output) }
        case (.users, BeurerOlderCommand.listUsers):
            guard data.count >= 2 else { return }
            if data[1] == 0 { findWearer(&output, context) }
        case (.stored, BeurerOlderCommand.stored):
            guard let count = data.first else { return }
            if count == 0 { storedEnded(&output, context) }
        case (.details, BeurerOlderCommand.details):
            detailsKnown(data, &output, context)
        case (.adding(let id), BeurerOlderCommand.addUser):
            guard let result = data.first else { return }
            added(id, result, &output)
        case (.starting, BeurerOlderCommand.startMeasuring):
            guard let result = data.first else { return }
            if result == 0 { stage = .measuring } else { startRefused(&output) }
        default:
            break
        }
    }

    private mutating func detailsKnown(_ details: [UInt8], _ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        if wearer?.isGuess == true, BeurerOlderDetails.contradict(details, context.user) {
            // Someone else with the same initials and birth year: none of this is the wearer's.
            wearer = nil
            held.removeAll { !$0.isLive }
            askWhoIsWearing()
            return
        }
        handOver(&output, context)
        if handedOver { end(&output) } else { startMeasuring(&output) }
    }

    /// The scale can refuse for good, so asking again has an end.
    private mutating func startRefused(_ output: inout ScaleGattOutput) {
        refusedStarts += 1
        if refusedStarts < Self.startAttempts { askDetails(&output) } else { end(&output) }
    }

    private mutating func end(_ output: inout ScaleGattOutput) {
        stage = .ended
        output.finished = true
    }

    // MARK: Who the wearer is

    private mutating func note(_ user: BeurerOlderUser) {
        if let known = users.firstIndex(where: { $0.id == user.id }) {
            users[known] = user
        } else if users.count < Int(UInt8.max) {
            users.append(user)
        }
    }

    private mutating func findWearer(_ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        let saved = memory.text(Self.userKey, context).flatMap { UInt64($0) }
        if let known = users.first(where: { $0.id == saved }) {
            wearer = Wearer(id: known.id)
        } else if let profile, let match = users.first(where: { $0.looksLike(profile) }) {
            wearer = Wearer(id: match.id, isGuess: true)
        } else {
            askWhoIsWearing()
            return
        }
        askStored(&output)
    }

    private mutating func askWhoIsWearing() {
        stage = .choosing
        pendingInteraction = .chooseUser(users.enumerated().map { place, user in
            ScaleListedUser(slot: place + 1, beurerId: user.id, initials: user.initials, birthYear: user.birthYear)
        })
    }

    private mutating func link(_ id: UInt64, _ output: inout ScaleGattOutput) {
        wearer = Wearer(id: id)
        memory.save(String(id), for: Self.userKey, in: &output)
    }

    private mutating func addUser(_ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        pendingInteraction = nil
        guard let id = freeId, let profile, let details = BeurerOlderDetails(profile: profile, user: context.user) else {
            // Nothing the owner answers now can change this, and the app answers an open question again and again.
            issue = .profileRequired
            return
        }
        issue = nil
        stage = .adding(id)
        send([BeurerOlderCommand.addUser] + BeurerOlderNumber.bytes(id) + details.bytes, &output)
    }

    private var freeId: UInt64? {
        guard let highest = users.map(\.id).max() else { return Self.firstUserId }
        return highest == .max ? nil : highest + 1
    }

    private mutating func added(_ id: UInt64, _ result: UInt8, _ output: inout ScaleGattOutput) {
        guard result == 0 else {
            // Asking again could end in a second user, so this connection does nothing more.
            stage = .ended
            issue = .registerFailed(Int(result))
            return
        }
        // No earlier weigh-in can be for a user who did not exist.
        held = []
        link(id, &output)
        pendingInteraction = .stepOn
        startMeasuring(&output)
    }

    // MARK: Weigh-ins

    private mutating func livePart(_ part: BeurerOlderFrame.Part, _ body: [UInt8], _ frame: [UInt8],
                                   _ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        if part.number == 1 {
            // Byte 4 is something else; the person's id follows it.
            guard let owner = BeurerOlderNumber.u64(body, 1) else { return }
            acknowledge(frame, &output)
            liveOwner = owner
            liveHalves = BeurerOlderHalves()
            return
        }
        acknowledge(frame, &output)
        guard part.isLast else {
            liveHalves.start(part, body)
            return
        }
        if let record = liveHalves.finish(part, body), let owner = liveOwner {
            hold(BeurerOlderWeighIn(owner: owner, isLive: true, record: record))
        }
        liveOwner = nil
        liveEnded(&output, context)
    }

    private mutating func liveEnded(_ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        switch stage {
        case .starting, .measuring:
            // Whoever it was for: the scale measures once per start.
            handOver(&output, context)
            end(&output)
        // Someone stepped on early. The scale may have dropped the request it was busy with, so it is sent
        // again. Adding a user is not: that could add two.
        case .hello:
            sendHello(&output)
        case .status, .users:
            askStatus(&output)
        case .stored:
            askStored(&output)
        case .details:
            askDetails(&output)
        case .notConnected, .choosing, .adding, .ended:
            break
        }
    }

    private mutating func hold(_ weighIn: BeurerOlderWeighIn?) {
        guard let weighIn else { return }
        if held.count >= Self.heldLimit { held.removeFirst() }
        held.append(weighIn)
    }

    private mutating func storedEnded(_ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        // A guessed wearer's weigh-ins wait for the details, which can prove the guess wrong.
        if wearer?.isGuess != true { handOver(&output, context) }
        askDetails(&output)
    }

    /// Hands over what is held for the wearer, oldest first, and drops the rest. Stored weigh-ins come again on
    /// every connection, so only those after the newest one handed over count. That date moves once at the end:
    /// moving it with each record would lose older ones that follow in the same transfer.
    private mutating func handOver(_ output: inout ScaleGattOutput, _ context: ScaleGattContext, movesDate: Bool = true) {
        guard let wearer else { return }
        let newest = newestHandedOver(context)
        var given = RecordTime.given(memory.text(Self.givenKey, context)), last: Int?, newestGiven: Int?
        let before = given
        for weighIn in held.sorted(by: { $0.seconds < $1.seconds }) where weighIn.owner == wearer.id {
            guard weighIn.isLive || weighIn.seconds > newest ?? -1,
                  // The scale also stores a copy of a live weigh-in.
                  last != weighIn.seconds, !given.contains(weighIn.seconds),
                  let reading = StandardScaleReading.checked(weighIn.reading, isLive: weighIn.isLive, user: context.user, now: context.now)
            else { continue }
            output.measurements.append(reading)
            last = weighIn.seconds
            // A date ahead would hold back every weigh-in until then.
            if movesDate, reading.timestamp != nil { newestGiven = last } else { given.append(weighIn.seconds) }
        }
        held = []
        if last != nil { handedOver = true }
        if given != before { memory.save(RecordTime.text(given: given), for: Self.givenKey, in: &output) }
        if let newestGiven, newestGiven > newest ?? -1 { memory.save(String(newestGiven), for: Self.newestKey, in: &output) }
    }

    /// A saved date from the future would hold back every weigh-in until then, so it does not count.
    private func newestHandedOver(_ context: ScaleGattContext) -> Int? {
        guard let saved = memory.number(Self.newestKey, context) else { return nil }
        return RecordTime.isTooFarAhead(saved, now: context.now) ? nil : saved
    }

    // MARK: Requests

    private var startByte: UInt8 { (model ?? .sbf70).startByte }

    private func write(_ bytes: [UInt8], _ output: inout ScaleGattOutput) {
        output.commands.append(.write(service: Self.service, characteristic: Self.characteristic, bytes: bytes, withResponse: true))
    }

    private func send(_ commandAndParameters: [UInt8], _ output: inout ScaleGattOutput) {
        write([startByte] + commandAndParameters, &output)
    }

    /// Hello and the clock have short frames: the start byte's high half with a number of their own.
    private func sendHello(_ output: inout ScaleGattOutput) { write([startByte & 0xF0 | 6, 1], &output) }

    private func sendClock(_ now: Date, _ output: inout ScaleGattOutput) {
        write([startByte & 0xF0 | 9] + ScaleNumber.bigEndian32(ScaleNumber.unixSeconds(now)), &output)
    }

    private func acknowledge(_ frame: [UInt8], _ output: inout ScaleGattOutput) {
        send([BeurerOlderCommand.acknowledge] + frame[1...3], &output)
    }

    private mutating func askStatus(_ output: inout ScaleGattOutput) {
        stage = .status
        send([BeurerOlderCommand.status] + [UInt8](repeating: 0, count: 8), &output)
    }

    private mutating func askUsers(_ output: inout ScaleGattOutput) {
        stage = .users
        users = []
        send([BeurerOlderCommand.listUsers], &output)
    }

    private mutating func askStored(_ output: inout ScaleGattOutput) {
        stage = .stored
        storedHalves = BeurerOlderHalves()
        held.removeAll { !$0.isLive }
        sendForWearer(BeurerOlderCommand.stored, &output)
    }

    private mutating func askDetails(_ output: inout ScaleGattOutput) {
        stage = .details
        sendForWearer(BeurerOlderCommand.details, &output)
    }

    private mutating func startMeasuring(_ output: inout ScaleGattOutput) {
        stage = .starting
        sendForWearer(BeurerOlderCommand.startMeasuring, &output)
    }

    private func sendForWearer(_ command: UInt8, _ output: inout ScaleGattOutput) {
        guard let wearer else { return }
        send([command] + BeurerOlderNumber.bytes(wearer.id), &output)
    }
}
