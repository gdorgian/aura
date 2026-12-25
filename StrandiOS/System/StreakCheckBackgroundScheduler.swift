#if os(iOS)
import BackgroundTasks
import Foundation

/// The wake that takes back the streak warning when a session landed while the app was away.
///
/// The 20:00 "keep your streak" notice is planned while the streak is at risk and removed only when the
/// notices re-plan, which happens when the day list changes. A session that reached Apple Health or the
/// strap's store with nothing refreshing the days left the warning standing for a streak already kept.
/// This asks iOS for a short refresh before the warning and re-plans from freshly read data then.
///
/// Best effort: `BGAppRefreshTaskRequest` is an earliest-begin request and iOS chooses whether it runs.
@MainActor
enum StreakCheckBackgroundScheduler {
    static let taskIdentifier = (Bundle.main.bundleIdentifier ?? "com.noopapp.noop") + ".streakcheck"

    /// How long before the warning to ask for the wake, so the re-plan can land in time.
    static let lead: TimeInterval = 45 * 60

    /// Register at launch, before the first scene connects.
    static func register(perform operation: @escaping @MainActor () async -> Void) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            let completion = TaskCompletionGuard(task: task)
            let worker = Task { @MainActor in
                // The re-plan arms the next wake itself while the streak is still at risk.
                await operation()
                guard !Task.isCancelled else { return }
                completion.finish(success: true)
            }
            task.expirationHandler = {
                worker.cancel()
                completion.finish(success: false)
            }
        }
    }

    /// One pending wake ahead of a warning at `warning`. A wake already inside the lead asks for the
    /// soonest one iOS will give.
    static func schedule(before warning: Date, now: Date = Date()) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = max(now.addingTimeInterval(60), warning.addingTimeInterval(-lead))
        try? BGTaskScheduler.shared.submit(request)
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
    }

    /// Its own copy, as every other scheduler here keeps: a double `setTaskCompleted` is a programmer
    /// error and a never-completed task gets the app killed, so exactly one path may finish it.
    private final class TaskCompletionGuard: @unchecked Sendable {
        private let task: BGTask
        private let lock = NSLock()
        private var finished = false

        init(task: BGTask) { self.task = task }

        func finish(success: Bool) {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return }
            finished = true
            task.setTaskCompleted(success: success)
            task.expirationHandler = nil
        }
    }
}
#endif
