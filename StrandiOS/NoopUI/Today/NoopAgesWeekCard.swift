import SwiftUI

/// Today's card once last week's body age is worked out (it lands on Monday): it says the age is ready and leads to
/// Your ages. The age and its change show only there, after the tap. It stays until it is
/// opened or put away, at the latest until the week ends, and that week it does not come back. No card while body
/// age is still building or with no week before to compare.
struct NoopAgesWeekCard: View {
    let open: () -> Void
    let later: () -> Void

    private static let handledKey = "noop.ages.weekCardHandled"
    /// No view reads it: kept out of the standard store, whose every write redraws the `@AppStorage` views.
    private static let store = UserDefaults.bookkeeping(moving: [handledKey])

    /// `--noop-ages-week-card` (and `--noop-auto-guides`, which pictures it): the card whatever the week and the data.
    /// Nothing is saved then.
    private static let forced = CommandLine.arguments.contains("--noop-ages-week-card")
        || CommandLine.arguments.contains("--noop-auto-guides")
        || CommandLine.arguments.contains("--noop-designed-cards")

    /// The week a recap closes, as the day key of its last day.
    static func week(_ recap: AgesWeekRecap) -> String { Repository.localDayKey(recap.end) }

    /// Last week's recap while its card is due.
    static func due(now: Date = Date()) -> AgesWeekRecap? {
        let lastWeek = Repository.localDayKey(NoopAgesRecord.weekEnd(now))
        let recap = AgesWeekRecap.load().flatMap { week($0) == lastWeek ? $0 : nil }
        if forced {
            return recap ?? AgesWeekRecap(bodyAge: 33.6, change: -0.4, mover: nil, end: NoopAgesRecord.weekEnd(now))
        }
        guard let recap, store.string(forKey: handledKey) != lastWeek else { return nil }
        return recap
    }

    /// Opened or put away: gone for the rest of that week.
    static func handled(_ recap: AgesWeekRecap) {
        guard !forced else { return }
        store.set(week(recap), forKey: handledKey)
    }

    var body: some View {
        NoopNoticeCard(tint: NoopAgeTone.shared.accent, eyebrow: "Your ages",
                       title: "Your body age for last week is ready",
                       message: "It is waiting on Your ages. Tap to see it.",
                       decline: "Later", accept: "Open",
                       onDecline: later, onAccept: open, onOpen: open, card: .bodyAgeReady) {
            Image(systemName: "hourglass")
        }
    }
}
