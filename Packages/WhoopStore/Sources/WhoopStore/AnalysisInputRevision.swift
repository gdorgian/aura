import Foundation
import GRDB

/// The persisted raw-input version intersecting one analysis window.
public struct AnalysisInputRevision: Equatable, Sendable {
    public let inputRevision: Int
    public let deviceRevision: Int

    public init(inputRevision: Int, deviceRevision: Int) {
        self.inputRevision = inputRevision
        self.deviceRevision = deviceRevision
    }
}

extension WhoopStore {
    /// UTC day number used by `analysisInputRevision`. Sensor timestamps are Unix seconds and therefore
    /// non-negative in every supported input, but floor division keeps the helper correct for fixtures.
    static func utcDay(_ timestamp: Int) -> Int {
        if timestamp >= 0 { return timestamp / 86_400 }
        return (timestamp - 86_399) / 86_400
    }

    /// Stamp the exact UTC buckets touched by a scoring-relevant mutation. The caller must already be in
    /// the mutation transaction and must call this only when at least one row actually changed.
    static func markAnalysisInputsChanged(_ db: Database, deviceId: String,
                                          timestamps: some Sequence<Int>) throws {
        let buckets = Set(timestamps.map(utcDay))
        guard !buckets.isEmpty else { return }
        let revision = try bumpSensorWriteSeq(db)
        let stmt = try db.cachedStatement(sql: """
            INSERT INTO analysisInputRevision (deviceId, utcDay, revision) VALUES (?, ?, ?)
            ON CONFLICT(deviceId, utcDay) DO UPDATE SET revision = MAX(revision, excluded.revision)
            """)
        for bucket in buckets {
            try stmt.execute(arguments: [deviceId, bucket, revision])
        }
    }

    /// Conservatively invalidate every cached day for a source after an unbounded delete/repoint.
    static func markAnalysisDeviceChanged(_ db: Database, deviceId: String) throws {
        let revision = try bumpSensorWriteSeq(db)
        try db.execute(sql: """
            INSERT INTO analysisDeviceRevision (deviceId, revision) VALUES (?, ?)
            ON CONFLICT(deviceId) DO UPDATE SET revision = MAX(revision, excluded.revision)
            """, arguments: [deviceId, revision])
    }

    /// Revisions for the inclusive Unix-second analysis window. One indexed MAX over a handful of UTC
    /// rows replaces per-stream COUNT/MAX probes over millions of samples.
    public nonisolated func analysisInputRevision(deviceId: String, from: Int, to: Int) async throws
        -> AnalysisInputRevision {
        try await asyncRead { db in try WhoopStore.analysisInputRevision(db, deviceId: deviceId, from: from, to: to) }
    }

    static func analysisInputRevision(_ db: Database, deviceId: String, from: Int, to: Int) throws
        -> AnalysisInputRevision {
        let lo = WhoopStore.utcDay(min(from, to))
        let hi = WhoopStore.utcDay(max(from, to))
        let input = try Int.fetchOne(db, sql: """
            SELECT MAX(revision) FROM analysisInputRevision
            WHERE deviceId = ? AND utcDay >= ? AND utcDay <= ?
            """, arguments: [deviceId, lo, hi]) ?? 0
        let device = try Int.fetchOne(db, sql: """
            SELECT revision FROM analysisDeviceRevision WHERE deviceId = ?
            """, arguments: [deviceId]) ?? 0
        return AnalysisInputRevision(inputRevision: input, deviceRevision: device)
    }

    /// `hrFingerprint(deviceId:from:to:)` and `dayStreamFingerprint(deviceId:from:to:)` for one window, kept in
    /// memory per `(deviceId, from)`, and in the `dayInputMemo` table so the first pass after a relaunch does
    /// not compute every window again. A later call for the same window returns the kept pair when the window's
    /// input revisions, the owner's registry brand/model and its R-R source policy are all unchanged, so the
    /// per-day reuse check of `analyzeRecent` costs a few indexed rows instead of COUNT/MAX over ten streams.
    ///
    /// The validators are read BEFORE the two fingerprints. A write that commits between the reads then shows
    /// in the fingerprints but not in the kept validators, so the next call misses. Read the other way round,
    /// it could keep new validators beside an old fingerprint and serve a stale night.
    public func dayInputFingerprints(deviceId: String, from: Int, to: Int) async throws
        -> (hr: (count: Int, maxTs: Int), streams: String) {
        let validators = try syncRead { db in
            // The registry text is `dayStreamFingerprint`'s own expression.
            try DayInputValidators(
                revision: WhoopStore.analysisInputRevision(db, deviceId: deviceId, from: from, to: to),
                registry: String.fetchOne(db, sql: """
                    SELECT COALESCE((SELECT QUOTE(brand) || ':' || QUOTE(model) FROM pairedDevice
                                     WHERE id = ?), 'absent')
                    """, arguments: [deviceId]) ?? "absent",
                rr5: WhoopStore.isWhoop5RRSource(db: db, deviceId: deviceId))
        }
        let key = DayInputKey(deviceId: deviceId, from: from)
        if let kept = dayInputMemo[key], kept.to == to, kept.validators == validators {
            dayInputHits += 1
            return (kept.hr, kept.streams)
        }
        if dayInputMemo.count >= 512 { dayInputMemo.removeAll() }
        let stamp = Self.dayInputCodeStamp
        if let saved = try syncRead({ db in
            try Self.savedDayInput(db, deviceId: deviceId, from: from, to: to, stamp: stamp, validators: validators)
        }) {
            dayInputSavedHits += 1
            dayInputMemo[key] = saved
            return (saved.hr, saved.streams)
        }
        dayInputMisses += 1
        let hr = try await hrFingerprint(deviceId: deviceId, from: from, to: to)
        let streams = try await dayStreamFingerprint(deviceId: deviceId, from: from, to: to)
        let memo = DayInputMemo(to: to, validators: validators, hr: hr, streams: streams)
        dayInputMemo[key] = memo
        // Best effort: a failed save only means the next launch computes this window again.
        try? syncWrite { db in try Self.saveDayInput(db, deviceId: deviceId, from: from, stamp: stamp, memo: memo) }
        return (hr, streams)
    }

    /// The build that wrote a saved entry. A new build may read or stamp rows differently (a migration that
    /// marks R-R rows, a changed fingerprint query), so an entry is used only by the binary that wrote it.
    static let dayInputCodeStamp: String = {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? ""
        let build = (info?["CFBundleVersion"] as? String) ?? ""
        let attributes = Bundle.main.executableURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
        let size = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(version)|\(build)|\(size)|\(Int(date))"
    }()

    /// The saved entry, kept in this database beside the rows it describes, so a restore, a copy or a merge
    /// can never pair it with other rows: a restore brings the entry its own rows were saved with, a merge
    /// skips the table (`BackupMerge.skippedTables`) and stamps the sources it adds. Used only when its window
    /// end, build and validators all match, exactly as the memory above.
    static func savedDayInput(_ db: Database, deviceId: String, from: Int, to: Int, stamp: String,
                              validators: DayInputValidators) throws -> DayInputMemo? {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT * FROM dayInputMemo WHERE deviceId = ? AND fromTs = ?
            """, arguments: [deviceId, from]) else { return nil }
        let saved = DayInputValidators(
            revision: AnalysisInputRevision(inputRevision: row["inputRevision"], deviceRevision: row["deviceRevision"]),
            registry: row["registry"], rr5: row["rr5"])
        guard row["toTs"] as Int == to, row["codeStamp"] as String == stamp, saved == validators else { return nil }
        return DayInputMemo(to: to, validators: saved, hr: (row["hrCount"], row["hrMaxTs"]), streams: row["streams"])
    }

    static func saveDayInput(_ db: Database, deviceId: String, from: Int, stamp: String, memo: DayInputMemo) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO dayInputMemo (deviceId, fromTs, toTs, codeStamp, inputRevision, deviceRevision,
                                                 registry, rr5, hrCount, hrMaxTs, streams)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [deviceId, from, memo.to, stamp, memo.validators.revision.inputRevision,
                             memo.validators.revision.deviceRevision, memo.validators.registry, memo.validators.rr5,
                             memo.hr.count, memo.hr.maxTs, memo.streams])
    }
}

struct DayInputKey: Hashable {
    let deviceId: String
    let from: Int
}

/// Everything besides the window's own rows that `dayStreamFingerprint` depends on.
struct DayInputValidators: Equatable {
    let revision: AnalysisInputRevision
    let registry: String
    let rr5: Bool
}

struct DayInputMemo {
    let to: Int
    let validators: DayInputValidators
    let hr: (count: Int, maxTs: Int)
    let streams: String
}
