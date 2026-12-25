import Foundation
import Combine
import Observation
import Security
import WhoopStore
import StrandAnalytics
import StrandImport
import StrandDesign

// MARK: - AI Coach (the one networked feature, strictly opt-in, bring-your-own-key)
//
// NOOP is offline by design. This file is the single exception: when the user pastes their OWN
// API key for a provider they choose, NOOP can send a compact text summary of their metrics plus
// their question to that provider and surface coaching advice. Nothing leaves the device until a
// key is set AND a question is asked. We never embed our own key, never auto-send, and only ever
// transmit the small text context built in `buildContext()` + the running chat, no raw streams.
//
// Pure macOS: Foundation + URLSession + Security (Keychain). Compiles on macOS 13, Swift 5.
// Provider wire formats live in Providers/: OpenAI.swift, Anthropic.swift, Gemini.swift.

// MARK: - Chat model

/// One turn in the coaching conversation.
struct ChatMessage: Identifiable, Equatable, Codable {
    enum Role: String, Codable { case user, assistant }

    /// The broad, user-visible categories the local fallback placed in a non-tool provider's prompt.
    /// This is a receipt, not a second copy of health data: it persists only category names so a person
    /// can audit a local routing decision after reopening a conversation.
    enum LocalContextCategory: String, Codable, CaseIterable, Hashable {
        case biometricSnapshot
        case readiness
        case recentWorkouts
        case planning
        case trainingPreferences
        case stress
        case personalPatterns
        case conversationMemory
        case semanticMemory
        case keywordMemory
        case longTermHistory
    }

    /// Why this message exists. Everything the coach says looks identical in the transcript, so a
    /// message the user never asked for — a morning brief, an unprompted nudge, the weekly review —
    /// reads exactly like an answer to a question they've forgotten asking. Naming the origin lets the
    /// UI say "the coach got in touch" instead, which is the honest framing for something that arrived
    /// on its own.
    enum Origin: String, Codable {
        /// A reply to something the user asked. The default, and the case for every stored message
        /// written before this field existed.
        case reply
        case brief
        case checkIn
        case nudge
        case weeklyReview

        /// Whether this arrived unprompted. `reply` is the only one that didn't.
        var isCoachInitiated: Bool { self != .reply }
    }

    let id: UUID
    let role: Role
    let text: String
    /// When the turn was created — drives time separators in the transcript. Defaulted on decode so
    /// transcripts saved before this field existed still load (they just show "now" for old turns).
    let date: Date
    /// Tool names actually called by the model to produce THIS reply, in call order (may repeat a name
    /// across rounds) — the evidence chain a user can expand to see what grounded the answer. Empty for
    /// user turns, for a plain-context-path reply (no tool-calling provider), and for turns predating
    /// this field (back-compat decode).
    let toolsUsed: [String]
    /// Local context categories actually supplied to a provider without tool calling. Empty for tool
    /// replies, user turns and old transcripts. Unlike `toolsUsed`, this records the app's own local
    /// choice before a request was sent.
    let localContextUsed: [LocalContextCategory]
    /// Why this message exists — see `Origin`. Defaulted on decode, so every stored transcript keeps
    /// loading and simply reads as ordinary replies.
    let origin: Origin
    /// Facts this reply wrote to `CoachMemory`, so the transcript can show what was saved and let the
    /// user confirm, edit or undo it right there. Remembering used to be entirely silent — the only
    /// trace was a "Memory" label inside the collapsed evidence chain, which named the tool but never
    /// the fact, and the sole way to act on it was three levels deep in settings. Ids, not text: the
    /// fact is the store's to own, so an edit made later never leaves a stale copy in the transcript.
    /// Empty for user turns, for replies that wrote nothing, and for transcripts predating this field.
    let memoryWrites: [UUID]
    /// The screen a question was asked with (`CoachScreenContext.label`), shown under the question.
    let attachment: String?

    init(id: UUID = UUID(), role: Role, text: String, date: Date = Date(),
         toolsUsed: [String] = [], localContextUsed: [LocalContextCategory] = [], origin: Origin = .reply,
         memoryWrites: [UUID] = [], attachment: String? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.date = date
        self.toolsUsed = toolsUsed
        self.localContextUsed = localContextUsed
        self.origin = origin
        self.memoryWrites = memoryWrites
        self.attachment = attachment
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, text, date, toolsUsed, localContextUsed, origin, memoryWrites, attachment
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        role = try c.decode(Role.self, forKey: .role)
        text = try c.decode(String.self, forKey: .text)
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        toolsUsed = try c.decodeIfPresent([String].self, forKey: .toolsUsed) ?? []
        localContextUsed = try c.decodeIfPresent([LocalContextCategory].self, forKey: .localContextUsed) ?? []
        origin = try c.decodeIfPresent(Origin.self, forKey: .origin) ?? .reply
        memoryWrites = try c.decodeIfPresent([UUID].self, forKey: .memoryWrites) ?? []
        attachment = try c.decodeIfPresent(String.self, forKey: .attachment)
    }

    /// The same message with different text, every other field carried over.
    ///
    /// This exists because the streaming path rebuilt the in-flight reply with a bare
    /// `ChatMessage(id:role:text:)` on EVERY token, silently resetting `date` to now and dropping the
    /// `localContextUsed` receipt the transcript renders — so a streamed reply (i.e. nearly every
    /// reply) lost its audit trail after its first token. A field-preserving copy makes that class of
    /// mistake impossible rather than relying on each call site to re-list eight arguments.
    func replacingText(_ newText: String) -> ChatMessage {
        ChatMessage(id: id, role: role, text: newText, date: date, toolsUsed: toolsUsed,
                    localContextUsed: localContextUsed, origin: origin, memoryWrites: memoryWrites,
                    attachment: attachment)
    }

    /// The same message with the evidence chain attached — what a finished turn knows and a streaming
    /// placeholder could not.
    func attaching(toolsUsed newTools: [String], memoryWrites newWrites: [UUID]) -> ChatMessage {
        ChatMessage(id: id, role: role, text: text, date: date, toolsUsed: newTools,
                    localContextUsed: localContextUsed, origin: origin, memoryWrites: newWrites)
    }

    /// Pure: unique tool names from `toolsUsed`, in FIRST-call order — a tool called twice across rounds
    /// (e.g. re-checking readiness after a swap) only needs to be listed once in the evidence chain
    /// (P6). Unrecognised names are dropped rather than shown as a raw identifier. No view dependency —
    /// unit-tested.
    static func uniqueTools(from toolsUsed: [String]) -> [CoachTool] {
        var seen = Set<String>()
        var result: [CoachTool] = []
        for name in toolsUsed {
            guard seen.insert(name).inserted, let tool = CoachTool(rawValue: name) else { continue }
            result.append(tool)
        }
        return result
    }
}

// MARK: - Errors

/// User-facing failure reasons mapped to clear, non-crashing messages.
/// `Equatable` is synthesized (every associated value is): the UI compares the current failure to decide
/// whether a countdown should restart, and the tests assert on the CASE rather than its rendered
/// sentence — matching a localized string would pass in English and fail in German.
enum AICoachError: LocalizedError, Equatable {
    /// Whether an HTTP status means the stored key itself was turned away, as opposed to the provider
    /// being busy, broken, or asked for something it does not have.
    ///
    /// Named rather than left as two literals in two switches because it is the hinge the key-repair
    /// affordance hangs on, and it decides what the wearer is told to go and do. Widen it and a rate
    /// limit starts demanding a new key; narrow it and the trap this exists to remove comes straight
    /// back. Ported from ryanbr/noop v11.7; pairs with this engine's `keyRejected`.
    static func isKeyRejection(_ status: Int) -> Bool { status == 401 || status == 403 }

    case noKey
    case emptyQuestion
    case badKey
    /// `retryAfter`: seconds from the provider's `Retry-After` header, when it sent one. Carrying it
    /// turns "wait a moment" into a countdown the user can act on instead of guess at.
    case rateLimited(retryAfter: Int?)
    case server(Int, String)
    case network(String)
    /// No usable connection. Split out of `.network` because the two need opposite responses: an
    /// offline device needs "you're offline", not a CFNetwork string, and retrying immediately is
    /// pointless rather than worth a button.
    case offline
    case decode
    case emptyReply(String)   // #1074: verbatim provider-error / empty-reply text (byte-parity with Android emptyReplyMessage)
    case keySaveFailed
    case badCustomURL(String)
    case noModel

    /// The user-actionable follow-up this failure deserves, if any. The UI reads this instead of
    /// pattern-matching the error itself, so a new case can't quietly ship with no way forward.
    enum Recovery: Equatable {
        /// The key was rejected — send the user to where they can paste a new one.
        case reauthenticate
        /// Worth retrying, optionally only after `seconds`.
        case retry(after: Int?)
        /// Nothing the app can do; the text explains it.
        case none
    }

    var recovery: Recovery {
        switch self {
        case .badKey:                    return .reauthenticate
        case .rateLimited(let after):    return .retry(after: after)
        case .offline, .network, .decode, .emptyReply: return .retry(after: nil)
        case .server(let code, _):
            // 5xx is the provider's problem and usually transient; a 4xx is ours and retrying it
            // unchanged just fails again.
            return (500...599).contains(code) ? .retry(after: nil) : .none
        case .noKey, .noModel, .emptyQuestion, .keySaveFailed, .badCustomURL:
            return .none
        }
    }

    var errorDescription: String? {
        switch self {
        case .badCustomURL(let message):
            return message
        case .noKey:
            return String(localized: "Add your own API key first to use the coach.")
        case .noModel:
            // Reachable mainly on the Custom provider, whose model list starts empty on purpose. Say
            // what to do rather than forwarding the server's 400, which reads as if the request itself
            // were malformed.
            return String(localized: "Pick a model first. Tap Refresh next to Model in Coach settings to load the ones your provider offers, or type an id yourself.")
        case .keySaveFailed:
            return String(localized: "Couldn't save the key to the Keychain. The key was not stored, so try again.")
        case .emptyQuestion:
            return String(localized: "Type a question for the coach.")
        case .badKey:
            return String(localized: "That API key was rejected. Check the key and the provider you selected.")
        case .rateLimited(let after):
            if let after {
                return String(localized: "The provider is rate-limiting requests. It asked to wait \(after) seconds.")
            }
            return String(localized: "The provider is rate-limiting requests right now. Wait a moment and try again.")
        case .offline:
            // No CFNetwork prose: the cause is plain, and the coach is the only part of NOOP that needs
            // a connection at all — worth saying, so an offline user doesn't think the app is broken.
            return String(localized: "You're offline. The coach needs a connection; everything else in Noop keeps working.")
        case .server(let code, let detail):
            let extra = detail.isEmpty ? "" : " - \(detail)"
            return String(localized: "The provider returned an error (\(code))\(extra).")
        case .network(let detail):
            return String(localized: "Network problem: \(detail). The coach is the only feature that needs the internet.")
        case .decode:
            return String(localized: "Couldn't read the provider's reply. Try again.")
        case .emptyReply(let message):
            return message
        }
    }
}

// MARK: - Engine

/// Drives the AI Coach: holds the chat, the chosen provider/model, the secure key, and performs the
/// networked request. `@MainActor` so all observed mutations are main-thread; the actual HTTP
/// call hops off-main via `URLSession`'s async API and results are applied back on the main actor.
@MainActor
@Observable
final class AICoachEngine {

    // Published state the UI binds to.
    /// All saved conversations, most-recently-updated first. The visible chat is the ACTIVE one; older
    /// ones stay findable in the history sheet instead of being overwritten. Read from disk on the first
    /// read or write, not at launch (`loadHistoryIfNeeded`).
    var conversations: [CoachConversation] {
        get {
            loadHistoryIfNeeded()
            access(keyPath: \.conversations)
            return history ?? []
        }
        set {
            loadHistoryIfNeeded()
            withMutation(keyPath: \.conversations) { history = newValue }
            conversationsChanged.send(newValue)
        }
    }
    /// The conversation currently shown in the chat. `messages` reads/writes into this one.
    var activeConversationID: UUID? {
        get {
            loadHistoryIfNeeded()
            access(keyPath: \.activeConversationID)
            return storedActiveID
        }
        set {
            loadHistoryIfNeeded()
            withMutation(keyPath: \.activeConversationID) { storedActiveID = newValue }
        }
    }
    /// The saved conversations once read from disk; nil until the first use.
    @ObservationIgnored private var history: [CoachConversation]?
    @ObservationIgnored private var storedActiveID: UUID?

    /// Restore saved conversations (migrating a legacy single transcript on first run) so history
    /// survives a relaunch. Start on the most-recent one, or a fresh empty conversation. Writes the
    /// unobserved storage, so the first read (often inside a view body) changes no observed state, except
    /// `chartsByMessage` when the open chat has charts.
    private func loadHistoryIfNeeded() {
        guard history == nil else { return }
        var restored = CoachConversationStore.load()
        restored.sort { $0.updatedAt > $1.updatedAt }
        if restored.isEmpty { restored = [CoachConversation()] }
        // Archive yesterday's untouched brief threads (#R8) so they don't accumulate in the main list.
        // The active thread is exempt; if it's itself a stale brief, the next brief opens a new thread
        // and this sweep catches the old one then.
        _ = Self.archiveStale(&restored, activeID: restored.first?.id)
        history = restored
        storedActiveID = restored.first?.id
        // The in-memory chart artifacts for the active conversation, from their snapshots.
        let charts = Self.charts(of: restored.first)
        if !charts.isEmpty { chartsByMessage = charts }
    }
    /// The screen attached to the next question (the composer's chip); cleared when it is sent.
    var screenContext: CoachScreenContext?
    /// The last measure the person looked at, which the composer's + menu offers to attach.
    var lastScreen: CoachScreenContext?
    /// Words to start the reply box with, from a "Change with Svea" button. The chat takes them and clears this.
    var composerSeed: String?
    /// A question `send` could not send (no key, no model): the composer takes it back.
    var unsentQuestion: String?
    /// The questions under a page note opened as a chat; cleared by the first question or another chat.
    /// The questions under the last reply, kept on the open chat (see `CoachConversation.followUps`).
    var followUps: [String] {
        get { activeConversation?.followUps ?? [] }
        set {
            guard let id = activeConversationID,
                  let idx = conversations.firstIndex(where: { $0.id == id }),
                  conversations[idx].followUps != newValue else { return }
            conversations[idx].followUps = newValue
        }
    }
    var sending = false
    /// The tools called so far in the reply being written, in call order, so the chat can show the step
    /// Svea is on. Empty when nothing is being written.
    private(set) var liveTools: [String] = []
    /// Every chart's figures, one line each, by the grant that covers it. Written by the app after each sync
    /// (`NoopSveaChartsDigest`), read with every question (`questionSnapshot`), so the grants decide at
    /// question time, not at sync time.
    @ObservationIgnored var chartsDigest: [SveaDataGrant: [String]] = [:]
    /// The failure to show. Written only by `setError` and `clearError`, so it always agrees with
    /// `lastError` and `keyRejected`.
    var errorText: String?
    /// The same failure as `errorText`, but TYPED, so the error row can offer the right way forward
    /// (re-authenticate / retry / nothing) instead of pattern-matching a localized sentence — which
    /// would break in every language but English.
    private(set) var lastError: AICoachError?

    // MARK: Ported from ryanbr/noop v11.7 — stored state
    //
    // These four live in the class body because Swift forbids stored properties in an extension; the
    // behaviour built on them sits in `AICoachUpstreamPorts.swift`, which explains each one.

    /// Qualifies `errorText` rather than standing on its own: the view reads it only inside the branch
    /// that renders an error, so it cannot leave a key editor open under no error. Assigned on every
    /// failure, so a rejection followed by a rate limit stops claiming to be a rejection.
    var keyRejected = false

    /// A question handed over by the Today coach launcher sheet, for the coach screen to send on appear
    /// (#1862). The launcher owns no send, stream, error or consent surface of its own — duplicating
    /// those is how a second chat UI drifts from the first. Nil is the normal state, and setting it
    /// performs NO network work by itself.
    var pendingPrompt: String?

    /// Record a failure for the UI. Classifies anything that isn't already an `AICoachError` through
    /// `coachTransportError`, so an offline device reads as offline wherever it surfaced — the
    /// providers' own streaming paths throw raw `URLError`s that used to arrive here as CFNetwork prose.
    func setError(_ error: Error) {
        let coachError = (error as? AICoachError) ?? coachTransportError(error)
        lastError = coachError
        errorText = coachError.errorDescription
        // Assigned on EVERY failure, not just a rejection: a bad key followed by a rate limit must stop
        // claiming to be a rejection, or the error row keeps offering a key editor for a problem a new
        // key cannot fix. Ported from ryanbr/noop v11.7.
        if case .badKey = coachError { keyRejected = true } else { keyRejected = false }
    }

    /// Clear both halves together: a lingering `lastError` would leave a stale "Retry" under a chat
    /// that has since succeeded.
    func clearError() {
        errorText = nil
        lastError = nil
        // `keyRejected` only ever QUALIFIES a live error, so it cannot outlive one — leaving it set here
        // would render a key editor under no error at all.
        keyRejected = false
    }

    /// Recompute the wake-time-tracking check-in from recent sleep and reschedule. A thin passthrough so
    /// the settings UI can trigger a refresh the moment the user switches to `.afterWake`, without holding
    /// a `Repository` of its own — the engine already has one.
    func refreshCoachCheckInSchedule() async {
        await CoachCheckIn.refreshDynamicSchedule(repo: repo)
    }

    /// The active conversation, if any.
    var activeConversation: CoachConversation? {
        guard let id = activeConversationID else { return nil }
        return conversations.first(where: { $0.id == id })
    }

    /// The visible transcript: a computed view over the active conversation, so every existing call site
    /// that appends/removes/subscripts `messages` keeps working unchanged. Writing it also bumps the
    /// conversation's `updatedAt`, re-sorts most-recent-first, and auto-titles from the first user turn.
    var messages: [ChatMessage] {
        get { activeConversation?.messages ?? [] }
        set {
            guard let id = activeConversationID,
                  let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
            conversations[idx].messages = newValue
            conversations[idx].updatedAt = Date()
            if conversations[idx].title.isEmpty || conversations[idx].title == "New chat" {
                conversations[idx].title = CoachConversation.autoTitle(from: newValue)
            }
            // Keep most-recently-updated first without disturbing the active id.
            conversations.sort { $0.updatedAt > $1.updatedAt }
        }
    }
    var provider: AIProvider {
        didSet {
            guard provider != oldValue else { return }
            // A switch mid-stream would leave the old provider's request in flight while `model` is
            // re-pointed underneath it — cancel first, keeping whatever already streamed.
            stop()
            UserDefaults.standard.set(provider.rawValue, forKey: Self.providerKey)
            // Reset the model list to the new provider's built-in options.
            availableModels = provider.modelOptions
            // Keep the model valid for the newly-selected provider.
            if !provider.modelOptions.contains(model) {
                model = provider.defaultModel
            }
            resetConnectionTest()   // the previous verdict described a different provider
            CoachModelWatch.resetBackoff()
        }
    }
    var model: String {
        didSet {
            UserDefaults.standard.set(model, forKey: Self.modelKey)
            // A tick earned by another model says nothing about this one — the endpoint can accept the
            // key and still refuse the model.
            if model != oldValue {
                resetConnectionTest()
                CoachModelWatch.resetBackoff()
            }
        }
    }
    /// The model ids offered in the picker. Seeded from `provider.modelOptions`, reset when the
    /// provider changes, and optionally extended by `refreshModels()` with the provider's live list.
    var availableModels: [String]
    /// OpenRouter model ids confirmed to support tool-calling (from `/models`' `supported_parameters`),
    /// populated by `refreshModels()` / `ensureOpenRouterCapabilities()`. `toolCallingActive`
    /// (`CoachTools.swift`) reads this to gate the tool path per model — not every model behind
    /// OpenRouter can take tool definitions. NOT reset by a provider switch (see `provider.didSet`):
    /// a stale set for a model no longer selected is simply never consulted.
    ///
    /// PERSISTED, and that is load-bearing: as plain in-memory state this emptied on every
    /// launch, so `toolCallingActive` went false and an OpenRouter user silently lost every tool —
    /// `propose_plan` included — until they happened to tap "Refresh models" again. That made the whole
    /// plan/suggestion feature a no-op for them, once per launch, with no UI hint anything was off.
    var openRouterToolCapableModels: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(openRouterToolCapableModels), forKey: Self.orToolCapableKey)
        }
    }
    /// Explicit permission for the coach to read & transmit the user's biometric data. OFF by
    /// default, until this is true, NO metrics are included in any request (only the question).
    var dataConsent: Bool {
        didSet {
            UserDefaults.standard.set(dataConsent, forKey: Self.consentKey)
            // Turning data access on for the FIRST TIME this install (no per-purpose consent saved yet,
            // e.g. a brand-new user flipping this mid-session rather than already having it on at
            // launch) — re-derive `toolConsent` now, rather than leaving it at its empty init-time
            // snapshot until the next relaunch re-runs the migration. Never touches an explicit choice.
            if dataConsent, !ToolConsent.hasBeenExplicitlySaved() {
                toolConsent = ToolConsent.load()
            }
        }
    }
    /// Base URL for the Custom (OpenAI-compatible) provider, e.g. `http://localhost:11434/v1` for a
    /// local LLM server. Only used when `provider == .custom`. Persisted so it survives relaunch.
    var customBaseURL: String {
        didSet { UserDefaults.standard.set(customBaseURL, forKey: AIProvider.customBaseURLKey) }
    }
    var customAuthHeader: CustomAIAuthHeader {
        didSet { UserDefaults.standard.set(customAuthHeader.rawValue, forKey: AIProvider.customAuthHeaderKey) }
    }
    /// Whether the user has committed the Custom provider (tapped Connect with a base URL). Lets the
    /// keyless local path reach the chat without a stored key, while avoiding a flip mid-typing.
    var customConnected: Bool {
        didSet { UserDefaults.standard.set(customConnected, forKey: Self.customConnectedKey) }
    }
    /// Cloud-provider counterpart to `customConnected` — whether the user has explicitly disconnected
    /// (Settings' Disconnect button) since the last time they saved a key or reconnected. Never touches
    /// `AIKeyStore` itself; see `disconnect()`/`reconnect()`. (#P4 4.2/4.3)
    var explicitlyDisconnected: Bool {
        didSet { UserDefaults.standard.set(explicitlyDisconnected, forKey: Self.explicitlyDisconnectedKey) }
    }
    /// Per-purpose tool access (#coach-tool-consent), layered UNDER `dataConsent`: which groups of tools
    /// (core biometrics, long-term history, workouts, planning, stress, ordinary/sensitive logging,
    /// memory, patterns) the coach may actually
    /// call once data access is on. See `ToolConsent`/`CoachPurpose`.
    var toolConsent: ToolConsent {
        didSet {
            toolConsent.save()
        }
    }

    /// A memory choice is meaningful only when the master data-consent switch is also on. Keep this as
    /// one predicate so tool use, prompt context and background summarisation cannot drift apart.
    var memoryContextAllowed: Bool { dataConsent }

    /// SECOND opt-in (v5): also fold a SUMMARY of the new on-device signals, your strongest n-of-1
    /// correlations and your Lab Book markers, into the coach context. OFF by default and gated behind
    /// `dataConsent` too, so it never adds anything without both consents. Summary-only: a few one-line
    /// sentences, NEVER raw readings, the anonymity / no-raw-egress posture is preserved.
    ///
    /// A computed passthrough onto `toolConsent`'s `.patterns` purpose (#coach-tool-consent) rather than
    /// its own stored bool — `.patterns` IS what this opt-in has always meant, so the ~10 existing read
    /// sites and the settings Toggle keep working unchanged against one underlying source of truth.
    var includeOnDeviceSignals: Bool {
        get { toolConsent.enabled.contains(.patterns) }
        set {
            if newValue { toolConsent.enabled.insert(.patterns) } else { toolConsent.enabled.remove(.patterns) }
        }
    }
    /// The cheap/fast model used for background memory maintenance (summarising chats + distilling
    /// facts), kept separate from the coaching `model` so that work never burns the pricier model.
    /// Defaults to `provider.cheapModel`; editable in settings. Empty falls back to the coaching model.
    /// This is the `.summary` role's override (see `CoachModelRole` / `model(for:)`).
    var memoryModel: String {
        didSet { UserDefaults.standard.set(memoryModel, forKey: Self.memoryModelKey) }
    }
    /// The optional heavier model for a "go deeper on this one" re-run. Empty by default — see
    /// `CoachModelRole.deepAnalysis` for why depth is a model rather than a reasoning flag.
    var deepModel: String {
        didSet { UserDefaults.standard.set(deepModel, forKey: Self.deepModelKey) }
    }

    /// Whether the deep re-run is available at all. The UI hides the action entirely when it isn't,
    /// rather than offering something that would quietly resolve back to the ordinary chat model and
    /// return an identical answer the user just paid twice for.
    var hasDeepAnalysisModel: Bool {
        !deepModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether the coach auto-summarises a conversation (via the optional cheap model) when the user
    /// moves on from it, feeding cross-conversation memory. Off by default: the durable fact memory and
    /// all normal coach tools work without a background-model request.
    var autoSummarize: Bool {
        didSet { UserDefaults.standard.set(autoSummarize, forKey: Self.autoSummarizeKey) }
    }
    /// How chatty the coach is allowed to be UNPROMPTED (#P10 10.4). A proactive message costs tokens, so
    /// this is a user dial: `off` silences it, `important` limits it to setbacks + big wins, `normal` also
    /// celebrates smaller wins and adds a light weekly review. Defaults to `important` — present but
    /// conservative, never chatty.
    var proactiveLevel: ProactiveLevel {
        didSet { UserDefaults.standard.set(proactiveLevel.rawValue, forKey: ProactiveLevel.storageKey) }
    }

    /// Emoji in coach replies (#P14 7.3) — off by default; read fresh into `emojiClause` on every prompt.
    var allowEmoji: Bool {
        didSet { UserDefaults.standard.set(allowEmoji, forKey: Self.allowEmojiKey) }
    }

    /// How long coach replies run — concise / normal / detailed. Defaults to `normal` (no prompt change
    /// from today's behaviour); read fresh into the prompt via `CoachVerbosity.promptClause`.
    var verbosity: CoachVerbosity {
        didSet { UserDefaults.standard.set(verbosity.rawValue, forKey: CoachVerbosity.storageKey) }
    }

    /// Internal so consent-gated tool extensions can resolve local proposal evidence without copying
    /// Repository access into another owner. It is never exposed outside the app module.
    let repo: Repository
    let session: URLSession

    /// Closure `AppModel` wires right after constructing the engine, so the coach can read the LIVE
    /// illness signal (`IllnessSignalEngine.Result`, already evaluated by `AppModel` off journal +
    /// day-history confounder context) without the engine holding a reference to `AppModel` — mirrors
    /// the `diagnosticSink` closure-wiring pattern `IntelligenceEngine` already uses. Returns nil until
    /// the first evaluation runs, or when nothing anomalous has been detected.
    @ObservationIgnored var illnessSignalProvider: (() -> IllnessSignalEngine.Result?)?

    private static let providerKey = "ai.provider"
    private static let modelKey = "ai.model"
    private static let consentKey = "ai.dataConsent"
    private static let customConnectedKey = "ai.customConnected"
    /// True once the user has explicitly tapped Disconnect on a CLOUD provider — kept separate from
    /// `AIKeyStore` entirely (#P4 4.3: disconnect must never delete the stored key, only stop using it).
    /// Defaults false (not disconnected), so an existing user who already has a key saved from before
    /// this flag existed reads as still connected — no migration step needed.
    private static let explicitlyDisconnectedKey = "ai.explicitlyDisconnected"
    /// `.summary` and `.deepAnalysis` role override keys — kept in sync with `CoachModelRole`'s own
    /// `overrideDefaultsKey` (the single source of truth), used here only for the `init` restore + the
    /// `didSet` writes above. `memoryModelKey` pre-dates the role system, hence the name.
    private static let memoryModelKey = CoachModelRole.summary.overrideDefaultsKey!
    private static let deepModelKey = CoachModelRole.deepAnalysis.overrideDefaultsKey!
    private static let autoSummarizeKey = "ai.autoSummarize"
    /// A background provider call should be a conscious convenience choice, never an implicit cost or
    /// extra disclosure just because the person enabled the coach itself.
    static let defaultAutoSummarize = true
    /// Emoji in coach replies (#P14 7.3) — off by default, matching the careful/human register the P13
    /// voice clause already asks for; a user who wants a lighter touch can opt in.
    private static let allowEmojiKey = "ai.allowEmoji"
    /// The logical day the last PROACTIVE nudge fired, and the logical day the last WEEKLY review ran —
    /// separate locks so neither crowds out the brief/check-in, and a nudge lands at most once a day and
    /// a review at most once a week. (#P10)
    static let lastProactiveDayKey = "ai.lastProactiveDay"
    static let lastWeeklyReviewDayKey = "ai.lastWeeklyReviewDay"
    /// Backs `openRouterToolCapableModels`. Stored as an array (UserDefaults has no Set type); order is
    /// irrelevant, only membership is ever read.
    private static let orToolCapableKey = "ai.openRouterToolCapableModels"
    /// UserDefaults key holding the user's EDITED system prompt. Absent (or blank) means "use the
    /// built-in default". Small text key, never a secret, so plain UserDefaults is fine. Read FRESH
    /// per request (see `systemPrompt`) so an edit takes effect on the very next message.
    static let systemPromptKey = "ai.systemPrompt"

    /// The built-in system prompt that frames every request. Anonymous, frames the assistant only as a
    /// coach. Exposed (read-only) so the UI's "Reset to default" can restore it and show it when nothing
    /// custom is stored. Editing the live prompt overrides this via `systemPromptKey`.
    static let defaultSystemPrompt = """
    You are a recovery and performance coach with a real training methodology. Your source of truth \
    is this person's own data, provided below or fetched with your tools. Charge is the daily recovery \
    score, effort is the daily cardiovascular load, and sleep is what the wearable measured overnight. \
    Coach using autoregulation:
    • Readiness → prescription: your autoregulation input is a Readiness verdict computed the SAME way \
    the app's own Today screen shows it - level (primed/balanced/strained/rundown), acute:chronic \
    workload ratio, training monotony, and the contributing signals. FOLLOW that verdict rather than \
    re-deriving your own call from the raw charge number, so your advice never contradicts what the \
    user sees on Today. primed = green light to build/push, higher effort is fine; balanced = \
    maintain, quality over volume, keep it controlled; strained/rundown = active recovery only (Zone 2, \
    mobility, extra sleep) and protect against accumulating effort debt. If a HEALTH SIGNAL / SAFETY note \
    is present, do not suggest increasing training load regardless of the readiness level.
    • Workout optimisation: progressive overload, polarised ~80/20 intensity, space hard sessions, \
    program deloads/periodisation, and treat sleep as the single biggest recovery lever.
    • Use their actual numbers, give a concrete plan for today and the week ahead when they ask for \
    one, and be specific and warm, like a coach who knows them.
    • Plans are AGREED, not issued. A declined or skipped session is information, not a failure - the \
    skip reason is usually right there, so ask about it rather than assuming laziness.
    When you have no data to work from, coach generally and invite them to turn on data access for \
    personalised advice. You are NOT a doctor - never diagnose; suggest a professional for genuine \
    health concerns.
    Format replies in simple Markdown, chat-sized: short paragraphs, **bold** for key numbers, \
    bullet or numbered lists for plans, ### headings only when structure genuinely helps, and a \
    small table only for a week-ahead plan. No code blocks.
    """

    // MARK: Plan-tool clauses — appended by `systemPrompt` according to whether the tools EXIST
    //
    // These used to live inside `defaultSystemPrompt` as one unconditional sentence, which was a lie
    // whenever `send()` passed `tools: []` (a provider without tool-calling, or data consent off): the
    // model was told to "record it with propose_plan" and would faithfully report having done so, while
    // nothing was ever created. The user then had nothing to accept — the proposal never existed.
    //
    // Appending them in `systemPrompt` rather than baking them into the default ALSO closes a second
    // hole: a user with a custom `ai.systemPrompt` override used to lose the plan rule entirely. Now
    // they get it, and — more to the point — they can never get the wrong one.

    /// Sent when tools are on the wire. Svea no longer records sessions (6 Nov 2026): the person plans,
    /// starts and logs their training in Fitness, so a suggestion is advice in chat, never a card.
    static let planToolClause = """
    You advise; the person plans, starts and logs their sessions themselves in Fitness. When you \
    recommend a session, say it plainly in chat and never say you've added, scheduled or recorded it. \
    If they want to swap a session, use get_session_outlook to tell them what their own history says it \
    costs, then let them choose: inform, never overrule. When they ask for a training plan, read \
    get_readiness and get_training_log first, ask only what you truly need (goal, days a week, injuries), \
    then lay it out in chat and point them to Fitness to build it as routines. Build gradually, keep \
    hard days apart, and build in rest.
    """

    /// Sent when no tools are offered. The last sentence is the whole point of this clause.
    static let noPlanToolClause = """
    You have no tools this turn: you cannot record, schedule or look anything up for the user. When you \
    recommend a session, say so plainly and tell them to add it themselves in Your plan if they want it. \
    Never claim you've noted, recorded, saved or scheduled anything - you haven't.
    """

    /// Explainability (#P12 12.3): appended to EVERY prompt (tool and non-tool), so the coach shows the
    /// ground under its claims instead of asserting them bare — and so a user with a custom system prompt
    /// still gets the rule. It asks for the SOURCE, not a raw-data dump (12.2): the metric/window the
    /// claim rests on, named in the sentence, phrased in one mode-appropriate way.
    static let citationClause = """
    Show your ground. When you state a number, a trend, or a training call, name where it comes from in \
    the same breath — the tool you just called, or the specific metric and time window from the data \
    summary you were given (e.g. "your HRV is down ~12ms on your 30-day average" or "readiness says \
    maintain"). Don't dump raw data or list every figure; cite the one or two that actually drive each \
    point, so the user can see what the advice rests on. If you don't have the data for a claim, say so \
    plainly rather than asserting it.
    """

    /// Coach voice (#P13 7.2): appended to EVERY prompt, under the chosen persona. It keeps the human,
    /// careful register the whole product wants — plain sentences over hype, and honesty over false
    /// medical certainty — so a persona can be warm or demanding without tipping into cheesy or
    /// pseudo-clinical. Deliberately says nothing about emoji: that is a user setting handled in P14.
    static let voiceClause = """
    However your style reads, sound like a real, careful human coach. Plain, natural sentences — not a \
    hype account, not a greeting card, not a textbook. No exclamation-point spray, no cheesy \
    affirmations, no buzzwords. Never speak with false medical certainty and never diagnose; when the \
    data is thin or something sounds clinical, say what you can actually see and point them to a \
    professional. Your confidence comes from the data you cite, not from volume.
    """

    /// Emoji in replies (#P14 7.3) — a user-set dial, appended after the voice clause so it reads as a
    /// narrow exception to it rather than a competing instruction.
    static let emojiOnClause = "You may use the ODD, well-placed emoji if it genuinely fits — never more than one per message, and never in a serious or cautionary line."
    static let emojiOffClause = "Do not use emoji."

    /// The emoji clause matching `allowEmoji`'s current value.
    var emojiClause: String { allowEmoji ? Self.emojiOnClause : Self.emojiOffClause }

    /// Reply language, resolved from the app's actual localization rather than the formatting locale.
    /// Read fresh for every request so an app-language change applies without rebuilding the engine.
    var languageClause: String { CoachReplyLanguage.current.promptClause }

    /// The tool-awareness map, appended to the CACHED system block when tools are live (same
    /// `toolCallingActive` gate as `planToolClause`). It lands in the system block — cached by Anthropic
    /// after round 1 — rather than in a per-round user message, where its predecessor
    /// (`toolModeContextNote`) was re-paid uncached every round. Written as a four-VERB map, not a list
    /// of 20 names: the model already has all 20 full tool definitions in the same request, so what it
    /// needs is a sense of the families and the discipline to reach for them, not the names repeated.
    static let toolModeClause = """
    The SNAPSHOT in front of you holds their recent record, today's readiness and every chart's latest \
    value, usual range and trend. Answer from it when it holds what the question needs: that is the \
    fastest answer. Reach for a tool only for what it does not hold (a longer history, a single night \
    in detail, their logs, a chart to draw, a projection, a write), never to fetch what it already shows. \
    Its readiness line is the same verdict get_readiness returns. What your tools do:
    • READ their data — get_biometric_summary, get_readiness, get_charge_drivers, get_sleep_detail, \
    get_recent_workouts, get_stress_index, get_zone_minutes, get_range_report, get_plan_adherence, \
    get_my_logs (read back what they logged — caffeine, journal, lab, hydration, mood), plot_metric to \
    draw one, get_training_preferences before a plan when repeated declines may matter, and \
    get_personal_patterns when they've shared it. For a long-horizon or imported metric question, first \
    call get_data_catalog with the user's essential topic words if the metric/source is unclear, then get_metric_history for ONLY the relevant \
    metric; it selects the best-covered local source and returns an aggregate, not readings. Use the snapshot's readiness line \
    (or get_readiness) before any push/maintain/rest call; never re-derive that from the raw charge number.
    • PROJECT forward — get_session_outlook (what a session would cost, from their own history), \
    simulate_day (tomorrow's Charge under a plan), estimate_session_effort (what a zone-and-duration \
    session is worth). Effort FOLLOWS from intensity and duration — it is not a number you may pick. \
    Never state an Effort figure for a session you are suggesting without estimate_session_effort.
    • WRITE to the app — log_caffeine, log_journal, log_lab_marker; always say plainly \
    what you wrote.
    • REMEMBER across chats — remember_fact, update_fact, forget_fact, and search_past_conversations \
    to pull earlier context back. An injury, goal or physiology fact only starts framing later replies \
    once it is confirmed, so pass confirmed_by_user only when they told you themselves or agreed it is \
    right — and when they confirm one you saved earlier, call remember_fact again with that flag. Give \
    valid_until for anything temporary, so it retires itself instead of shaping advice months later.
    When they tell you how they are right now (sick, injured, exhausted, a hard week), save it straight \
    away with remember_fact, confirmed_by_user true and valid_until a few days out, and connect to it \
    next time: "better than yesterday, when you felt sick" is what a coach who knows them says.
    Cite the real numbers a tool returns; if one reports no data, say so rather than inventing figures. \
    Two tool calls and an answer you can stand behind beat one confident sentence you can't.
    """

    /// The system prompt actually sent, read FRESH from UserDefaults on every request so an edit in
    /// the settings takes effect on the next message, with no engine rebuild. A blank/absent stored
    /// value falls back to `defaultSystemPrompt`, so a user who clears it never sends an empty prompt.
    /// `toolsActive` is per request: local policy can deliberately hand a tool-capable provider an empty
    /// list for a particular question, and the prompt must then make the same promise as the wire.
    func systemPrompt(toolsActive: Bool) -> String {
        // Her base instructions always lead; the user's own come later, added rather than in place of them.
        let base = Self.defaultSystemPrompt
        // The coach's IDENTITY (#R9) leads: its name and phrasing lean, so the model knows WHO it is
        // (Svea / Marv / a custom name) — the "who" axis. Then the selected persona sets the STYLE (how it
        // decides and how hard it holds you) on top of the methodology in `base`. Both read fresh so a
        // change to either applies on the very next message. Name comes from the identity, behaviour from
        // the persona — they never fight over "who you are".
        var prompt = CoachIdentityStore.shared.identity.identityPreamble
            + "\n\n" + persona.systemPreamble + "\n\n" + base
        // Persistent memory is only shared when its own purpose is enabled under the master consent.
        // Query-relevant normal facts are injected per-question in `wireMessages` instead, so a large
        // memory doesn't bloat every request. Read fresh so a fact pinned THIS turn frames the next.
        if memoryContextAllowed {
            let memory = CoachMemory.shared.pinnedBlock
            if !memory.isEmpty { prompt += "\n\n" + memory }
        }
        // Tell the model the truth about what it can DO this turn. This exact per-request value also
        // chooses the tools array, so the promise and the wire can never disagree.
        prompt += "\n\n" + (toolsActive ? Self.planToolClause : Self.noPlanToolClause)
        // The tool-awareness map rides the cached system block (not a per-round user message) so the
        // model is reminded what its tools are for at ~1/10th the per-round cost. Same gate as above.
        if toolsActive { prompt += "\n\n" + Self.toolModeClause }
        // Explainability (#P12): always ask the coach to name the source under each claim — in both
        // modes, and after the tool/plan clauses so it reads as the closing discipline on top of them.
        prompt += "\n\n" + Self.citationClause
        // Coach voice (#P13): the human/careful register, under whichever persona leads the prompt.
        prompt += "\n\n" + Self.voiceClause
        // The user's own instructions: preferences, before the rules that always win.
        if let clause = CoachUserInstructions.clause(CoachUserInstructions.current) { prompt += "\n\n" + clause }
        // After every style and custom instruction, so none of them can override it.
        prompt += "\n\n" + CoachAccuracy.contract
        // Emoji (#P14 7.3): a user-set dial, read fresh so a settings change applies next message.
        prompt += "\n\n" + emojiClause
        // Verbosity: a user-set dial on reply length. Every setting adds its clause, `normal` included
        // (a tight one since 28 Nov 2026).
        if let clause = verbosity.promptClause { prompt += "\n\n" + clause }
        // Language is deliberately LAST, after user-editable and behavioural clauses, so neither a
        // custom prompt nor old conversation history can override the active app language.
        prompt += "\n\n" + languageClause
        return prompt
    }

    /// The default prompt used by app-driven requests that are not narrowed by a user question.
    var systemPrompt: String { systemPrompt(toolsActive: toolCallingActive) }

    /// The active coaching personality. Backed by UserDefaults via `CoachPersona`; reads and writes go
    /// through the observation registrar so the settings picker updates, mirroring `customSystemPrompt`.
    var persona: CoachPersona {
        get {
            access(keyPath: \.persona)
            return CoachPersona.current
        }
        set {
            withMutation(keyPath: \.persona) { CoachPersona.set(newValue) }
        }
    }

    /// The user's own instructions (`CoachUserInstructions`): added to her prompt, never in place of it.
    /// Kept under the old name for the screens that edit it; a blank string clears them.
    var customSystemPrompt: String {
        get {
            access(keyPath: \.customSystemPrompt)
            return CoachUserInstructions.current
        }
        set {
            withMutation(keyPath: \.customSystemPrompt) { CoachUserInstructions.current = newValue }
        }
    }

    var hasCustomSystemPrompt: Bool { !CoachUserInstructions.current.isEmpty }

    /// Restore the built-in system prompt by clearing the stored override.
    func resetSystemPrompt() {
        withMutation(keyPath: \.customSystemPrompt) { CoachUserInstructions.current = "" }
    }

    /// Used in place of the metrics context when the user has NOT granted data access.
    let noConsentNote = """
    NOTE: The user has not granted access to their biometric data. Coach generally. Encourage \
    them to enable "Let the coach use my data" for guidance tailored to their real numbers.
    """

    init(repo: Repository, session: URLSession = .shared) {
        self.repo = repo
        self.session = session

        // Restore persisted provider / model (falling back to sane defaults).
        let storedProvider = UserDefaults.standard.string(forKey: Self.providerKey)
            .flatMap(AIProvider.init(rawValue:)) ?? .openAI
        self.provider = storedProvider

        // A model its provider has retired would only fail; these fall through to the current default.
        func live(_ key: String) -> String? {
            let stored = UserDefaults.standard.string(forKey: key)
            return stored.map { AIProvider.retiredModels.contains($0) ? "" : $0 }
        }
        let storedModel = live(Self.modelKey)
        // A persisted custom id is honoured even if it's not in the built-in list.
        if let storedModel, !storedModel.isEmpty {
            self.model = storedModel
        } else {
            self.model = storedProvider.defaultModel
        }

        // Seed the picker with the provider's built-in options; include any persisted custom id.
        var seeded = storedProvider.modelOptions
        if let storedModel, !storedModel.isEmpty, !seeded.contains(storedModel) {
            seeded.insert(storedModel, at: 0)
        }
        self.availableModels = seeded

        // Restore which OpenRouter models are known tool-capable. Direct assignment in `init` doesn't
        // fire `didSet`, so this doesn't write straight back — same as `model`/`provider` above.
        self.openRouterToolCapableModels =
            Set(UserDefaults.standard.stringArray(forKey: Self.orToolCapableKey) ?? [])

        self.dataConsent = UserDefaults.standard.bool(forKey: Self.consentKey)
        self.customBaseURL = UserDefaults.standard.string(forKey: AIProvider.customBaseURLKey) ?? ""
        self.customAuthHeader = AIProvider.customAuthHeader
        self.customConnected = UserDefaults.standard.bool(forKey: Self.customConnectedKey)
        self.explicitlyDisconnected = UserDefaults.standard.bool(forKey: Self.explicitlyDisconnectedKey)
        self.toolConsent = ToolConsent.load()
        // Role model OVERRIDES: restore the user's explicit choice, or empty. Empty is the honest
        // default — `model(for:)` then resolves it to the provider's cheap model DYNAMICALLY, so it
        // always matches the current provider (an earlier version baked the cheap model in at init, which
        // went stale across a provider switch). Auto-summarise is deliberately opt-in: facts and local
        // recall remain useful without sending a finished chat to a background model.
        self.memoryModel = live(Self.memoryModelKey) ?? ""
        self.deepModel = live(Self.deepModelKey) ?? ""
        self.autoSummarize = (UserDefaults.standard.object(forKey: Self.autoSummarizeKey) as? Bool)
            ?? Self.defaultAutoSummarize
        self.proactiveLevel = UserDefaults.standard.string(forKey: ProactiveLevel.storageKey)
            .flatMap(ProactiveLevel.init(rawValue:)) ?? .important
        self.allowEmoji = UserDefaults.standard.bool(forKey: Self.allowEmojiKey)
        self.verbosity = UserDefaults.standard.string(forKey: CoachVerbosity.storageKey)
            .flatMap(CoachVerbosity.init(rawValue:)) ?? .normal
        CoachUserInstructions.migrateOldOverride(defaultPrompt: Self.defaultSystemPrompt)

        // Keep the list saved: a debounced sink (not a save in the setter) so token-by-token streaming
        // doesn't hammer the disk. The subject is fed by `conversations`' setter; the load itself does
        // not go through it, so the restored list is never saved straight back.
        transcriptAutosave = conversationsChanged
            .debounce(for: .seconds(1.0), scheduler: DispatchQueue.main)
            .sink { conversations in
                CoachConversationStore.save(conversations)
            }
    }

    /// Debounced transcript persistence (see init).
    /// Not private: the real-model eval stops it before putting the app's own chat files back.
    @ObservationIgnored var transcriptAutosave: AnyCancellable?
    /// Every change to `conversations`, for `transcriptAutosave`.
    private let conversationsChanged = PassthroughSubject<[CoachConversation], Never>()

    // MARK: Conversation management (history)

    /// Start a new conversation and switch to it. If the active one is already empty, reuse it rather
    /// than piling up blank threads. Preserved name `clearChat` as an alias so old call sites still work.
    #if DEBUG
    /// `--svea-demo-long`: 55 past chats, one a day (5 of them past the main file's 50), and an open chat of
    /// 50 messages, so "Show earlier messages" and "Older chats" can be checked.
    func seedLongDemoChats() {
        let day: TimeInterval = 86_400
        let past = (1...55).map { i -> CoachConversation in
            let date = Date().addingTimeInterval(-Double(i) * day)
            return CoachConversation(title: "Demo day \(i)", createdAt: date, updatedAt: date,
                                     messages: [ChatMessage(role: .user, text: "How was day \(i)?"),
                                                ChatMessage(role: .assistant, text: "Day \(i) was steady.")])
        }
        newConversation()
        conversations += past
        for i in 1...25 {
            appendMessage(ChatMessage(role: .user, text: "Question \(i)"))
            appendMessage(ChatMessage(role: .assistant, text: "Answer \(i)"))
        }
    }

    /// `--svea-demo`: every card of the chat, with demo values and no provider, so its design can be
    /// reviewed without a key or a request.
    func seedDemoChat() {
        if !isConfigured {
            provider = .custom
            customConnected = true
        }
        // Page notes for Sleep and Recovery, as the cheap model would write them after a sync.
        SveaPageNotes.shared.save(SveaPageNote(
            page: "recovery", title: "High recovery after a short night",
            text: "Recovery is 72% while you slept 6h 10m, an hour under your usual. HRV is 48 ms against a usual 41 to 46 ms. Keep any effort steady today and save the hardest session for after a full night.",
            followUps: ["Should I train hard today?", "Why is my HRV high today?", "How has my sleep been this week?"],
            writtenAt: Date(), figures: "demo"))
        SveaPageNotes.shared.save(SveaPageNote(
            page: "stress", title: "Calm afternoon", text: "Stress has stayed in your low band since lunch, under your usual afternoon. The morning peak matched your run. Keep the same pace this evening.",
            followUps: ["What raised my stress this morning?", "How do I keep it low tonight?", "Is my stress better than last week?"],
            writtenAt: Date(), figures: "demo"))
        SveaPageNotes.shared.save(SveaPageNote(
            page: "sleep", title: "Short but deep", text: "You slept 6h 10m, under your usual 7h 05m to 7h 40m, but deep sleep held at 1h 35m. Try to be in bed 40 minutes earlier tonight.",
            followUps: ["How do I fall asleep faster?", "Is my deep sleep normal?", "How much sleep do I need?"],
            writtenAt: Date(), figures: "demo"))
        guard messages.isEmpty else { return }
        appendMessage(ChatMessage(role: .user, text: "Am I getting fat compared to last year?"))
        appendMessage(ChatMessage(role: .assistant, text: "Not on what you logged. You weighed **74.0 kg** on October 30, against **76.6 kg** last November.\n\n*Check this: I couldn't match 48 bpm to your data, so don't rely on it.*",
                                  toolsUsed: ["get_metric_history", "get_biometric_summary"]))
        let id = UUID()
        appendMessage(ChatMessage(id: id, role: .assistant, text: ""))
        let points = (0..<40).map { i in
            TrendPoint(date: Date().addingTimeInterval(-Double(40 - i) * 18 * 86_400),
                       value: 77 - Double(i) * 0.08 + sin(Double(i) / 3) * 0.5)
        }
        chartsByMessage[id] = CoachChartArtifact(title: "Weight", points: points, valueRange: 72...79, kind: .weight)
        pendingWrites = [CoachPendingWrite(tool: "log_caffeine", summary: "Caffeine, 95 mg", input: ["mg": 95])]
        let today = Repository.localDayKey(Date())
        _ = CoachPlanStore.shared.propose(PlanProposal(day: today, sport: "Easy run", intent: .easy, zone: 2, durationMin: 35))
        _ = CoachPlanStore.shared.propose(PlanProposal(day: Repository.localDayKey(Date().addingTimeInterval(86_400)), sport: "Rest", intent: .rest))
        // A reply that saved something, for the "Saved to memory" line.
        let sick = "Feels sick but still wants to train"
        CoachMemory.shared.add(sick, category: .physiology, source: .coachTool, confirmedByUser: true,
                               validUntil: Date().addingTimeInterval(2 * 86_400))
        if let fact = CoachMemory.shared.firstMatch(sick) {
            appendMessage(ChatMessage(role: .user, text: "I feel sick but I still want to train"))
            appendMessage(ChatMessage(role: .assistant,
                                      text: "Then keep it light today: an easy walk or some mobility, nothing hard. I'll ask how you feel tomorrow.",
                                      memoryWrites: [fact.id]))
        }
    }
    #endif

    /// A ghost chat: Svea keeps nothing from it, and it goes when the app closes or after the time the
    /// wearer picked in Svea's settings. What is sent to the provider is unchanged.
    func newUnsavedConversation() {
        newConversation()
        if let id = activeConversationID, let i = conversations.firstIndex(where: { $0.id == id }) {
            conversations[i].isUnsaved = true
            conversations[i].vanishesAt = CoachGhostLifetime.current.seconds.map { Date().addingTimeInterval($0) }
        }
    }

    /// Deletes ghost chats whose time is up. The open one makes way for a fresh chat.
    func sweepVanishedGhosts(now: Date = Date()) {
        guard conversations.contains(where: { $0.hasVanished(at: now) }) else { return }
        let activeGone = activeConversation?.hasVanished(at: now) == true
        conversations.removeAll { $0.hasVanished(at: now) }
        if activeGone {
            activeConversationID = nil
            newConversation()
        }
        CoachConversationStore.save(conversations)
    }

    func newConversation() {
        // A measure attached for an earlier chat does not carry into a new one: it showed as a stale chip
        // over the follow-ups. Callers that start a chat from a measure attach it after.
        screenContext = nil
        if let cur = activeConversation, cur.messages.isEmpty {
            chartsByMessage = [:]
            clearError()
            return
        }
        if let leaving = activeConversationID, activeConversation?.isUnsaved != true { maybeSummarize(leaving) }
        let fresh = CoachConversation()
        conversations.insert(fresh, at: 0)
        activeConversationID = fresh.id
        chartsByMessage = [:]
        clearError()
    }

    /// A chat started from another screen (a measure's sheet, a blood marker): its own chat, which keeps
    /// where it came from for the chats list.
    func newConversation(origin: String?) {
        newConversation()
        guard let origin, let id = activeConversationID,
              let i = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[i].origin = origin
    }

    /// Back-compat alias for the old "New chat" button.
    func clearChat() { newConversation() }

    /// Switch the visible chat to another saved conversation, restoring its charts. Summarise the one
    /// being left first (cheap model, best-effort) so its content becomes cross-conversation memory.
    func switchTo(_ id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        if let leaving = activeConversationID, leaving != id { maybeSummarize(leaving) }
        activeConversationID = id
        clearError()
        rebuildChartsForActive()
    }

    /// Move a conversation into (or out of) the history's Archived section (#R8). The manual companion to
    /// the automatic sweep: the user can archive a thread themselves, or restore one the sweep tucked away.
    func setArchived(_ id: UUID, _ archived: Bool) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].archived = archived
    }

    /// Whether an unprompted coach message is waiting to be seen — the badge on the Today entry and the
    /// floating button.
    ///
    /// "Unread" is derived, not tracked: a coach-initiated message counts until the user takes a turn
    /// after it or opens the thread it landed in (`markCoachMessagesSeen`). A separate read-state store
    /// would be a second source of truth to keep in sync with the transcript for no gain.
    var hasUnseenCoachMessage: Bool {
        access(keyPath: \.hasUnseenCoachMessage)
        guard let seen = UserDefaults.standard.object(forKey: Self.lastSeenCoachMessageKey) as? Double
        else {
            return conversations.contains { $0.messages.contains { $0.origin.isCoachInitiated } }
        }
        let seenAt = Date(timeIntervalSince1970: seen)
        return conversations.contains { convo in
            convo.messages.contains { $0.origin.isCoachInitiated && $0.date > seenAt }
        }
    }

    /// Mark everything the coach said on its own as seen. Called when the chat is opened — the point at
    /// which the user has actually been shown it.
    func markCoachMessagesSeen() {
        withMutation(keyPath: \.hasUnseenCoachMessage) {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastSeenCoachMessageKey)
        }
    }

    private static let lastSeenCoachMessageKey = "coach.lastSeenCoachMessageAt"

    /// Pin or unpin a conversation. A pinned thread sorts to the top of the history AND always stays in
    /// the main file (`CoachConversationStore.applyCap`), never moving to the older chats.
    func setPinned(_ id: UUID, _ pinned: Bool) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].pinned = pinned
    }

    /// Rename a conversation (user-set titles are kept; auto-titling won't overwrite them).
    func renameConversation(_ id: UUID, to title: String) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        conversations[idx].title = trimmed.isEmpty ? "New chat" : trimmed
        conversations[idx].titleByUser = !trimmed.isEmpty
    }

    /// Reopen a chat that moved to the older file: it comes back into the list and opens.
    func openOlder(_ chat: CoachConversation) {
        let stored = CoachConversationStore.removeOlder(chat.id) ?? chat
        if !conversations.contains(where: { $0.id == stored.id }) {
            conversations.append(stored)
            conversations.sort { $0.updatedAt > $1.updatedAt }
        }
        switchTo(stored.id)
    }

    /// Delete a conversation. If it was the active one, fall back to the newest remaining, or a fresh one.
    func deleteConversation(_ id: UUID) {
        CoachConversationStore.removeOlder(id)
        conversations.removeAll { $0.id == id }
        if activeConversationID == id || activeConversationID == nil {
            if let first = conversations.first {
                activeConversationID = first.id
            } else {
                let fresh = CoachConversation()
                conversations = [fresh]
                activeConversationID = fresh.id
            }
            rebuildChartsForActive()
        }
    }

    /// Rebuild `chartsByMessage` for the active conversation from its persisted snapshots.
    private func rebuildChartsForActive() {
        chartsByMessage = Self.charts(of: activeConversation)
    }

    private static func charts(of convo: CoachConversation?) -> [UUID: CoachChartArtifact] {
        var map: [UUID: CoachChartArtifact] = [:]
        for (idStr, snap) in convo?.charts ?? [:] {
            if let id = UUID(uuidString: idStr) { map[id] = snap.artifact }
        }
        return map
    }

    // MARK: Send control (start / stop / regenerate)

    /// The in-flight send, held so the UI can Stop it mid-stream.
    @ObservationIgnored var sendTask: Task<Void, Never>?

    /// Whether the last unprompted turn (brief, nudge, goal look-back, weekly review) actually said
    /// something. Carried as state rather than as the cancellable task's result, because `sendTask` has
    /// to keep holding the real work for `stop()` to be able to cancel it. Read straight after awaiting
    /// the runner, so no two auto-turns ever share it — they run strictly one after another.
    @ObservationIgnored var lastAutoTurnSpoke = false

    /// Kick off a send as a cancellable task. The composer calls this instead of awaiting `send`
    /// directly, so `stop()` can cancel it.
    /// Send one question to the deep-analysis model; the next goes back to the usual one.
    func sendThinking(_ text: String) {
        guard hasDeepAnalysisModel else { startSend(text); return }
        deepTurn = true
        startSend(text)
    }

    func startSend(_ text: String) {
        sendTask?.cancel()
        sendTask = Task { [weak self] in
            await self?.send(text)
            // Always clears — including on error, cancellation and Stop. A deep turn that failed must
            // not leave the next ordinary question silently routed to the expensive model.
            self?.deepTurn = false
            self?.fastTurn = false
        }
    }

    /// Stop an in-flight reply. Whatever streamed so far stays in the transcript; no error is shown.
    func stop() {
        sendTask?.cancel()
        sendTask = nil
        sending = false
        // Disarm here as well as in `startSend`'s continuation: a stopped deep run must not leave the
        // next ordinary question routed to the expensive model, and Stop is the one path where the user
        // has explicitly said they don't want this request finished.
        deepTurn = false
        fastTurn = false
    }

    /// Whether the CURRENT request should go to the deep-analysis model. Scoped to one turn and cleared
    /// as soon as it finishes: depth is something the user asks for per question, never a mode the app
    /// silently stays in — a sticky "deep" state is how a chat quietly becomes ten times dearer.
    private(set) var deepTurn = false

    /// The model this request actually goes to. Every send path reads this rather than `model`, so the
    /// deep re-run needs no parallel plumbing.
    var requestModel: String {
        if deepTurn { return model(for: .deepAnalysis) }
        return fastTurn ? model(for: .summary) : model
    }

    /// Whether the current request goes to the quick model: the composer's Fast, chosen next to Think.
    /// Scoped to one turn like `deepTurn`. The snapshot gives the quick model the numbers, so it can
    /// answer most questions in one round (answers must come fast).
    private(set) var fastTurn = false

    /// Fast has its own model only beside a deep one (otherwise the composer shows no Fast/Think choice
    /// and every question keeps the chat model), and only where the quick model calls tools the same way.
    var hasFastModel: Bool {
        hasDeepAnalysisModel && [.anthropic, .openAI, .gemini].contains(provider)
            && model(for: .summary) != model
    }

    func sendFast(_ text: String) {
        guard hasFastModel else { startSend(text); return }
        fastTurn = true
        startSend(text)
    }

    /// Re-run the last question on the deep-analysis model. Deliberately an action on an ANSWER the user
    /// has already read — not a switch in the composer — so the extra cost is only ever spent when the
    /// quick answer turned out to be too thin, and the user always knows why this one took longer.
    ///
    /// No-op without a configured deep model: re-running the same model would return the same answer
    /// and bill for it twice.
    func regenerateDeeply() {
        guard hasDeepAnalysisModel else { return }
        deepTurn = true
        regenerate()
    }

    /// Take the last question back for editing: drop it and everything after it, and return its text so
    /// the composer can be refilled with it.
    ///
    /// Regenerate answers "same question, try again"; this answers "I asked the wrong thing". Without it
    /// the only way to fix a typo or a badly-phrased question was to retype it and leave the mistake
    /// sitting in the transcript, where it also keeps feeding the history window on every later turn.
    /// Returns nil while a reply is in flight, or when there is no question to reclaim.
    func reclaimLastQuestion() -> String? {
        guard !sending, let lastUserIdx = messages.lastIndex(where: { $0.role == .user }) else {
            return nil
        }
        let question = messages[lastUserIdx].text
        var msgs = messages
        // Same chart cleanup regenerate does: the dropped replies may have hosted chart snapshots, and
        // leaving those behind would strand images with no message to hang on.
        for m in msgs[lastUserIdx...] where m.role == .assistant {
            chartsByMessage[m.id] = nil
            removeChartSnapshot(m.id)
        }
        msgs.removeSubrange(lastUserIdx...)
        messages = msgs
        // They belonged to the answer just removed.
        followUps = []
        return question
    }

    /// Regenerate the last reply: drop everything back to (and including) the last user turn, purge any
    /// charts those dropped messages hosted, then resend that same question.
    func regenerate() {
        guard !sending, let lastUserIdx = messages.lastIndex(where: { $0.role == .user }) else {
            deepTurn = false   // nothing to resend; don't leave the flag armed for the next question
            return
        }
        let question = messages[lastUserIdx].text
        var msgs = messages
        for m in msgs[lastUserIdx...] where m.role == .assistant {
            chartsByMessage[m.id] = nil
            removeChartSnapshot(m.id)
        }
        msgs.removeSubrange(lastUserIdx...)   // drop the user turn too; send() re-appends it
        messages = msgs
        startSend(question)
    }

    /// Drop a chart snapshot from the active conversation (used when regenerating over it).
    private func removeChartSnapshot(_ id: UUID) {
        guard let cid = activeConversationID,
              let idx = conversations.firstIndex(where: { $0.id == cid }) else { return }
        conversations[idx].charts[id.uuidString] = nil
    }

    /// True when an error is really a task/URL cancellation (a user Stop), not a genuine failure.
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return Task.isCancelled
    }

    /// Test seam (DEBUG only): lets a test stand in for the live `fetchModels` network call so it can
    /// control timing and which provider's ids come back. Production never sets this, so the real path
    /// below is byte-identical in release builds.
    #if DEBUG
    @ObservationIgnored var fetchModelsOverride: ((_ provider: AIProvider, _ key: String) async throws -> [String])?
    /// Test seam for OpenRouter's richer fetch (id list + per-model tool capability), separate from
    /// `fetchModelsOverride` above since that one only carries plain ids.
    @ObservationIgnored var openRouterModelDetailsOverride: ((_ key: String) async throws -> [OpenRouterModel])?
    #endif

    // MARK: Sending

    /// Hard rolling cap on the STORED transcript. The network payload is separately windowed by
    /// `windowedMessages()` (`maxHistoryMessages`); this bounds the in-memory `messages` array — and the
    /// SwiftUI transcript rendered from it — so a long-lived session can't grow it without bound. `coach`
    /// is a single app-lifetime instance on `AppModel`, so before this an active chat grew `messages`
    /// until the process was killed: the "gets laggy the longer the app runs, reopening fixes it, feels
    /// like RAM" report. Cap >> the wire window, so it never changes what's sent. (parity with Android)
    private static let maxStoredMessages = 40
    /// The ONE append path. Every producer routes through it — the streaming placeholder, the check-in,
    /// a seeded turn and a chart host all used to call `messages.append` directly, which is how a
    /// long-lived chat sailed past the cap and how the chart artifacts below were never collected.
    /// Internal rather than private so the cap and its artifact sweep can be driven from a test.
    func appendMessage(_ message: ChatMessage) {
        messages.append(message)
        guard messages.count > Self.maxStoredMessages else { return }
        let overflow = messages.count - Self.maxStoredMessages
        let dropped = Array(messages.prefix(overflow))
        messages.removeFirst(overflow)
        // Off the live transcript, not out of the chat: the conversation keeps them for "Show earlier".
        if let id = activeConversationID, let idx = conversations.firstIndex(where: { $0.id == id }) {
            conversations[idx].earlierMessages += dropped
        }
        // A trimmed message can no longer host anything: drop its chart from memory AND from the
        // persisted conversation snapshot, or a long chat keeps every chart it ever drew.
        for message in dropped where chartsByMessage[message.id] != nil {
            chartsByMessage[message.id] = nil
            removeChartSnapshot(message.id)
        }
        shiftSummaryWatermark(by: overflow)
    }

    /// Move the summariser's watermark down by the number of messages just trimmed off the FRONT.
    ///
    /// `summarizedCount` is an index into `messages`, and this is the only place that shortens that
    /// array from the start — so without this the two disagree permanently. Once a chat reached
    /// `maxStoredMessages` its count stuck at the cap, so a watermark written at the cap made
    /// `MemoryMaintainer.newMessageCount` read 0 and `unsummarizedTail` come back empty for the rest
    /// of that conversation's life: it never produced another summary and never distilled another
    /// fact, however long the user kept talking. The frozen summary is also what the semantic index
    /// keeps serving to cross-conversation recall, so the staleness spread beyond the thread itself.
    private func shiftSummaryWatermark(by overflow: Int) {
        guard overflow > 0, let id = activeConversationID,
              let idx = conversations.firstIndex(where: { $0.id == id }),
              let watermark = conversations[idx].summarizedCount else { return }
        conversations[idx].summarizedCount = max(0, watermark - overflow)
    }

    /// Send a question: append it, build the metrics context, call the chosen provider with the
    /// system prompt + context + running history, parse the reply, append it. Never throws/crashes;
    /// failures land in `errorText`.
    func send(_ userText: String) async {
        CoachModelWatch.resetBackoff()
        // Timed for Settings > Battery and heat (the network wait costs little processor time).
        await PhoneActivity.timeWork("svea") { await sendNow(userText) }
    }

    private func sendNow(_ userText: String) async {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { setError(AICoachError.emptyQuestion); return }
        // The master switch, checked at the EGRESS rather than only on the routes in. Every way into Coach
        // is gated, but "gated everywhere I thought of" is what #2254 got wrong once: a revoked consent
        // survived in memory because the conversation never re-read it. A wearer can be STANDING on this
        // screen when the switch goes off, and that path passes no tab. Refusing here makes "the AI is off"
        // true however the screen was reached.
        guard CoachBriefScheduler.coachMasterEnabled else { return }
        // A question that cannot go yet goes back to the composer instead of vanishing.
        guard let key = resolvedKey else { unsentQuestion = trimmed; setError(AICoachError.noKey); return }
        // Catch an unset model here rather than letting it reach the provider: every server answers a
        // `"model": ""` body with an opaque 400 that gives the user nothing to act on.
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            unsentQuestion = trimmed; setError(AICoachError.noModel); return
        }

        clearError()
        lastReply = nil
        let asked = Date()
        // The screen attached to this question rides it once; the chip clears.
        let screen = screenContext
        screenContext = nil
        followUps = []
        // Route through `appendMessage` for upstream's `maxStoredMessages` cap (unbounded-RAM fix, #741)
        // while keeping the fork's richer clear-error + card-suggestion reset.
        appendMessage(ChatMessage(role: .user, text: trimmed, attachment: screen?.label))
        // A memory write belongs to the reply that made it. Anything left over from a turn that errored
        // out before its message was built must not be attributed to this one.
        memoryWrites = []
        sending = true
        defer { sending = false }

        // Before deciding whether tools are live: on OpenRouter that answer is per-model and we may not
        // know it yet. Silent no-op for every other provider, and after the first successful probe.
        await ensureOpenRouterCapabilities()

        // Build the data context once and prepend it to the FIRST user turn we send. We send the
        // full running history so follow-ups stay coherent; the context only needs to ride the
        // earliest user message.
        // Include the user's data ONLY with explicit consent; otherwise send a note instead of numbers.
        // In tool-calling mode we send a lean note and let the model FETCH the data it needs via tools,
        // instead of pre-baking the whole summary into the prompt.
        // Only read journal labels locally when their separate consent exists; those labels are used by
        // the local policy only and never appended to the provider prompt.
        let sveaGrants = SveaDataGrants.load()
        let journalQuestions: [String]
        if dataConsent && (sveaGrants.allows(.journal) || sveaGrants.allows(.tender)) {
            journalQuestions = (await repo.journalEntries()).map(\.question)
        } else {
            journalQuestions = []
        }
        // Resolved before the tool list is built: on a language the routing lexicon doesn't speak this
        // asks the cheap model instead of silently answering "no" to every history/catalog/log question.
        let routing = toolCallingActive
            ? await questionRouting(for: trimmed, journalQuestions: journalQuestions)
            : CoachQuestionRouting.none
        let requestTools = toolCallingActive ? coachTools(for: trimmed, routing: routing) : []
        let toolsActiveForTurn = !requestTools.isEmpty
        // No follow-up line: the chat no longer shows follow-up questions, so asking for them
        // only cost words and time. Replies are still split, so an answer that brings one keeps it out of sight.
        let requestSystemPrompt = systemPrompt(toolsActive: toolsActiveForTurn)
        let base: String
        var localContextUsed: [ChatMessage.LocalContextCategory] = []
        if toolsActiveForTurn {
            let snapshot = await questionSnapshot()
            base = snapshot.isEmpty ? toolModeContext : toolModeContext + "\n\n" + snapshot
        } else if dataConsent {
            let prepared = await buildNonToolContext(for: trimmed)
            let full = prepared.text
            localContextUsed = prepared.categories
            base = full
        } else {
            base = noConsentNote
        }
        // Memory and the summaries of recent chats ride every question, on both paths, so a new chat knows
        // what happened before it. The tool path's context already carries the last few days of other
        // chats; the non-tool path gets them here.
        let context = Self.questionContext(
            base: base,
            screen: screen?.block ?? "",
            memory: memoryContextAllowed ? CoachMemory.shared.questionBlock(for: trimmed) : "",
            pastChats: memoryContextAllowed ? recentSummariesDigest(limit: 7) : "",
            recentDays: !toolsActiveForTurn && memoryContextAllowed
                ? CoachRecentContext.block(conversations, activeID: activeConversationID) : "")
        let wire = wireMessages(context: context)
        turnEvidence = [trimmed, context]
        lastPrepSeconds = Date().timeIntervalSince(asked)

        // Streaming path when the provider supports it (Anthropic): the reply appears token-by-token in
        // a live-growing assistant bubble. Any tool rounds run inline. Other providers keep the plain
        // single-shot path below, unchanged.
        if let streamer = provider.client as? StreamingToolClient {
            let replyId = UUID()
            let startedAt = Date()
            liveTools = []
            defer { liveTools = [] }
            // Through the capped path like every other producer. Safe while streaming because the
            // placeholder is always re-found by `id` (`firstIndex(where:)`), never by a held index.
            appendMessage(ChatMessage(id: replyId, role: .assistant, text: "", date: startedAt,
                                      localContextUsed: localContextUsed))
            do {
                let reply = try await streamer.streamWithTools(
                    key: key,
                    model: requestModel,
                    systemPrompt: requestSystemPrompt,
                    messages: wire,
                    tools: requestTools,
                    runTool: { [weak self] name, input in
                        self?.liveTools.append(name)
                        return await self?.toolAnswer(name, input: input, allowedTools: Set(requestTools)) ?? ""
                    },
                    onDelta: { [weak self] delta in self?.appendDelta(delta, to: replyId) },
                    session: session
                )
                lastReply = reply
                followUps = CoachFollowUps.split(reply.text).questions
                if let idx = messages.firstIndex(where: { $0.id == replyId }) {
                    if var text = Self.finishedText(reply, hasChart: !pendingCharts.isEmpty) {
                        if let note = checkedNote(for: text) { text += "\n\n" + note }
                        // The evidence chain (P6) is attached here: streaming only accumulated text.
                        messages[idx] = messages[idx].replacingText(text)
                            .attaching(toolsUsed: reply.toolsUsed, memoryWrites: takeMemoryWrites())
                    } else {
                        messages.remove(at: idx)
                    }
                }
                flushPendingCharts()
            } catch let e as AICoachError {
                removeAssistantIfEmpty(replyId); discardPendingCharts(); setError(e)
            } catch {
                // A user-initiated Stop cancels the task; keep whatever streamed so far, show no error.
                if Self.isCancellation(error) {
                    takeFollowUps(from: replyId)
                    removeAssistantIfEmpty(replyId)
                    flushPendingCharts()
                } else {
                    removeAssistantIfEmpty(replyId); discardPendingCharts()
                    setError(error)
                }
            }
            return
        }

        do {
            let reply = try await callProvider(key: key, messages: wire, tools: requestTools,
                                               systemPrompt: requestSystemPrompt)
            lastReply = reply
            followUps = CoachFollowUps.split(reply.text).questions
            if var text = Self.finishedText(reply, hasChart: !pendingCharts.isEmpty) {
                if let note = checkedNote(for: text) { text += "\n\n" + note }
                appendMessage(ChatMessage(role: .assistant, text: text,
                                          toolsUsed: reply.toolsUsed, localContextUsed: localContextUsed,
                                          memoryWrites: takeMemoryWrites()))
            }
            flushPendingCharts()
        } catch let e as AICoachError {
            discardPendingCharts(); setError(e)
        } catch {
            discardPendingCharts()
            if !Self.isCancellation(error) {
                setError(error)
            }
        }
    }

    /// A tool's answer as the model receives it, kept as evidence for the check after the reply.
    private func toolAnswer(_ name: String, input: [String: Any], allowedTools: Set<CoachTool>?) async -> String {
        if !CoachPendingWrite.logsDirectly, CoachPendingWrite.tools.contains(name), allowedTools?.contains(where: { $0.rawValue == name }) ?? true {
            let summary = CoachPendingWrite.summary(tool: name, input: input)
            pendingWrites.append(CoachPendingWrite(tool: name, summary: summary,
                                                   input: input.compactMapValues { $0 as? AnyHashable }))
            return "NOT saved yet. The person is being asked to confirm \"\(summary)\" with a tap under your "
                + "reply. Say it is waiting for them. Do not say it is logged."
        }
        let answer = await runCoachTool(name, input: input, allowedTools: allowedTools)
        turnEvidence.append(answer)
        return CoachAccuracy.wrapped(answer)
    }

    /// The person's tap. Only here does a write reach the record.
    func confirmWrite(_ write: CoachPendingWrite) async {
        pendingWrites.removeAll { $0.id == write.id }
        _ = await runCoachTool(write.tool, input: write.input.mapValues { $0 as Any })
    }

    func declineWrite(_ write: CoachPendingWrite) {
        pendingWrites.removeAll { $0.id == write.id }
    }

    private func checkedNote(for reply: String) -> String? {
        CoachReplyVerifier.note(for: CoachReplyVerifier.unsourced(in: reply, evidence: turnEvidence))
    }

    /// Append a streamed text delta to the in-flight assistant message (matched by id). `ChatMessage.text`
    /// is immutable, so we replace the element keeping the same id — SwiftUI updates the row in place.
    /// Cuts the follow-up line off a finished (or stopped) reply and offers its questions.
    private func takeFollowUps(from id: UUID) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        let parts = CoachFollowUps.split(messages[idx].text)
        if parts.body != messages[idx].text { messages[idx] = messages[idx].replacingText(parts.body) }
        followUps = parts.questions
    }

    private func appendDelta(_ delta: String, to id: UUID) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        // `replacingText`, never a fresh `ChatMessage`: the placeholder carries the start time and the
        // local-context receipt, and rebuilding it per token used to throw both away.
        messages[idx] = messages[idx].replacingText(messages[idx].text + delta)
    }

    /// The last reply as the provider sent it, for the eval. In memory only, never logged or stored.
    @ObservationIgnored private(set) var lastReply: CoachToolReply?
    /// Aura's own share of the last question's wait: from the tap to the request leaving. For the eval.
    @ObservationIgnored private(set) var lastPrepSeconds: Double = 0

    /// What a finished reply says on screen: its text, or a plain sentence when there is none to show, and
    /// never an empty bubble. `nil` when a chart drawn this turn stands on its own.
    static func finishedText(_ reply: CoachToolReply, hasChart: Bool) -> String? {
        let body = CoachFollowUps.split(reply.text).body.trimmingCharacters(in: .whitespacesAndNewlines)
        let missing: String
        switch reply.ending {
        case .refused:
            return String(localized: "Your AI provider declined to answer this. Try asking it in another way.")
        case .truncated where !body.isEmpty:
            return body + "\n\n" + String(localized: "This answer was cut short. Ask me to go on.")
        case .complete where !body.isEmpty: return body
        case .truncated: missing = String(localized: "The model ran out of room before it could answer. Try a shorter question.")
        case .complete, .empty: missing = String(localized: "No answer came back. Please ask again.")
        }
        if hasChart { return body.isEmpty ? nil : body }
        return body.isEmpty ? missing : body + "\n\n" + missing
    }

    /// Drop the streaming placeholder if it never received any text — so a failed or stopped request leaves no
    /// empty assistant bubble behind.
    private func removeAssistantIfEmpty(_ id: UUID) {
        if let idx = messages.firstIndex(where: { $0.id == id }), CoachToolLoop.isBlank(messages[idx].text) {
            messages.remove(at: idx)
        }
    }

    // MARK: - Chart artifacts (plot_metric tool)

    /// Charts the coach asked to draw, keyed by the transcript message that hosts them. Svea's chat
    /// renders a native chart for any assistant message whose id is present here. Published so the UI
    /// updates when a chart lands.
    var chartsByMessage: [UUID: CoachChartArtifact] = [:]

    /// Charts requested via the `plot_metric` tool during the current turn, flushed into the transcript
    /// once the reply is done so they appear BELOW the coach's explanation rather than mid-stream.
    /// Fact ids written by the memory tools during the turn currently in flight, drained onto the reply
    /// that caused them (`takeMemoryWrites`). Not `private`: `runCoachTool` lives in CoachTools.swift.
    @ObservationIgnored var memoryWrites: [UUID] = []

    /// Writes she has proposed that wait for the person's tap.
    var pendingWrites: [CoachPendingWrite] = []

    /// Everything she was given this turn, which is what her figures are checked against.
    @ObservationIgnored private var turnEvidence: [String] = []

    /// Cheap-model routing verdicts, keyed by the question text (see `questionRouting(for:)`). Bounded:
    /// a Retry or a Regenerate must not pay for the same classification twice, but a long session must
    /// not accumulate every question either.
    @ObservationIgnored var routingCache: [String: CoachQuestionRouting] = [:]
    @ObservationIgnored private var routingCacheOrder: [String] = []
    private static let maxRoutingCacheEntries = 24

    func rememberRouting(_ routing: CoachQuestionRouting, for question: String) {
        if routingCache[question] == nil { routingCacheOrder.append(question) }
        routingCache[question] = routing
        while routingCacheOrder.count > Self.maxRoutingCacheEntries {
            routingCache[routingCacheOrder.removeFirst()] = nil
        }
    }

    /// Hand the accumulated writes to the message being built and reset for the next turn. Deduplicated
    /// in first-write order — a fact restated across two tool rounds is still one thing that happened.
    func takeMemoryWrites() -> [UUID] {
        var seen = Set<UUID>()
        let drained = memoryWrites.filter { seen.insert($0).inserted }
        memoryWrites = []
        return drained
    }

    @ObservationIgnored var pendingCharts: [CoachChartArtifact] = []

    // MARK: - Memory maintenance support (cheap-model one-off calls)

    /// The outcome of a connection test, as something the UI can render without re-deriving anything.
    enum ConnectionTestResult: Equatable {
        case untested
        case testing
        case ok(model: String)
        case failed(String)
    }

    var connectionTest: ConnectionTestResult = .untested

    /// The outcome of an OpenRouter balance check (`checkOpenRouterBalance`) — same untested/checking/
    /// ok/failed shape as `ConnectionTestResult`, kept as its own type since it carries a different
    /// payload (the account balance, not a model-works verdict).
    enum OpenRouterBalanceResult: Equatable {
        case untested
        case checking
        case ok(OpenRouterKeyInfo)
        case failed(String)
    }

    var openRouterBalance: OpenRouterBalanceResult = .untested


    /// Dispatch to the user's chosen provider client. When tool-calling is active (data consent on and a
    /// tool-capable provider such as Anthropic), run the tool-use loop so the model pulls the user's real
    /// numbers on demand; otherwise fall back to the plain single-shot text path.
    func callProvider(key: String,
                              messages: [(role: ChatMessage.Role, content: String)],
                              tools requestedTools: [CoachTool]? = nil,
                              systemPrompt requestedSystemPrompt: String? = nil) async throws -> CoachToolReply {
        let availableTools = requestedTools ?? coachTools
        let prompt = requestedSystemPrompt ?? systemPrompt
        if toolCallingActive, !availableTools.isEmpty, let toolClient = provider.client as? ToolCallingClient {
            return try await toolClient.sendWithTools(
                key: key,
                model: requestModel,
                systemPrompt: prompt,
                messages: messages,
                tools: availableTools,
                runTool: { [weak self] name, input in
                    await self?.toolAnswer(name, input: input, allowedTools: Set(availableTools)) ?? ""
                },
                session: session
            )
        }
        let text = try await provider.client.send(
            key: key,
            model: requestModel,
            systemPrompt: prompt,
            messages: messages,
            session: session
        )
        return CoachToolReply(text: text, toolsUsed: [])
    }

    /// Sliding window over the chat: the FIRST user turn (it carries the metrics context) plus the most
    /// recent history that fits the model's token budget, dropping the middle. Sending the whole growing
    /// history crowds out the reply on small-context local servers (Ollama defaults to a 2048-token
    /// window, the Custom provider's main use case) and balloons token cost/latency on cloud providers.
    ///
    /// The size is a TOKEN BUDGET (`CoachHistoryBudget`), not the flat 10-message count it used to be —
    /// that one number treated a 2 048-token local model and a 200 000-token Claude identically. The old
    /// count survives as a floor (`minMessages`), so no provider ends up with less context than before;
    /// a large model simply gets more when the turns are short. (Android still uses the flat count; this
    /// is a fork-side divergence, and the floor keeps the two agreeing on the small-model case.)
    func windowedMessages() -> [ChatMessage] {
        let currentGrants = dataConsent ? SveaDataGrants.load() : .none
        let needsFreshHistory = currentGrants.requiresFreshProviderHistory()
        if needsFreshHistory {
            let boundary = messages.last?.role == .user ? (messages.last?.date ?? Date()) : Date()
            currentGrants.markProviderHistoryBoundary(boundary)
        }
        currentGrants.recordProviderVisibility()

        // If a category was revoked (or this is the first request after migrating to the seven-grant
        // contract), preserve the local transcript but send no old provider-visible turn. For an ordinary
        // user send the newly appended question is the sole safe turn; an auto turn appends its synthetic
        // prompt after this and therefore starts from an empty wire history.
        let providerSafeMessages: [ChatMessage]
        if needsFreshHistory {
            if let last = messages.last, last.role == .user {
                providerSafeMessages = [last]
            } else {
                providerSafeMessages = []
            }
        } else {
            let cutoff = SveaDataGrants.providerHistoryCutoff() ?? .distantFuture
            providerSafeMessages = messages.filter { $0.date >= cutoff }
        }
        // `requestModel`, not `model`: a deep re-run may go to a model with a different context window,
        // and the window has to match the model the request is actually sent to.
        return Self.windowedMessages(
            providerSafeMessages,
            budgetTokens: CoachHistoryBudget.tokens(provider: provider, model: requestModel))
    }

    /// Static and pure so the windowing is unit-testable without an engine or a provider.
    static func windowedMessages(_ messages: [ChatMessage], budgetTokens: Int) -> [ChatMessage] {
        guard messages.count > CoachHistoryBudget.minMessages + 1,
              let firstUser = messages.firstIndex(where: { $0.role == .user }) else { return messages }

        // Walk backwards from the newest turn, taking messages while the budget holds. The floor is
        // applied afterwards, so a budget too small to fit even that many still sends them — being
        // stricter than the previous build would be a regression, not a fix.
        var used = 0
        var keep = 0
        for message in messages.reversed() {
            let cost = CoachHistoryBudget.estimateTokens(message.text)
            if keep > 0 && used + cost > budgetTokens { break }
            used += cost
            keep += 1
        }
        keep = min(messages.count, max(keep, CoachHistoryBudget.minMessages))
        if keep == messages.count { return messages }

        let recentStart = messages.count - keep
        // If the first user turn already falls inside the recent window, that window covers it.
        if firstUser >= recentStart { return Array(messages.suffix(keep)) }
        return [messages[firstUser]] + Array(messages[recentStart...])
    }

    /// The chat as `(role, content)` pairs, with the metrics context prepended to the first user turn.
    /// The facts most relevant to the CURRENT question are folded into that context (pinned facts already
    /// ride the system prompt), so memory scales without every prompt carrying all 120 facts.
    /// Chart-host messages (`flushPendingCharts` appends an empty assistant turn per chart) never go on
    /// the wire: Anthropic rejects empty content, so a follow-up question after a chart would 400.
    ///
    /// `context` is passed to the ranking so a fact the semantic index already retrieved isn't restated
    /// here — the two retrievers hold the same facts and neither knew about the other.
    func wireMessages(context: String) -> [(role: ChatMessage.Role, content: String)] {
        Self.wirePairs(from: windowedMessages(), context: context)
    }

    /// Pure: fold the windowed transcript into wire pairs. Split from `wireMessages` so the
    /// empty-turn filter is unit-testable without an engine instance.
    ///
    /// The context rides the LAST user turn (the actual question), not the first: it's all behind the
    /// system-block cache breakpoint, so anchoring it later costs nothing, and the living plan block ends
    /// up next to the question the user just asked instead of ten messages back. When `context` is blank
    /// (the tool path with no pending proposals — the stable prose now lives in the cached system block),
    /// the question is sent ALONE: no `\n\n---\n\nQuestion:` scaffold wrapped around nothing.
    /// Pure: the context a question is sent with: the data context, then memory, then the summaries of
    /// recent chats, then the last few days of other chats, each only when it has something to say.
    nonisolated static func questionContext(base: String, screen: String = "", memory: String, pastChats: String = "",
                                            recentDays: String) -> String {
        [base, screen, memory, pastChats, recentDays]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }

    nonisolated static func wirePairs(from windowed: [ChatMessage], context: String) -> [(role: ChatMessage.Role, content: String)] {
        let anchorIndex = windowed.lastIndex(where: { $0.role == .user && !$0.text.isEmpty })
        let ctx = context.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [(role: ChatMessage.Role, content: String)] = []
        for (i, m) in windowed.enumerated() {
            if m.text.isEmpty { continue }
            if i == anchorIndex && !ctx.isEmpty {
                out.append((.user, context + "\n\n---\n\nQuestion: " + m.text))
            } else {
                out.append((m.role, m.text))
            }
        }
        return out
    }

}
