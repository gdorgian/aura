#if os(iOS)
import AppIntents
import StrandAnalytics
import UIKit

// MARK: - Sober: Siri, Shortcuts and the Action button (23 Dec 2026)
//
// Siri answers out loud, and anyone may be standing there. So a phrase never names a habit, and a locked phone, or Sober
// locked with Face ID, gets one answer that says nothing.

/// "Take a moment in Aura": the urge screen, the same way the page's own button opens it.
struct TakeAMomentIntent: AppIntent {
    static var title: LocalizedStringResource = "Take a moment"
    static var description = IntentDescription("Opens a slow breath in Aura, for when an urge comes.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        LiveSessionControl.openUrge?(nil)
        return .result()
    }
}

/// "How long have I been free in Aura": the time, with no word for what from.
struct HowLongFreeIntent: AppIntent {
    static var title: LocalizedStringResource = "How long have I been free"
    static var description = IntentDescription("Says the days on your counter in Sober. On a locked phone, or with Sober locked, it asks you to open Aura.")
    static var openAppWhenRun = false

    @Parameter(title: "Counter", description: "Leave empty with one counter. With more, Aura asks which.")
    var counter: String?

    /// Whether the answer may be given at all: on an unlocked phone, with Sober not locked.
    static func tells(unlocked: Bool, soberLocked: Bool) -> Bool { unlocked && !soberLocked }

    /// The running counters of `shown`, by name.
    static func running(_ shown: SoberStore.Shown, now: Int) -> [(name: String, seconds: Int)] {
        shown.counters.filter { $0.waits(now: now) == nil }.map { ($0.target.title.noopLocalized, $0.seconds(now: now)) }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Asked again after the store is read, and after the wearer chose: the phone may have locked since.
        func tells() -> Bool { Self.tells(unlocked: UIApplication.shared.isProtectedDataAvailable, soberLocked: SoberLock.shared.isOn) }
        // A store that cannot be read looks like no counters, and that would be a wrong answer.
        guard tells(), let repo = await readyModel(needsData: false)?.repo, await repo.storeHandle() != nil else { return .result(dialog: "Open Aura to see that.") }
        let counters = Self.running(await repo.soberShown(), now: Int(Date().timeIntervalSince1970))
        guard tells() else { return .result(dialog: "Open Aura to see that.") }
        guard let first = counters.first else { return .result(dialog: "No counter is running in Aura.") }
        var picked = counters.first { $0.name == counter }
        if picked == nil, counters.count > 1 {
            let name = try await $counter.requestDisambiguation(among: counters.map { $0.name }, dialog: "Which one?")
            guard tells() else { return .result(dialog: "Open Aura to see that.") }
            picked = counters.first { $0.name == name }
        }
        let time = NoopSoberText.free(seconds: (picked ?? first).seconds)
        return .result(dialog: IntentDialog(stringLiteral: String(localized: "\(time) free")))
    }
}
#endif
