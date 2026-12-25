import Foundation
import WhoopStore

/// One extra repeating alarm beside the main one (the main alarm keeps its own `BehaviorStore` keys).
struct WakeSchedule: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    /// Minute of the day, 0..<1440.
    var minutes: Int
    /// Calendar weekdays 1 (Sunday)...7. Empty = every day.
    var weekdays: Set<Int>
    var enabled = true
}

/// The alarm's plan beyond the main time: extra schedules, a one-off "tomorrow only" alarm, a skipped
/// next alarm and the snooze length. The strap holds one time at a time, so all of it resolves to a
/// single next wake.
enum WakeSchedules {
    fileprivate static let extrasKey = "alarm.extraSchedules"
    fileprivate static let oneOffKey = "alarm.oneOff"
    private static let skippedKey = "alarm.skippedWake"
    private static let snoozedKey = "alarm.snoozedUntil"
    static let snoozeMinutesKey = "alarm.snoozeMinutes"
    static let snoozeChoices = [5, 9, 10, 15]

    static var extras: [WakeSchedule] {
        get {
            guard let data = UserDefaults.standard.data(forKey: extrasKey),
                  let list = try? JSONDecoder().decode([WakeSchedule].self, from: data) else { return [] }
            return list.filter { (0..<1440).contains($0.minutes) }
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: extrasKey) }
    }

    /// A single alarm that rings once and then clears itself.
    static var oneOff: Date? {
        get { date(oneOffKey) }
        set { set(newValue, oneOffKey) }
    }

    /// The one repeating wake that will not ring (Skip next).
    static var skipped: Date? {
        get { date(skippedKey) }
        set { set(newValue, skippedKey) }
    }

    /// When a snoozed wake rings again. Kept until it rings, is stopped or is snoozed again, so a relaunch in
    /// between still rings it.
    static var snoozedUntil: Date? {
        get { date(snoozedKey) }
        set { set(newValue, snoozedKey) }
    }

    /// Skip next for the wake at `next`: a one-off then is removed, and a schedule that still rings then
    /// (`nextWake`, read once the one-off is gone) is skipped, so a main alarm and a one-off on one minute both
    /// stay quiet.
    static func skip(_ next: Date, nextWake: () -> Date?) {
        if let oneOff, abs(oneOff.timeIntervalSince(next)) < 30 { self.oneOff = nil }
        if let still = nextWake(), abs(still.timeIntervalSince(next)) < 30 { skipped = next }
    }

    static var snoozeMinutes: Int {
        get {
            let raw = UserDefaults.standard.object(forKey: snoozeMinutesKey) as? Int ?? 10
            return snoozeChoices.contains(raw) ? raw : 10
        }
        set { UserDefaults.standard.set(newValue, forKey: snoozeMinutesKey) }
    }

    /// This morning's wake: when it went off, snoozes, and when and where it was stopped.
    struct WakeRecord: Codable, Equatable, Sendable {
        var firedAt: Date
        var snoozes = 0
        var stoppedAt: Date?
        var stoppedOn: String?
    }

    private static let lastWakeKey = "alarm.lastWake"

    static var lastWake: WakeRecord? {
        get {
            guard let data = UserDefaults.standard.data(forKey: lastWakeKey) else { return nil }
            return try? JSONDecoder().decode(WakeRecord.self, from: data)
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: lastWakeKey) }
    }

    /// The open wake (fired, not yet stopped, within two hours), or a new one.
    private static func openWake(at now: Date) -> WakeRecord {
        if let last = lastWake, last.stoppedAt == nil, now.timeIntervalSince(last.firedAt) < 7200 { return last }
        return WakeRecord(firedAt: now)
    }

    static func recordFired(at now: Date = Date()) { lastWake = openWake(at: now) }

    static func recordSnooze(at now: Date = Date()) {
        var wake = openWake(at: now)
        wake.snoozes += 1
        lastWake = wake
    }

    static func recordStop(source: String, at now: Date = Date()) {
        var wake = openWake(at: now)
        wake.stoppedAt = now
        wake.stoppedOn = source
        lastWake = wake
        logStop(at: now)
    }

    /// One planned wake and when it was stopped, so a night can later find the first ring the wearer
    /// heard (the sleep stager's wake anchor): a signal rang if it came at or before the stop.
    struct WakeLogEntry: Codable, Equatable, Sendable {
        var alarm: Date
        var buzz: Date?
        var phone: Date?
        var stoppedAt: Date?
    }

    private static let wakeLogKey = "alarm.wakeLog"
    private static let wakeLogLimit = 60

    static var wakeLog: [WakeLogEntry] {
        get {
            guard let data = UserDefaults.standard.data(forKey: wakeLogKey) else { return [] }
            return (try? JSONDecoder().decode([WakeLogEntry].self, from: data)) ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(Array(newValue.suffix(wakeLogLimit))), forKey: wakeLogKey) }
    }

    /// The wake as armed now. The same alarm re-armed replaces its entry until it has started. Another wake
    /// that has not started is no longer armed (skipped, moved or replaced), so it leaves the log: a ring
    /// that was never armed must not count as heard.
    static func logPlanned(_ wake: WakeTiming.Targets, at now: Date = Date()) {
        var log = wakeLog.filter { $0.alarm == wake.alarm || hasStarted($0, at: now) }
        if let i = log.lastIndex(where: { $0.alarm == wake.alarm }) {
            guard [log[i].buzz, log[i].phone].compactMap({ $0 }).min().map({ $0 > now }) ?? true else { return }
            log[i].buzz = wake.buzz
            log[i].phone = wake.phone
        } else {
            log.append(WakeLogEntry(alarm: wake.alarm, buzz: wake.buzz, phone: wake.phone))
        }
        wakeLog = log
    }

    /// Nothing is armed any more: the wakes still ahead leave the log.
    static func dropUnstarted(at now: Date = Date()) {
        let log = wakeLog
        let kept = log.filter { hasStarted($0, at: now) }
        if kept != log { wakeLog = kept }
    }

    private static func hasStarted(_ entry: WakeLogEntry, at now: Date) -> Bool {
        ([entry.buzz, entry.phone].compactMap { $0 }.min() ?? entry.alarm) <= now
    }

    private static func logStop(at now: Date) {
        var log = wakeLog
        guard let i = log.lastIndex(where: { entry in
            entry.stoppedAt == nil && ([entry.buzz, entry.phone].compactMap { $0 }.min() ?? entry.alarm) <= now.addingTimeInterval(60)
        }) else { return }
        log[i].stoppedAt = now
        wakeLog = log
    }

    /// Clears a one-off or skip once its time is past, so neither lingers into the next week.
    static func tidy(now: Date = Date()) {
        if let oneOff, oneOff <= now { self.oneOff = nil }
        if let skipped, skipped <= now { self.skipped = nil }
    }

    /// The next wake across the main alarm (nil = main alarm has no valid day), the enabled extras and
    /// the one-off, leaving out the skipped wake. The earliest wins. During a jet lag plan the main alarm rings
    /// at the plan's wake of the same night (`planWakes`, `JetLagTrips.planWake`); extras and the one-off stay.
    nonisolated static func next(main: (minutes: Int, weekdays: Set<Int>, overrides: [Int: Int])?,
                                 extras: [WakeSchedule],
                                 oneOff: Date?,
                                 skipped: Date?,
                                 planWakes: [Date] = [],
                                 from now: Date = Date(),
                                 calendar: Calendar = .current) -> Date? {
        var repeating: [(minutes: Int, weekdays: Set<Int>, overrides: [Int: Int])] = []
        if let main, planWakes.isEmpty { repeating.append(main) }
        repeating += extras.filter(\.enabled).map { ($0.minutes, $0.weekdays, [:]) }

        var candidates: [Date] = []
        if let main, !planWakes.isEmpty,
           let wake = planned(main, planWakes: planWakes, skipped: skipped, from: now, calendar: calendar) {
            candidates.append(wake)
        }
        candidates += repeating.compactMap { rule in
            guard var wake = AppModel.nextSmartAlarmDate(minutes: rule.minutes, weekdays: rule.weekdays,
                                                         overrides: rule.overrides, from: now, calendar: calendar)
            else { return nil }
            if let skipped, abs(wake.timeIntervalSince(skipped)) < 30,
               let after = AppModel.nextSmartAlarmDate(minutes: rule.minutes, weekdays: rule.weekdays,
                                                       overrides: rule.overrides, from: wake, calendar: calendar) {
                wake = after
            }
            return wake
        }
        if let oneOff, oneOff > now { candidates.append(oneOff) }
        // Two rules that land on the same minute are one wake.
        return candidates.min()
    }

    /// The main alarm's next wake with a jet lag plan: each of its nights rings at the plan's wake for that night
    /// instead; a night the plan does not reach keeps the alarm's own time. Nights are read from 12 h back, so a
    /// later plan wake of a night whose own time has passed still rings, and one already past does not ring twice.
    nonisolated static func planned(_ main: (minutes: Int, weekdays: Set<Int>, overrides: [Int: Int]), planWakes: [Date],
                                    skipped: Date?, from now: Date, calendar: Calendar) -> Date? {
        var after = now.addingTimeInterval(-JetLagTrips.wakeReach)
        for _ in 0..<16 {
            guard let own = AppModel.nextSmartAlarmDate(minutes: main.minutes, weekdays: main.weekdays,
                                                        overrides: main.overrides, from: after, calendar: calendar)
            else { return nil }
            after = own
            let wake = JetLagTrips.planWake(near: own, in: planWakes) ?? own
            if wake <= now { continue }
            if let skipped, abs(wake.timeIntervalSince(skipped)) < 30 { continue }
            return wake
        }
        return nil
    }

    private static func date(_ key: String) -> Date? {
        guard let t = UserDefaults.standard.object(forKey: key) as? Double else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    private static func set(_ value: Date?, _ key: String) {
        if let value { UserDefaults.standard.set(value.timeIntervalSince1970, forKey: key) }
        else { UserDefaults.standard.removeObject(forKey: key) }
    }
}

/// How one wake reaches the wearer: the alarm time is when the phone rings, and the strap (or Fitbit)
/// buzzes `strapOffset` minutes before (negative) or after (positive) it. With the phone off the buzz
/// holds the alarm time itself; with nothing to buzz the phone rings at the alarm time.
enum WakeTiming {
    static let phoneRingsKey = "alarm.phoneRings"
    static let strapOffsetKey = "alarm.strapOffsetMinutes"
    static let strapOffsets = [-30, -15, -5, 0, 5, 15, 30]
    private static let legacyPhoneDelayKey = "alarm.phoneDelayMinutes"
    private static let migratedKey = "alarm.timingMigrated"

    static var phoneRings: Bool { UserDefaults.standard.object(forKey: phoneRingsKey) as? Bool ?? true }

    /// Minutes from the alarm time to the buzz. Migrated alarms may hold -5...-1, so any value within an hour counts.
    static var strapOffset: Int {
        let raw = UserDefaults.standard.object(forKey: strapOffsetKey) as? Int ?? 0
        return (-60...60).contains(raw) ? raw : 0
    }

    struct Targets: Equatable {
        let alarm: Date
        /// The buzz (strap or Fitbit); nil when nothing buzzes.
        let buzz: Date?
        /// The phone ring; nil when the phone stays silent.
        let phone: Date?
        /// What reaches the wearer first: the wake starts here.
        var first: Date { [buzz, phone].compactMap { $0 }.min() ?? alarm }
        /// What reaches the wearer last: until here the wake is still in progress.
        var last: Date { [buzz, phone].compactMap { $0 }.max() ?? alarm }
    }

    static func targets(alarm: Date, buzzes: Bool, phoneRings: Bool, offset: Int) -> Targets {
        guard buzzes else { return Targets(alarm: alarm, buzz: nil, phone: alarm) }
        guard phoneRings else { return Targets(alarm: alarm, buzz: alarm, phone: nil) }
        return Targets(alarm: alarm, buzz: alarm.addingTimeInterval(TimeInterval(offset * 60)), phone: alarm)
    }

    /// The wake in progress (it has started, its last signal is still to come, it was not stopped) or the
    /// next one. `tail` is how long after its alarm time a wake can still be in progress; `next(from)` is
    /// the first alarm time after `from`.
    static func current(now: Date, tail: TimeInterval, stoppedAt: Date?,
                        next: (Date) -> Date?, targets: (Date) -> Targets) -> Date? {
        guard var wake = next(now.addingTimeInterval(-tail)) else { return nil }
        for _ in 0..<3 {
            let t = targets(wake)
            let stopped = stoppedAt.map { $0 >= t.first.addingTimeInterval(-60) } ?? false
            if t.last > now && !stopped { return wake }
            guard let after = next(wake) else { return nil }
            wake = after
        }
        return wake
    }

    /// Older builds stored the BUZZ time as the alarm and rang the phone `delay` minutes after it (-1 = phone
    /// off). The alarm time now means the phone ring, so a wearer whose strap buzzed moves every alarm `delay`
    /// minutes later and the buzz `delay` minutes earlier: nothing rings at a different time. Returns nil when
    /// nothing has to move.
    static func legacyShift(delay: Int?, buzzed: Bool) -> Int? {
        let d = delay ?? 2   // the old default
        return buzzed && d > 0 ? d : nil
    }

    /// One repeating alarm `delta` minutes later; past midnight it moves to the next weekday.
    static func shift(minutes: Int, weekdays: Set<Int>, by delta: Int) -> (minutes: Int, weekdays: Set<Int>) {
        let total = minutes + delta
        guard total >= 24 * 60 else { return (total, weekdays) }
        return (total - 24 * 60, Set(weekdays.map { $0 % 7 + 1 }))
    }

    /// Per-weekday overrides `delta` minutes later; past midnight an override moves to the next weekday.
    static func shift(overrides: [Int: Int], by delta: Int) -> [Int: Int] {
        var out: [Int: Int] = [:]
        for (day, minutes) in overrides {
            let moved = shift(minutes: minutes, weekdays: [day], by: delta)
            out[moved.weekdays.first ?? day] = moved.minutes
        }
        return out
    }

    /// Once: turn the old phone delay into the new settings. `buzzed` = a strap or Fitbit held the alarm, so
    /// only call this once the paired devices are known. Returns the minutes every stored alarm moves (nil = none).
    static func migrateOnce(buzzed: Bool, defaults d: UserDefaults = .standard) -> Int? {
        guard !d.bool(forKey: migratedKey) else { return nil }
        d.set(true, forKey: migratedKey)
        let delay = d.object(forKey: legacyPhoneDelayKey) as? Int
        d.removeObject(forKey: legacyPhoneDelayKey)
        d.set(delay.map { $0 >= 0 } ?? true, forKey: phoneRingsKey)
        guard let shift = legacyShift(delay: delay, buzzed: buzzed) else { return nil }
        d.set(-shift, forKey: strapOffsetKey)
        return shift
    }

    /// An alarm stored before this launch (the main time, an extra or a one-off). Read once when the app
    /// starts, before the wearer can save one: an alarm saved in this build is already a phone time.
    static func alarmStored(defaults d: UserDefaults = .standard) -> Bool {
        let extras = d.data(forKey: WakeSchedules.extrasKey)
            .flatMap { try? JSONDecoder().decode([WakeSchedule].self, from: $0) } ?? []
        return d.object(forKey: "behavior.smartAlarmMinutes") != nil || !extras.isEmpty
            || d.object(forKey: WakeSchedules.oneOffKey) != nil
    }

    /// When the one-time move runs. With no alarm stored at launch nothing can need moving, so it settles at
    /// once. Otherwise it waits for the paired devices (`buzzed` nil = not known yet).
    static func moveOnce(alarmAtLaunch: Bool, buzzed: Bool?, defaults d: UserDefaults = .standard) -> Int? {
        guard alarmAtLaunch else { return migrateOnce(buzzed: false, defaults: d) }
        guard let buzzed else { return nil }
        return migrateOnce(buzzed: buzzed, defaults: d)
    }
}

/// The alarm rings the wearer heard, for the sleep stager's wake anchor (`AlarmWake`): the strap's own
/// alarm firings, plus phone rings that came before the wake was stopped.
enum AlarmRings {
    static let strapFiredKind = "STRAP_DRIVEN_ALARM_EXECUTED"

    static func heard(strapFired: [Int], log: [WakeSchedules.WakeLogEntry], from: Int, to: Int,
                      now: Date = Date()) -> [Int] {
        let phone = log.compactMap { entry -> Int? in
            guard let ring = entry.phone, ring <= now else { return nil }
            if let stopped = entry.stoppedAt, stopped < ring { return nil }
            return Int(ring.timeIntervalSince1970)
        }
        return Array(Set((strapFired + phone).filter { $0 >= from && $0 < to })).sorted()
    }

    /// The rings in `[from, to)` for the strap `deviceId`.
    static func heard(store: WhoopStore, deviceId: String, from: Int, to: Int) async -> [Int] {
        let events = (try? await store.events(deviceId: deviceId, from: from, to: to,
                                              kindPrefix: strapFiredKind, limit: 500)) ?? []
        let fired = events.map(\.ts)
        return heard(strapFired: fired, log: WakeSchedules.wakeLog, from: from, to: to)
    }
}
