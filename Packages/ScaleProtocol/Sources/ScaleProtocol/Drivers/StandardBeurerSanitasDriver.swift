import Foundation

/// The newer Beurer and Sanitas models: the standard services plus one of the maker's own, which lists the
/// users with their details and starts a measurement.
public struct StandardBeurerSanitasDriver: ScaleGattDriver {
    public let id = "standard-beurer-sanitas"
    public let displayName = "Beurer / Sanitas"

    var session: StandardScaleSession
    private var model: BeurerNewerModel?
    private var users = BeurerNewerUserList()

    public init(profile: ScaleUserProfile? = nil) {
        session = StandardScaleSession(profile: profile)
    }

    public var pendingInteraction: ScaleUserInteraction? { session.question }

    public func matches(_ ad: ScaleAdvertisement) -> Bool { BeurerNewerModel(name: ad.name) != nil }

    /// Only the name tells the models apart, and they have their characteristics in different places.
    public mutating func prepare(advertisement ad: ScaleAdvertisement) {
        model = BeurerNewerModel(name: ad.name) ?? model
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        users = BeurerNewerUserList(repairsSecondForm: model?.isBF1000 ?? false)
        guard let model else { return session.connected(context) }
        let isLinked = session.isLinked(context)
        var output = session.connected(alsoSubscribe: (isLinked ? [] : [model.userList]) + model.bodyDetails, context)
        if !isLinked { session.write([0], to: model.userList, &output, context) }
        return output
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        if let model {
            let uuid = ScaleUUID.short(characteristic)
            if uuid == model.userList.characteristic { return userListPacket(bytes, model, context) }
            if model.isBF1000, uuid == BeurerNewerModel.segmentalFat {
                noteVisceralFat(bytes)
                return ScaleGattOutput()
            }
        }
        var (output, accepted) = session.received(characteristic: characteristic, bytes: bytes, context)
        if let accepted, let model {
            if accepted == .newUser { writeDetails(model, &output, context) }
            session.write([0], to: model.startMeasuring, &output, context)
        }
        return output
    }

    public mutating func timerFired(_ context: ScaleGattContext) -> ScaleGattOutput { session.endWeighIn(context) }

    public mutating func disconnected(_ context: ScaleGattContext) -> ScaleGattOutput { session.endWeighIn(context) }

    /// Nil registers a new user on the scale.
    public mutating func chooseUser(slot: Int?, _ context: ScaleGattContext) -> ScaleGattOutput {
        session.chooseUser(slot: slot, context)
    }

    private mutating func userListPacket(_ bytes: [UInt8], _ model: BeurerNewerModel,
                                         _ context: ScaleGattContext) -> ScaleGattOutput {
        users.repairsSecondForm = model.isBF1000
        guard let end = users.add(bytes) else { return ScaleGattOutput() }
        switch end {
        case .nobody: return session.listedNobody(context)
        case .users(let list):
            session.listed(list, context)
            return ScaleGattOutput()
        }
    }

    /// The packet also holds the fat of each limb, which Aura does not use.
    private mutating func noteVisceralFat(_ bytes: [UInt8]) {
        guard bytes.count >= 12, bytes[0] == 0x7E else { return }
        // Zero is "not measured", and must not leave an earlier person's value waiting.
        session.visceralFat = bytes[1] > 0 ? Double(bytes[1]) / 10 : nil
    }

    private func writeDetails(_ model: BeurerNewerModel, _ output: inout ScaleGattOutput, _ context: ScaleGattContext) {
        guard let profile = session.profile else { return }
        session.write([ScaleUserProfile.activityOnScale], to: model.activity, &output, context)
        let initials = Array(StandardScaleText.initials(profile.name).utf8)
        if let channel = model.initials, !initials.isEmpty {
            session.write(initials, to: channel, &output, context)
        }
    }
}

/// Where a model keeps the maker's characteristics.
struct BeurerNewerModel: Equatable, Sendable {
    static let segmentalFat = "0009"

    let userList: StandardScaleChannel
    let activity: StandardScaleChannel
    let startMeasuring: StandardScaleChannel
    let initials: StandardScaleChannel?
    let isBF1000: Bool

    init?(name: String) {
        let name = name.lowercased()
        func isOne(of models: String...) -> Bool { models.contains { name.contains($0) } }
        if isOne(of: "bf105", "bf720", "bf1000") {
            self.init("FFFF", list: "0001", activity: "0004", start: "0006", initials: "0002",
                      isBF1000: name.contains("bf1000"))
        } else if isOne(of: "bf950", "sbf76", "sbf77") {
            self.init("FFFF", list: "0001", activity: "0004", start: "0006", initials: "0002")
        } else if isOne(of: "bf500") {
            self.init("FFFF", list: "FFF1", activity: "FFF2", start: "FFF4")
        } else if isOne(of: "bf600", "bf850") {
            self.init("FFF0", list: "FFF2", activity: "FFF3", start: "FFF4", initials: "FFF6")
        } else {
            return nil
        }
    }

    private init(_ service: String, list: String, activity: String, start: String,
                 initials: String? = nil, isBF1000: Bool = false) {
        func channel(_ characteristic: String) -> StandardScaleChannel {
            StandardScaleChannel(service: service, characteristic: characteristic)
        }
        userList = channel(list)
        self.activity = channel(activity)
        startMeasuring = channel(start)
        self.initials = initials.map(channel)
        self.isBF1000 = isBF1000
    }

    /// The BF1000 sends the start's result, visceral fat with the fat of each limb, and the muscle of each limb.
    var bodyDetails: [StandardScaleChannel] {
        guard isBF1000 else { return [] }
        return ["0006", Self.segmentalFat, "000A"].map { StandardScaleChannel(service: "FFFF", characteristic: $0) }
    }
}

/// Collects the maker's list of users, one packet per user.
struct BeurerNewerUserList: Sendable {
    enum End: Equatable {
        case nobody
        case users([ScaleListedUser])
    }

    /// The BF1000 can send a user a second time with the slot in the wrong place.
    var repairsSecondForm = false
    /// The packets by slot, in the order in which the slots came.
    private var users: [(slot: Int, packet: [UInt8])] = []
    private var secondForms: [[UInt8]] = []

    init(repairsSecondForm: Bool = false) { self.repairsSecondForm = repairsSecondForm }

    /// Returns the list once the scale has ended it, and starts over.
    mutating func add(_ bytes: [UInt8]) -> End? {
        if bytes == [1] || bytes == [2] {
            defer { self = BeurerNewerUserList(repairsSecondForm: repairsSecondForm) }
            let hasUsers = !users.isEmpty || !secondForms.isEmpty
            return bytes == [2] && !hasUsers ? .nobody : .users(finished())
        }
        guard bytes.count >= 12 else { return nil }
        if repairsSecondForm {
            if bytes[1] > 0 {
                put(bytes, slot: Int(bytes[1]))
            } else if bytes[0] > 0, !secondForms.contains(bytes), secondForms.count < 0xFF {
                secondForms.append(bytes)
            }
        } else if bytes[0] == 0 {
            put(bytes, slot: Int(bytes[1]))
        }
        return nil
    }

    /// A slot that is sent again replaces the earlier entry, so the list cannot grow past one entry per slot.
    private mutating func put(_ packet: [UInt8], slot: Int) {
        if let known = users.firstIndex(where: { $0.slot == slot }) {
            users[known].packet = packet
        } else {
            users.append((slot, packet))
        }
    }

    private func finished() -> [ScaleListedUser] {
        var list = users
        for packet in secondForms where !users.contains(where: { Self.person($0.packet) == Self.person(packet) }) {
            let guess = Int(packet[0])
            guard let free = [guess, guess + 1].first(where: { slot in
                slot < 0xFF && !list.contains { $0.slot == slot }
            }) else { continue }
            list.append((free, packet))
        }
        if repairsSecondForm { list.sort { $0.slot < $1.slot } }
        return list.map { ScaleListedUser(slot: $0.slot, initials: initials($0.packet[2...4]), birthYear: ScaleBytes.u16le($0.packet, 5)) }
    }

    /// Birthday, height, sex and activity: enough to tell that two packets are about one person.
    private static func person(_ packet: [UInt8]) -> ArraySlice<UInt8> { packet[5...11] }

    private func initials(_ bytes: ArraySlice<UInt8>) -> String {
        guard !bytes.allSatisfy({ $0 == 0xFF }) else { return "unknown" }
        let text = StandardScaleText.latin1(bytes)
        // The BF1000 pads with bytes that are no letters.
        let shown = repairsSecondForm ? text.filter { $0.isASCII && ($0.isLetter || $0.isNumber) } : text
        return shown.isEmpty ? "unknown" : shown
    }
}
