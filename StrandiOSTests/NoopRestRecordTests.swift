#if os(iOS)
import XCTest
import StrandAnalytics
import StrandDesign
import WhoopStore
@testable import NOOP_Staging

/// The production Rest screen prints every figure through these helpers, so each rule the screen
/// relies on is pinned here: how a duration reads, when a night counts as even, how a recorded
/// timeline is sliced for the ring, and when the need is still the population default.
final class NoopRestRecordTests: XCTestCase {

    func testDurationReadsTheWayAPersonSaysIt() {
        XCTAssertEqual(NoopRestRecord.duration(432), "7h\u{00A0}12m")
        XCTAssertEqual(NoopRestRecord.duration(366), "6h\u{00A0}06m")
        XCTAssertEqual(NoopRestRecord.duration(48), "48m")
        XCTAssertEqual(NoopRestRecord.duration(-5), "0m")
    }

    func testDeltaSaysOverShortOrEven() {
        XCTAssertEqual(NoopRestRecord.delta(asleepMin: 432, needMin: 425).text, "7m over")
        XCTAssertTrue(NoopRestRecord.delta(asleepMin: 432, needMin: 425).closes)
        XCTAssertEqual(NoopRestRecord.delta(asleepMin: 330, needMin: 425).text, "1h\u{00A0}35m short")
        XCTAssertFalse(NoopRestRecord.delta(asleepMin: 330, needMin: 425).closes)
        XCTAssertEqual(NoopRestRecord.delta(asleepMin: 420, needMin: 425).text, "5m short \u{2014} even")
        XCTAssertTrue(NoopRestRecord.delta(asleepMin: 420, needMin: 425).closes)
    }

    func testSlicesFollowTheRecordedTimelineInOrder() {
        // Two hours deep, then two hours REM: the first half of the slices is deep, the second REM.
        let intervals = [
            SleepInterval(stage: .deep, start: 0, end: 7200),
            SleepInterval(stage: .rem, start: 7200, end: 14400)
        ]
        let slices = NoopRestRecord.slices(of: intervals)
        XCTAssertEqual(slices.count, NoopRestRecord.sliceCount)
        XCTAssertEqual(Set(slices.prefix(16)), [3])
        XCTAssertEqual(Set(slices.suffix(16)), [2])
    }

    func testNoTimelineMeansNoSlices() {
        XCTAssertEqual(NoopRestRecord.slices(of: []), [])
    }

    func testConfidenceCalibratesUntilTheEngineStopsUsingTheDefault() {
        func record(_ nights: Int) -> NoopRestRecord {
            NoopRestRecord(phase: .ready, slots: Array(repeating: nil, count: 7), latest: nil,
                           needMin: 480, needNights: nights)
        }
        XCTAssertEqual(record(3).confidence, .calibrating)
        XCTAssertEqual(record(30).confidence, .building)
        XCTAssertEqual(record(90).confidence, .solid)
    }

    func testAnEmptyRecordIsEmptyNotZero() {
        let record = NoopRestRecord.build(days: [], sessions: [], habitualMidsleepSec: nil)
        XCTAssertEqual(record.phase, .empty)
        XCTAssertNil(record.latest)
        XCTAssertNil(record.latencyMin)
        XCTAssertEqual(record.slots.count, 7)
        XCTAssertTrue(record.slots.allSatisfy { $0 == nil })
    }

    func testDetectedTimelineDoesNotInventTimeFromBedToSleep() {
        let start = Int(Date().timeIntervalSince1970) - 8 * 86_400
        let sessions: [CachedSleepSession] = (0..<3).map { index in
            let onset = start + index * 86_400
            let segments = "[{\"start\":\(onset),\"end\":\(onset + 1800),\"stage\":\"wake\"}," +
                "{\"start\":\(onset + 1800),\"end\":\(onset + 27_000),\"stage\":\"light\"}]"
            return CachedSleepSession(startTs: onset, endTs: onset + 27_000, efficiency: nil,
                                      restingHr: nil, avgHrv: nil, stagesJSON: segments)
        }
        let record = NoopRestRecord.build(days: [], sessions: sessions, habitualMidsleepSec: nil)
        XCTAssertNil(record.latencyMin, "A detected session onset is not a verified time of getting into bed")
    }

    /// The last night on record is 11 days old: it stays the latest, but today shows no night.
    func testAnOldNightIsNotToday() throws {
        let cal = Calendar.current
        let now = try XCTUnwrap(cal.date(bySettingHour: 15, minute: 0, second: 0, of: Date()))
        func night(endingDaysAgo days: Int) throws -> CachedSleepSession {
            let day = try XCTUnwrap(cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: now)))
            let end = Int(day.timeIntervalSince1970) + 7 * 3600
            let onset = end - 27_000
            let segments = "[{\"start\":\(onset),\"end\":\(end),\"stage\":\"light\"}]"
            return CachedSleepSession(startTs: onset, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil,
                                      stagesJSON: segments)
        }
        let old = NoopRestRecord.build(days: [], sessions: [try night(endingDaysAgo: 11)], habitualMidsleepSec: nil, now: now)
        XCTAssertNotNil(old.latest)
        XCTAssertNil(old.current, "an 11-day-old night is not today's")
        XCTAssertEqual(old.todayLag, 0)
        let fresh = NoopRestRecord.build(days: [], sessions: [try night(endingDaysAgo: 0)], habitualMidsleepSec: nil, now: now)
        XCTAssertEqual(fresh.current?.dayKey, Repository.localDayKey(now), "this morning's night is today's")
    }

    /// An ordinary sleeper with one night under two hours: before the usual wake it could still be a nap, from
    /// the usual wake on it is last night, as water and food already have it.
    func testANightUnderTwoHoursIsLastNightFromTheUsualWakeOn() {
        let midnight = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 15))!
        func sleep(_ from: Double, _ to: Double) -> CachedSleepSession {
            let start = Int(midnight.timeIntervalSince1970 + from * 3600), end = Int(midnight.timeIntervalSince1970 + to * 3600)
            return CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil,
                                      stagesJSON: "[{\"start\":\(start),\"end\":\(end),\"stage\":\"light\"}]")
        }
        let sleeps = [sleep(-73, -65), sleep(-49, -41), sleep(-25, -17), sleep(1, 2.75)]   // 23:00 to 07:00, then 01:00 to 02:45
        func latest(at hour: Double) -> String? {
            NoopRestRecord.build(days: [], sessions: sleeps, habitualMidsleepSec: nil,
                                 now: midnight.addingTimeInterval(hour * 3600)).latest?.dayKey
        }
        XCTAssertEqual(latest(at: 4), "2026-11-14")
        XCTAssertEqual(latest(at: 7.5), "2026-11-15")
        XCTAssertEqual(latest(at: 10), "2026-11-15")
    }

    /// A nap on a night shift is not "last night": the newest night stays the day sleep before the shift, and the
    /// nap keeps its slot for the Sleep page (S42). A finished day, and a day from midnight, shows its own sleep.
    func testANapOnAShiftIsNotTheLatestNight() {
        let midnight = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 15))!
        func sleep(_ from: Double, _ to: Double) -> CachedSleepSession {
            let start = Int(midnight.timeIntervalSince1970 + from * 3600), end = Int(midnight.timeIntervalSince1970 + to * 3600)
            return CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil,
                                      stagesJSON: "[{\"start\":\(start),\"end\":\(end),\"stage\":\"light\"}]")
        }
        let sleeps = [sleep(-64, -57), sleep(-40, -33), sleep(-16, -9), sleep(2.5, 3.75)]   // 08:00 to 15:00, 12 to 14 Nov
        let onShift = midnight.addingTimeInterval(5 * 3600)
        let shift = NoopRestRecord.build(days: [], sessions: sleeps, habitualMidsleepSec: nil, now: onShift)
        XCTAssertEqual(shift.latest?.dayKey, "2026-11-14")
        XCTAssertEqual(shift.current?.dayKey, "2026-11-14")
        XCTAssertEqual(shift.slots.last??.dayKey, "2026-11-15")
        XCTAssertEqual(shift.slots.last??.asleepMin ?? 0, 75, accuracy: 1e-9)
        let finished = NoopRestRecord.build(days: [], sessions: sleeps, habitualMidsleepSec: nil, pastDay: true,
                                            now: midnight.addingTimeInterval(24 * 3600 - 1))
        XCTAssertEqual(finished.latest?.dayKey, "2026-11-15")
        UserDefaults.standard.set(DayCycleMode.midnight.rawValue, forKey: DayCycleMode.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: DayCycleMode.storageKey) }
        XCTAssertEqual(NoopRestRecord.build(days: [], sessions: sleeps, habitualMidsleepSec: nil, now: onShift).latest?.dayKey,
                       "2026-11-15")
    }

    /// A night Aura read from heart rate alone says so; the same day's imported night does not.
    func testOnlyAurasOwnHeartRateNightIsAnEstimate() throws {
        let cal = Calendar.current
        let now = try XCTUnwrap(cal.date(bySettingHour: 15, minute: 0, second: 0, of: Date()))
        let end = Int(cal.startOfDay(for: now).timeIntervalSince1970) + 7 * 3600
        func record(hrOnly: Bool?, device: String) -> NoopRestRecord {
            let onset = end - 27_000
            let day = DailyMetric(day: Repository.localDayKey(now), totalSleepMin: 450, efficiency: nil, deepMin: nil,
                                  remMin: nil, lightMin: 450, disturbances: nil, restingHr: nil, avgHrv: nil,
                                  recovery: nil, strain: nil, exerciseCount: nil, sleepHrOnly: hrOnly)
            let session = CachedSleepSession(startTs: onset, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil,
                                             stagesJSON: "[{\"start\":\(onset),\"end\":\(end),\"stage\":\"light\"}]",
                                             deviceId: device)
            return NoopRestRecord.build(days: [day], sessions: [session], habitualMidsleepSec: nil, now: now)
        }
        XCTAssertEqual(record(hrOnly: true, device: "strap-noop").latest?.hrOnly, true)
        XCTAssertNil(record(hrOnly: false, device: "strap-noop").latest?.hrOnly)
        XCTAssertNil(record(hrOnly: nil, device: "strap-noop").latest?.hrOnly)
        XCTAssertNil(record(hrOnly: true, device: "my-whoop").latest?.hrOnly)
    }
}

final class NoopAgesRecordTests: XCTestCase {
    func testBuildingLabelNamesTheRealGateInsteadOfTheState() {
        var record = NoopAgesRecord()
        XCTAssertEqual(record.buildReason, "Checking recorded signals")

        record.loaded = true
        XCTAssertEqual(record.buildReason, "Confirm your profile")

        record.chronoAge = 40
        XCTAssertEqual(record.buildReason, "Calibrating \u{00B7} 0 of 14 nights")

        record.totalNights = 14
        record.factorsAvailable = 2
        XCTAssertEqual(record.buildReason, "2 of 3 model factors")
        XCTAssertFalse(record.buildReason.localizedCaseInsensitiveContains("calibrating"))
    }

    func testHistoricalInputDoesNotBorrowFutureVO2() {
        let samples = [(day: "2026-06-01", value: 40.0), (day: "2026-08-01", value: 48.0)]
        XCTAssertEqual(NoopAgesRecord.latestValue(in: samples, from: "2026-05-01", through: "2026-07-01"), 40)
        XCTAssertNil(NoopAgesRecord.latestValue(in: samples, from: "2026-07-01", through: "2026-07-31"))
        XCTAssertEqual(NoopAgesRecord.latestValue(in: samples, from: "2026-07-01", through: "2026-08-02"), 48)
    }

    /// Steps at 6,000 this week, with a best four weeks of `best` thousand a day (nil: too little history).
    private func record(stepsBest: Double?) -> NoopAgesRecord {
        var r = NoopAgesRecord()
        r.currentInputs = VitalityEngine.Inputs(
            chronoAge: 40, restingHR: 60, restingHRNorm: VitalityEngine.restingHRNorm(forAge: 40, sex: ""),
            sleepHours: 7.5, sleepConsistency: 0.8, steps: 6_000, nightsObserved: 7)
        r.bodyAge = r.currentInputs.flatMap(VitalityEngine.compute)?.bodyAge
        r.drivers = [.init(key: "steps", name: "Steps", years: 0.6)]
        r.bests = stepsBest.map { ["steps": $0] } ?? [:]
        return r
    }

    func testASuggestionStopsAtTheWearersOwnBest() throws {
        let long = { (r: NoopAgesRecord) in
            AgesPlan.candidates(AgesData.factors(r), inputs: r.currentInputs!, weeks: 52).first?.to ?? 0
        }
        XCTAssertEqual(long(record(stepsBest: 7)), 7, accuracy: 1e-9)
        XCTAssertEqual(long(record(stepsBest: nil)), 6 + 0.15 * 52, accuracy: 1e-9, "no history, today's behaviour")
    }

    func testTheLeverIsFourWeeksOfTheBiggestChangeAndNoneAtTheirBest() throws {
        let lever = try XCTUnwrap(record(stepsBest: 9).biggestLever())
        XCTAssertEqual(lever.factor.key, "steps")
        XCTAssertEqual(lever.from, 6, accuracy: 1e-9)
        XCTAssertEqual(lever.to, 6.6, accuracy: 1e-9)
        XCTAssertGreaterThan(lever.years, 0.05)
        XCTAssertNil(record(stepsBest: 6).biggestLever(), "already at their best")
        XCTAssertNil(record(stepsBest: 5).biggestLever(), "past their best")
        var calibrating = record(stepsBest: 9)
        calibrating.bodyAge = nil
        XCTAssertNil(calibrating.biggestLever(), "no body age, no lever")
        XCTAssertNil(NoopAgesRecord().biggestLever())
    }

    /// A drinks-a-week answer from setup and a waist from the profile were given, not reached: neither is a best.
    func testOnlyMeasuredWeeksMakeABest() {
        func weeks(drinksLogged: Bool) -> [VitalityEngine.Inputs?] {
            (0..<52).map { _ in
                var i = VitalityEngine.Inputs(chronoAge: 40, waistToHeight: 0.52, alcoholGramsPerWeek: 140)
                i.confidence["alcohol"] = drinksLogged ? 1 : 0.5
                return i
            }
        }
        let given = NoopAgesRecord.bests(weeks(drinksLogged: false), keys: ["alcohol", "waist", "steps"], waistMeasured: false)
        XCTAssertEqual(given, [:])
        let measured = NoopAgesRecord.bests(weeks(drinksLogged: true), keys: ["alcohol", "waist", "steps"], waistMeasured: true)
        XCTAssertEqual(measured["alcohol"] ?? 0, 140, accuracy: 1e-9)
        XCTAssertEqual(measured["waist"] ?? 0, 0.52, accuracy: 1e-9)
        XCTAssertNil(measured["steps"])
    }
}

final class SveaProactiveBackgroundTaskTests: XCTestCase {
    func testLegacyEnabledBitCannotOverrideNeverOrMissingChoice() {
        XCTAssertFalse(SveaProactiveBackgroundTask.permitsBackground(enabled: true, proactive: nil, voice: "Plain"))
        XCTAssertFalse(SveaProactiveBackgroundTask.permitsBackground(enabled: true, proactive: "Never", voice: "Plain"))
    }

    func testVoiceOffPausesButDoesNotEraseAnExplicitChoice() {
        XCTAssertFalse(SveaProactiveBackgroundTask.permitsBackground(
            enabled: true, proactive: "When something changed", voice: "Off"))
        XCTAssertTrue(SveaProactiveBackgroundTask.permitsBackground(
            enabled: true, proactive: "When something changed", voice: "Plain"))
        XCTAssertTrue(SveaProactiveBackgroundTask.permitsBackground(
            enabled: true, proactive: "Freely", voice: "Quiet"))
    }

    func testBackgroundNeedsTheExplicitEnableBit() {
        XCTAssertFalse(SveaProactiveBackgroundTask.permitsBackground(
            enabled: false, proactive: "Freely", voice: "Plain"))
        XCTAssertFalse(SveaProactiveBackgroundTask.permitsBackground(
            enabled: true, proactive: "unexpected", voice: "Plain"))
    }
}
#endif
