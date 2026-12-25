#if os(iOS)
import BackgroundTasks
import Foundation
import Security
import UserNotifications
import WidgetKit
import WhoopStore

extension Notification.Name {
    static let noopDeleteAllLocalData = Notification.Name("noop.deleteAllLocalData")
}

/// The HTML's destructive account action, implemented as an iOS-only local wipe. Noop has no server
/// account: "account" here means the complete local identity and record owned by this installation.
@MainActor
enum NoopLocalReset {
    /// The record's own files outside the database, removed with it.
    static var recordFolders: [URL] {
        // The report pages a Replace restore set aside (`LabReportFolders.moveAside`) go too, and the scratch folder,
        // where a backup cut short leaves its copy of the database (`backup-copy-*`).
        let support = NoopLabReports.root.deletingLastPathComponent()
        let replaced = ((try? FileManager.default.contentsOfDirectory(atPath: support.path(percentEncoded: false))) ?? [])
            .filter { $0.hasPrefix("\(NoopLabReports.root.lastPathComponent)-replaced-") }
            .map { support.appending(path: $0, directoryHint: .isDirectory) }
        return [NoopProgressPhotoFiles.folder, NoopLabReports.root, NoopLabReviewDraft.pendingFolder, NoopFoodPhotos.folder,
                PhoneUse.directory, NotSleepMarks.directory, NoopScratch.root()]
            .compactMap { $0 } + replaced
    }

    /// Copies of the database beside the live one, each with its -wal and -shm files: a restore's rollback
    /// (`whoop-replaced-*`), an import or merge cut short (`whoop-importing-*`, `whoop-merging-*`) and a store
    /// set aside as incompatible or unopenable (`whoop.sqlite.incompatible-*`, `.unopenable-*`).
    static func databaseCopies(beside dbPath: String) -> [URL] {
        let db = URL(fileURLWithPath: dbPath)
        let dir = db.deletingLastPathComponent()
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix("whoop-") || $0.hasPrefix(db.lastPathComponent + ".") }
            .map { dir.appendingPathComponent($0) }
    }

    static func perform(model: AppModel) async -> Bool {
        guard let store = await model.repo.storeHandle() else { return false }

        // Stop anything capable of writing fresh state while the record is being removed.
        SveaProactiveBackgroundTask.updateSchedule(enabled: false)
        HealthWritebackBackgroundScheduler.cancel()
        NoopSportDetailStore.shared.clear()
        Repository.clearSavedCaches()
        NoopDayStore.store.removeObject(forKey: NoopDayStore.savedTodayKey)
        model.coach.stop()
        model.coach.disconnect()
        // The inbox first: a change to it hands its findings to the database (`FindingLog`).
        FindingLog.shared.forget()
        UpdateStore.shared.clearAll()
        model.ble.forgetDevice(nil)

        let registry = model.deviceRegistry
        let paired = registry?.devices ?? []
        let pairedIDs = Set(paired.map(\.id))

        // Clear every known data namespace, including sources that do not appear as paired hardware.
        var sourceIDs = pairedIDs
        sourceIDs.formUnion(pairedIDs.map { $0 + "-noop" })
        sourceIDs.formUnion([
            model.deviceId,
            model.deviceId + "-noop",
            model.appleDeviceId,
            XiaomiImporter.deviceId,
            MoodStore.moodDeviceId,
            CycleTrackingStore.sourceId,
            HydrationStore.sourceId,
            Repository.journalDeviceId,
            // The log, Sober's counters and slips among its rows.
            LogBook.deviceId,
            WhoopStore.labBookSourceId,
            "lifting",
            "activity-file"
        ])
        // Import sources (Strava and any later brand) are not paired hardware: take every id that owns a row.
        guard let recorded = try? await store.recordedDeviceIds() else {
            await model.repo.refresh()
            return false
        }
        sourceIDs.formUnion(recorded)

        var databaseWipeSucceeded = true
        for sourceID in sourceIDs.sorted() {
            do {
                try await store.deleteAllData(deviceId: sourceID)
                IntelligenceEngine.forgetAnalyzeWatermark()
            } catch {
                databaseWipeSucceeded = false
            }
        }
        guard databaseWipeSucceeded else {
            // Do not claim a completed deletion or hide the record behind onboarding after a database
            // failure. The user can retry while the remaining state is still inspectable.
            await model.repo.refresh()
            return false
        }

        // The rows are gone from the live store; its copies hold them too. Success only once none is left.
        if let dbPath = try? StorePaths.defaultDatabasePath() {
            for copy in databaseCopies(beside: dbPath) { try? FileManager.default.removeItem(at: copy) }
            guard databaseCopies(beside: dbPath).isEmpty else {
                await model.repo.refresh()
                return false
            }
        }

        // Remove registry rows only after their recordings are gone. `forget` repeats the now-empty
        // device delete defensively, then removes the actual pairing row.
        if let registry {
            for device in paired {
                await registry.forget(device.id, store: store)
            }
        }

        // The ring keys an older build may have left in the Keychain.
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: "com.noop.oura.installkey"] as CFDictionary)
        // The scales' keys and what their drivers saved.
        BackupScaleKeys.removeAll()

        model.activeWorkout = nil
        model.lastWorkout = nil
        model.moments = []
        model.sleepMarks = []
        await model.repo.refresh()
        SoberLock.shared.reset()
        await SoberStore.shared.reload(model.repo)

        // Empty every in-memory singleton as well as its backing store, so completing onboarding again
        // in the same process cannot resurrect stale entries.
        CaffeineLogStore.shared.replaceImported([])
        CaffeineLogStore.shared.clearAll()
        CoachMemory.shared.clearAll()
        SveaPageNotes.shared.clear()
        SveaTodayNotes.shared.clear()
        CoachPlanStore.shared.clearAll()
        NoopPlanStore.shared.clearAll()
        NoopMedicinesStore.shared.clearAll()
        NoopYearBarStore.shared.forget()
        NoopEventStore.shared.forget()
        CoachGoalStore.shared.goals = []
        GoalContributionStore.shared.clearAll()
        UpdateStore.shared.clearAll()
        CoachIdentityStore.shared.applyPreset(.default)

        for conversation in model.coach.conversations {
            model.coach.deleteConversation(conversation.id)
        }
        model.coach.clearKey()
        CoachConversationStore.clear()
        CoachTranscriptStore.clear()

        // Progress photos, lab report pages, a lab read in progress, food photos and the personal sleep-model
        // data (phone use, not-sleep marks, morning check-ins) are files beside the database, not rows in it.
        for folder in recordFolders {
            try? FileManager.default.removeItem(at: folder)
        }
        MorningCheckIns.forget()

        // Stored day results were worked out from the recordings just removed.
        DayResults.clearAll()
        StressLensCache.shared.clear()
        NoopStressDays.forget()

        NoticeDesk.shared.clear()
        let notifications = UNUserNotificationCenter.current()
        notifications.removeAllPendingNotificationRequests()
        notifications.removeAllDeliveredNotifications()
        NoopBedtimeLiveActivity.shared.update(nil)
        await SoberUrgeActivity.shared.end().value

        // UserDefaults holds profile, UI, behavior, onboarding and per-feature settings. Removing the
        // app domain is the only honest "all settings" operation; write the onboarding gate back as
        // false so the live @AppStorage observer transitions immediately without a relaunch.
        if let bundleID = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
        }
        // The bookkeeping store (sync stamps, Apple Health's anchors and ledgers, the sky's readings) is its own
        // domain, which the removal above does not reach.
        UserDefaults.clearBookkeeping()
        if let sharedDefaults = UserDefaults(suiteName: WidgetSnapshot.suiteName) {
            sharedDefaults.removePersistentDomain(forName: WidgetSnapshot.suiteName)
        }
        WidgetCenter.shared.reloadAllTimelines()
        UserDefaults.standard.set(false, forKey: "noop.onboarded")
        // iOS keeps its Health permission, which would turn this back on at the next launch.
        UserDefaults.standard.set(false, forKey: HealthIntakeOutbox.onKey)
        NoopTheme.start()
        UserDefaults.standard.synchronize()
        return true
    }
}
#endif
