import Foundation
import WhoopStore

/// Keeps what Aura found after it leaves the inbox (`FindingRow`), for the page What changed.
///
/// The inbox is the one place every finding passes, so it hands its rows here on each change (`UpdateStore.commit`),
/// before it drops the old ones. They wait in memory until the database is open. On the first open after the update
/// that is also what fills the page: the findings the inbox still holds, up to 90 days back, with no pass over the record.
@MainActor
final class FindingLog {
    static let shared = FindingLog()

    private weak var repo: Repository?
    /// Handed over and not yet in the database, and what is there already, by item id.
    private var waiting: [String: FindingRow] = [:]
    private var kept: [String: FindingRow] = [:]
    private var writing = false

    /// A strap's battery, an alarm, a goal's deadline and a medal are news of the day or have a page of their own.
    nonisolated static func kind(alertKey: String?, deepLink: String?) -> String? {
        if let start = alertKey?.split(separator: ":").first.map(String.init) {
            return [AlertInbox.Kind.illness.rawValue, AlertInbox.Kind.best.rawValue].contains(start) ? start : nil
        }
        // "proactive:<category>", or with a goal's id after it (`CoachNotifier`).
        guard let parts = deepLink?.split(separator: ":").map(String.init), parts.count > 1, parts[0] == "proactive",
              parts[1] != ProactiveSignal.Category.goalDeadline.rawValue else { return nil }
        return parts[1]
    }

    func attach(_ repo: Repository) {
        self.repo = repo
        keep(UpdateStore.shared.items)
    }

    func keep(_ items: [UpdateItem]) {
        for item in items {
            guard let kind = Self.kind(alertKey: item.alertKey, deepLink: item.deepLink) else { continue }
            let row = FindingRow(id: item.id.uuidString, deviceId: LogBook.deviceId, at: Int(item.date.timeIntervalSince1970),
                                 kind: kind, title: item.title, message: item.message)
            if kept[row.id] != row, waiting[row.id] != row { waiting[row.id] = row }
        }
        write()
    }

    private func write() {
        guard !waiting.isEmpty, !writing, let repo else { return }
        writing = true
        Task {
            defer { writing = false }
            guard let store = await repo.storeHandle() else { return }
            while !waiting.isEmpty {
                let rows = waiting
                // A failed write keeps its rows for the inbox's next change.
                guard (try? await store.upsertFindings(Array(rows.values))) != nil else { return }
                for (id, row) in rows {
                    kept[id] = row
                    if waiting[id] == row { waiting[id] = nil }
                }
            }
        }
    }

    /// Every finding, newest first.
    func all(repo: Repository) async -> [FindingRow] {
        guard let store = await repo.storeHandle() else { return [] }
        let saved = (try? await store.findings(deviceId: LogBook.deviceId)) ?? []
        // One found this second may still be on its way to the database.
        let rest = waiting
        guard !rest.isEmpty else { return saved }
        return (saved.filter { rest[$0.id] == nil } + rest.values).sorted { ($0.at, $1.id) > ($1.at, $0.id) }
    }

    /// Delete my account: nothing waits to be written back.
    func forget() {
        waiting = [:]
        kept = [:]
    }
}
