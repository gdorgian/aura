import Foundation

/// The one thing Sober writes outside Aura: what its widgets draw. The app writes it (`SoberStore`), only when it changes.
///
/// It holds a count and the next chips' dates, and nothing that says what they are about: no reason, person, note or id,
/// and the habit's name only when the wearer asked for details and Sober is not locked. With the lock on it says only that.
/// Resting and ended counters, and cut-down goals, are never in it.
public struct SoberOutside: Codable, Equatable, Sendable {
    public struct Step: Codable, Equatable, Sendable {
        /// The chip, in days (365 × n for a year), and when it is reached.
        public var days: Int
        public var at: Int
        /// "30 days", in the app's language.
        public var name: String
        public init(days: Int, at: Int, name: String) { self.days = days; self.at = at; self.name = name }
    }

    public struct Counter: Codable, Equatable, Sendable {
        /// Free since, unix seconds.
        public var since: Int
        /// The last chip reached, if any, and the next few.
        public var steps: [Step]
        public var title: String?
        public init(since: Int, steps: [Step], title: String? = nil) { self.since = since; self.steps = steps; self.title = title }
    }

    public var locked: Bool
    public var counter: Counter?

    public init(locked: Bool = false, counter: Counter? = nil) {
        self.locked = locked
        self.counter = locked ? nil : counter
    }

    // MARK: Store

    public static let storageKey = "noop.widget.sober.v1"
    public static let kind = "SoberWidget", momentKind = "SoberMomentWidget"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: WidgetSnapshot.suiteName) }

    public static func load() -> SoberOutside? {
        defaults?.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(SoberOutside.self, from: $0) }
    }

    /// Writes `next`, or removes the key for nil. Returns whether anything changed.
    @discardableResult
    public static func save(_ next: SoberOutside?) -> Bool {
        guard next != load() else { return false }
        if let next, let data = try? JSONEncoder().encode(next) {
            defaults?.set(data, forKey: storageKey)
        } else {
            defaults?.removeObject(forKey: storageKey)
        }
        return true
    }

    // MARK: What a widget draws

    /// The dial at one moment, the same face as the page's (`SoberMath.Dial`).
    public struct Face: Equatable, Sendable {
        /// Lines on the face, and how many are lit.
        public var lines: Int
        public var done: Int
        /// Days free; hours in the first day.
        public var number: Int
        public var inHours: Bool
        /// Whole years, 0 before the first: the face is closed then.
        public var years: Int
        public var next: Step?
    }

    /// Nil when there is nothing to say: locked, hidden by iOS (`redacted`), no counter, or one that has not begun.
    public func face(at date: Date, redacted: Bool = false) -> Face? {
        let now = Int(date.timeIntervalSince1970)
        guard !redacted, !locked, let counter, counter.since <= now else { return nil }
        let seconds = now - counter.since, last = counter.steps.last { $0.at <= now }, next = counter.steps.first { $0.at > now }
        let year = last.flatMap { $0.days >= 365 ? $0 : nil }
        let lines = year == nil ? (next ?? last)?.days ?? 1 : 365
        return Face(lines: lines, done: min(lines, (now - (year?.at ?? counter.since)) / 86_400),
                    number: seconds < 86_400 ? seconds / 3_600 : seconds / 86_400, inHours: seconds < 86_400, years: (year?.days ?? 0) / 365, next: next)
    }

    /// The moments the face changes from `date` on: each hour of the first day, then each new day and chip, a week ahead.
    public func changes(after date: Date) -> [Date] {
        guard !locked, let counter else { return [] }
        let now = Int(date.timeIntervalSince1970), end = now + 7 * 86_400
        var at = Set(counter.steps.map(\.at))
        let first = counter.since + 86_400
        if now < first { at.formUnion(stride(from: counter.since, through: first, by: 3_600)) }
        // Days run from the start, and from an anniversary, whose hour the clocks may have moved.
        for from in [counter.since] + counter.steps.filter({ $0.days >= 365 }).map(\.at) where from <= end {
            at.formUnion(stride(from: from + max(0, (now - from) / 86_400) * 86_400, through: end, by: 86_400))
        }
        return at.filter { $0 > now && $0 <= end }.sorted().map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
}
