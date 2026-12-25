#if os(iOS)
import Foundation
import Observation
import StrandAnalytics
import UIKit
import UserNotifications
import WhoopStore

/// The wearer's medicines and the times they set, apart from supplements (`NoopStacksStore`). What was taken lives in
/// the day log, as any other entry; which entry closes which time is `MedicineDoses`' to say. Aura reminds and logs,
/// and says nothing about doses or about one that was missed.
@MainActor @Observable
final class NoopMedicinesStore {
    static let shared = NoopMedicinesStore()

    struct Item: Codable, Identifiable, Equatable {
        /// The log's item: a medicine of the catalog, or "q:" and the name the wearer typed.
        var item: String
        /// Minutes of the day.
        var times: [Int]
        /// Calendar weekdays (1 is Sunday); empty is every day.
        var weekdays: Set<Int> = []
        /// Added at this moment: earlier times are not asked about.
        var since = Date()

        var id: String { item }
        var name: String { LogCatalog.item(id: item)?.name.noopLocalized ?? String(item.dropFirst(2)) }
        var symbol: String { LogCatalog.item(id: item)?.symbol ?? "pills.fill" }
    }

    private struct Stored: Codable {
        var items: [Item] = []
        var remind = true
        var buzz = true
        var showsNames = false
        /// Dose key to the log entry a tick made.
        var ticked: [String: String] = [:]
    }

    private var stored: Stored
    var items: [Item] { stored.items }
    var remind: Bool { stored.remind }
    var buzz: Bool { stored.buzz }
    /// Whether the lock screen may name a medicine. Off until the wearer turns it on.
    var showsNames: Bool { stored.showsNames }
    /// Yesterday's doses to those a week ahead, and the taken ones with their log entries.
    private(set) var doses: [MedicineDoses.Dose] = []
    private(set) var taken: [String: String] = [:]
    /// False until the log was read once.
    private(set) var loaded = false

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var nextBuzz: Date?
    @ObservationIgnored private var buzzTask: Task<Void, Never>?
    /// What the notices were last planned from: the same again orders nothing.
    @ObservationIgnored private var planned: [String] = []
    @ObservationIgnored private var working: Set<String> = []

    private static let key = "noop.medicines.v1", buzzedKey = "noop.medicines.buzzedAt"
    /// An open dose is asked about on Today this long.
    static let askedFor: TimeInterval = 6 * 3_600
    private var bookkeeping: UserDefaults { .bookkeeping(moving: [Self.buzzedKey]) }

    private init() {
        stored = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
    }

    /// From the app's start, so a dose due while Aura is awake buzzes even when nothing else runs.
    func attach(_ model: AppModel) {
        self.model = model
        guard !items.isEmpty else { return }
        Task { await plan(repo: model.repo) }
    }

    // MARK: What the wearer set

    func set(_ item: Item, repo: Repository) {
        if let i = stored.items.firstIndex(where: { $0.id == item.id }) { stored.items[i] = item } else { stored.items.append(item) }
        SensitiveLogNames.add(LogCatalog.item(id: item.item).map { [$0.name] + $0.questions } ?? [String(item.item.dropFirst(2))])
        save(repo: repo)
    }

    /// Off the list and out of the reminders. What was logged stays in the log.
    func remove(_ id: String, repo: Repository) {
        stored.items.removeAll { $0.id == id }
        save(repo: repo)
    }

    func setRemind(_ on: Bool, repo: Repository) { stored.remind = on; save(repo: repo) }
    func setBuzz(_ on: Bool, repo: Repository) { stored.buzz = on; save(repo: repo) }
    func setShowsNames(_ on: Bool, repo: Repository) {
        stored.showsNames = on
        if !on { Task { await NoopMedicineNotices.clearDelivered { _ in true } } }
        save(repo: repo)
    }

    /// Delete my account.
    func clearAll() {
        buzzTask?.cancel()
        (stored, doses, taken, loaded, nextBuzz, planned) = (Stored(), [], [:], false, nil, [])
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func save(repo: Repository) {
        write()
        Task { await plan(repo: repo) }
    }

    private func write() {
        if let data = try? JSONEncoder().encode(stored) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    // MARK: Doses

    func item(_ dose: MedicineDoses.Dose) -> Item? { items.first { $0.id == dose.medicine } }
    func isTaken(_ dose: MedicineDoses.Dose) -> Bool { taken[dose.key] != nil }

    /// Today's doses, and last evening's while they are still asked about.
    func shown(now: Date = Date()) -> [MedicineDoses.Dose] {
        let today = Repository.localDayKey(now)
        return doses.filter { $0.day == today || ($0.day < today && isAsked($0, now: now)) }
    }

    /// The open doses whose time has come, for Today's card.
    func due(now: Date = Date()) -> [MedicineDoses.Dose] { doses.filter { isAsked($0, now: now) } }

    /// When Today's card next comes or goes.
    func nextEdge(now: Date = Date()) -> Date? {
        doses.filter { !isTaken($0) }.flatMap { [$0.at, $0.at.addingTimeInterval(Self.askedFor)] }.filter { $0 > now }.min()
    }

    private func isAsked(_ dose: MedicineDoses.Dose, now: Date) -> Bool {
        !isTaken(dose) && dose.at <= now && now.timeIntervalSince(dose.at) < Self.askedFor
    }

    private var medicines: [MedicineDoses.Medicine] {
        items.map { MedicineDoses.Medicine(id: $0.id, times: $0.times, weekdays: $0.weekdays) }
    }
    /// How many days after today have their notices set.
    private static let ahead = 7

    /// Reads the log again: an entry made in the journal, on the Timeline or by Svea closes a dose too.
    func reload(repo: Repository, now: Date = Date()) async {
        let since = Dictionary(items.map { ($0.id, $0.since) }, uniquingKeysWith: { a, _ in a })
        let all = MedicineDoses.doses(medicines, now: now, back: 1, ahead: Self.ahead, calendar: .current)
            .filter { $0.at > since[$0.medicine] ?? .distantPast }
        var logs: [MedicineDoses.Log] = []
        if !all.isEmpty {
            // Before the database is open nothing is known, and nothing may look untaken.
            guard await repo.storeHandle() != nil else { return }
            let ids = Set(items.map(\.id)), today = Repository.localDayKey(now)
            let from = Repository.localDayKey(now.addingTimeInterval(-3 * 86_400)), to = Repository.localDayKey(now.addingTimeInterval(86_400))
            logs = await repo.logEntries(from: from, to: to).compactMap { row in
                guard ids.contains(row.item), row.answer != false else { return nil }
                // An answer without a time counts from when it was given, on its own day only.
                guard let at = row.start ?? (row.day == today ? row.createdAt : nil) else { return nil }
                return .init(id: row.id, medicine: row.item, at: Date(timeIntervalSince1970: TimeInterval(at)))
            }
        }
        let closed = MedicineDoses.taken(all, ticked: stored.ticked, logs: logs)
        if doses != all { doses = all }
        if taken != closed { taken = closed }
        if !loaded { loaded = true }
    }

    /// Ticks doses off, each its own entry at this moment.
    func take(_ which: [MedicineDoses.Dose], repo: Repository, navigation: NoopNavigation?) async {
        let day = NoopCycleDay.today(repo), now = Int(Date().timeIntervalSince1970)
        for dose in which where !isTaken(dose) && working.insert(dose.key).inserted {
            let rows = await repo.addLogEntry(item: dose.medicine, day: day, start: now, answer: true)
            if let id = rows.first?.id {
                stored.ticked[dose.key] = id
                taken[dose.key] = id
            }
            working.remove(dose.key)
        }
        // Only the shown days are asked about again.
        let known = Set(doses.map(\.key))
        stored.ticked = stored.ticked.filter { known.contains($0.key) }
        write()
        navigation?.journalRevision += 1
        await plan(repo: repo)
    }

    /// A tick taken back: its entry leaves the log.
    func untake(_ dose: MedicineDoses.Dose, repo: Repository, navigation: NoopNavigation?) async {
        guard let id = taken[dose.key], working.insert(dose.key).inserted else { return }
        defer { working.remove(dose.key) }
        let from = Repository.localDayKey(Date().addingTimeInterval(-3 * 86_400))
        if let row = await repo.logEntries(from: from, to: Repository.localDayKey(Date().addingTimeInterval(86_400))).first(where: { $0.id == id }) {
            _ = await repo.deleteLogEntry(row)
        }
        stored.ticked[dose.key] = nil
        write()
        navigation?.journalRevision += 1
        await plan(repo: repo)
    }

    // MARK: Reminders

    /// Reads the log, sets the coming week's notices and arms the strap's buzz.
    func plan(repo: Repository) async {
        await reload(repo: repo)
        guard loaded else { return }
        let now = Date(), done = Set(taken.keys)
        let groups = remind ? MedicineDoses.coming(doses, taken: done, now: now) : []
        let end = remind ? MedicineDoses.ends(medicines, now: now, ahead: Self.ahead, calendar: .current) : nil
        let sign = ["\(showsNames)", end.map { "\($0.timeIntervalSince1970)" } ?? ""] + groups.flatMap { $0.map(\.key) } + items.map(\.name)
        if sign != planned {
            planned = sign
            let open = Set(doses.filter { remind && !done.contains($0.key) }.map(\.moment))
            NoopMedicineNotices.schedule(groups, end: end, open: open, names: { self.names($0) })
            await NoticeDesk.shared.settle()
        }
        let open = Set(doses.filter { !done.contains($0.key) }.map(\.moment))
        await NoopMedicineNotices.clearDelivered { !open.contains($0) }
        armBuzz(now: now)
    }

    /// The names for a notice, or nil while the lock screen may not show them.
    private func names(_ group: [MedicineDoses.Dose]) -> String? {
        showsNames ? group.compactMap { item($0)?.name }.formatted(.list(type: .and)) : nil
    }

    /// A button on a notice. `moment` is the notice's day and time.
    func answer(_ moment: String, tookIt: Bool, repo: Repository) async {
        await reload(repo: repo)
        let group = doses.filter { $0.moment == moment && !isTaken($0) }
        guard !group.isEmpty else { return }
        if tookIt {
            await take(group, repo: repo, navigation: nil)
        } else {
            NoopMedicineNotices.later(group, names: names(group))
            await NoticeDesk.shared.settle()
        }
    }

    // MARK: The strap

    private func armBuzz(now: Date) {
        buzzTask?.cancel()
        nextBuzz = nil
        guard remind, buzz else { return }
        let last = bookkeeping.object(forKey: Self.buzzedKey) as? Date ?? .distantPast
        nextBuzz = doses.filter { !isTaken($0) && $0.at > last && now.timeIntervalSince($0.at) <= MedicineDoses.buzzLateBy }.map(\.at).min()
        guard let nextBuzz else { return }
        // While Aura is open this wakes on time. With the phone locked, the strap's next heartbeat does (`heartbeat`).
        buzzTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, nextBuzz.timeIntervalSinceNow) + 0.5))
            if !Task.isCancelled { self?.heartbeat() }
        }
    }

    /// Connected and truly paired: a buzz sent otherwise is lost without a word.
    private var strapListens: Bool { model.map { $0.live.connected && $0.live.encryptedBond } ?? false }

    /// On every heart rate that arrives, so it only compares two dates until a dose is due.
    func heartbeat(now: Date = Date()) {
        guard let due = nextBuzz, now >= due, let model else { return }
        let fitbit = FitbitAlarm.buzzes(strapBuzzes: false)
        // Not on the wrist's link now: tried again with each heartbeat until it is too late to mean anything.
        guard strapListens || fitbit || now.timeIntervalSince(due) > MedicineDoses.buzzLateBy else { return }
        nextBuzz = nil
        Task {
            // Taken a moment ago somewhere else: no buzz.
            await reload(repo: model.repo)
            let last = bookkeeping.object(forKey: Self.buzzedKey) as? Date
            if MedicineDoses.buzzes(doses, taken: Set(taken.keys), last: last, now: now) {
                bookkeeping.set(now, forKey: Self.buzzedKey)
                if strapListens { model.buzz(loops: 3) } else if fitbit { FitbitAirLink.shared.buzz() }
            }
            armBuzz(now: Date())
        }
    }
}

/// The notices: one for each time, however many medicines it has.
enum NoopMedicineNotices {
    static let category = "noop.medicine"
    private static let tookAction = "noop.medicine.took", laterAction = "noop.medicine.later"
    private static let prefix = "noop.medicine-", laterSuffix = "-later", endId = prefix + "end"

    static var actionCategory: UNNotificationCategory {
        UNNotificationCategory(identifier: category,
                               actions: [
                                   UNNotificationAction(identifier: tookAction, title: String(localized: "I took it"), options: []),
                                   UNNotificationAction(identifier: laterAction, title: String(localized: "In 10 min"), options: []),
                               ],
                               intentIdentifiers: [], options: [])
    }

    /// `open` are the times with something left to take: a notice asked for with In 10 min stays only for those.
    /// `end` is the first time past the planned days: there, or earlier if iOS has no place for them all, one last
    /// notice says that the reminders pause. Each new plan moves it on.
    @MainActor static func schedule(_ groups: [[MedicineDoses.Dose]], end: Date?, open: Set<String>, names: ([MedicineDoses.Dose]) -> String?) {
        let desk = NoticeDesk.shared
        let wanted = Set(groups.compactMap { $0.first.map { prefix + $0.moment } } + open.map { prefix + $0 + laterSuffix } + (end == nil ? [] : [endId]))
        desk.remove(desk.ids(prefix: prefix).filter { !wanted.contains($0) })
        for group in groups {
            guard let first = group.first else { continue }
            desk.add(request(first, names: names(group), at: first.at, id: prefix + first.moment), at: first.at, .wearer)
        }
        // One already shown is no longer true.
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [endId])
        guard let end else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Medicine reminders are paused")
        content.body = String(localized: "They start again when you open Aura.")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.opens("medicines")
        desk.add(UNNotificationRequest(identifier: endId, content: content, trigger: trigger(at: end)), at: end,
                 .init(wearerSet: true, closes: prefix))
    }

    static func later(_ group: [MedicineDoses.Dose], names: String?) {
        guard let first = group.first else { return }
        let at = Date().addingTimeInterval(10 * 60)
        NoticeDesk.shared.add(request(first, names: names, at: at, id: prefix + first.moment + laterSuffix), at: at, .wearer)
    }

    private static func request(_ dose: MedicineDoses.Dose, names: String?, at: Date, id: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = names ?? String(localized: "Time for your medicine")
        content.body = String(localized: "Planned for \(dose.at.formatted(date: .omitted, time: .shortened))")
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.categoryIdentifier = category
        content.userInfo = ["medicineTime": dose.moment]
        content.opens("medicines")
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger(at: at))
    }

    private static func trigger(at: Date) -> UNCalendarNotificationTrigger {
        UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at),
                                      repeats: false)
    }

    /// Takes notices off the lock screen once their time has nothing left to take.
    static func clearDelivered(where gone: @Sendable (String) -> Bool) async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications().filter {
            guard let moment = $0.request.content.userInfo["medicineTime"] as? String else { return false }
            return gone(moment)
        }.map(\.request.identifier)
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    /// A button on a notice. True when it was one; `completion` runs once the log has it, as iOS may stop the app
    /// right after.
    static func handle(_ response: UNNotificationResponse, completion: @escaping @Sendable () -> Void) -> Bool {
        let content = response.notification.request.content
        guard content.categoryIdentifier == category, let moment = content.userInfo["medicineTime"] as? String else { return false }
        let took = response.actionIdentifier == tookAction
        guard took || response.actionIdentifier == laterAction else { return false }
        Task { @MainActor in
            // iOS may have just launched the app to run this; give the model a moment to appear.
            var model = AppModel.shared
            for _ in 0..<40 where model == nil {
                try? await Task.sleep(for: .milliseconds(200))
                model = AppModel.shared
            }
            if let model { await NoopMedicinesStore.shared.answer(moment, tookIt: took, repo: model.repo) }
            completion()
        }
        return true
    }
}
#endif
