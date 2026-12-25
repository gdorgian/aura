import Foundation

/// The two 16-bit checksums scales put on their frames.
enum CRC16 {
    /// CRC-16/XMODEM: polynomial 1021, starts at 0, high bit first.
    static func xmodem(_ bytes: [UInt8]) -> UInt16 {
        bytes.reduce(0) { sum, byte in
            (0..<8).reduce(sum ^ UInt16(byte) << 8) { value, _ in value & 0x8000 != 0 ? value << 1 ^ 0x1021 : value << 1 }
        }
    }

    /// CRC-16/MODBUS: polynomial 8005, starts at FFFF, low bit first.
    static func modbus(_ bytes: some Sequence<UInt8>) -> UInt16 {
        bytes.reduce(0xFFFF) { sum, byte in
            (0..<8).reduce(sum ^ UInt16(byte)) { value, _ in value & 1 != 0 ? value >> 1 ^ 0xA001 : value >> 1 }
        }
    }
}
