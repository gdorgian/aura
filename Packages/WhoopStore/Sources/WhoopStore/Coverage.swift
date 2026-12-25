import Foundation
import GRDB

/// Which source recorded something on which day, for the coverage calendar. Read from the summary tables
/// only (daily rows, nights, workouts), which every source writes and which stay small, never from the
/// sample streams.
public struct Coverage: Equatable, Sendable {
    /// Local day keys ("2026-11-03") with a daily row, per source.
    public var days: [String: Set<String>] = [:]
    /// End times of nights, per source; the caller turns them into its own local days.
    public var nightEnds: [String: [Int]] = [:]
    /// Start times of workouts, per source.
    public var workoutStarts: [String: [Int]] = [:]

    public init() {}
}

extension WhoopStore {
    public func coverage() throws -> Coverage {
        try syncRead { db in
            var coverage = Coverage()
            for row in try Row.fetchAll(db, sql: "SELECT DISTINCT deviceId, day FROM dailyMetric") {
                coverage.days[row["deviceId"], default: []].insert(row["day"])
            }
            if try db.tableExists("appleDaily") {
                for row in try Row.fetchAll(db, sql: "SELECT DISTINCT deviceId, day FROM appleDaily") {
                    coverage.days[row["deviceId"], default: []].insert(row["day"])
                }
            }
            for row in try Row.fetchAll(db, sql: "SELECT deviceId, endTs FROM sleepSession") {
                coverage.nightEnds[row["deviceId"], default: []].append(row["endTs"])
            }
            for row in try Row.fetchAll(db, sql: "SELECT deviceId, startTs FROM workout") {
                coverage.workoutStarts[row["deviceId"], default: []].append(row["startTs"])
            }
            return coverage
        }
    }
}
