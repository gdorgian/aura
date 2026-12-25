#if os(iOS)
import Observation
import StrandAnalytics
import SwiftUI
import WhoopStore
import UserNotifications

// MARK: - The store

/// What the wearer takes, when, and how much. Taking one writes to the day's log, so it lands on the
/// Timeline like anything else logged; this store only keeps the list and the reminders.
@MainActor
@Observable
final class NoopStacksStore {
    static let shared = NoopStacksStore()

    enum Slot: String, Codable, CaseIterable, Identifiable {
        case morning, midday, evening
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var defaultMinute: Int {
            switch self {
            case .morning: 7 * 60
            case .midday: 13 * 60
            case .evening: 21 * 60
            }
        }
    }

    struct Item: Codable, Identifiable, Equatable {
        var id = UUID().uuidString
        /// The log catalog's id.
        var item: String
        var dose: String
        var slot: Slot
        var name: String { LogCatalog.item(id: item)?.name ?? item }
    }

    private struct Stored: Codable {
        var items: [Item]
        var minutes: [String: Int]
        var remind: Bool
        var afterWake: Bool
        /// Missing in lists saved before 5 Dec 2026: on.
        var followUp: Bool?
    }

    /// Doses to pick from; most supplements are one of these.
    static let doses = ["1 capsule", "2 capsules", "1 scoop", "2 scoops", "5 g", "10 g", "1,000 IU", "1 tablet"]
    /// How long after waking the morning reminder comes, when it follows the wake.
    static let afterWakeMinutes = 15
    /// When a morning stack still waits, one nudge comes this long after waking (after the
    /// wearer's own wake, not a clock time).
    static let followUpHours = 3

    private(set) var items: [Item]
    private(set) var minutes: [String: Int]
    private(set) var remind: Bool
    /// Today's log rows for what is in the stack, so the card, the tile and the sheet agree.
    private(set) var takenRows: [LogEntryRow] = []
    /// False until today's log was read once, so the tile does not show "0 of N" before it knows.
    private(set) var loaded = false
    private(set) var afterWake: Bool
    /// The nudge for a morning stack not yet taken, three hours after waking. On by default, even with the
    /// slot reminders off.
    private(set) var followUp: Bool

    private static let key = "noop.stacks.v1"
    private static let wakeKey = "noop.stacks.wokeAt"
    /// The day the reminders were last planned on (`roll`).
    private static let plannedKey = "noop.stacks.plannedDay"
    /// Reminders are planned a week ahead, as for medicines, so they go on while Aura is not opened.
    private static let daysAhead = 7
    private let defaults = UserDefaults.standard
    /// Taken today, by item id; refreshed from the log each time the card reads it.
    @ObservationIgnored private var takenToday: Set<String> = []

    private init() {
        let s = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        items = s?.items ?? []
        minutes = s?.minutes ?? [:]
        remind = s?.remind ?? false
        afterWake = s?.afterWake ?? false
        followUp = s?.followUp ?? true
    }

    private func save() {
        let s = Stored(items: items, minutes: minutes, remind: remind, afterWake: afterWake, followUp: followUp)
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.key) }
        schedule()
        Self.publishWidget()
    }

    func taken(_ item: Item) -> Bool { takenRows.contains { $0.item == item.item } }
    var takenCount: Int { items.filter(taken).count }

    func reload(repo: Repository) async {
        // The day you are in, which after midnight is still yesterday's until you sleep (`NoopCycleDay`).
        let today = NoopCycleDay.today(repo)
        let fresh = await repo.logEntries(day: today).filter { row in items.contains { $0.item == row.item } }
        // Before the guard: a tap already took the row out of `takenRows`, so the ids can match while the
        // reminders still count it as taken.
        noteTaken(Set(fresh.map(\.item)))
        // Unchanged rows publish nothing: an open sheet and the Today tile would redraw mid-transition for it.
        guard fresh.map(\.id) != takenRows.map(\.id) else {
            if !loaded { loaded = true }
            return
        }
        noopWithAnimation(NoopMotion.quick) {
            takenRows = fresh
            loaded = true
        }
    }

    /// A tap's row before the log has it, so the mark changes at once. The reload after the write replaces it,
    /// and takes it away again if the write failed.
    static func pendingRow(_ item: Item, day: String, start: Int?) -> LogEntryRow {
        LogEntryRow(id: pendingPrefix + UUID().uuidString, deviceId: LogBook.deviceId, item: item.item, day: day,
                    start: start, answer: true, source: LogBook.Source.tap.rawValue, note: item.dose,
                    createdAt: Int(Date().timeIntervalSince1970))
    }
    /// A pending row is not in the log yet, so there is nothing to delete for it.
    static let pendingPrefix = "pending-"

    /// Taking one writes to the day's log; taking it back removes it. The Stacks widget's tap comes here too,
    /// with no navigation to tell (`StacksLoggingHook`).
    func toggle(_ item: Item, repo: Repository, navigation: NoopNavigation?) async {
        if taken(item) {
            NoopHaptics.play(.tick)
            let gone = takenRows.filter { $0.item == item.item }
            noopWithAnimation(NoopMotion.quick) { takenRows.removeAll { $0.item == item.item } }
            for row in gone where !row.id.hasPrefix(Self.pendingPrefix) { _ = await repo.deleteLogEntry(row) }
        } else {
            NoopHaptics.play(.add)
            let day = NoopCycleDay.today(repo), now = Int(Date().timeIntervalSince1970)
            noopWithAnimation(NoopMotion.quick) { takenRows.append(Self.pendingRow(item, day: day, start: now)) }
            _ = await repo.addLogEntry(item: item.item, day: day, start: now, answer: true, note: item.dose)
            NoopHabitClock.acted(Self.cardKey(item.slot))
        }
        navigation?.journalRevision += 1
        await reload(repo: repo)
        Self.publishWidget()
    }

    /// Everything given that is not yet taken, logged at once.
    func takeAll(_ group: [Item], repo: Repository, navigation: NoopNavigation) async {
        let day = NoopCycleDay.today(repo)
        let now = Int(Date().timeIntervalSince1970)
        NoopHaptics.play(.add)
        let todo = group.filter { !taken($0) }
        noopWithAnimation(NoopMotion.quick) { takenRows += todo.map { Self.pendingRow($0, day: day, start: now) } }
        for item in todo {
            _ = await repo.addLogEntry(item: item.item, day: day, start: now, answer: true, note: item.dose)
        }
        for slot in Set(todo.map(\.slot)) { NoopHabitClock.acted(Self.cardKey(slot)) }
        navigation.journalRevision += 1
        await reload(repo: repo)
        Self.publishWidget()
    }

    /// The Stacks widget follows every change to the list or to what is taken.
    static func publishWidget() {
        Task { @MainActor in
            if let model = AppModel.shared { await WidgetPanelsPublisher.publish(from: model, force: true) }
        }
    }

    func minute(_ slot: Slot) -> Int { minutes[slot.rawValue] ?? slot.defaultMinute }

    func add(_ item: Item) { items.append(item); save() }
    func remove(_ id: String) { items.removeAll { $0.id == id }; save() }
    func setMinute(_ slot: Slot, _ m: Int) { minutes[slot.rawValue] = m; save() }
    func setAfterWake(_ on: Bool) { afterWake = on; save() }
    func setFollowUp(_ on: Bool) {
        followUp = on
        save()
        if on { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    }

    func setRemind(_ on: Bool) {
        remind = on
        save()
        if on { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
    }

    /// The card read today's log.
    func noteTaken(_ ids: Set<String>) {
        guard ids != takenToday else { return }
        takenToday = ids
        schedule()
        Self.publishWidget()
    }

    /// The strap says the wearer is up, and when the night ended: the morning reminder moves to 15 minutes
    /// after it. Once a day; later checks the same day change nothing.
    func wokeUp(at woke: Date) {
        guard afterWake || followUp else { return }
        if let known = defaults.object(forKey: Self.wakeKey) as? Date, Calendar.current.isDate(known, inSameDayAs: woke) { return }
        defaults.set(woke, forKey: Self.wakeKey)
        schedule()
    }

    // MARK: Reminders

    /// Plans the days ahead once a day, so the reminders go on when nothing is ticked. Today's log is read first, so what
    /// is taken gets none. After midnight the log is still yesterday's, so this waits for the new day.
    func roll(repo: Repository) async {
        let today = NoopCycleDay.day()
        guard !items.isEmpty, today == Repository.localDayKey(Date()), defaults.string(forKey: Self.plannedKey) != today else { return }
        await reload(repo: repo)
        // Reading the log may have planned already.
        if defaults.string(forKey: Self.plannedKey) != today { schedule(rolling: true) }
    }

    /// Replaced whole on every change: today's slots still ahead and not yet taken, and the days after it.
    private func schedule(now: Date = Date(), rolling: Bool = false) {
        defaults.set(NoopCycleDay.day(for: now), forKey: Self.plannedKey)
        let desk = NoticeDesk.shared
        let cal = Calendar.current
        desk.remove((0..<Self.daysAhead).flatMap { day in Slot.allCases.map { "noop.stacks.\($0.rawValue).\(day)" } })
        let morningLeft = items.contains { $0.slot == .morning && !takenToday.contains($0.item) }
        desk.remove((0..<Self.daysAhead).map { "noop.stacks.followup.\($0)" }, keepingMoved: followUp && morningLeft)
        scheduleFollowUp(now: now, rolling: rolling)
        guard remind else { return }
        let woke = defaults.object(forKey: Self.wakeKey) as? Date
        for day in 0..<Self.daysAhead {
            guard let date = cal.date(byAdding: .day, value: day, to: cal.startOfDay(for: now)) else { continue }
            for slot in Slot.allCases {
                let due = items.filter { $0.slot == slot && (day > 0 || !takenToday.contains($0.item)) }
                guard !due.isEmpty else { continue }
                var at = date.addingTimeInterval(TimeInterval(minute(slot) * 60))
                if day == 0, slot == .morning, afterWake, let woke, cal.isDate(woke, inSameDayAs: now) {
                    at = woke.addingTimeInterval(TimeInterval(Self.afterWakeMinutes * 60))
                    // The strap's wake can reach the phone later than 15 minutes; within two hours of waking
                    // the reminder still comes, a minute from now.
                    if at <= now, now.timeIntervalSince(woke) < 2 * 3600 { at = now.addingTimeInterval(60) }
                }
                guard at > now else { continue }
                let content = UNMutableNotificationContent()
                content.title = String(localized: "\(slot.title.noopLocalized) stack")
                content.body = due.map(\.name).joined(separator: ", ")
                content.sound = .default
                content.interruptionLevel = .active
                content.opens("stacks")
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, at.timeIntervalSince(now)), repeats: false)
                desk.add(UNNotificationRequest(identifier: "noop.stacks.\(slot.rawValue).\(day)", content: content, trigger: trigger), at: at, .wearer)
            }
        }
    }

    /// One nudge three hours after waking for what is left of the morning stack, today and the days after it.
    /// Today waits for the strap to see the wearer up; later days use the last wake's time of day (the morning
    /// slot's time when no wake is known yet). Taking it before then (the card reads the log) re-plans and drops
    /// today's. The daily `roll` keeps the time yesterday's plan had for today, for a day on which no wake is seen.
    private func scheduleFollowUp(now: Date, rolling: Bool) {
        guard followUp else { return }
        let cal = Calendar.current
        let woke = defaults.object(forKey: Self.wakeKey) as? Date
        let wakeMinute = woke.map { cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0) } ?? minute(.morning)
        for day in 0..<Self.daysAhead {
            guard let date = cal.date(byAdding: .day, value: day, to: cal.startOfDay(for: now)) else { continue }
            let due = items.filter { $0.slot == .morning && (day > 0 || !takenToday.contains($0.item)) }
            let at: Date
            if day == 0, let woke, cal.isDate(woke, inSameDayAs: now) {
                at = woke.addingTimeInterval(TimeInterval(Self.followUpHours * 3600))
            } else {
                guard day > 0 || rolling else { continue }
                at = date.addingTimeInterval(TimeInterval((wakeMinute + Self.followUpHours * 60) * 60))
            }
            guard !due.isEmpty, at > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = String(localized: "Your morning stack is still waiting")
            content.body = due.map(\.name).joined(separator: ", ")
            content.sound = .default
            content.interruptionLevel = .active
            content.opens("stacks")
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, at.timeIntervalSince(now)), repeats: false)
            // The wearer set no time for this one: it is Aura's own suggestion.
            NoticeDesk.shared.add(UNNotificationRequest(identifier: "noop.stacks.followup.\(day)", content: content, trigger: trigger),
                                  at: at, .suggestion(rank: 1, usefulFor: 3 * 3_600))
        }
    }
}

// MARK: - Today's stack card

extension NoopStacksStore {
    /// A slot whose time is now and that still has something to take, for its card in Today's stack.
    struct DueSlot: Equatable {
        let slot: Slot
        let items: [Item]
        /// Its time today; the card that must be done soonest sits on top of Today's stack.
        let window: DayCardTiming.Window
        var cardID: String { "stacks-\(slot.rawValue)" }
    }

    /// Each slot in use with its time today (`DayCardTiming.supplements`): learned from when the wearer ticked it over the
    /// last 14 days, and until then its time in Settings, or the wearer's own wake and bedtime. A slot put away often
    /// skips days (`onlyDue`).
    func windows(repo: Repository, person: DayCardTiming.Person, onlyDue: Bool = false) async -> [(slot: Slot, window: DayCardTiming.Window)] {
        guard !items.isEmpty else { return [] }
        let now = person.now
        let from = Repository.localDayKey(now.addingTimeInterval(-TimeInterval((NoopHabitClock.lookbackDays + 1) * 86_400)))
        let ids = Set(items.map(\.item))
        let rows = await repo.logEntries(from: from, to: Repository.localDayKey(now))
            .filter { ids.contains($0.item) && $0.answer != false }
        let workouts = await NoopHabitClock.workoutDays(repo: repo, now: now)
        return Slot.allCases.compactMap { slot in
            let own = Set(items.filter { $0.slot == slot }.map(\.item)), card = Self.cardKey(slot)
            guard !own.isEmpty else { return nil }
            let shift = NoopHabitClock.shift(card, now: now)
            // Put away before midnight stays away after it; ticked in part, what is left still counts.
            if onlyDue, shift == nil || (NoopHabitClock.handledBeforeMidnight(card, now: now)
                && NoopHabitClock.outcomes(card)[NoopHabitClock.dayKey(now)] == "p") { return nil }
            let kind: DayCardTiming.Slot = switch slot { case .morning: .morning; case .midday: .midday; case .evening: .evening }
            return (slot, DayCardTiming.supplements(
                kind, taken: rows.filter { own.contains($0.item) }.compactMap { $0.start.map { Date(timeIntervalSince1970: TimeInterval($0)) } },
                boost: NoopHabitClock.boost(card), set: slot == .morning && afterWake ? nil : minutes[slot.rawValue],
                person: person, workouts: workouts, shift: shift ?? 0))
        }
    }

    /// The slot due now with something left to take: the one to close soonest, a slot already put away or opened today
    /// after the others. `edge`: when a slot next opens or closes, so Today reads its cards again then.
    func dueSlot(repo: Repository, person: DayCardTiming.Person) async -> (due: DueSlot?, edge: Date?) {
        guard !items.isEmpty, NoopTimedCards.shared.isOn(.supplements) else { return (nil, nil) }
        await reload(repo: repo)
        let now = person.now, today = NoopHabitClock.dayKey(now)
        let left = await windows(repo: repo, person: person, onlyDue: true).compactMap { slot, window -> DueSlot? in
            let items = items.filter { $0.slot == slot && !taken($0) }
            return items.isEmpty ? nil : DueSlot(slot: slot, items: items, window: window)
        }
        let due = left.filter { $0.window.isOpen(now) }.min { a, b in
            let ha = NoopHabitClock.outcomes(a.cardID)[today] != nil, hb = NoopHabitClock.outcomes(b.cardID)[today] != nil
            return ha != hb ? hb : a.window.to < b.window.to
        }
        return (due, left.compactMap { $0.window.edge(after: now) }.min())
    }

    /// The slot's key for its put-away count.
    static func cardKey(_ slot: Slot) -> String { "stacks-\(slot.rawValue)" }
}

/// The slot due now as a card in Today's stack: what to take and why now. A tap opens the stacks sheet; the long
/// press takes them all or puts the card off.
struct NoopStacksTodayCard: View {
    let due: NoopStacksStore.DueSlot
    let onTakeAll: () -> Void
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        let names = due.items.map { $0.name.noopLocalized }.formatted(.list(type: .and))
        let tint = NoopCapsuleColor.of(due.items.first?.item ?? "")
        NoopNoticeCard(tint: tint, title: String(localized: "\(due.slot.title.noopLocalized) stack"),
                       message: due.window.isUsual(Date()) ? String(localized: "\(names). You usually take this stack about now.")
                                            : String(localized: "\(names). It is your stack time."),
                       decline: "Not now", accept: "Take all",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           onLater()
                       },
                       onAccept: onTakeAll,
                       onOpen: onOpen,
                       card: .supplements(due.items.prefix(3).map { NoopCapsuleColor.of($0.item) }, powder: Self.powderDay(due))) {
            Image(systemName: "pills.fill")
        }
    }
}

/// No stack yet: the offer to make one, once, after the first wake it is seen.
struct NoopStacksOfferCard: View {
    static let card = "stacks"
    let onOpen: () -> Void

    /// `NoopHabitClock` keeps the day it was seen; from the next day on it is gone.
    @MainActor static func isDue(_ person: DayCardTiming.Person) -> Bool {
        guard NoopStacksStore.shared.items.isEmpty, NoopTimedCards.shared.isOn(.supplements), let woke = person.woke else { return false }
        return person.now.timeIntervalSince(woke) < 4 * 3600 && NoopHabitClock.offerIsDue(card, now: person.now)
    }

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.warm, title: "Do you take supplements?",
                       message: "Add them once, and a card comes each day at your time: after you wake, or before bed. If not, this card won't come back.",
                       decline: "Not now", accept: "Add a stack",
                       onDecline: { NoopHaptics.play(.cancel) }, onAccept: onOpen, onOpen: onOpen) {
            Image(systemName: "pills.fill")
        }
        .onAppear { NoopHabitClock.offerSeen(Self.card) }
    }
}

extension NoopStacksTodayCard {
    private static let creatine = ["creatine", "креатин", "კრეატინი", "kreatin", "creatina"]

    /// About one day in eight, a slot with creatine shows the powder picture instead of the capsules. Seeded by
    /// the day and the slot, so it holds all day. The designed-cards demo
    /// never shows it.
    static func powderDay(_ due: NoopStacksStore.DueSlot, now: Date = Date()) -> Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--noop-designed-cards") { return false }
        #endif
        let hasCreatine = due.items.contains { item in
            let names = [item.item, item.name, item.name.noopLocalized].map { $0.lowercased() }
            return names.contains { name in creatine.contains { name.contains($0) } }
        }
        guard hasCreatine else { return false }
        // FNV-1a: stable across launches, unlike `hashValue`.
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in "\(Repository.localDayKey(now))|\(due.slot.rawValue)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
        }
        return hash % 8 == 0
    }
}

// MARK: - On Today

/// Today's stack as a shelf of capsules: the slot that is due stands upright, one capsule for each thing in it,
/// each in its own colour. A tap tips a capsule over onto the shelf and logs it to the Timeline; another tap
/// stands it back up. The other slots sit one tap away above the shelf, and the day's last capsule rings.
struct NoopStacksCard: View {
    var navigation: NoopNavigation
    /// A past day's key, to tick off what was taken that day; nil for today.
    var day: String? = nil
    private let store = NoopStacksStore.shared
    /// That past day's ticks, read from its log.
    @State private var pastRows: [LogEntryRow] = []
    @Environment(Repository.self) private var repo
    @State private var editing = false
    /// The slot picked above the shelf; nil follows the slot that is due.
    @State private var picked: NoopStacksStore.Slot?
    /// The day's set completed.
    @State private var allBurst: NoopCelebration?

    private var filled: [NoopStacksStore.Slot] {
        NoopStacksStore.Slot.allCases.filter { slot in store.items.contains { $0.slot == slot } }
    }
    private var done: Bool { !store.items.isEmpty && takenCount == store.items.count }

    var body: some View {
        NoopSectionClock(.everyMinute) { context in
            let shown = picked.flatMap { filled.contains($0) ? $0 : nil } ?? dueSlot(now: context.date)
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                header(shown)
                if store.items.isEmpty {
                    emptyShelf
                } else {
                    if filled.count > 1, let shown {
                        NoopTabs(options: filled.map { (tabLabel($0), $0) },
                                 selection: Binding(get: { shown }, set: { picked = $0 }),
                                 tints: Dictionary(uniqueKeysWithValues: filled.map { ($0, NoopHTMLColor.warm) }))
                    }
                    if let shown {
                        NoopCapsuleShelf(items: store.items.filter { $0.slot == shown },
                                         taken: { isTaken($0) },
                                         toggle: { item in Task { await toggle(item) } })
                    }
                }
            }
            // Always its whole height: offered less, the header's text shrank to fit (seen 20 Nov 2026).
            .fixedSize(horizontal: false, vertical: true)
            .modifier(NoopToneCard(tone: NoopHTMLColor.warm, strength: done ? 0.2 : 0.12))
            // The day's last one taken sweeps the card.
            .noopCelebrate(allBurst, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .onChange(of: done) { was, now in
                if now, !was { allBurst = .init(symbol: "checkmark.circle.fill", tint: NoopHTMLColor.warm, count: 5, sweep: true) }
            }
        }
        .sensoryFeedback(.success, trigger: done) { was, isDone in !was && isDone }
        .task(id: "\(repo.refreshSeq)|\(navigation.journalRevision)|\(store.items.count)|\(day ?? "")") {
            if let day {
                pastRows = await repo.logEntries(day: day).filter { row in store.items.contains { $0.item == row.item } }
            } else {
                await store.reload(repo: repo)
            }
        }
        .sheet(isPresented: $editing) { NoopStacksSheet(navigation: navigation).noopSheet() }
    }

    // MARK: Parts

    private func header(_ shown: NoopStacksStore.Slot?) -> some View {
        let group = shown.map { slot in store.items.filter { $0.slot == slot } } ?? []
        let left = group.filter { !isTaken($0) }
        return HStack(spacing: NoopSpace.xs) {
            Button { editing = true } label: {
                HStack(spacing: NoopSpace.xs) {
                    Image(systemName: "pills.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.warm)
                        .frame(width: 28, height: 28)
                        .background(NoopHTMLColor.warm.opacity(0.16), in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Stacks")
                            .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(summary(left: left.count))
                            .noopCardFont(.sans(NoopType.caption, weight: done ? .semibold : .regular))
                            .foregroundStyle(done ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel("Edit stacks")
            if left.count > 1 {
                Button {
                    Task {
                        if day == nil { await store.takeAll(group, repo: repo, navigation: navigation) }
                        else { for item in group where !isTaken(item) { await toggle(item) } }
                    }
                } label: {
                    Text("Take all").lineLimit(1).minimumScaleFactor(0.8)
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.warm)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(NoopHTMLColor.warm.opacity(0.14), in: Capsule())
                        .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
            } else {
                Button { editing = true } label: {
                    Image(systemName: store.items.isEmpty ? "plus" : "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.noopCardFaint)
                        .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(store.items.isEmpty ? "Add a supplement" : "Edit stacks")
            }
        }
    }

    private func summary(left: Int) -> String {
        if store.items.isEmpty { return String(localized: "Add what you take, and tick it off each day") }
        if done { return day == nil ? String(localized: "All taken today") : String(localized: "All taken that day") }
        if day != nil { return String(localized: "\(store.items.count - takenCount) not ticked that day") }
        let rest = store.items.count - takenCount
        return left > 0 ? String(localized: "\(rest) left today") : String(localized: "This one's done \u{00B7} \(rest) left today")
    }

    private func tabLabel(_ slot: NoopStacksStore.Slot) -> String {
        let all = store.items.filter { $0.slot == slot }
        return all.allSatisfy(isTaken) ? "\(slot.title.noopLocalized) \u{2713}" : slot.title.noopLocalized
    }

    private var emptyShelf: some View {
        Button { editing = true } label: {
            HStack(alignment: .bottom, spacing: NoopSpace.s) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule()
                        .strokeBorder(NoopHTMLColor.warm.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .frame(width: 22, height: 54)
                        .rotationEffect(.degrees(Double(i - 1) * 8))
                }
                Spacer(minLength: 0)
            }
            .padding(.top, NoopSpace.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("Add a supplement")
    }

    // MARK: Time

    private func left(in slot: NoopStacksStore.Slot) -> Int {
        store.items.filter { $0.slot == slot && !isTaken($0) }.count
    }

    private func minuteNow(_ now: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// The latest slot whose time has come and that still has something left; before the first one, the first;
    /// once everything is taken, the last.
    private func dueSlot(now: Date) -> NoopStacksStore.Slot? {
        let open = filled.filter { left(in: $0) > 0 }
        let m = minuteNow(now)
        return open.last { store.minute($0) <= m } ?? open.first ?? filled.last
    }

    // MARK: Today or a past day

    private func isTaken(_ item: NoopStacksStore.Item) -> Bool {
        day == nil ? store.taken(item) : pastRows.contains { $0.item == item.item && $0.answer != false }
    }

    private var takenCount: Int { store.items.filter(isTaken).count }

    /// Today goes through the store (it times the tick and updates the widget); a past day writes to that day's
    /// log with no time, as the log files any tap on a day that is not today.
    private func toggle(_ item: NoopStacksStore.Item) async {
        guard let day else { await store.toggle(item, repo: repo, navigation: navigation); return }
        if isTaken(item) {
            NoopHaptics.play(.tick)
            let gone = pastRows.filter { $0.item == item.item }
            pastRows.removeAll { $0.item == item.item }
            for row in gone where !row.id.hasPrefix(NoopStacksStore.pendingPrefix) { _ = await repo.deleteLogEntry(row) }
        } else {
            NoopHaptics.play(.add)
            pastRows.append(NoopStacksStore.pendingRow(item, day: day, start: nil))
            _ = await repo.addLogEntry(item: item.item, day: day, start: nil, answer: true, note: item.dose)
        }
        navigation.journalRevision += 1
        pastRows = await repo.logEntries(day: day).filter { row in store.items.contains { $0.item == row.item } }
    }
}

/// A row of capsules on a shelf: upright waits to be taken, lying down is taken. Wraps to more rows when needed.
struct NoopCapsuleShelf: View {
    let items: [NoopStacksStore.Item]
    let taken: (NoopStacksStore.Item) -> Bool
    let toggle: (NoopStacksStore.Item) -> Void
    var height: CGFloat = 58
    /// The sheet's shelf ends in an empty capsule that adds one, and a long press removes one.
    var add: (() -> Void)? = nil
    var remove: ((NoopStacksStore.Item) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A capsule just taken: a few pills rise from it.
    @State private var burst: (id: String, celebration: NoopCelebration)?

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 66), spacing: 0)], alignment: .leading, spacing: NoopSpace.m) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                cell(item, index: index)
                    .noopCelebrate(burst?.id == item.id ? burst?.celebration : nil)
                    .contextMenu {
                        if let remove { Button("Remove", systemImage: "trash", role: .destructive) { remove(item) } }
                    }
            }
            if let add {
                Button(action: add) {
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottom) {
                            Capsule().fill(Color.white.opacity(0.08)).frame(height: 3)
                            Capsule()
                                .strokeBorder(NoopHTMLColor.warm.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                                .frame(width: height * 0.4, height: height)
                                .overlay { Image(systemName: "plus").font(.system(size: 12, weight: .bold)).foregroundStyle(NoopHTMLColor.warm) }
                                .offset(y: -3)
                        }
                        .frame(height: height + 4)
                        Text("Add")
                            .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.warm)
                        Text(" ").noopCardFont(.sans(NoopType.eyebrow))
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Add a supplement")
            }
        }
    }

    private func cell(_ item: NoopStacksStore.Item, index: Int) -> some View {
        let on = taken(item)
        let lean: Double = index.isMultiple(of: 2) ? 90 : -90
        return Button {
            if !on { burst = (item.id, NoopCelebration(symbol: "pills.fill", tint: NoopHTMLColor.warm)) }
            toggle(item)
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottom) {
                    // The shelf.
                    Capsule().fill(Color.white.opacity(0.08)).frame(height: 3)
                    NoopCapsuleShape(color: NoopCapsuleColor.of(item.item), height: height)
                        .rotationEffect(.degrees(on && !reduceMotion ? lean : 0))
                        // Upright it stands on the shelf; lying down its centre drops to half its width above it.
                        .offset(y: on && !reduceMotion ? (height - height * 0.4) / 2 - 3 : -3)
                        .opacity(on ? 0.45 : 1)
                        .overlay(alignment: .topTrailing) {
                            if on {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundStyle(NoopHTMLColor.warmInk)
                                    .frame(width: 16, height: 16)
                                    .background(NoopHTMLColor.warm, in: Circle())
                                    .offset(x: 8, y: height * 0.35)
                                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                            }
                        }
                }
                .frame(height: height + 4)
                .animation(.spring(duration: 0.45, bounce: 0.25).delay(Double(index) * 0.04), value: on)
                VStack(spacing: 1) {
                    Text(item.name.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(on ? AnyShapeStyle(.noopCardMuted) : AnyShapeStyle(NoopHTMLColor.ink))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(item.dose.noopLocalized)
                        .noopCardFont(.sans(NoopType.eyebrow))
                        .foregroundStyle(.noopCardFaint)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .sensoryFeedback(.impact(weight: .light), trigger: on)
        .accessibilityLabel("\(item.name), \(item.dose)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? "Taken. Tap to take it back." : "Tap when taken.")
    }
}

/// A two-tone capsule: the colour on top, a pale half below, and a soft highlight down one side.
struct NoopCapsuleShape: View {
    let color: Color
    var height: CGFloat = 58

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(color)
            Rectangle().fill(Color.white.opacity(0.82)).overlay(color.opacity(0.28))
        }
        .overlay(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.28))
                .frame(width: height * 0.07)
                .padding(.vertical, height * 0.12)
                .padding(.leading, height * 0.07)
        }
        .clipShape(Capsule())
        .frame(width: height * 0.4, height: height)
        .accessibilityHidden(true)
    }
}

/// Each supplement's colour: the familiar ones by what they look like or do, the rest spread over the palette
/// by a stable hash of the catalogue id (never `hashValue`, which changes every launch).
enum NoopCapsuleColor {
    private static let known: [String: Color] = [
        "fishOil": NoopHTMLColor.amber,
        "magnesium": NoopHTMLColor.night,
        "creatine": NoopHTMLColor.blueLight,
        "protein": NoopHTMLColor.warm,
    ]
    private static let palette: [Color] = [
        NoopHTMLColor.warm, NoopHTMLColor.aqua, NoopHTMLColor.blush, NoopHTMLColor.night,
        NoopHTMLColor.green, NoopHTMLColor.blueLight, NoopHTMLColor.volt, NoopHTMLColor.amber,
    ]

    static func of(_ id: String) -> Color {
        if let c = known[id] { return c }
        var h: UInt32 = 2_166_136_261
        for u in id.utf16 { h = (h ^ UInt32(u)) &* 16_777_619 }
        return palette[Int(h % UInt32(palette.count))]
    }
}

/// How much of today's stack is taken, around a pill.
private struct NoopStacksRing: View {
    let taken: Int
    let total: Int

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.1), lineWidth: 3)
            Circle()
                .trim(from: 0, to: total > 0 ? CGFloat(taken) / CGFloat(total) : 0)
                .stroke(NoopHTMLColor.warm, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .noopAnimation(NoopMotion.quick, value: taken)
            Image(systemName: total > 0 && taken == total ? "checkmark" : "pills.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.warm)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 38, height: 38)
        // The day's last tick: the closed ring glows.
        .shadow(color: NoopHTMLColor.warm.opacity(total > 0 && taken == total ? 0.55 : 0), radius: 8)
        .noopAnimation(NoopMotion.reveal, value: taken == total)
    }
}

// MARK: - Editing

/// The day's list by time: tick what is taken, change a time, add or remove. Reminders at the foot.
struct NoopStacksSheet: View {
    var navigation: NoopNavigation
    private let store = NoopStacksStore.shared
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @State private var addingTo: NoopStacksStore.Slot?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if store.items.isEmpty {
                    empty
                } else {
                    HStack(spacing: NoopSpace.s) {
                        NoopStacksRing(taken: store.takenCount, total: store.items.count)
                        Text("\(store.takenCount) of \(store.items.count) taken today")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .contentTransition(.numericText())
                    }
                    ForEach(NoopStacksStore.Slot.allCases) { shelf($0) }
                    remindersCard
                }
                // Medicines are apart: their own list, times and reminders.
                NoopActionButton(title: "Medicines", systemImage: "cross.vial.fill", variant: .secondary) {
                    dismiss()
                    NoopSheetExit.then { navigation.medicinesSheetPresented = true }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: "Stacks") { dismiss() } }
        .background(NoopCanvasFill())
        .sheet(item: $addingTo) { NoopStackAddSheet(slot: $0).noopSheet() }
        .task(id: store.items.count) { await store.reload(repo: repo) }
    }

    private var empty: some View {
        VStack(spacing: NoopSpace.s) {
            Image(systemName: "pills.fill")
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(NoopHTMLColor.warm)
                .padding(.top, NoopSpace.xl)
            Text("What do you take?")
                .font(NoopHTMLFont.outfit(NoopType.title3))
                .foregroundStyle(NoopHTMLColor.ink)
            Text("Vitamins, creatine, anything you take regularly. Tick each off during the day, and it lands on your Timeline.")
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center)
            NoopActionButton(title: "Add a supplement") { addingTo = .morning }
                .padding(.top, NoopSpace.s)
        }
        .frame(maxWidth: .infinity)
    }

    /// One shelf of the cabinet: the slot's time, its capsules (tap takes, long press removes), and one to add.
    private func shelf(_ slot: NoopStacksStore.Slot) -> some View {
        let items = store.items.filter { $0.slot == slot }
        let taken = items.filter(store.taken).count
        // Read here, while the body runs, so a changed time redraws the picker; the getter alone runs later.
        let minute = store.minute(slot)
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.xs) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(slot.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(items.isEmpty ? String(localized: "Nothing here yet") : String(localized: "\(taken) of \(items.count) taken"))
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(taken == items.count && !items.isEmpty ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                }
                Spacer(minLength: 0)
                DatePicker(slot.title, selection: Binding(
                    get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(minute * 60)) },
                    set: { d in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                        store.setMinute(slot, (c.hour ?? 0) * 60 + (c.minute ?? 0))
                    }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .tint(NoopHTMLColor.warm)
            }
            NoopCapsuleShelf(items: items,
                             taken: { store.taken($0) },
                             toggle: { item in Task { await store.toggle(item, repo: repo, navigation: navigation) } },
                             add: { addingTo = slot },
                             remove: { store.remove($0.id) })
        }
        .modifier(NoopToneCard(tone: NoopHTMLColor.warm, strength: items.isEmpty ? 0 : 0.08))
    }

    private var remindersCard: some View {
        // Read here, while the body runs, so a change redraws the switches; the getters alone run later.
        let afterWake = store.afterWake, followUp = store.followUp
        return VStack(spacing: 0) {
            Toggle("Remind me at each time", isOn: Binding(get: { store.remind }, set: { store.setRemind($0) }))
                .frame(minHeight: 48)
            if store.remind {
                Divider().overlay(NoopHTMLColor.border)
                Toggle("Morning: \(NoopStacksStore.afterWakeMinutes) min after I wake", isOn: Binding(get: { afterWake }, set: { store.setAfterWake($0) }))
                    .frame(minHeight: 48)
            }
            Divider().overlay(NoopHTMLColor.border)
            Toggle("3 hours after I wake if the morning stack is missed", isOn: Binding(get: { followUp }, set: { store.setFollowUp($0) }))
                .frame(minHeight: 48)
        }
        .font(NoopHTMLFont.sans(NoopType.footnote))
        .foregroundStyle(NoopHTMLColor.ink)
        .tint(NoopHTMLColor.warm)
        .padding(.horizontal, NoopSpace.m)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }
}

/// Pick one from the catalogue, then how much and when.
private struct NoopStackAddSheet: View {
    private let store = NoopStacksStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var picked: LogItem?
    @State private var dose = NoopStacksStore.doses[0]
    @State private var slot: NoopStacksStore.Slot

    init(slot: NoopStacksStore.Slot) { _slot = State(initialValue: slot) }

    private var choices: [LogItem] {
        let have = Set(store.items.map(\.item))
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return LogCatalog.items.filter { item in
            item.group == .supplements && !have.contains(item.id)
                && (q.isEmpty || item.name.lowercased().contains(q) || item.aliases.contains { $0.contains(q) })
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if let picked {
                    Text(picked.name.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        NoopSectionLabel("How much")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: NoopSpace.xs)], alignment: .leading, spacing: NoopSpace.xs) {
                            ForEach(NoopStacksStore.doses, id: \.self) { d in
                                NoopChip(title: d, isOn: dose == d) { dose = d }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        NoopSectionLabel("When")
                        NoopTabs(options: NoopStacksStore.Slot.allCases.map { ($0.title, $0) }, selection: $slot)
                    }
                    NoopActionButton(title: "Add") {
                        store.add(.init(item: picked.id, dose: dose, slot: slot))
                        NoopHaptics.play(.add)
                        dismiss()
                    }
                } else {
                    TextField("Search supplements", text: $query)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searching)
                        .onSubmit { searching = false }
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.horizontal, NoopSpace.m)
                        .frame(minHeight: 44)
                        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    VStack(spacing: 0) {
                        ForEach(Array(choices.enumerated()), id: \.element.id) { i, item in
                            if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                            Button { picked = item } label: {
                                HStack(spacing: NoopSpace.s) {
                                    Image(systemName: item.symbol).font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(NoopHTMLColor.warm).frame(width: 22)
                                    Text(item.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                                    Spacer(minLength: 0)
                                    NoopChevron()
                                }
                                .frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(NoopHTMLPressStyle())
                        }
                    }
                    .padding(.horizontal, NoopSpace.m)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader { NoopSheetHeader(title: "Add a supplement") { dismiss() } }
        .background(NoopCanvasFill())
    }
}

// MARK: - Alarm row

/// What tonight's bedtime is counted from (`EveningPlan.Night`), out of the day's record.
typealias NoopLightsOut = EveningPlan.Night

extension EveningPlan.Night {
    @MainActor init(day: NoopDayRecord) {
        self.init(needMin: day.rest.planNeedMin, latencyMin: day.rest.latencyMin,
                  adviceMinute: NoopTodayTileSheet.advice(day: day)?.bed, wokeAt: day.rest.latest?.endDate,
                  planned: JetLagTrips.night(JetLagTrips.currentEffect, at: Date()).map { DateInterval(start: $0.start, end: $0.end) })
    }
}

/// The next alarm as an answer: its time, how long until it rings, and, once Aura knows your sleep need,
/// when to be asleep, drawn as the night still ahead. The night colour deepens as bedtime nears. In the evening it
/// also says how long is left, with no alarm set too. For three hours after a wake it reads the wake instead, in
/// sunrise. A tap opens the alarm screen.
struct NoopAlarmRow: View {
    var navigation: NoopNavigation
    let lightsOut: NoopLightsOut
    /// The wind-down card counts down on the same page: the row then keeps to the time of day.
    var countsDown = true
    @Environment(BehaviorStore.self) private var behavior
    @Environment(AppModel.self) private var model
    @AppStorage("alarm.lastWake") private var lastWakeRaw: Data = Data()
    @AppStorage("alarm.skippedWake") private var skippedRaw: Double = 0
    @AppStorage("alarm.oneOff") private var oneOffRaw: Double = 0
    @AppStorage("alarm.extraSchedules") private var extrasRaw: Data = Data()

    private static let radius: CGFloat = 22

    var body: some View {
        let _ = (lastWakeRaw, skippedRaw, oneOffRaw, extrasRaw)
        Button {
            NoopHaptics.play(.tick)
            navigation.push(.alarm)
        } label: {
            NoopSectionClock(.everyMinute) { context in
                card(now: context.date)
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    @ViewBuilder
    private func card(now: Date) -> some View {
        let next = model.nextWakeAlarm
        if let wake = WakeSchedules.lastWake, let stopped = wake.stoppedAt,
           now >= stopped, now.timeIntervalSince(stopped) < 3 * 3600 {
            woke(wake, stopped: stopped, next: next, now: now)
        } else if let next, next > now {
            armed(next, now: now)
        } else {
            off(now: now)
        }
    }

    // MARK: States

    private func armed(_ next: Date, now: Date) -> some View {
        let bed = lightsOut.tonight(alarm: next, now: now)
        let warmth = bed.map { min(1, max(0, 1 - $0.at.timeIntervalSince(now) / EveningPlan.evening)) } ?? 0
        let skipped = WakeSchedules.skipped.flatMap { $0 > now ? $0 : nil }
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            header(glyph: .alarm, tone: NoopHTMLColor.night, title: String(localized: "Next alarm"),
                   trailing: String(localized: "in \(NoopAlarmText.until(next, now: now))"))
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                NoopAlarmClock(date: next, size: NoopType.title1)
                    .contentTransition(.numericText())
                Text(NoopAlarmText.day(next, now: now))
                    .noopCardFont(.sans(NoopType.subhead))
                    .foregroundStyle(NoopHTMLColor.copy)
            }
            if let bed, bed.alarm != nil {
                NoopNightAhead(awake: bed.at.timeIntervalSince(now) / next.timeIntervalSince(now))
                bedLine(bed, now: now)
            } else if let bed, EveningPlan.countdown(to: bed.at, now: now) != nil {
                // The alarm is for a later day: tonight has the usual bedtime.
                bedLine(bed, now: now)
            }
            if let skipped {
                Text("Skipping \(Self.relative(skipped, now: now)) \(AppClock.hourMinute(skipped))")
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
                    .monospacedDigit()
            }
        }
        .modifier(NoopToneCard(tone: NoopHTMLColor.night, strength: 0.12 + 0.16 * warmth, radius: Self.radius))
        .accessibilityElement(children: .combine)
    }

    /// When to sleep, and in the evening how long until then. Once it has come it says so, and stops counting.
    private func bedLine(_ bed: EveningPlan.LightsOut, now: Date) -> some View {
        let late = now >= bed.at
        let lead = late ? String(localized: "Time for bed")
            : bed.lights ? String(localized: "Lights out by \(AppClock.hourMinute(bed.at))")
            : String(localized: "Asleep by \(AppClock.hourMinute(bed.at))")
        let tail: String? = if late {
            bed.alarm.map { String(localized: "\(NoopRestRecord.duration($0.timeIntervalSince(now) / 60)) left to sleep") }
        } else if countsDown, case .left(let minutes)? = EveningPlan.countdown(to: bed.at, now: now) {
            String(localized: "in \(NoopDurationText.short(minutes: minutes))")
        } else {
            String(localized: "\(NoopRestRecord.duration(bed.needMin)) need")
        }
        return HStack(spacing: NoopSpace.xs) {
            Text(lead)
                .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(late ? NoopHTMLColor.nightLight : NoopHTMLColor.inkSoft)
            Spacer(minLength: 0)
            if let tail {
                Text(tail)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .monospacedDigit()
    }

    private func woke(_ wake: WakeSchedules.WakeRecord, stopped: Date, next: Date?, now: Date) -> some View {
        let snoozes = wake.snoozes == 0 ? String(localized: "no snooze")
            : wake.snoozes == 1 ? String(localized: "1 snooze") : String(localized: "\(wake.snoozes) snoozes")
        let place: String = switch wake.stoppedOn {
        case "strap": String(localized: "Stopped on the strap")
        case "phone": String(localized: "Stopped on the phone")
        default: String(localized: "Stopped in Aura")
        }
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            header(glyph: nil, tone: NoopHTMLColor.warm, title: String(localized: "Good morning"), trailing: nil)
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text("Up at")
                    .noopCardFont(.sans(NoopType.subhead))
                    .foregroundStyle(NoopHTMLColor.copy)
                NoopAlarmClock(date: stopped, size: NoopType.title1)
            }
            HStack(spacing: NoopSpace.xs) {
                Text("\(place) \u{00B7} \(snoozes)")
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                Spacer(minLength: 0)
                if let next {
                    Text("Next \(Self.relative(next, now: now)) \(AppClock.hourMinute(next))")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint)
                }
            }
            .monospacedDigit()
        }
        .modifier(NoopToneCard(tone: NoopHTMLColor.warm, strength: 0.16, radius: Self.radius))
        .accessibilityElement(children: .combine)
    }

    private func off(now: Date) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            header(glyph: .alarm, tone: NoopHTMLColor.faint, title: String(localized: "Alarm off"), trailing: nil)
            Text("Set one, and Aura counts your bedtime back from it.")
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            if let bed = lightsOut.tonight(alarm: nil, now: now), EveningPlan.countdown(to: bed.at, now: now) != nil {
                bedLine(bed, now: now)
            }
        }
        .modifier(NoopToneCard(tone: NoopHTMLColor.faint, strength: 0, radius: Self.radius))
        .accessibilityElement(children: .combine)
    }

    private func header(glyph: NoopCanonicalGlyphName?, tone: Color, title: String, trailing: String?) -> some View {
        HStack(spacing: NoopSpace.xs) {
            Group {
                if let glyph {
                    NoopCanonicalGlyph(name: glyph, size: 15, color: tone)
                } else {
                    Image(systemName: "sunrise.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(tone)
                }
            }
            .frame(width: 28, height: 28)
            .background(tone.opacity(0.16), in: Circle())
            Text(title)
                .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(tone)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
        }
    }

    /// The day mid-sentence: "tomorrow", "today", or the weekday name as it is.
    private static func relative(_ date: Date, now: Date) -> String {
        let cal = Calendar.current
        let day = NoopAlarmText.day(date, now: now)
        let near = cal.isDate(date, inSameDayAs: now)
            || cal.date(byAdding: .day, value: 1, to: now).map { cal.isDate(date, inSameDayAs: $0) } == true
        return near ? day.localizedLowercase : day
    }
}

// MARK: - Before bed: tomorrow's alarm

/// Bedtime is near and nothing rings for the coming wake: a card in Today's stack that opens the alarm (Today
/// cards step 4). Bedtime is learned from when the wearer's nights began, and is their usual one until then
/// (`DayCardTiming.alarm`). The card leaves once an alarm is set. Someone who never set an alarm in Aura is asked once.
enum NoopAlarmReminder {
    static let card = NoopTimedCards.Card.alarm.rawValue

    struct Due: Equatable {
        let bedAt: Date
        let window: DayCardTiming.Window
    }

    /// Trained on the nights an alarm was set, when there are enough of them.
    @MainActor static func window(repo: Repository, person: DayCardTiming.Person, shift: Int = 0) -> (window: DayCardTiming.Window, bed: Date) {
        let nights = NoopHabitClock.alarmNights, boost = NoopHabitClock.boost(card)
        return DayCardTiming.alarm(nights: person.nights.map(\.start), boost: { NoopHabitClock.onAlarmNights(boost($0), nights: nights) },
                                   person: person, shift: shift)
    }

    /// An alarm rang or was set in the last two weeks, or one is on now.
    @MainActor private static var usesAlarms: Bool {
        !NoopHabitClock.alarmNights.isEmpty || !WakeSchedules.extras.isEmpty || WakeSchedules.oneOff != nil
            || UserDefaults.standard.bool(forKey: "behavior.smartAlarmEnabled")
    }

    /// `edge`: when the card next comes or goes, so Today reads its cards again then.
    @MainActor static func due(repo: Repository, person: DayCardTiming.Person, nextAlarm: Date?) -> (due: Due?, edge: Date?) {
        let now = person.now
        guard NoopTimedCards.shared.isOn(.alarm), !NoopHabitClock.handledBeforeMidnight(card, now: now),
              usesAlarms || NoopHabitClock.offerIsDue(card, now: now),
              let shift = NoopHabitClock.shift(card, now: now) else { return (nil, nil) }
        let (window, bed) = window(repo: repo, person: person, shift: shift)
        // Something already rings before the coming night is over.
        if let nextAlarm, nextAlarm > now, nextAlarm < bed.addingTimeInterval(16 * 3600) { return (nil, nil) }
        return (window.isOpen(now) ? Due(bedAt: bed, window: window) : nil, window.edge(after: now))
    }
}

/// Tomorrow's alarm, an hour before bed, under the night sky. A tap opens the alarm.
struct NoopAlarmReminderCard: View {
    let due: NoopAlarmReminder.Due
    let onOpen: () -> Void
    let onLater: () -> Void

    var body: some View {
        NoopNoticeCard(tint: NoopHTMLColor.night, title: "Set tomorrow's alarm",
                       message: String(localized: "Bedtime is about \(AppClock.hourMinute(due.bedAt)). Set the alarm now, before you wind down."),
                       decline: "Not now", accept: "Open alarm",
                       onDecline: {
                           NoopHaptics.play(.cancel)
                           onLater()
                       },
                       onAccept: onOpen, onOpen: onOpen, card: .alarmReminder) {
            Image(systemName: "alarm.fill")
        }
        .onAppear { NoopHabitClock.offerSeen(NoopAlarmReminder.card) }
    }
}

/// The time between now and the alarm: awake first, then the night, in the night colour.
private struct NoopNightAhead: View {
    /// The share of the time left that is still awake, 0...1 (0 once bedtime has passed).
    let awake: Double

    var body: some View {
        GeometryReader { proxy in
            let split = proxy.size.width * min(1, max(0, awake))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.07))
                Capsule()
                    .fill(LinearGradient(colors: [NoopHTMLColor.night.opacity(0.55), NoopHTMLColor.night],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(6, proxy.size.width - split))
                    .offset(x: min(split, proxy.size.width - 6))
                Circle().fill(NoopHTMLColor.ink).frame(width: 6, height: 6)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// A card in one colour: the colour washes in from the top left and tints the edge. `strength` 0 is a plain card.
struct NoopToneCard: ViewModifier {
    let tone: Color
    let strength: Double
    var radius: CGFloat = 22
    /// How far a second wash has filled the card from the left, 0...1: progress you can feel from the edge.
    var fill: Double = 0
    @Environment(\.noopSkyBehind) private var skyBehind
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit
    @Environment(\.noopNeon) private var neon

    func body(content: Content) -> some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack(alignment: .leading) {
                    if let glow {
                        NoopGlowSurface(topic: glow)
                    } else {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(skyBehind ? AnyShapeStyle(LinearGradient(colors: [tone.opacity(strength), NoopHTMLColor.skyGlass], startPoint: .topLeading, endPoint: .bottomTrailing))
                                  : AnyShapeStyle(NoopThemeFade([tone.opacity(strength)], from: .topLeading, to: .bottomTrailing)))
                    }
                    if fill > 0 {
                        GeometryReader { proxy in
                            Rectangle().fill(tone.opacity(0.08))
                                .frame(width: proxy.size.width * min(1, fill))
                        }
                        .clipShape(RoundedRectangle(cornerRadius: glow == nil ? radius : neon != nil ? NoopNeonGround.radius : outline ? kit.map { CGFloat($0.card.corner) } ?? NoopOutlineSurface.radius : NoopGlowSurface.radius, style: .continuous))
                    }
                }
            }
            .noopCardRim(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(strength > 0 ? tone.opacity(min(0.35, strength + 0.1)) : NoopHTMLColor.border, lineWidth: 0.5))
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
#endif
