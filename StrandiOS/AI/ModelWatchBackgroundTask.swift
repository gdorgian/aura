#if os(iOS)
import BackgroundTasks
import Foundation

/// Lets a new-model notice arrive without opening the app. Scheduled only while the AI companion is on.
enum ModelWatchBackgroundTask {
    static var identifier: String {
        (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".modelwatch"
    }

    @MainActor private static weak var coach: AICoachEngine?

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { task in
            let work = Task { @MainActor in
                await coach?.checkForNewModels()
                updateSchedule()
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    @MainActor
    static func attach(coach: AICoachEngine) {
        self.coach = coach
        updateSchedule()
    }

    @MainActor static func updateSchedule() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        guard CoachBriefScheduler.coachMasterEnabled else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date().addingTimeInterval(CoachModelWatch.interval)
        try? BGTaskScheduler.shared.submit(request)
    }
}
#endif
