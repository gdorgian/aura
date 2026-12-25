import Foundation
import GRDB

// MARK: - Which days changed
//
// A page that shows a stored day has one question: did that day's raw rows change since I checked?
// Asking the database per day costs a count over every raw stream of the day (0.15 to 0.3 s a day on
// a full store), and with a strap live the cheap "nothing arrived" test never passes, because live rows
// arrive all the time. So the store keeps a short list of what changed during this launch:
//
// - New rows: each check reads only the rows added since the last one (by rowid) and notes the time
//   span they cover. A live strap touches today; a backfill touches the nights it brings.
// - Changed rows: an observer on every handle notes the rowids an UPDATE touched; their times are
//   read at the next check.
// - Removed rows carry no time once they are gone, so a DELETE marks every day changed.
//
// A reader keeps the number it last checked a day at, and asks whether that day was touched since.
// The first check of a launch answers yes for every day.

/// The spans touched since each check, newest last. Pure, so its rules are tested without a database.
struct RawChangeLedger {
    private(set) var seq = 0
    /// The last check at which every day may have changed.
    private var everythingAt = 0
    private var spans: [(seq: Int, lo: Int, hi: Int)] = []
    /// Spans up to this check were dropped: a reader older than it is told yes.
    private var forgottenThrough = 0

    static let kept = 256
    /// Two spans this close in time are one, up to an hour long: a live strap then keeps a span an hour, and the
    /// day's earlier hours are not told they changed.
    static let joinSeconds = 300
    static let longestJoin = 3600

    mutating func note(touched: (lo: Int, hi: Int)?, everything: Bool) {
        guard touched != nil || everything else { return }
        seq += 1
        if everything {
            everythingAt = seq
            spans.removeAll()
            return
        }
        guard let touched else { return }
        if let last = spans.last, touched.lo <= last.hi + Self.joinSeconds, touched.hi >= last.lo - Self.joinSeconds,
           max(last.hi, touched.hi) - min(last.lo, touched.lo) <= Self.longestJoin {
            // The joined span takes the new number: a reader between the two is told yes for the part it
            // had already seen, which costs a check and never hides a change.
            spans[spans.count - 1] = (seq, min(last.lo, touched.lo), max(last.hi, touched.hi))
        } else {
            spans.append((seq, touched.lo, touched.hi))
            if spans.count > Self.kept { forgottenThrough = spans.removeFirst().seq }
        }
    }

    /// Whether anything in `from...to` changed after the check numbered `since`.
    func changed(from: Int, to: Int, since: Int) -> Bool {
        since < everythingAt || since < forgottenThrough
            || spans.contains { $0.seq > since && $0.lo <= to && $0.hi >= from }
    }
}

/// One list per database file, shared by every handle open on it: the strap's writer and the app's
/// reader are two `WhoopStore`s on one file, and a rewrite by one must reach a reader on the other.
final class RawChangeLog: @unchecked Sendable {
    /// Every stream `dayStreamFingerprint` reads.
    static let tables = ["hrSample", "ppgHrSample", "rrInterval", "respSample", "spo2Sample",
                         "gravitySample", "stepSample", "skinTempSample", "sleepStateSample", "event"]
    /// The fingerprint also reads the device's brand and model.
    static let deviceTable = "pairedDevice"

    private static let registryLock = NSLock()
    // Every access is in `shared(for:)`, under `registryLock`.
    private nonisolated(unsafe) static var registry: [String: RawChangeLog] = [:]

    static func shared(for key: String) -> RawChangeLog {
        registryLock.lock(); defer { registryLock.unlock() }
        if let log = registry[key] { return log }
        let log = RawChangeLog()
        registry[key] = log
        return log
    }

    private let lock = NSLock()
    /// Held for a whole check, so two handles never read the same new rows twice.
    private let checkLock = NSLock()
    private var ledger = RawChangeLedger()
    private var marks: [Int64]?
    private var everythingPending = false
    private var updatedPending: [String: Set<Int64>] = [:]
    /// Move after every committed change to the device registry, the sleep table or the metric series, on any
    /// handle, and on every open.
    private var deviceGen = 0
    private var sleepGen = 0
    private var metricGen = 0

    var deviceGeneration: Int {
        lock.lock(); defer { lock.unlock() }
        return deviceGen
    }

    var sleepGeneration: Int {
        lock.lock(); defer { lock.unlock() }
        return sleepGen
    }

    var metricGeneration: Int {
        lock.lock(); defer { lock.unlock() }
        return metricGen
    }

    func noteMetricCommit() {
        lock.lock(); metricGen += 1; lock.unlock()
    }

    func noteDeviceCommit() {
        lock.lock(); deviceGen += 1; lock.unlock()
    }

    func noteSleepCommit() {
        lock.lock(); sleepGen += 1; lock.unlock()
    }

    func noteEverything() {
        lock.lock(); everythingPending = true; lock.unlock()
    }

    /// A handle was opened on the file. It may be another file under the same name (a restored backup),
    /// so nothing known about row numbers holds.
    func reopened() {
        lock.lock(); marks = nil; everythingPending = true; deviceGen += 1; sleepGen += 1; metricGen += 1; lock.unlock()
    }

    func noteUpdated(_ rows: [String: [Int64]]) {
        lock.lock()
        for (table, ids) in rows { updatedPending[table, default: []].formUnion(ids) }
        lock.unlock()
    }

    func changed(from: Int, to: Int, since: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        // Before the first check nothing is known, so nothing can be vouched for.
        return marks == nil || ledger.changed(from: from, to: to, since: since)
    }

    /// Reads what arrived since the last check and returns the check's number.
    func check(_ db: Database) throws -> Int {
        checkLock.lock(); defer { checkLock.unlock() }
        lock.lock()
        let known = marks
        var everything = everythingPending || known == nil
        let updated = updatedPending
        everythingPending = false
        updatedPending = [:]
        lock.unlock()

        var next: [Int64] = []
        var lo = Int.max, hi = Int.min
        for (index, table) in Self.tables.enumerated() {
            let top = try Int64.fetchOne(db, sql: "SELECT COALESCE(MAX(rowid), 0) FROM \(table)") ?? 0
            next.append(top)
            guard let mark = known?[index] else { continue }
            if top < mark {
                // Rows were removed and their numbers may be used again.
                everything = true
            } else if top > mark,
                      let row = try Row.fetchOne(db, sql: "SELECT MIN(ts), MAX(ts) FROM \(table) WHERE rowid > ?", arguments: [mark]),
                      let a: Int = row[0], let b: Int = row[1] {
                lo = min(lo, a); hi = max(hi, b)
            }
            for chunk in Array(updated[table] ?? []).chunked(500) {
                let ids = chunk.map(String.init).joined(separator: ",")
                if let span = try Row.fetchOne(db, sql: "SELECT MIN(ts), MAX(ts) FROM \(table) WHERE rowid IN (\(ids))"),
                   let a: Int = span[0], let b: Int = span[1] { lo = min(lo, a); hi = max(hi, b) }
            }
        }

        lock.lock(); defer { lock.unlock() }
        marks = next
        ledger.note(touched: lo <= hi ? (lo, hi) : nil, everything: everything)
        return ledger.seq
    }
}

private extension Array {
    func chunked(_ size: Int) -> [[Element]] {
        stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) }
    }
}

/// Notes rows changed or removed in the raw tables on one handle.
final class RawRewriteObserver: TransactionObserver {
    private let log: RawChangeLog
    private var updated: [String: [Int64]] = [:]
    private var count = 0
    /// More changed rows than this in one transaction is treated as "every day".
    private static let most = 4096

    init(log: RawChangeLog) { self.log = log }

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
        switch eventKind {
        case .insert(let table): return table == RawChangeLog.deviceTable
        case .delete(let table): return table == RawChangeLog.deviceTable || RawChangeLog.tables.contains(table)
        case .update(let table, _): return table == RawChangeLog.deviceTable || RawChangeLog.tables.contains(table)
        }
    }

    func databaseDidChange(with event: DatabaseEvent) {
        if event.kind == .update, event.tableName != RawChangeLog.deviceTable, count < Self.most {
            updated[event.tableName, default: []].append(event.rowID)
            count += 1
        } else {
            // Noted now, not at the commit: a rolled-back removal then costs one round of checks, and no
            // removal is ever missed.
            log.noteEverything()
            stopObservingDatabaseChangesUntilNextTransaction()
        }
    }

    func databaseDidCommit(_ db: Database) {
        if count > 0 { log.noteUpdated(updated) }
        updated = [:]
        count = 0
    }

    func databaseDidRollback(_ db: Database) {
        updated = [:]
        count = 0
    }
}

/// Notes a committed change to one table on one handle. Apart from `RawRewriteObserver`, which stops
/// listening for the rest of a transaction after a removal and could then miss a change to this table.
final class TableCommitObserver: TransactionObserver {
    private let table: String
    private let note: () -> Void
    private var touched = false

    init(table: String, note: @escaping () -> Void) {
        self.table = table
        self.note = note
    }

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
        eventKind.tableName == table
    }

    func databaseDidChange(with event: DatabaseEvent) {
        touched = true
        stopObservingDatabaseChangesUntilNextTransaction()
    }

    // Noted after the commit, so a reader that read the old rows under the old number reads again.
    func databaseDidCommit(_ db: Database) {
        if touched { note() }
        touched = false
    }

    func databaseDidRollback(_ db: Database) { touched = false }
}

extension WhoopStore {
    /// A number that moves whenever the device registry may have changed, on any handle on this file. A
    /// reader that keeps the registry rows can keep them while this number stays the same.
    public nonisolated var registryGeneration: Int { rawLog.deviceGeneration }

    /// A number that moves whenever a `sleepSession` row may have changed, on any handle on this file. A
    /// reader that keeps sleep rows can keep them while this number stays the same.
    public nonisolated var sleepGeneration: Int { rawLog.sleepGeneration }

    /// A number that moves whenever a `metricSeries` row may have changed, on any handle on this file. A reader
    /// that keeps a series can keep it while this number stays the same.
    public nonisolated var metricGeneration: Int { rawLog.metricGeneration }

    /// Reads what changed in the raw streams since the last check and returns this check's number.
    /// Keep the number with whatever was validated right after it, and pass it to `rawChanged`.
    public func rawChangeSeq() async throws -> Int {
        let log = rawLog
        return try await asyncRead { db in try log.check(db) }
    }

    /// Whether a raw row with a time in `from...to` was added, changed or removed after the check numbered
    /// `since`. True for every span until the first check of a launch.
    public nonisolated func rawChanged(from: Int, to: Int, since: Int) -> Bool {
        rawLog.changed(from: from, to: to, since: since)
    }
}
