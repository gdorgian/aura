import Foundation

// CryptoKit has no CCM mode, and this package stays free of platform frameworks. Only the forward cipher is
// required: CCM decrypts by encrypting counter blocks.
enum AESCCM {
    /// RFC 3610 decrypt with a 12-byte nonce (L = 3). Returns nil when the tag does not verify.
    static func open(ciphertext: [UInt8], tag: [UInt8], nonce: [UInt8], aad: [UInt8], key: [UInt8]) -> [UInt8]? {
        guard let aes = AES128(key: key), nonce.count == 12, tag.count >= 4, tag.count <= 16, tag.count % 2 == 0,
              aad.count < 0xFF00 else { return nil }

        func counterBlock(_ i: Int) -> [UInt8] {
            [2] + nonce + [UInt8((i >> 16) & 0xFF), UInt8((i >> 8) & 0xFF), UInt8(i & 0xFF)]
        }

        var plain = [UInt8]()
        plain.reserveCapacity(ciphertext.count)
        var index = 0
        while index < ciphertext.count {
            let stream = aes.encryptBlock(counterBlock(index / 16 + 1))
            for j in 0..<min(16, ciphertext.count - index) { plain.append(ciphertext[index + j] ^ stream[j]) }
            index += 16
        }

        let flags = UInt8((aad.isEmpty ? 0 : 0x40) | (((tag.count - 2) / 2) << 3) | 2)
        let length = plain.count
        var mac = aes.encryptBlock([flags] + nonce + [UInt8((length >> 16) & 0xFF), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)])
        func absorb(_ bytes: [UInt8]) {
            var offset = 0
            while offset < bytes.count {
                var block = mac
                for j in 0..<min(16, bytes.count - offset) { block[j] ^= bytes[offset + j] }
                mac = aes.encryptBlock(block)
                offset += 16
            }
        }
        if !aad.isEmpty { absorb([UInt8(aad.count >> 8), UInt8(aad.count & 0xFF)] + aad) }
        absorb(plain)

        let first = aes.encryptBlock(counterBlock(0))
        var difference: UInt8 = 0
        for j in 0..<tag.count { difference |= (mac[j] ^ first[j]) ^ tag[j] }
        return difference == 0 ? plain : nil
    }
}
