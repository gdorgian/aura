import Foundation

/// One running import: how far it is, and whether it was asked to stop.
///
/// An export is read to its end before the first row of it is saved, so a stop is taken only before the saving
/// starts. A stopped import has saved nothing; one that started saving always finishes. `stop` and `beginSaving`
/// share one lock, so exactly one of them wins.
public final class ImportControl: @unchecked Sendable {
    public struct Stopped: Error { public init() {} }

    public enum Step: Equatable, Sendable {
        /// The fraction read, or nil when the export does not say how long it is.
        case reading(Double?)
        case saving
    }

    /// The import the current task belongs to. Readers ask it by themselves, so it is not passed through each.
    @TaskLocal public static var current: ImportControl?

    private let lock = NSLock()
    private var stopped = false
    private var saving = false
    private var percent = -1
    private let changed: @Sendable (Step) -> Void

    /// `changed` runs on the importing thread, at most once for each percent.
    public init(changed: @escaping @Sendable (Step) -> Void = { _ in }) { self.changed = changed }

    public var isStopped: Bool { lock.withLock { stopped } }
    public var isSaving: Bool { lock.withLock { saving } }

    /// Asks the import to stop. False when it already started to save, and will finish.
    @discardableResult
    public func stop() -> Bool {
        lock.withLock {
            if !saving { stopped = true }
            return stopped
        }
    }

    func read(_ fraction: Double) {
        let next = Int(min(max(fraction, 0), 1) * 100)
        guard lock.withLock({ () -> Bool in
            guard next > percent, !stopped, !saving else { return false }
            percent = next
            return true
        }) else { return }
        changed(.reading(Double(next) / 100))
    }

    /// Throws `Stopped` when the current import was asked to stop.
    public static func check() throws {
        if current?.isStopped == true { throw Stopped() }
    }

    /// Every importer calls this right before its first write. Throws `Stopped` when the stop came first.
    public static func beginSaving() throws {
        guard let current else { return }
        let first = try current.lock.withLock { () -> Bool in
            if current.stopped { throw Stopped() }
            defer { current.saving = true }
            return !current.saving
        }
        if first { current.changed(.saving) }
    }
}
