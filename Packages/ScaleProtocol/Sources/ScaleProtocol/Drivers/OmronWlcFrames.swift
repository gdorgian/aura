import Foundation

/// Requests to an Omron scale. Reading is all this driver can do: the protocol's memory writes are not built here.
enum OmronWlcRequest {
    static let open = frame(type: 0x0000, address: 0, size: 0x10)
    static let close = frame(type: 0x0F00, address: 0, size: 0)

    static func read(address: Int, size: Int) -> [UInt8] { frame(type: 0x0100, address: address, size: size) }

    private static func frame(type: Int, address: Int, size: Int) -> [UInt8] {
        let content = [0x08, type >> 8, type, address >> 8, address, size, 0x00].map { UInt8(truncatingIfNeeded: $0) }
        return content + [content.reduce(0, ^)]
    }
}

/// A frame from the scale.
struct OmronWlcAnswer: Equatable {
    static let opened = 0x8000
    static let memory = 0x8100

    let type: Int
    let address: Int
    let data: [UInt8]

    init?(_ frame: [UInt8]) {
        guard frame.count >= 8, frame.reduce(0, ^) == 0 else { return nil }
        type = Int(frame[1]) << 8 | Int(frame[2])
        address = Int(frame[3]) << 8 | Int(frame[4])
        let size = Int(frame[5])
        // A size without that much data is how the scale says the memory is empty.
        data = size > frame.count - 8 ? [UInt8](repeating: 0xFF, count: size) : Array(frame[6..<(6 + size)])
    }

    /// The data in exactly the size that was asked for, so that one odd answer cannot shift all later records.
    func data(size: Int) -> [UInt8] {
        Array(data.prefix(size)) + [UInt8](repeating: 0xFF, count: max(0, size - data.count))
    }

    /// Joins the pieces of an answer. Piece i comes on receive channel i, in any order.
    struct Joiner {
        private static let pieceSize = 16
        private var pieces: [Int: [UInt8]] = [:]

        /// Returns the bytes of a whole frame, still unchecked, once all its pieces are there.
        mutating func add(_ piece: [UInt8], channel: Int) -> [UInt8]? {
            pieces[channel] = piece
            guard let length = pieces[0]?.first.map(Int.init) else { return nil }
            let count = max(1, (length + Self.pieceSize - 1) / Self.pieceSize)
            guard count <= OmronWlcDriver.receiveChannels.count else { pieces = [:]; return nil }
            let present = (0..<count).compactMap { pieces[$0] }
            guard present.count == count else { return nil }
            pieces = [:]
            let joined = present.flatMap { $0 }
            // Too short stays too short, so the check refuses it.
            return joined.count < length ? [] : Array(joined.prefix(length))
        }
    }
}
