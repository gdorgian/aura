import Foundation

/// One sleep report being made or already made: its own folder in the scratch area, so two reports never touch
/// each other's files.
public struct ReportRun: Hashable, Sendable {
    static let prefix = "aura-report-"

    /// A finished report may still be read by the app it was shared to, so it stays this long.
    public static let keptFor: TimeInterval = 3600

    public let folder: URL
    /// Everything unsealed is staged here, and only here.
    public var work: URL { folder.appendingPathComponent("work", isDirectory: true) }
    /// The sealed file to share; the name the wearer sees.
    public var out: URL { folder.appendingPathComponent("export.zip") }

    public init(in scratch: URL) {
        folder = scratch.appendingPathComponent(Self.prefix + UUID().uuidString, isDirectory: true)
    }

    /// Removes the reports in `scratch` that ended over `keptFor` ago, and what a crash cut off. The ones in
    /// `running` stay however long they take.
    public static func removeOld(in scratch: URL, running: Set<ReportRun>, now: Date = Date()) {
        let fm = FileManager.default
        let kept = Set(running.map(\.folder.lastPathComponent))
        for name in (try? fm.contentsOfDirectory(atPath: scratch.path)) ?? []
        where name.hasPrefix(prefix) && !kept.contains(name) {
            let folder = scratch.appendingPathComponent(name)
            let changed = (try? fm.attributesOfItem(atPath: folder.path))?[.modificationDate] as? Date
            if let changed, now.timeIntervalSince(changed) < keptFor { continue }
            try? fm.removeItem(at: folder)
        }
    }
}
