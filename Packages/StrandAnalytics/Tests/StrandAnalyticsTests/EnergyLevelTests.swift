import XCTest
@testable import StrandAnalytics

final class EnergyLevelTests: XCTestCase {
    private let wake = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ hours: Double) -> Date { wake.addingTimeInterval(hours * 3600) }

    /// A plain day: resting-ish heart rate every five minutes from wake to `until` hours, ordinary stress
    /// (Medium band, a little above the calm reference).
    private func input(until: Double = 12, charge: Double = 80, bpm: (Double) -> Double = { _ in 70 },
                       stress: Double? = 1.7, sessions: [EnergyLevel.Session] = [], naps: [EnergyLevel.Span] = [],
                       gaps: [ClosedRange<Double>] = [], bedtimeAt: Double? = 16) -> EnergyLevel.Input {
        let heart = stride(from: 0.0, to: until, by: 1.0 / 12).compactMap { h -> EnergyLevel.HeartPoint? in
            gaps.contains { $0.contains(h) } ? nil : EnergyLevel.HeartPoint(time: at(h), bpm: bpm(h))
        }
        let points = stride(from: 0.25, to: until, by: 0.5).map {
            EnergyLevel.StressPoint(time: at($0), level: stress, masked: false)
        }
        return EnergyLevel.Input(wake: wake, now: at(until), bedtime: bedtimeAt.map(at), morningCharge: charge,
                                 restingHR: 55, maxHR: 185, female: false, heart: heart,
                                 stress: points, sessions: sessions, naps: naps, caffeineLead: 8 * 3600)
    }

    func testStartsAtMorningChargeAndDrainsWithTimeAwake() {
        let day = EnergyLevel.day(input(bedtimeAt: nil))
        XCTAssertEqual(day.start, 80)
        XCTAssertEqual(day.runs.first?.first?.level, 80)
        XCTAssertLessThan(day.now, 80)
        // About the prototype's awake drain: 12 h of a quiet day costs well under 30.
        XCTAssertGreaterThan(80 - day.now, 10)
        XCTAssertLessThan(80 - day.now, 30)
        XCTAssertEqual(day.changes.first?.cause, .awake)
    }

    func testAwakeDrainEasesThroughTheDay() {
        let day = EnergyLevel.day(input(until: 16, bedtimeAt: nil))
        let line = day.runs[0]
        let firstHour = line[0].level - line[12].level
        let lastHour = line[line.count - 13].level - line[line.count - 1].level
        XCTAssertGreaterThan(firstHour, lastHour)
    }

    func testHardDayDrainsMoreThanRestDay() {
        let run = EnergyLevel.Session(start: at(3), end: at(4), sport: "Running")
        let hard = EnergyLevel.day(input(bpm: { $0 >= 3 && $0 < 4 ? 160 : 70 }, sessions: [run], bedtimeAt: nil))
        let rest = EnergyLevel.day(input(bedtimeAt: nil))
        XCTAssertLessThan(hard.now, rest.now - 15)
        let session = hard.changes.first { $0.cause == .session }
        XCTAssertEqual(session?.sport, "Running")
        XCTAssertLessThan(session?.amount ?? 0, -15)
        XCTAssertGreaterThan(session?.amount ?? -100, -45)
    }

    func testStressfulDayWithoutWorkoutStillDrops() {
        let calm = EnergyLevel.day(input(bedtimeAt: nil))
        let tense = EnergyLevel.day(input(stress: 2.6, bedtimeAt: nil))
        XCTAssertLessThan(tense.now, calm.now - 5)
        XCTAssertNotNil(tense.changes.first { $0.cause == .stress })
    }

    func testCalmStillnessRefills() {
        let calm = EnergyLevel.day(input(stress: 1.3, bedtimeAt: nil))
        XCTAssertGreaterThan(calm.changes.first { $0.cause == .rest }?.amount ?? 0, 0)
        // At the calm reference itself, too: the scale puts a still hour at the wearer's calm floor at 1.5.
        let floor = EnergyLevel.day(input(stress: 1.5, bedtimeAt: nil))
        XCTAssertGreaterThan(floor.changes.first { $0.cause == .rest }?.amount ?? 0, 0)
    }

    /// An ordinary still hour (Medium band) neither drains nor refills: time awake already pays for it. The model
    /// before 19 Dec drained from 1.0, so nearly every still minute of a real day cost twice.
    func testOrdinaryStillHourIsNeitherStressNorRest() {
        for level in [1.6, 1.8, 1.99] {
            let day = EnergyLevel.day(input(stress: level, bedtimeAt: nil))
            XCTAssertNil(day.changes.first { $0.cause == .stress || $0.cause == .rest }, "\(level)")
        }
    }

    /// The same synthetic days through the study's Python replay (model v2) give these levels after 12 h from 80.
    /// Keeps the two in step.
    func testMatchesTheStudyReplay() {
        XCTAssertEqual(EnergyLevel.day(input(bedtimeAt: nil)).now, 60.824, accuracy: 0.01)
        XCTAssertEqual(EnergyLevel.day(input(stress: 1.3, bedtimeAt: nil)).now, 96.824, accuracy: 0.01)
        XCTAssertEqual(EnergyLevel.day(input(stress: 2.6, bedtimeAt: nil)).now, 14.226, accuracy: 0.01)
        let run = EnergyLevel.Session(start: at(3), end: at(4), sport: "Running")
        XCTAssertEqual(EnergyLevel.day(input(bpm: { $0 >= 3 && $0 < 4 ? 160 : 70 }, sessions: [run], bedtimeAt: nil)).now,
                       17.366, accuracy: 0.01)
    }

    func testNapRaisesIt() {
        let nap = EnergyLevel.Span(start: at(6), end: at(6.5))
        let day = EnergyLevel.day(input(naps: [nap], bedtimeAt: nil))
        let line = day.runs.flatMap { $0 }
        let before = line.last { $0.time <= at(6) }!.level
        let after = line.first { $0.time >= at(6.5) }!.level
        XCTAssertGreaterThan(after, before + 2)
        XCTAssertEqual(day.changes.first { $0.cause == .nap }?.start, at(6))
    }

    func testStrapOffHoldsAndBreaksTheLine() {
        let day = EnergyLevel.day(input(gaps: [4...6], bedtimeAt: nil))
        XCTAssertEqual(day.runs.count, 2)
        XCTAssertEqual(day.runs[0].last!.level, day.runs[1].first!.level, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(day.runs[1].first!.time, at(6))
    }

    /// A14.2 (audit 2026-12-19): 70 at wake and no heart data for eight hours. The level holds, and the day
    /// says it is the value as of waking, not a current reading.
    func testAHeldLevelCarriesTheTimeOfTheLastReading() {
        let held = EnergyLevel.day(input(until: 8, charge: 70, gaps: [0...8], bedtimeAt: nil))
        XCTAssertEqual(held.now, 70)
        XCTAssertEqual(held.asOf, wake)
        // A strap off for the last two hours: as of the last measured step.
        let off = EnergyLevel.day(input(until: 8, gaps: [6...8], bedtimeAt: nil))
        XCTAssertEqual(off.asOf, off.runs.last?.last?.time)
        XCTAssertEqual(off.asOf.map { at(8).timeIntervalSince($0) } ?? 0, 2 * 3600, accuracy: 600)
        // Measured to now: current, no time shown.
        XCTAssertNil(EnergyLevel.day(input(until: 8, bedtimeAt: nil)).asOf)
    }

    func testClampedAndNeverReachesZero() {
        let all = EnergyLevel.day(input(until: 14, charge: 140, bpm: { _ in 150 }, bedtimeAt: nil))
        XCTAssertEqual(all.start, 100)
        XCTAssertGreaterThan(all.now, 0)
        XCTAssertLessThan(all.now, 15)
    }

    func testProjectionToBedtimeWithCutOffAndWindDown() {
        let day = EnergyLevel.day(input(until: 8, bedtimeAt: 16))
        XCTAssertEqual(day.projection.first?.level ?? -1, day.now, accuracy: 0.001)
        XCTAssertEqual(day.projection.last?.time, at(16))
        XCTAssertNotNil(day.atBedtime)
        XCTAssertLessThan(day.atBedtime!, day.now)
        XCTAssertEqual(day.caffeineCutoff, at(8))
        XCTAssertEqual(day.windDown, at(15))
    }

    /// A calm day refills now, but the way to bedtime never assumes more rest ahead: it only falls.
    func testProjectionNeverRisesOnACalmDay() {
        let day = EnergyLevel.day(input(until: 8, stress: 1.3, bedtimeAt: 16))
        XCTAssertGreaterThan(day.changes.first { $0.cause == .rest }?.amount ?? 0, 0)
        XCTAssertLessThan(day.atBedtime!, day.now)
    }

    func testNoProjectionAfterBedtime() {
        let day = EnergyLevel.day(input(until: 17, bedtimeAt: 16))
        XCTAssertTrue(day.projection.isEmpty)
        XCTAssertNil(day.atBedtime)
    }
}
