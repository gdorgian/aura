#if os(iOS)
import Foundation
import MetricKit

/// Apple's own on-device reports of how Aura behaves on the phone: hangs, CPU and disk-write kills,
/// launch time, scroll hitches and energy, delivered by iOS about once a day. Kept as JSON in the app's
/// own Application Support folder (the last 30), never sent anywhere, so a slow or hot day can be read
/// back off the phone with `devicectl device copy from`. Added 30 Oct 2026 after the CPU kills.
/// The app's only MetricKit listener: each report also goes to the strap log, one line each (`MetricKitLog`).
final class NoopMetricReports: NSObject, MXMetricManagerSubscriber {
    static let shared = NoopMetricReports()

    /// Starts listening. Safe to call more than once; costs nothing between deliveries.
    func start() {
        MXMetricManager.shared.add(self)
    }

    static var folder: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MetricKit", isDirectory: true)
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for p in payloads { save(p.jsonRepresentation(), kind: "metrics") }
        MetricKitLog.shared.note(payloads)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads { save(p.jsonRepresentation(), kind: "diagnostics") }
        MetricKitLog.shared.note(payloads)
    }

    private func save(_ data: Data, kind: String) {
        guard let folder = Self.folder else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        // iOS can hand over several reports at once: each gets its own number, so none overwrites another.
        var url: URL, n = 0
        repeat { url = folder.appendingPathComponent("\(kind)-\(stamp)-\(n).json"); n += 1 } while fm.fileExists(atPath: url.path)
        try? data.write(to: url, options: .atomic)
        // Keep the last 30, oldest out first.
        let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        let sorted = files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return a < b
        }
        for old in sorted.dropLast(30) { try? fm.removeItem(at: old) }
    }
}
#endif
