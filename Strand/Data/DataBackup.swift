import Foundation
import os
import UIKit
import SQLite3
import StrandImport
import UniformTypeIdentifiers
import WhoopStore
import ZIPFoundation

/// The named stages of a restore or a merge, in the order they happen; a restore replaces where a merge adds.
enum BackupStep: Equatable, Sendable {
    case opening, checking, savingCopy, adding, replacing, settings
}

typealias BackupProgress = @Sendable (BackupStep) -> Void

private protocol PlainBackupError: LocalizedError {}

/// Whether Aura is in the background, readable from the thread a backup is written on.
private final class BackupGround: @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: false)
    private var watchers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default, state = state
        watchers = [center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in state.withLock { $0 = true } },
                    center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in state.withLock { $0 = false } }]
        DispatchQueue.main.async {
            let away = MainActor.assumeIsolated { UIApplication.shared.applicationState == .background }
            state.withLock { $0 = away }
        }
    }

    deinit { watchers.forEach(NotificationCenter.default.removeObserver) }

    var inBackground: Bool { state.withLock { $0 } }
}

/// Full-database EXPORT / IMPORT for device migration.
///
/// NOOP keeps everything in one SQLite file (`<AppSupport>/OpenWhoop/whoop.sqlite`, plus the
/// `-wal`/`-shm` WAL sidecars while the store is open). Export checkpoints the WAL (so the
/// single file is whole), then wraps the SQLite in a ZIP written as `.noopbak`, alongside a
/// small `settings.json` entry (#1000) carrying the whitelisted profile/display settings (see
/// `BackupSettings`) so a restore also brings back weight/height/units, not just the rows.
/// ZIP deflate typically cuts a 100 MB+ SQLite backup to 10–20 MB. The format is a standard
/// ZIP — users can rename `.noopbak` → `.zip` and extract the SQLite manually on any OS.
///
/// Import detects the format by magic bytes: ZIP (`PK\x03\x04`) or legacy plain SQLite. ZIP
/// backups are extracted to a temp dir, validated, then swapped in exactly like a plain import.
/// Old `.sqlite` / `.noopdb` backups keep working.
///
/// Sandbox-safe: relies on the `com.apple.security.files.user-selected.read-write` entitlement and
/// security-scoped access on the panel-returned URLs. Every path is best-effort — failures surface
/// as a `.failure` result and never crash.
enum DataBackup {
    /// Uncompressed ceiling for the SQLite entry, enforced while EXTRACTING (see `extractBackupZip`).
    /// Deliberately measured on the decompressed stream: this is a zip-bomb guard, and a zip bomb is by
    /// definition small compressed and enormous expanded, so a cap on the archive's own size would be
    /// trivially defeated. Compressing harder cannot help a user past it — the backup is already
    /// `.deflate`d and the count is of bytes landing on disk. (#1807)
    static let maxBackupSQLiteBytes: Int64 = 2_147_483_648
    private static let maxBackupSettingsBytes: Int64 = 1_048_576
    private static let maxBackupSveaBytes: Int64 = 128 * 1_048_576

    // MARK: - Result

    enum BackupResult {
        /// Export wrote the backup to `url`.
        case exported(URL)
        /// Export wrote the backup, but the database is larger than [maxBackupSQLiteBytes], the ceiling
        /// the restore path enforces. The file is valid and worth keeping — restoring it just needs the
        /// user to confirm once. Reported at EXPORT time because the alternative is finding out during a
        /// restore, which is exactly when the original is gone. (#1807)
        case exportedOversize(URL, bytes: Int64, limit: Int64)
        /// Import succeeded; a relaunch is required for it to take effect. `sidecar` is where the
        /// previous database was preserved, in case the user wants to roll back.
        case imported(sidecar: URL)
        /// The user dismissed the save/open panel — nothing happened, show nothing loud.
        case cancelled
        /// The restore stopped ONLY because an entry exceeds the size ceiling. Distinct from `failure`
        /// so the caller can offer to go ahead anyway: the cap is a decompression guard against a hostile
        /// archive, and a backup the user just picked out of their own files is a different threat model
        /// than the one it defends against. (#1807)
        case restoreTooLarge(name: String, limit: Int64)
        /// A backup that did not fit on this phone; `message` is user-facing, and the caller offers Storage.
        case noSpace(String)
        /// Something went wrong; `message` is user-facing.
        case failure(String)
    }

    // MARK: - Export

    /// Checkpoint the store and write the live database as a compressed `.noopbak` (single-entry
    /// ZIP) to a user-chosen file.
    ///
    /// - Parameter checkpoint: invoked first to flush the WAL into the main file. Pass
    ///   `repo.checkpointForBackup`. Must succeed — a failed checkpoint means committed pages still
    ///   live in the WAL and would be silently absent from the ZIP; we fail loudly rather than ship
    ///   a partial backup.
    @MainActor
    static func runExport(checkpoint: @escaping () async -> Bool) async -> BackupResult {
        let dbPath: String
        do { dbPath = try StorePaths.defaultDatabasePath() }
        catch { return failed(String(localized: "Aura couldn't open its record. Nothing was changed."), error) }

        let dbURL = URL(fileURLWithPath: dbPath)
        guard FileManager.default.fileExists(atPath: dbPath) else {
            return .failure(String(localized: "There's no Aura data to export yet. Import or record some first."))
        }

        // Flush the WAL so the single .sqlite carries everything. Required for ZIP (no sidecar
        // fallback in a single-file archive).
        guard await checkpoint() else {
            return .failure(String(localized: "Recent changes are still being saved. Try the export again in a moment."))
        }

        if let refusal = backupSpaceRefusal(dbPath: dbPath) { return refusal }

        let fm = FileManager.default

        // Stage the compressed backup in temp, then hand it to the share sheet.
        let staged = NoopScratch.file(defaultBackupName())
        do {
            if fm.fileExists(atPath: staged.path) { try fm.removeItem(at: staged) }
            // Off the main actor: same reason as the macOS branch (heavy read + DEFLATE). Only paths hop.
            try await Task.detached(priority: .utility) {
                try writeVerifiedBackupZip(dbURL: dbURL, to: staged, settingsJSON: currentSettingsJSON())
            }.value
        } catch {
            // Never leave a cut-off backup behind; one that could not be read back is of no use here either.
            try? fm.removeItem(at: staged)
            if isDiskFull(error) { return ranOutOfSpace(error, dbPath: dbPath) }
            return failed(plain(error) ?? String(localized: "The export didn't finish. Check free space and try again."), error)
        }
        guard let dest = await DocumentPicker.export(staged) else {
            try? fm.removeItem(at: staged)
            return .cancelled
        }
        return exportOutcome(dest, dbURL: dbURL)
    }

    /// Where the technical side of the last failure is kept for the bug report.
    static let lastFailureKey = "backup.lastFailure"

    /// The wearer reads `message`, short and plain; what SQLite or the system said goes to the bug report.
    private static func failed(_ message: String, _ detail: Any) -> BackupResult {
        note((detail as? ExportIntegrityFailure)?.complaint ?? "\(detail)")
        return .failure(message)
    }

    static func note(_ detail: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(detail.prefix(400))"
        UserDefaults.standard.set(line, forKey: lastFailureKey)
    }

    /// An error whose own words are already meant for the wearer.
    private static func plain(_ error: Error) -> String? { (error as? PlainBackupError)?.errorDescription }

    /// #1014 defence-in-depth (export side): the export's failure when the LIVE database itself is
    /// damaged. Thrown by `writeVerifiedBackupZip`; a `PlainBackupError`, so the
    /// export path shows its own short message and files `complaint` for the bug report.
    private struct ExportIntegrityFailure: PlainBackupError {
        let complaint: String
        var errorDescription: String? {
            String(localized: "Aura's record is damaged, so a backup would not restore. Export your data as CSV instead.")
        }
    }

    /// The freshly-written `.noopbak` failed a post-write structural check — its DB entry is missing or
    /// truncated, i.e. a torn write from a full disk / dying filesystem / flaky cloud sync mid-write.
    /// Thrown by `writeVerifiedBackupZip` so a bad backup fails at WRITE time, not silently — the old
    /// behaviour let a truncated file sit as a "successful" snapshot and only surface at restore (#1014).
    private struct BackupWriteIncomplete: PlainBackupError {
        var errorDescription: String? {
            String(localized: "The backup was cut off while saving. Free up space and try again.")
        }
    }

    /// Thrown when the written backup could not be READ BACK to check it, which is not the same thing as
    /// finding it damaged and must not be reported as though it were. The file is left where it is.
    private struct BackupWriteUnverified: PlainBackupError {
        var errorDescription: String? {
            String(localized: "The backup was saved but couldn't be checked. Export it again somewhere else.")
        }
    }

    /// The production export path: verify, then archive. GRDB checkpoints the WAL first (the
    /// callers' `checkpoint()` guard), so at this point the single file IS the whole store — run a
    /// read-only `PRAGMA quick_check` over it BEFORE zipping (#1014). Archiving an already-corrupt
    /// database writes a `.noopbak` that only fails the import-side integrity gate months later,
    /// when the original data may be long gone; failing loudly NOW is the honest move. The read-only
    /// probe sits safely beside the app's open GRDB pool (WAL allows concurrent readers).
    /// `writeBackupForTesting` deliberately bypasses this so tests can build damaged containers.
    /// `.exported`, or `.exportedOversize` when the database is past the ceiling the restore path
    /// enforces. Measured on the DATABASE, not the finished archive: the archive is `.deflate`d and the
    /// cap the restore checks counts the DECOMPRESSED stream, so the zip's own size says nothing about
    /// whether it can be read back. (#1807)
    private static func exportOutcome(_ dest: URL, dbURL: URL) -> BackupResult {
        // Any finished export counts as a backup for the "only on this phone" reminder (`AuraNotices`).
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastExportKey)
        let attrs = try? FileManager.default.attributesOfItem(atPath: dbURL.path)
        guard let bytes = (attrs?[.size] as? NSNumber)?.int64Value,
              bytes > maxBackupSQLiteBytes else { return .exported(dest) }
        return .exportedOversize(dest, bytes: bytes, limit: maxBackupSQLiteBytes)
    }

    /// Seconds since 1970 of the last finished `.noopbak` export, manual or automatic.
    static let lastExportKey = "backup.lastExportAt"

    /// The smallest a real database entry can be: SQLite's own file header is exactly this long, so
    /// anything shorter cannot be a database whatever else it looks like.
    static let minimumBackupEntryBytes: UInt32 = 100

    /// Whether the `.noopbak` at `url` is a COMPLETE archive carrying a plausible database entry.
    ///
    /// #1014 (write-side): the SOURCE is verified before archiving, but the PRODUCED file can still be
    /// torn by a full disk, a dying filesystem, or a cloud client that drops the tail mid-write, and such
    /// a truncated `.noopbak` otherwise "restores" into an empty store, caught only by the import-side
    /// quick_check much later, when the original may be long gone.
    ///
    /// Opening an `Archive` for reading parses the CENTRAL DIRECTORY, which lives at the end of a ZIP, so
    /// a file cut short does not open at all. That is cheap (an index read, no extraction) and is what
    /// makes this catch truncation rather than merely mis-content.
    ///
    /// Extracted from `writeVerifiedBackupZip` so it can be driven against hand-built archives: this
    /// guard has protected every export since #1014 and, until now, had no test of its own. The Android
    /// twin is `DataBackup.hasEndOfCentralDirectory` plus `backupStreamIsIntact`, which has to find the
    /// end record itself because `ZipInputStream` never looks for one.
    /// What a post-write check concluded about the file just produced.
    ///
    /// `unverifiable` exists so that failing to READ a backup is never mistaken for evidence against it.
    /// The caller DELETES a `torn` file, and deleting on "we could not look" would let a transient read
    /// failure destroy a backup that was perfectly good. Twin of the Android `BackupWriteVerdict`.
    enum BackupWriteVerdict: Equatable { case intact, torn, unverifiable }

    /// Re-read the `.noopbak` just written to `url` and say what it looks like.
    ///
    /// Unreadable is its own answer rather than a bad one: it says nothing about the CONTENT, and the
    /// caller's response to `torn` is destructive. Past that gate a file that will not open as an
    /// archive really is torn, because opening one only reads the central directory a complete ZIP has.
    static func verifyWrittenBackup(at url: URL) -> BackupWriteVerdict {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return .unverifiable }
        guard let written = try? Archive(url: url, accessMode: .read),
              let dbEntry = written.first(where: { ($0.path as NSString).lastPathComponent == backupEntryName }),
              dbEntry.uncompressedSize >= minimumBackupEntryBytes else { return .torn }
        return .intact
    }

    /// Convenience over `verifyWrittenBackup(at:)` for callers that only care whether it passed.
    static func writtenBackupIsIntact(at url: URL) -> Bool {
        verifyWrittenBackup(at: url) == .intact
    }

    static func writeVerifiedBackupZip(dbURL: URL, to dest: URL, settingsJSON: Data?) throws {
        // #2885: zip a snapshot, not the live file. The store stays open, so a checkpoint during a slow
        // (backgrounded) zip rewrote pages under the reader and the archive held a torn mix. The snapshot is
        // taken in one read transaction, so it is consistent and doesn't block strap writes. It shares its
        // blocks with the record; only where that is not possible is it a full copy.
        let copy = NoopScratch.file("backup-copy-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: copy.path + s) } }
        if !BackupDatabase.clone(at: dbURL.path, to: copy.path) {
            if let available = availableBytes(near: dbURL.path),
               BackupSpace.shortfall(required: BackupSpace.requiredForBackup(recordBytes: fileSize(dbURL.path)), available: available) != nil {
                throw SnapshotError(errorDescription: "no clone, and no room for a full copy", diskFull: true)
            }
            try snapshotDatabase(at: dbURL.path, to: copy.path)
        }
        if let complaint = DatabaseIntegrity.quickCheckFailure(atPath: copy.path) {
            throw ExportIntegrityFailure(complaint: complaint)
        }
        let ground = BackupGround()
        let pace = BackupPace(inBackground: { ground.inBackground })
        try writeBackupZip(dbURL: copy, to: dest, settingsJSON: settingsJSON, manifestJSON: currentManifestJSON(), pace: pace.step)
        var verdict = verifyWrittenBackup(at: dest)
        if verdict == .intact {
            // Everything in it is unpacked once more, without keeping it: a bad byte anywhere shows here.
            do { verdict = try BackupDatabase.readsBack(dest, entry: backupEntryName, size: fileSize(copy.path), pace: pace.step) ? .intact : .torn }
            catch { verdict = .unverifiable }
        }
        switch verdict {
        case .intact:
            break
        case .torn:
            // Never leave a corrupt file behind masquerading as a good snapshot.
            try? FileManager.default.removeItem(at: dest)
            throw BackupWriteIncomplete()
        case .unverifiable:
            // Failing to READ it back is not evidence against it, so it is LEFT IN PLACE. Deleting here
            // would let a transient read failure destroy a backup that was perfectly good.
            throw BackupWriteUnverified()
        }
    }

    /// Write the live SQLite at `dbURL` into a fresh deflate ZIP at `dest`: the DB under the canonical
    /// entry name `noop-backup.sqlite`, plus (#1000) an optional second entry `settings.json` carrying
    /// the whitelisted profile/display settings, so a restore brings back weight/height/units and not
    /// just the rows. Entry names, entry ORDER (DB first — older importers stop at the first `.sqlite`
    /// entry) and deflate compression match the Android exporter byte-for-byte at the container level,
    /// so a `.noopbak` produced on either platform imports on the other. `settingsJSON == nil` writes
    /// the legacy single-entry ZIP. Mirrors the `Archive` idiom in `WhoopCsvExporter`.
    /// #1410: this build's provenance manifest (Bundle version/build + GRDB schema + export time) as JSON.
    private static func currentManifestJSON() -> Data {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let json = BackupManifest.json(appVersion: version, appBuild: build, platform: "apple",
                                       schemaVersion: WhoopStoreInfo.schemaVersion,
                                       exportedAtMs: Int64(Date().timeIntervalSince1970 * 1000))
        return Data(json.utf8)
    }

    private static func writeBackupZip(dbURL: URL, to dest: URL, settingsJSON: Data?, manifestJSON: Data,
                                       pace: () -> Void = {}) throws {
        let archive = try Archive(url: dest, accessMode: .create)
        try BackupDatabase.add(at: dbURL.path, to: archive, as: backupEntryName, pace: pace)
        let fm = FileManager.default
        // Stage each JSON through a temp file so it uses the exact same file-URL addEntry idiom as the DB
        // entry (one container code path, no provider-API variant to drift).
        if let settingsJSON {
            let tmpJSON = NoopScratch.file("settings-\(UUID().uuidString).json")
            try settingsJSON.write(to: tmpJSON)
            defer { try? fm.removeItem(at: tmpJSON) }
            try archive.addEntry(with: BackupSettings.entryName, fileURL: tmpJSON, compressionMethod: .deflate)
        }
        // Only when the wearer has chosen to include Svea: see `SveaBackupBundle`.
        if UserDefaults.standard.bool(forKey: SveaBackupBundle.optInKey),
           let svea = SveaBackupBundle.encode(directory: sveaDirectory, defaults: .standard) {
            let tmpSvea = NoopScratch.file("svea-\(UUID().uuidString).plist")
            try svea.write(to: tmpSvea)
            defer { try? fm.removeItem(at: tmpSvea) }
            try archive.addEntry(with: SveaBackupBundle.entryName, fileURL: tmpSvea, compressionMethod: .deflate)
        }
        // Scale keys, unless the wearer left them out: see `BackupScaleKeys`.
        if BackupScaleKeys.included, let keys = BackupScaleKeys.encode() {
            let tmpKeys = NoopScratch.file("scale-keys-\(UUID().uuidString).plist")
            try keys.write(to: tmpKeys)
            defer { try? fm.removeItem(at: tmpKeys) }
            try archive.addEntry(with: BackupScaleKeys.entryName, fileURL: tmpKeys, compressionMethod: .deflate)
        }
        // Workout GPS routes: they live in defaults, not in the database (`BackupRoutes`).
        if let routes = BackupRoutes.encode(owned: workoutRouteKeys(at: dbURL)) {
            let tmpRoutes = NoopScratch.file("routes-\(UUID().uuidString).plist")
            try routes.write(to: tmpRoutes)
            defer { try? fm.removeItem(at: tmpRoutes) }
            try archive.addEntry(with: BackupRoutes.entryName, fileURL: tmpRoutes, compressionMethod: .deflate)
        }
        // Stored rather than deflated: a JPEG does not shrink, and each goes straight from its file.
        if UserDefaults.standard.bool(forKey: BackupProgressPhotos.optInKey) {
            for name in (try? fm.contentsOfDirectory(atPath: progressPhotosDirectory.path)) ?? [] {
                let entry = "\(BackupProgressPhotos.entryFolder)/\(name)"
                let file = progressPhotosDirectory.appendingPathComponent(name)
                // A photo the locked phone will not open is skipped, not a failed backup; the next one has it.
                guard BackupProgressPhotos.photoName(forEntry: entry) != nil,
                      let handle = try? FileHandle(forReadingFrom: file) else { continue }
                try? handle.close()
                try archive.addEntry(with: entry, fileURL: file, compressionMethod: .none)
            }
        }
        // Lab report pages, unless the wearer turned them off (see `BackupLabReports`).
        let labDays = BackupLabReports.isIncluded()
            ? ((try? fm.contentsOfDirectory(atPath: labReportsDirectory.path)) ?? []) : []
        for day in labDays {
            let folder = labReportsDirectory.appendingPathComponent(day, isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
                // A report's own folder (`LabReportFolders`), or a page not yet moved out of its date's folder.
                let report = folder.appendingPathComponent(name, isDirectory: true)
                let files = LabReportFolders.isReportFolder(name)
                    ? ((try? fm.contentsOfDirectory(atPath: report.path)) ?? []).map { ("\(name)/\($0)", report.appendingPathComponent($0)) }
                    : [(name, folder.appendingPathComponent(name))]
                for (path, file) in files {
                    let entry = "\(BackupLabReports.entryFolder)/\(day)/\(path)"
                    guard BackupLabReports.page(forEntry: entry) != nil,
                          let handle = try? FileHandle(forReadingFrom: file) else { continue }
                    try? handle.close()
                    try archive.addEntry(with: entry, fileURL: file, compressionMethod: .none)
                }
            }
        }
        // #1410: manifest LAST (after the DB + optional settings) and ALWAYS written — even a legacy
        // nil-settings backup states which build produced it.
        let tmpManifest = NoopScratch.file("manifest-\(UUID().uuidString).json")
        try manifestJSON.write(to: tmpManifest)
        defer { try? fm.removeItem(at: tmpManifest) }
        try archive.addEntry(with: BackupManifest.entryName, fileURL: tmpManifest, compressionMethod: .deflate)
    }

    /// Set once a restore has put Svea's files back; the stores stop writing until the relaunch it asks for.
    nonisolated(unsafe) static var restoredThisRun = false

    /// Where Svea's chats and plans are kept (`CoachConversationStore`, `CoachPlanStore`).
    private static var sveaDirectory: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("com.noopapp.noop", isDirectory: true)
    }

    /// Where the Labs screens keep each report's pages (`NoopLabReports`), one folder per report inside its date's
    /// folder (`LabReportFolders`).
    private static var labReportsDirectory: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("LabReports", isDirectory: true)
    }

    /// Where `NoopProgressPhotoFiles` keeps the images.
    private static var progressPhotosDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return docs.appendingPathComponent("ProgressPhotos", isDirectory: true)
    }

    /// This device's whitelisted profile/display settings (see `BackupSettings.whitelist`) as the
    /// `settings.json` payload, or nil when nothing whitelisted was ever set (a fresh install then
    /// exports a legacy DB-only ZIP, which is the right degrade). UserDefaults is thread-safe, so
    /// the detached export tasks may call this off the main actor.
    private static func currentSettingsJSON() -> Data? {
        var values = BackupSettings.snapshot(from: .standard)
        // #1361: bridge the user's custom journal BEHAVIOURS into the whitelisted `journal.customBehaviors`
        // as a newline-joined name list (byte-identical to Android's `noop.journalCustomQuestions`). The
        // journal EFFECTS ride the DB backup, but the DEFINITIONS live only here. `JournalCatalogStore`
        // is @MainActor and this may run off it, so decode the items blob directly and take the custom
        // canonicals. Skipped when there are none.
        if let blob = UserDefaults.standard.data(forKey: JournalCatalogBackupKeys.items),
           let items = try? JSONDecoder().decode([JournalCatalogItem].self, from: blob) {
            let customs = items.filter(\.custom).map(\.canonical)
            if !customs.isEmpty { values["journal.customBehaviors"] = customs.joined(separator: "\n") }
        }
        if let aura = BackupAuraState.encode(from: .standard) { values[BackupAuraState.canonicalKey] = aura }
        return BackupSettings.encode(values)
    }

    /// (Backup & Sync) Write a `.noopbak` to a SPECIFIC `dest` URL with NO save panel: the folder /
    /// auto-backup path. Checkpoints the WAL (so the single `.sqlite` is whole) then writes the same
    /// deflate ZIP via the same `writeBackupZip` the interactive export uses, so folder / auto backups
    /// are byte-identical to a manual export. The CALLER owns any security-scoped access to `dest`
    /// (start/stop around this call). Never presents UI, so it is safe off the main actor.
    static func writeBackup(checkpoint: @escaping () async -> Bool, to dest: URL) async -> BackupResult {
        let dbPath: String
        do { dbPath = try StorePaths.defaultDatabasePath() }
        catch { return failed(String(localized: "Aura couldn't open its record. Nothing was changed."), error) }

        let dbURL = URL(fileURLWithPath: dbPath)
        guard FileManager.default.fileExists(atPath: dbPath) else {
            return .failure(String(localized: "There's no Aura data to export yet."))
        }
        // Flush the WAL into the single file (same requirement as the interactive export: a single-file
        // ZIP has no sidecar fallback, so committed pages still in the WAL would otherwise be absent).
        guard await checkpoint() else {
            return .failure(String(localized: "Recent changes are still being saved. Try the backup again in a moment."))
        }
        if let refusal = backupSpaceRefusal(dbPath: dbPath) { return refusal }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try writeVerifiedBackupZip(dbURL: dbURL, to: dest, settingsJSON: currentSettingsJSON())
            return exportOutcome(dest, dbURL: dbURL)
        } catch {
            if isDiskFull(error) {
                try? FileManager.default.removeItem(at: dest)
                return ranOutOfSpace(error, dbPath: dbPath)
            }
            return failed(plain(error) ?? String(localized: "The backup didn't finish. Check free space and try again."), error)
        }
    }

    /// Test seam: write a `.noopbak` for an EXPLICIT source database (no checkpoint, no `StorePaths`),
    /// so a unit test can round-trip a throwaway SQLite through the exact ZIP container the app writes.
    /// `settings` (canonical `BackupSettings` keys) adds the `settings.json` entry; nil writes the
    /// legacy single-entry ZIP — tests cover both shapes. Not used by app code; production goes
    /// through `writeBackup(checkpoint:to:)`.
    static func writeBackupForTesting(databaseAt dbURL: URL, to dest: URL,
                                      settings: [String: Any]? = nil) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try writeBackupZip(dbURL: dbURL, to: dest,
                           settingsJSON: settings.flatMap { BackupSettings.encode($0) },
                           manifestJSON: currentManifestJSON())
    }

    // MARK: - Import

    /// Restore a chosen backup file directly, with NO picker. The Backup & Sync folder flow calls this
    /// with a snapshot it already resolved from the user's backup folder (the caller owns any
    /// security-scoped access around the call). Runs against the live database path.
    ///
    /// Reuses the exact same hardened path as the picker import: ZIP extraction, SQLite magic-byte
    /// validation, GRDB-origin rejection (a foreign-but-valid SQLite is refused), a timestamped
    /// sidecar snapshot of the current store, and rollback-on-failure so a failed restore leaves the
    /// live database untouched.
    static func restore(from pickedSource: URL, allowOversize: Bool = false,
                        progress: BackupProgress? = nil) -> BackupResult {
        let dbPath: String
        do { dbPath = try StorePaths.defaultDatabasePath() }
        catch { return failed(String(localized: "Aura couldn't open its record. Nothing was changed."), error) }
        return restore(from: pickedSource, toDatabaseAt: dbPath, allowOversize: allowOversize, progress: progress)
    }

    /// The hardened restore core, with the destination database path injected so it is unit-testable
    /// against a throwaway DB (real file I/O, never the user's live store). Behaviour is identical to
    /// the previous `runImport` body; only the picker and path-resolution moved out to the callers.
    /// `settingsDefaults` is where a `settings.json` entry (#1000) is re-applied — injected for the
    /// same reason as `dbPath` (tests use a suite-scoped UserDefaults, never the runner's real domain).
    static func restore(from pickedSource: URL, toDatabaseAt dbPath: String,
                        settingsDefaults: UserDefaults = .standard,
                        allowOversize: Bool = false,
                        progress: BackupProgress? = nil) -> BackupResult {
        if let refusal = spaceRefusal(for: pickedSource, dbPath: dbPath, merging: false) { return refusal }
        let fm = FileManager.default
        let source: URL
        let extractedDir: URL?
        switch stage(pickedSource, allowOversize: allowOversize, progress: progress) {
        case .stop(let result): return result
        case .ready(let staged):
            source = staged.source
            extractedDir = staged.extractedDir
        }
        defer { if let d = extractedDir { try? fm.removeItem(at: d) } }

        let dbURL = URL(fileURLWithPath: dbPath)

        // A backup from another Noop build (a fork) carries that build's schema, which this build's migrator
        // may not be able to upgrade: 12.2.1 could not open a Forge database at all. Its rows go into a new
        // store with this build's own schema instead, and that store is what lands.
        let imported = dbURL.deletingLastPathComponent().appendingPathComponent("whoop-importing-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm", "-journal"] { removeIfPresent(URL(fileURLWithPath: imported.path + s)) } }
        let foreign = !((try? BackupMerge.foreignMigrations(at: source.path)) ?? []).isEmpty
        if foreign {
            let need = BackupSpace.required(backupBytes: fileSize(source.path), recordBytes: 0, merging: false)
            if let available = availableBytes(near: dbPath),
               let missing = BackupSpace.shortfall(required: need, available: available) {
                let more = ByteCountFormatter.string(fromByteCount: missing, countStyle: .file)
                return .failure(String(localized: "This phone needs about \(more) more free space. Nothing was changed."))
            }
            do {
                _ = try BackupMerge.importIntoFreshStore(from: source.path, to: imported.path,
                                                         source: backupSource(foreign: true),
                                                         fileName: pickedSource.lastPathComponent)
            } catch {
                return failed(String(localized: "This backup is from another app and couldn't be read. Nothing was changed."), error)
            }
        }
        let landing = foreign ? imported : source

        do {
            progress?(.savingCopy)
            // Snapshot the current DB to a timestamped side file so the user can roll back. Through
            // SQLite's backup API, not a file copy (#2877): the store is still open, so recent commits
            // can sit only in -wal, which a copy of the main file misses and the swap below deletes.
            var sidecar = dbURL.deletingLastPathComponent()
                .appendingPathComponent("whoop-replaced-\(timestamp()).sqlite")
            if fm.fileExists(atPath: dbURL.path) {
                if fm.fileExists(atPath: sidecar.path) { try fm.removeItem(at: sidecar) }
                do {
                    try snapshotDatabase(at: dbURL.path, to: sidecar.path)
                } catch {
                    // A store too damaged to read is exactly the one a user restores over: keep the raw
                    // main file as before rather than refusing the restore.
                    try fm.copyItem(at: dbURL, to: sidecar)
                }
            } else {
                // Nothing to preserve (fresh install); report a placeholder so the message reads sensibly.
                sidecar = dbURL
            }

            progress?(.replacing)
            // Before the first byte moves: from here nothing this process writes reaches the restored store.
            if LiveStoreReplacement.isLiveStore(dbPath) { LiveStoreReplacement.markReplaced() }
            if let failure = swapIn(landing, at: dbURL, rollback: sidecar) { return failure }
            if LiveStoreReplacement.isLiveStore(dbPath) { LiveStoreReplacement.markLanded() }

            // Restore sidecars only for legacy plain-SQLite backups whose WAL wasn't
            // checkpointed at export. ZIP imports are always checkpointed; no sidecars expected.
            // Deliberately AFTER the post-swap integrity check (see above) — this is best-effort
            // (`try?` inside) and can't throw, so the rollback semantics are unchanged.
            if extractedDir == nil, !foreign {
                restoreSidecar(from: source, toMainPath: dbPath, suffix: "-wal")
                restoreSidecar(from: source, toMainPath: dbPath, suffix: "-shm")
            }

            progress?(.settings)
            // #1000: re-apply the backup's whitelisted profile/display settings (weight, height, age,
            // sex, HR-max override, unit prefs) — but only NOW, after the DB swap landed. A failed or
            // rolled-back restore returns above and never touches settings. Legacy single-entry ZIPs
            // and plain-SQLite backups have no `settings.json` (extractedDir nil / entry absent) and
            // restore exactly as before — no settings, no error. A malformed settings entry degrades
            // to "fewer keys applied" inside BackupSettings.decode; it can never fail the restore.
            if let extractedDir {
                // Only on a real restore: a test's injected defaults must not reach this phone's chats.
                if settingsDefaults === UserDefaults.standard,
                   let svea = try? Data(contentsOf: extractedDir.appendingPathComponent(SveaBackupBundle.entryName)) {
                    SveaBackupBundle.apply(svea, directory: sveaDirectory, defaults: settingsDefaults)
                    restoredThisRun = true
                }
                if settingsDefaults === UserDefaults.standard,
                   let keys = try? Data(contentsOf: extractedDir.appendingPathComponent(BackupScaleKeys.entryName)) {
                    BackupScaleKeys.apply(keys)
                }
                if settingsDefaults === UserDefaults.standard {
                    restoreProgressPhotos(from: extractedDir)
                    // Replace: this phone's report pages go aside, as the record's copy does, never deleted. If
                    // they cannot move, the backup's pages are added to them as before.
                    LabReportFolders.moveAside(root: labReportsDirectory, stamp: timestamp())
                    restoreLabReports(from: extractedDir)
                    BackupRoutes.replace(with: try? Data(contentsOf: extractedDir.appendingPathComponent(BackupRoutes.entryName)))
                    Repository.clearSavedCaches()
                }
                let settingsURL = extractedDir.appendingPathComponent(BackupSettings.entryName)
                if let data = try? Data(contentsOf: settingsURL) {
                    let decoded = BackupSettings.decode(data)
                    BackupSettings.apply(decoded, to: settingsDefaults)
                    if let aura = decoded[BackupAuraState.canonicalKey] as? String {
                        BackupAuraState.apply(aura, to: settingsDefaults)
                        #if os(iOS)
                        AppIconRecord.restored(in: settingsDefaults)
                        #endif
                    }
                    // #1361: restore custom journal behaviours. `JournalCatalogStore` is @MainActor and
                    // this runs off it, so write the restored names to the legacy `journal.customQuestions`
                    // array, clear any stale hidden list, and drop the v2 items blob — on the relaunch a
                    // restore forces, the store's init migrates those names into fresh v2 items (the same
                    // path a pre-v2 install takes). Only when the backup carried them.
                    if let joined = decoded["journal.customBehaviors"] as? String {
                        let names = joined.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
                        settingsDefaults.set(names, forKey: JournalCatalogBackupKeys.legacyCustom)
                        settingsDefaults.set([String](), forKey: JournalCatalogBackupKeys.legacyHidden)
                        settingsDefaults.removeObject(forKey: JournalCatalogBackupKeys.items)
                    }
                }
            }
            // #57 debug: record when a restore swapped the DB, so the export can correlate a restore with a
            // later write stall (a restore not followed by a relaunch is the #57 failure).
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "backup.lastRestoreAt")
            return .imported(sidecar: sidecar)
        } catch {
            return failed(String(localized: "The restore didn't finish. Nothing was changed."), error)
        }
    }

    /// Coming from Noop: adds a backup's history to this phone's record and changes nothing already in it.
    /// Where both hold a row (the same sample, night or day), this phone's row stays. Goals, the streak,
    /// chests and settings still at their defaults come back too (`BackupMergeSettings`). On an empty record
    /// (a fresh install) it is a plain restore, so the backup's settings, Svea and scale keys come too.
    static func merge(from pickedSource: URL, allowOversize: Bool = false,
                      progress: BackupProgress? = nil) -> BackupResult {
        let dbPath: String
        do { dbPath = try StorePaths.defaultDatabasePath() }
        catch { return failed(String(localized: "Aura couldn't open its record. Nothing was changed."), error) }
        return merge(from: pickedSource, toDatabaseAt: dbPath, allowOversize: allowOversize, progress: progress)
    }

    /// The merge core, with the destination injected for tests, like `restore(from:toDatabaseAt:)`.
    static func merge(from pickedSource: URL, toDatabaseAt dbPath: String,
                      settingsDefaults: UserDefaults = .standard,
                      allowOversize: Bool = false,
                      progress: BackupProgress? = nil) -> BackupResult {
        guard recordHoldsData(at: dbPath) else {
            return restore(from: pickedSource, toDatabaseAt: dbPath, settingsDefaults: settingsDefaults,
                           allowOversize: allowOversize, progress: progress)
        }
        if let refusal = spaceRefusal(for: pickedSource, dbPath: dbPath, merging: true) { return refusal }
        let fm = FileManager.default
        let staged: StagedBackup
        switch stage(pickedSource, allowOversize: allowOversize, progress: progress) {
        case .stop(let result): return result
        case .ready(let s): staged = s
        }
        defer { if let d = staged.extractedDir { try? fm.removeItem(at: d) } }

        let dbURL = URL(fileURLWithPath: dbPath)
        let dir = dbURL.deletingLastPathComponent()
        let sidecar = dir.appendingPathComponent("whoop-replaced-\(timestamp()).sqlite")
        let work = dir.appendingPathComponent("whoop-merging-\(UUID().uuidString).sqlite")
        defer { for s in ["", "-wal", "-shm", "-journal"] { removeIfPresent(URL(fileURLWithPath: work.path + s)) } }

        let isLive = LiveStoreReplacement.isLiveStore(dbPath)
        // Set before the snapshot, as a restore does before its swap: what this process writes from here on is
        // not in the merged store, so the strap must keep it for the relaunch rather than trim it.
        if isLive { LiveStoreReplacement.markReplaced() }
        do {
            progress?(.savingCopy)
            if fm.fileExists(atPath: sidecar.path) { try fm.removeItem(at: sidecar) }
            try snapshotDatabase(at: dbPath, to: sidecar.path)
            try fm.copyItem(at: sidecar, to: work)
            progress?(.adding)
            let foreign = !((try? BackupMerge.foreignMigrations(at: staged.source.path)) ?? []).isEmpty
            _ = try BackupMerge.merge(into: work.path, from: staged.source.path,
                                      source: backupSource(foreign: foreign), fileName: pickedSource.lastPathComponent)
            PersonalInsightsStore.invalidate()
        } catch {
            // The record was never touched, so its snapshot is only taking space.
            removeIfPresent(sidecar)
            return failed(String(localized: "This backup couldn't be added. Nothing was changed."), error)
        }
        if let complaint = DatabaseIntegrity.quickCheckFailure(atPath: work.path) {
            removeIfPresent(sidecar)
            return failed(String(localized: "This backup couldn't be added. Nothing was changed."), complaint)
        }
        if let failure = swapIn(work, at: dbURL, rollback: sidecar) { return failure }
        if isLive { LiveStoreReplacement.markLanded() }

        progress?(.settings)
        // Goals, the streak, chests and untouched settings come back; Svea stays as it is on this phone.
        if let extractedDir = staged.extractedDir,
           let data = try? Data(contentsOf: extractedDir.appendingPathComponent(BackupSettings.entryName)) {
            #if os(iOS)
            BackupMergeSettings.apply(data, to: settingsDefaults)
            #endif
        }
        // Photos and lab report pages add up the same way.
        if isLive, let extractedDir = staged.extractedDir {
            restoreProgressPhotos(from: extractedDir)
            restoreLabReports(from: extractedDir)
            if let routes = try? Data(contentsOf: extractedDir.appendingPathComponent(BackupRoutes.entryName)) {
                BackupRoutes.apply(routes)
            }
            Repository.clearSavedCaches()
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "backup.lastRestoreAt")
        return .imported(sidecar: sidecar)
    }

    /// The refusal when this phone lacks the room to bring `pickedSource` in, or nil when it has it (or the
    /// free space cannot be read). Checked before anything is unpacked: a phone that runs out part way can be
    /// left with an empty or half-written record that still reports success.
    private static func spaceRefusal(for pickedSource: URL, dbPath: String, merging: Bool) -> BackupResult? {
        let backupBytes: Int64
        if isZipFile(at: pickedSource), let archive = try? Archive(url: pickedSource, accessMode: .read) {
            backupBytes = archive.reduce(Int64(0)) { $0 + ($1.type == .file ? Int64($1.uncompressedSize) : 0) }
        } else {
            backupBytes = fileSize(pickedSource.path)
        }
        let recordBytes = fileSize(dbPath) + fileSize(dbPath + "-wal")
        guard let available = availableBytes(near: dbPath) else { return nil }
        let required = BackupSpace.required(backupBytes: backupBytes, recordBytes: recordBytes, merging: merging)
        guard let missing = BackupSpace.shortfall(required: required, available: available) else { return nil }
        let need = ByteCountFormatter.string(fromByteCount: missing, countStyle: .file)
        return .failure(String(localized: "This phone needs about \(need) more free space. Nothing was changed."))
    }

    /// The refusal when this phone lacks the room to write a backup, or nil when it has it. Checked first: a
    /// phone that fills up part way fails deep inside SQLite with nothing useful to say.
    private static func backupSpaceRefusal(dbPath: String) -> BackupResult? {
        let record = fileSize(dbPath)
        let required = BackupDatabase.canClone(at: dbPath) ? BackupSpace.requiredForClonedBackup(recordBytes: record)
            : BackupSpace.requiredForBackup(recordBytes: record)
        guard let available = availableBytes(near: dbPath),
              BackupSpace.shortfall(required: required, available: available) != nil else { return nil }
        note("backup refused: \(available) bytes free, \(required) needed")
        let need = ByteCountFormatter.string(fromByteCount: required, countStyle: .file)
        let free = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
        return .noSpace(String(localized: "A backup needs about \(need) of free space while it is made, and this phone has \(free). Storage shows what can go."))
    }

    /// The disk filled up while the backup was being written. The caller has removed what was written.
    private static func ranOutOfSpace(_ error: Error, dbPath: String) -> BackupResult {
        note("\(error)")
        return backupSpaceRefusal(dbPath: dbPath)
            ?? .noSpace(String(localized: "This phone ran out of free space during the backup, so nothing was saved. Storage shows what can go."))
    }

    /// The zip library reports a write that did not go through only as `unwritableFile`.
    static func isDiskFull(_ error: Error) -> Bool {
        (error as? SnapshotError)?.diskFull == true || error as? Data.DataError == .unwritableFile || BackupSpace.isDiskFull(error)
    }

    /// How an import from a backup is named in the import log.
    private static func backupSource(foreign: Bool) -> String {
        foreign ? String(localized: "Backup from another Noop app") : String(localized: "Noop backup")
    }

    private static func fileSize(_ path: String) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// Free space on the volume that holds `dbPath`, or nil when it cannot be read.
    static func availableBytes(near dbPath: String) -> Int64? {
        try? URL(fileURLWithPath: dbPath).deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    /// Whether the record at `dbPath` has any history yet. A missing or unreadable file has none.
    private static func recordHoldsData(at dbPath: String) -> Bool {
        guard FileManager.default.fileExists(atPath: dbPath) else { return false }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else { return false }
        for table in ["hrSample", "dailyMetric", "sleepSession", "workout"] {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            if sqlite3_prepare_v2(db, "SELECT 1 FROM \(table) LIMIT 1", -1, &stmt, nil) == SQLITE_OK,
               sqlite3_step(stmt) == SQLITE_ROW { return true }
        }
        return false
    }

    /// A picked backup, extracted when it is a ZIP and checked, ready to be read.
    private struct StagedBackup {
        let source: URL
        let extractedDir: URL?
    }

    private enum Staging {
        case ready(StagedBackup)
        case stop(BackupResult)
    }

    /// Extracts and checks a picked backup. On `.stop` nothing is left behind.
    private static func stage(_ pickedSource: URL, allowOversize: Bool, progress: BackupProgress?) -> Staging {
        progress?(.opening)
        // If the picked file is a .noopbak ZIP, extract the SQLite entry to a temp dir first.
        // Legacy plain-SQLite files fall straight through. The caller removes the extracted dir.
        let fm = FileManager.default
        let source: URL
        let extractedDir: URL?

        if isZipFile(at: pickedSource) {
            let tmpExtract = NoopScratch.subdirectory("import-\(UUID().uuidString)")
            do {
                if fm.fileExists(atPath: tmpExtract.path) { try fm.removeItem(at: tmpExtract) }
                try fm.createDirectory(at: tmpExtract, withIntermediateDirectories: true)
                try extractBackupZip(at: pickedSource, into: tmpExtract, allowOversize: allowOversize)
            } catch let err as BackupArchiveError {
                try? fm.removeItem(at: tmpExtract)
                // Reported as its own case, not a generic failure: this one is RECOVERABLE, and the caller
                // is the only layer that can ask the user whether to go ahead. (#1807)
                switch err {
                case .entryTooLarge(let name):
                    return .stop(.restoreTooLarge(name: name, limit: maxBackupSQLiteBytes))
                }
            } catch {
                try? fm.removeItem(at: tmpExtract)
                return .stop(failed(String(localized: "This backup file couldn't be opened. Nothing was changed."), error))
            }
            guard let sqliteEntry = (try? fm.contentsOfDirectory(
                at: tmpExtract, includingPropertiesForKeys: nil))?
                .first(where: { $0.pathExtension == "sqlite" }) else {
                try? fm.removeItem(at: tmpExtract)
                return .stop(.failure(String(localized: "This backup file has no data in it. Nothing was changed.")))
            }
            source = sqliteEntry
            extractedDir = tmpExtract
        } else {
            source = pickedSource
            extractedDir = nil
        }
        progress?(.checking)
        func refuse(_ message: String) -> Staging {
            if let d = extractedDir { try? fm.removeItem(at: d) }
            return .stop(.failure(message))
        }

        // Validate: must be a real SQLite database (magic header "SQLite format 3\0").
        guard isSQLiteFile(at: source) else {
            return refuse(String(localized: "This file isn't an Aura backup. Nothing was changed."))
        }

        // Reject any backup that isn't a clean GRDB (this-app) backup. The magic check passes for ANY
        // SQLite file, so an Android (Room) backup — or any other SQLite file that happens to carry our
        // table names without our `grdb_migrations` bookkeeping — would otherwise replace the live DB
        // and leave the migrator re-running v1 forever (`table "device" already exists`, #222). A valid
        // NOOP-Mac/iOS backup always carries `grdb_migrations`; reject everything else that holds data.
        let backupTables = sqliteTableNames(at: source)
        let origin = backupOrigin(of: backupTables)
        let holdsData = backupTables.contains("device") || backupTables.contains("hrSample")
        if origin == .android || (origin == .unknown && holdsData) {
            return refuse(String(localized: "This backup isn't from Aura, so nothing was changed. Import a CSV export from that app instead."))
        }

        // #1014 defence-in-depth: both gates above read only the FIRST pages of the file — the
        // 16-byte magic and sqlite_master both survive a backup that was truncated mid-upload or
        // torn by a flaky drive/cloud sync, and such a file then "restores" into a store that
        // silently shows no data (the #1014 report; the #1000 settings code was exonerated, the
        // family needed armour). Run SQLite's own `PRAGMA quick_check` over the STAGED file,
        // read-only, BEFORE anything touches the live database, and refuse the swap honestly.
        // One carve-out: a legacy plain-SQLite file still travelling with its -wal/-shm siblings
        // (an uncheckpointed manual copy) skips THIS gate — a read-only probe can't recover someone
        // else's WAL (shm rebuild needs write access) and would refuse spuriously. Those rare files
        // are still verified by the post-swap check below, which runs on the landed main file
        // BEFORE the sidecars are laid down and rolls back automatically on failure.
        let legacySidecarsPresent = extractedDir == nil
            && (fm.fileExists(atPath: source.path + "-wal") || fm.fileExists(atPath: source.path + "-shm"))
        if !legacySidecarsPresent,
           let complaint = DatabaseIntegrity.quickCheckFailure(atPath: source.path) {
            note(complaint)
            return refuse(String(localized: "This backup file is damaged. Nothing was changed. Try an earlier backup."))
        }
        return .ready(StagedBackup(source: source, extractedDir: extractedDir))
    }

    /// Replaces the database at `dbURL` with a copy of `source`, then re-checks the file that landed. On any
    /// failure the `rollback` snapshot goes back in place (unless it is `dbURL` itself: a fresh install had
    /// nothing to keep) and the failure is returned; nil means the new file is in place.
    private static func swapIn(_ source: URL, at dbURL: URL, rollback sidecar: URL) -> BackupResult? {
        let fm = FileManager.default
        // Remove the live DB and its WAL/SHM siblings, then drop the backup in.
        removeIfPresent(dbURL)
        removeIfPresent(URL(fileURLWithPath: dbURL.path + "-wal"))
        removeIfPresent(URL(fileURLWithPath: dbURL.path + "-shm"))

        do {
            try fm.copyItem(at: source, to: dbURL)
        } catch {
            // The live DB was just removed and the replacement didn't land. Roll back to the
            // snapshot so a failed import leaves the user's data exactly as it was, instead of a
            // fresh-empty DB on relaunch (mirrors the Android rollback). Clear any partial-copy
            // leftover first — copyItem fails if the destination exists, which would otherwise
            // block the restore.
            if sidecar != dbURL, fm.fileExists(atPath: sidecar.path) {
                removeIfPresent(dbURL)
                try? fm.copyItem(at: sidecar, to: dbURL)
            }
            return failed(String(localized: "The backup couldn't be put in place. Your data is unchanged."), error)
        }

        // #1014 defence-in-depth, post-swap: re-verify the file that actually LANDED at the
        // live path with a second read-only quick_check. The staged file was verified above,
        // but the copy itself can tear — disk-full mid-copy, a dying filesystem, the device
        // sleeping — and the next launch would meet a corrupt store. Runs BEFORE any legacy
        // sidecars are laid down: a bare main file is always read-only verifiable, and WAL
        // frames carry their own checksums (SQLite validates them on the first real open), so
        // the sidecars don't need this gate. On failure, roll back to the snapshot
        // AUTOMATICALLY and say so; the snapshot file is kept either way (same policy as a
        // successful import: the user can always reach the pre-import bytes).
        if let complaint = DatabaseIntegrity.quickCheckFailure(atPath: dbURL.path) {
            removeIfPresent(dbURL)
            if sidecar != dbURL, fm.fileExists(atPath: sidecar.path) {
                try? fm.copyItem(at: sidecar, to: dbURL)
                return failed(String(localized: "The restored data failed its check. Your previous data is back."), complaint)
            }
            // Fresh install: there was no previous store to preserve, so removing the damaged
            // file (done above) restores the exact pre-import state — an empty slate.
            return failed(String(localized: "The restored data failed its check and was removed. There was no earlier data."), complaint)
        }
        return nil
    }

    // MARK: - Helpers

    /// Canonical entry name for the SQLite inside a `.noopbak` ZIP. Matches the Android exporter so
    /// a backup produced on either platform restores on the other.
    private static let backupEntryName = "noop-backup.sqlite"

    private enum BackupArchiveError: LocalizedError {
        case entryTooLarge(String)

        var errorDescription: String? {
            switch self {
            case .entryTooLarge(let name):
                return "\(name) is too large to restore safely."
            }
        }
    }

    /// What a picked `.noopbak` says about itself, from its `manifest.json`: "written by Noop 12.0.0
    /// (1220) on 26 Oct 2026". Nil for a legacy file without a manifest, or one that cannot be opened.
    /// Reads the one small entry only; the database is not extracted.
    static func describe(_ file: URL) -> String? {
        guard isZipFile(at: file),
              let archive = try? Archive(url: file, accessMode: .read),
              let entry = archive[BackupManifest.entryName], entry.uncompressedSize < 64 * 1024 else { return nil }
        var data = Data()
        guard (try? archive.extract(entry, consumer: { data.append($0) })) != nil,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var parts: [String] = []
        if let version = obj["appVersion"] as? String, !version.isEmpty {
            let build = (obj["appBuild"] as? String).map { " (\($0))" } ?? ""
            let platform = (obj["platform"] as? String) == "android" ? "NOOP on Android" : "Aura"
            parts.append("written by \(platform) \(version)\(build)")
        }
        if let ms = (obj["exportedAt"] as? NSNumber)?.doubleValue, ms > 0 {
            let date = Date(timeIntervalSince1970: ms / 1000)
            parts.append("on \(date.formatted(date: .abbreviated, time: .shortened))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// What adding `file` would change, for the restore question: its settings beside this phone's, and the
    /// days, nights and workouts on each side. Writes nothing to the record or the settings; the backup's
    /// database is extracted to scratch only to be counted, then removed, and skipped when it would not fit.
    static func preview(of file: URL, defaults: UserDefaults = .standard) -> BackupRestorePreview {
        var preview = BackupRestorePreview()
        let dbPath = try? StorePaths.defaultDatabasePath()
        let phoneHoldsData = dbPath.map { recordHoldsData(at: $0) } ?? false
        preview.phone = dbPath.flatMap { counts(atPath: $0, immutable: false) }
        guard isZipFile(at: file) else {
            preview.backup = counts(atPath: file.path, immutable: true)
            return preview
        }
        guard let archive = try? Archive(url: file, accessMode: .read) else { return preview }
        if let entry = archive[BackupSettings.entryName], Int64(entry.uncompressedSize) <= maxBackupSettingsBytes {
            var data = Data()
            if (try? archive.extract(entry, consumer: { data.append($0) })) != nil {
                preview.changes = BackupRestorePreview.changes(backup: BackupSettings.decode(data), defaults: defaults,
                                                               phoneHoldsData: phoneHoldsData)
            }
        }
        let folder = NoopScratch.subdirectory("preview-\(UUID().uuidString)")
        guard let entry = archive.first(where: { ($0.path as NSString).lastPathComponent == backupEntryName }),
              Int64(entry.uncompressedSize) <= maxBackupSQLiteBytes,
              let free = availableBytes(near: folder.path), free > 2 * Int64(entry.uncompressedSize) else { return preview }
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(backupEntryName)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              (try? archive.extract(entry, to: copy)) != nil else { return preview }
        preview.backup = counts(atPath: copy.path, immutable: true)
        return preview
    }

    /// Days, nights and workouts in the database at `path`, opened read-only; a missing table counts 0.
    /// `immutable` is for a file nothing else has open (a picked or extracted backup); the live record is
    /// opened plainly so its write-ahead log is read too.
    static func counts(atPath path: String, immutable: Bool) -> BackupRestorePreview.Counts? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let name = immutable ? URL(fileURLWithPath: path).absoluteString + "?immutable=1" : path
        guard sqlite3_open_v2(name, &db, SQLITE_OPEN_READONLY | (immutable ? SQLITE_OPEN_URI : 0), nil) == SQLITE_OK
        else { return nil }
        func count(_ sql: String) -> Int {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
            return Int(sqlite3_column_int64(stmt, 0))
        }
        return BackupRestorePreview.Counts(days: count("SELECT COUNT(DISTINCT day) FROM dailyMetric"),
                                           nights: count("SELECT COUNT(*) FROM sleepSession"),
                                           workouts: count("SELECT COUNT(*) FROM workout"))
    }

    /// "Aura-backup-2026-06-07.noopbak" on iPhone (the app's name there), "NOOP-backup-…" on the Mac.
    private static func defaultBackupName() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "Aura-backup-\(f.string(from: Date())).noopbak"
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.string(from: Date())
    }

    /// Content types accepted by the export/import panels. Includes the new `.noopbak` (ZIP),
    /// generic ZIP, and legacy `.sqlite` / `.database` types so older backups keep working.
    static func backupContentTypes() -> [UTType] {
        var types: [UTType] = []
        if let noopbak = UTType(filenameExtension: "noopbak") { types.append(noopbak) }
        types.append(.zip)
        if let sqlite = UTType(filenameExtension: "sqlite") { types.append(sqlite) }
        types.append(.database)
        types.append(.data)
        return types
    }

    /// Which platform produced a NOOP backup, judged by its migrator's bookkeeping table.
    enum BackupOrigin: Equatable { case mac, android, unknown }

    /// Pure classification over a backup's `sqlite_master` table names: GRDB (this app) writes
    /// `grdb_migrations`, Room (the Android app) writes `room_master_table`. `.unknown` (neither —
    /// an empty or pre-migration file) falls through to the normal import path, where the
    /// open-time migrator decides. Mirrors the Android `DataBackup.backupOriginOf`.
    static func backupOrigin(of tableNames: Set<String>) -> BackupOrigin {
        // This platform's marker wins on the (degenerate) both-present case: restoring here is the
        // less destructive read.
        if tableNames.contains("grdb_migrations") { return .mac }
        if tableNames.contains("room_master_table") { return .android }
        // Older Room layouts didn't carry `room_master_table`; treat the Room/AndroidX duo of
        // `android_metadata` + an internal `sqlite_sequence` as an Android backup too.
        if tableNames.contains("android_metadata") && tableNames.contains("sqlite_sequence") {
            return .android
        }
        return .unknown
    }

    /// Every table name in a SQLite file, opened READ-ONLY through the system SQLite so the probed
    /// file is never mutated. Returns an empty set on any failure — the caller treats that as
    /// `.unknown` and falls through to the existing behaviour.
    private static func sqliteTableNames(at url: URL) -> Set<String> {
        sqliteStrings(at: url, "SELECT name FROM sqlite_master WHERE type = 'table'") ?? []
    }

    /// The `RouteStore` key ("<startTs>|<sport>") of every workout in the SQLite file at `url`, from any source, or
    /// nil when the file cannot be read. A route without one belongs to a deleted session and is never exported.
    static func workoutRouteKeys(at url: URL) -> Set<String>? {
        sqliteStrings(at: url, "SELECT DISTINCT startTs || '|' || sport FROM workout")
    }

    /// The first column of every row `sql` returns, read READ-ONLY; nil on any failure.
    private static func sqliteStrings(at url: URL, _ sql: String) -> Set<String>? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        var names: Set<String> = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0) {
                names.insert(String(cString: c))
            }
        }
        return names
    }

    /// Adds the backup's photos to this phone's, the same name replacing itself. Never fails a restore: a photo
    /// that will not copy leaves its entry without a picture, as it would have been without this.
    private static func restoreProgressPhotos(from extractedDir: URL) {
        let fm = FileManager.default
        let source = extractedDir.appendingPathComponent(BackupProgressPhotos.entryFolder, isDirectory: true)
        guard let names = try? fm.contentsOfDirectory(atPath: source.path), !names.isEmpty else { return }
        try? fm.createDirectory(at: progressPhotosDirectory, withIntermediateDirectories: true)
        for name in names {
            let dest = progressPhotosDirectory.appendingPathComponent(name)
            try? fm.removeItem(at: dest)
            if (try? fm.moveItem(at: source.appendingPathComponent(name), to: dest)) != nil {
                try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dest.path)
            }
        }
    }

    /// Adds the backup's report pages to this phone's, the same page replacing itself. A backup from before
    /// 12.3.1 holds one folder per date: its files go to that date's `legacy` report, where this phone's own
    /// pages of that date were moved (`LabReportFolders.migrate`). Never fails a restore.
    private static func restoreLabReports(from extractedDir: URL) {
        let fm = FileManager.default
        // This phone's own pages first, so a page of the backup that is already here replaces itself.
        try? LabReportFolders.migrate(root: labReportsDirectory)
        let source = extractedDir.appendingPathComponent(BackupLabReports.entryFolder, isDirectory: true)
        for day in (try? fm.contentsOfDirectory(atPath: source.path)) ?? [] {
            let from = source.appendingPathComponent(day, isDirectory: true)
            let to = labReportsDirectory.appendingPathComponent(day, isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: from.path)) ?? [] {
                let report = from.appendingPathComponent(name, isDirectory: true)
                let files = LabReportFolders.isReportFolder(name)
                    ? ((try? fm.contentsOfDirectory(atPath: report.path)) ?? []).map { (report.appendingPathComponent($0), "\(name)/\($0)") }
                    : [(from.appendingPathComponent(name), "\(LabReportFolders.legacyId)/\(name)")]
                for (file, path) in files {
                    let dest = to.appendingPathComponent(path)
                    try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.removeItem(at: dest)
                    if (try? fm.moveItem(at: file, to: dest)) != nil {
                        try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: dest.path)
                    }
                }
            }
        }
    }

    /// Read the first 4 bytes and check for the ZIP PK magic (`PK\x03\x04`).
    static func isZipFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count >= 4 else { return false }
        return head[0] == 0x50 && head[1] == 0x4B && head[2] == 0x03 && head[3] == 0x04
    }

    /// Extract only the canonical entries from a `.noopbak` ZIP at `zipURL` into `destDir`.
    /// Unknown files are ignored, and each accepted entry is streamed through an uncompressed-size cap
    /// before it lands on disk.
    private static func extractBackupZip(at zipURL: URL, into destDir: URL,
                                         allowOversize: Bool = false) throws {
        let archive = try Archive(url: zipURL, accessMode: .read)
        for entry in archive where entry.type == .file {
            var name = (entry.path as NSString).lastPathComponent
            let limit: Int64
            if let photo = BackupProgressPhotos.photoName(forEntry: entry.path) {
                let folder = destDir.appendingPathComponent(BackupProgressPhotos.entryFolder, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                name = "\(BackupProgressPhotos.entryFolder)/\(photo)"
                limit = BackupProgressPhotos.maxPhotoBytes
            } else if let page = BackupLabReports.page(forEntry: entry.path) {
                let path = "\(BackupLabReports.entryFolder)/\(page.day)" + (page.report.map { "/\($0)" } ?? "")
                try FileManager.default.createDirectory(at: destDir.appendingPathComponent(path, isDirectory: true),
                                                        withIntermediateDirectories: true)
                name = "\(path)/\(page.name)"
                limit = BackupLabReports.maxPageBytes
            } else {
            switch name {
            case backupEntryName:
                limit = allowOversize ? Int64.max : maxBackupSQLiteBytes
            case BackupSettings.entryName:
                limit = maxBackupSettingsBytes
            case SveaBackupBundle.entryName:
                limit = maxBackupSveaBytes
            case BackupScaleKeys.entryName:
                limit = BackupScaleKeys.maxBytes
            case BackupRoutes.entryName:
                limit = BackupRoutes.maxBytes
            default:
                continue
            }
            }
            let out = destDir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: out.path) { try FileManager.default.removeItem(at: out) }
            FileManager.default.createFile(atPath: out.path, contents: nil)
            let handle = try FileHandle(forWritingTo: out)
            defer { try? handle.close() }
            var written: Int64 = 0
            _ = try archive.extract(entry) { data in
                let next = written + Int64(data.count)
                guard next <= limit else {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: out)
                    throw BackupArchiveError.entryTooLarge(name)
                }
                try handle.write(contentsOf: data)
                written = next
            }
        }
    }

    /// Read the first 16 bytes and check for the SQLite magic header.
    private struct SnapshotError: LocalizedError {
        let errorDescription: String?
        var diskFull = false
    }

    /// One self-contained copy of the database at `path`, including committed pages still in its WAL. Written by
    /// `VACUUM INTO`: it reads one transaction, so the copy is one consistent snapshot, and it leaves free pages
    /// out, so the copy is smaller. If that fails for any reason, the online backup API copies it as before.
    static func snapshotDatabase(at path: String, to dest: String) throws {
        if vacuumCopy(at: path, to: dest) { return }
        for s in ["", "-journal", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: dest + s) }
        try backupAPICopy(at: path, to: dest)
    }

    /// `VACUUM INTO` the new file `dest`, which must not exist yet. False on any failure.
    static func vacuumCopy(at path: String, to dest: String) -> Bool {
        var src: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(src) }
        guard sqlite3_open_v2(path, &src, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              sqlite3_prepare_v2(src, "VACUUM INTO ?", -1, &statement, nil) == SQLITE_OK,
              sqlite3_bind_text(statement, 1, dest, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
        else { return false }
        return sqlite3_step(statement) == SQLITE_DONE
    }

    /// The same copy through SQLite's online backup API.
    static func backupAPICopy(at path: String, to dest: String) throws {
        var src: OpaquePointer?, dst: OpaquePointer?
        defer { sqlite3_close(src); sqlite3_close(dst) }
        guard sqlite3_open_v2(path, &src, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              sqlite3_open_v2(dest, &dst, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let backup = sqlite3_backup_init(dst, "main", src, "main") else {
            throw SnapshotError(errorDescription: "couldn't snapshot the current database: "
                + String(cString: sqlite3_errmsg(dst ?? src)))
        }
        let step = sqlite3_backup_step(backup, -1)
        sqlite3_backup_finish(backup)
        guard step == SQLITE_DONE else {
            try? FileManager.default.removeItem(atPath: dest)
            throw SnapshotError(errorDescription: "couldn't snapshot the current database (SQLite \(step))", diskFull: step == SQLITE_FULL)
        }
    }

    private static func isSQLiteFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 16), head.count >= 16 else { return false }
        // "SQLite format 3" + NUL terminator.
        let magic: [UInt8] = Array("SQLite format 3".utf8) + [0x00]
        return Array(head) == magic
    }

    private static func removeIfPresent(_ url: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try? fm.removeItem(at: url) }
    }

    /// Copy a legacy backup's `<source><suffix>` sidecar next to the live DB if it exists, so an
    /// old plain-SQLite backup whose WAL wasn't checkpointed at export restores its committed pages
    /// (SQLite folds them in on open). Not called for ZIP imports (those are always checkpointed).
    private static func restoreSidecar(from source: URL, toMainPath dbPath: String, suffix: String) {
        let fm = FileManager.default
        let src = URL(fileURLWithPath: source.path + suffix)
        guard fm.fileExists(atPath: src.path) else { return }
        let dst = URL(fileURLWithPath: dbPath + suffix)
        if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
        try? fm.copyItem(at: src, to: dst)
    }
}

/// A restore replaces `whoop.sqlite` while this process still holds it open: the `WhoopStore` pools (BLE's and
/// the Repository's) keep pointing at the file that was removed, so until the process restarts nothing it writes
/// reaches the restored store, and the writes do not fail either. An offload in that window would ack, and so let
/// the strap trim, history that only ever landed in the removed file. reNOOP lost a whole night this way.
///
/// The latch is set immediately before the swap and never cleared: a restored store is only safe to write from a
/// fresh process. `Backfiller.storeReplaced` reads it to hold every ack, so the strap keeps its history for the
/// relaunched app. The restore alerts already ask for that relaunch. Adapted from denismanulov/reNOOP (815eb6503).
enum LiveStoreReplacement {
    private static let lock = OSAllocatedUnfairLock(initialState: false)

    /// True once this process has replaced the file under its own open store.
    static var happened: Bool { lock.withLock { $0 } }

    static func markReplaced() {
        lock.withLock { $0 = true }
    }

    private static let landedLock = OSAllocatedUnfairLock(initialState: false)

    /// True once a restore or merge into the live store succeeded, so records this process still holds in
    /// memory are older than what is on disk. Not set by a failed one, which changed nothing.
    static var landed: Bool { landedLock.withLock { $0 } }

    static func markLanded() {
        landedLock.withLock { $0 = true }
    }

    /// Whether `dbPath` is the store this process opened (a unit test restores into a throwaway file, which must
    /// not latch the test host).
    static func isLiveStore(_ dbPath: String) -> Bool {
        guard let live = try? StorePaths.defaultDatabasePath() else { return false }
        return URL(fileURLWithPath: live).standardizedFileURL.path
            == URL(fileURLWithPath: dbPath).standardizedFileURL.path
    }
}
