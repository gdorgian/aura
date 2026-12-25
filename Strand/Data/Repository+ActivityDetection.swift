import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics

/// Automatic activity logging (22 Oct 2026). After each analysis pass, the last day and a half of strap
/// heart rate, with the Fitbit's filling the minutes the strap missed, is scanned with `ActivityBoutDetector`; every finished bout that no logged, imported or
/// dismissed workout already covers is saved as a DETECTED row under the computed ("-noop") namespace —
/// the same place and shape the app's detected workouts have always used, so they show as "detected",
/// are replaced by any real session they overlap, and can be renamed, corrected or deleted. Deleting one
/// leaves the dismissal marker the detected rows already use, so it is never logged again.
/// A light detection the wearer is asked about instead of it being logged: "Workout, or just a busy hour?"
/// Heart rate cannot tell the two apart (one wearer's 21 days, 23 Nov 2026); the answer can.
struct UnsureActivity: Codable, Equatable, Identifiable {
    let row: WorkoutRow
    let stepsPerMin: Double
    var id: String { "\(row.startTs):\(row.endTs)" }
}

extension Repository {
    /// Questions waiting for an answer, newest last. Older than three days they are dropped unanswered.
    static let unsureActivitiesKey = "fitness.unsureActivities"
    /// Steps a minute of the bouts the wearer called a workout, and of those they called a busy hour.
    static let unsureAnswersKey = "fitness.unsureAnswers"
    static let unsureKeepS = 3 * 86_400

    static var unsureActivities: [UnsureActivity] {
        get {
            guard let data = UserDefaults.standard.data(forKey: unsureActivitiesKey),
                  let all = try? JSONDecoder().decode([UnsureActivity].self, from: data) else { return [] }
            let cutoff = Int(Date().timeIntervalSince1970) - unsureKeepS
            return all.filter { $0.row.endTs >= cutoff }
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: unsureActivitiesKey) }
    }

    private static var unsureAnswers: [String: [Double]] {
        get { UserDefaults.standard.dictionary(forKey: unsureAnswersKey) as? [String: [Double]] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: unsureAnswersKey) }
    }

    /// The wearer's own line between asking and logging, from their answers (`PersonalStepsLine`).
    static var personalStepsLine: Double {
        let a = unsureAnswers
        return PersonalStepsLine.line(workouts: a["workout"] ?? [], busy: a["busy"] ?? [])
    }

    /// The wearer's answer. A workout is logged as a detected activity they can rename; a busy hour is
    /// dismissed like a deleted detection, so it is never asked about again. Either way the answer moves
    /// their line. Returns false when the workout could not be saved, leaving the question in place.
    @discardableResult
    func answerUnsure(_ item: UnsureActivity, workout: Bool) async -> Bool {
        if workout {
            guard let store = await storeHandle() else { return false }
            do { _ = try await store.upsertWorkouts([item.row], deviceId: computedDeviceId) } catch { return false }
        } else {
            var dismissed = UserDefaults.standard.stringArray(forKey: WorkoutSource.dismissedDefaultsKey) ?? []
            dismissed.append("\(item.row.startTs):\(item.row.endTs)")
            UserDefaults.standard.set(dismissed, forKey: WorkoutSource.dismissedDefaultsKey)
        }
        var answers = Self.unsureAnswers
        answers[workout ? "workout" : "busy", default: []].append(item.stepsPerMin)
        // The newest fifty of each are plenty, and keep the record small.
        answers = answers.mapValues { Array($0.suffix(50)) }
        Self.unsureAnswers = answers
        Self.unsureActivities.removeAll { $0.id == item.id }
        return true
    }

    /// On unless the wearer turns it off in Settings.
    static let autoLogActivitiesKey = "fitness.autoLogActivities"
    static var autoLogActivitiesEnabled: Bool {
        UserDefaults.standard.object(forKey: autoLogActivitiesKey) as? Bool ?? true
    }

    /// How far back each scan looks, and how long a bout must have been over before it is logged — so a
    /// session still under way is not saved half-finished and then blocked from growing.
    static let autoLogLookbackS = 36 * 3600
    static let autoLogSettleS = 12 * 60
    /// The last full scan's data edge, so an unchanged one is not scanned again. Bump the version when
    /// the detector changes, so the next launch rescans what is already stored.
    static let autoLogScannedKey = "fitness.autoLogScannedKey"
    /// The scan mark changes with every new heart-rate reading and no view reads it: kept in the quiet store.
    private static let scanMarks = UserDefaults.bookkeeping(moving: [autoLogScannedKey])
    static let autoLogScanVersion = 5
    /// Sessions the wearer is recording right now, by kind, with their start: never detected or notified,
    /// since the wearer started them (5 Nov 2026). Their saved row covers the time once they end.
    nonisolated(unsafe) static var sessionsUnderWay: [String: Int] = [:]

    /// Scans and logs. Returns how many activities were added.
    @discardableResult
    func autoLogDetectedActivities(now: Date = Date()) async -> Int {
        guard Self.autoLogActivitiesEnabled, let store = await storeHandle() else { return 0 }
        // A scan reads 36 hours of heart rate, motion and steps. Its answer depends only on that data
        // and on what has been dismissed, so when neither has moved since the last full scan there is
        // nothing new to find; this skipped most of a cold start's background work (25 Oct 2026).
        let dismissedCount = (UserDefaults.standard.stringArray(forKey: WorkoutSource.dismissedDefaultsKey)?.count ?? 0)
            + autoDetectDismissedSpans.count
        // A new Fitbit reading is new data too.
        let fitbitLatest = (try? await store.hrFingerprint(deviceId: Self.fitbitHealthSource,
                                                           from: Int(now.timeIntervalSince1970) - Self.autoLogLookbackS,
                                                           to: Int(now.timeIntervalSince1970) + 86_400))?.maxTs ?? 0
        let scanKey = "\(Self.autoLogScanVersion):\(await unionLatestHRSampleTs(store: store) ?? 0):\(fitbitLatest):\(dismissedCount)"
        if Self.scanMarks.string(forKey: Self.autoLogScannedKey) == scanKey { return 0 }
        // Remembered once the scan has run to the end, so a failed save is tried again next time.
        var scanned = true
        defer { if scanned { Self.scanMarks.set(scanKey, forKey: Self.autoLogScannedKey) } }
        let nowTs = Int(now.timeIntervalSince1970)
        let from = nowTs - Self.autoLogLookbackS
        // The strap's seconds, and the Fitbit's once-a-minute readings where the strap has none: the detector counts
        // each of those as a covered minute.
        let strapSamples = await hrSamples(from: from, to: nowTs, limit: 200_000)
        let fitbitMinutes = Self.uncoveredMinutes(await fitbitHrSamples(from: from, to: nowTs, limit: 200_000),
                                                  by: strapSamples)
        let samples = Self.fillingMinutes(strapSamples, with: fitbitMinutes)
        guard let lastTs = samples.map(\.ts).max(), strapSamples.count + 60 * fitbitMinutes.count >= 600 else { return 0 }

        let gravity = await gravitySamplesUnion(from: from, to: nowTs)
        let motion = AutoWorkoutDetector.motionPoints(gravity).map { (ts: $0.ts, intensity: $0.intensity) }
        var steps: [StepSample] = []
        for id in importedReadIds {
            let s = (try? await store.stepSamples(deviceId: id, from: from, to: nowTs, limit: 200_000)) ?? []
            if !s.isEmpty { steps = s; break }
        }

        let resting = Double(days.last(where: { $0.restingHr != nil })?.restingHr ?? AutoWorkoutDetector.defaultRestingHR)
        let maxHR = strainProfile?.hrMax ?? 190

        let sleepRows = await sleepSessions(from: from - 86_400, to: nowTs)
            + (await computedSleepSessions(from: from - 86_400, to: nowTs))
        let sleep = sleepRows.map { ActivityBoutDetector.Span(startSec: $0.startTs, endSec: $0.endTs) }

        // Anything already covered: every visible workout (real or detected) and every dismissed span.
        var exclude = (await workoutRows(days: 3)).map { ActivityBoutDetector.Span(startSec: $0.startTs, endSec: $0.endTs) }
        let dismissed = (UserDefaults.standard.stringArray(forKey: WorkoutSource.dismissedDefaultsKey) ?? [])
            + autoDetectDismissedSpans
        for token in dismissed {
            let parts = token.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 { exclude.append(.init(startSec: parts[0], endSec: parts[1])) }
        }
        for start in Self.sessionsUnderWay.values { exclude.append(.init(startSec: start, endSec: nowTs + 1)) }
        // A bout already waiting as a question is not found, or asked, again.
        for q in Self.unsureActivities { exclude.append(.init(startSec: q.row.startTs, endSec: q.row.endTs)) }

        let found = ActivityBoutDetector.detect(
            hr: strapSamples.map { (ts: $0.ts, bpm: $0.bpm) },
            minuteHr: fitbitMinutes.map { (ts: $0.ts, bpm: $0.bpm) }, restingBpm: resting, maxBpm: maxHR,
            motion: motion,
            steps: steps.map { (ts: $0.ts, counter: $0.counter, activityClass: $0.activityClass) },
            sleep: sleep, exclude: exclude)
        let bouts = found.filter { lastTs - $0.endSec >= Self.autoLogSettleS }
        guard !bouts.isEmpty else { return 0 }

        let hrPairs = samples.map { (ts: $0.ts, bpm: $0.bpm) }
        let examples = await personalActivityExamples()
        let line = Self.personalStepsLine
        let built = bouts.map { b -> (bout: ActivityBoutDetector.Bout, row: WorkoutRow) in
            // A bout found from steps is a walk or a run by how it was found; the rest are named as before.
            let stepped: String? = b.sport == .walk ? "Walking" : b.sport == .run ? "Running" : nil
            let learned = stepped ?? Self.learnedSport(start: b.startSec, end: b.endSec, hr: hrPairs,
                                                       resting: Int(resting), examples: examples)
            let row = WorkoutRow(startTs: b.startSec, endTs: b.endSec,
                       sport: learned ?? Self.detectedSport(b, hr: samples, gravity: gravity, steps: steps,
                                                            resting: resting, maxHR: maxHR),
                       source: computedDeviceId, durationS: Double(b.endSec - b.startSec),
                       energyKcal: nil, avgHr: b.avgBpm, maxHr: b.peakBpm, strain: nil,
                       distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
            return (b, row)
        }
        // Light bouts without a clear walking rhythm are asked about, not logged: the wearer knows whether
        // it was a workout or a busy hour; the strap cannot.
        let unsure = built.filter { ActivityBoutDetector.isUnsure($0.bout, stepsLine: line) }
        if !unsure.isEmpty {
            var queue = Self.unsureActivities
            let before = queue.count
            for u in unsure where !queue.contains(where: { $0.row.startTs < u.row.endTs && u.row.startTs < $0.row.endTs }) {
                queue.append(UnsureActivity(row: u.row, stepsPerMin: u.bout.stepsPerMin ?? 0))
            }
            if queue.count != before { Self.unsureActivities = queue }
        }
        let rows = built.filter { !ActivityBoutDetector.isUnsure($0.bout, stepsLine: line) }.map(\.row)
        guard !rows.isEmpty else { return 0 }
        do {
            _ = try await store.upsertWorkouts(rows, deviceId: computedDeviceId)
        } catch {
            scanned = false
            return 0
        }
        for row in rows { ActivityNotifier.logged(row) }
        return rows.count
    }

    // MARK: - Learning from the wearer's own sessions

    /// Where each labelled session's shape is kept, keyed "start:end:sport", so a session's heart rate
    /// is read once rather than on every pass.
    static let personalExamplesKey = "fitness.personalActivityExamples.v1"
    /// How far back labelled sessions count, and how many at most.
    static let personalExamplesDays = 120
    static let personalExamplesMax = 150

    /// Every session the wearer named — logged by hand, confirmed from a detection, imported or recorded
    /// live — as a shape the personal model can compare a new detection with. Detected rows are not
    /// examples until the wearer confirms them (confirming rewrites them as manual rows).
    /// A Fitbit's sessions teach nothing: the tracker, not the wearer, names what it notices by itself.
    nonisolated static func isNamedByTheWearer(_ row: WorkoutRow) -> Bool {
        WorkoutSource.classify(row.source) != .detected && row.source != Repository.fitbitHealthSource
            && !row.sport.isEmpty && row.sport.lowercased() != "detected" && !WorkoutCatalog.isUnnamed(row.sport)
    }

    /// `isNamedByTheWearer`'s sessions of ten minutes to six hours, newest first.
    func personalActivityExamples() async -> [PersonalActivityModel.Example] {
        let rows = (await workoutRows(days: Self.personalExamplesDays))
            .filter(Self.isNamedByTheWearer)
            .filter { $0.endTs - $0.startTs >= 10 * 60 && $0.endTs - $0.startTs <= 6 * 3600 }
            .sorted { $0.startTs > $1.startTs }
            .prefix(Self.personalExamplesMax)
        let defaults = UserDefaults.standard
        let cached = (defaults.dictionary(forKey: Self.personalExamplesKey) as? [String: [Double]]) ?? [:]
        var kept: [String: [Double]] = [:]
        var out: [PersonalActivityModel.Example] = []
        let resting = days.last(where: { $0.restingHr != nil })?.restingHr
        for row in rows {
            let key = "\(row.startTs):\(row.endTs):\(row.sport)"
            var features = cached[key]
            if features == nil {
                let hr = await wornHrSamples(from: row.startTs, to: row.endTs, limit: 40_000)
                features = PersonalActivityModel.features(hr: hr.map { (ts: $0.ts, bpm: $0.bpm) },
                                                          startSec: row.startTs, endSec: row.endTs,
                                                          restingBpm: resting,
                                                          utcOffsetSec: TimeZone.current.secondsFromGMT())
            }
            guard let features else { continue }
            kept[key] = features
            out.append(.init(sport: row.sport, features: features))
        }
        defaults.set(kept, forKey: Self.personalExamplesKey)
        return out
    }

    /// The wearer's own activities ranked for a window, best first. Empty until enough are logged.
    func personalActivitySuggestions(start: Int, end: Int) async -> [PersonalActivityModel.Suggestion] {
        let hr = await wornHrSamples(from: start, to: end, limit: 40_000)
        let resting = days.last(where: { $0.restingHr != nil })?.restingHr
        guard let f = PersonalActivityModel.features(hr: hr.map { (ts: $0.ts, bpm: $0.bpm) }, startSec: start,
                                                     endSec: end, restingBpm: resting,
                                                     utcOffsetSec: TimeZone.current.secondsFromGMT())
        else { return [] }
        return PersonalActivityModel.suggest(f, from: await personalActivityExamples())
    }

    /// The learned name for a new bout, when the wearer's history clearly agrees on one.
    nonisolated static func learnedSport(start: Int, end: Int, hr: [(ts: Int, bpm: Int)], resting: Int,
                                         examples: [PersonalActivityModel.Example]) -> String? {
        guard let f = PersonalActivityModel.features(hr: hr, startSec: start, endSec: end, restingBpm: resting,
                                                     utcOffsetSec: TimeZone.current.secondsFromGMT()),
              let top = PersonalActivityModel.suggest(f, from: examples).first,
              top.share >= 0.5, top.examples >= 2 else { return nil }
        return top.sport
    }

    /// The sport to show. The coarse classifier names it when it is confident (it reads the strap's own
    /// still/walk/run class and motion); the detector's set-and-rest rule names strength; otherwise the
    /// neutral "detected", which the app shows as Activity until the wearer picks one.
    nonisolated static func detectedSport(_ b: ActivityBoutDetector.Bout, hr: [HRSample], gravity: [GravitySample],
                                          steps: [StepSample], resting: Double, maxHR: Double) -> String {
        if let f = WorkoutTypeFeatureExtractor.extract(hr: hr, gravity: gravity, steps: steps,
                                                       start: b.startSec, end: b.endSec,
                                                       restingHR: resting, maxHR: maxHR) {
            let p = WorkoutTypeClassifier.classify(f)
            if p.confidence >= 0.55 {
                switch p.predictedClass {
                case .run: return "Running"
                case .walk: return "Walking"
                case .cycle: return "Cycling"
                case .strength: return "Strength"
                case .ski, .other: break
                }
            }
        }
        return b.sport == .strength ? "Strength" : "detected"
    }
}
