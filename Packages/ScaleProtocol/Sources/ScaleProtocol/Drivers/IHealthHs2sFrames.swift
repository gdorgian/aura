import Foundation

/// Framing and cipher of the iHealth and Wyze scales. Source: protocol notes, section 4.
struct IHealthHs2sFrame: Equatable {
    let command: UInt8
    let payload: [UInt8]

    private static let fromPhone: UInt8 = 0xB0
    private static let fromScale: UInt8 = 0xA0
    private static let protocolMark: UInt8 = 0xA9
    /// The scale's characteristics carry 20 bytes at a time.
    private static let pieceSize = 20

    /// One frame to the scale, cut into the pieces to write.
    func pieces(sequence: UInt16) -> [[UInt8]] {
        let content = [UInt8(sequence >> 8), UInt8(sequence & 0xFF), Self.protocolMark, command] + payload
        let frame = [Self.fromPhone, UInt8(truncatingIfNeeded: content.count)] + content + [content.reduce(0, &+)]
        return stride(from: 0, to: frame.count, by: Self.pieceSize).map {
            Array(frame[$0..<min($0 + Self.pieceSize, frame.count)])
        }
    }

    /// Joins incoming pieces. A notification can end a frame, hold several, or be damaged.
    struct Joiner {
        private var waiting: [UInt8] = []

        /// Adds one notification and returns every frame that is now complete.
        mutating func add(_ bytes: [UInt8]) -> [IHealthHs2sFrame] {
            waiting += bytes
            var frames: [IHealthHs2sFrame] = []
            var start = 0
            while start < waiting.count {
                guard isPossibleStart(start) else { start += 1; continue }
                guard start + 1 < waiting.count else { break }
                let count = Int(waiting[start + 1])
                let end = start + count + 3
                guard end <= waiting.count else { break }
                let content = waiting[(start + 2)..<(start + 2 + count)]
                guard content.reduce(0, &+) == waiting[end - 1] else {
                    // A lost piece makes a frame swallow the next one, so look for that one inside.
                    start += 1
                    continue
                }
                frames.append(IHealthHs2sFrame(command: waiting[start + 5], payload: Array(waiting[(start + 6)..<(end - 1)])))
                start = end
            }
            waiting.removeFirst(min(start, waiting.count))
            return frames
        }

        /// Judges as much of the header as has come.
        private func isPossibleStart(_ start: Int) -> Bool {
            guard waiting[start] == IHealthHs2sFrame.fromScale else { return false }
            if start + 1 < waiting.count, waiting[start + 1] < 4 { return false }
            if start + 4 < waiting.count, waiting[start + 4] != IHealthHs2sFrame.protocolMark { return false }
            return true
        }
    }
}

/// XXTEA (Needham and Wheeler, "Correction to XTEA", 1998) with little-endian words and the data's length
/// in bytes as one extra word at the end.
enum IHealthHs2sCipher {
    private static let delta: UInt32 = 0x9E37_79B9

    static func encrypt(_ data: [UInt8], key: [UInt8]) -> [UInt8] {
        guard !data.isEmpty, key.count == 16 else { return [] }
        let padding = [UInt8](repeating: 0, count: (4 - data.count % 4) % 4)
        var v = words(data + padding) + [UInt32(truncatingIfNeeded: data.count)]
        let k = words(key), last = v.count - 1
        var sum: UInt32 = 0
        for _ in 0..<rounds(v.count) {
            sum = sum &+ delta
            for p in 0...last {
                let before = v[p == 0 ? last : p - 1], after = v[p == last ? 0 : p + 1]
                v[p] = v[p] &+ mix(before: before, after: after, sum: sum, position: p, key: k)
            }
        }
        return bytes(v)
    }

    static func decrypt(_ data: [UInt8], key: [UInt8]) -> [UInt8]? {
        guard data.count >= 8, data.count % 4 == 0, key.count == 16 else { return nil }
        var v = words(data)
        let k = words(key), last = v.count - 1
        var sum = UInt32(truncatingIfNeeded: rounds(v.count)) &* delta
        while sum != 0 {
            for p in stride(from: last, through: 0, by: -1) {
                let before = v[p == 0 ? last : p - 1], after = v[p == last ? 0 : p + 1]
                v[p] = v[p] &- mix(before: before, after: after, sum: sum, position: p, key: k)
            }
            sum = sum &- delta
        }
        let length = Int(v[last]), most = data.count - 4
        guard length >= most - 3, length <= most else { return nil }
        return Array(bytes(v).prefix(length))
    }

    private static func rounds(_ wordCount: Int) -> Int { 6 + 52 / wordCount }

    private static func mix(before z: UInt32, after y: UInt32, sum: UInt32, position: Int, key: [UInt32]) -> UInt32 {
        let shifts = ((z >> 5) ^ (y << 2)) &+ ((y >> 3) ^ (z << 4))
        let keyWord = key[(position & 3) ^ Int((sum >> 2) & 3)]
        return shifts ^ ((sum ^ y) &+ (keyWord ^ z))
    }

    private static func words(_ data: [UInt8]) -> [UInt32] {
        stride(from: 0, to: data.count, by: 4).map { start in
            (0..<4).reduce(UInt32(0)) { $0 | UInt32(data[start + $1]) << UInt32(8 * $1) }
        }
    }

    private static func bytes(_ words: [UInt32]) -> [UInt8] {
        words.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> UInt32(8 * $0)) } }
    }
}
