#if os(iOS)
import Foundation
import WhoopStore

/// The raw sensor exports, shared by Your data and the Lab: the decoded per-sample streams for a
/// chosen span, zipped, optionally beside the strap log. One implementation, so both places offer the same
/// ranges and write the same files.
@MainActor
enum NoopDataExports {
    static let ranges = ["Last night", "Last 24 hours", "Last 7 days", "Last 14 days", "Last 30 days", "Everything (large)"]

    /// Run the export and hand the file to the share sheet. Returns a message when it failed.
    static func raw(range: String, withLog: Bool, repo: Repository, live: LiveState) async -> String? {
        guard let store = await repo.storeHandle() else { return String(localized: "Aura could not open its record, so nothing was exported. Close Aura, open it again and try once more.") }
        let now = Date().timeIntervalSince1970
        var since = now - 24 * 3600
        switch range {
        case "Last 7 days": since = now - 7 * 86_400
        case "Last 14 days": since = now - 14 * 86_400
        case "Last 30 days": since = now - 30 * 86_400
        case "Everything (large)": since = 0
        case "Last night":
            if let night = await repo.allSleepSessions(days: 3).max(by: { $0.endTs < $1.endTs }) {
                since = TimeInterval(night.effectiveStartTs - 3600)
            }
        default: break
        }
        do {
            let url = try await store.exportRawCSV(deviceId: repo.deviceId, since: since)
            // Read here, not inside the bundle: a file that cannot be read is a failed export, never an empty one.
            let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value
            var entries: [FileExport.BundleEntry] = [.init(name: url.lastPathComponent, data: data)]
            if withLog {
                let extra = await DebugDataDiagnostics.dynamicLines(repo: repo)
                entries.append(.init(name: FileExport.timestampedName("noop-strap-log", ext: "txt"),
                                     data: Data(live.exportableLogText(extraHeaderLines: extra).utf8)))
            }
            let name = FileExport.timestampedName(withLog ? "noop-export" : "noop-raw", ext: "zip")
            return await FileExport.exportBundle(entries: entries, suggestedName: name) == nil ? notFinished : nil
        } catch {
            DataBackup.note("raw export: \(error)")
            return BackupSpace.isDiskFull(error)
                ? String(localized: "This phone is out of free space, so nothing was exported. Free some up in Storage and try again.")
                : notFinished
        }
    }

    private static var notFinished: String {
        String(localized: "The export did not finish. Try again, or pick a shorter range.")
    }

    /// The strap log as a text file for the share sheet.
    static func shareLog(repo: Repository, live: LiveState) async {
        let extra = await DebugDataDiagnostics.dynamicLines(repo: repo)
        FileExport.exportText(live.exportableLogText(extraHeaderLines: extra),
                              suggestedName: FileExport.timestampedName("noop-strap-log", ext: "txt"))
    }
}
#endif
