import Foundation

/// The random values of one connection. Tests put known ones in.
struct HuaweiWspRandom: Sendable {
    var ourNonce: [UInt8]
    var workKey: [UInt8]
    var workKeyIV: [UInt8]
    var profileIV: [UInt8]
    /// Told to a scale that has no manager yet.
    var managerId: String

    static func fresh() -> HuaweiWspRandom {
        HuaweiWspRandom(ourNonce: bytes(16), workKey: bytes(16), workKeyIV: bytes(16), profileIV: bytes(16),
                        managerId: "aura" + HexText.lower(bytes(8)))
    }

    private static func bytes(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }
}

/// The three keys the owner takes from the maker's app, and what the login makes of them (protocol notes, "Keys").
struct HuaweiWspKeys: Sendable {
    let cak: [UInt8]
    let c1: [UInt8]
    let c2: [UInt8]

    /// Nil unless all three are complete.
    init?(saved: [String: String]) {
        guard let cak = HuaweiSaved.key(saved[HuaweiKeys.cak]), let c1 = HuaweiSaved.key(saved[HuaweiKeys.c1]),
              let c2 = HuaweiSaved.key(saved[HuaweiKeys.c2]) else { return nil }
        self.cak = cak; self.c1 = c1; self.c2 = c2
    }

    func ourProof(challenge: [UInt8], nonce: [UInt8]) -> [UInt8] { proof(challenge + nonce, suffix: "1123") }
    func scaleProof(challenge: [UInt8], nonce: [UInt8]) -> [UInt8] { proof(challenge + nonce, suffix: "9856") }

    private func proof(_ message: [UInt8], suffix: String) -> [UInt8] {
        SHA256.hmac(message, key: SHA256.hmac(message, key: cak + Array(suffix.utf8)))
    }

    /// The key that carries the work key to the scale. It is tied to the scale by its address.
    func rootKey(address: [UInt8]) -> [UInt8] {
        let c3 = Array((HexText.upper(address) + "0000").utf8)
        let a = zip(c1, c2).map { ($0 << 4) ^ $1 }
        let b = zip(SHA256.digest(a), c3).map { ($0 >> 6) ^ $1 }
        return Array(SHA256.digest(b).prefix(16))
    }
}

/// An encrypted message is a random first counter block followed by the ciphertext.
struct HuaweiWspCipher: Sendable {
    private let aes: AES128
    init?(key: [UInt8]) {
        guard let aes = AES128(key: key) else { return nil }
        self.aes = aes
    }

    func seal(_ body: [UInt8], iv: [UInt8]) -> [UInt8] { iv + aes.counterMode(body, firstBlock: iv) }
    func open(_ body: [UInt8]) -> [UInt8]? {
        body.count >= 16 ? aes.counterMode(Array(body[16...]), firstBlock: Array(body[..<16])) : nil
    }
}

/// The 69 bytes that tell the scale who steps on.
enum HuaweiWspProfile {
    static func body(managerId: String, user: ScaleUser, model: HuaweiWspModel, saved: [String: String]) -> [UInt8] {
        let slotDigits = HexText.upper(ScaleNumber.bigEndian32(HuaweiSaved.userSlot(saved)))
        // The Scale 3 counts the sexes the other way round.
        let sex: UInt8 = (model == .scale3) == user.male ? 1 : 0
        let height = ScaleNumber.whole(user.heightCm.rounded(), in: 0...0xFFFF)
        let weight = ScaleNumber.whole(((HuaweiSaved.lastWeightKg(saved) ?? 0) * 100).rounded(), in: 0...0xFFFF)
        return field(managerId, 30) + field("u:" + slotDigits, 32) + [
            sex, UInt8(min(max(user.age, 0), 255)),
        ] + ScaleNumber.littleEndian16(height) + ScaleNumber.littleEndian16(weight) + [
            0, // The plain kind of user.
        ]
    }

    private static func field(_ text: String, _ size: Int) -> [UInt8] {
        let bytes = Array(text.utf8.prefix(size))
        return bytes + [UInt8](repeating: 0, count: size - bytes.count)
    }
}
