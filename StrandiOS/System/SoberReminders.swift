import Foundation
import Observation
import StrandAnalytics
import UserNotifications
import WhoopStore

/// What the wearer chose for Sober's notices. All of it is a setting, so it rides backups (`BackupAuraState`).
struct SoberNoticeChoices: Equatable {
    var on: Set<SoberNoticePlan.Kind>
    /// Minutes of the day; nil follows waking and bed.
    var morningAt: Int?
    var eveningAt: Int?
    /// Whether the lock screen may name the habit. Never while Sober is locked (`SoberLock`), whatever the switch says.
    var details: Bool

    static let morningKey = "notices.sober.morningAt", eveningKey = "notices.sober.eveningAt", detailsKey = "notices.sober.details"
    /// The page's own switch for the morning and evening questions; nil asks through a counter's first year.
    static let dailyKey = "noop.sober.daily"

    @MainActor static var current: SoberNoticeChoices {
        let d = UserDefaults.standard
        var on = Set(SoberNoticePlan.Kind.allCases.filter { kind in
            guard let notice = kind.notice else { return false }
            return AuraNotices.isOn(notice)
        })
        // With the questions off there is nothing to answer, so nothing asks.
        if d.object(forKey: dailyKey) as? Bool == false { on.subtract([.morning, .evening]) }
        return .init(on: on, morningAt: d.object(forKey: morningKey) as? Int, eveningAt: d.object(forKey: eveningKey) as? Int, details: d.bool(forKey: detailsKey) && !SoberLock.shared.isOn)
    }
}

extension SoberNoticePlan.Kind {
    /// Its switch; nil for "Check on me", which is asked for each time.
    var notice: AuraNotices.Kind? {
        switch self {
        case .after: .soberAfter
        case .hard: .soberHard
        case .chip: .soberChip
        case .planned: .soberPlanned
        case .morning: .soberMorning
        case .evening: .soberEvening
        case .weekly: .soberWeekly
        case .check: nil
        }
    }
}

/// What the Sober page and the urge screen show of the notices.
@MainActor
@Observable
final class SoberNoticeState {
    static let shared = SoberNoticeState()
    /// Three warnings in a row were not opened: that notice waits until it is turned on again.
    fileprivate(set) var paused = false
    /// When the "Check on me" asked for comes.
    fileprivate(set) var checkAt: Date?
    /// The wearer is back after the days of silence. The page says so once.
    var returned = false
    /// The notice that brought the wearer here: the page shows its card.
    var tapped: SoberNoticePlan.Kind?
}

/// Sober's notices. What goes, when and with which words is worked out by `SoberNoticePlan`; this only gives it what it
/// needs, hands its answer to iOS and keeps what was sent. Planned again whenever a counter, a slip, an answer or a food
/// changes, when Aura is opened, and with `AuraNotices.refresh`. Everything stays on the phone.
@MainActor
enum SoberReminders {
    typealias Kind = SoberNoticePlan.Kind

    nonisolated static let category = "noop.sober"
    nonisolated private static let openAction = "noop.sober.open"
    nonisolated private static let laterAction = "noop.sober.later"
    /// What was planned and sent, and when the wearer last opened Aura. Bookkeeping: neither crosses a backup.
    private static let sentKey = "noop.sober.notices.sent", openedKey = "noop.sober.notices.opened", offeredKey = "noop.sober.notices.offered"

    private static var defaults: UserDefaults { .bookkeeping(moving: []) }
    private static var planning: Task<Void, Never>?
    private static var planAgain = false

    /// Two buttons that say nothing of what the notice is about.
    static var actionCategory: UNNotificationCategory {
        UNNotificationCategory(identifier: category,
                               actions: [
                                   UNNotificationAction(identifier: openAction, title: String(localized: "Open"), options: [.foreground]),
                                   UNNotificationAction(identifier: laterAction, title: String(localized: "Not now"), options: []),
                               ],
                               intentIdentifiers: [], options: [])
    }

    // MARK: Planning

    /// Plans once however many changes ask; a change during the reading is planned after it.
    static func plan(repo: Repository) async {
        if let planning {
            planAgain = true
            await planning.value
            return
        }
        let work = Task {
            repeat {
                planAgain = false
                await planOnce(repo)
            } while planAgain
            planning = nil
        }
        planning = work
        await work.value
    }

    private static func planOnce(_ repo: Repository) async {
        // While a page's sample is up nothing of Sober is read or written. A locked store would look like no counters.
        guard SoberStore.shared.sample == nil, await repo.storeHandle() != nil else { return }
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        let allowed = status == .authorized || status == .provisional
        var shown = SoberStore.Shown(), sick: Set<String> = []
        if allowed {
            shown = await repo.soberShown()
            sick = await repo.sickDays()
        }
        // From here on nothing waits, so a "Check on me" asked for meanwhile is not overwritten.
        let now = Date(), choices = SoberNoticeChoices.current, live = Set(shown.counters.map(\.id) + shown.goals.map(\.id))
        func isGone(_ s: SoberNoticePlan.Sent) -> Bool { s.id.map { !live.contains($0) } ?? false }
        var sent = load()
        // A counter that ended, rests or was deleted takes its notices with it, also those already on the lock screen.
        center.removeDeliveredNotifications(withIdentifiers: sent.filter(isGone).map(request))
        let dropped = sent.filter { $0.at > now && ($0.kind != .check || !allowed || isGone($0)) }
        NoticeDesk.shared.remove(dropped.map(request))
        let next = allowed ? SoberNoticePlan.plan(input(shown, sick: sick, choices: choices, sent: sent, repo: repo, now: now), now: now, calendar: calendar) : []
        for s in next {
            add(s, by: s.kind == .chip ? UNTimeIntervalNotificationTrigger(timeInterval: max(1, s.at.timeIntervalSince(now)), repeats: false)
                // By the clock, so the hours stay the wearer's when the phone changes its zone. A chip is reached at a moment.
                : UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: s.at), repeats: false))
        }
        sent.removeAll { dropped.contains($0) }
        save(SoberNoticePlan.kept(sent, now: now, calendar: calendar) + next)
        let state = SoberNoticeState.shared, paused = choices.on.contains(.hard) && SoberNoticePlan.isPaused(sent, now: now)
        if state.paused != paused { state.paused = paused }
        noteCheck(sent, now: now)
    }

    private static func input(_ shown: SoberStore.Shown, sick: Set<String>, choices: SoberNoticeChoices, sent: [SoberNoticePlan.Sent],
                              repo: Repository, now: Date) -> SoberNoticePlan.Input {
        let at = Int(now.timeIntervalSince1970), marks = NoopChipMarks(), chips = marks.running(shown, now: at)
        let daily = UserDefaults.standard.object(forKey: SoberNoticeChoices.dailyKey) as? Bool
        var input = SoberNoticePlan.Input()
        input.on = choices.on
        input.counters = shown.counters.compactMap { c in
            guard let chip = chips[c.id] else { return nil }
            let plan = shown.plans[c.id], pack = SoberPack.of(c.target, plan: plan), moments = shown.moments[c.id] ?? []
            func hour(weekend: Bool) -> Int? {
                SoberHard.of(learned: shown.hours[c.id]?.window(weekend: weekend), plan: plan, pack: pack, guesses: false)?.start
            }
            func date(_ m: SoberMoment) -> Date { Date(timeIntervalSince1970: TimeInterval(m.at)) }
            return SoberNoticePlan.Counter(
                id: c.id, since: c.since, asks: daily ?? (SoberMath.years(since: c.since, now: at) == 0),
                weekday: hour(weekend: false), weekend: hour(weekend: true), moments: moments.map(date),
                slipDays: Set(moments.suffix(20).filter(\.isSlip).map { NoopCycleDay.day(for: date($0)) }),
                chip: chip, named: choices.details ? NoopSoberNoticeText.named(pack) : [:])
        }
        input.goals = shown.goals.map { g in
            // A day with none planned, or with all of them had, has nothing to look at.
            SoberNoticePlan.Goal(id: g.id, hours: g.plannedHour.filter { day, _ in (g.planned[day] ?? 0) > (g.used[day] ?? 0) })
        }
        input.lines = Dictionary(uniqueKeysWithValues: SoberNoticePlan.Pool.allCases.map { ($0, NoopSoberNoticeText.shared($0)) })
        input.said = Set(SveaTodayNotes.shared.notes.map(\.text))
        let nights = AuraNotices.evenings(repo: repo, now: now)
        (input.wakes, input.need, input.others) = (nights.wakes, nights.need, nights.own)
        (input.morningAt, input.eveningAt) = (choices.morningAt, choices.eveningAt)
        input.promised = Set(shown.days.filter { $0.value.promise != nil }.keys)
        input.answered = Set(shown.days.filter { $0.value.felt != nil }.keys)
        input.sick = sick
        input.opened = defaults.object(forKey: openedKey) as? Date
        input.weekly = !shown.goals.isEmpty || shown.counters.contains { SoberLookBack.isOffered(shown.moments[$0.id] ?? []) }
        input.lastMoment = marks.lastMoment
        input.sent = sent
        return input
    }

    /// The day keys and weekends are Gregorian for every wearer, as the log's are.
    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    // MARK: What the wearer does

    /// The wearer opened Aura. Stored on its own, since work in the background plans too.
    static func opened(repo: Repository) {
        let now = Date(), last = defaults.object(forKey: openedKey) as? Date
        if let last, let silent = calendar.date(byAdding: .day, value: SoberNoticePlan.silentAfter, to: last), silent <= now {
            SoberNoticeState.shared.returned = true
        }
        defaults.set(now, forKey: openedKey)
        let sent = SoberNoticePlan.opening(load(), now: now)
        save(sent)
        // What they said is on the page now.
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: sent.filter { $0.at <= now }.map(request))
        Task { await plan(repo: repo) }
    }

    /// The counter a link's `item` means. One from a notice also says which notice it was ("hard|counter").
    static func arrive(_ item: String?) -> String? {
        guard let parts = item?.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false), parts.count == 2,
              let kind = Kind(rawValue: String(parts[0])) else { return item }
        let id = String(parts[1]), now = Date()
        SoberNoticeState.shared.tapped = kind
        var sent = load()
        if kind == .hard, let i = sent.lastIndex(where: { $0.kind == .hard && $0.id == id && $0.at <= now }) {
            sent[i].opened = true
            save(sent)
        }
        return id.isEmpty ? nil : id
    }

    /// "Not now": the notice goes and nothing opens. False for "Open" and a tap, which follow the notice's link.
    nonisolated static func handle(_ response: UNNotificationResponse, completion: () -> Void) -> Bool {
        guard response.notification.request.content.categoryIdentifier == category, response.actionIdentifier == laterAction else { return false }
        completion()
        return true
    }

    static func turn(_ kind: Kind, _ on: Bool, repo: Repository) async {
        guard let notice = kind.notice else { return }
        UserDefaults.standard.set(on, forKey: notice.rawValue)
        // The question has to be on the page to be asked about. The other one, shown off until now, stays off.
        if on, kind == .morning || kind == .evening {
            let other: AuraNotices.Kind = kind == .morning ? .soberEvening : .soberMorning
            if UserDefaults.standard.object(forKey: SoberNoticeChoices.dailyKey) as? Bool == false { UserDefaults.standard.set(false, forKey: other.rawValue) }
            UserDefaults.standard.set(true, forKey: SoberNoticeChoices.dailyKey)
        }
        if on, kind == .hard { resume() }
        await plan(repo: repo)
    }

    /// The paused warning goes on.
    static func resume() {
        save(load().map { s in
            var s = s
            if s.kind == .hard { s.opened = true }
            return s
        })
        SoberNoticeState.shared.paused = false
    }

    /// Lines that name the habit go from the lock screen the moment the wearer turns them off.
    static func showDetails(_ on: Bool, repo: Repository) async {
        UserDefaults.standard.set(on, forKey: SoberNoticeChoices.detailsKey)
        SoberStore.shared.publishOutside()
        if !on { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: load().map(request)) }
        await plan(repo: repo)
    }

    /// Sober was locked or is open for good again: what is on the lock screen goes, and the lines are chosen anew.
    static func lockChanged(_ on: Bool, repo: Repository) async {
        SoberStore.shared.publishOutside()
        if on { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: load().map(request)) }
        await plan(repo: repo)
    }

    /// The notices are shown once, after the first start.
    static var isOffered: Bool {
        get { defaults.bool(forKey: offeredKey) }
        set { defaults.set(newValue, forKey: offeredKey) }
    }

    // MARK: Check on me

    /// One notice in twenty minutes; a second one asked for replaces it. False when iOS does not let Aura send any.
    static func checkOnMe(_ counter: String) async -> Bool {
        guard await AuraNotices.askPermission() else { return false }
        let now = Date(), at = now.addingTimeInterval(Double(SoberNoticePlan.checkMinutes) * 60)
        var sent = load()
        sent.removeAll { $0.kind == .check && $0.at > now }
        guard let line = SoberNoticePlan.check(NoopSoberNoticeText.shared(.check), sent: sent, at: at, calendar: calendar) else { return false }
        let check = SoberNoticePlan.Sent(kind: .check, id: counter, ref: Kind.check.rawValue, line: line, at: at)
        add(check, by: UNTimeIntervalNotificationTrigger(timeInterval: at.timeIntervalSince(now), repeats: false))
        sent.append(check)
        save(sent)
        noteCheck(sent, now: now)
        return true
    }

    static func cancelCheck() {
        let now = Date()
        var sent = load()
        NoticeDesk.shared.remove(sent.filter { $0.kind == .check }.map(request))
        sent.removeAll { $0.kind == .check && $0.at > now }
        save(sent)
        noteCheck(sent, now: now)
    }

    private static func noteCheck(_ sent: [SoberNoticePlan.Sent], now: Date) {
        let at = sent.last { $0.kind == .check && $0.at > now }?.at
        if SoberNoticeState.shared.checkAt != at { SoberNoticeState.shared.checkAt = at }
    }

    // MARK: Helpers

    nonisolated private static func request(_ s: SoberNoticePlan.Sent) -> String { "sober." + s.ref }

    private static func add(_ s: SoberNoticePlan.Sent, by trigger: UNNotificationTrigger) {
        let c = UNMutableNotificationContent()
        // No title: above it stands "Aura", and that says nothing.
        c.body = s.line
        c.categoryIdentifier = category
        c.threadIdentifier = category
        c.interruptionLevel = .active
        c.sound = .default
        c.opens("sober", item: s.kind.rawValue + "|" + (s.id ?? ""))
        // Its plan has its own limits and spacing (`SoberNoticePlan`), and the wearer chose each kind.
        NoticeDesk.shared.add(UNNotificationRequest(identifier: request(s), content: c, trigger: trigger), at: s.at, .wearer)
    }

    private static func load() -> [SoberNoticePlan.Sent] {
        defaults.data(forKey: sentKey).flatMap { try? JSONDecoder().decode([SoberNoticePlan.Sent].self, from: $0) } ?? []
    }

    private static func save(_ sent: [SoberNoticePlan.Sent]) {
        guard let data = try? JSONEncoder().encode(sent) else { return }
        defaults.setIfChanged(data, forKey: sentKey)
    }
}

private extension Repository {
    /// Today and the days after it that are sick ones: logged as sick or with a fever, or with the status set to Sick.
    func sickDays(now: Date = Date()) async -> Set<String> {
        let days = (0..<3).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: Calendar.current.startOfDay(for: now)) }
        let status = NoopActivityStatusState.load()
        var out = Set(days.filter { day in status.status == .sick && (status.until.map { day < $0 } ?? true) }.map { Repository.localDayKey($0) })
        // Past midnight the wearer's day is still yesterday's.
        if status.status == .sick { out.insert(NoopCycleDay.day(for: now)) }
        guard let store = await storeHandle() else { return out }
        let rows = (try? await store.logEntries(deviceId: LogBook.deviceId, items: PersonalInsightsStore.sickItems,
                                                from: NoopCycleDay.day(for: now), to: "9999-12-31")) ?? []
        return out.union(rows.filter { $0.answer != false }.map(\.day))
    }
}
