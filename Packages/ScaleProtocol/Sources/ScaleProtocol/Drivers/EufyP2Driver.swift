import Foundation

/// Eufy P2 and P2 Pro. The scale sends nothing before a login with a key made from its own address, which it
/// advertises. Source: protocol notes for the P2.
public struct EufyP2Driver: ScaleGattDriver {
    public let id = "eufy-p2"
    public let displayName = "Eufy Smart Scale P2/P2 Pro"

    private static let savedAddressKey = "eufy-p2/mac"
    private enum Phase { case idle, login, weighing, over }

    /// Set by tests. Otherwise every connection draws its own.
    private let fixedClientId: String?
    private var clientId = ""
    private var advertisedAddress: String?
    private var cipher: EufyP2Cipher?
    private var joiner = EufyP2Joiner()
    private var phase = Phase.idle
    private var lastReported: EufyP2WeighIn?

    public init() { self.init(clientId: nil) }
    init(clientId: String?) { fixedClientId = clientId }

    public func matches(_ ad: ScaleAdvertisement) -> Bool {
        let name = ad.name.lowercased()
        return name.hasPrefix("eufy t9148") || name.hasPrefix("eufy t9149")
    }

    public mutating func prepare(advertisement ad: ScaleAdvertisement) {
        // Only the layout marked CF is known to hold the address.
        guard let data = ad.manufacturerData[0xFF48], data.count >= 19, data[6] == 0xCF,
              data[0..<6].contains(where: { $0 != 0 }) else { return }
        advertisedAddress = HexText.upper(Array(data[0..<6]))
    }

    public mutating func connected(_ context: ScaleGattContext) -> ScaleGattOutput {
        let saved = context.saved[Self.savedAddressKey].flatMap { HexText.bytes($0, count: 6) }.map(HexText.upper)
        joiner = EufyP2Joiner()
        lastReported = nil
        guard let address = advertisedAddress ?? saved, let cipher = EufyP2Cipher(address: address) else {
            phase = .over
            return ScaleGattOutput(finished: true)
        }
        self.cipher = cipher
        clientId = fixedClientId ?? Self.newClientId()
        phase = .login
        var out = ScaleGattOutput()
        out.commands = ["FFF2", "FFF4"].map { .subscribe(service: "FFF0", characteristic: $0) }
        out.commands += send(Array(clientId.utf8), kind: 0xC0, with: cipher)
        if let advertisedAddress { out.save = [Self.savedAddressKey: advertisedAddress] }
        return out
    }

    public mutating func received(characteristic: String, bytes: [UInt8], _ context: ScaleGattContext) -> ScaleGattOutput {
        switch (phase, characteristic.uppercased()) {
        case (.login, "FFF4"): return loginAnswer(bytes)
        case (.weighing, "FFF2"): return weighIn(bytes)
        default: return ScaleGattOutput()
        }
    }

    private mutating func loginAnswer(_ bytes: [UInt8]) -> ScaleGattOutput {
        guard bytes.count >= 5, let cipher else { return ScaleGattOutput() }
        switch bytes[0] {
        case 0xC1:
            guard let text = joiner.add(bytes), let deviceId = cipher.open(text), !deviceId.isEmpty else { return ScaleGattOutput() }
            return ScaleGattOutput(commands: send(Array(clientId.utf8) + Array("_".utf8) + deviceId, kind: 0xC2, with: cipher))
        case 0xC3:
            phase = bytes[4] == 0 ? .weighing : .over
            return ScaleGattOutput(finished: phase == .over)
        default:
            return ScaleGattOutput()
        }
    }

    private mutating func weighIn(_ bytes: [UInt8]) -> ScaleGattOutput {
        // The scale repeats its final message many times.
        guard let found = EufyP2WeighIn(bytes), found != lastReported else { return ScaleGattOutput() }
        lastReported = found
        var reading = ScaleMeasurement(weightKg: Double(found.hundredthsKg) / 100)
        if found.ohm > 0 { reading.resistanceOhm = Double(found.ohm) }
        return ScaleGattOutput(measurements: [reading])
    }

    private func send(_ plain: [UInt8], kind: UInt8, with cipher: EufyP2Cipher) -> [ScaleGattCommand] {
        EufyP2Pieces.cut(cipher.seal(plain), kind: kind).map {
            .write(service: "FFF0", characteristic: "FFF1", bytes: $0, withResponse: true)
        }
    }

    private static func newClientId() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<15).map { _ in String(Int.random(in: 0..<16, using: &generator), radix: 16) }.joined()
    }
}

/// A final weigh-in of a plausible weight.
struct EufyP2WeighIn: Equatable, Sendable {
    let hundredthsKg: Int
    let ohm: Int

    init?(_ bytes: [UInt8]) {
        guard bytes.count == 16, bytes[0] == 0xCF, bytes[2] == 0, bytes[12] == 0,
              let weight = ScaleBytes.u16le(bytes, 6), (200...20_000).contains(weight) else { return nil }
        hundredthsKg = weight
        ohm = Int(bytes[8]) | Int(bytes[9]) << 8 | Int(bytes[10]) << 16
    }
}

/// Login texts are encrypted and then sent as base64 text.
struct EufyP2Cipher: Sendable {
    private static let iv = [UInt8](repeating: 0x30, count: 16)
    private let aes: AES128

    /// `address`: 12 upper-case digits without separators. The key is the hash of that text.
    init?(address: String) {
        guard let aes = AES128(key: Self.key(address: address)) else { return nil }
        self.aes = aes
    }

    static func key(address: String) -> [UInt8] { MD5.digest(Array(address.utf8)) }

    func seal(_ plain: [UInt8]) -> [UInt8] {
        Array(Data(aes.chainedEncrypt(plain, iv: Self.iv)).base64EncodedString().utf8)
    }

    func open(_ text: [UInt8]) -> [UInt8]? {
        Data(base64Encoded: Data(text)).flatMap { aes.chainedDecrypt(Array($0), iv: Self.iv) }
    }
}

/// Pieces of a login text: kind, count, index, whole length, up to 15 bytes, and the XOR of all before it.
enum EufyP2Pieces {
    static func cut(_ text: [UInt8], kind: UInt8) -> [[UInt8]] {
        // The length has one byte. A longer text cannot be sent at all.
        guard !text.isEmpty, text.count <= 255 else { return [] }
        let count = (text.count + 14) / 15
        return (0..<count).map { index in
            let piece = [kind, UInt8(count), UInt8(index), UInt8(text.count)] + text.dropFirst(index * 15).prefix(15)
            return piece + [piece.reduce(0, ^)]
        }
    }
}

struct EufyP2Joiner: Sendable {
    private var text: [UInt8] = []
    private var count = 0
    private var next = 0
    private var length = 0

    /// Returns the text with its last piece. A damaged piece, or one out of order, leaves the others as they are.
    mutating func add(_ piece: [UInt8]) -> [UInt8]? {
        guard piece.count >= 5, piece.dropLast().reduce(0, ^) == piece.last else { return nil }
        let index = Int(piece[2])
        if index == 0 {
            text = []
            next = 0
            count = Int(piece[1])
            length = Int(piece[3])
        }
        guard index == next, index < count else { return nil }
        text += piece[4..<(piece.count - 1)]
        next += 1
        guard next == count else { return nil }
        // Nothing continues a complete message.
        defer { text = []; next = 0; count = 0 }
        return text.count == length ? text : nil
    }
}
