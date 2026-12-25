import Foundation
import GRDB

/// One row of the phone's time zone history: from `since` (unix seconds) the phone was in `identifier`,
/// `offsetSeconds` from GMT at that moment. The first row has `since = 0`, so older nights read as the first
/// zone known.
public struct TimeZoneRow: Equatable, Sendable, Codable {
    public var since: Int64
    public var identifier: String
    public var offsetSeconds: Int

    public init(since: Int64, identifier: String, offsetSeconds: Int) {
        self.since = since; self.identifier = identifier; self.offsetSeconds = offsetSeconds
    }
}

extension WhoopStore {
    /// Writes the zone the phone is in at `at` when it differs from the newest row (a new identifier; daylight
    /// saving inside one zone is no change), and returns the whole history, oldest first. The first write ever
    /// seeds the history with `since = 0`. `appended` says whether this call wrote a row.
    public func recordTimeZone(identifier: String, offsetSeconds: Int, at: Date) async throws
        -> (history: [TimeZoneRow], appended: Bool) {
        try syncWrite { db in
            let last = try Row.fetchOne(db, sql: "SELECT since, identifier FROM timeZoneHistory ORDER BY since DESC LIMIT 1")
            var appended = false
            if last == nil || (last?["identifier"] as String?) != identifier {
                let lastSince: Int64 = last?["since"] ?? -1
                // Rows stay in time order even if the phone clock went back.
                let since = last == nil ? 0 : max(Int64(at.timeIntervalSince1970), lastSince + 1)
                try db.execute(sql: "INSERT INTO timeZoneHistory (since, identifier, offsetSeconds) VALUES (?, ?, ?)",
                               arguments: [since, identifier, offsetSeconds])
                appended = true
            }
            return (try Self.timeZoneRows(db), appended)
        }
    }

    /// The whole history, oldest first.
    public func timeZoneHistory() async throws -> [TimeZoneRow] {
        try syncRead { db in try Self.timeZoneRows(db) }
    }

    private static func timeZoneRows(_ db: Database) throws -> [TimeZoneRow] {
        try Row.fetchAll(db, sql: "SELECT since, identifier, offsetSeconds FROM timeZoneHistory ORDER BY since").map {
            TimeZoneRow(since: $0["since"], identifier: $0["identifier"], offsetSeconds: $0["offsetSeconds"])
        }
    }
}
