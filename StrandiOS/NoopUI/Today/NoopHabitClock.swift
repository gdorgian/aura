#if os(iOS)
import Foundation
import Observation
import StrandAnalytics

/// What Today's time-of-day cards remember (Today cards step 4): whose day it is, what was put away or done, and the
/// evenings with an alarm set. When a card shows is worked out in `DayCardTiming` and `HabitClock`; this only reads the
/// store for them and keeps small state no view reads, so a write redraws nothing.
enum NoopHabitClock {
    static let lookbackDays = HabitClock.lookbackDays
    private static var store: UserDefaults { .bookkeeping(moving: []) }

    // MARK: The wearer's day

    private static let dayAnchorKey = "noop.habit.day"
    /// The minute the wearer's day starts and the last wake, kept so a tap can file itself without reading the nights.
    private static var anchor: (dayStart: Int, woke: Date?) = {
        let parts = (store.string(forKey: dayAnchorKey) ?? "").split(separator: "|").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1] > 0 ? Date(timeIntervalSince1970: TimeInterval(parts[1])) : nil) : (4 * 60, nil)
    }()

    /// The wearer's nights and usual sleep, and tonight's bedtime when an alarm sets it. On a running jet lag plan the
    /// bedtime and wake are the plan's.
    @MainActor static func person(repo: Repository, now: Date = Date()) async -> DayCardTiming.Person {
        let routine = await repo.routineWithoutAlarm(at: now)
        // Main sleeps only: a nap's start is not a bedtime, and its end no morning.
        let nights = repo.sleeps.filter { $0.endTs - $0.effectiveStartTs >= 3 * 3600 }.map {
            (start: Date(timeIntervalSince1970: TimeInterval($0.effectiveStartTs)), wake: Date(timeIntervalSince1970: TimeInterval($0.endTs)))
        }
        let person = DayCardTiming.Person(now: now, nights: nights, bedtime: routine.bedtime, wake: routine.wake,
                                          tonight: TonightBed.byAlarm(now: now)?.at)
        if anchor.dayStart != person.dayStart || anchor.woke != person.woke {
            anchor = (person.dayStart, person.woke)
            store.set("\(person.dayStart)|\(Int(person.woke?.timeIntervalSince1970 ?? 0))", forKey: dayAnchorKey)
        }
        return person
    }

    /// The day `now` is in for this wearer: past midnight it is still the evening's until they sleep.
    static func day(_ now: Date = Date()) -> Date {
        DayCardTiming.Person.day(now, woke: anchor.woke, dayStart: anchor.dayStart)
    }
    static func dayKey(_ now: Date = Date()) -> String { Repository.localDayKey(day(now)) }

    /// Start of each day of the last two weeks with a workout, for the workout/rest split. Read once a day.
    @MainActor static func workoutDays(repo: Repository, now: Date = Date()) async -> Set<Date> {
        let today = Repository.localDayKey(now)
        if let cached = workoutCache, cached.day == today { return cached.days }
        let cal = Calendar.current
        // Start days only: no HR reconcile (`reconcileHrCap: 0` reads no samples).
        let days = Set(await repo.workoutRows(days: lookbackDays + 1, reconcileHrCap: 0)
            .map { cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.startTs))) })
        workoutCache = (today, days)
        return days
    }
    @MainActor private static var workoutCache: (day: String, days: Set<Date>)?

    // MARK: Outcomes

    private static func key(_ card: String) -> String { "noop.habit.putAway.\(card)" }
    private static func outcomesKey(_ card: String) -> String { "noop.habit.outcomes.\(card)" }

    /// What happened to the card on each recent day: "a" acted on it, "p" put it away.
    static func outcomes(_ card: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in (store.string(forKey: outcomesKey(card)) ?? "").split(separator: ";") {
            let kv = pair.split(separator: "=")
            if kv.count == 2 { out[String(kv[0])] = String(kv[1]) }
        }
        return out
    }

    private static func note(_ card: String, _ outcome: String, now: Date) {
        let today = dayKey(now)
        let oldest = Repository.localDayKey(now.addingTimeInterval(-TimeInterval((lookbackDays + 1) * 86_400)))
        var all = outcomes(card).filter { $0.key >= oldest }
        // Put away, then done later (from anywhere): that day keeps "p", the strongest pull toward when it was done.
        if outcome == "a", all[today] == "p" { return }
        all[today] = outcome
        store.set(all.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ";"), forKey: outcomesKey(card))
    }

    /// A day's sample weighs more when the card led to it: acted on, 1.5; put away and done later anyway, 2.
    static func boost(_ card: String) -> ([HabitClock.Sample]) -> [HabitClock.Sample] {
        let outcomes = outcomes(card)
        return { samples in
            samples.map { s in
                var s = s
                switch outcomes[Repository.localDayKey(s.day)] {
                case "a": s.boost = 1.5
                case "p": s.boost = 2
                default: break
                }
                return s
            }
        }
    }

    /// Past midnight the stack forgets what was put away or opened the evening before; the card remembers.
    static func handledBeforeMidnight(_ card: String, now: Date = Date()) -> Bool {
        let today = dayKey(now)
        return today < Repository.localDayKey(now) && outcomes(card)[today] != nil
    }

    // MARK: Put away

    /// How often the card was put away in a row, and the last day it was.
    static func putAways(_ card: String) -> (count: Int, last: Date?) {
        let parts = (store.string(forKey: key(card)) ?? "").split(separator: "|").compactMap { Double($0) }
        guard parts.count == 2 else { return (0, nil) }
        return (Int(parts[0]), Calendar.current.startOfDay(for: Date(timeIntervalSince1970: parts[1])))
    }

    /// The minutes the card comes later today; nil on a day it skips (`HabitClock.rhythm`).
    static func shift(_ card: String, now: Date = Date()) -> Int? {
        let s = putAways(card)
        return HabitClock.shift(putAway: s.count, last: s.last, today: day(now))
    }

    /// What the last put-away changed, for the stack's Undo.
    private static var beforePutAway: (card: String, count: String?, outcomes: String?)?

    static func putAway(_ card: String, now: Date = Date()) {
        beforePutAway = (card, store.string(forKey: key(card)), store.string(forKey: outcomesKey(card)))
        let s = putAways(card), today = day(now)
        // Once a day, however often it is put away.
        if s.last != today { store.set("\(s.count + 1)|\(Int(today.timeIntervalSince1970))", forKey: key(card)) }
        note(card, "p", now: now)
    }

    static func undoPutAway(_ card: String) {
        guard let before = beforePutAway, before.card == card else { return }
        store.setIfChanged(before.count, forKey: key(card))
        store.setIfChanged(before.outcomes, forKey: outcomesKey(card))
        beforePutAway = nil
    }

    /// The card comes as it did before it was put away.
    static func bringBack(_ card: String) { store.removeIfPresent(forKey: key(card)) }

    /// The thing was done today without the card: one put away before comes as usual again.
    static func done(_ card: String, now: Date = Date()) {
        if putAways(card).count > 0 { acted(card, now: now) }
    }

    /// Done, from the card or from anywhere else (the stacks sheet, the tile, a widget, a weigh-in from any
    /// screen, an alarm set in the alarm page): all of it teaches the habit.
    static func acted(_ card: String, now: Date = Date()) {
        bringBack(card)
        note(card, "a", now: now)
    }

    // MARK: Offers

    /// A card for something not set up yet comes on one day only, the first it is seen.
    private static func offerKey(_ card: String) -> String { "noop.habit.offered.\(card)" }
    static func offerIsDue(_ card: String, now: Date = Date()) -> Bool {
        store.string(forKey: offerKey(card)).map { $0 == dayKey(now) } ?? true
    }
    static func offerSeen(_ card: String, now: Date = Date()) {
        if store.string(forKey: offerKey(card)) == nil { store.set(dayKey(now), forKey: offerKey(card)) }
    }

    // MARK: Alarm nights

    private static let alarmNightsKey = "noop.habit.alarmNights"

    /// The evenings (day keys) before a morning with an alarm set, kept for the look-back.
    static var alarmNights: Set<String> {
        Set((store.string(forKey: alarmNightsKey) ?? "").split(separator: ";").map(String.init))
    }

    /// An alarm is set for `wake`: the evening before it is an alarm night. When that evening is today's, the
    /// alarm card's habit was acted on.
    static func noteAlarm(wake: Date, now: Date = Date(), calendar: Calendar = .current) {
        guard wake > now, wake.timeIntervalSince(now) < 24 * 3600,
              let evening = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: wake)) else { return }
        let key = Repository.localDayKey(evening)
        let oldest = Repository.localDayKey(now.addingTimeInterval(-TimeInterval((lookbackDays + 1) * 86_400)))
        var nights = alarmNights.filter { $0 >= oldest }
        if !nights.contains(key) {
            nights.insert(key)
            store.set(nights.sorted().joined(separator: ";"), forKey: alarmNightsKey)
        }
        if day(now) == evening { acted(NoopAlarmReminder.card, now: now) }
    }

    /// Bedtimes from the nights an alarm was set, when there are enough of them; otherwise every night.
    static func onAlarmNights(_ samples: [HabitClock.Sample], nights: Set<String>) -> [HabitClock.Sample] {
        let kept = samples.filter { nights.contains(Repository.localDayKey($0.day)) }
        return Set(kept.map(\.day)).count >= HabitClock.daysNeeded ? kept : samples
    }
}
#endif
