import Foundation
import GRDB

/// Something Aura found and told the wearer about: a body reading out of line, a new best, a trend. Kept after it
/// leaves the inbox, so the page What changed can list every one.
public struct FindingRow: Equatable, Sendable, Identifiable {
    /// The inbox item's own id, so one finding is one row however often it is read or refreshed.
    public var id: String
    public var deviceId: String
    /// Unix seconds.
    public var at: Int
    public var kind: String
    public var title: String
    public var message: String

    public init(id: String, deviceId: String, at: Int, kind: String, title: String, message: String) {
        self.id = id; self.deviceId = deviceId; self.at = at
        self.kind = kind; self.title = title; self.message = message
    }
}

extension WhoopStore {
    /// Writes findings, each in place of the row with its id: a finding told again the same day keeps its last words.
    public func upsertFindings(_ rows: [FindingRow]) async throws {
        guard !rows.isEmpty else { return }
        try syncWrite { db in
            for r in rows {
                try db.execute(sql: """
                    INSERT INTO finding (id, deviceId, at, kind, title, message) VALUES (?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET at = excluded.at, kind = excluded.kind, title = excluded.title,
                        message = excluded.message
                    """, arguments: [r.id, r.deviceId, r.at, r.kind, r.title, r.message])
            }
        }
    }

    /// Every finding, newest first.
    public func findings(deviceId: String) async throws -> [FindingRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT id, deviceId, at, kind, title, message FROM finding WHERE deviceId = ? ORDER BY at DESC, id
                """, arguments: [deviceId]).map {
                FindingRow(id: $0["id"], deviceId: $0["deviceId"], at: $0["at"], kind: $0["kind"],
                           title: $0["title"], message: $0["message"])
            }
        }
    }
}
