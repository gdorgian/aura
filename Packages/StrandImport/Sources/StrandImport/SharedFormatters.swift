import Foundation

// Formatters are kept because making one per row was a measurable cost on imports with tens of thousands of rows.
// Two imports can run at once, so each kept formatter is used by one thread at a time.

/// A date formatter whose pattern and zone are set for each parse. The lock is held from setting them to reading
/// the date: without it, one import can parse with the zone of another.
final class SharedPatternFormatter: Sendable {
    private let lock = NSLock()
    private let formatter: DateFormatter

    init(lenient: Bool? = nil) {
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        if let lenient { formatter.isLenient = lenient }
    }

    /// The date by the first pattern that fits.
    func date(from text: String, patterns: [String], timeZone: TimeZone) -> Date? {
        lock.lock(); defer { lock.unlock() }
        formatter.timeZone = timeZone
        for pattern in patterns {
            formatter.dateFormat = pattern
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

/// `@unchecked`: `formatter` is not Sendable, and is used only under `lock`.
final class SharedISO8601Formatter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter = ISO8601DateFormatter()

    init(_ options: ISO8601DateFormatter.Options) { formatter.formatOptions = options }

    func date(from text: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return formatter.date(from: text)
    }

    func string(from date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return formatter.string(from: date)
    }
}
