import Foundation

/// Pure scheduling policy for iOS's best-effort background refresh: the Apple Health write-back, and the read of a
/// Fitbit from Google.
///
/// The BackgroundTasks framework decides the actual delivery time; this interval is only the earliest
/// time at which NOOP asks to be considered again. Keeping the policy framework-free makes the cadence
/// and authorization gate testable in the macOS-hosted app test target.
enum HealthWritebackSchedulePolicy {
    static let refreshInterval: TimeInterval = 60 * 60

    static func shouldSchedule(isAuthorized: Bool, readsGoogle: Bool) -> Bool {
        isAuthorized || readsGoogle
    }

    static func earliestBeginDate(after date: Date) -> Date {
        date.addingTimeInterval(refreshInterval)
    }
}
