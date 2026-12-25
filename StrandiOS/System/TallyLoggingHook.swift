import Foundation
import StrandFitness

/// One Tally set logged from outside the app's own screens: the widget and the Control Center button
/// (`LogTallyIntent`), Siri, Shortcuts and the Action button (`LogItemIntent`), and a double tap on the strap. The
/// set goes through `Repository.addLogEntry`, the door the + sheet uses, so Health, muscle freshness, the Timeline
/// and Undo treat it like any other.
@MainActor
enum TallyLoggingHook {
    struct Logged {
        let amount: Int
        /// The day's count with this set in it.
        let today: Int
    }

    private static var taps = TallyTapGuard()
    private static var republishing: Task<Void, Never>?

    static func install() {
        TallyLogging.log = { key, amount, revision in
            await tap(key, amount: amount, revision: revision, source: revision == nil ? .control : .widget)
        }
        // Every set logged, edited or removed anywhere in the app moves the widget and the Tally quests too.
        NotificationCenter.default.addObserver(forName: .noopTallyChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { republish() }
        }
    }

    /// Several sets in a row write the widget once.
    static func republish() {
        republishing?.cancel()
        republishing = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let model = AppModel.shared else { return }
            await WidgetPanelsPublisher.publishTally(repo: model.repo)
            await NoopGoalsStore.shared.refreshTally(repo: model.repo)
        }
    }

    /// A "+10" outside the app. The widget's number moves at once; a repeat of the same tap logs nothing.
    static func tap(_ key: String, amount: Int, revision: Int?, source: LogBook.Source, now: Date = Date()) async -> String {
        guard let e = Tally.exercises.first(where: { $0.key == key }), amount > 0 else {
            return String(localized: "That didn't save. Open Aura to try again.")
        }
        guard taps.accepts(key, revision: revision, at: now) else { return String(localized: "Already logged.") }
        WidgetPanelsPublisher.showTallyTap(key, amount: amount, now: now)
        guard let logged = await log(e, amount: amount, source: source, now: now) else {
            taps.forget(key)
            if let model = AppModel.shared { await WidgetPanelsPublisher.publishTally(repo: model.repo) }
            return String(localized: "That didn't save. Open Aura to try again.")
        }
        return line(e, logged)
    }

    /// A nil amount is the wearer's usual set. Nil when nothing was saved.
    static func log(_ e: Tally.Exercise, amount: Int? = nil, source: LogBook.Source, now: Date = Date()) async -> Logged? {
        guard let model = await model() else { return nil }
        let set = amount ?? NoopTallyPrefs.usual(e)
        let made = await model.repo.addLogEntry(item: e.itemID, day: NoopTallyData.day(repo: model.repo, now: now),
                                                start: Int(now.timeIntervalSince1970),
                                                amount: Double(set), unit: e.unit, source: source)
        guard !made.isEmpty else { return nil }
        // Fitness, the Timeline and Today read their rows again when this moves, as after a tap in the + sheet.
        NoopNavigation.app.logRevision += 1
        // Awaited: in the background iOS may stop the app as soon as the tap's work returns.
        await WidgetPanelsPublisher.publishTally(repo: model.repo, now: now)
        return Logged(amount: set, today: await NoopTallyData.today(repo: model.repo, now: now)[e.key] ?? set)
    }

    /// iOS may have just launched the app to run this; give the model a moment to appear.
    private static func model() async -> AppModel? {
        for _ in 0..<40 where AppModel.shared == nil { try? await Task.sleep(for: .milliseconds(200)) }
        return AppModel.shared
    }

    static func line(_ e: Tally.Exercise, _ logged: Logged) -> String {
        let count = e.seconds ? Tally.holdText(logged.today) : logged.today.formatted()
        return String(localized: "\(e.name.noopLocalized): \(Tally.amountText(logged.amount, of: e)) logged, \(count) today.")
    }
}
