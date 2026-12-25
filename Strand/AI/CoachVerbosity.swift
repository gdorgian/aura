import Foundation

/// How long the coach's replies are allowed to run. A user-set dial, independent of
/// `CoachOutputBudget.maxTokens` (that's an outlier ceiling, not a length target) — this instead adds a
/// plain-language instruction to the system prompt, so `concise` genuinely shortens ordinary replies
/// rather than just capping runaway ones.
enum CoachVerbosity: String, CaseIterable, Identifiable, Codable {
    case concise, normal, detailed

    var id: String { rawValue }

    var label: String {
        switch self {
        case .concise: return "Short"
        case .normal:  return "Normal"
        case .detailed: return "Detailed"
        }
    }

    var blurb: String {
        switch self {
        case .concise: return "Short, to-the-point replies — the prescription, not the essay."
        case .normal: return "Tight and on point — the answer, the figure behind it, one next step."
        case .detailed: return "Longer replies with more reasoning and context."
        }
    }

    /// Appended to every system prompt (see `AICoachEngine.systemPrompt`). `normal` used to add nothing, and
    /// a plain trend question got a five-paragraph essay; it now has its own tight limit. Every length writes as
    /// texts: each paragraph is a chat bubble,
    /// so short paragraphs read as a person texting.
    var promptClause: String? {
        let texting = " Write it the way a person texts: separate short messages with a blank line between " +
            "them, each one or two sentences and under about 25 words, so each reads as two or three lines on " +
            "a phone."
        switch self {
        case .concise:
            // A soft "a few sentences" was ignored: a Short sleep answer ran to 172 words (eval, 24 Nov 2026).
            return "LENGTH: short. At most three sentences and about 60 words, with no headings or bullet " +
                "lists. Lead with the answer, give the one or two figures that matter, and stop." +
                texting + " Two or three messages in all."
        case .normal:
            return "LENGTH: tight. Lead with the answer in one sentence, then only what the user needs: " +
                "about 70 words in all, at most three short bullets when listing steps, no headings, no " +
                "background they did not ask for, no sample counts such as (n=9), and at most one short " +
                "caveat line. Stop once it is answered; they can ask more." +
                texting + " Three to five messages in all."
        case .detailed:
            return "You may go longer than usual here — walk through the reasoning behind a recommendation " +
                "and add relevant context, without padding or repeating yourself." + texting
        }
    }

    static let storageKey = "ai.verbosity"
}

/// The user's own instructions to Svea: added to hers, never in place of them, and always under her
/// safety and accuracy rules.
enum CoachUserInstructions {
    static let storageKey = "ai.userInstructions"
    static let maxLength = 500

    static var current: String {
        get { UserDefaults.standard.string(forKey: storageKey) ?? "" }
        set {
            let trimmed = String(newValue.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: storageKey) }
            else { UserDefaults.standard.set(trimmed, forKey: storageKey) }
        }
    }

    /// The block in the prompt, or nil with none.
    static func clause(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return """
        THE USER'S OWN INSTRUCTIONS (their preferences; follow them where they do not conflict with the \
        rules above or below, which always win):
        \(trimmed)
        """
    }

    /// Once: an old full-prompt override becomes the user's instructions, so nothing they wrote is lost and
    /// nothing replaces her base prompt any more.
    static func migrateOldOverride(defaultPrompt: String, defaults: UserDefaults = .standard) {
        let oldKey = "ai.systemPrompt"
        guard let old = defaults.string(forKey: oldKey)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        defaults.removeObject(forKey: oldKey)
        guard !old.isEmpty, old != defaultPrompt, defaults.string(forKey: storageKey) == nil else { return }
        defaults.set(String(old.prefix(maxLength)), forKey: storageKey)
    }
}
