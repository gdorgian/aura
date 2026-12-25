import Foundation

/// Bluetooth's own services and characteristics have 16-bit ids. Phones print them short or in full, in either case.
enum ScaleUUID {
    private static let baseSuffix = "-0000-1000-8000-00805F9B34FB"

    /// "00002a9d-0000-1000-8000-00805f9b34fb" and "2a9d" are both "2A9D".
    static func short(_ uuid: String) -> String {
        let upper = uuid.uppercased()
        guard upper.count == 36, upper.hasPrefix("0000"), upper.hasSuffix(baseSuffix) else { return upper }
        return String(upper.dropFirst(4).prefix(4))
    }
}
