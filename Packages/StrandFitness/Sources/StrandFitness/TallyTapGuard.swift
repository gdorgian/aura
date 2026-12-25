import Foundation

/// Keeps one tap on a Tally button outside the app from logging twice.
///
/// When iOS has to launch Aura to run the tap nothing moves for a second or two, so people press again and both
/// presses arrive. A widget's button carries the revision of the counts it was drawn with: a second press of a
/// button that has not been redrawn since is the same tap, and a press after the redraw is a new set. A Control
/// Center or notification button has no revision, so only a press right after the last one is dropped.
public struct TallyTapGuard: Sendable {
    /// A stale button works again after this long, so a redraw that never came cannot leave it dead.
    public static let sameButton: TimeInterval = 10
    public static let noRevision: TimeInterval = 1.5

    private var last: [String: (revision: Int?, at: Date)] = [:]

    public init() {}

    /// Whether this tap logs. A tap that is let through is remembered.
    public mutating func accepts(_ key: String, revision: Int?, at now: Date) -> Bool {
        if let l = last[key], now >= l.at {
            let since = now.timeIntervalSince(l.at)
            if since < Self.noRevision, revision == nil || l.revision == nil { return false }
            if since < Self.sameButton, let revision, revision == l.revision { return false }
        }
        last[key] = (revision, now)
        return true
    }

    /// The tap did not save, so the next one is not a repeat of it.
    public mutating func forget(_ key: String) { last[key] = nil }
}
