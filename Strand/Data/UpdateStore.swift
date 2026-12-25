import Foundation
import Observation

// MARK: - UpdateItem
//
// One entry in the "Updates inbox" — the bell in the Today header collects these. An item is either
// purely informational (a What's New note, a "new data" reading) or actionable (a deep link to a
// screen, or a dismissed Today card the user can restore). Everything stays on-device; nothing here
// is medical, identifying, or a verdict — just a calm log of what's new in the app and the data.

struct UpdateItem: Identifiable, Codable, Equatable {
    /// The flavour of update — the fine-grained icon within a `Category`.
    enum Kind: String, Codable {
        case dismissedCard   // a Today info-card the user swiped into the inbox (restorable)
        case whatsNew        // a release note (seeded from AppChangelog on first run after an update)
        case reading         // new data arrived (e.g. "N days backfilled") — links to Trends
        case strapAlert      // a strap-side heads-up (low battery, sync) — informational
        /// A NEWER RELEASE exists that this install does not have (#1659). Deliberately not `.whatsNew`:
        /// that one means "here is what you just got", this one means "here is what you have not got yet",
        /// and giving them the same row would make the bell ambiguous at the moment it matters most.
        case newVersion

        /// The category used when decoding a row written before categories existed.
        var defaultCategory: Category {
            switch self {
            case .dismissedCard, .strapAlert: return .statusReminder
            case .whatsNew, .reading, .newVersion: return .informative
            }
        }
    }

    /// What kind of attention an item wants. This drives actions, retention, and layout.
    enum Category: String, Codable {
        case actionable
        case informative
        case statusReminder
    }

    enum Priority: String, Codable {
        case low, normal, high
    }

    let id: UUID
    var kind: Kind
    var title: String
    var message: String
    var date: Date
    var read: Bool
    /// Optional route key the inbox can navigate to when tapped (nil = purely informational). Matches a
    /// `NavRouter.Destination.rawValue` (e.g. "trends", "labBook"); unknown keys just dismiss the sheet.
    var deepLink: String?
    /// For `.dismissedCard` only: the Today card id to restore (the `@AppStorage` dismissed-flag key's
    /// stable suffix). Tapping "Restore to Today" in the inbox flips that flag back so the card reappears.
    var restorePayload: String?
    var category: Category
    var priority: Priority
    var expiresAt: Date?
    /// A finding stays in the overview's "Earlier" list until this date, after it expires from Today.
    var keptUntil: Date?
    var alertKey: String?
    var actionRequired: Bool
    var planProposalId: UUID?
    var showOnToday: Bool

    init(id: UUID = UUID(), kind: Kind, title: String, message: String,
         date: Date = Date(), read: Bool = false,
         deepLink: String? = nil, restorePayload: String? = nil,
         category: Category? = nil, priority: Priority = .normal,
         expiresAt: Date? = nil, keptUntil: Date? = nil, alertKey: String? = nil, actionRequired: Bool = false,
         planProposalId: UUID? = nil, showOnToday: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.message = message
        self.date = date
        self.read = read
        self.deepLink = deepLink
        self.restorePayload = restorePayload
        self.category = category ?? kind.defaultCategory
        self.priority = priority
        self.expiresAt = expiresAt
        self.keptUntil = keptUntil
        self.alertKey = alertKey
        self.actionRequired = actionRequired
        self.planProposalId = planProposalId
        self.showOnToday = showOnToday
    }

    /// Rows persisted by older versions have none of the richer inbox fields. Decode those rows using
    /// defaults rather than discarding the entire on-device inbox during an upgrade.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        title = try c.decode(String.self, forKey: .title)
        message = try c.decode(String.self, forKey: .message)
        date = try c.decode(Date.self, forKey: .date)
        read = try c.decode(Bool.self, forKey: .read)
        deepLink = try c.decodeIfPresent(String.self, forKey: .deepLink)
        restorePayload = try c.decodeIfPresent(String.self, forKey: .restorePayload)
        category = try c.decodeIfPresent(Category.self, forKey: .category) ?? kind.defaultCategory
        priority = try c.decodeIfPresent(Priority.self, forKey: .priority) ?? .normal
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        keptUntil = try c.decodeIfPresent(Date.self, forKey: .keptUntil)
        alertKey = try c.decodeIfPresent(String.self, forKey: .alertKey)
        actionRequired = try c.decodeIfPresent(Bool.self, forKey: .actionRequired) ?? false
        planProposalId = try c.decodeIfPresent(UUID.self, forKey: .planProposalId)
        showOnToday = try c.decodeIfPresent(Bool.self, forKey: .showOnToday) ?? false
    }
}

// MARK: - UpdateStore
//
// The bell's backing store: a single-user, on-device inbox of `UpdateItem`s persisted as JSON in
// UserDefaults — the same lightweight stored-property-with-`didSet` persistence ProfileStore/BehaviorStore
// use, just over an array instead of scalars (Codable round-trips the whole list under one key on every
// mutation). A shared singleton like the other stores so any surface (Today cards, the import path) can
// `UpdateStore.shared.post(...)` without threading an instance through.
//
// First-run seeding: posts the current What's New (AppChangelog.releases.first) once, tracking
// `lastSeededVersion` so the same version is never double-posted across launches.
@MainActor
@Observable
final class UpdateStore {

    /// The app-wide instance (injected with `.environment` at both app roots, alongside the other
    /// stores). A singleton so non-View code (an import-complete path) can post to the SAME inbox the UI
    /// observes.
    static let shared = UpdateStore()

    /// Newest-first is computed at read time (`sortedItems`); the stored array preserves insertion order.
    private(set) var items: [UpdateItem] {
        didSet { persist() }
    }

    /// A restore signal TodayView observes: set to a card id when "Restore to Today" is tapped, so the
    /// Today screen (which owns the `@AppStorage` dismissed flags) can flip the matching flag back to
    /// false. Cleared by the observer once handled. (The inbox also clears the flag directly via the
    /// shared key, so this is belt-and-braces for an already-mounted Today.)
    var restoreRequest: String?

    private let d = UserDefaults.standard
    private enum K {
        static let items = "updates.items"
        static let lastSeededVersion = "updates.lastSeededWhatsNewVersion"
    }

    /// Inbox guard-rails (#521). Informational items (`.reading`/`.whatsNew`) are posted by background
    /// recompute ticks, so without a cap + dedup the list grows unbounded and re-posts the same row on a
    /// loop. We collapse an identical informational post (same kind + deepLink) landing within
    /// `dedupWindow` into the existing row (just refresh its date) instead of appending, and we evict the
    /// oldest informational rows beyond `maxItems`. Actionable rows (`.dismissedCard`, `.strapAlert`) are
    /// never auto-evicted — the user owns those.
    private static let maxItems = 50
    /// How long a finding stays in the "Earlier" list.
    nonisolated static let findingKeep: TimeInterval = 90 * 24 * 60 * 60
    private static let dedupWindow: TimeInterval = 30 * 60   // 30 minutes

    private init() {
        if let data = d.data(forKey: K.items),
           let decoded = try? JSONDecoder().decode([UpdateItem].self, from: data) {
            items = decoded
        } else {
            items = []
        }
        pruneExpired()
    }

    // MARK: Derived

    /// Items newest-first (the inbox list order).
    var sortedItems: [UpdateItem] { items.sorted { $0.date > $1.date } }

    /// How many unread — drives the bell badge.
    var unreadCount: Int { items.lazy.filter { !$0.read }.count }

    // MARK: Mutations

    /// Add a new item to the inbox (unread). Informational rows (`.reading`/`.whatsNew`) are deduped and
    /// capped (#521): an identical informational post (same kind + deepLink) within `dedupWindow` of an
    /// existing one just refreshes that row's date (and re-arms its unread badge) instead of appending a
    /// duplicate, and the informational backlog is trimmed to `maxItems` newest. Actionable rows
    /// (`.dismissedCard`, `.strapAlert`) always append and are never auto-evicted.
    func post(_ item: UpdateItem) {
        commit(Self.posting(item, into: items))
    }

    /// `post` as a value change: the caller assigns the result once, so one post is one publish and one save.
    private static func posting(_ item: UpdateItem, into current: [UpdateItem]) -> [UpdateItem] {
        var items = current
        if isEvictable(item),
           let i = items.firstIndex(where: {
               $0.kind == item.kind && $0.deepLink == item.deepLink
                   && item.date.timeIntervalSince($0.date) < dedupWindow
                   && item.date.timeIntervalSince($0.date) >= 0
           }) {
            // Collapse into the existing row: bump its date + message, re-mark unread so the badge shows.
            items[i].date = item.date
            items[i].title = item.title
            items[i].message = item.message
            items[i].read = false
        } else {
            items.append(item)
        }
        return pruned(evicted(items), now: Date())
    }

    /// Add or refresh one recent local alert. Stable keys keep a repeated event to one inbox row.
    func postOrRefreshAlert(key: String, title: String, message: String,
                            deepLink: String? = nil, expiresAt: Date, keptUntil: Date? = nil,
                            read: Bool = false, now: Date = Date()) {
        var items = Self.pruned(self.items, now: now)
        if let i = items.firstIndex(where: { $0.alertKey == key }) {
            items[i].title = title
            items[i].message = message
            items[i].date = now
            items[i].read = read
            items[i].deepLink = deepLink
            items[i].expiresAt = expiresAt
            items[i].keptUntil = keptUntil
        } else {
            items.append(UpdateItem(
                kind: .strapAlert,
                title: title,
                message: message,
                date: now,
                read: read,
                deepLink: deepLink,
                category: .statusReminder,
                expiresAt: expiresAt,
                keptUntil: keptUntil,
                alertKey: key
            ))
        }
        commit(Self.pruned(items, now: now))
    }

    /// Assigns `items` once, and only when the value changed: each assignment publishes (a full Today
    /// redraw) and saves to the standard defaults (which re-evaluates every `@AppStorage` holder).
    private func commit(_ next: [UpdateItem]) {
        guard next != items else { return }
        #if os(iOS)
        // What Aura found is kept for its own page, the rows about to leave the inbox too (`FindingLog`).
        FindingLog.shared.keep(items)
        FindingLog.shared.keep(next)
        #endif
        items = next
    }

    private static func isEvictable(_ item: UpdateItem) -> Bool {
        item.category == .informative
    }

    /// Trim the informational backlog to the newest `maxItems`. Actionable rows (`.dismissedCard`,
    /// `.strapAlert`) are exempt — only `.reading`/`.whatsNew` are auto-evicted, oldest first.
    private static func evicted(_ current: [UpdateItem]) -> [UpdateItem] {
        var items = current
        let informationalCount = items.lazy.filter { isEvictable($0) }.count
        guard informationalCount > maxItems else { return items }
        var toRemove = informationalCount - maxItems
        // Oldest first: ascending by date, drop the leading informational rows.
        let orderedOldest = items.enumerated().sorted { $0.element.date < $1.element.date }
        var removeIDs = Set<UUID>()
        for (_, item) in orderedOldest where toRemove > 0 {
            if isEvictable(item) {
                removeIDs.insert(item.id)
                toRemove -= 1
            }
        }
        if !removeIDs.isEmpty { items.removeAll { removeIDs.contains($0.id) } }
        return items
    }

    /// Expired information/status rows disappear, but an undecided action never vanishes silently. A finding
    /// leaves Today when it expires, read, and stays in the "Earlier" list until `keptUntil`.
    func pruneExpired(now: Date = Date()) {
        commit(Self.pruned(items, now: now))
    }

    private static func pruned(_ current: [UpdateItem], now: Date) -> [UpdateItem] {
        var items = current
        for i in items.indices where !items[i].read {
            if let expiresAt = items[i].expiresAt, expiresAt <= now,
               let keptUntil = items[i].keptUntil, keptUntil > now { items[i].read = true }
        }
        let expiredIDs = Set(items.compactMap { item -> UUID? in
            guard item.category != .actionable,
                  let expiresAt = item.expiresAt,
                  expiresAt <= now,
                  (item.keptUntil ?? .distantPast) <= now else { return nil }
            return item.id
        })
        guard !expiredIDs.isEmpty else { return items }
        items.removeAll { expiredIDs.contains($0.id) }
        return items
    }

    /// Refresh an existing row without producing another inbox entry.
    func refresh(_ id: UUID, message: String) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var next = items
        next[i].message = message
        next[i].date = Date()
        next[i].read = false
        commit(next)
    }

    /// Mark one item read (no-op if already read / not found).
    func markRead(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].read else { return }
        items[i].read = true
    }

    /// Mark every item read.
    func markAllRead() {
        guard items.contains(where: { !$0.read }) else { return }
        var next = items
        for i in next.indices { next[i].read = true }
        commit(next)
    }

    /// Mark many read and remove many in one change, so the inbox saves and redraws once (the overview's open
    /// marked them one by one, each a save and a full redraw of Today, 5 Dec 2026).
    func settle(read: Set<UUID>, remove: Set<UUID>) {
        guard !read.isEmpty || !remove.isEmpty else { return }
        var next = items
        next.removeAll { remove.contains($0.id) }
        for i in next.indices where read.contains(next[i].id) { next[i].read = true }
        commit(next)
    }

    /// Remove one item (e.g. after restoring a dismissed card).
    func remove(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        items.removeAll { $0.id == id }
    }

    /// Empty the inbox.
    func clearAll() {
        guard !items.isEmpty else { return }
        items.removeAll()
    }

    /// Ask Today to restore a dismissed card (flips its `@AppStorage` flag). Also removes the inbox item.
    func requestRestore(_ item: UpdateItem) {
        if let payload = item.restorePayload {
            restoreRequest = payload
        }
        remove(item.id)
    }

    // MARK: Seeding

    /// The bug-report note's link; the iOS inbox turns it into a "Report a bug" button.
    static let bugReportLink = "aura://report-bug"
    private static let bugReportNoteKey = "noop.inbox.bugReportNote.posted"

    /// Once per install: thanks for testing, and how to report a bug. Never posted again, even after it is
    /// cleared.
    func seedBugReportNoteIfNeeded(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: Self.bugReportNoteKey) else { return }
        defaults.set(true, forKey: Self.bugReportNoteKey)
        post(UpdateItem(kind: .reading,
                        title: String(localized: "Found a bug? Shake your phone"),
                        message: String(localized: "Thanks for testing Aura. A shake opens a report with what's needed to fix it. Nothing leaves your phone unless you send it."),
                        deepLink: Self.bugReportLink, category: .informative))
    }

    /// Post the current What's New as a `.whatsNew` item ONCE per version. Idempotent: tracks the last
    /// version it seeded in UserDefaults, so a relaunch on the same version never double-posts. Call on
    /// app appear (both shells), after the changelog version is known. `current` defaults to the live
    /// `AppChangelog`, but is injectable for tests.
    func seedWhatsNewIfNeeded(version: String = AppChangelog.currentVersion,
                              title: String = AppChangelog.releases.first?.title ?? "",
                              summary: String? = nil) {
        guard !version.isEmpty else { return }
        // Every change below is made on a copy and committed once.
        var items = self.items
        defer { commit(items) }
        // Notes posted before the app was called Aura read "Noop 12.2.2 is here": they say Aura now.
        for i in items.indices where items[i].kind == .whatsNew {
            if items[i].message.hasPrefix("Noop ") { items[i].message = "Aura " + items[i].message.dropFirst(5) }
            if items[i].title.hasPrefix("Noop Aura ") { items[i].title = "Aura " + items[i].title.dropFirst(10) }
            if items[i].title.hasPrefix("What's new in Noop ") { items[i].title = "What's new in Aura " + items[i].title.dropFirst(19) }
        }
        // A note seeded for this version keeps the release's current title (12.0's was first posted
        // under upstream's headline).
        if !title.isEmpty, let index = items.firstIndex(where: {
            $0.kind == .whatsNew && $0.message.contains(" \(version) is here") && $0.title != title
        }) {
            items[index].title = title
        }
        // Aura ships many builds on one version: each new build gets its own note.
        let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? ""
        let seededKey = build.isEmpty ? version : "\(version) (\(build))"
        guard d.string(forKey: K.lastSeededVersion) != seededKey else { return }
        // Mark seeded first so a re-entrant call (or a crash mid-post) can't double-post this version.
        d.set(seededKey, forKey: K.lastSeededVersion)

        // A new build of a version already noted gets one short row of its own, replacing the last
        // build's, so the bell says something changed without repeating the version's note.
        if !build.isEmpty, items.contains(where: { $0.kind == .whatsNew && $0.message.contains(" \(version) is here") }) {
            items.removeAll { $0.kind == .whatsNew && $0.message.hasPrefix("Build ") }
            items = Self.posting(UpdateItem(kind: .whatsNew,
                                            title: "Aura \(version) (\(build)) installed",
                                            message: "Build \(build) is on this phone. Tap to read what's new."),
                                 into: items)
            return
        }
        let message = summary ?? "Aura \(version) is here. Tap to read what's new."
        let fallbackTitle = "What's new in Aura \(version)"
        items = Self.posting(UpdateItem(
            kind: .whatsNew,
            title: title.isEmpty ? fallbackTitle : title,
            message: message
        ), into: items)
    }

    // MARK: Persistence

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        d.set(data, forKey: K.items)
    }
}
