import Foundation

/// Omron body composition monitors (HBF, KRD, BCM-500, VIVA). Source: protocol notes, section 7.
///
/// There is no live reading: the scale files each weigh-in under one of four user numbers, and the phone reads
/// that memory afterwards. Nothing is ever written to the memory. Only a pairing key is stored on the scale.
public struct OmronWlcDriver: ScaleGattDriver {
    /// The user number on the scale, typed by the owner.
    public static let slotKey = "userSlot"

    enum SavedKey {
        static let pairingKey = "pairingKey"
        static let slotPreviews = "slotPreviews"
        static let status = "status"
        static let newestTime = "newestRecordTime"
        /// Whose records `newestTime` is about.
        static let newestSlot = "newestRecordSlot"
    }

    enum Status: String {
        case ok, paired, timeout
        case needsPairingMode = "needs-pairing-mode"
        case pairingFailed = "pairing-failed"
        case unknownModel = "unknown-model"
        case serviceMissing = "service-missing"
        case sessionFailed = "session-failed"
        case readFailed = "read-failed"
        case chooseSlot = "choose-slot"
    }

    private static let service = "ECBE3980-C9A2-11E1-B1BD-0002A5D5C51B"
    private static let keyChannel = "B305B680-AEE7-11E1-A730-0002A5D5C51B"
    /// Every request here is short enough for the first of the four send channels.
    private static let sendChannel = "DB5B55E0-AEE7-11E1-965E-0002A5D5C51B"
    static let receiveChannels = [
        "49123040-AEE8-11E1-A74D-0002A5D5C51B", "4D0BF320-AEE8-11E1-A0D9-0002A5D5C51B",
        "5128CE60-AEE8-11E1-B84B-0002A5D5C51B", "560F1420-AEE8-11E1-8184-0002A5D5C51B",
    ]
    private static let timeLimit: TimeInterval = 8
    private static let largestRead = 32
    /// One byte per user tells where that user's newest record is.
    private static let pointers = 0x01A0..<0x01A8

    private enum Step {
        case idle
        case unlocking
        case enteringKeyProgramming
        case storingKey([UInt8])
        case opening
        case reading(Area)
        case closing
    }

    /// A stretch of memory that is read piece by piece.
    private struct Area {
        enum Purpose {
            case pointers
            case newestRecord(user: Int)
            case allRecords(user: Int)
        }
        let purpose: Purpose
        let addresses: Range<Int>
        var data: [UInt8] = []

        var nextAddress: Int { addresses.lowerBound + data.count }
        var nextSize: Int { min(OmronWlcDriver.largestRead, addresses.upperBound - nextAddress) }
    }

    private struct Session {
        var step = Step.idle
        var deadline: Date?
        var joiner = OmronWlcAnswer.Joiner()
        /// Users whose newest record is still to be read for the previews.
        var waiting: [Area] = []
        var previews: [String] = []
    }

    public let id = "omron-wlc"
    public var displayName: String { "Omron " + (model?.name ?? "body composition monitor") }

    /// From the advertisement. It stays known across `connected`, which clears only the session.
    private(set) var model: OmronWlcModel?
    private var session = Session()
    private let fixedNewKey: [UInt8]?
    private let fixedTimeZone: TimeZone?

    public init() { self.init(newKey: nil, timeZone: nil) }

    /// Tests set the pairing key, otherwise drawn at random, and the time zone, otherwise the phone's.
    init(newKey: [UInt8]?, timeZone: TimeZone?) {
        fixedNewKey = newKey
        fixedTimeZone = timeZone
    }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { OmronWlcModel(advertisedName: ad.name) != nil }

    public mutating func prepare(advertisement ad: ScaleAdvertisement) {
        // A later advertisement can come without the name.
        if !ad.name.isEmpty { model = OmronWlcModel(advertisedName: ad.name) }
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        session = Session()
        guard model != nil else { return finish(.unknownModel) }
        guard context.characteristics.contains(where: { $0.uppercased() == Self.keyChannel }) else {
            return finish(.serviceMissing)
        }
        // Before any write: iOS shows its bonding request at the first subscription.
        var output = ScaleGattOutput(commands: ([Self.keyChannel] + Self.receiveChannels).map {
            .subscribe(service: Self.service, characteristic: $0)
        })
        if let key = HexText.key(context.saved[SavedKey.pairingKey]) {
            session.step = .unlocking
            output.commands.append(Self.writeKey(0x01, key))
        } else {
            askForKeyProgramming(into: &output)
        }
        return keepWaiting(output, context.now)
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        guard session.deadline != nil else { return ScaleGattOutput() }
        let channel = characteristic.uppercased()
        var output = ScaleGattOutput()
        if channel == Self.keyChannel {
            output = keyAnswer(bytes)
        } else if let index = Self.receiveChannels.firstIndex(of: channel), isSessionOpen,
                  let frame = session.joiner.add(bytes, channel: index), let answer = OmronWlcAnswer(frame) {
            output = self.answer(answer, context)
        }
        // Any message at all shows that the scale is still there.
        return keepWaiting(output, context.now)
    }

    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput {
        guard let deadline = session.deadline else { return ScaleGattOutput() }
        let left = deadline.timeIntervalSince(context.now)
        return left > 0 ? ScaleGattOutput(wakeAfter: left) : finish(.timeout)
    }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput {
        session = Session()
        return ScaleGattOutput()
    }

    // MARK: Ending and waiting

    private mutating func finish(_ status: Status?) -> ScaleGattOutput {
        session = Session()
        return ScaleGattOutput(save: status.map { [SavedKey.status: $0.rawValue] } ?? [:], finished: true)
    }

    private mutating func keepWaiting(_ output: ScaleGattOutput, _ now: Date) -> ScaleGattOutput {
        guard !output.finished else { return output }
        session.deadline = now.addingTimeInterval(Self.timeLimit)
        var output = output
        output.wakeAfter = Self.timeLimit
        return output
    }

    // MARK: Unlock and pairing

    /// Only the scale itself can allow this, and only while the wearer holds it in pairing mode.
    private mutating func askForKeyProgramming(into output: inout ScaleGattOutput) {
        session.step = .enteringKeyProgramming
        output.commands.append(Self.writeKey(0x02, [UInt8](repeating: 0, count: 16)))
        output.save[SavedKey.status] = Status.needsPairingMode.rawValue
    }

    private mutating func keyAnswer(_ bytes: [UInt8]) -> ScaleGattOutput {
        var output = ScaleGattOutput()
        guard bytes.count >= 2 else { return output }
        let answer = Array(bytes.prefix(2))
        switch session.step {
        case .unlocking:
            if answer == [0x81, 0x00] {
                openSession(into: &output)
            } else {
                // Most likely another app paired since, which made the saved key useless.
                askForKeyProgramming(into: &output)
            }
        case .enteringKeyProgramming:
            guard answer == [0x82, 0x00] else { return finish(.needsPairingMode) }
            let key = fixedNewKey ?? (0..<16).map { _ in UInt8.random(in: 0...255) }
            session.step = .storingKey(key)
            output.commands = [Self.writeKey(0x00, key)]
        case .storingKey(let key):
            guard answer == [0x80, 0x00] else { return finish(.pairingFailed) }
            output.save = [SavedKey.pairingKey: HexText.lower(key), SavedKey.status: Status.paired.rawValue]
            openSession(into: &output)
        case .idle, .opening, .reading, .closing:
            break
        }
        return output
    }

    private mutating func openSession(into output: inout ScaleGattOutput) {
        session.step = .opening
        output.commands.append(Self.write(OmronWlcRequest.open))
    }

    // MARK: Memory

    private var isSessionOpen: Bool {
        switch session.step {
        case .opening, .reading, .closing: return true
        case .idle, .unlocking, .enteringKeyProgramming, .storingKey: return false
        }
    }

    private mutating func answer(_ answer: OmronWlcAnswer, _ context: ScaleGattContext) -> ScaleGattOutput {
        switch session.step {
        case .opening:
            guard answer.type == OmronWlcAnswer.opened, let model else { return finish(.sessionFailed) }
            if let user = Self.chosenUser(context.saved) {
                return read(Area(purpose: .allRecords(user: user), addresses: model.addresses(ofUser: user)))
            }
            return read(Area(purpose: .pointers, addresses: Self.pointers))
        case .reading(var area):
            guard answer.type == OmronWlcAnswer.memory else { return finish(.readFailed) }
            // A late answer to an earlier request would put one user's records under another.
            guard answer.address == area.nextAddress else { return ScaleGattOutput() }
            area.data += answer.data(size: area.nextSize)
            return area.data.count < area.addresses.count ? read(area) : areaIsRead(area, context)
        case .closing:
            return finish(nil)
        case .idle, .unlocking, .enteringKeyProgramming, .storingKey:
            return ScaleGattOutput()
        }
    }

    private mutating func read(_ area: Area) -> ScaleGattOutput {
        session.step = .reading(area)
        return ScaleGattOutput(commands: [Self.write(OmronWlcRequest.read(address: area.nextAddress, size: area.nextSize))])
    }

    private mutating func areaIsRead(_ area: Area, _ context: ScaleGattContext) -> ScaleGattOutput {
        guard let model else { return finish(.readFailed) }
        let timeZone = fixedTimeZone ?? .current
        /// Leaves out records from a clock that is set wrong: they would hide every later one.
        func record(_ bytes: [UInt8]) -> ScaleMeasurement? {
            guard let record = OmronWlcRecord.decode(bytes, model: model, timeZone: timeZone),
                  let time = record.timestamp, !RecordTime.isTooFarAhead(time, now: context.now) else { return nil }
            return record
        }

        switch area.purpose {
        case .allRecords(let user):
            let records = stride(from: 0, to: area.data.count, by: model.recordSize).compactMap {
                record(Array(area.data[$0..<min($0 + model.recordSize, area.data.count)]))
            }
            return deliver(records, user: user, context)
        case .pointers:
            session.waiting = (0..<model.userStarts.count).compactMap { user in
                Self.newestIndex(pointer: area.data[user]).map {
                    Area(purpose: .newestRecord(user: user), addresses: model.addresses(ofRecord: $0, user: user))
                }
            }
        case .newestRecord(let user):
            if let record = record(area.data), let time = record.timestamp {
                session.previews.append("\(user),\(record.weightKg),\(time.timeIntervalSince1970)")
            }
        }
        guard session.waiting.isEmpty else { return read(session.waiting.removeFirst()) }
        return close(saving: [SavedKey.slotPreviews: session.previews.joined(separator: ";"),
                              SavedKey.status: Status.chooseSlot.rawValue])
    }

    /// The places are filled round and round, and the pointer names the next free one.
    private static func newestIndex(pointer: UInt8) -> Int? {
        let next = Int(pointer & 0x3F)
        guard next <= OmronWlcModel.recordsPerUser else { return nil }
        return next == 0 ? OmronWlcModel.recordsPerUser - 1 : next - 1
    }

    private mutating func deliver(_ records: [ScaleMeasurement], user: Int, _ context: ScaleGattContext) -> ScaleGattOutput {
        func time(_ record: ScaleMeasurement) -> TimeInterval { record.timestamp?.timeIntervalSince1970 ?? 0 }
        let mark = Self.trustedMark(context, user: user)
        let new = records.filter { record in mark.map { time(record) > $0 } ?? true }.sorted { time($0) < time($1) }
        var save = [SavedKey.status: Status.ok.rawValue]
        if let newest = new.last {
            save[SavedKey.newestTime] = String(time(newest))
            save[SavedKey.newestSlot] = String(user)
        }
        var output = close(saving: save)
        output.measurements = new
        return output
    }

    private mutating func close(saving save: [String: String]) -> ScaleGattOutput {
        session.step = .closing
        return ScaleGattOutput(commands: [Self.write(OmronWlcRequest.close)], save: save)
    }

    // MARK: Saved values

    private static func chosenUser(_ saved: [String: String]) -> Int? {
        let text = (saved[slotKey] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Int(text).flatMap { (0...3).contains($0) ? $0 : nil }
    }

    /// Up to where this user's records were taken before, or nil when that is not known.
    private static func trustedMark(_ context: ScaleGattContext, user: Int) -> TimeInterval? {
        // Earlier versions saved no user number. Their mark is trusted.
        if let owner = context.saved[SavedKey.newestSlot], Int(owner) != user { return nil }
        guard let mark = context.saved[SavedKey.newestTime].flatMap(Double.init), mark.isFinite,
              !RecordTime.isTooFarAhead(Date(timeIntervalSince1970: mark), now: context.now) else { return nil }
        return mark
    }

    // MARK: Writes

    private static func writeKey(_ command: UInt8, _ content: [UInt8]) -> ScaleGattCommand {
        .write(service: service, characteristic: keyChannel, bytes: [command] + content, withResponse: true)
    }

    private static func write(_ frame: [UInt8]) -> ScaleGattCommand {
        .write(service: service, characteristic: sendChannel, bytes: frame, withResponse: true)
    }
}
