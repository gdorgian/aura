import Foundation
import Combine
import Security
import WhoopStore
import StrandAnalytics
import StrandImport
import StrandDesign

// Recall across chats, model roles and the cheap-model calls memory upkeep uses. Split out of AICoach.swift (no behaviour change).

extension AICoachEngine {
    // MARK: - Cross-conversation recall

    /// A one-line-per-chat digest of the user's most recent summarised conversations (excluding the
    /// active one), for continuity across chats. Empty when nothing is summarised yet.
    func recentSummariesDigest(limit: Int = 5) -> String {
        Self.summariesDigest(conversations, activeID: activeConversationID, limit: limit)
    }

    /// Static and pure for the tests, like `threadsIndex`.
    static func summariesDigest(_ conversations: [CoachConversation], activeID: UUID?, limit: Int = 5) -> String {
        let recent = conversations
            .filter { $0.id != activeID && $0.isUnsaved != true && !($0.summary ?? "").isEmpty }
            .prefix(limit)
        guard !recent.isEmpty else { return "" }
        var lines = ["SUMMARIES OF THE USER'S RECENT PAST CONVERSATIONS (for continuity):"]
        for c in recent {
            let date = c.updatedAt.formatted(date: .abbreviated, time: .omitted)
            lines.append("• [\(date)] \(c.summary ?? "")")
        }
        return lines.joined(separator: "\n")
    }

    /// A cheap index of the user's recent threads: title + date only, no summaries, no message bodies.
    /// Rides the tool-path context so the model KNOWS past conversations exist and can decide to search
    /// them. `recentSummariesDigest()` can't do this job alone — it needs a `summary`, which the memory
    /// maintainer only writes when the user leaves a chat with enough new turns, so a thread from
    /// yesterday that was never summarised is invisible to it. A title exists from the first user turn.
    func recentThreadsIndex(limit: Int = 5) -> String {
        Self.threadsIndex(conversations, activeID: activeConversationID, limit: limit)
    }

    /// Static and pure so it's unit-testable without an engine — `conversations` is `private(set)`, so a
    /// test can't seed the instance. Same reason `now` is injectable.
    static func threadsIndex(_ conversations: [CoachConversation],
                             activeID: UUID?,
                             limit: Int = 5,
                             now: Date = Date()) -> String {
        let recent = conversations
            .filter { $0.id != activeID && !$0.messages.isEmpty }
            .prefix(limit)
        guard !recent.isEmpty else { return "" }
        var lines = ["THE USER'S RECENT THREADS WITH YOU (titles only — use search_past_conversations "
                     + "to read one):"]
        for c in recent {
            lines.append("• \(relativeStamp(c.updatedAt, now: now)) — "
                         + (c.title.isEmpty ? "Untitled" : c.title))
        }
        return lines.joined(separator: "\n")
    }

    /// Recall over the user's PAST conversations, on two INDEPENDENT axes:
    ///   • **keyword** — token overlap against `query` (the original behaviour), and/or
    ///   • **time** — `onDaysAgo` (one calendar day: 0 = today, 1 = yesterday) or `sinceDays` (a window).
    ///
    /// Either axis works alone, and that's the whole point of the time one: "what did I ask you
    /// yesterday?" carries no content keywords, so a keyword-only search scored every thread at zero and
    /// the coach answered "I don't have that". Requiring `query` made a purely temporal question
    /// structurally unanswerable.
    ///
    /// The snippet returns the user's OWN turns, not the coach's. The previous version emitted the
    /// summary or the LAST message — usually the coach's own reply — which cannot answer "what did *I*
    /// ask". Deterministic and on-device; no embeddings, no extra API call.
    func searchPastConversations(query: String = "",
                                 sinceDays: Int? = nil,
                                 onDaysAgo: Int? = nil,
                                 limit: Int = 3) -> String {
        Self.recallText(conversations, activeID: activeConversationID, query: query,
                        sinceDays: sinceDays, onDaysAgo: onDaysAgo, limit: limit)
    }

    /// The recall itself, static and pure — `conversations` is `private(set)`, so the tests drive this
    /// entry point with a seeded list and a fixed `now` instead of an engine.
    static func recallText(_ conversations: [CoachConversation],
                           activeID: UUID?,
                           query: String = "",
                           sinceDays: Int? = nil,
                           onDaysAgo: Int? = nil,
                           limit: Int = 3,
                           now: Date = Date()) -> String {
        let qTokens = CoachMemory.tokens(query)
        let hasTimeFilter = sinceDays != nil || onDaysAgo != nil
        let candidates = conversations.filter { $0.id != activeID }

        // Match on MESSAGE dates, not the conversation's `updatedAt`: a thread the user reopened today
        // would otherwise hide everything they actually asked in it yesterday.
        func messagesInWindow(_ convo: CoachConversation) -> [ChatMessage] {
            guard hasTimeFilter else { return convo.messages }
            return convo.messages.filter { msg in
                let age = daysAgo(msg.date, now: now)
                if let exact = onDaysAgo { return age == exact }
                if let since = sinceDays { return age <= since && age >= 0 }
                return true
            }
        }

        var hits: [(convo: CoachConversation, window: [ChatMessage], score: Int)] = []
        for convo in candidates {
            let window = messagesInWindow(convo)
            if hasTimeFilter && window.isEmpty { continue }
            let hay = ([convo.title, convo.summary ?? ""] + window.map(\.text)).joined(separator: " ")
            let score = qTokens.isEmpty ? 0 : CoachMemory.tokens(hay).intersection(qTokens).count
            // A keyword-only search still requires a hit. With a time filter the window IS the match, so
            // a zero score just means "no keywords given" or "keywords didn't help rank" — keep it.
            if !hasTimeFilter && score == 0 { continue }
            hits.append((convo, window, score))
        }

        guard !hits.isEmpty else {
            return noRecallMatch(query: query, sinceDays: sinceDays, onDaysAgo: onDaysAgo)
        }

        // With keywords, rank by overlap; without, the newest thread is the most relevant one.
        if qTokens.isEmpty {
            hits.sort { $0.convo.updatedAt > $1.convo.updatedAt }
        } else {
            hits.sort { $0.score > $1.score }
        }

        var lines = ["Relevant past conversations:"]
        for hit in hits.prefix(limit) {
            let title = hit.convo.title.isEmpty ? "Untitled" : hit.convo.title
            lines.append("• [\(title), \(relativeStamp(hit.convo.updatedAt, now: now))]")
            let asked = hit.window.filter { $0.role == .user && !$0.text.isEmpty }
            for msg in asked.prefix(recallUserTurnsPerThread) {
                lines.append("    the user asked: \"\(trimmed(msg.text, to: 160))\"")
            }
            if asked.isEmpty {
                // An auto-only thread (a brief or nudge the user never replied to) — say so rather than
                // silently returning a bare title.
                lines.append("    (no questions from the user in this thread — coach-initiated)")
            }
            if let summary = hit.convo.summary, !summary.isEmpty {
                lines.append("    summary: \(trimmed(summary, to: 240))")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// How many of the user's own turns to quote per matched thread. Enough to answer "what did I ask
    /// you yesterday" for a normal chat, small enough that three threads can't blow up the tool result.
    private static let recallUserTurnsPerThread = 3

    /// The "nothing found" text, phrased against whichever axis the caller actually used — so the model
    /// can tell "you have no chats from yesterday" apart from "your keywords didn't match".
    private static func noRecallMatch(query: String, sinceDays: Int?, onDaysAgo: Int?) -> String {
        if let exact = onDaysAgo {
            let when = exact == 0 ? "today" : (exact == 1 ? "yesterday" : "\(exact) days ago")
            return "No conversations from \(when)."
        }
        if let since = sinceDays { return "No conversations in the last \(since) days." }
        if query.isEmpty { return "No past conversations stored yet." }
        return "No past conversations match \"\(query)\"."
    }

    /// A date the model can reason about: "yesterday (Mon 20 Jul, 18:42)" rather than a bare date. Recent
    /// threads carry the time too, because "what did I ask this morning" needs it.
    private static func relativeStamp(_ date: Date, now: Date = Date()) -> String {
        let age = daysAgo(date, now: now)
        let withTime = date.formatted(date: .abbreviated, time: .shortened)
        switch age {
        case 0: return "today (\(withTime))"
        case 1: return "yesterday (\(withTime))"
        default: return date.formatted(date: .abbreviated, time: .omitted)
        }
    }

    private static func trimmed(_ text: String, to limit: Int) -> String {
        let oneLine = text.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return oneLine.count > limit ? String(oneLine.prefix(limit)) + "…" : oneLine
    }

    // MARK: - Model roles

    /// The model id to use for a given ROLE (`CoachModelRole`), resolved in priority order:
    ///   1. the user's explicit per-role override, if any (`.chat` → `model`; others → their setting);
    ///   2. the provider's built-in default for that role (strong for chat, cheap for the rest);
    ///   3. the resolved CHAT model, so a role is never left pointing at an empty string.
    /// Single resolution point so every caller (chat send, summary upkeep, card analysis) agrees, and so
    /// the fallback chain can't drift between them.
    func model(for role: CoachModelRole) -> String {
        func firstNonEmpty(_ values: String...) -> String {
            values.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
        }
        switch role {
        case .chat:
            return firstNonEmpty(model, provider.defaultModel)
        case .summary:
            return firstNonEmpty(memoryModel, provider.cheapModel, model, provider.defaultModel)
        case .deepAnalysis:
            // Falls back to the chat model so a caller can never end up with an empty id, but callers
            // are expected to check `hasDeepAnalysisModel` first — a "deep" run on the ordinary model
            // is just the same answer at twice the cost.
            return firstNonEmpty(deepModel, model, provider.defaultModel)
        }
    }

    /// The provider's current list, for `checkForNewModels`. Nil on no key or any failure.
    func fetchedModelsForWatch() async -> [String]? {
        guard let key = resolvedKey else { return nil }
        return try? await provider.client.fetchModels(key: key, session: session)
    }

    /// A one-off completion via the CHEAP model for a background role (summary upkeep or a card analysis).
    /// Internal so `MemoryMaintainer` (and the card-AI feature) can drive short calls without touching the
    /// private key. Returns nil on ANY failure — this work is best-effort and never surfaces an error.
    func cheapComplete(system: String, user: String, role: CoachModelRole = .summary) async -> String? {
        // The old summary role can carry whole transcripts or arbitrary journal rows, neither of which
        // maps safely to one of the seven HTML grants. Keep that index/local cleanup work on-device.
        if case .summary = role { return nil }
        return await sendCheap(system: system, user: user, role: role)
    }

    /// The cheap model, for text this provider has already seen or that a grant covers: a saved chat's
    /// new turns (`MemoryMaintainer`) and a page's figures (`writePageNote`). Journal rows and other
    /// local-only text keep going through `cheapComplete`, which refuses them.
    func sendCheap(system: String, user: String, role: CoachModelRole = .summary) async -> String? {
        guard let key = resolvedKey else { return nil }
        do {
            return try await provider.client.send(
                key: key, model: model(for: role), systemPrompt: system,
                messages: [(role: .user, content: user)], session: session
            )
        } catch { return nil }
    }

    /// Write a generated summary back onto a conversation (called by `MemoryMaintainer`). `conversations`
    /// has a private setter, so the maintainer routes writes through here.
    ///
    /// The watermark (`summarizedCount`) advances UNCONDITIONALLY — those turns have been processed
    /// whether or not the cheap model managed a summary line, and a watermark left behind is what made
    /// the next run re-distil them into duplicate memory facts. An EMPTY summary line, by contrast, never
    /// overwrites a good one: a small model returning only FACT lines shouldn't erase what it wrote last time.
    /// A generated title replaces the first-message title, never one the person typed (`titleByUser`).
    func applySummary(conversationID id: UUID, summary: String, summarizedCount: Int, title: String? = nil) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        if !summary.isEmpty { conversations[idx].summary = summary }
        if let title, !title.isEmpty, !conversations[idx].titleByUser { conversations[idx].title = title }
        conversations[idx].summarizedCount = summarizedCount
    }
}
