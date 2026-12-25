import Foundation

/// The phone's folder of lab report pages (`LabReports` in Application Support): `<yyyy-MM-dd>/<report id>/`, one
/// folder per report inside its date's folder, holding its pages (`<millis>.jpg`), a document report's
/// `info.json`, the `typed` mark of a report typed in by hand, and `markers.json`, the ids of its own results.
/// Builds before 12.3.1 kept one folder per date, so two reports of one date shared their pages, their info and
/// their results; `migrate` moves such a folder's files into that date's `legacy` report.
public enum LabReportFolders {
    /// The report holding a date's files from before 12.3.1. It owns the results of its date that no other
    /// report of that date lists, as the whole date did.
    public static let legacyId = "legacy"
    public static let markersFile = "markers.json"

    /// A report folder's name: `legacy` or an id the app makes (a UUID).
    public static func isReportFolder(_ name: String) -> Bool {
        name == legacyId || UUID(uuidString: name)?.uuidString == name
    }

    /// Moves the files kept directly in a date's folder into that date's `legacy` report. Each file is copied,
    /// the copy is compared byte for byte, and only then is the original removed: stopped at any point, nothing
    /// is lost, and running it again finishes the job (a copy that differs is made again from the original).
    public static func migrate(root: URL) throws {
        // Labs and a restore can both start it: one at a time, so neither removes a copy the other just made.
        migrating.lock()
        defer { migrating.unlock() }
        let fm = FileManager.default
        for day in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where BackupLabReports.isDay(day) {
            let dayFolder = root.appendingPathComponent(day, isDirectory: true)
            let legacy = dayFolder.appendingPathComponent(legacyId, isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: dayFolder.path)) ?? [] {
                let from = dayFolder.appendingPathComponent(name)
                var isFolder: ObjCBool = false
                guard fm.fileExists(atPath: from.path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
                let to = legacy.appendingPathComponent(name)
                if !fm.contentsEqual(atPath: from.path, andPath: to.path) {
                    try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
                    if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
                    try fm.copyItem(at: from, to: to)
                    try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: to.path)
                }
                guard fm.contentsEqual(atPath: from.path, andPath: to.path) else { throw CocoaError(.fileWriteUnknown) }
                try fm.removeItem(at: from)
            }
        }
    }

    private static let migrating = NSLock()

    /// The ids of a report's own results, or nil when it has no list (a `legacy` report).
    public static func markers(in folder: URL) -> [String]? {
        (try? Data(contentsOf: folder.appendingPathComponent(markersFile))).flatMap { try? JSONDecoder().decode([String].self, from: $0) }
    }

    /// The results the other reports of a date list as theirs.
    public static func claimed(dayFolder: URL, except report: String) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dayFolder.path)) ?? []
        return Set(names.filter { $0 != report }.flatMap { markers(in: dayFolder.appendingPathComponent($0, isDirectory: true)) ?? [] })
    }

    /// The results a report owns, out of `rows`: the ones it lists, or for a report with no list, the results of
    /// its date that no other report of that date lists (`claimed`).
    public static func owned(_ rows: [LabMarkerRow], day: String, markers: [String]?, claimed: Set<String>) -> [LabMarkerRow] {
        if let markers {
            let own = Set(markers)
            return rows.filter { own.contains($0.id) }
        }
        return rows.filter { $0.day == day && !claimed.contains($0.id) }
    }

    /// Replace everything: the pages on this phone go aside, beside the folder as `<name>-replaced-<stamp>`,
    /// the way the record's own copy is kept, so the backup's pages come in alone and nothing is deleted.
    /// A name already taken (two restores in one second) gets `-2`, `-3`, and so on.
    /// Returns where they went, or nil when there was nothing to move or the move failed (the folder is then
    /// left where it was).
    @discardableResult
    public static func moveAside(root: URL, stamp: String) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return nil }
        let name = "\(root.lastPathComponent)-replaced-\(stamp)"
        var aside = root.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        var n = 1
        while fm.fileExists(atPath: aside.path) {
            n += 1
            aside = root.deletingLastPathComponent().appendingPathComponent("\(name)-\(n)", isDirectory: true)
        }
        guard (try? fm.moveItem(at: root, to: aside)) != nil else { return nil }
        return aside
    }
}
