import Foundation
import StrandTraining

/// What the routine-start offer remembers (`StartOffer`): the offers already answered, the sessions run
/// lighter on purpose, and the first day of an accepted lighter week. Written only when the wearer answers,
/// to the bookkeeping store, which no view reads.
enum LiftStartOfferMemory {
    private static let answeredKey = "lift.startOffer.answered"
    private static let easedKey = "lift.startOffer.eased"
    private static let weekKey = "lift.startOffer.weekStart"
    private static let skippedKey = "lift.startOffer.skipped"
    /// Enough to cover every trigger that can still fire; older entries are dropped.
    private static let keep = 60

    private static var store: UserDefaults { UserDefaults.bookkeeping(moving: []) }

    static var answered: Set<String> { Set(store.stringArray(forKey: answeredKey) ?? []) }

    static func answer(_ key: String) {
        var list = store.stringArray(forKey: answeredKey) ?? []
        guard !list.contains(key) else { return }
        list.append(key)
        store.set(Array(list.suffix(keep)), forKey: answeredKey)
    }

    /// Start times (unix seconds) of sessions run lighter by an accepted offer. They stay out of the usual
    /// strength the lighter-week rule compares against.
    static var easedStarts: Set<Int> { Set((store.array(forKey: easedKey) as? [Int]) ?? []) }

    static func wasEased(startTs: Int) -> Bool { easedStarts.contains(startTs) }

    static func markEased(startTs: Int) {
        var list = (store.array(forKey: easedKey) as? [Int]) ?? []
        guard !list.contains(startTs) else { return }
        list.append(startTs)
        store.set(Array(list.suffix(keep)), forKey: easedKey)
    }

    /// The day number (`StartOfferDay`) an accepted lighter week began.
    static var lighterWeekStart: Int? { store.object(forKey: weekKey) as? Int }

    static func startLighterWeek(day: Int) { store.set(day, forKey: weekKey) }

    /// What the last finished workout skipped (`SkippedExercises`), until it is offered and answered.
    static var skipped: SkippedExercises.Record? {
        get { store.data(forKey: skippedKey).flatMap { try? JSONDecoder().decode(SkippedExercises.Record.self, from: $0) } }
        set { store.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: skippedKey) }
    }
}

/// Whole local calendar days as numbers, for `StartOffer`: only differences between them count.
enum StartOfferDay {
    private static let origin = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 0))

    static func number(_ date: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: origin, to: calendar.startOfDay(for: date)).day ?? 0
    }
}
