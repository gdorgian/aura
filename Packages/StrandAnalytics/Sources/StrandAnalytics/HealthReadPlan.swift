import Foundation

/// How far back a read of Apple Health has to go (24 Dec 2026).
///
/// Health can say which samples came or went since the last read. With nothing old among them, only the last days
/// are read; an old edit or a late entry is read from its own day. A removed sample does not say which day it was
/// on, so any removal reads the whole window, and so does the first read of a day, a change of time zone and a store
/// that is not the one last read into (a restored backup, a reset).
public struct HealthReadPlan: Codable, Equatable, Sendable {
    /// When the whole window was last read, Unix seconds.
    public var wholeAt: Int
    /// The time zone the days were cut in.
    public var timeZone: String
    /// Written into the store with the rows: a store without it holds other rows.
    public var stamp: Int
    /// The oldest sample that came since the last read, Unix seconds.
    public var oldest: Int?
    /// A sample went since the last read.
    public var removed = false

    public init(wholeAt: Int, timeZone: String, stamp: Int) {
        self.wholeAt = wholeAt; self.timeZone = timeZone; self.stamp = stamp
    }

    /// What came and went since the last look. `ownWrite`: Aura has just written to Health, and the samples that went
    /// are its own older copies.
    public mutating func note(oldest found: Int?, removed gone: Bool, ownWrite: Bool = false) {
        if let found { oldest = min(oldest ?? found, found) }
        if gone && !ownWrite { removed = true }
    }

    public enum Reach: Equatable, Sendable {
        case whole
        /// Write the days from `write` on. The read starts a day earlier, so an entry over midnight is read whole.
        case days(read: Date, write: Date)
    }

    static let wholeEvery = 86_400
    /// A meal is one entry for its first ten minutes, so a sample just after midnight can belong to the day before.
    static let lead = 600

    /// `windowStart`: the first day of the whole window. `storeStamp`: the stamp found in the store.
    public func reach(now: Date, windowStart: Date, storeStamp: Int?, calendar: Calendar) -> Reach {
        let age = Int(now.timeIntervalSince1970) - wholeAt
        guard storeStamp == stamp, timeZone == calendar.timeZone.identifier, !removed,
              age >= 0, age < Self.wholeEvery else { return .whole }
        let today = calendar.startOfDay(for: now)
        let changed = oldest.map { calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0 - Self.lead))) } ?? today
        let write = min(changed, today)
        guard let read = calendar.date(byAdding: .day, value: -1, to: write), read > windowStart else { return .whole }
        return .days(read: read, write: write)
    }

    /// The plan after a read that landed in the store.
    public func after(whole: Bool, now: Date, stamp: Int, timeZone: String) -> HealthReadPlan {
        HealthReadPlan(wholeAt: whole ? Int(now.timeIntervalSince1970) : wholeAt, timeZone: timeZone, stamp: stamp)
    }
}
