import Foundation
import GRDB

/// What happens when the store cannot be migrated: the file is set aside, a new store is built with this
/// build's schema, and the old rows are brought into it. The app reads `pending(beside:)` to tell the wearer.
public enum StoreRecovery {
    /// What a rebuild did, written next to the store until the app has shown it.
    public struct Report: Codable, Equatable, Sendable {
        public let date: Date
        /// The migration error that started it.
        public let reason: String
        /// Rows brought from the old file into the new store; nil when bringing them in failed.
        public let rowsKept: Int?
        /// Where the old file now is (kept, so nothing is lost even when the rows did not come across).
        public let setAsidePath: String
    }

    static let reportName = "store-recovery.json"

    /// Moves the store at `path` aside, then builds a new one there holding as many of its rows as fit.
    /// When even that fails, an empty store with this build's schema is left, so the app keeps working.
    static func rebuild(at path: String, after error: Error) throws {
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "")
        let aside = "\(path).unopenable-\(stamp)"
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: path + suffix) {
            try fm.moveItem(atPath: path + suffix, toPath: aside + suffix)
        }
        var rowsKept: Int?
        do {
            rowsKept = try BackupMerge.importIntoFreshStore(from: aside, to: path, source: "Your record before the rebuild").rowsAdded
        } catch {
            for suffix in ["", "-wal", "-shm", "-journal"] { try? fm.removeItem(atPath: path + suffix) }
        }
        let report = Report(date: Date(), reason: "\(error)", rowsKept: rowsKept, setAsidePath: aside)
        let dir = (path as NSString).deletingLastPathComponent
        try? JSONEncoder().encode(report).write(to: URL(fileURLWithPath: dir).appendingPathComponent(reportName))
    }

    /// The report of a rebuild next to the store at `storePath` that the app has not shown yet.
    public static func pending(beside storePath: String) -> Report? {
        let url = reportURL(beside: storePath)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Report.self, from: data)
    }

    /// Marks the report as shown.
    public static func dismiss(beside storePath: String) {
        try? FileManager.default.removeItem(at: reportURL(beside: storePath))
    }

    private static func reportURL(beside storePath: String) -> URL {
        URL(fileURLWithPath: (storePath as NSString).deletingLastPathComponent).appendingPathComponent(reportName)
    }
}
