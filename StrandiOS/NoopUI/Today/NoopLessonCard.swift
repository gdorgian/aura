import SwiftUI

/// Today's lesson: one thing Aura can do, from the guides' list, at most one a calendar day. A tap opens it
/// (`NoopGuideCenter.open`); a tap or a swipe counts it as seen. No card on the day Aura was installed, none for a
/// feature that is off, and none once every lesson is seen.
@MainActor
struct NoopLessonCard: View {
    let lesson: NoopGuide
    let open: () -> Void
    let later: () -> Void

    /// "day|id": the day's lesson, chosen once that day (an empty id: none that day).
    private static let dayKey = "noop.guides.dayLesson"
    /// The first day Aura was on the phone: no lesson then.
    private static let firstDayKey = "noop.guides.firstDay"
    /// In the guides' bookkeeping store; `--noop-auto-guides` puts them back as they were.
    static let keys = [dayKey, firstDayKey]
    private static var store: UserDefaults { NoopGuideCenter.store }

    /// `--noop-auto-guides`: while set, `pictured` is the card, whatever the day, and nothing is saved.
    static var picturing = false
    static var pictured: NoopGuide?
    /// Posted when `pictured` changes, so Today reads its card again.
    static let changed = Notification.Name("noop.lesson.changed")

    /// The day's lesson while it is not seen yet. Seen, it stays the day's lesson, so no other comes until tomorrow.
    static func due(now: Date = Date()) -> NoopGuide? {
        if picturing { return pictured }
        let today = Repository.localDayKey(now)
        guard today > firstDay(today: today) else { return nil }
        let saved = store.string(forKey: dayKey)?.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let lesson: NoopGuide?
        if let saved, saved.count == 2, saved[0] == today {
            lesson = NoopGuide(rawValue: String(saved[1]))
        } else {
            let seen = NoopGuideCenter.seen
            lesson = NoopGuide.allCases.first { !seen.contains($0.rawValue) && $0.wanted }
            store.set(today + "|" + (lesson?.rawValue ?? ""), forKey: dayKey)
        }
        // Seen, or turned off since the morning (food tracking): gone at once.
        guard let lesson, !NoopGuideCenter.seen.contains(lesson.rawValue), lesson.wanted else { return nil }
        return lesson
    }

    /// The day the app's folder was made, kept once; today when it cannot be read.
    private static func firstDay(today: String) -> String {
        if let day = store.string(forKey: firstDayKey) { return day }
        let made = (try? FileManager.default.attributesOfItem(atPath: NSHomeDirectory()))?[.creationDate] as? Date
        let day = made.map(Repository.localDayKey) ?? today
        store.set(day, forKey: firstDayKey)
        return day
    }

    /// Opened or swiped away: seen.
    static func handled(_ lesson: NoopGuide) {
        guard !picturing else { return }
        NoopGuideCenter.markSeen(lesson)
    }

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.warm, eyebrow: "Guides", title: lesson.title, message: lesson.line,
                       decline: "Got it", accept: "Open",
                       onDecline: later, onAccept: open, onOpen: open) {
            Image(systemName: lesson.symbol)
        }
    }
}
