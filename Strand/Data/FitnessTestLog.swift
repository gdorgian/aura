import Foundation
import StrandAnalytics
import WhoopStore

/// One result of a fitness test (`FitnessTest`): kilograms for grip, seconds for the others.
struct FitnessTestResult: Identifiable, Equatable, Sendable {
    let id: String
    let test: FitnessTest
    /// Unix seconds.
    let ts: Int
    let value: Double
}

/// Fitness test results are day-log rows under their own source id: backups carry them and "Delete my account"
/// clears them like the rest of the log, and the Timeline and the journal, which read `LogBook.deviceId`, do not
/// list them.
enum FitnessTestLog {
    static let deviceId = "noop-fitness-test"

    static func item(_ test: FitnessTest) -> String { "fitnesstest.\(test.rawValue)" }

    static func row(_ test: FitnessTest, value: Double, day: String, at date: Date, id: String = UUID().uuidString) -> LogEntryRow {
        let ts = Int(date.timeIntervalSince1970)
        return LogEntryRow(id: id, deviceId: deviceId, item: item(test), day: day, start: ts, amount: value,
                           unit: test.isTimed ? "s" : "kg", source: LogBook.Source.tap.rawValue, createdAt: ts)
    }

    /// Oldest first, by test. A row this version does not know, or a value no test can give, is left out.
    static func results(_ rows: [LogEntryRow]) -> [FitnessTest: [FitnessTestResult]] {
        let byItem = Dictionary(uniqueKeysWithValues: FitnessTest.allCases.map { (item($0), $0) })
        let found = rows.compactMap { r -> FitnessTestResult? in
            guard let test = byItem[r.item], let ts = r.start, let value = r.amount, test.plausible.contains(value) else { return nil }
            return FitnessTestResult(id: r.id, test: test, ts: ts, value: value)
        }
        return Dictionary(grouping: found.sorted { $0.ts < $1.ts }, by: \.test)
    }
}

extension Repository {
    func fitnessTests() async -> [FitnessTest: [FitnessTestResult]] {
        guard let store = await storeHandle() else { return [:] }
        return FitnessTestLog.results((try? await store.logEntries(deviceId: FitnessTestLog.deviceId,
                                                                   from: "0000-01-01", to: "9999-12-31")) ?? [])
    }

    /// Whether it was kept.
    func saveFitnessTest(_ test: FitnessTest, value: Double, day: String, at date: Date = Date()) async -> Bool {
        guard test.plausible.contains(value), let store = await storeHandle() else { return false }
        return (try? await store.upsertLogEntries([FitnessTestLog.row(test, value: value, day: day, at: date)])) == 1
    }

    func deleteFitnessTest(_ id: String) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.deleteLogEntries(ids: [id])
    }
}
