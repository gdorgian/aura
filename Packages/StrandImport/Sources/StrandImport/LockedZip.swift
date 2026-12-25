import Compression
import Foundation

// MARK: - Password-locked zips
//
// Xiaomi's data copy arrives as a zip locked with the classic zip password scheme, with the password in
// a separate email. A real one was also missing its closing index, so entries are found by walking the
// local headers rather than by the central directory: whole entries survive, and a cut-off one is skipped.
//
// STAY OFFLINE; every byte is untrusted. Output is bounded per entry and in total, names are reduced to
// their last path component, and each entry's checksum is verified before it is kept.

public enum LockedZip {

    public enum Failure: Error, Equatable {
        case wrongPassword
        case nothingReadable
    }

    static let maxEntryBytes = 256 << 20
    static let maxTotalBytes = 1 << 30

    /// True when the file is a zip whose first entry is password-locked.
    public static func isLocked(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 8), head.count == 8 else { return false }
        return head.starts(with: [0x50, 0x4B, 0x03, 0x04]) && head[head.startIndex + 6] & 1 == 1
    }

    /// Decrypt every whole entry into `folder`. Returns how many files were written.
    @discardableResult
    public static func unlock(_ url: URL, password: String, into folder: URL) throws -> Int {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let key = Array(password.utf8)

        var offset = 0
        var written = 0
        var total = 0
        while offset + 30 <= data.count, data.u32(offset) == 0x0403_4B50 {
            let flags = data.u16(offset + 6)
            let method = data.u16(offset + 8)
            let crc = data.u32(offset + 14)
            let packed = Int(data.u32(offset + 18))
            let size = Int(data.u32(offset + 22))
            let nameLength = Int(data.u16(offset + 26))
            let extraLength = Int(data.u16(offset + 28))
            let start = offset + 30 + nameLength + extraLength
            guard packed > 0 || flags & 1 == 0, start + packed <= data.count, start + nameLength >= 0 else { break }


            let rawName = String(decoding: data[(offset + 30)..<(offset + 30 + nameLength)], as: UTF8.self)
            let base = (rawName as NSString).lastPathComponent
            let usable = !base.isEmpty && !base.hasPrefix(".") && !rawName.hasSuffix("/")
            if usable, flags & 1 == 1, packed >= 12, size <= maxEntryBytes, total + size <= maxTotalBytes,
               method == 0 || method == 8 {
                let target = folder.appendingPathComponent(base)
                guard extract(data, from: start, packed: packed, method: method, size: size,
                              crc: crc, key: key, to: target) else {
                    try? fm.removeItem(at: target)
                    // The wrong password fails on the first entry with content; nothing else can make
                    // every byte of a whole entry disagree with its checksum.
                    if written == 0 { throw Failure.wrongPassword }
                    throw Failure.nothingReadable
                }
                written += 1
                total += size
            }

            offset = start + packed
            if flags & 8 != 0 {
                offset += data.count >= offset + 4 && data.u32(offset) == 0x0807_4B50 ? 16 : 12
            }
        }
        guard written > 0 else { throw Failure.nothingReadable }
        return written
    }

    // MARK: Decrypt and inflate

    private static func extract(_ data: Data, from start: Int, packed: Int, method: Int, size: Int,
                                crc: UInt32, key: [UInt8], to target: URL) -> Bool {
        var cipher = Cipher(password: key)
        var output = Inflater(method: method, limit: size)
        guard FileManager.default.createFile(atPath: target.path, contents: nil),
              let sink = try? FileHandle(forWritingTo: target) else { return false }
        defer { try? sink.close() }

        var running: UInt32 = 0xFFFF_FFFF
        var position = 0
        let chunk = 256 << 10
        var plain = [UInt8](repeating: 0, count: chunk)
        while position < packed {
            let count = min(chunk, packed - position)
            data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                let source = raw.bindMemory(to: UInt8.self)
                for i in 0..<count { plain[i] = cipher.decrypt(source[start + position + i]) }
            }
            let skip = position == 0 ? min(12, count) : 0
            let ok = plain.withUnsafeBufferPointer { buffer in
                output.feed(UnsafeBufferPointer(rebasing: buffer[skip..<count]), last: position + count == packed) { bytes in
                    for byte in bytes { running = Cipher.table[Int((running ^ UInt32(byte)) & 0xFF)] ^ (running >> 8) }
                    try? sink.write(contentsOf: Data(bytes))
                }
            }
            guard ok else { return false }
            position += count
        }
        return output.produced == size && running ^ 0xFFFF_FFFF == crc
    }

    private struct Cipher {
        static let table: [UInt32] = (0..<256).map { i -> UInt32 in
            (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? (c >> 1) ^ 0xEDB8_8320 : c >> 1 }
        }

        private var k0: UInt32 = 0x1234_5678
        private var k1: UInt32 = 0x2345_6789
        private var k2: UInt32 = 0x3456_7890

        init(password: [UInt8]) { password.forEach { update($0) } }

        private mutating func update(_ byte: UInt8) {
            k0 = (k0 >> 8) ^ Self.table[Int((k0 ^ UInt32(byte)) & 0xFF)]
            k1 = (k1 &+ (k0 & 0xFF)) &* 134_775_813 &+ 1
            k2 = (k2 >> 8) ^ Self.table[Int((k2 ^ (k1 >> 24)) & 0xFF)]
        }

        mutating func decrypt(_ byte: UInt8) -> UInt8 {
            let t = k2 | 2
            let plain = byte ^ UInt8(truncatingIfNeeded: (t &* (t ^ 1)) >> 8)
            update(plain)
            return plain
        }
    }

    /// Stored entries pass through; deflated ones go through a raw inflate. Stops at `limit` bytes.
    private struct Inflater {
        let method: Int
        let limit: Int
        private(set) var produced = 0
        private var stream: UnsafeMutablePointer<compression_stream>?
        private var outBuffer = [UInt8](repeating: 0, count: 256 << 10)

        init(method: Int, limit: Int) {
            self.method = method
            self.limit = limit
        }

        mutating func feed(_ input: UnsafeBufferPointer<UInt8>, last: Bool, emit: (UnsafeBufferPointer<UInt8>) -> Void) -> Bool {
            if method == 0 {
                produced += input.count
                guard produced <= limit else { return false }
                emit(input)
                return true
            }
            if stream == nil {
                let s = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
                guard compression_stream_init(s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
                    s.deallocate()
                    return false
                }
                stream = s
            }
            guard let s = stream else { return false }
            s.pointee.src_ptr = input.baseAddress ?? UnsafePointer(bitPattern: 1)!
            s.pointee.src_size = input.count
            var healthy = true
            outBuffer.withUnsafeMutableBufferPointer { out in
                while healthy {
                    s.pointee.dst_ptr = out.baseAddress!
                    s.pointee.dst_size = out.count
                    let status = compression_stream_process(s, last ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                    let count = out.count - s.pointee.dst_size
                    produced += count
                    if produced > limit || status == COMPRESSION_STATUS_ERROR { healthy = false; break }
                    if count > 0 { emit(UnsafeBufferPointer(rebasing: out[0..<count])) }
                    if status == COMPRESSION_STATUS_END { break }
                    // On the last block the stream still holds output until it reports its end.
                    if !last, s.pointee.src_size == 0, s.pointee.dst_size > 0 { break }
                    if last, count == 0, s.pointee.src_size == 0 { healthy = false; break }
                }
            }
            if !healthy || last {
                compression_stream_destroy(s)
                s.deallocate()
                stream = nil
            }
            return healthy
        }
    }
}

private extension Data {
    func u16(_ offset: Int) -> Int {
        Int(self[startIndex + offset]) | Int(self[startIndex + offset + 1]) << 8
    }
    func u32(_ offset: Int) -> UInt32 {
        UInt32(u16(offset)) | UInt32(u16(offset + 2)) << 16
    }
}
