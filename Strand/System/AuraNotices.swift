#if os(iOS)
import Foundation
import UIKit
import UserNotifications
import StrandAnalytics
import WhoopStore
import StrandFitness
import StrandTraining

/// Noop Aura's own notifications, scheduled from what the data says (`NoticeRules`):
///
///  • Your night is in: once the night is scored, its sleep and recovery, if Noop is not already open.
///  • Bedtime: a quiet nudge before the bedtime that gets the wearer the coming night's need before their usual wake,
///    planned a week ahead, per weekday. Off until Noop has learned the nights it needs; Today then offers it.
///  • A new best: a vital that beat every night of the last three months. Off by default.
///  • Session offer: three quarters of an hour after waking, today's workout idea (`SessionIdea`). Off by default.
///  • Your week: Sunday at seven, the week against the one before. Off by default.
///  • Backup: the record lives only on this phone; a reminder thirty days after the last backup.
///  • Year in Sport: on 20 December at ten, the year's story is ready on Fitness (until the 31st).
///  • Streak: at half past eight in the evening when the band is still off and the wear streak would end.
///  • Goals: Monday at nine, last week's goals and days kept, and the new week to set up.
///  • Body age: Sunday at six, the week's change and the factor that moved it most.
///  • Water: when the wearer falls a glass behind pace, at most three a day (`WaterReminders`).
///  • The heart-rate banner: iOS stopped it after its eight hours; a tap starts it again. Once a day at most.
///  • Medicines: at the times the wearer set (`NoopMedicineNotices`).
///  • Sober: the hard hours, a chip, the day after a slip and the wearer's own questions (`SoberReminders`).
///  • Fitbit sign-in ended: once per lapse of the Google sign-in (`GoogleHealthLink`), opening the Fitbit's page.
///
/// Every refresh replaces what it scheduled before, so a pending notification always reflects the latest
/// data. Without notification permission nothing shows, and nothing here asks for it: the switches do.
@MainActor
enum AuraNotices {

    enum Kind: String, CaseIterable {
        case morning = "notices.morning"
        case bedtime = "notices.bedtime"
        case best = "notices.best"
        case weekly = "notices.weekly"
        case sessionOffer = "notices.sessionOffer"
        case backup = "notices.backup"
        case yearInSport = "notices.yearInSport"
        /// The wear streak at risk in the evening (U13a): the 20:30 notice and the Lock Screen countdown. Its own
        /// switch, on by default; the old "Streak reminder" key (`notices.streak`) is no longer read.
        case streakRisk = "notices.streakRisk"
        case goalsWeek = "notices.goalsWeek"
        case water = "notices.water"
        case waterActivity = "notices.waterActivity"
        case bodyAgeWeek = "notices.bodyAgeWeek"
        /// The time left until lights out on the Lock Screen (`NoopBedtimeLiveActivity`). A Live Activity, not a notice.
        case bedtimeActivity = "notices.bedtimeActivity"
        /// Sober's (23 Dec 2026): each its own switch in `NoopSoberNoticesSheet`, planned by `SoberReminders`.
        case soberHard = "notices.sober.hard"
        case soberChip = "notices.sober.chip"
        case soberAfter = "notices.sober.after"
        case soberPlanned = "notices.sober.planned"
        case soberMorning = "notices.sober.morning"
        case soberEvening = "notices.sober.evening"
        case soberWeekly = "notices.sober.weekly"

        /// Calm defaults (26 Oct 2026): the night and the backup are on; the bedtime nudge is offered once
        /// it has been learned; a new best and the week are there for whoever wants them.
        var defaultOn: Bool {
            switch self {
            case .morning, .backup, .yearInSport, .streakRisk, .goalsWeek, .water, .waterActivity, .bodyAgeWeek,
                 .soberHard, .soberChip, .soberAfter, .soberPlanned: true
            case .bedtime, .best, .weekly, .sessionOffer, .bedtimeActivity, .soberMorning, .soberEvening, .soberWeekly: false
            }
        }
    }

    static func isOn(_ kind: Kind) -> Bool {
        UserDefaults.standard.object(forKey: kind.rawValue) as? Bool ?? kind.defaultOn
    }

    static func set(_ kind: Kind, _ on: Bool) {
        UserDefaults.standard.set(on, forKey: kind.rawValue)
        // A Live Activity needs no permission for notices.
        if on, kind != .bedtimeActivity { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    }

    /// Asks iOS, for a page that waits for the answer. iOS shows its question once; later calls give what was answered.
    static func askPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Whether the wearer has ever answered for this notice (a switch, or the bedtime offer).
    static func hasChoice(_ kind: Kind) -> Bool {
        UserDefaults.standard.object(forKey: kind.rawValue) != nil
    }

    /// The main sleeps the bedtime plan reads: the last six weeks, naps left out.
    private static func recentWakes(_ sleeps: [CachedSleepSession], now: Date) -> [NoticeRules.Wake] {
        let cal = Calendar.current
        let since = now.timeIntervalSince1970 - 42 * 86_400
        return sleeps.filter { Double($0.endTs) > since && $0.endTs - $0.effectiveStartTs >= 3 * 3600 }
            .map { s -> NoticeRules.Wake in
                let end = Date(timeIntervalSince1970: TimeInterval(s.endTs))
                let c = cal.dateComponents([.weekday, .hour, .minute], from: end)
                return NoticeRules.Wake(weekday: c.weekday ?? 1, minute: (c.hour ?? 0) * 60 + (c.minute ?? 0))
            }
    }

    /// Offer the bedtime nudge once: when it can be planned from the wearer's own nights, and only to
    /// someone who has never answered for it.
    static func shouldOfferBedtime(sleeps: [CachedSleepSession], now: Date = Date()) -> Bool {
        !hasChoice(.bedtime) && recentWakes(sleeps, now: now).count >= NoticeRules.nightsNeeded
    }

    private static let morningId = "noop.morning"
    private static let bestId = "noop.best"
    private static let bedtimePrefix = "noop.bedtime."
    private static let weeklyId = "noop.weekly"
    private static let sessionOfferId = "noop.session.offer"
    private static let backupId = "noop.backup"
    private static let yearId = "noop.yearInSport"
    private static let streakRiskId = "noop.streak.risk"
    /// 20:30.
    private static let streakRiskHour = 20
    private static let streakRiskMinute = 30
    private static let goalsWeekId = "noop.goals.week"
    private static let bodyAgeWeekId = "noop.bodyAge.week"
    private static let googleSignInId = "noop.google.signIn"
    private static let bannerEndedId = "noop.banner.ended"
    /// The day the ended banner was told of, kept with the bookkeeping: once a day at most.
    private static let bannerToldKey = "noop.banner.toldDay"
    private static let morningDayKey = "notices.morning.lastDay"
    private static let morningPlannedKey = "notices.morning.plannedAt"
    private static let bestDayKey = "notices.best.lastDay"
    private static let offerDayKey = "notices.sessionOffer.lastDay"
    private static let offerPlannedKey = "notices.sessionOffer.plannedAt"

    /// Re-plan everything from the repository's current days and nights.
    static func refresh(repo: Repository, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        let days = repo.days.sorted { $0.day < $1.day }
        let active = UIApplication.shared.applicationState == .active
        // A new best is kept in the overview's list whether or not it may notify.
        best(days: days, now: now, appActive: active, mayNotify: status == .authorized || status == .provisional,
             center: center)
        guard status == .authorized || status == .provisional else { return }
        await NoopGoalsStore.shared.refresh(repo: repo, now: now)
        morning(days: days, sleeps: repo.sleeps, now: now, appActive: active, center: center)
        stacksAfterWake(days: days, sleeps: repo.sleeps, now: now)
        await NoopStacksStore.shared.roll(repo: repo)
        await sessionOffer(repo: repo, days: days, now: now, appActive: active, center: center)
        bedtime(days: days, sleeps: repo.sleeps, now: now, center: center)
        weekly(days: days, now: now, center: center)
        bodyAgeWeek(now: now, center: center)
        backup(days: days, now: now, center: center)
        yearInSport(now: now, center: center)
        await streakAndGoals(repo: repo, now: now, center: center)
        await WaterReminders.plan(repo: repo, sex: AppModel.shared?.profile.sex ?? "", now: now)
        await SoberReminders.plan(repo: repo)
        if !NoopMedicinesStore.shared.items.isEmpty { await NoopMedicinesStore.shared.plan(repo: repo) }
        await NoticeDesk.shared.settle()
        #if DEBUG
        for r in await center.pendingNotificationRequests() where r.identifier.hasPrefix("noop.") {
            let at = (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
            NSLog("AuraNotices: \(r.identifier) at \(at.map { $0.formatted() } ?? "now") — \(r.content.title) / \(r.content.body)")
        }
        #endif
    }

    // MARK: - Your night is in

    private static func morning(days: [DailyMetric], sleeps: [CachedSleepSession], now: Date, appActive: Bool,
                                center: UNUserNotificationCenter) {
        let today = Repository.localDayKey(now)
        let d = UserDefaults.standard
        guard isOn(.morning), d.string(forKey: morningDayKey) != today,
              let night = days.last, night.day == today,
              let asleep = night.totalSleepMin, asleep >= 180, let charge = night.recovery else { return }
        let hour = Calendar.current.component(.hour, from: now)
        guard (4..<13).contains(hour) else { return }
        // Open already: the night is on screen, a banner would only repeat it.
        guard !appActive else {
            d.set(today, forKey: morningDayKey)
            NoticeDesk.shared.remove([morningId])
            return
        }
        // Already planned for a moment now past: that one has landed.
        if let planned = d.object(forKey: morningPlannedKey) as? Date, planned <= now,
           Repository.localDayKey(planned) == today {
            d.set(today, forKey: morningDayKey)
            return
        }
        var stages: [String] = []
        if let deep = night.deepMin, deep > 0 { stages.append(String(localized: "Deep \(duration(deep))")) }
        if let rem = night.remMin, rem > 0 { stages.append(String(localized: "REM \(duration(rem))")) }
        let body = (stages.isEmpty ? "" : stages.joined(separator: ", ") + ". ") + String(localized: "Your day is ready to read.")
        let title = String(localized: "\(duration(asleep)) asleep · Recovery \(Int(charge.rounded()))")
        if isUp(days: days, sleeps: sleeps, now: now) {
            d.set(today, forKey: morningDayKey)
            d.removeObject(forKey: morningPlannedKey)
            post(id: morningId, title: title, body: body, level: .active, center: center)
        } else if let usual = usualWakeToday(sleeps, now: now) {
            // Still asleep by the checks. In case nothing wakes the app later, it lands 45 minutes after
            // the usual wake; a refresh before then replaces it.
            let at = Calendar.current.startOfDay(for: now).addingTimeInterval(TimeInterval((usual + 45) * 60))
            guard at > now else { return }
            d.set(at, forKey: morningPlannedKey)
            post(id: morningId, title: title, body: body, at: at, level: .active, center: center)
        }
    }

    /// The morning stack 15 minutes after the wearer is up (promised to a tester, 5 Nov 2026). Its own check:
    /// it rode on "Your night is in", so it never came with that notice off, with the app already open in the
    /// morning, or before the night was scored.
    private static func stacksAfterWake(days: [DailyMetric], sleeps: [CachedSleepSession], now: Date) {
        let stacks = NoopStacksStore.shared
        // The wake also times the missed-stack nudge, which is on by default.
        guard (stacks.remind && stacks.afterWake) || stacks.followUp, isUp(days: days, sleeps: sleeps, now: now),
              let end = sleeps.map(\.endTs).max() else { return }
        let woke = Date(timeIntervalSince1970: TimeInterval(end))
        guard Calendar.current.isDate(woke, inSameDayAs: now) else { return }
        stacks.wokeUp(at: woke)
    }

    private static func usualWakeToday(_ sleeps: [CachedSleepSession], now: Date) -> Int? {
        NoticeRules.usualWake(recentWakes(sleeps, now: now))[Calendar.current.component(.weekday, from: now)]
    }

    /// The three checks for "the wearer is up"; `NoticeRules.isAwake` weighs them.
    private static func isUp(days: [DailyMetric], sleeps: [CachedSleepSession], now: Date) -> Bool {
        let cal = Calendar.current
        let c = cal.dateComponents([.hour, .minute], from: now)
        return NoticeRules.isAwake(
            minutesSinceNightEnded: sleeps.map(\.endTs).max().map { (now.timeIntervalSince1970 - Double($0)) / 60 },
            stepsToday: days.last.flatMap { $0.day == Repository.localDayKey(now) ? $0.steps : nil },
            minuteOfDay: (c.hour ?? 0) * 60 + (c.minute ?? 0),
            usualWakeMinute: usualWakeToday(sleeps, now: now))
    }

    // MARK: - Bedtime

    private static func bedtime(days: [DailyMetric], sleeps: [CachedSleepSession], now: Date,
                                center: UNUserNotificationCenter) {
        let ids = (0..<7).map { "\(bedtimePrefix)\($0)" }
        NoticeDesk.shared.remove(ids, keepingMoved: isOn(.bedtime))
        guard isOn(.bedtime) else { return }
        let nights = usualNights(days: days, sleeps: sleeps, now: now)
        for night in evenings(nights, now: now, alarm: true) where night.nudge > now.addingTimeInterval(60) {
            post(id: ids[night.offset],
                 title: String(localized: "Wind down for \(clock(night.bed))"),
                 body: night.alarm ? String(localized: "Asleep by \(clock(night.bed)), you have your \(duration(night.wake.timeIntervalSince(night.bed) / 60)) before your \(clock(night.wake)) alarm.")
                     : String(localized: "In bed by \(clock(night.bed)) gives you \(duration(Double(nights.need))) asleep before your usual \(clock(night.wake))."),
                 at: night.nudge, level: .active, sound: false, center: center)
        }
    }

    /// The usual wake by weekday, empty until enough nights are known, and the coming night's need.
    private static func usualNights(days: [DailyMetric], sleeps: [CachedSleepSession], now: Date) -> (wakes: [Int: Int], need: Int) {
        // Main sleeps only: a nap's end is not a wake time.
        let usual = NoticeRules.usualWake(recentWakes(sleeps, now: now))
        guard !usual.isEmpty else { return ([:], 480) }
        // The coming night's need, the one the ring will measure it against. Later nights are planned with the
        // same number until the next refresh re-plans them from the settled days.
        return (usual, Int(SleepModel.planNeedMin(days: days, baseMin: SleepModel.debtNeedMin(days: days),
                                                  planned: AnalyticsEngine.Rest.personal?.plannedNight,
                                                  cycle: NoopCycleDay.Nights(sleeps, seedWake: NoopCycleDay.scheduleWake), now: now)))
    }

    /// The bedtime notice alone, after the alarm changed.
    static func replanBedtime(repo: Repository, now: Date = Date()) async {
        guard isOn(.bedtime) else { return }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        bedtime(days: repo.days.sorted { $0.day < $1.day }, sleeps: repo.sleeps, now: now, center: center)
        await NoticeDesk.shared.settle()
    }

    /// The coming week's bedtimes, today's first. With an alarm for the coming night, that evening's bedtime is the one
    /// the pages show (`TonightBed`).
    private static func evenings(_ nights: (wakes: [Int: Int], need: Int), now: Date, alarm: Bool = false)
        -> [(offset: Int, nudge: Date, bed: Date, wake: Date, alarm: Bool)] {
        let cal = Calendar.current, midnight = cal.startOfDay(for: now)
        let tonight = alarm ? TonightBed.byAlarm(need: Double(nights.need), now: now) : nil
        var out: [(offset: Int, nudge: Date, bed: Date, wake: Date, alarm: Bool)] = []
        for offset in 0..<7 {
            guard let evening = cal.date(byAdding: .day, value: offset, to: midnight),
                  let morning = cal.date(byAdding: .day, value: 1, to: evening),
                  let wake = nights.wakes[cal.component(.weekday, from: morning)] else { continue }
            // Noon to noon: a bedtime past midnight is the evening's before it.
            if let tonight, let rings = tonight.alarm,
               cal.isDate(tonight.at.addingTimeInterval(-12 * 3600), inSameDayAs: evening) {
                out.append((offset: offset, nudge: tonight.at.addingTimeInterval(-TimeInterval((NoticeRules.fallAsleepMinutes + NoticeRules.leadMinutes) * 60)),
                            bed: tonight.at, wake: rings, alarm: true))
                continue
            }
            let plan = NoticeRules.bedtime(wakeMinute: wake, need: nights.need)
            out.append((offset: offset, nudge: evening.addingTimeInterval(TimeInterval(plan.nudge * 60)),
                        bed: evening.addingTimeInterval(TimeInterval(plan.bedtime * 60)),
                        wake: morning.addingTimeInterval(TimeInterval(wake * 60)), alarm: false))
        }
        return out
    }

    /// What Sober's notices go by: the wearer's nights, and the bedtime and streak notices they give way to.
    static func evenings(repo: Repository, now: Date) -> (wakes: [Int: Int], need: Int, own: [Date]) {
        let nights = usualNights(days: repo.days.sorted { $0.day < $1.day }, sleeps: repo.sleeps, now: now)
        var own = isOn(.bedtime) ? evenings(nights, now: now).map(\.nudge) : []
        if isOn(.streakRisk), NoopProgressStore.shared.streakAtRisk,
           let at = Calendar.current.date(bySettingHour: streakRiskHour, minute: streakRiskMinute, second: 0, of: now) { own.append(at) }
        return (nights.wakes, nights.need, own)
    }

    // MARK: - A new best

    /// Every new best goes into the overview's list, read, without a card; the switch adds a notification.
    private static func best(days: [DailyMetric], now: Date, appActive: Bool, mayNotify: Bool,
                             center: UNUserNotificationCenter) {
        let d = UserDefaults.standard
        guard let last = days.last else { return }
        let today = Repository.localDayKey(now)
        let yesterday = Repository.localDayKey(now.addingTimeInterval(-86_400))
        guard last.day == today || last.day == yesterday, d.string(forKey: bestDayKey) != last.day else { return }
        let prior = days.dropLast().suffix(90)
        typealias Check = (value: Double?, prior: [Double], higher: Bool, margin: Double,
                           title: String, unit: String)
        let checks: [Check] = [
            (last.avgHrv, prior.compactMap(\.avgHrv), true, 2, String(localized: "Highest HRV in three months"), "ms"),
            (last.restingHr.map(Double.init), prior.compactMap { $0.restingHr.map(Double.init) }, false, 1,
             String(localized: "Lowest resting pulse in three months"), "bpm"),
            (last.recovery, prior.compactMap(\.recovery), true, 2, String(localized: "Highest recovery in three months"), "")
        ]
        for c in checks {
            guard let value = c.value,
                  let previous = NoticeRules.previousBest(value, prior: c.prior, higherIsBetter: c.higher,
                                                          margin: c.margin) else { continue }
            d.set(last.day, forKey: bestDayKey)
            let unit = c.unit.isEmpty ? "" : " \(c.unit)"
            let body = String(localized: "\(Int(value.rounded()))\(unit) last night, past your best of \(Int(previous.rounded()))\(unit) before it.")
            AlertInbox.post(.best, title: c.title, message: body, quiet: true, now: now)
            guard isOn(.best), mayNotify, !appActive else { return }
            post(id: bestId, title: c.title, body: body, level: .active, center: center)
            return
        }
    }

    // MARK: - Session offer

    /// Minutes after waking: past the night's own notice, and early enough to plan the day by.
    private static let offerAfterWakeMin = 45.0

    /// One notice in the morning with today's workout idea. It counts as a suggestion in the day's share
    /// (`NoticePlanner`), and it is taken back when a workout is on record first.
    private static func sessionOffer(repo: Repository, days: [DailyMetric], now: Date, appActive: Bool,
                                     center: UNUserNotificationCenter) async {
        guard isOn(.sessionOffer) else {
            NoticeDesk.shared.remove([sessionOfferId])
            return
        }
        let today = Repository.localDayKey(now)
        let d = UserDefaults.standard
        guard d.string(forKey: offerDayKey) != today,
              (4..<13).contains(Calendar.current.component(.hour, from: now)),
              isUp(days: days, sleeps: repo.sleeps, now: now) else { return }
        // Already planned for a moment now past: that one has landed.
        if let planned = d.object(forKey: offerPlannedKey) as? Date, planned <= now,
           Repository.localDayKey(planned) == today {
            d.set(today, forKey: offerDayKey)
            return
        }
        guard let words = await offerWords(repo: repo, night: days.last { $0.day == today }, now: now) else {
            NoticeDesk.shared.remove([sessionOfferId])
            return
        }
        let woke = repo.sleeps.map(\.endTs).max().map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? now
        let at = woke.addingTimeInterval(offerAfterWakeMin * 60)
        if at > now {
            if d.object(forKey: offerPlannedKey) as? Date != at { d.set(at, forKey: offerPlannedKey) }
            post(id: sessionOfferId, title: words.title, body: words.body, at: at, level: .active, center: center)
        } else if !appActive {
            d.set(today, forKey: offerDayKey)
            post(id: sessionOfferId, title: words.title, body: words.body, level: .active, center: center)
        }
    }

    private static func offerWords(repo: Repository, night: DailyMetric?, now: Date) async -> (title: String, body: String)? {
        let level = AppModel.shared?.illnessSignal?.level
        let midnight = Int(Calendar.current.startOfDay(for: now).timeIntervalSince1970)
        let trained = await repo.workoutRows(days: 1).contains { $0.startTs >= midnight }
        let recovery = night?.recovery
        let turn = await routineTurn(repo: repo, now: now)
        guard let idea = SessionIdea.today(ill: level == .raised || level == .alreadyUnwell, trained: trained,
                                           recovery: recovery, planned: turn.planned, next: turn.next) else { return nil }
        let read = recovery.map { String(localized: "Recovery \(Int($0.rounded()))") + ". " } ?? ""
        let target = StrainTargetNotifier.auraTarget(recovery: recovery).map {
            " " + String(localized: "Strain target \(noopStrainShort($0.lowerBound))–\(noopStrainShort($0.upperBound)).")
        } ?? ""
        switch idea {
        case .planned(let name, let lighter):
            return (String(localized: "Today: \(name)"),
                    read + (lighter ? String(localized: "You planned it for today. A lighter version is enough.")
                                    : String(localized: "You planned it for today.") + target))
        case .next(let name):
            return (String(localized: "Next up: \(name)"), read + String(localized: "It is next in your rotation.") + target)
        case .hard:
            return (String(localized: "A good day for a hard session"),
                    read + String(localized: "Intervals or heavy sets fit today.") + target)
        case .steady:
            return (String(localized: "A steady session fits today"),
                    read + String(localized: "Keep a pace you can talk at.") + target)
        case .easy:
            return (String(localized: "An easy day"), read + String(localized: "A walk or some stretching is enough."))
        }
    }

    /// What is planned for today, on Fitness's calendar or with Svea, and the rotation's next routine, as
    /// Fitness › Routines works them out.
    private static func routineTurn(repo: Repository, now: Date) async -> (planned: String?, next: String?) {
        let settings = NoopFitnessSettings.live ?? NoopFitnessSettings()
        let day = Repository.localDayKey(now)
        let agreed = CoachPlanStore.shared.proposals.first {
            $0.day == day && $0.status.isCommitment && $0.status != .completed
        }?.sport
        guard let store = await repo.storeHandle() else { return (agreed, nil) }
        // A plan whose routine was deleted since is not offered, and a renamed one goes by its name now.
        let routines = (try? await store.liftPrograms(deviceId: repo.deviceId)) ?? []
        let names = Dictionary(routines.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        if let planned = settings.plans(on: now).lazy.compactMap({ names[$0.routineID] }).first ?? agreed { return (planned, nil) }
        let order = NoopFitnessRotationStore.decode(UserDefaults.standard.string(forKey: NoopFitnessRotationStore.key) ?? "")
        guard order.count >= 2 else { return (nil, nil) }
        let until = Int(now.timeIntervalSince1970)
        let sessions = (try? await store.liftSessions(deviceId: repo.deviceId, fromTs: until - 180 * 86_400, toTs: until)) ?? []
        let lastDone = Dictionary(sessions.compactMap { s in s.programId.map { ($0, s.startTs) } }, uniquingKeysWith: max)
        let id = RoutineRotation.next(order: order, existing: Set(names.keys), lastDone: lastDone)
        return (nil, id.flatMap { names[$0] })
    }

    // MARK: - Your week

    private static func weekly(days: [DailyMetric], now: Date, center: UNUserNotificationCenter) {
        NoticeDesk.shared.remove([weeklyId], keepingMoved: isOn(.weekly))
        guard isOn(.weekly), days.count >= 14 else { return }
        let cal = Calendar.current
        var next = cal.nextDate(after: now, matching: DateComponents(hour: 19, minute: 0, weekday: 1),
                                matchingPolicy: .nextTime) ?? now
        if next <= now { next = next.addingTimeInterval(7 * 86_400) }
        let thisWeek = days.suffix(7), lastWeek = days.dropLast(7).suffix(7)
        let a = NoticeRules.week(asleep: thisWeek.map(\.totalSleepMin), charge: thisWeek.map(\.recovery),
                                 sessions: thisWeek.compactMap(\.exerciseCount).reduce(0, +))
        let b = NoticeRules.week(asleep: lastWeek.map(\.totalSleepMin), charge: lastWeek.map(\.recovery),
                                 sessions: lastWeek.compactMap(\.exerciseCount).reduce(0, +))
        var parts: [String] = []
        if let s = a.asleepMinutes {
            let delta = b.asleepMinutes.map { Int((s - $0).rounded()) }
            parts.append(String(localized: "\(duration(s)) asleep a night") + (delta.map { $0 == 0 ? "" : String(localized: " (\($0 > 0 ? "+" : "−")\(abs($0)) min)") } ?? ""))
        }
        if let c = a.charge {
            let delta = b.charge.map { Int((c - $0).rounded()) }
            parts.append(String(localized: "Recovery \(Int(c.rounded()))") + (delta.map { $0 == 0 ? "" : " (\($0 > 0 ? "+" : "−")\(abs($0)))" } ?? ""))
        }
        parts.append(a.sessions == 1 ? "1 session" : String(localized: "\(a.sessions) sessions"))
        post(id: weeklyId, title: String(localized: "Your week"), body: parts.joined(separator: ", ") + ".",
             at: next, level: .passive, sound: false, center: center)
    }

    // MARK: - Body age on Sunday

    /// Sunday at six: says the week's body age is ready, without the age or its change. Those show only in the
    /// app, as on Today's Monday card. Only with a saved summary of two consecutive weeks
    /// (from Your ages), and never from a stale week.
    private static func bodyAgeWeek(now: Date, center: UNUserNotificationCenter) {
        NoticeDesk.shared.remove([bodyAgeWeekId], keepingMoved: isOn(.bodyAgeWeek))
        guard isOn(.bodyAgeWeek), let recap = AgesWeekRecap.load(),
              now.timeIntervalSince(recap.end) < 7 * 86_400 else { return }
        let cal = Calendar.current
        var next = cal.nextDate(after: now, matching: DateComponents(hour: 18, minute: 0, weekday: 1),
                                matchingPolicy: .nextTime) ?? now
        if next <= now { next = next.addingTimeInterval(7 * 86_400) }
        post(id: bodyAgeWeekId, title: String(localized: "Your body age for last week is ready"),
             body: String(localized: "It is waiting on Your week. Tap to see it."),
             at: next, level: .passive, center: center)
    }

    // MARK: - Year in Sport

    /// One notification on 20 December at ten, when the Fitness card for the year appears. Planned only
    /// before then in the same year, so a missed day never fires late in January.
    private static func yearInSport(now: Date, center: UNUserNotificationCenter) {
        NoticeDesk.shared.remove([yearId], keepingMoved: isOn(.yearInSport))
        let cal = Calendar.current
        let year = cal.component(.year, from: now)
        guard isOn(.yearInSport), let at = cal.date(from: DateComponents(year: year, month: 12, day: 20, hour: 10)),
              at > now else { return }
        post(id: yearId, title: String(localized: "Your \(String(year)) in sport is ready"),
             body: String(localized: "Your year, chapter by chapter: the map, the records, the heaviest lift. On Fitness until 31 December."),
             at: at, level: .active, center: center)
    }

    // MARK: - Streak and goals

    /// The wear streak's evening (U13a, U-D10): at 20:30 one notification if the band is still off today and the run
    /// would end, planned ahead with one fixed id (so one a day at most) and taken back by any later re-plan that finds
    /// the day worn. Never while Charge is red or Aura is paused. The Live Activity and the alarm follow the same state.
    private static func streakAndGoals(repo: Repository, now: Date, center: UNUserNotificationCenter) async {
        NoticeDesk.shared.remove([goalsWeekId], keepingMoved: isOn(.goalsWeek) && NoopGoalsStore.shared.goalsOn)
        StreakCheckBackgroundScheduler.cancel()
        let progress = NoopProgressStore.shared
        await progress.refresh(repo: repo, now: now)
        let cal = NoopGoalsStore.cal
        let today = repo.days.last { $0.day == Repository.localDayKey(now) }
        let red = (today?.recovery).map { $0 < 34 } ?? false
        let atRisk = isOn(.streakRisk) && progress.streakAtRisk && !red
        NoticeDesk.shared.remove([streakRiskId], keepingMoved: atRisk)
        updateStreakActivity(atRisk: atRisk, now: now, calendar: cal)
        // The alarm is its own switch: it rings whether or not the evening notice is on.
        await StreakAlarm.plan(days: progress.wear?.current, atRisk: progress.streakAtRisk && !red, now: now, calendar: cal)

        if atRisk, let wear = progress.wear {
            if let at = cal.date(bySettingHour: streakRiskHour, minute: streakRiskMinute, second: 0, of: now), at > now {
                post(id: streakRiskId, title: String(localized: "Your \(wear.current)-day streak ends tonight"),
                     body: wear.freezesLeft > 0 ? String(localized: "Put your band on to keep it, or a freeze will hold it.")
                                                : String(localized: "Put your band on to keep it."),
                     at: at, level: .timeSensitive, center: center)
                // A sync that lands while the app is away re-plans only when the days change: wake before the
                // warning, read again, and take it back if the band went on.
                StreakCheckBackgroundScheduler.schedule(before: at, now: now)
            } else {
                // Past the warning, the countdown may be up: keep checking so the band going on turns it to kept.
                StreakCheckBackgroundScheduler.schedule(before: now.addingTimeInterval(StreakCheckBackgroundScheduler.lead + 30 * 60), now: now)
            }
        }

        // Only with Goals on, and only about what is on.
        let store = NoopGoalsStore.shared
        if isOn(.goalsWeek), store.goalsOn, !store.goals.isEmpty {
            var next = cal.nextDate(after: now, matching: DateComponents(hour: 9, minute: 0, weekday: 2),
                                    matchingPolicy: .nextTime) ?? now
            if next <= now { next = next.addingTimeInterval(7 * 86_400) }
            // Planned from this week so far: each refresh moves it closer to the true week.
            let weekGoals = store.readings.filter { $0.goal.period == .week }
            let hit = weekGoals.filter(\.progress.complete).count
            var parts: [String] = []
            if !weekGoals.isEmpty { parts.append(String(localized: "\(hit) of \(weekGoals.count) week goals done.")) }
            let ageTargets = AgesTargets.shared.snapshot
            if !ageTargets.isEmpty {
                let reached = ageTargets.filter(\.reached).count
                parts.append(String(localized: "\(reached) of \(ageTargets.count) body age targets reached."))
            }
            parts.append(String(localized: "Set this week up on Goals."))
            let body = parts.joined(separator: " ")
            post(id: goalsWeekId, title: String(localized: "Your week in goals"), body: body, at: next, level: .passive, center: center)
        }
    }

    /// A new wear reading after a sync: the evening notice and the countdown read it again, so a band put back on
    /// takes the warning back without waiting for the days to change.
    static func replanStreak(repo: Repository, now: Date = Date()) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        await streakAndGoals(repo: repo, now: now, center: center)
        await NoticeDesk.shared.settle()
    }

    /// The streak countdown on the Lock Screen, from the wear streak as last read. Opening the app in the evening is
    /// the one moment iOS lets it start (`StrandiOSApp`).
    static func updateStreakActivity(atRisk: Bool? = nil, now: Date = Date(), calendar: Calendar = .current) {
        let progress = NoopProgressStore.shared
        StreakLiveActivityController.shared.update(
            days: progress.streakDays, atRisk: atRisk ?? (isOn(.streakRisk) && progress.streakAtRisk),
            wornToday: progress.wornToday, wearLeft: progress.wearLeftToday,
            freezeHeld: (progress.wear?.freezesLeft ?? 0) > 0, enabled: isOn(.streakRisk), now: now, calendar: calendar)
    }

    // MARK: - Backup

    private static func backup(days: [DailyMetric], now: Date, center: UNUserNotificationCenter) {
        NoticeDesk.shared.remove([backupId])
        guard isOn(.backup), days.count >= 14 else { return }
        let folder = TimeInterval(FolderBackup.lastBackupMs) / 1000
        let export = UserDefaults.standard.double(forKey: DataBackup.lastExportKey)
        let last = max(folder, export)
        let cal = Calendar.current
        // Backups inside the app die with it, so those get a weekly word until they move.
        let phoneOnly = FolderBackup.isPhoneOnly
        let copied = FolderBackup.lastCopy.map { $0.addingTimeInterval(7 * 86_400) }
        let due = phoneOnly ? max(now.addingTimeInterval(7 * 86_400), copied ?? .distantPast)
            : last > 0 ? Date(timeIntervalSince1970: last).addingTimeInterval(30 * 86_400)
            : now.addingTimeInterval(2 * 86_400)
        // At six in the evening, never sooner than tomorrow's: a reminder is not an interruption.
        let base = max(due, now.addingTimeInterval(3600))
        guard let fire = cal.date(bySettingHour: 18, minute: 0, second: 0, of: base) else { return }
        let when = fire < now ? fire.addingTimeInterval(86_400) : fire
        let body = phoneOnly && FolderBackup.pickerFailed
            ? String(localized: "Deleting Aura deletes them too. Save a copy to iCloud Drive: Settings › Your data › Backups.")
            : phoneOnly
            ? String(localized: "Deleting Aura deletes them too. Move them to iCloud Drive: Settings › Your data › Backups.")
            : last > 0
            ? String(localized: "Your last backup is a month old. Back up to a folder in iCloud Drive: Settings › Your data › Backups.")
            : String(localized: "It has never been backed up. Choose a folder in iCloud Drive: Settings › Your data › Backups.")
        post(id: backupId, title: phoneOnly ? String(localized: "Your backups are on this phone only") : String(localized: "Your record lives only on this phone"), body: body,
             at: when, level: .passive, sound: false, center: center)
    }

    // MARK: - Fitbit sign-in ended

    /// Google ended the Fitbit's sign-in (a test client's lasts a week). No switch: without it the Fitbit's data
    /// stops with no word outside Settings. Shown only with notification permission, like the rest.
    static func googleSignInEnded() async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        post(id: googleSignInId, title: String(localized: "Fitbit sign-in ended"),
             body: String(localized: "Tap to sign in to Google again, so Aura keeps getting your Fitbit\u{2019}s data."),
             level: .active, center: center)
    }

    // MARK: - The heart-rate banner iOS stopped

    /// iOS ends a Live Activity about eight hours after it started, and lets Aura start another only while it is open.
    /// One silent notice says that, and a tap on it opens Aura, which starts the banner again.
    static func bannerEnded(now: Date = Date()) async {
        let kept = UserDefaults.bookkeeping(moving: []), today = Repository.localDayKey(now)
        guard kept.string(forKey: bannerToldKey) != today else { return }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        kept.set(today, forKey: bannerToldKey)
        post(id: bannerEndedId, title: String(localized: "iOS stopped the heart rate banner"),
             body: String(localized: "iOS ends every banner after about 8 hours. Tap to start it again."),
             level: .passive, sound: false, center: center)
        await NoticeDesk.shared.settle()
    }

    /// The banner is up again: the notice has nothing left to say.
    static func bannerBack() {
        NoticeDesk.shared.remove([bannerEndedId])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [bannerEndedId])
    }

    // MARK: - Helpers

    private static func post(id: String, title: String, body: String, at date: Date? = nil,
                             level: UNNotificationInterruptionLevel, sound: Bool = true,
                             center: UNUserNotificationCenter) {
        let content = UNMutableNotificationContent()
        content.title = title
        switch id {
        case backupId: content.opens("backup", from: "data")
        case yearId, sessionOfferId: content.opens("fitness")
        case weeklyId, bodyAgeWeekId: content.opens("weekly-digest", from: "trends")
        case goalsWeekId: content.opens("fitness-goals", from: "fitness")
        case streakRiskId: content.opens("you-page", from: "today")
        case googleSignInId: content.opens("fitbit", from: "you-page")
        case _ where id.hasPrefix("noop.wind"): content.opens("tonight")
        default: content.opens("today")
        }
        content.body = body
        content.interruptionLevel = level
        if sound { content.sound = .default }
        let trigger = date.map {
            UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0.timeIntervalSinceNow), repeats: false)
        }
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        if let terms = deskTerms(id) { NoticeDesk.shared.add(request, at: date ?? Date(), terms) } else { center.add(request) }
    }

    /// How the one planner treats each: for how long it is still true, and which gives way first on a full day. The
    /// Fitbit's sign-in is no suggestion and goes out at once.
    private static func deskTerms(_ id: String) -> NoticeDesk.Terms? {
        let hour: TimeInterval = 3_600
        return switch id {
        case googleSignInId: nil
        case morningId: .suggestion(rank: 0, usefulFor: 4 * hour)
        case streakRiskId: .suggestion(rank: 0, usefulFor: 3 * hour)
        case yearId: .suggestion(rank: 2, usefulFor: 10 * 24 * hour)
        case bannerEndedId: .suggestion(rank: 1, usefulFor: 12 * hour)
        case bestId: .suggestion(rank: 3, usefulFor: 12 * hour)
        case backupId: .suggestion(rank: 3, usefulFor: 3 * 24 * hour)
        case sessionOfferId: .suggestion(rank: 2, usefulFor: 4 * hour)
        case weeklyId, bodyAgeWeekId, goalsWeekId: .suggestion(rank: 2, usefulFor: 24 * hour)
        // Until bed itself, and up to an hour sooner when quiet hours start before it.
        default: .suggestion(rank: 0, usefulFor: Double(NoticeRules.fallAsleepMinutes + NoticeRules.leadMinutes) * 60, mayComeEarlier: hour)
        }
    }

    /// "7 h 12" from minutes.
    static func duration(_ minutes: Double) -> String {
        let m = Int(minutes.rounded())
        if m < 60 { return String(localized: "\(m) min") }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(String(format: "%02d", m % 60))"
    }

    private static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}
#endif
