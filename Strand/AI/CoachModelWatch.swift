import Foundation
import UserNotifications

/// Tells the wearer when the provider they use releases a chat model. Asks that provider for its model
/// list with their own key; no health data is sent, and nothing runs while the AI is off.
enum CoachModelWatch {
    /// Ids a provider lists that are not models someone would chat with.
    private static let notChat = ["embedding", "embed", "audio", "realtime", "tts", "whisper", "transcribe",
                                  "image", "imagen", "dall-e", "sora", "moderation", "search", "aqa", "veo"]

    /// `:batch`, `:free` and the like, and dated snapshots of a model already listed, are not releases.
    static func isChatRelease(_ id: String) -> Bool {
        let lower = id.lowercased()
        if lower.contains(":") || notChat.contains(where: lower.contains) { return false }
        return lower.range(of: #"-\d{4}(-\d{2}-\d{2}|\d{2,4})?$"#, options: .regularExpression) == nil
    }

    /// OpenRouter fronts every vendor, so only the vendor of the model in use counts as theirs.
    static func isTheirs(_ id: String, provider: AIProvider, currentModel: String) -> Bool {
        guard provider == .openRouter else { return true }
        guard let vendor = currentModel.split(separator: "/").first else { return false }
        return id.lowercased().hasPrefix(vendor.lowercased() + "/")
    }

    /// What is new against what was already seen. Nil `known` is the first look: everything is seen, so
    /// nothing is news.
    static func news(fetched: [String], known: Set<String>?, provider: AIProvider, currentModel: String) -> [String] {
        guard let known else { return [] }
        return fetched
            .filter { !known.contains($0) && isChatRelease($0) && isTheirs($0, provider: provider, currentModel: currentModel) }
            .sorted()
    }

    static func knownKey(_ provider: AIProvider) -> String { "ai.modelWatch.known.\(provider.rawValue)" }
    static let lastCheckKey = "ai.modelWatch.lastCheck"
    static let interval: TimeInterval = 24 * 3_600
    static let failuresKey = "ai.modelWatch.failures"
    static let retryAfterKey = "ai.modelWatch.retryAfter"
    /// Waits after the 1st, 2nd and 3rd+ failed look, so an offline phone or a bad key is not asked
    /// again on every open.
    static let backoff: [TimeInterval] = [5 * 60, 30 * 60, 6 * 3_600]

    /// Called when the wearer changes provider, model or key, opens AI settings or sends a message.
    static func resetBackoff() {
        // Nothing to clear is the usual case, and a settings write redraws the pages that watch settings.
        guard UserDefaults.standard.object(forKey: retryAfterKey) != nil else { return }
        UserDefaults.standard.removeObject(forKey: failuresKey)
        UserDefaults.standard.removeObject(forKey: retryAfterKey)
    }

    static func message(for ids: [String], provider: AIProvider, using current: String) -> (title: String, body: String) {
        let company = provider == .openRouter ? (current.split(separator: "/").first.map(String.init) ?? provider.displayName)
                                              : provider.displayName
        let title = ids.count == 1 ? "A new \(company) model" : "New \(company) models"
        let names = ids.prefix(3).joined(separator: ", ") + (ids.count > 3 ? " and \(ids.count - 3) more" : "")
        return (title, "\(names) is out. Svea stays on \(current) until you choose in Settings, AI.")
    }
}

extension AICoachEngine {
    /// At most once a day. Failures are silent and try again after a growing wait (`backoff`).
    func checkForNewModels(now: Date = Date()) async {
        let defaults = UserDefaults.standard
        guard CoachBriefScheduler.coachMasterEnabled, isConfigured, provider != .custom, provider != .appleOnDevice else { return }
        if let last = defaults.object(forKey: CoachModelWatch.lastCheckKey) as? Date,
           now.timeIntervalSince(last) < CoachModelWatch.interval { return }
        if let retryAfter = defaults.object(forKey: CoachModelWatch.retryAfterKey) as? Date, now < retryAfter { return }
        let asked = provider
        let fetched = await fetchedModelsForWatch()
        guard provider == asked else { return }
        guard let fetched else {
            let failures = defaults.integer(forKey: CoachModelWatch.failuresKey) + 1
            let wait = CoachModelWatch.backoff[min(failures, CoachModelWatch.backoff.count) - 1]
            defaults.set(failures, forKey: CoachModelWatch.failuresKey)
            defaults.set(now.addingTimeInterval(wait), forKey: CoachModelWatch.retryAfterKey)
            return
        }

        CoachModelWatch.resetBackoff()
        defaults.set(now, forKey: CoachModelWatch.lastCheckKey)
        let key = CoachModelWatch.knownKey(asked)
        let known = (defaults.array(forKey: key) as? [String]).map(Set.init)
        let current = model(for: .chat)
        let news = CoachModelWatch.news(fetched: fetched, known: known, provider: asked, currentModel: current)
        defaults.set(Array((known ?? []).union(fetched)), forKey: key)
        guard !news.isEmpty else { return }

        let text = CoachModelWatch.message(for: news, provider: asked, using: current)
        UpdateStore.shared.post(UpdateItem(
            kind: .reading, title: text.title, message: text.body, date: now,
            deepLink: "model-watch:\(news[0])", category: .informative, priority: .normal,
            expiresAt: nil, actionRequired: false, showOnToday: false))
        // Delivered only if notifications are already allowed; this never asks for permission.
        let content = UNMutableNotificationContent()
        content.title = text.title
        content.body = text.body
        content.sound = .default
        content.opens("settings-svea", from: "settings")
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "model-watch-\(news[0])", content: content, trigger: nil))
    }
}
