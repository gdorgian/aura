#if os(iOS)
import StrandAnalytics
import StrandImport
import StrandDesign
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WhoopStore
import Observation

// MARK: - plumbing/data · the two doors
//
// Import and backup are the same two formats read in opposite directions. The way in is ONE drop
// target, not twelve rows: the importer works out what it was handed from content and key shape, so
// the catalog of twelve is documentation and lives one tap down.
//
// Reading, what-was-written and the-wrong-file are explicit navigation states because Debug capture
// and restoration must be deterministic. They deliberately carry no back button: Stop, Done and
// Choose another file are the exits drawn by the HTML. Blush is the family hue; amber is spent only
// on the rejected file that needs something from the reader.
//
// Metrics below are the handoff's, read off the drawn frames rather than paraphrased: section labels
// sit ABOVE their card, trailing notes sit BELOW it, list cards are padded 4/16 with a hairline
// between rows, and the two figure heroes are Outfit 200.


// MARK: - Production adapter
//
// The screens below draw the handoff. They read this adapter, which binds them to the importers, `DataBackup`, `CsvExport`,
// `FolderBackup` and the store. It never supplies a number the store, the file or the importer did not
// hand it: what is unknown renders as unknown.

@MainActor
@Observable
final class NoopDataFlow {
    static let shared = NoopDataFlow()

    struct Stored: Equatable {
        let days: Int
        let sleeps: Int
        let first: String?
        let last: String?
    }

    struct Reading: Equatable {
        let fileName: String
        let fileSize: Int?
        let startedAt: Date
    }

    struct Written: Equatable {
        let source: String
        let summary: ImportSummary
        /// The import as written down in the store's log, for its report and undo.
        var batchId: String? = nil
    }

    struct Refused: Equatable {
        let fileName: String
        let reason: String
        /// The file's layout with none of its values (`ExportShape`), for a tester to send when Aura could
        /// not read a brand's export.
        var shape: String? = nil
    }

    enum Phase: Equatable {
        case idle
        case reading(Reading)
        case imported(Written)
        case rejected(Refused)
    }

    private(set) var stored: Stored?
    private(set) var storedUnavailable = false
    private(set) var phase: Phase = .idle
    private(set) var backupBusy = false
    /// The restore or merge its sheet is showing; nil when there is none.
    private(set) var backupRun: NoopBackupRun?
    var notice: (title: String, message: String)? { didSet { if notice == nil { noticeOffersStorage = false } } }
    /// The notice is about free space, so it has a button to Storage.
    private(set) var noticeOffersStorage = false
    /// Set when a picked backup is past the restore size ceiling; the screen asks before going ahead.
    var oversizeRestore: String?
    @ObservationIgnored private var oversizeBackup: URL?
    /// Set once a backup is picked: what the file says about itself, shown before anything is replaced.
    var confirmRestore: String?
    @ObservationIgnored private var pendingRestore: URL?
    /// Whether the picked backup is added to this record or replaces it.
    private(set) var restoreMerges = false
    /// The one Restore: on a phone that already holds a record, the wearer is asked whether
    /// to add the backup or replace everything, instead of each door deciding for them.
    private(set) var restoreAsks = false

    /// How far the running import is.
    private(set) var importStep = ImportControl.Step.reading(nil)
    /// Whether the running import can still be stopped: only while it reads, never once it saves.
    private(set) var canStopImport = false
    @ObservationIgnored private var importControl: ImportControl?

    /// The running import in one line.
    var readingLine: String {
        switch importStep {
        case .reading(let fraction?):
            String(localized: "Reading, \(fraction.formatted(.percent.precision(.fractionLength(0)))) done. This stays on your iPhone.")
        case .reading(nil): String(localized: "Reading. This stays on your iPhone.")
        case .saving: String(localized: "Saving what was read.")
        }
    }

    /// Stops the file being read, and the files still waiting behind it. A file that is saving finishes.
    func stopImport() {
        guard importControl?.stop() == true else { return }
        canStopImport = false
    }

    var isReading: Bool { if case .reading = phase { return true }; return false }

    // MARK: Several files at once

    struct BatchItem: Identifiable, Equatable {
        enum State: Equatable { case waiting, reading, done, refused, stopped }
        let id = UUID()
        var title: String
        var detail: String
        var state: State
        var file: URL? = nil
        var unlocked: URL? = nil
        /// The layout of a file Aura could not read, ready to send.
        var shape: String? = nil
        /// A folder Noop made to hold loose files read as one export; removed once read.
        var gathered: URL? = nil
        var isDone: Bool { state == .done }
        var isRefused: Bool { state == .refused }
    }

    private(set) var batch: [BatchItem] = []
    /// A restore landed; the database only loads on the next launch.
    private(set) var restoredNeedsReopen = false

    /// Read every picked file in turn, oldest choice first. Each writes under its own source, and the
    /// dashboard merges them, so the order never changes the result.
    func readAll(_ picked: [URL], model: AppModel) async {
        guard !picked.isEmpty else { return }
        // Passwords are asked now, while the person is here, so the rest can run after they have moved on.
        var items: [BatchItem] = []
        let (files, miFolder) = Self.gatheringMiFitnessFiles(picked)
        if let miFolder {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: miFolder.path)) ?? []
            if names.contains(where: { $0.lowercased().hasSuffix("hlth_center_fitness_data.csv") }) {
                items.append(BatchItem(title: "Mi Fitness", detail: "Waiting", state: .waiting, file: miFolder,
                                       gathered: miFolder.deletingLastPathComponent()))
            } else {
                try? FileManager.default.removeItem(at: miFolder.deletingLastPathComponent())
                items.append(BatchItem(title: "Mi Fitness", detail: "Xiaomi sends three files. Choose all three together, including the one ending in fitness_data, or the zip they came in.", state: .refused))
            }
        }
        for url in files {
            var item = BatchItem(title: url.lastPathComponent, detail: "Waiting", state: .waiting, file: url)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if LockedZip.isLocked(url) {
                do {
                    if let folder = try await Self.unlocked(url, name: url.lastPathComponent, ask: { [weak self] name, wasWrong in
                        await self?.askPassword(fileName: name, wasWrong: wasWrong)
                    }) {
                        item.unlocked = folder
                    } else {
                        item.detail = "Skipped. This file needs the password that came with it."
                        item.state = .refused
                        item.file = nil
                    }
                } catch {
                    item.detail = "This file was cut short, so Aura could not read it. Download it again and choose it again."
                    item.state = .refused
                    item.file = nil
                }
            }
            items.append(item)
        }
        batch += items
        // Files added while a read is running join the queue this loop is already working through.
        guard !batchRunning else { return }
        batchRunning = true
        let keepAlive = UIApplication.shared.beginBackgroundTask(withName: "noop.import") { }
        defer {
            batchRunning = false
            UIApplication.shared.endBackgroundTask(keepAlive)
        }
        while let index = batch.firstIndex(where: { $0.state == .waiting }), let url = batch[index].file {
            batch[index].state = .reading
            switch await read(url, model: model, unlocked: batch[index].unlocked) {
            case .imported(let written):
                batch[index].title = written.source
                batch[index].detail = String(localized: "\(Self.span(written.summary)) · \(written.summary.recordCount.formatted()) records")
                batch[index].state = .done
            case .rejected(let refused):
                batch[index].detail = refused.reason
                batch[index].shape = refused.shape
                batch[index].state = .refused
            case .idle:
                batch[index].detail = "Stopped. Nothing from this file was saved. Choose it again to bring it in."
                batch[index].state = .stopped
                for waiting in batch.indices where batch[waiting].state == .waiting {
                    batch[waiting].detail = "Not read, because you stopped."
                    batch[waiting].state = .stopped
                    removeFolders(ofItemAt: waiting)
                }
            case .reading:
                break
            }
            removeFolders(ofItemAt: index)
        }
        guard batch.contains(where: \.isDone) else { return }
        // Scores settle before anyone is told it is ready.
        await model.intelligence.analyzeRecent()
        await model.repo.refresh()
        await loadStored(repo: model.repo)
        announceSettled()
    }

    private func removeFolders(ofItemAt index: Int) {
        for folder in [batch[index].unlocked, batch[index].gathered].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: folder)
        }
        batch[index].unlocked = nil
        batch[index].gathered = nil
    }

    /// True while the import screen is showing its own result, where a banner would only repeat it.
    @ObservationIgnored var hubIsShowing = false

    private func announceSettled() {
        guard !hubIsShowing || UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your history is ready")
        if let stored {
            content.body = String(localized: "\(stored.days.formatted()) days and \(stored.sleeps.formatted()) nights are in. Open Aura to see them.")
        } else {
            content.body = String(localized: "Open Aura to see it.")
        }
        content.sound = .default
        content.opens("import", from: "settings-data")
        Task {
            // Onboarding asks for notices on the page after this one, so a quick import can finish first.
            let center = UNUserNotificationCenter.current()
            for _ in 0..<120 where await center.notificationSettings().authorizationStatus == .notDetermined {
                try? await Task.sleep(for: .seconds(5))
            }
            try? await center.add(UNNotificationRequest(identifier: "noop.import.settled", content: content, trigger: nil))
        }
    }

    @ObservationIgnored private var batchRunning = false

    private static func span(_ summary: ImportSummary) -> String {
        guard let first = summary.earliest, let last = summary.latest else { return "Read" }
        let style = Date.FormatStyle().month(.abbreviated).year()
        let from = first.formatted(style), to = last.formatted(style)
        return from == to ? from : String(localized: "\(from) to \(to)")
    }

    // MARK: Locked exports

    struct PasswordRequest: Equatable {
        let fileName: String
        let wasWrong: Bool
    }

    private(set) var passwordRequest: PasswordRequest?
    @ObservationIgnored private var passwordReply: CheckedContinuation<String?, Never>?

    /// Waits for the screen's answer. Nil means the person chose to skip this file.
    fileprivate func askPassword(fileName: String, wasWrong: Bool) async -> String? {
        await withCheckedContinuation { reply in
            passwordReply = reply
            passwordRequest = PasswordRequest(fileName: fileName, wasWrong: wasWrong)
        }
    }

    func answerPassword(_ password: String?) {
        passwordRequest = nil
        passwordReply?.resume(returning: password)
        passwordReply = nil
    }

    /// Opens a locked zip into a scratch folder, asking until the password fits or the person skips.
    private static func unlocked(_ zip: URL, name: String,
                                 ask: @MainActor (String, Bool) async -> String?) async throws -> URL? {
        var wasWrong = false
        while let password = await ask(name, wasWrong) {
            let folder = NoopScratch.file("unlocked-\(UUID().uuidString)")
            do {
                try await Task.detached(priority: .userInitiated) {
                    try LockedZip.unlock(zip, password: password, into: folder)
                }.value
                return folder
            } catch LockedZip.Failure.wrongPassword {
                try? FileManager.default.removeItem(at: folder)
                wasWrong = true
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
        }
        return nil
    }

    /// iOS cannot reopen an app, so this closes it, and onboarding is not asked again on the way back.
    func closeToLoadRestore() {
        UserDefaults.standard.set(true, forKey: "noop.onboarded")
        exit(0)
    }

    // MARK: Stored on this phone

    func loadStored(repo: Repository) async {
        guard let store = await repo.storeHandle() else {
            stored = nil
            storedUnavailable = true
            return
        }
        // Every namespace that the iOS import door can actually write. Counting only the active and
        // canonical WHOOP ids made Apple Health, Mi Band, Oura, Fitbit and Garmin disappear from this
        // card even though their rows were safely in the database.
        let ids = (
            repo.importedReadIds
                + repo.computedReadIds
                + [Repository.appleHealthSource, Repository.xiaomiBandSource]
                + Repository.wearableImportSources
        ).reduce(into: [String]()) { result, id in
            if !result.contains(id) { result.append(id) }
        }

        do {
            var days = Set<String>()
            // A "sleep" here is one stored sleep day. That lets Apple Health's daily sleep aggregate
            // and a wearable's matching session describe the same night without double-counting it.
            var sleeps = Set<String>()
            let sleepRowLimit = 100_001

            for id in ids {
                for metric in try await store.dailyMetrics(
                    deviceId: id,
                    from: "0000-01-01",
                    to: "9999-12-31"
                ) {
                    days.insert(metric.day)
                    if metric.totalSleepMin != nil { sleeps.insert(metric.day) }
                }

                let sessions = try await store.sleepSessions(
                    deviceId: id,
                    from: 0,
                    to: 4_102_444_800,
                    limit: sleepRowLimit
                )
                // Never present a truncated count as complete. Reaching this deliberately generous
                // bound is treated as unavailable until the store exposes an aggregate count query.
                guard sessions.count < sleepRowLimit else {
                    stored = nil
                    storedUnavailable = true
                    return
                }
                for session in sessions {
                    sleeps.insert(Repository.localDayKey(
                        Date(timeIntervalSince1970: TimeInterval(session.endTs))
                    ))
                }
            }

            let sorted = days.sorted()
            stored = Stored(days: days.count, sleeps: sleeps.count, first: sorted.first, last: sorted.last)
            storedUnavailable = false
        } catch {
            // A partial count is worse than an explicit unknown: it looks authoritative and can only
            // understate what the person has entrusted to the app.
            stored = nil
            storedUnavailable = true
        }
    }

    // MARK: The door in

    /// Pick one file and hand it to the importer that recognises it by content. The flow moves forward
    /// only: `reading`, then `imported` or `rejected`.
    func chooseAndImport(model: AppModel, navigation: NoopNavigation) {
        guard !isReading else { navigation.replace(with: .reading); return }
        Task {
            guard let picked = await DocumentPicker.importFile(Self.importTypes) else { return }
            await importFile(picked, model: model, navigation: navigation)
        }
    }

    /// Everything the importers recognise arrives as one of these; the content decides which reads it.
    static let importTypes: [UTType] = [.zip, .folder, .xml, .json, .commaSeparatedText, .plainText, .data, .item]

    func importFile(_ picked: URL, model: AppModel, navigation: NoopNavigation) async {
        guard !isReading else { return }
        navigation.replace(with: .reading)
        let outcome = await read(picked, model: model)
        // A reader who left the flow is not dragged back into it; the result waits for them.
        if navigation.route == .reading {
            switch outcome {
            case .imported: navigation.replace(with: .imported)
            case .rejected: navigation.replace(with: .rejected)
            case .idle: navigation.replace(with: .importHistory)
            case .reading: break
            }
        }
        if case .idle = outcome {
            notice = (String(localized: "Import stopped"), String(localized: "Nothing from this file was saved. Choose it again to bring it in."))
        }
    }

    /// Read one picked file into the record, moving `phase` through `reading` to its outcome. Used by
    /// this screen and by onboarding, which shows the same phases in its own page. A stopped read ends `idle`.
    @discardableResult
    func read(_ picked: URL, model: AppModel, unlocked: URL? = nil) async -> Phase {
        guard !isReading else { return phase }
        let size = (try? picked.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        phase = .reading(Reading(fileName: picked.lastPathComponent, fileSize: size, startedAt: Date()))
        let control = ImportControl { step in
            Task { @MainActor [weak self] in self?.show(step) }
        }
        importControl = control
        importStep = .reading(nil)
        canStopImport = true
        let outcome = await ImportControl.$current.withValue(control) {
            await Self.run(picked, model: model, unlocked: unlocked, control: control) { [weak self] name, wasWrong in
                await self?.askPassword(fileName: name, wasWrong: wasWrong)
            }
        }
        importControl = nil
        canStopImport = false
        phase = outcome
        await loadStored(repo: model.repo)
        return outcome
    }

    private func show(_ step: ImportControl.Step) {
        guard importControl != nil else { return }
        importStep = step
        if step == .saving { canStopImport = false }
    }

    func finishFlow() {
        if !isReading { phase = .idle }
    }

    // MARK: Shortcut import (noop://import-health)

    /// A decoded Health Shortcut payload waiting for the person to confirm it. Nothing is written
    /// before they do: custom URL schemes can be opened by any app or site.
    private(set) var pendingShortcut: ShortcutHealthImport.PendingImport?

    /// Decode a Shortcut link. A good one waits in `pendingShortcut` and this returns nil; a bad one
    /// returns its refusal so the shell can say why.
    func stageShortcut(_ url: URL) -> Phase? {
        switch ShortcutHealthImport.prepare(url: url) {
        case .success(let pending):
            pendingShortcut = pending
            return nil
        case .failure(let outcome):
            return Self.shortcutPhase(outcome)
        }
    }

    func cancelShortcut() { pendingShortcut = nil }

    /// Write the confirmed Shortcut payload, moving `phase` through `reading` like a picked file.
    func confirmShortcut(model: AppModel) async -> Phase {
        guard let pending = pendingShortcut else { return phase }
        pendingShortcut = nil
        guard !isReading else {
            return .rejected(Refused(fileName: Self.shortcutName,
                                     reason: String(localized: "Another import is running. Run the Shortcut again when it finishes.")))
        }
        phase = .reading(Reading(fileName: Self.shortcutName, fileSize: nil, startedAt: Date()))
        importStep = .saving
        let outcome: Phase
        if let store = await model.repo.storeHandle() {
            let result = await ShortcutHealthImport.ingest(prepared: pending, into: store)
            if case .imported = result {
                await model.repo.refresh()
                // The import can write only body measures (weight and others), which sit outside
                // refresh()'s diff, so drop the Apple Health cache for the next visit to re-read.
                model.repo.appleHealthCache = nil
                model.repo.appleHealthLoadedSeq = -1
            }
            outcome = Self.shortcutPhase(result)
        } else {
            outcome = .rejected(Refused(fileName: Self.shortcutName,
                                        reason: String(localized: "Couldn't open the local store.")))
        }
        phase = outcome
        await loadStored(repo: model.repo)
        return outcome
    }

    private static var shortcutName: String { String(localized: "Health Shortcut") }

    private static func shortcutPhase(_ outcome: ShortcutHealthImport.Outcome) -> Phase {
        switch outcome {
        case .imported(let days, let workouts):
            return .imported(Written(source: "Apple Health", summary: ImportSummary(
                sourceKind: .appleHealth, recordCount: days + workouts, earliest: nil, latest: nil,
                countsByCategory: ["days": days, "workouts": workouts])))
        case .nothingToImport:
            return .imported(Written(source: "Apple Health", summary: ImportSummary(
                sourceKind: .appleHealth, recordCount: 0, earliest: nil, latest: nil, countsByCategory: [:])))
        case .rejected(let reason):
            return .rejected(Refused(fileName: shortcutName, reason: reason))
        }
    }

    private static func run(_ picked: URL, model: AppModel, unlocked: URL? = nil, control: ImportControl,
                            askPassword: @MainActor (String, Bool) async -> String?) async -> Phase {
        let name = picked.lastPathComponent
        if picked.pathExtension.lowercased() == "noopbak" {
            return .rejected(Refused(fileName: name, reason: "This is a Noop backup. Tap Coming from Noop to restore it."))
        }
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        guard let store = await model.repo.storeHandle() else {
            return .rejected(Refused(fileName: name, reason: "The record on this phone could not be opened, so nothing was read. Try again after reopening Aura."))
        }
        // Taken while the file still exists: the copy is removed as soon as the read below gives up.
        var shape: String?
        do {
            let local = try await AppModel.materializeForImport(picked)
            defer { local.cleanup() }
            var source = unlocked ?? local.url
            var unlockedFolder: URL?
            defer { if let unlockedFolder { try? FileManager.default.removeItem(at: unlockedFolder) } }
            if unlocked == nil, LockedZip.isLocked(local.url) {
                guard let folder = try await Self.unlocked(local.url, name: name, ask: askPassword) else {
                    return .rejected(Refused(fileName: name, reason: "Skipped. This file needs the password that came with it."))
                }
                unlockedFolder = folder
                source = folder
            }
            do {
            try ImportControl.check()
            let kind: DataSourceKind?
            do {
                kind = try ImportCoordinator().detectKind(of: source)
            } catch ImportError.notAZipOrFolder {
                kind = nil   // no first-party marker: the wearable importer sniffs Oura, Fitbit or Garmin
            }
            // What the record held before, so the import's own rows can be written down and taken back.
            let before = (try? await store.importWatermarks()) ?? [:]
            var written: Written
            // The sources each importer writes under. The WHOOP export shares the strap's id, so it may only
            // claim the summary tables it writes, never the sample streams the strap fills meanwhile.
            let wroteUnder: [String]
            var onlyTables: Set<String>?
            switch kind {
            case .whoopExport:
                let summary = try await WhoopImporter.importExport(url: source, into: store, deviceId: model.deviceId)
                written = Written(source: "WHOOP export", summary: summary)
                wroteUnder = [model.deviceId]
                onlyTables = ImportLog.summaryTables
            case .appleHealth:
                let summary = try await AppleHealthImport.importExport(url: source, into: store, deviceId: model.appleDeviceId)
                model.repo.appleHealthCache = nil
                model.repo.appleHealthLoadedSeq = -1
                written = Written(source: "Apple Health", summary: summary)
                wroteUnder = [model.appleDeviceId]
            case .xiaomiBand:
                let summary = try await XiaomiImporter.importExport(url: source, into: store)
                written = Written(source: "Mi Band", summary: summary)
                wroteUnder = [XiaomiImporter.deviceId]
            case .ouraImport, .fitbitImport, .garminImport, .googleHealthImport,
                 .samsungImport, .withingsImport, .zeppImport, .polarImport, .stravaImport, nil:
                let profile = model.profile
                let maxHR = profile.effortHRmax
                let result = try await WearableImporter.importExport(url: source, into: store, maxHR: maxHR, sex: profile.sex)
                written = Written(source: result.brand.displayName, summary: result.summary)
                wroteUnder = [result.brand.sourceId]
            }
            let span = written.summary.earliest.flatMap { from in written.summary.latest.map { from...max(from, $0) } }
            written.batchId = try? await store.recordImport(kind: .file, source: written.source, fileName: name,
                                                            before: before, deviceIds: wroteUnder,
                                                            onlyTables: onlyTables, fileSpan: span).id
            try? await store.checkpointWAL()
            await model.repo.refresh()
            return .imported(written)
            } catch {
                guard !control.isStopped else { throw ImportControl.Stopped() }
                let file = source
                shape = await Task.detached(priority: .utility) { ExportShape.describe(file, name: name) }.value
                throw error
            }
        } catch where control.isStopped {
            return .idle
        } catch where control.isSaving {
            DataBackup.note("import save: \(error)")
            return .rejected(Refused(fileName: name, reason: "Aura could not save all of this file. Check that this phone has free space, then choose it again. Nothing is added twice."))
        } catch let error as ImportError {
            return .rejected(Refused(fileName: name, reason: Self.reason(for: error), shape: shape))
        } catch LockedZip.Failure.nothingReadable {
            return .rejected(Refused(fileName: name, reason: "This file was cut short, so Aura could not read it. Download it again and choose it again."))
        } catch {
            // Third-party parser errors can include the app's sandbox path. The screen already names
            // the selected file; do not expose an internal path or an unreviewed system sentence.
            return .rejected(Refused(
                fileName: name,
                reason: "Aura could not finish reading this file, so nothing from it was written. Check that the export finished downloading, then choose it again.",
                shape: shape
            ))
        }
    }

    /// Xiaomi's export is three CSVs that only read together. Chosen as loose files, they go into one folder
    /// that reads as the export it is, instead of three refusals. Returns the other files and that folder.
    private static func gatheringMiFitnessFiles(_ picked: [URL]) -> (others: [URL], folder: URL?) {
        let mi = picked.filter {
            $0.pathExtension.lowercased() == "csv" && $0.lastPathComponent.lowercased().contains("hlth_center_")
        }
        guard !mi.isEmpty else { return (picked, nil) }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Mi Fitness")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for url in mi {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                try fm.copyItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent))
            }
        } catch {
            try? fm.removeItem(at: folder.deletingLastPathComponent())
            return (picked, nil)
        }
        return (picked.filter { !mi.contains($0) }, folder)
    }

    private static func reason(for error: ImportError) -> String {
        switch error {
        case .fileNotFound:
            return "The file was gone by the time Aura went to read it. Nothing was written."
        // The importer's own text carries a sandbox path; the reader gets the finding without it.
        case .notAZipOrFolder:
            return "Aura could not recognise this as an export it reads. It is not one of the files in the list below, so nothing in it could be attached to a date."
        case .missingEntry(let entry):
            return String(localized: "This looks like an export, but it is missing \((entry as NSString).lastPathComponent), which Aura needs to read the rest.")
        case .xmlParseFailed:
            return "The file looks like an Apple Health export, but it could not be parsed. It may have been cut short while it was copied."
        case .emptyExport:
            return "Aura recognised the file, but it carried nothing that could be written."
        }
    }

    // MARK: The door out

    func exportBackup(repo: Repository) {
        guard !backupBusy else { return }
        backupBusy = true
        Task {
            let result = await DataBackup.runExport(checkpoint: { await repo.checkpointForBackup() })
            backupBusy = false
            switch result {
            case .cancelled: return
            case .exported(let url):
                notice = ("Backup saved", String(localized: "\(url.lastPathComponent) is ready to copy to your other phone."))
            case .imported:
                return
            // The file is valid and worth keeping — a restore just needs one confirmation. Said at
            // EXPORT time on purpose: the alternative is finding out during a restore, which is exactly
            // when the original is gone.
            case .exportedOversize(let url, _, _):
                notice = ("Backup saved, and it is a large one",
                          String(localized: "\(url.lastPathComponent) is ready. Your record is big enough that restoring it will ask you to confirm once."))
            // Not an export outcome; answered so the reading stays exhaustive if the shared type grows.
            case .restoreTooLarge:
                return
            case .noSpace, .failure:
                notifyBackupFailed(result)
            }
        }
    }

    /// Says how a backup to the chosen folder went.
    func notifyFolderBackup(_ result: DataBackup.BackupResult) {
        guard case .exported = result else { return notifyBackupFailed(result) }
        let place = FolderBackup.folderLabel() ?? String(localized: "your folder")
        notice = (String(localized: "Backed up"), String(localized: "A snapshot is in \(place)."))
    }

    private func notifyBackupFailed(_ result: DataBackup.BackupResult) {
        switch result {
        case .noSpace(let message):
            notice = (String(localized: "Not enough free space"), message)
            noticeOffersStorage = true
        case .failure(let message):
            notice = (String(localized: "The backup was not written"), message)
        default: break
        }
    }

    func exportCSV(repo: Repository) {
        guard !backupBusy else { return }
        backupBusy = true
        Task {
            let result = await CsvExport.run(repo: repo)
            backupBusy = false
            switch result {
            case .cancelled: return
            case .exported(let url):
                notice = ("CSV saved", String(localized: "\(url.lastPathComponent) reads back into Aura."))
            case .failure(let message):
                notice = ("The CSV was not written", message)
            }
        }
    }

    /// The one Restore, from Your data and from Bring in: a phone with a record asks add or replace once the
    /// file is checked; an empty phone simply restores it.
    func restoreBackupAsking(hasData: Bool) {
        guard !backupBusy, !isReading else { return }
        restoreAsks = hasData
        restoreBackup(merge: false)
    }

    /// The answer to the one question: add the backup, or replace everything with it.
    func restoreChosen(merge: Bool) {
        restoreMerges = merge
        restoreAsks = false
        restoreConfirmed()
    }

    func restoreBackup(merge: Bool = false) {
        guard !backupBusy, !isReading else { return }
        restoreMerges = merge
        backupBusy = true
        Task {
            guard let picked = await DocumentPicker.importFile(DataBackup.backupContentTypes()) else {
                backupBusy = false
                return
            }
            await offerBackup(picked, merge: merge)
        }
    }

    /// Checks a chosen backup and asks before anything changes: the build that wrote it, and whether it is
    /// added to the record or replaces it.
    private func offerBackup(_ picked: URL, merge: Bool) async {
        // A cut-off file still starts like a backup; say so here rather than after asking to replace.
        let torn = await Task.detached(priority: .utility) {
            DataBackup.isZipFile(at: picked) && DataBackup.verifyWrittenBackup(at: picked) == .torn
        }.value
        if torn {
            backupBusy = false
            notice = ("This backup is incomplete", "The file was cut off while it was saved or copied, so nothing was changed. Make a new backup in your old Noop app and choose that one.")
            return
        }
        // Nothing is replaced until the wearer has seen which build wrote the file and when, and, for Add, what
        // it would change here (read only).
        let asking = restoreAsks
        let (about, preview) = await Task.detached(priority: .utility) {
            (DataBackup.describe(picked), merge || asking ? DataBackup.preview(of: picked) : nil)
        }.value
        backupBusy = false
        pendingRestore = picked
        let addPreview = preview.map { "\n\n" + $0.text(asking: asking) } ?? ""
        if restoreAsks {
            confirmRestore = (about.map { String(localized: "This backup was \($0). Add brings in its history, goals and streak and keeps what is here. Replace makes this phone match the backup; what is here now is kept aside as a snapshot.") }
                ?? String(localized: "This file does not say which build wrote it. Add brings in its history, goals and streak and keeps what is here. Replace makes this phone match the backup; what is here now is kept aside as a snapshot.")) + addPreview
        } else if merge {
            confirmRestore = (about.map { String(localized: "This backup was \($0). Its history, goals and streak are added. Changes you made here stay.") }
                ?? String(localized: "This file does not say which build wrote it. Its history, goals and streak are added. Changes you made here stay.")) + addPreview
        } else {
            confirmRestore = about.map { String(localized: "This backup was \($0). It replaces everything on this phone; the current record is kept aside as a snapshot.") }
                ?? String(localized: "This file does not say which build wrote it. Restoring replaces everything on this phone; the current record is kept aside as a snapshot.")
        }
    }

    /// A file shared to Aura from Files, Mail or another app ("Open in Aura"). It is copied in first, since
    /// the link to the original may not outlive the moment, then handled like a chosen file: a Noop backup
    /// is offered to add to the record, anything else joins the import queue.
    func openShared(_ url: URL, model: AppModel) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let copy = NoopScratch.subdirectory("shared-\(UUID().uuidString)").appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
        } catch {
            notice = (String(localized: "Aura could not open this file"),
                      String(localized: "It may still be downloading. Open it again once it has finished."))
            return
        }
        // A file iOS dropped in Documents/Inbox for us is ours to remove once copied.
        if url.path.contains("/Documents/Inbox/") { try? FileManager.default.removeItem(at: url) }
        if copy.pathExtension.lowercased() == "noopbak" {
            guard !backupBusy, !isReading else { return }
            restoreMerges = true
            backupBusy = true
            Task { await offerBackup(copy, merge: true) }
        } else {
            Task { await readAll([copy], model: model) }
        }
    }

    func restoreConfirmed() {
        guard let file = pendingRestore, !backupBusy else { return }
        pendingRestore = nil
        confirmRestore = nil
        backupBusy = true
        Task { await restore(file, allowOversize: false) }
    }

    func dropPendingRestore() {
        if let file = pendingRestore { Self.removePickedCopy(file) }
        pendingRestore = nil
        confirmRestore = nil
        restoreAsks = false
    }

    /// The wearer confirmed a backup past the size ceiling. The file they already picked is reused, so a
    /// multi-gigabyte backup is not copied in a second time and no picker has to rise from a closing alert.
    func restoreOversizeBackup() {
        guard let file = oversizeBackup, !backupBusy else { return }
        oversizeBackup = nil
        oversizeRestore = nil
        backupBusy = true
        Task { await restore(file, allowOversize: true) }
    }

    func dropOversizeBackup() {
        if let file = oversizeBackup { Self.removePickedCopy(file) }
        oversizeBackup = nil
        oversizeRestore = nil
    }

    private func restore(_ file: URL, allowOversize: Bool) async {
        // Unzip, copy and snapshot run tens of seconds on a big record; keep them off the main actor.
        let merge = restoreMerges
        backupRun = NoopBackupRun(merge: merge)
        // A restore can take ten minutes: the screen stays awake, or iOS locks and suspends it.
        let idleWasDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        // The main queue, not a task per step, so the steps arrive in the order they happen.
        let progress: BackupProgress = { step in
            DispatchQueue.main.async { MainActor.assumeIsolated { NoopDataFlow.shared.reached(step) } }
        }
        let result = await Task.detached(priority: .utility) {
            merge ? DataBackup.merge(from: file, allowOversize: allowOversize, progress: progress)
                  : DataBackup.restore(from: file, allowOversize: allowOversize, progress: progress)
        }.value
        UIApplication.shared.isIdleTimerDisabled = idleWasDisabled
        backupBusy = false
        switch result {
        case .cancelled, .exported, .exportedOversize: backupRun = nil
        case .imported:
            if allowOversize { Self.removePickedCopy(file) }
            restoredNeedsReopen = true
            backupRun?.done = true
        // The size ceiling is a decompression guard against a hostile archive, and a backup the wearer
        // just picked out of their own files is a different threat model, so they may go ahead. (#1807)
        case .restoreTooLarge(let name, let limit):
            let cap = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            backupRun = nil
            // The sheet has to be gone before the question can rise.
            try? await Task.sleep(for: .seconds(0.6))
            oversizeBackup = file
            oversizeRestore = String(localized: "\(name.noopLocalized) is larger than the \(cap) Aura restores without asking. That limit is there to stop a damaged or hostile file from filling this phone; a backup you made yourself is not that. Restoring needs free space for the whole record. Nothing on this phone has changed yet.")
        case .noSpace(let message), .failure(let message):
            if allowOversize { Self.removePickedCopy(file) }
            backupRun?.failure = message
        }
    }

    private func reached(_ step: BackupStep) {
        // Adding to an empty record is a restore, and says so.
        if step == .replacing { backupRun?.merge = false }
        backupRun?.step = step
    }

    func dismissBackupRun() {
        backupRun = nil
    }

    /// The picker hands back a copy in this app's temporary folder; only that copy is ever removed.
    private static func removePickedCopy(_ file: URL) {
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL.path
        guard file.standardizedFileURL.path.hasPrefix(tmp) else { return }
        try? FileManager.default.removeItem(at: file)
    }
}
#endif
