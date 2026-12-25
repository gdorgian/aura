import Foundation
import Observation
import StrandAnalytics
import UserNotifications

// MARK: - Day planner
//
// What the wearer means to do, on the same Timeline as what they did. A plan has a time and a length (or
// sits on the day with no time), can repeat, and can nudge before it starts, as it starts and as it ends.
// Ticking a plan that names a catalog item logs that item for its time, so it counts like any entry.

struct NoopPlan: Codable, Identifiable, Equatable, Sendable {
    enum Repeat: String, Codable, CaseIterable, Sendable {
        case once, daily, weekdays, weekly
    }

    var id = UUID()
    var title: String
    /// A catalog id (`sauna`, `meal`…) for its icon and colour, and so ticking it logs it. Nil for a plain task.
    var item: String?
    /// The icon, kept for what is not in the catalog (a sport, a task).
    var symbol: String?
    /// The first day, "yyyy-MM-dd".
    var day: String
    /// Minutes past midnight; nil keeps it on the day with no time.
    var minute: Int?
    /// Nil for a moment.
    var length: Int?
    var repeats = Repeat.once
    /// Minutes before the start to nudge; 0 is "as it starts". `NoopPlan.atEnd` nudges as it ends.
    var alerts: [Int] = [0]
    /// Days ticked off.
    var doneDays: [String] = []
    /// Days left out of a repeat.
    var skippedDays: [String] = []
    /// The entry ticking it wrote, per day, so an undo can take it back.
    var logged: [String: String] = [:]

    static let atEnd = -1

    func occurs(on key: String) -> Bool {
        guard key >= day, !skippedDays.contains(key) else { return false }
        switch repeats {
        case .once: return key == day
        case .daily: return true
        case .weekdays:
            guard let date = NoopPlan.date(key) else { return false }
            return !Calendar.current.isDateInWeekend(date)
        case .weekly:
            guard let date = NoopPlan.date(key), let first = NoopPlan.date(day) else { return false }
            return Calendar.current.component(.weekday, from: date) == Calendar.current.component(.weekday, from: first)
        }
    }

    func isDone(on key: String) -> Bool { doneDays.contains(key) }

    /// One day of a repeat changed on its own: the repeat leaves that day out, and `next` becomes a one-off on it.
    /// The day's tick and the entry it wrote go with it, so nothing is logged twice.
    func changing(_ key: String, to next: NoopPlan) -> (rest: NoopPlan, day: NoopPlan) {
        var rest = self
        rest.skippedDays.append(key)
        rest.doneDays.removeAll { $0 == key }
        rest.logged[key] = nil
        var one = next
        one.id = UUID()
        one.day = key
        one.repeats = .once
        one.skippedDays = []
        one.doneDays = isDone(on: key) ? [key] : []
        one.logged = logged.filter { $0.key == key }
        return (rest, one)
    }

    /// Unix seconds of the start on a day, or nil with no time.
    func start(on key: String) -> Int? {
        guard let minute, let date = NoopPlan.date(key) else { return nil }
        return Int(date.timeIntervalSince1970) + minute * 60
    }

    func end(on key: String) -> Int? {
        guard let from = start(on: key) else { return nil }
        return from + (length ?? 0) * 60
    }

    static func date(_ key: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }

    static func key(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}

@MainActor
@Observable
final class NoopPlanStore {
    static let shared = NoopPlanStore()
    private static let key = "noop.plans"

    private(set) var plans: [NoopPlan] = []

    private init() { plans = Self.load() }

    /// Alerts are set a week ahead; each return to Aura rolls the week on, so a repeat never runs dry.
    func roll() {
        if !plans.isEmpty { NoopPlanAlerts.reschedule(plans) }
    }

    private static func load() -> [NoopPlan] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([NoopPlan].self, from: data) else { return [] }
        return list
    }

    private func save(then: @escaping @Sendable () -> Void = {}) {
        UserDefaults.standard.set(try? JSONEncoder().encode(plans), forKey: Self.key)
        NoopPlanAlerts.reschedule(plans, then: then)
    }

    /// Delete my account: every plan and its pending notices.
    func clearAll() {
        plans = []
        save()
    }

    /// The plans on a day, timed ones by their start, then the ones with no time.
    func plans(on key: String) -> [NoopPlan] {
        plans.filter { $0.occurs(on: key) }
            .sorted { ($0.minute ?? 2000, $0.title) < ($1.minute ?? 2000, $1.title) }
    }

    func upsert(_ plan: NoopPlan) {
        if let at = plans.firstIndex(where: { $0.id == plan.id }) { plans[at] = plan } else { plans.append(plan) }
        save()
    }

    /// Changes one day of a repeat and leaves the others as they are. Returns the plan now on that day.
    func change(_ id: UUID, on key: String, to next: NoopPlan) -> NoopPlan? {
        guard let at = plans.firstIndex(where: { $0.id == id }), plans[at].occurs(on: key) else { return nil }
        let split = plans[at].changing(key, to: next)
        plans[at] = split.rest
        plans.append(split.day)
        save()
        return split.day
    }

    func remove(_ id: UUID) {
        plans.removeAll { $0.id == id }
        save()
    }

    /// Leaves one day out of a repeat; a one-off goes altogether.
    func skip(_ id: UUID, on key: String) {
        guard let at = plans.firstIndex(where: { $0.id == id }) else { return }
        if plans[at].repeats == .once { plans.remove(at: at) } else { plans[at].skippedDays.append(key) }
        save()
    }

    /// `then` runs once the day's notices are set to match.
    func setDone(_ id: UUID, on key: String, _ done: Bool, then: @escaping @Sendable () -> Void = {}) {
        guard let at = plans.firstIndex(where: { $0.id == id }) else { return then() }
        plans[at].doneDays.removeAll { $0 == key }
        if done { plans[at].doneDays.append(key) } else { plans[at].logged[key] = nil }
        save(then: then)
    }

    private func recordLogged(_ id: UUID, on key: String, entry: String) {
        guard let at = plans.firstIndex(where: { $0.id == id }) else { return }
        plans[at].logged[key] = entry
        UserDefaults.standard.set(try? JSONEncoder().encode(plans), forKey: Self.key)
    }

    /// Entries being written, so a notice and an open Timeline never write the same one twice.
    private var logging: Set<String> = []

    /// Writes the entry of each plan ticked on a day that names something to log and has none yet.
    func logTicked(on key: String, repo: Repository) async {
        for plan in plans(on: key) where plan.isDone(on: key) && plan.logs && plan.logged[key] == nil {
            guard let item = plan.item, logging.insert("\(plan.id)-\(key)").inserted else { continue }
            defer { logging.remove("\(plan.id)-\(key)") }
            // Another reload may have written it since this list was read.
            guard plans.first(where: { $0.id == plan.id })?.logged[key] == nil else { continue }
            let isWater = item == "water"
            let cup = UserDefaults.standard.object(forKey: NoopLogPrefs.cupKey) as? Int ?? 250
            let made = await repo.addLogEntry(item: item, day: key, start: plan.start(on: key), end: plan.length == nil ? nil : plan.end(on: key),
                                              amount: isWater ? Double(cup) : nil, unit: isWater ? "ml" : nil, source: .sheet)
            guard let row = made.first else { continue }
            if plans.first(where: { $0.id == plan.id })?.isDone(on: key) == true {
                recordLogged(plan.id, on: key, entry: row.id)
            } else {
                // Unticked while it was being written.
                await repo.deleteLogEntry(row)
            }
        }
    }

    /// Done, from a notice: ticked, the rest of its notices for that day dropped, and its entry written.
    func finishFromNotice(_ id: UUID, on key: String) async {
        guard let plan = plans.first(where: { $0.id == id }), !plan.isDone(on: key) else { return }
        await withCheckedContinuation { set in setDone(id, on: key, true) { set.resume() } }
        guard plan.logs else { return }
        // iOS may have just launched the app to run this; give the model a moment to appear. Without it, the day's
        // Timeline writes the entry when it opens.
        for _ in 0..<40 where AppModel.shared == nil { try? await Task.sleep(for: .milliseconds(200)) }
        if let repo = AppModel.shared?.repo { await logTicked(on: key, repo: repo) }
    }
}

// MARK: - Alerts

enum NoopPlanAlerts {
    static let category = "noop.plan"
    static let doneAction = "noop.plan.done"
    static let laterAction = "noop.plan.later"
    private static let prefix = "plan-"
    private static let laterSuffix = "-later"

    static var actionCategory: UNNotificationCategory {
        UNNotificationCategory(identifier: category,
                               actions: [
                                   UNNotificationAction(identifier: doneAction, title: String(localized: "Done"), options: []),
                                   UNNotificationAction(identifier: laterAction, title: String(localized: "In 10 min"), options: []),
                               ],
                               intentIdentifiers: [], options: [])
    }

    /// The pending notices a fresh week replaces. One asked for with In 10 min stays while its plan is still to do.
    static func replaced(_ pending: [String], plans: [NoopPlan]) -> [String] {
        pending.filter { id in
            guard id.hasPrefix(prefix) else { return false }
            guard id.hasSuffix(laterSuffix) else { return true }
            let body = id.dropFirst(prefix.count).dropLast(laterSuffix.count)
            let key = String(body.suffix(10))
            return !plans.contains { body.hasPrefix($0.id.uuidString) && $0.minute != nil && $0.occurs(on: key) && !$0.isDone(on: key) }
        }
    }

    /// Every alert for the coming week, replacing what was set before.
    static func reschedule(_ plans: [NoopPlan], now: Date = Date(), then: @escaping @Sendable () -> Void = {}) {
        let desk = NoticeDesk.shared
        UNUserNotificationCenter.current().getPendingNotificationRequests { pending in
            // The desk's own, and any an earlier version gave iOS directly.
            desk.remove(replaced(Array(Set(pending.map(\.identifier)).union(desk.ids(prefix: prefix))), plans: plans))
            var requests: [UNNotificationRequest] = []
            for offset in 0..<7 {
                guard let date = Calendar.current.date(byAdding: .day, value: offset, to: now) else { continue }
                let key = NoopPlan.key(date)
                for plan in plans where plan.occurs(on: key) && !plan.isDone(on: key) {
                    guard let start = plan.start(on: key) else { continue }
                    for alert in plan.alerts {
                        let fire = alert == NoopPlan.atEnd ? (plan.end(on: key) ?? start) : start - alert * 60
                        guard fire > Int(now.timeIntervalSince1970) else { continue }
                        requests.append(request(plan, key: key, alert: alert, at: Date(timeIntervalSince1970: TimeInterval(fire))))
                    }
                }
            }
            for request in requests.sorted(by: { fireDate($0) < fireDate($1) }).prefix(NoticePlanner.places) {
                desk.add(request, at: fireDate(request), .wearer)
            }
            Task {
                await desk.settle()
                then()
            }
        }
    }

    /// In 10 min, from a notice.
    private static func remindLater(_ plan: NoopPlan, on key: String) async {
        guard let start = plan.start(on: key), let end = plan.end(on: key) else { return }
        let at = Date().addingTimeInterval(10 * 60)
        let later = request(plan, key: key, body: laterBody(start: start, end: end, at: Int(at.timeIntervalSince1970)),
                            at: at, id: "\(prefix)\(plan.id)-\(key)\(laterSuffix)")
        NoticeDesk.shared.add(later, at: at, .wearer)
        await NoticeDesk.shared.settle()
    }

    /// What the later notice says at `at`: still to come, under way, or past its time.
    static func laterBody(start: Int, end: Int, at: Int) -> String {
        if at < start { return String(localized: "In \(max(1, (start - at) / 60)) min, at \(clock(start))") }
        return at < end ? String(localized: "Now, until \(clock(end))") : String(localized: "Planned for \(clock(start))")
    }

    private static func clock(_ ts: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(ts)).formatted(date: .omitted, time: .shortened)
    }

    private static func fireDate(_ request: UNNotificationRequest) -> Date {
        (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? .distantFuture
    }

    private static func request(_ plan: NoopPlan, key: String, alert: Int, at date: Date) -> UNNotificationRequest {
        let start = plan.start(on: key) ?? Int(date.timeIntervalSince1970)
        let body: String
        if alert == NoopPlan.atEnd {
            body = String(localized: "Time's up. Tick it off when it's done.")
        } else if alert == 0 {
            body = plan.length.map { String(localized: "Now, until \(clock(start + $0 * 60))") } ?? String(localized: "Now")
        } else {
            body = String(localized: "In \(alert) min, at \(clock(start))")
        }
        return request(plan, key: key, body: body, at: date, id: "\(prefix)\(plan.id)-\(key)-\(alert)")
    }

    private static func request(_ plan: NoopPlan, key: String, body: String, at date: Date, id: String) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = ["plan": plan.id.uuidString, "day": key]
        content.opens("journal")
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }

    /// A button on a plan's notice. True when it was one; `completion` runs once it is done, as iOS may stop the app
    /// right after.
    static func handle(_ response: UNNotificationResponse, completion: @escaping @Sendable () -> Void) -> Bool {
        let info = response.notification.request.content.userInfo
        guard response.notification.request.content.categoryIdentifier == category,
              let raw = info["plan"] as? String, let id = UUID(uuidString: raw), let key = info["day"] as? String else { return false }
        let done = response.actionIdentifier == doneAction
        guard done || response.actionIdentifier == laterAction else { return false }
        Task { @MainActor in
            if done {
                await NoopPlanStore.shared.finishFromNotice(id, on: key)
            } else if let plan = NoopPlanStore.shared.plans.first(where: { $0.id == id }) {
                await remindLater(plan, on: key)
            }
            completion()
        }
        return true
    }

    /// Asked once, the first time a plan wants to nudge.
    static func askIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }
}
