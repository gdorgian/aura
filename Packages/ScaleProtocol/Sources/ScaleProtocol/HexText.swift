import Foundation

/// Hexadecimal text, as owners type it and as drivers save it.
enum HexText {
    /// Nil unless the text is exactly `count` bytes. Swift's own number parsing also takes a sign, so each digit
    /// is read alone.
    static func bytes(_ text: String, count: Int) -> [UInt8]? {
        guard text.utf8.count == count * 2 else { return nil }
        let digits = text.compactMap { $0.isASCII ? $0.hexDigitValue : nil }
        guard digits.count == count * 2 else { return nil }
        return (0..<count).map { UInt8(digits[$0 * 2] << 4 | digits[$0 * 2 + 1]) }
    }

    /// A 16-byte key as saved. Pasted text often ends in a space or a line break.
    static func key(_ text: String?) -> [UInt8]? {
        text.flatMap { bytes($0.trimmingCharacters(in: .whitespacesAndNewlines), count: 16) }
    }

    static func lower(_ bytes: [UInt8]) -> String {
        bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }

    static func upper(_ bytes: [UInt8]) -> String { lower(bytes).uppercased() }
}
