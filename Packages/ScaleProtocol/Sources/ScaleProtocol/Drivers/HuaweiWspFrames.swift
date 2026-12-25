import Foundation

/// Cuts messages to a WSP scale into frames and puts the scale's frames together again (protocol notes, "Frames").
enum HuaweiWspFrame {
    static let mostBytesPerFrame = 15
    static let mostBytesPerMessage = 240

    static func cut(_ body: [UInt8], encrypted: Bool) -> [[UInt8]] {
        guard body.count <= mostBytesPerMessage else { return [] }
        let count = max(1, (body.count + mostBytesPerFrame - 1) / mostBytesPerFrame)
        return (0..<count).map { index in
            let part = body.dropFirst(index * mostBytesPerFrame).prefix(mostBytesPerFrame)
            let frame = [encrypted ? 0xDC : 0xDB, UInt8(part.count + 3), UInt8((count - 1) << 4 | index)] + part
            // The scale counts its two checksum bytes in, as zeros.
            let sum = CRC16.xmodem(frame + [0, 0])
            return frame + [UInt8(sum & 0xFF), UInt8(sum >> 8)]
        }
    }

    /// One frame from the scale after its checks.
    struct Piece {
        let encrypted: Bool
        let count: Int
        let index: Int
        let body: [UInt8]

        init?(_ bytes: [UInt8]) {
            guard bytes.count >= 5, bytes[0] == 0xBD || bytes[0] == 0xCD else { return nil }
            let length = Int(bytes[1])
            guard length >= 3, length + 2 <= bytes.count,
                  ScaleBytes.u16le(bytes, bytes.count - 2) == Int(CRC16.modbus(bytes.dropLast(2))) else { return nil }
            encrypted = bytes[0] == 0xCD
            count = Int(bytes[2] >> 4) + 1
            index = Int(bytes[2] & 0x0F)
            guard index < count else { return nil }
            body = Array(bytes[3..<length])
        }
    }
}

/// Collects the frames of one characteristic.
struct HuaweiWspJoiner: Sendable {
    struct Message { let encrypted: Bool; let body: [UInt8] }

    private var encrypted = false
    private var count = 0
    private var parts: [Int: [UInt8]] = [:]

    /// Returns a message as soon as its last missing frame is in. A damaged frame leaves the unfinished message alone.
    mutating func add(_ bytes: [UInt8]) -> Message? {
        guard let piece = HuaweiWspFrame.Piece(bytes) else { return nil }
        if piece.index == 0 {
            parts = [:]
            encrypted = piece.encrypted
            count = piece.count
        } else if parts.isEmpty || piece.count != count || piece.encrypted != encrypted {
            parts = [:]
            return nil
        }
        parts[piece.index] = piece.body
        guard parts.count == count else { return nil }
        let body = (0..<count).flatMap { parts[$0] ?? [] }
        parts = [:]
        return Message(encrypted: encrypted, body: body)
    }
}
