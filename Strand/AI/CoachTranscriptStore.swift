import Foundation

/// On-device persistence for the coach chat — now a LIST of named conversations, so past chats are
/// kept as their own findable threads instead of one ever-overwritten transcript. One JSON file in the
/// app's Application Support directory (same location pattern as `RawHistoryArchive`) — never synced,
/// never leaves the device. Own file: merge-clean vs upstream.
///
/// `CoachTranscriptStore` (below) remains only as the legacy single-transcript reader, used once to
/// migrate an old `coach-transcript.json` into the first conversation.

/// One saved conversation: its own message history plus the chart snapshots the coach drew in it.
struct CoachConversation: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    let createdAt: Date
    var updatedAt: Date
    var messages: [ChatMessage]
    /// Messages that scrolled off the front of `messages` (the live chat holds the latest 40). Kept, never
    /// dropped: the chat shows them on "Show earlier messages", and search and sharing read them too.
    var earlierMessages: [ChatMessage] = []
    /// The person renamed it, so a generated title never replaces theirs.
    var titleByUser = false
    /// Where a chat started, when another screen opened it ("Resting heart rate"); nil for a chat begun here.
    var origin: String?
    /// The questions offered under the last reply, kept so they are still there after a restart or a
    /// switch back to this chat. Cleared when the next question is sent.
    var followUps: [String] = []
    /// Chart snapshots keyed by the id (as a string, for clean JSON) of the empty assistant message
    /// that hosts them in the transcript. Rebuilt into `chartsByMessage` when the conversation loads.
    var charts: [String: CoachChartSnapshot]
    /// A short distilled summary of the conversation, produced by the cheap memory model. Feeds
    /// cross-conversation recall (the digest + the search tool). `nil` until summarised. Optional, so
    /// conversations saved before this field existed decode fine.
    var summary: String?
    /// A ghost chat: never summarised, never remembered, never recalled. Gone when the app closes, or at
    /// `vanishesAt` when the wearer chose a set time.
    var isUnsaved: Bool? = nil
    /// When a timed ghost chat is deleted. Until then it is kept on the phone; nil for one that goes with the app.
    var vanishesAt: Date? = nil
    /// How many messages had been summarised at the last run, so the maintainer only re-summarises when
    /// enough new turns have accrued (cost control).
    var summarizedCount: Int?
    /// Whether this thread has been auto-archived out of the main history list (#R8). Set by the
    /// day-boundary sweep on stale, auto-only threads — a "Today's brief" the user never replied to,
    /// once its day has passed. Archived threads stay on disk and stay findable in the history's
    /// "Archived" section; nothing is deleted. Additive, back-compat decode (old JSON lacks the key).
    var archived: Bool
    /// Kept at the top of the history, by the user's own choice — the plan they keep coming back to, the
    /// explanation worth re-reading. Additive and back-compat like `archived`: JSON written before this
    /// field existed decodes as `false`.
    var pinned: Bool

    /// True when the user never took a turn here — the thread is purely auto-generated coach content
    /// (a morning brief, a nudge, a weekly review). Those are what the sweep may archive; a thread the
    /// user actually replied in is a real conversation and is left alone. Empty threads are neither.
    var isAutoOnly: Bool {
        !messages.isEmpty && !messages.contains { $0.role == .user }
    }

    init(id: UUID = UUID(),
         title: String = "",
         createdAt: Date = Date(),
         updatedAt: Date = Date(),
         messages: [ChatMessage] = [],
         charts: [String: CoachChartSnapshot] = [:],
         summary: String? = nil,
         summarizedCount: Int? = nil,
         archived: Bool = false,
         pinned: Bool = false) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
        self.charts = charts
        self.summary = summary
        self.summarizedCount = summarizedCount
        self.archived = archived
        self.pinned = pinned
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, createdAt, updatedAt, messages, charts, summary, summarizedCount, archived
        case pinned, earlierMessages, titleByUser, origin, followUps, isUnsaved, vanishesAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        messages = try c.decode([ChatMessage].self, forKey: .messages)
        charts = try c.decodeIfPresent([String: CoachChartSnapshot].self, forKey: .charts) ?? [:]
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        summarizedCount = try c.decodeIfPresent(Int.self, forKey: .summarizedCount)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        earlierMessages = try c.decodeIfPresent([ChatMessage].self, forKey: .earlierMessages) ?? []
        titleByUser = try c.decodeIfPresent(Bool.self, forKey: .titleByUser) ?? false
        origin = try c.decodeIfPresent(String.self, forKey: .origin)
        followUps = try c.decodeIfPresent([String].self, forKey: .followUps) ?? []
        isUnsaved = try c.decodeIfPresent(Bool.self, forKey: .isUnsaved)
        vanishesAt = try c.decodeIfPresent(Date.self, forKey: .vanishesAt)
    }

    /// A ghost chat whose time is up.
    func hasVanished(at now: Date = Date()) -> Bool { vanishesAt.map { $0 <= now } ?? false }

    /// Whether this thread matches a history search. Deliberately SUBSTRING matching over title,
    /// summary and every message — not the whole-word token overlap `search_past_conversations` uses.
    /// The two answer different questions: the model searches by topic, a person typing into a field
    /// expects "schl" to find "Schlaf" while they are still typing. Case- and diacritic-insensitive so
    /// "grosse" finds "größe".
    func matches(search query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        let haystack = ([title, summary ?? ""] + (earlierMessages + messages).map(\.text)).joined(separator: "\n")
        return haystack.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The conversation as Markdown, for sharing or keeping a copy.
    ///
    /// Built here rather than in the view so it is testable and so the export can never disagree with
    /// what was stored. Charts are named, not embedded: their snapshots are images that belong to the
    /// app, and a link to a file the recipient doesn't have would be worse than an honest placeholder.
    func markdownExport(coachName: String) -> String {
        let stamp = updatedAt.formatted(date: .abbreviated, time: .shortened)
        var out = ["# \(title.isEmpty ? "Coach conversation" : title)", "*\(stamp)*", ""]
        for message in earlierMessages + messages {
            let who = message.role == .user ? "**You**" : "**\(coachName)**"
            let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                // An empty assistant turn is a chart host (see `charts`), not a blank reply.
                if charts[message.id.uuidString] != nil { out.append("\(who): *[chart]*") }
                continue
            }
            out.append("\(who): \(text)")
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    /// A short title derived from the first user message, for a conversation the user hasn't renamed.
    static func autoTitle(from messages: [ChatMessage]) -> String {
        guard let first = messages.first(where: { $0.role == .user })?.text
            .trimmingCharacters(in: .whitespacesAndNewlines), !first.isEmpty else { return "New chat" }
        let oneLine = first.replacingOccurrences(of: "\n", with: " ")
        return oneLine.count > 48 ? String(oneLine.prefix(48)) + "…" : oneLine
    }
}

enum CoachConversationStore {

    /// The main file holds at most this many conversations, so launch reads a small file. Older ones move
    /// to the older file and are read only when the chats list asks for them. Nothing is deleted.
    static let maxConversations = 50
    /// A backstop, not the working limit: `AICoachEngine.maxStoredMessages` (40) caps the live
    /// transcript, and `messages` writes straight through to the active conversation, so in a normal
    /// build this never binds. It stays for stored data that predates that cap and as a floor if the
    /// live cap is ever raised — which is why `save` below also has to sweep charts.
    static let maxMessagesPerConversation = 200

    private static var fileURL: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("com.noopapp.noop", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("coach-conversations.json")
    }

    static let olderFileName = "coach-conversations-older.json"

    private static var olderFileURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent(olderFileName)
    }

    /// Load all saved conversations. On first run after the upgrade, migrate a legacy single transcript
    /// (`coach-transcript.json`) into one conversation so no history is lost. Returns [] for a fresh app.
    static func load() -> [CoachConversation] {
        if let data = try? Data(contentsOf: fileURL),
           let convos = try? JSONDecoder().decode([CoachConversation].self, from: data) {
            return convos.filter { !$0.hasVanished() }
        }
        let legacy = CoachTranscriptStore.load()
        guard !legacy.isEmpty else { return [] }
        let migrated = CoachConversation(title: CoachConversation.autoTitle(from: legacy),
                                         messages: legacy)
        save([migrated])
        return [migrated]
    }

    /// Persist the conversation list, tail-capping each conversation's messages and the list itself.
    /// Best-effort: a failed write just means the newest turns aren't on disk yet — never a crash.
    /// Callers keep `conversations` ordered most-recent-first, so the cap drops the oldest.
    static func save(_ conversations: [CoachConversation]) {
        // A restore waits for the relaunch: what this run still holds must not overwrite what it brought back.
        guard !DataBackup.restoredThisRun else { return }
        let files = files(for: conversations)
        if !files.older.isEmpty { upsertOlder(files.older.map(trimmed)) }
        write(files.main.map(trimmed), to: fileURL)
    }

    /// What goes in the main file and what moves to the older file. A ghost chat reaches the disk only when
    /// it has a set time to go, never after it, and never in the older file.
    static func files(for conversations: [CoachConversation], now: Date = Date()) -> (main: [CoachConversation], older: [CoachConversation]) {
        let split = applyCap(conversations.filter { $0.isUnsaved != true || ($0.vanishesAt != nil && !$0.hasVanished(at: now)) })
        return (split.kept, split.overflow.filter { $0.isUnsaved != true })
    }

    /// Health conversations stay off iCloud and computer backups. An atomic write replaces the file, and
    /// the flag with it, so it is set again after every write.
    private static func write(_ conversations: [CoachConversation], to url: URL) {
        guard let data = try? JSONEncoder().encode(conversations) else { return }
        try? data.write(to: url, options: .atomic)
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: Older chats

    /// Whether any chat has moved out of the main file. Cheap: no read.
    static var hasOlder: Bool { FileManager.default.fileExists(atPath: olderFileURL.path) }

    /// The chats that moved out of the main file, newest first. Read on request only.
    static func loadOlder() -> [CoachConversation] {
        guard let data = try? Data(contentsOf: olderFileURL),
              let older = try? JSONDecoder().decode([CoachConversation].self, from: data) else { return [] }
        return older.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Adds or replaces chats in the older file, by id.
    static func upsertOlder(_ conversations: [CoachConversation]) {
        guard !conversations.isEmpty, !DataBackup.restoredThisRun else { return }
        let ids = Set(conversations.map(\.id))
        write(conversations + loadOlder().filter { !ids.contains($0.id) }, to: olderFileURL)
    }

    /// Takes one chat out of the older file, for reopening or deleting it.
    @discardableResult
    static func removeOlder(_ id: UUID) -> CoachConversation? {
        guard hasOlder else { return nil }
        var older = loadOlder()
        guard let index = older.firstIndex(where: { $0.id == id }) else { return nil }
        let chat = older.remove(at: index)
        write(older, to: olderFileURL)
        return chat
    }

    /// Tail-cap one conversation's live messages (the overflow moves to `earlierMessages`, nothing is lost)
    /// AND drop any chart left without a message to hang on.
    ///
    /// `charts` is keyed by host-message id, so trimming messages alone strands their snapshots in the
    /// JSON — invisible, never rendered, and re-parsed on every launch. The live path already keeps
    /// the two in step (`AICoachEngine.appendMessage`, `regenerate`, `reclaimLastQuestion` all sweep),
    /// so today this only matters for stored data that predates the live cap. It is here because the
    /// coupling is easy to miss: raising `AICoachEngine.maxStoredMessages` past
    /// `maxMessagesPerConversation` would otherwise make this path start orphaning snapshots silently.
    static func trimmed(_ convo: CoachConversation) -> CoachConversation {
        var c = convo
        guard c.messages.count > maxMessagesPerConversation || !c.charts.isEmpty else { return c }
        let overflow = max(0, c.messages.count - maxMessagesPerConversation)
        c.earlierMessages += c.messages.prefix(overflow)
        c.messages = Array(c.messages.suffix(maxMessagesPerConversation))
        let live = Set(c.messages.map { $0.id.uuidString })
        c.charts = c.charts.filter { live.contains($0.key) }
        return c
    }

    /// Split the list by the cap: `kept` stays in the main file, `overflow` moves to the older file.
    ///
    /// Every PINNED thread stays in the main file regardless of age, so the plan someone keeps coming back
    /// to never leaves the list; the cap falls on unpinned ones. Pure and order-preserving, so the caller's
    /// most-recent-first ordering survives in both halves.
    static func applyCap(_ conversations: [CoachConversation]) -> (kept: [CoachConversation], overflow: [CoachConversation]) {
        guard conversations.count > maxConversations else { return (conversations, []) }
        var unpinnedBudget = max(0, maxConversations - conversations.filter(\.pinned).count)
        var kept: [CoachConversation] = []
        var overflow: [CoachConversation] = []
        for convo in conversations {
            if convo.pinned || unpinnedBudget > 0 {
                if !convo.pinned { unpinnedBudget -= 1 }
                kept.append(convo)
            } else {
                overflow.append(convo)
            }
        }
        return (kept, overflow)
    }

    /// Delete all stored conversations (used only for a full reset; normal "new chat" just adds one).
    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
        try? FileManager.default.removeItem(at: olderFileURL)
    }
}

/// Legacy single-transcript store — kept only to migrate an old `coach-transcript.json` into the new
/// conversation list on first launch. No longer written to.
enum CoachTranscriptStore {

    private static var fileURL: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let dir = base.appendingPathComponent("com.noopapp.noop", isDirectory: true)
        return dir.appendingPathComponent("coach-transcript.json")
    }

    /// Load the legacy transcript, dropping empty assistant messages — those were old chart-host bubbles
    /// whose charts weren't persisted back then, so restoring them would show blanks.
    static func load() -> [ChatMessage] {
        guard let data = try? Data(contentsOf: fileURL),
              let msgs = try? JSONDecoder().decode([ChatMessage].self, from: data) else { return [] }
        return msgs.filter { !($0.role == .assistant && $0.text.isEmpty) }
    }

    /// Full local reset only. Prevents the legacy transcript from being migrated back into a newly
    /// emptied conversation store on the next launch.
    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// How long a ghost chat stays, picked in Svea's settings. Until the app closes, nothing reaches the disk.
enum CoachGhostLifetime: String, CaseIterable {
    case untilClose, hour, sixHours, day

    static let storageKey = "noop.svea.ghostLifetime"
    static var current: CoachGhostLifetime {
        UserDefaults.standard.string(forKey: storageKey).flatMap(CoachGhostLifetime.init(rawValue:)) ?? .untilClose
    }

    var seconds: TimeInterval? {
        switch self {
        case .untilClose: nil
        case .hour: 3_600
        case .sixHours: 6 * 3_600
        case .day: 24 * 3_600
        }
    }

    var title: String {
        switch self {
        case .untilClose: String(localized: "When I close Aura")
        case .hour: String(localized: "After 1 hour")
        case .sixHours: String(localized: "After 6 hours")
        case .day: String(localized: "After 24 hours")
        }
    }
}
