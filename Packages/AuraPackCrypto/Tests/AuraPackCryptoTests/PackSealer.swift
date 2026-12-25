import AuraPackCrypto
import CryptoKit
import Foundation

/// The writer, as `Tools/aura-data-pack.py` does it, for the tests. Nonces are an HMAC of the chunk's
/// index and bytes under a key made from the pack key, so the same files always give the same pack.
enum PackSealer {
    static func seal(_ plain: Data, key: SymmetricKey, chunkSize: Int) throws -> Data {
        let header = AuraPackCipher.Header(chunkSize: chunkSize, length: UInt64(plain.count))
        let nonceKey = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data("aura pack nonce".utf8), using: key)))
        var out = header.bytes
        var index: UInt64 = 0
        var start = plain.startIndex
        while start < plain.endIndex {
            let chunk = plain[start..<min(start + chunkSize, plain.endIndex)]
            let mac = HMAC<SHA256>.authenticationCode(for: withUnsafeBytes(of: index.bigEndian, Array.init) + chunk, using: nonceKey)
            let nonce = try AES.GCM.Nonce(data: Data(mac).prefix(12))
            let box = try AES.GCM.seal(chunk, using: key, nonce: nonce,
                                       authenticating: AuraPackCipher.associatedData(header, index: index))
            out.append(box.combined!)
            start += chunkSize
            index += 1
        }
        return out
    }
}
