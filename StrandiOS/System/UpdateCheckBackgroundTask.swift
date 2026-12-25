#if os(iOS)
import BackgroundTasks
import Foundation

/// Looks for a new Aura build about every six hours with the app closed, so a release reaches the phone as
/// a notification rather than waiting for the next time Aura is opened (reported 12.1.5). iOS decides when
/// a background refresh actually runs; the strap's own background syncs and every return to the app are
/// the other chances, all through the same six-hour gate, so the release list is read a few times a day
/// at most.
enum UpdateCheckBackgroundTask {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".updatecheck" }

    /// Only after onboarding and the Terms, the same gate as the check at launch.
    static var allowed: Bool {
        let d = UserDefaults.standard
        return d.bool(forKey: "noop.onboarded") && Terms.isAccepted(d.string(forKey: "noop.acceptedTermsVersion"))
            && UpdateWatch.isEnabled
    }

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let work = Task { @MainActor in
                if allowed { await UpdateWatch.checkAura(now: Date()) }
                schedule()
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    /// The next background look, about one interval from now.
    @MainActor static func schedule() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        guard allowed else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date().addingTimeInterval(UpdateAvailability.auraCheckInterval)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// A chance to look while the app is awake anyway (opened, or woken for a strap sync). The six-hour gate
    /// inside the check keeps this cheap.
    @MainActor static func lookIfDue() {
        guard allowed else { return }
        Task { await UpdateWatch.checkAura(now: Date()) }
    }
}
#endif
