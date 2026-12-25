import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - The jet lag plan's trip
//
// One trip at a time, kept on the phone with the usual sleep it was planned from, so travel nights never
// move the baseline. Each read builds the schedule again from the trip and the nights slept since it started
// (`JetLagCoach.schedule`): what the strap saw, whether illness or a drink explains a bad night, low recovery,
// the naps and the caffeine logged.

struct JetLagTripRecord: Codable, Equatable {
    var trip: JetLagCoach.Trip
    var baseline: JetLagCoach.Baseline
    var created: Date
    /// The two questions after the trip, once answered. Optional, so a trip stored before it existed still loads.
    var feedback: JetLagCoach.TripFeedback?
    /// The wearer skipped the two questions: they are not asked again.
    var feedbackSkipped: Bool?
}

enum JetLagTrips {
    static let storageKey = "noop.jetlag.trip.v1"
    static let changed = Notification.Name("noop.jetlag.changed")
    /// Pending reminders at most: iOS keeps 64 for the whole app, and Aura has other reminders.
    static let maxReminders = 40

    static func load(defaults: UserDefaults = .standard) -> JetLagTripRecord? {
        decode(defaults.data(forKey: storageKey))
    }

    /// A stored trip's bytes as the trip; nil for none or bytes that do not decode.
    static func decode(_ data: Data?) -> JetLagTripRecord? {
        data.flatMap { try? JSONDecoder().decode(JetLagTripRecord.self, from: $0) }
    }

    static func save(_ record: JetLagTripRecord?, defaults: UserDefaults = .standard) {
        if let record, let data = try? JSONEncoder().encode(record) { defaults.set(data, forKey: storageKey) }
        else { defaults.removeObject(forKey: storageKey) }
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// The end of the schedule's last day.
    static func end(_ schedule: JetLagCoach.Schedule) -> Date? {
        schedule.days.last.map { $0.start.addingTimeInterval(86_400) }
    }

    /// Whether the plan still has something to say: until two days after its last day.
    static func isCurrent(_ schedule: JetLagCoach.Schedule, now: Date = Date()) -> Bool {
        end(schedule).map { now < $0.addingTimeInterval(2 * 86_400) } ?? false
    }

    /// The two questions are due: the last day is over and they were neither answered nor skipped.
    static func asksFeedback(_ record: JetLagTripRecord, _ schedule: JetLagCoach.Schedule, now: Date = Date()) -> Bool {
        guard record.feedback == nil, record.feedbackSkipped != true, let end = end(schedule) else { return false }
        return now >= end
    }

    /// The reminders to keep pending: the first `maxReminders` of the whole remaining plan, by time.
    static func pending(_ schedule: JetLagCoach.Schedule, now: Date, quiet: JetLagCoach.QuietHours?) -> [JetLagCoach.Reminder] {
        Array(JetLagCoach.reminders(schedule, now: now, quiet: quiet).prefix(maxReminders))
    }

    /// What the pending reminders were worked out from: the schedule's revision (nil: no current plan) and the
    /// quiet hours.
    struct ReminderBasis: Equatable {
        var schedule: Int?
        var quiet: JetLagCoach.QuietHours?
    }

    /// Whether the pending reminders must be worked out again: the first time in a process, when the schedule or the
    /// quiet hours changed, or once the first reminder of the list fired (the next one then moves into the list).
    /// With an empty list only a change of the basis can add one.
    static func remindersDue(_ basis: ReminderBasis, last: ReminderBasis?, firstFire: Date?, now: Date) -> Bool {
        guard let last, last == basis else { return true }
        return firstFire.map { now >= $0 } ?? false
    }

    /// The quiet hours of Settings › Notifications, when they are on.
    static func quietHours(_ d: UserDefaults = .standard) -> JetLagCoach.QuietHours? {
        guard d.object(forKey: "notif.quietHoursEnabled") as? Bool ?? false else { return nil }
        return .init(startMinute: d.object(forKey: "notif.quietStartMinutes") as? Int ?? SedentaryDetector.defaultQuietStartMin,
                     endMinute: d.object(forKey: "notif.quietEndMinutes") as? Int ?? SedentaryDetector.defaultQuietEndMin)
    }
}

// MARK: - What the rest of Aura takes from the plan (step C)

/// The plan's sleeps on the ground and the span the trip upsets, for the alarm, the bedtime, caffeine and the
/// illness check. Kept in the bookkeeping store, so the alarm has it at launch before the plan is built again.
struct JetLagEffect: Codable, Equatable {
    struct Sleep: Codable, Equatable {
        var start: Date
        var end: Date
    }
    /// Oldest first: every plan day's sleep off the plane, until the plan holds local time.
    var sleeps: [Sleep]
    /// From the first plan day to two days after local time is expected (or held, or the plan's end).
    var from: Date
    var until: Date
}

extension JetLagTrips {
    /// A wake this close to the alarm's own time is that night's wake.
    static let wakeReach: TimeInterval = 12 * 3600

    /// What the rest of Aura takes from `s`; nil when the plan asks nothing of the days ahead.
    static func effect(_ s: JetLagCoach.Schedule) -> JetLagEffect? {
        let last = s.onLocalTimeDay ?? s.days.count - 1
        guard let first = s.days.first, last >= 0 else { return nil }
        let sleeps = s.days.prefix(last + 1).compactMap { day -> JetLagEffect.Sleep? in
            let ground = day.items.filter { $0.kind == .sleep && !$0.inFlight }
            guard let start = ground.map(\.start).min(), let end = ground.map(\.end).max() else { return nil }
            return .init(start: start, end: end)
        }
        let settle = s.onLocalTimeDay ?? s.expectedOnLocalDay.map { min($0 + 2, s.days.count - 1) } ?? s.days.count - 1
        let until = s.days[settle].start.addingTimeInterval(86_400)
        return sleeps.isEmpty ? nil : JetLagEffect(sleeps: sleeps, from: first.start, until: until)
    }

    /// The plan's wake for the night an alarm at `alarm` would end: the nearest planned wake within `wakeReach`.
    nonisolated static func planWake(near alarm: Date, in wakes: [Date]) -> Date? {
        wakes.filter { abs($0.timeIntervalSince(alarm)) < wakeReach }
            .min { abs($0.timeIntervalSince(alarm)) < abs($1.timeIntervalSince(alarm)) }
    }

    /// The planned sleep still to end at `t` (the one under way, or the next).
    static func night(_ e: JetLagEffect?, at t: Date) -> JetLagEffect.Sleep? {
        e?.sleeps.first { $0.end > t }
    }

    /// Bed and wake as minutes after midnight on `calendar`'s clock, from the planned night at `t`.
    static func routine(_ e: JetLagEffect?, at t: Date, calendar: Calendar = .current) -> (bedtime: Int, wake: Int)? {
        guard let n = night(e, at: t) else { return nil }
        func minute(_ d: Date) -> Int { let c = calendar.dateComponents([.hour, .minute], from: d); return (c.hour ?? 0) * 60 + (c.minute ?? 0) }
        return (minute(n.start), minute(n.end))
    }

    /// Whether `t` falls in the days the trip upsets: the illness check then takes the travel flag.
    static func travelling(_ e: JetLagEffect?, at t: Date) -> Bool {
        e.map { $0.from <= t && t < $0.until } ?? false
    }

    /// "Jet lag, day 3 of about 6": the day lived counted from the landing day (the hours after a landing before the
    /// night that started at home ends are day 1 too), and the day local time is expected, counted the same way. Nil
    /// off a shift plan, before the landing, once local time held, or past the plan.
    static func tripDay(_ s: JetLagCoach.Schedule, trip: JetLagCoach.Trip, at t: Date) -> (day: Int, about: Int)? {
        guard s.mode == .shift, s.onLocalTimeDay == nil, t >= trip.arrival, let expected = s.expectedOnLocalDay,
              let landed = s.days.lastIndex(where: { $0.start <= trip.arrival }),
              let lived = JetLagCoach.livingDay(s, at: t) else { return nil }
        let day = max(lived, landed) - landed + 1
        return (day, max(day, expected - landed + 1))
    }

    /// Hours before the take-off and after the landing that the Live Activity runs (step D: the travel day and
    /// the first days).
    static let liveBefore: TimeInterval = 6 * 3600
    static let liveAfter: TimeInterval = 72 * 3600

    /// Whether the jet lag Live Activity runs at `t`: from `liveBefore` the take-off to `liveAfter` the landing,
    /// until local time held.
    static func showsLive(_ s: JetLagCoach.Schedule, trip: JetLagCoach.Trip, at t: Date) -> Bool {
        s.onLocalTimeDay == nil && !s.days.isEmpty
            && t >= trip.departure.addingTimeInterval(-liveBefore) && t < trip.arrival.addingTimeInterval(liveAfter)
    }

    // MARK: Kept for the next launch

    static let effectKey = "noop.jetlag.effect"
    private static let effectStore = UserDefaults.bookkeeping(moving: [effectKey])
    @MainActor private static var effectRead = false
    @MainActor private static var effectHeld: JetLagEffect?

    /// The current effect: read from the store once per process, then held.
    @MainActor static var currentEffect: JetLagEffect? {
        if !effectRead {
            effectRead = true
            effectHeld = effectStore.data(forKey: effectKey).flatMap { try? JSONDecoder().decode(JetLagEffect.self, from: $0) }
        }
        return effectHeld
    }

    /// Holds and stores `e`; true when it changed.
    @MainActor @discardableResult static func setEffect(_ e: JetLagEffect?) -> Bool {
        guard e != currentEffect else { return false }
        effectHeld = e
        effectStore.setIfChanged(e.flatMap { try? JSONEncoder().encode($0) }, forKey: effectKey)
        return true
    }
}

extension Repository {
    /// The bedtime and wake tonight's timing counts from: the bedtime the coming night's alarm sets, else the plan's
    /// during a jet lag plan, else the usual ones. The one source for the last good time for caffeine, on Nutrition and
    /// on Today's card.
    func routineTonight(at now: Date = Date()) async -> (bedtime: Int, wake: Int) {
        let routine = await routineWithoutAlarm(at: now)
        return (TonightBed.alarmMinute(now: now) ?? routine.bedtime, routine.wake)
    }

    /// The plan's bedtime and wake during a jet lag plan, else the usual ones.
    func routineWithoutAlarm(at now: Date = Date()) async -> (bedtime: Int, wake: Int) {
        if let planned = JetLagTrips.routine(JetLagTrips.currentEffect, at: now) { return planned }
        return await usualRoutine()
    }

    /// Main nights of at least three hours, as the coach reads them.
    func jetLagNights() -> [JetLagCoach.Night] {
        sleeps.filter { $0.endTs - $0.effectiveStartTs >= 3 * 3600 }.map(Self.jetLagNight)
    }

    /// Sleeps under three hours: the naps the schedule reads.
    func jetLagNaps() -> [JetLagCoach.Night] {
        sleeps.filter { $0.endTs - $0.effectiveStartTs < 3 * 3600 }.map(Self.jetLagNight)
    }

    private static func jetLagNight(_ s: CachedSleepSession) -> JetLagCoach.Night {
        JetLagCoach.Night(start: Date(timeIntervalSince1970: TimeInterval(s.effectiveStartTs)),
                          end: Date(timeIntervalSince1970: TimeInterval(s.endTs)), efficiency: s.efficiency)
    }

    /// Writes the phone's zone into the time zone history when it changed, and returns the history (oldest
    /// first). Nil when the store is not open.
    func recordTimeZone(_ zone: TimeZone, at: Date = Date()) async -> [TimeZoneRow]? {
        guard let store = await storeHandle() else { return nil }
        return try? await store.recordTimeZone(identifier: zone.identifier, offsetSeconds: zone.secondsFromGMT(for: at), at: at).history
    }

    /// The usual sleep from the nights before `before`.
    func jetLagBaseline(before: Date, home: TimeZone = .current) -> JetLagCoach.Baseline? {
        JetLagCoach.baseline(nights: jetLagNights().filter { $0.end < before }, home: home)
    }

    /// The schedule as it stands now: each night read against the day the schedule asked it for, then the whole
    /// schedule with the naps and the caffeine logged. A drink or sick log on the evening, or the illness signal on
    /// the latest night, explains a night; recovery under 34 the next morning slows the next step.
    func jetLagSchedule(_ record: JetLagTripRecord, caffeine: [Date] = [], now: Date = Date(),
                        illnessNow: Bool = false) async -> JetLagCoach.Schedule {
        let firstKey = Repository.localDayKey(min(record.trip.departure, record.created).addingTimeInterval(-4 * 86_400))
        let logs = await logEntries(from: firstKey, to: Repository.localDayKey(now))
        // Value inputs read here; the build (one schedule per plan day in `readNights`) runs off the main actor.
        let trip = record.trip, baseline = record.baseline, nights = jetLagNights(), naps = jetLagNaps()
        let recoveries = Dictionary(days.map { ($0.day, $0.recovery) }, uniquingKeysWith: { first, _ in first })
        return await Task.detached(priority: .userInitiated) {
            let reports = JetLagCoach.readNights(trip: trip, baseline: baseline, nights: nights, now: now) { planned, night in
                let evening = Repository.localDayKey(planned.start.addingTimeInterval(-3 * 3600))
                let drankOrSick = logs.contains { ($0.item == "alcohol" || $0.item == "sick") && $0.day == evening && $0.answer != false }
                let wakeKey = Repository.localDayKey(night?.end ?? planned.end)
                let recovery = recoveries[wakeKey] ?? nil
                let latest = planned.end.addingTimeInterval(36 * 3600) > now
                return (drankOrSick || (latest && illnessNow), (recovery ?? 100) < 34)
            }
            return JetLagCoach.schedule(trip: trip, baseline: baseline, reports: reports, naps: naps, caffeine: caffeine)
        }.value
    }
}
