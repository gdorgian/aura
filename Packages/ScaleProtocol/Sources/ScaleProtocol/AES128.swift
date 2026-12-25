import Foundation

/// AES with a 16-byte key (FIPS 197) and the modes scales use. CryptoKit has no such modes and does not exist on
/// every platform this package builds for. `AESCCM` builds on the same cipher.
struct AES128: Sendable {
    private let roundKeys: [UInt8]

    /// Nil for any key that is not 16 bytes long.
    init?(key: [UInt8]) {
        guard key.count == 16 else { return nil }
        var w = key
        var roundConstant: UInt8 = 1
        while w.count < 176 {
            var t = Array(w[(w.count - 4)...])
            if w.count % 16 == 0 {
                t = [Self.sbox[Int(t[1])] ^ roundConstant, Self.sbox[Int(t[2])], Self.sbox[Int(t[3])], Self.sbox[Int(t[0])]]
                roundConstant = Self.xtime(roundConstant)
            }
            for j in 0..<4 { w.append(w[w.count - 16] ^ t[j]) }
        }
        roundKeys = w
    }

    /// Counter mode (NIST SP 800-38A). The counter is the whole block, high byte first. Encrypts and decrypts.
    func counterMode(_ text: [UInt8], firstBlock: [UInt8]) -> [UInt8] {
        guard firstBlock.count == 16 else { return [] }
        var counter = firstBlock
        var result: [UInt8] = []
        result.reserveCapacity(text.count)
        for start in stride(from: 0, to: text.count, by: 16) {
            let stream = encryptBlock(counter)
            for i in start..<min(start + 16, text.count) { result.append(text[i] ^ stream[i - start]) }
            Self.increment(&counter)
        }
        return result
    }

    /// Cipher block chaining with PKCS#7 padding (NIST SP 800-38A, RFC 5652).
    func chainedEncrypt(_ text: [UInt8], iv: [UInt8]) -> [UInt8] {
        guard iv.count == 16 else { return [] }
        let padding = 16 - text.count % 16
        let padded = text + [UInt8](repeating: UInt8(padding), count: padding)
        var previous = iv
        var result: [UInt8] = []
        for start in stride(from: 0, to: padded.count, by: 16) {
            previous = encryptBlock(Self.xor(Array(padded[start..<start + 16]), previous))
            result += previous
        }
        return result
    }

    /// Nil when the length or the padding shows that this was not encrypted with this key.
    func chainedDecrypt(_ cipher: [UInt8], iv: [UInt8]) -> [UInt8]? {
        guard iv.count == 16, !cipher.isEmpty, cipher.count % 16 == 0 else { return nil }
        var previous = iv
        var result: [UInt8] = []
        for start in stride(from: 0, to: cipher.count, by: 16) {
            let block = Array(cipher[start..<start + 16])
            result += Self.xor(decryptBlock(block), previous)
            previous = block
        }
        guard let last = result.last, (1...16).contains(last),
              result.suffix(Int(last)).allSatisfy({ $0 == last }) else { return nil }
        return Array(result.dropLast(Int(last)))
    }

    /// One block of 16 bytes.
    func encryptBlock(_ block: [UInt8]) -> [UInt8] {
        var s = addRoundKey(block, 0)
        for round in 1...10 {
            for i in 0..<16 { s[i] = Self.sbox[Int(s[i])] }
            s = [s[0], s[5], s[10], s[15], s[4], s[9], s[14], s[3], s[8], s[13], s[2], s[7], s[12], s[1], s[6], s[11]]
            if round < 10 { Self.mixColumns(&s) }
            s = addRoundKey(s, round)
        }
        return s
    }

    private func decryptBlock(_ block: [UInt8]) -> [UInt8] {
        var s = addRoundKey(block, 10)
        for round in stride(from: 9, through: 0, by: -1) {
            s = [s[0], s[13], s[10], s[7], s[4], s[1], s[14], s[11], s[8], s[5], s[2], s[15], s[12], s[9], s[6], s[3]]
            for i in 0..<16 { s[i] = Self.inverseSbox[Int(s[i])] }
            s = addRoundKey(s, round)
            // The column step has order four, so three more of them undo one.
            if round > 0 { for _ in 0..<3 { Self.mixColumns(&s) } }
        }
        return s
    }

    private func addRoundKey(_ state: [UInt8], _ round: Int) -> [UInt8] {
        var s = state
        for i in 0..<16 { s[i] ^= roundKeys[round * 16 + i] }
        return s
    }

    private static func mixColumns(_ s: inout [UInt8]) {
        for c in stride(from: 0, to: 16, by: 4) {
            let a = s[c], b = s[c + 1], d = s[c + 2], e = s[c + 3], all = a ^ b ^ d ^ e
            s[c] = a ^ all ^ xtime(a ^ b)
            s[c + 1] = b ^ all ^ xtime(b ^ d)
            s[c + 2] = d ^ all ^ xtime(d ^ e)
            s[c + 3] = e ^ all ^ xtime(e ^ a)
        }
    }

    private static func xor(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] { zip(a, b).map { $0 ^ $1 } }

    private static func increment(_ counter: inout [UInt8]) {
        for i in counter.indices.reversed() {
            counter[i] &+= 1
            if counter[i] != 0 { return }
        }
    }

    private static let sbox: [UInt8] = {
        // Generated from the GF(2^8) inverse plus the affine transform instead of a literal table.
        var table = [UInt8](repeating: 0, count: 256)
        var p: UInt8 = 1, q: UInt8 = 1
        repeat {
            p = p ^ (p << 1) ^ (p & 0x80 != 0 ? 0x1B : 0)
            q ^= q << 1; q ^= q << 2; q ^= q << 4
            if q & 0x80 != 0 { q ^= 0x09 }
            let x = q ^ rotl(q, 1) ^ rotl(q, 2) ^ rotl(q, 3) ^ rotl(q, 4)
            table[Int(p)] = x ^ 0x63
        } while p != 1
        table[0] = 0x63
        return table
    }()

    private static func rotl(_ x: UInt8, _ n: UInt8) -> UInt8 { (x << n) | (x >> (8 - n)) }
    private static func xtime(_ x: UInt8) -> UInt8 { (x << 1) ^ (x & 0x80 != 0 ? 0x1B : 0) }

    private static let inverseSbox: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 256)
        for (value, substitute) in sbox.enumerated() { table[Int(substitute)] = UInt8(value) }
        return table
    }()
}
