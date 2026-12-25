import Foundation

/// The international pound and the stone of 14 pounds, both exact.
enum ScaleUnit {
    static let kgPerPound = 0.45359237
    static let kgPerStone = 6.35029318
}

/// Numbers on their way to a scale. Nothing here can trap, whatever a scale sent or a saved text holds.
/// Reading is in `ScaleBytes`.
enum ScaleNumber {
    /// Fraction dropped, held to `range`. Not-a-number counts as 0. `Int(_:)` alone would trap on it and on
    /// huge values.
    static func whole(_ value: Double, in range: ClosedRange<Int> = -1_000_000_000_000...1_000_000_000_000) -> Int {
        guard !value.isNaN else { return min(max(0, range.lowerBound), range.upperBound) }
        return Int(min(max(value, Double(range.lowerBound)), Double(range.upperBound)))
    }

    /// A saved whole number, nil when it is missing, unreadable or out of range.
    static func saved(_ text: String?, in range: ClosedRange<Int>) -> Int? {
        guard let text, let value = Int(text), range.contains(value) else { return nil }
        return value
    }

    static func littleEndian16(_ value: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)]
    }

    static func bigEndian16(_ value: Int) -> [UInt8] { littleEndian16(value).reversed() }

    static func littleEndian32(_ value: Int) -> [UInt8] { littleEndian16(value) + littleEndian16(value >> 16) }

    static func bigEndian32(_ value: Int) -> [UInt8] { littleEndian32(value).reversed() }

    /// Unix seconds, held to what four bytes can say.
    static func unixSeconds(_ moment: Date) -> Int {
        whole(moment.timeIntervalSince1970, in: 0...Int(UInt32.max))
    }
}
