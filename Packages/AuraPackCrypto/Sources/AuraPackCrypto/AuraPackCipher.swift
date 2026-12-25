import CryptoKit
import Foundation

/// An encrypted pack, as `Tools/aura-data-pack.py` writes it:
///
///     header   "AUPK" | version u8 | chunk size u32 BE | plain length u64 BE      (17 bytes)
///     chunk i  nonce (12) | AES-256-GCM ciphertext | tag (16)                    (CryptoKit's `combined`)
///
/// Every chunk holds `chunk size` plain bytes, the last one the rest. Each chunk is sealed with the header and
/// its index (u64 BE) as authenticated data, so a changed header, a moved, dropped or added chunk fails like
/// a changed byte. Nothing in the file is readable without the key.
public enum AuraPackCipher {
    public static let magic = Array("AUPK".utf8)
    public static let version: UInt8 = 1
    public static let headerSize = 17
    /// Nonce and tag around each chunk.
    public static let overhead = 28
    /// Larger chunks are refused, so a broken header can never ask for a huge read.
    public static let maxChunkSize = 16 << 20

    public enum Failure: Error, Equatable {
        /// Not a pack, an unknown version, or an impossible chunk size.
        case header
        /// The file is longer or shorter than its header says.
        case size
        /// A chunk did not open: a wrong key or changed bytes.
        case chunk
    }

    public struct Header: Equatable {
        public let chunkSize: Int
        public let length: UInt64

        public init(chunkSize: Int, length: UInt64) {
            self.chunkSize = chunkSize
            self.length = length
        }

        public init(parsing data: Data) throws {
            let b = Array(data)
            guard b.count == AuraPackCipher.headerSize, Array(b[0..<4]) == AuraPackCipher.magic,
                  b[4] == AuraPackCipher.version else { throw Failure.header }
            let size = b[5..<9].reduce(0) { $0 << 8 | Int($1) }
            guard size > 0, size <= AuraPackCipher.maxChunkSize else { throw Failure.header }
            chunkSize = size
            length = b[9..<17].reduce(0) { $0 << 8 | UInt64($1) }
        }

        public var bytes: Data {
            var d = Data(AuraPackCipher.magic)
            d.append(AuraPackCipher.version)
            d.append(contentsOf: withUnsafeBytes(of: UInt32(chunkSize).bigEndian, Array.init))
            d.append(contentsOf: withUnsafeBytes(of: length.bigEndian, Array.init))
            return d
        }

        public var chunks: UInt64 { length == 0 ? 0 : (length - 1) / UInt64(chunkSize) + 1 }

        /// The pack's whole size in bytes.
        public var packSize: UInt64 { UInt64(AuraPackCipher.headerSize) + length + chunks * UInt64(AuraPackCipher.overhead) }
    }

    /// What each chunk is sealed with besides its bytes.
    public static func associatedData(_ header: Header, index: UInt64) -> Data {
        header.bytes + withUnsafeBytes(of: index.bigEndian, Array.init)
    }

    /// Opens `pack` into `output` one chunk at a time, so memory stays at about one chunk whatever the size.
    /// Every tag is checked; on any failure the output is removed.
    public static func decrypt(_ pack: URL, to output: URL, key: SymmetricKey) throws {
        let fm = FileManager.default
        do {
            let input = try FileHandle(forReadingFrom: pack)
            defer { try? input.close() }
            guard let head = try input.read(upToCount: headerSize), head.count == headerSize else { throw Failure.header }
            let header = try Header(parsing: head)
            let size = try pack.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(UInt64.init)
            guard size == header.packSize else { throw Failure.size }
            guard fm.createFile(atPath: output.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            let out = try FileHandle(forWritingTo: output)
            defer { try? out.close() }
            var left = header.length
            for index in 0..<header.chunks {
                let plain = Int(min(UInt64(header.chunkSize), left))
                try autoreleasepool {
                    guard let combined = try input.read(upToCount: plain + overhead), combined.count == plain + overhead
                    else { throw Failure.size }
                    let opened: Data
                    do {
                        opened = try AES.GCM.open(AES.GCM.SealedBox(combined: combined), using: key,
                                                  authenticating: associatedData(header, index: index))
                    } catch { throw Failure.chunk }
                    try out.write(contentsOf: opened)
                }
                left -= UInt64(plain)
            }
        } catch {
            try? fm.removeItem(at: output)
            throw error
        }
    }
}
