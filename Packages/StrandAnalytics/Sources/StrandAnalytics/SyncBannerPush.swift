import Foundation

/// When the strap-sync banner gets an update. In front, a new count goes out at most every 2 s. In the background
/// nobody watches a count, and each update costs battery, so only the phase goes out: one plain "Syncing…" with no
/// number to freeze, and again shortly before iOS would grey the banner out.
public enum SyncBannerPush: Equatable, Sendable {
    /// The count, the share and the time left.
    case numbers
    /// The phase alone.
    case plain

    public static let frontInterval: TimeInterval = 2
    /// How long before iOS calls the banner stale a background sync renews it.
    public static let renewBefore: TimeInterval = 120

    /// A sync reported progress. `showsNumbers`: the banner now carries a count, a share or a time.
    public static func onProgress(inBackground: Bool, countChanged: Bool, showsNumbers: Bool,
                                  sinceLastPush: TimeInterval, staleAfter: TimeInterval) -> SyncBannerPush? {
        if inBackground {
            return showsNumbers || sinceLastPush >= staleAfter - renewBefore ? .plain : nil
        }
        return countChanged && sinceLastPush >= frontInterval ? .numbers : nil
    }
}
