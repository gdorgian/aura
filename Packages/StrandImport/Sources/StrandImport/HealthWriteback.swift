import Foundation

/// Pure mapping from NOOP's persisted sleep-stage JSON to the interval list the iOS HealthKit
/// write-back turns into `sleepAnalysis` category samples. Lives here (not in the app target) so
/// the parsing/clamping logic is covered by `swift test` — HealthKit itself can't be unit-tested.
public enum HealthWriteback {

    // MARK: - Heart-rate write-back

    /// The two timestamp shapes the physical-device diagnostic compares. The value in either shape is
    /// still the same measured one-minute mean; only HealthKit's temporal representation changes.
    public enum HeartRateSampleEncoding: String, Codable, CaseIterable, Equatable, Sendable {
        case interval60Seconds
        case pointAtBucketMidpoint
    }

    /// HealthKit-independent input to the HR write planner.
    public struct HeartRateBucket: Equatable, Sendable {
        public let startTs: Int
        public let bpm: Double
        public init(startTs: Int, bpm: Double) {
            self.startTs = startTs
            self.bpm = bpm
        }
    }

    /// One planned HR quantity sample. The bridge adds HealthKit types/units and source-scoped metadata.
    public struct HeartRateSampleDescriptor: Equatable, Sendable {
        public let bucketTs: Int
        public let startTs: Int
        public let endTs: Int
        public let bpm: Double
        public init(bucketTs: Int, startTs: Int, endTs: Int, bpm: Double) {
            self.bucketTs = bucketTs
            self.startTs = startTs
            self.endTs = endTs
            self.bpm = bpm
        }
    }

    /// Convert minute means into the selected timestamp representation. A leading/trailing partial bucket
    /// remains a valid measurement; intervals are clamped at `nowTs`, while point samples sit at the bucket
    /// midpoint but never in the future.
    public static func heartRateSamples(buckets: [HeartRateBucket],
                                        encoding: HeartRateSampleEncoding,
                                        nowTs: Int) -> [HeartRateSampleDescriptor] {
        buckets.compactMap { bucket in
            guard bucket.bpm.isFinite, bucket.bpm > 0, bucket.startTs <= nowTs else { return nil }
            let start: Int
            let end: Int
            switch encoding {
            case .interval60Seconds:
                start = bucket.startTs
                end = max(start, min(bucket.startTs + 60, nowTs))
            case .pointAtBucketMidpoint:
                let point = min(bucket.startTs + 30, nowTs)
                start = point
                end = point
            }
            return HeartRateSampleDescriptor(bucketTs: bucket.startTs, startTs: start, endTs: end,
                                             bpm: bucket.bpm)
        }
    }

    public struct HeartRateExperimentWindow: Codable, Equatable, Sendable {
        public let startTs: Int
        public let endTs: Int
        public init(startTs: Int, endTs: Int) {
            self.startTs = startTs
            self.endTs = endTs
        }
    }

    public struct HeartRateMigrationChunk: Equatable, Sendable {
        public let window: HeartRateExperimentWindow
        public let completesMigration: Bool
        public init(window: HeartRateExperimentWindow, completesMigration: Bool) {
            self.window = window
            self.completesMigration = completesMigration
        }
    }

    /// Next backward migration window. Kept HealthKit-independent so resume/final-boundary behavior
    /// stays deterministic even when the app is terminated between chunks.
    public static func heartRateMigrationChunk(endTs: Int, floorTs: Int,
                                               chunkDays: Int = 14) -> HeartRateMigrationChunk? {
        guard endTs > floorTs, floorTs > 0, chunkDays > 0 else { return nil }
        let start = max(floorTs, endTs - chunkDays * 86_400)
        return .init(window: .init(startTs: start, endTs: endTs),
                     completesMigration: start <= floorTs)
    }

    /// A HealthKit-agnostic sleep stage. The bridge maps these onto `HKCategoryValueSleepAnalysis`
    /// (`awake → .awake`, `light → .asleepCore`, `deep → .asleepDeep`, `rem → .asleepREM`,
    /// `unspecified → .asleepUnspecified`, which the plan no longer produces: a fragment whose
    /// `stagesJSON` carries no timing contributes nothing, #88).
    public enum StageKind: String, Equatable {
        case awake, light, deep, rem, unspecified
    }

    public struct StageInterval: Equatable {
        public let start: Int   // unix seconds
        public let end: Int     // unix seconds, > start
        public let kind: StageKind
        public init(start: Int, end: Int, kind: StageKind) {
            self.start = start; self.end = end; self.kind = kind
        }
    }

    /// Decode a session's `stagesJSON` into clamped stage intervals for HealthKit.
    ///
    /// Only the on-device SleepStager segment shape (`[{"start","end","stage"}]`, unix seconds)
    /// carries timing, so only it yields intervals. The two aggregate shapes NOOP has also
    /// persisted (`{"deep":min,…}` and `[{"stage","min"}]` — see `WhoopCsvExporter.stageMinutes`)
    /// have no placement information; fabricating positions for them would write fiction into
    /// Health, so they return `[]` and the fragment writes no stage at all (#88).
    ///
    /// Normalization: the stager labels awake as `"wake"`, importers as `"awake"` — both map to
    /// `.awake`. Unknown labels are dropped. Segments are clamped to `[sessionStart, sessionEnd]`
    /// and zero/negative-length segments (before or after clamping) are dropped.
    public static func stageIntervals(stagesJSON: String?,
                                      sessionStart: Int,
                                      sessionEnd: Int) -> [StageInterval] {
        guard sessionEnd > sessionStart,
              let stagesJSON, let data = stagesJSON.data(using: .utf8),
              let segments = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return [] }
        var out: [StageInterval] = []
        for seg in segments {
            // Aggregate shape ([{"stage","min"}]) has no start/end — bail to the no-timing path
            // for the WHOLE session rather than emit a partial mix.
            guard let rawStart = intValue(seg["start"]), let rawEnd = intValue(seg["end"]) else {
                return []
            }
            guard let stage = (seg["stage"] as? String)?.lowercased() else { continue }
            let kind: StageKind?
            switch stage {
            case "wake", "awake": kind = .awake
            case "light":         kind = .light
            case "deep":          kind = .deep
            case "rem":           kind = .rem
            default:              kind = nil
            }
            guard let kind else { continue }
            let start = max(rawStart, sessionStart)
            let end = min(rawEnd, sessionEnd)
            guard end > start else { continue }
            out.append(StageInterval(start: start, end: end, kind: kind))
        }
        return out.sorted { $0.start < $1.start }
    }

    /// JSON numbers arrive as Int, Double, or NSNumber depending on the writer; accept all.
    private static func intValue(_ any: Any?) -> Int? {
        switch any {
        case let i as Int: return i
        case let d as Double: return Int(d)
        default: return nil
        }
    }

    // MARK: - Merged nights (#364)

    /// One stored sleep fragment, as the write-back sees it: the immutable detected key (`startTs`),
    /// the edited onset when present (`effectiveStartTs` — drives the span, never the key, #318),
    /// the wake, and the persisted stage JSON.
    public struct SleepFragment: Equatable {
        public let startTs: Int
        public let effectiveStartTs: Int
        public let endTs: Int
        public let stagesJSON: String?
        public init(startTs: Int, effectiveStartTs: Int, endTs: Int, stagesJSON: String?) {
            self.startTs = startTs; self.effectiveStartTs = effectiveStartTs
            self.endTs = endTs; self.stagesJSON = stagesJSON
        }
    }

    /// One bridged night, folded for the write-back: the `.inBed` span, the merged stage timeline,
    /// the representative dedup key, and the COMPLETE per-fragment key set for deletion.
    public struct MergedSleepEntry: Equatable {
        /// The group's dedup key: the EARLIEST fragment's immutable detected `startTs` (a user edit
        /// moves the span via `effectiveStartTs`, never this key, so the entry keeps its identity).
        public let keyStartTs: Int
        /// Earliest edited onset → latest wake across the group: the one `.inBed` span.
        public let spanStart: Int
        public let spanEnd: Int
        /// The fragments' stage intervals in time order, with every inter-fragment seam as an explicit
        /// `.awake` interval. A fragment with no decodable timing contributes nothing: its stored minutes
        /// say how long each stage lasted, not when, and one asleep block over its whole window claimed
        /// every minute in bed as sleep (DX23876/noop#88, an imported WHOOP night of 5h41 asleep in 8h28
        /// in bed reached Health as 8h28 asleep).
        public let intervals: [StageInterval]
        /// Whether any fragment carried stage timing. A night where none did has nothing true to write
        /// as sleep; the sleep write leaves it out (#88), the vitals stamps still read its span.
        public let timed: Bool
        /// EVERY fragment's immutable `startTs`, ascending. The delete predicate must carry all of
        /// them: a night previously exported as two entries would otherwise orphan the absorbed
        /// fragment's old entry when it becomes one.
        public let allKeyStartTs: [Int]
        public init(keyStartTs: Int, spanStart: Int, spanEnd: Int,
                    intervals: [StageInterval], allKeyStartTs: [Int], timed: Bool = true) {
            self.keyStartTs = keyStartTs; self.spanStart = spanStart; self.spanEnd = spanEnd
            self.intervals = intervals; self.allKeyStartTs = allKeyStartTs; self.timed = timed
        }
    }

    /// Fold bridged night groups (#364) into write-back entries — one `.inBed` span per night with
    /// the mid-night wake seams as explicit `.awake` intervals, matching what the daily totals
    /// already score (#561/#777) and what Oura / Apple Watch write into Health. `groups` comes from
    /// `SleepStageTotals.bridgedNightGroups` (this package deliberately doesn't depend on the
    /// analytics package, so the grouping happens in the caller). Fragments are re-sorted by
    /// effective onset defensively; a zero/negative-length fragment contributes no interval but
    /// keeps its key in the delete set; a group with no positive span is skipped entirely.
    public static func mergedSleepPlan(groups: [[SleepFragment]]) -> [MergedSleepEntry] {
        var out: [MergedSleepEntry] = []
        for group in groups where !group.isEmpty {
            let frags = group.sorted { $0.effectiveStartTs < $1.effectiveStartTs }
            var intervals: [StageInterval] = []
            var prevEnd: Int? = nil
            var spanStart: Int? = nil
            var timed = false
            for f in frags {
                guard f.endTs > f.effectiveStartTs else { continue }
                if spanStart == nil { spanStart = f.effectiveStartTs }
                if let p = prevEnd, f.effectiveStartTs > p {
                    intervals.append(StageInterval(start: p, end: f.effectiveStartTs, kind: .awake))
                }
                let stages = stageIntervals(stagesJSON: f.stagesJSON,
                                            sessionStart: f.effectiveStartTs, sessionEnd: f.endTs)
                if !stages.isEmpty { timed = true }
                intervals.append(contentsOf: stages)
                prevEnd = max(prevEnd ?? f.endTs, f.endTs)
            }
            guard let start = spanStart, let end = prevEnd, end > start else { continue }
            out.append(MergedSleepEntry(
                keyStartTs: frags.map(\.startTs).min() ?? 0,
                spanStart: start,
                spanEnd: end,
                intervals: intervals,
                allKeyStartTs: frags.map(\.startTs).sorted(),
                timed: timed))
        }
        return out
    }

    // MARK: - Apple Health external UUID keys (#1503)

    /// The deterministic `HKMetadataKeyExternalUUID` for a NOOP-written Apple Health record.
    ///
    /// The key is a natural key — `noop:<kind>:<identity>` — with NO device-id segment. The previous
    /// scheme embedded the active strap id (`noop:<deviceId>:<kind>:<identity>`), which is NOT durable:
    /// a re-pair or serial-based identification changes it, and every record written under the old id
    /// becomes unreachable to the delete-then-write reconciliation (the delete predicate is built from
    /// the id that is active NOW). The stranded records stay in Apple Health permanently as duplicates.
    ///
    /// Dropping the id segment matches the Android twin (`HealthConnectWriter.clientRecordId` carries
    /// no device id — `noop-workout-<startTs>`) and makes the key mean what it is: a natural key over
    /// the record's own identity, stable across strap lifecycle changes.
    ///
    /// `kind` is the metric's `HKQuantityTypeIdentifier.rawValue` for vitals, `"sleep"` for sleep
    /// sessions, or `"workout"` for workouts. `identity` is the day key ("yyyy-MM-dd") for vitals or
    /// the unix-second start timestamp for sleep/workout.
    public static func appleHealthExternalUUID(kind: String, identity: String) -> String {
        "noop:\(kind):\(identity)"
    }

    /// When each day's nightly vitals are stamped: the midpoint of the LONGEST night whose wake falls on
    /// that day. `dayOf` maps a unix second to the day string the vitals rows are keyed by.
    ///
    /// Inside the night, not on its edge. The values are nightly aggregates, and a reader of Health may
    /// pick them by the sleep window they describe, and show nothing when they fall outside it. A sample stamped exactly at wake sits on that boundary. The
    /// longest night rather than the latest, so a nap after the main sleep does not carry the night's
    /// values out of the night they came from. From Iskrata/noop (cf3e0a1f9).
    public static func vitalsInstantByDay(_ entries: [MergedSleepEntry],
                                          dayOf: (Int) -> String) -> [String: Int] {
        var longest: [String: MergedSleepEntry] = [:]
        for entry in entries where entry.spanEnd > entry.spanStart {
            let day = dayOf(entry.spanEnd)
            if let current = longest[day],
               current.spanEnd - current.spanStart >= entry.spanEnd - entry.spanStart { continue }
            longest[day] = entry
        }
        return longest.mapValues { $0.spanStart + ($0.spanEnd - $0.spanStart) / 2 }
    }

    /// The vitals key: `noop:<metricId>:<day>`.
    public static func appleHealthVitalKey(metricId: String, day: String) -> String {
        appleHealthExternalUUID(kind: metricId, identity: day)
    }

    /// How close to the newest heart rate a night may end and still be read as unfinished.
    public static let openNightMarginSeconds = 20 * 60

    /// How long after its end a night is final even with no newer heart rate, so a strap taken off at
    /// wake (charging, say) does not hold the night back indefinitely.
    public static let openNightMaxHoldSeconds = 2 * 3_600

    /// Whether a detected night may still be growing: it ends where the synced heart rate ends.
    ///
    /// A night is detected from whatever has synced so far, so a pass during the night ends it at the
    /// newest sample. That truncated night used to reach Apple Health like a finished one, and a reader
    /// took its end as the wake: a field night slept to 09:36 was in Health as ending 06:53, with vitals
    /// scored from the first six hours, until a later write-back replaced it. Holding a night whose end
    /// sits within `openNightMarginSeconds` of the newest heart rate keeps it out until the strap has
    /// seen the wearer awake; after `openNightMaxHoldSeconds` it is written regardless.
    public static func nightIsStillOpen(endTs: Int, newestHeartRateTs: Int, now: Int) -> Bool {
        newestHeartRateTs - endTs < openNightMarginSeconds && now - endTs < openNightMaxHoldSeconds
    }

    /// The sleep key: `noop:sleep:<startTs>`.
    /// How much earlier than its window the sleep write reads sessions: a night's own length, so a night
    /// split on a mid-night wake is always planned whole. Read from the window's start, a pass that ran while
    /// the start sat between two fragments planned the tail as a night of its own, under its own key, and
    /// wrote a second copy of that half beside the whole night. (Ported from DX23876 f3be9a478.)
    public static let sleepReadLeadSeconds = 86_400

    /// The nights this window owns, by their key (the first fragment's start), and every fragment key of
    /// every planned night. Only owned nights are written; all keys stay claimed, so the delete never
    /// orphans half of a night that an earlier window owns.
    public static func sleepEntriesOwned(_ plan: [MergedSleepEntry], fromTs: Int, toTs: Int)
        -> (write: [MergedSleepEntry], claimedKeys: [String]) {
        var write: [MergedSleepEntry] = []
        var claimed: [String] = []
        for entry in plan {
            claimed.append(contentsOf: entry.allKeyStartTs.map { appleHealthSleepKey(startTs: $0) })
            if entry.keyStartTs >= fromTs, entry.keyStartTs <= toTs { write.append(entry) }
        }
        return (write, claimed)
    }

    public static func appleHealthSleepKey(startTs: Int) -> String {
        appleHealthExternalUUID(kind: "sleep", identity: "\(startTs)")
    }

    /// The prefix every workout key carries, without the identity.
    ///
    /// Exists so a reader can recognise one of our workouts in Health without reconstructing a key it
    /// does not know the timestamp for: the orphan reconciliation in `HealthKitBridge` matches on this
    /// to tell a workout WE wrote from one another app wrote, before deciding anything about it. Kept
    /// beside the key builder so the two cannot drift. (#2210)
    public static let appleHealthWorkoutKeyPrefix = "noop:workout:"

    /// The workout key: `noop:workout:<startTs>`.
    public static func appleHealthWorkoutKey(startTs: Int) -> String {
        appleHealthExternalUUID(kind: "workout", identity: "\(startTs)")
    }

    /// HealthKit sync identifier for a sample attached to a workout: `<workout key>:energy` or
    /// `<workout key>:distance`. With it, a rewrite REPLACES the earlier sample. Without it, every sync
    /// added another copy of the workout's calories and distance to Health.
    public static func appleHealthWorkoutChildSyncId(workoutKey: String, kind: String) -> String {
        workoutKey + ":" + kind
    }

    // MARK: Tally bouts

    /// One Tally set as logged: `ts` is when it was logged (the moment the set ended), `end` set only for a
    /// timed hold, `amount` the reps or seconds.
    public struct TallySet: Equatable, Sendable {
        public let ts: Int
        public let end: Int?
        public let amount: Double
        public let seconds: Bool
        public init(ts: Int, end: Int? = nil, amount: Double, seconds: Bool) {
            self.ts = ts; self.end = end; self.amount = amount; self.seconds = seconds
        }

        /// The time the set took. A hold is its seconds; a rep set is about three seconds a rep, never under
        /// a minute, so a workout of ten push-ups covers the minute around them and no more.
        var span: (start: Int, end: Int) {
            if let end, end > ts { return (ts, end) }
            let length = seconds ? max(1, Int(amount.rounded())) : max(60, Int((amount * 3).rounded()))
            return (ts - length, ts)
        }
    }

    /// Tally sets close together, written to Health as one strength workout.
    public struct TallyBout: Equatable, Sendable {
        public let start: Int
        public let end: Int
        public let sets: Int
        /// `noop:tally:<start>`: stable while sets are added after the first, and outside the workout prefix,
        /// so the workout orphan sweep never touches it.
        public var key: String { HealthWriteback.tallyBoutKeyPrefix + "\(start)" }
    }

    /// Every Tally workout key starts with this.
    public static let tallyBoutKeyPrefix = "noop:tally:"

    /// Sets this close (end of one to start of the next) belong to one bout.
    public static let tallyBoutGapSeconds = 20 * 60

    /// Groups Tally sets into bouts: each bout runs from its first set's start to its last set's end, and a
    /// gap longer than `tallyBoutGapSeconds` starts a new one. A bout that overlaps a recorded workout is left
    /// out: that workout already holds the effort, and a second one would count it twice.
    public static func tallyBouts(_ sets: [TallySet], workouts: [(start: Int, end: Int)] = []) -> [TallyBout] {
        let spans = sets.filter { $0.amount > 0 }.map(\.span).sorted { $0.start < $1.start }
        var bouts: [TallyBout] = []
        var current: (start: Int, end: Int, sets: Int)?
        for span in spans {
            if var open = current, span.start - open.end <= tallyBoutGapSeconds {
                open.end = max(open.end, span.end); open.sets += 1; current = open
            } else {
                if let open = current { bouts.append(TallyBout(start: open.start, end: open.end, sets: open.sets)) }
                current = (span.start, span.end, 1)
            }
        }
        if let open = current { bouts.append(TallyBout(start: open.start, end: open.end, sets: open.sets)) }
        return bouts.filter { bout in !workouts.contains { $0.start < bout.end && bout.start < $0.end } }
    }

    /// True for a workout calorie or distance sample from an older build: ours (origin tag), carrying
    /// no sync identifier, and spanning exactly a workout this sync has just rewritten with keyed
    /// samples. Those are the duplicates; deleting them leaves the keyed copy.
    public static func isStaleKeylessWorkoutChild(syncId: String?, isOurs: Bool, startTs: Int, endTs: Int,
                                                  rewritten: Set<[Int]>) -> Bool {
        syncId == nil && isOurs && rewritten.contains([startTs, endTs])
    }

    // MARK: - #1503 stranded-records sweep completion tracking
    //
    // The one-off sweep that clears Apple Health records written under the OLD device-id-keyed
    // scheme must be PER-TYPE, not a single boolean. A single flag set unconditionally loses the
    // migration permanently when authorization is partial (sleep granted, workouts declined) or
    // when a `deleteObjects` call fails — both of which read as "already done" and leave the
    // stranded records unreachable forever. Per-type tracking lets an install that could not
    // complete the sweep finish it later, once the missing authorization arrives or the failing
    // delete succeeds on a retry.
    //
    // These pure helpers model the decision so it is unit-testable without HealthKit (HealthKit
    // itself can't run under `swift test`). The app-target migration (`HealthKitBridge`) loads the
    // already-swept set from UserDefaults, computes the types to attempt, attempts each delete, and
    // records only the types whose delete SUCCEEDED back into the swept set.

    /// The type ids that should be attempted this run: authorized for sharing but not yet swept.
    /// A type that was declined (absent from `authorized`) is never attempted and never marked
    /// swept, so a later grant still gets swept. A type whose delete failed (not in `swept`) is
    /// retried on the next write-back run.
    public static func strandedSweepPending(swept: Set<String>, authorized: Set<String>) -> Set<String> {
        authorized.subtracting(swept)
    }

    /// The new swept set after this run: the union of previously swept types and the types whose
    /// delete SUCCEEDED this run. A type whose delete threw (absent from `succeededThisRun`) is NOT
    /// marked swept, so it is retried next run rather than silently abandoned.
    public static func strandedSweepResult(swept: Set<String>, succeededThisRun: Set<String>) -> Set<String> {
        swept.union(succeededThisRun)
    }
}
