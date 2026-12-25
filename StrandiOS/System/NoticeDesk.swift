#if os(iOS)
import Foundation
import StrandAnalytics
import UserNotifications

/// The one place that decides which notices iOS holds (`NoticePlanner`). Plans, stacks, Sober, jet lag, medicines and
/// Aura's own suggestions hand theirs here; what does not fit is kept in a file and goes to iOS when a place is free.
/// Replanned at each change, and whenever Aura opens or wakes (`AuraNotices.refresh`).
///
/// The alarm, the timers, water, fasting and the strap's warnings still go to iOS directly, as they must not wait for
/// anything. Their places are counted from what iOS lists, and `spare` are left for the next ones.
///
/// Called from any thread: the lock covers the list and every order to iOS, so a notice taken back can never be set
/// again by a plan already under way.
final class NoticeDesk: @unchecked Sendable {
    static let shared = NoticeDesk()

    /// How a notice is treated: a time the wearer set, or a suggestion of Aura's.
    struct Terms {
        var wearerSet = false
        var rank = 0
        /// For how long after its time it still says something true.
        var usefulFor: TimeInterval = 0
        var mayComeEarlier: TimeInterval = 0
        var keepsOwnQuiet = false
        /// Ends the notices whose ids start with this (`NoticePlanner.Notice.closes`).
        var closes: String?

        static let wearer = Terms(wearerSet: true)
        static func suggestion(rank: Int, usefulFor: TimeInterval, mayComeEarlier: TimeInterval = 0,
                               keepsOwnQuiet: Bool = false) -> Terms {
            Terms(rank: rank, usefulFor: usefulFor, mayComeEarlier: mayComeEarlier, keepsOwnQuiet: keepsOwnQuiet)
        }
    }

    private struct Entry: Codable {
        var notice: Notice
        /// The whole `UNNotificationRequest`, archived.
        var request: Data
        /// When iOS was last told to show it, or nil while it waits here.
        var placed: Date?

        struct Notice: Codable {
            var id: String, at: Date, wearerSet: Bool, rank: Int, usefulUntil: Date, early: TimeInterval, ownQuiet: Bool
            var closes: String?
        }
    }
    private struct Saved: Codable {
        var entries: [String: Entry] = [:]
        /// When suggestions went out, for today's share.
        var sent: [Date] = []
    }

    /// Places kept free for notices that go to iOS directly between two plans.
    private static let spare = 6

    private let lock = NSLock()
    private var saved: Saved
    private var changed = false
    private var needsPlan = false
    private var planning: Task<Void, Never>?
    private var lastWaiting: [String: NoticePlanner.Wait] = [:]
    private let center = UNUserNotificationCenter.current()

    private init() {
        saved = (try? Data(contentsOf: Self.file)).flatMap { try? PropertyListDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    private static let file: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appending(path: "notice-desk.plist")
    }()

    // MARK: What the rest of Aura asks for

    /// Sets `request` for `at`, in place of one with the same id. Its own trigger is kept when it goes by the clock, so
    /// its hour stays the wearer's in another zone.
    func add(_ request: UNNotificationRequest, at: Date, _ terms: Terms, now: Date = Date()) {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: request, requiringSecureCoding: true) else { return }
        lock.withLock {
            retire(request.identifier, now: now)
            let notice = Entry.Notice(id: request.identifier, at: at, wearerSet: terms.wearerSet, rank: terms.rank,
                                      usefulUntil: at.addingTimeInterval(terms.usefulFor), early: terms.mayComeEarlier,
                                      ownQuiet: terms.keepsOwnQuiet, closes: terms.closes)
            saved.entries[request.identifier] = Entry(notice: notice, request: data, placed: nil)
            changed = true
        }
        plan()
    }

    /// Takes notices back, waiting or already with iOS. `keepingMoved`: one whose asked time has passed and that was
    /// moved on (the gap, quiet hours) is still to come, and stays; for a caller about to set the same ones again.
    func remove(_ ids: [String], keepingMoved: Bool = false, now: Date = Date()) {
        lock.withLock {
            let gone = ids.filter { id in
                guard keepingMoved, let e = saved.entries[id] else { return true }
                return !(e.notice.at <= now && (e.placed ?? .distantPast) > now)
            }
            for id in gone { retire(id, now: now) }
            center.removePendingNotificationRequests(withIdentifiers: gone)
        }
        plan()
    }

    /// The ids it holds, waiting ones too.
    func ids(prefix: String) -> [String] {
        lock.withLock { saved.entries.keys.filter { $0.hasPrefix(prefix) } }
    }

    /// Plans again and returns once iOS has its orders: before iOS may stop the app.
    func settle() async {
        plan()
        if let running = lock.withLock({ planning }) { await running.value }
    }

    /// Delete my account: nothing held, and no file.
    func clear() {
        lock.withLock {
            saved = Saved()
            changed = false
            lastWaiting = [:]
            try? FileManager.default.removeItem(at: Self.file)
        }
    }

    // MARK: Planning

    /// One plan at a time; changes that come during one are planned after it.
    private func plan() {
        lock.withLock {
            needsPlan = true
            guard planning == nil else { return }
            planning = Task { await self.run() }
        }
    }

    private func run() async {
        while lock.withLock({ () -> Bool in
            if !needsPlan { planning = nil }
            defer { needsPlan = false }
            return needsPlan
        }) {
            let pending = await center.pendingNotificationRequests()
            let line = lock.withLock { order(pending, now: Date()) }
            if let line { await MainActor.run { AppModel.shared?.live.append(log: line) } }
        }
    }

    /// Works out the plan and tells iOS the difference. Under the lock. Returns a line for the log when what waits changed.
    private func order(_ pending: [UNNotificationRequest], now: Date) -> String? {
        // Gone out, or its moment passed while it waited.
        for (id, e) in saved.entries where (e.placed.map { $0 <= now } ?? false) || (e.placed == nil && e.notice.usefulUntil < now) {
            retire(id, now: now)
        }
        let day = Calendar.current.startOfDay(for: now)
        let recent = saved.sent.filter { $0 >= day }
        if recent.count != saved.sent.count { saved.sent = recent; changed = true }

        let listed = Set(pending.map(\.identifier))
        let direct = pending.filter { saved.entries[$0.identifier] == nil }
        // Only a clock trigger tells its true moment; the others count their time from when they are asked.
        func moment(_ r: UNNotificationRequest) -> Date? { (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() }
        var requests: [String: UNNotificationRequest] = [:]
        var notices: [NoticePlanner.Notice] = []
        for (id, e) in saved.entries {
            guard let request = try? NSKeyedUnarchiver.unarchivedObject(ofClass: UNNotificationRequest.self, from: e.request) else {
                saved.entries[id] = nil
                changed = true
                continue
            }
            requests[id] = request
            let at = e.notice.wearerSet ? moment(request) ?? e.notice.at : e.notice.at
            notices.append(.init(id: id, at: at, wearerSet: e.notice.wearerSet, rank: e.notice.rank,
                                 usefulUntil: e.notice.usefulUntil, mayComeEarlier: e.notice.early,
                                 keepsOwnQuiet: e.notice.ownQuiet, closes: e.notice.closes))
        }
        let plan = NoticePlanner.plan(notices, now: now,
                                      limit: max(0, NoticePlanner.places - direct.count - Self.spare),
                                      others: direct.compactMap(moment), sent: saved.sent,
                                      quiet: JetLagTrips.quietHours().map { .init(start: $0.startMinute, end: $0.endMinute) })

        // Places are given back first, so iOS is never over its count.
        let back = saved.entries.filter { $0.value.placed != nil && plan.times[$0.key] == nil }.map(\.key)
        if !back.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: back)
            for id in back { saved.entries[id]?.placed = nil }
            changed = true
        }
        for (id, t) in plan.times {
            guard let entry = saved.entries[id], let request = requests[id] else { continue }
            if let placed = entry.placed, abs(placed.timeIntervalSince(t)) < 1, listed.contains(id) { continue }
            let clock = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: t)
            // The closing one may come sooner than asked, by the clock as the ones it ends.
            let trigger: UNNotificationTrigger? = entry.notice.closes != nil
                ? UNCalendarNotificationTrigger(dateMatching: clock, repeats: false)
                : entry.notice.wearerSet && request.trigger is UNCalendarNotificationTrigger ? request.trigger
                : t.timeIntervalSince(now) <= 1 ? nil : UNTimeIntervalNotificationTrigger(timeInterval: t.timeIntervalSince(now), repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: request.content, trigger: trigger))
            saved.entries[id]?.placed = t
            changed = true
        }
        if changed, let data = try? PropertyListEncoder().encode(saved) {
            // Readable in the background after the first unlock, as the record is.
            try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            changed = false
        }
        guard plan.waiting != lastWaiting else { return nil }
        lastWaiting = plan.waiting
        let counts = Dictionary(grouping: plan.waiting.values, by: \.rawValue).mapValues(\.count)
        return "Notices: \(plan.times.count) with iOS, waiting for a place \(counts["place"] ?? 0), "
            + "for a day with room \(counts["day"] ?? 0), too late to be true \(counts["late"] ?? 0)"
    }

    /// Drops one; a suggestion that has gone out keeps its mark in today's share. Under the lock.
    private func retire(_ id: String, now: Date) {
        guard let e = saved.entries.removeValue(forKey: id) else { return }
        changed = true
        if !e.notice.wearerSet, let placed = e.placed, placed <= now { saved.sent.append(placed) }
    }
}
#endif
