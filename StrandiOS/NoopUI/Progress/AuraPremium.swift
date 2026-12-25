#if os(iOS)
import Foundation
import Observation
import StrandFitness
import WhoopStore

/// The premium looks and how far each one is. A look is won by healthy days (`LookChallenge`): active days in any
/// sport, good nights or recovered days. Its win then waits as a chest like every other. The picks and wins are saved
/// in `AuraRoomStore`; everything shown here is read again from the wearer's days.
@MainActor @Observable final class AuraPremium {
    static let shared = AuraPremium(room: .shared)

    /// The looks, lightest ask first. Add one here with its pictures or its colours; an id never changes.
    nonisolated static let catalog = [
        PremiumLook(id: "straight", kind: .landscape, rarity: .common),
        PremiumLook(id: "terraces", kind: .landscape, rarity: .common),
        PremiumLook(id: "strap-tide", kind: .strap, rarity: .common),
        PremiumLook(id: "lanes", kind: .landscape, rarity: .rare),
        PremiumLook(id: "dunes", kind: .landscape, rarity: .rare),
        PremiumLook(id: "strap-ember", kind: .strap, rarity: .rare),
        PremiumLook(id: "towers", kind: .landscape, rarity: .epic),
        PremiumLook(id: "lake", kind: .landscape, rarity: .epic),
        PremiumLook(id: "strap-aurora", kind: .strap, rarity: .epic),
        PremiumLook(id: "clouds", kind: .landscape, rarity: .legendary),
        PremiumLook(id: "moongate", kind: .landscape, rarity: .legendary)
    ]
    nonisolated static let scenes = catalog.filter { $0.kind == .landscape }.map(\.id)
    nonisolated static func named(_ id: String) -> PremiumLook? { catalog.first { $0.id == id } }

    /// The path a look's own subject suggests; the wearer may take any of the three.
    nonisolated static func suggested(_ id: String) -> LookChallenge.Path {
        switch id {
        case "dunes", "lake", "strap-tide": .sleep
        case "terraces", "moongate", "strap-aurora": .recovery
        default: .active
        }
    }

    private let room: AuraRoomStore
    /// Looks begun and not won, the active one first.
    private(set) var progress: [LookChallenge.Progress] = []
    /// Days counted this week for any look.
    private(set) var week = 0
    /// The wearer's own days, once read. Nil until then: a plan made without them would be a newcomer's.
    private(set) var evidence: LookChallenge.Evidence?
    @ObservationIgnored private var read: String?

    init(room: AuraRoomStore) { self.room = room }

    /// The one being worked on.
    var active: LookChallenge.Progress? { progress.first(where: \.isActive) }

    /// What a look asks on a path: the plan it already has, or a new one from the wearer's last eight weeks.
    func plan(_ look: PremiumLook, path: LookChallenge.Path, now: Date = Date()) -> LookChallenge.Plan? {
        guard let evidence else { return nil }
        let picked = LookChallenge.pick(look, path: path, in: room.premium, evidence: evidence, now: now, calendar: NoopGoalsStore.cal)
        return picked.picks.last { $0.look == look.id && $0.path == path }?.plan
    }

    func pick(_ look: PremiumLook, path: LookChallenge.Path, now: Date = Date()) {
        guard let evidence else { return }
        room.savePremium(LookChallenge.pick(look, path: path, in: room.premium, evidence: evidence, now: now, calendar: NoopGoalsStore.cal))
        settle(evidence, now: now)
    }

    /// Reads the days again when they have changed. With no look begun there is nothing to count, so only the Looks
    /// page (`asked`) reads them.
    func refresh(repo: Repository, asked: Bool = false, now: Date = Date()) async {
        guard asked || room.premium.evidenceFrom != nil else { return }
        let from = Self.start(room.premium, now: now)
        // `from` moves with the clock; the day and the oldest open pick say when it matters.
        let key = "\(NoopWorkoutList.seq(repo))|\(Repository.localDayKey(now))|\(room.premium.evidenceFrom?.timeIntervalSince1970 ?? 0)"
        guard key != read, let store = await repo.storeHandle(), let zones = try? await store.timeZoneHistory() else { return }
        let rows = await NoopWorkoutList.rows(repo)
        let sleeps = await repo.allSleepSessions(days: Int(now.timeIntervalSince(from) / 86_400) + 1)
        let found = Self.evidence(workouts: rows, sleeps: sleeps, days: repo.days, zones: zones, from: from, now: now)
        read = key
        settle(found, now: now)
    }

    /// Eight full weeks for a new plan, or back to the first pick still open when that is longer ago.
    nonisolated static func start(_ state: LookChallenge.State, now: Date) -> Date {
        let weeks = now.addingTimeInterval(-9 * 7 * 86_400)
        return min(weeks, state.evidenceFrom ?? weeks)
    }

    private func settle(_ found: LookChallenge.Evidence, now: Date) {
        let reading = LookChallenge.reading(room.premium, evidence: found, now: now)
        room.savePremium(reading.state)
        evidence = found
        if progress != reading.looks { progress = reading.looks }
        if week != reading.countedThisWeek { week = reading.countedThisWeek }
    }

    // MARK: Evidence

    /// Easy on the body: an active day that is still rest on a low morning.
    private nonisolated static let gentle: Set = ["walking", "treadmill-walk", "wheelchair-walk", "yoga", "pilates", "stretching"]
    /// Kept as sessions, but nobody moves for them.
    private nonisolated static let still: Set = ["meditation", "gaming"]

    /// A detected workout counts once its owner confirmed it, and a private one never does.
    static func evidence(workouts: [WorkoutRow], sleeps: [CachedSleepSession], days: [DailyMetric], zones: [TimeZoneRow],
                         from: Date, now: Date) -> LookChallenge.Evidence {
        let known = zones.reversed().compactMap { row -> (Int64, TimeZone)? in
            (TimeZone(identifier: row.identifier) ?? TimeZone(secondsFromGMT: row.offsetSeconds)).map { (row.since, $0) }
        }
        func zone(_ ts: Int) -> TimeZone? { known.first { $0.0 <= ts }?.1 }
        let since = Int(from.timeIntervalSince1970), until = Int(now.timeIntervalSince1970)
        let sessions = workouts.compactMap { row -> LookChallenge.Session? in
            guard row.startTs >= since, row.endTs > row.startTs, row.endTs <= until else { return nil }
            let sport = AuraSportMedals.lookup(row.sport, source: row.source)
            guard !sport.isPrivate, !still.contains(sport.slug) else { return nil }
            let session = PeriodGoal.Session(start: Date(timeIntervalSince1970: TimeInterval(row.startTs)),
                                             durationS: row.durationS ?? Double(row.endTs - row.startTs), distanceM: 0, climbM: 0, sport: sport.slug)
            return LookChallenge.Session(session, confirmed: WorkoutSource.classify(row.source) != .detected,
                                         gentle: gentle.contains(sport.slug), zone: zone(row.startTs))
        }
        let blocks = sleeps.filter { $0.effectiveStartTs >= since && $0.endTs > $0.effectiveStartTs }
        let nights = NoopGoalsStore.nights(blocks, days: days).map { LookChallenge.Night($0, zone: zone(Int($0.onset.timeIntervalSince1970))) }
        // The wake time of each day's main sleep.
        var woke: [String: Int] = [:]
        for block in blocks where block.endTs - block.effectiveStartTs >= 3 * 3_600 {
            let day = NoopMetricSheet.dayFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(block.endTs)))
            woke[day] = max(woke[day] ?? 0, block.endTs)
        }
        let low = NoopGoalsStore.lowRecoveryDays(days)
        let mornings = days.compactMap { day -> LookChallenge.Morning? in
            guard let recovery = day.recovery, let date = NoopMetricSheet.dayDate(day.day), date >= from, date <= now else { return nil }
            let start = NoopGoalsStore.cal.startOfDay(for: date)
            let at = woke[day.day].map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? start.addingTimeInterval(9 * 3_600)
            return LookChallenge.Morning(at: at, recovery: recovery, isLow: low.contains(start), zone: zone(Int(at.timeIntervalSince1970)))
        }
        return LookChallenge.Evidence(sessions: sessions, nights: nights, mornings: mornings)
    }
}
#endif
