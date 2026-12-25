import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// The day's energy inside sessions the wearer owns (`Calories.estimateDayEnergy(workoutSpans:)`): the bout's
/// gate inside a span, the session's own net calories when the strap barely saw it, and the net figure a
/// session's gross calories give (`Calories.netWorkoutKcal`).
final class WorkoutSpanEnergyTests: XCTestCase {

    private let profile = UserProfile(weightKg: 80, heightCm: 180, age: 35, sex: "male")
    private let rest = 55.0, maxHR = 185.0

    private func block(bpm: Int, from start: Int, seconds: Int, every step: Int = 1) -> [HRSample] {
        stride(from: start, to: start + seconds, by: step).map { HRSample(ts: $0, bpm: bpm) }
    }

    private func energy(_ hr: [HRSample], _ spans: [Calories.WorkoutSpan] = []) -> Calories.DayEnergyEstimate {
        Calories.estimateDayEnergy(hr, profile: profile, hrmax: maxHR, restingHR: rest, workoutSpans: spans)
    }

    private func span(_ start: Int, _ end: Int, kcal: Double? = nil, gross: Bool = true) -> Calories.WorkoutSpan {
        .init(start: start, end: end, kcal: kcal, kcalIsGross: gross)
    }

    /// A session heart rate one beat above the session gate (114 bpm at 0.44), under the day's 50 % gate outside
    /// sessions. Read from the constant, so the tests hold when it moves.
    private var fortyPercent: Int {
        Int((rest + Calories.activeHRRFraction * (maxHR - rest)).rounded(.up)) + 1
    }

    /// A day of 4 h resting, a 60 min session at 40 % reserve, 4 h resting.
    private var sessionDay: (hr: [HRSample], start: Int, end: Int) {
        let start = 4 * 3_600, end = start + 3_600
        return (block(bpm: 60, from: 0, seconds: start)
                + block(bpm: fortyPercent, from: start, seconds: 3_600)
                + block(bpm: 60, from: end, seconds: 4 * 3_600), start, end)
    }

    // 1. No spans: the same output as before, to the bit.
    func testNoSpansIsBitIdentical() {
        let fixtures: [[HRSample]] = [
            block(bpm: 55, from: 0, seconds: 86_400),
            block(bpm: 130, from: 0, seconds: 600),
            block(bpm: 130, from: 0, seconds: 600, every: 30),
            [HRSample(ts: 0, bpm: 130), HRSample(ts: 3_600, bpm: 130)],
            sessionDay.hr,
        ]
        for hr in fixtures {
            let before = Calories.estimateDayEnergy(hr, profile: profile, hrmax: maxHR, restingHR: rest)
            XCTAssertEqual(energy(hr, []), before)
        }
    }

    // 2. A 60 min span at 40 % reserve moves the day by the bout's own net figure; without the span, nothing.
    func testSpanAtFortyPercentAddsTheBoutsNetFigure() {
        let day = sessionDay
        let session = Array(day.hr.filter { $0.ts >= day.start && $0.ts < day.end })
        let gross = Calories.estimateBoutCalories(session, profile: profile, hrmax: maxHR, restingHR: rest).0
        let net = Calories.netWorkoutKcal(grossKcal: gross, seconds: 3_600, profile: profile)
        XCTAssertGreaterThan(net, 100)

        XCTAssertEqual(energy(day.hr).activeKcal, 0, accuracy: 1e-9, "40 % reserve is under the day's gate")
        let withSpan = energy(day.hr, [span(day.start, day.end)])
        XCTAssertEqual(withSpan.activeKcal, net, accuracy: 1.0)
        XCTAssertEqual(withSpan.restingKcal, energy(day.hr).restingKcal, accuracy: 1e-9)
        XCTAssertEqual(withSpan.observedSeconds, energy(day.hr).observedSeconds, accuracy: 1e-9)
    }

    // 2b. The session's own figure and the day use one gate: just under it neither counts the hour as exercise,
    // at it both do, and the day's movement equals the session's net figure.
    func testSessionFigureAndDayShareTheGate() {
        let gate = rest + Calories.activeHRRFraction * (maxHR - rest)
        XCTAssertLessThan(Calories.activeHRRFraction, Calories.dayActiveHRRFraction)
        for (bpm, counts) in [(Int(gate.rounded(.up)) - 1, false), (Int(gate.rounded(.up)), true)] {
            let hour = block(bpm: bpm, from: 0, seconds: 3_600)
            let gross = Calories.estimateBoutCalories(hour, profile: profile, hrmax: maxHR, restingHR: rest).0
            let net = Calories.netWorkoutKcal(grossKcal: gross, seconds: 3_600, profile: profile)
            let day = energy(hour, [span(0, 3_600)]).activeKcal
            XCTAssertEqual(net > 1, counts, "bpm \(bpm)")
            XCTAssertEqual(day, net, accuracy: 1.0, "bpm \(bpm)")
        }
    }

    // 3a. Overlapping spans count each second once.
    func testOverlappingSpansCountOnce() {
        let day = sessionDay
        let one = energy(day.hr, [span(day.start, day.end)])
        let overlapping = energy(day.hr, [span(day.start + 1_200, day.end),
                                          span(day.start, day.start + 2_400),
                                          span(day.start + 600, day.start + 1_800)])
        XCTAssertEqual(overlapping.activeKcal, one.activeKcal, accuracy: 1e-9)
    }

    // 3b. A span crossing midnight counts only its part inside the day, calories in proportion.
    func testSpanCrossingTheDayBoundaryIsSplit() {
        let crossing = span(-1_800, 1_800, kcal: 400)
        let inside = crossing.clipped(to: 0, 86_400)
        XCTAssertEqual(inside, span(0, 1_800, kcal: 200))
        XCTAssertNil(crossing.clipped(to: 1_800, 86_400))
        XCTAssertEqual(span(10, 20, kcal: 5).clipped(to: 0, 86_400), span(10, 20, kcal: 5))

        // Movement: only the readings inside the day count, and they count at the bout's gate. Without calories,
        // so each span's floor does not differ by its length.
        let hr = block(bpm: fortyPercent, from: 0, seconds: 1_800) + block(bpm: 60, from: 1_800, seconds: 3_600)
        let clipped = energy(hr, [span(-1_800, 1_800).clipped(to: 0, 86_400)!])
        let whole = energy(hr, [span(-1_800, 1_800)])
        XCTAssertGreaterThan(clipped.activeKcal, 0)
        XCTAssertEqual(clipped.activeKcal, whole.activeKcal, accuracy: 1e-9)
    }

    // 3c. The calendar-day path clips a session crossing midnight to the day it scores: an unseen session of
    // 2 h, half of it after midnight, adds half its net calories to the day.
    func testAnalyzeDayClipsSpansToTheDay() throws {
        let midnight = 1_767_398_400   // 2026-01-03T00:00:00Z, the end of UTC day 2026-01-02
        let hr = block(bpm: 60, from: midnight - 6 * 3_600, seconds: 5 * 3_600)   // off the wrist from 23:00
        let crossing = span(midnight - 3_600, midnight + 3_600, kcal: 600, gross: false)
        let plain = try XCTUnwrap(AnalyticsEngine.analyzeDay(
            day: "2026-01-02", dayHr: hr, profile: profile).daily.activeKcalEst)
        let withSpan = try XCTUnwrap(AnalyticsEngine.analyzeDay(
            day: "2026-01-02", dayHr: hr, energySpans: [crossing], profile: profile).daily.activeKcalEst)
        XCTAssertEqual(withSpan - plain, 300, accuracy: 1e-6)
    }

    // 4. Seconds outside every span are scored as before.
    func testSecondsOutsideSpansAreUnchanged() {
        // A hard hour (above the day's gate) at 06:00, and a quiet session span at 12:00 with no calories.
        let hr = block(bpm: 60, from: 0, seconds: 6 * 3_600)
            + block(bpm: 140, from: 6 * 3_600, seconds: 3_600)
            + block(bpm: 60, from: 7 * 3_600, seconds: 6 * 3_600)
        let before = energy(hr)
        let after = energy(hr, [span(12 * 3_600, 13 * 3_600)])
        XCTAssertGreaterThan(before.activeKcal, 100)
        XCTAssertEqual(after.activeKcal, before.activeKcal)
        XCTAssertEqual(after.restingKcal, before.restingKcal)
    }

    // 5a. A session the strap did not see: its typed gross calories reach the day as net.
    func testUnseenSessionAddsTypedGrossAsNet() {
        // Strap worn before and after an hour off the wrist.
        let hr = block(bpm: 60, from: 0, seconds: 3_600) + block(bpm: 60, from: 7_200, seconds: 3_600)
        let without = energy(hr)
        let typed = energy(hr, [span(3_600, 7_200, kcal: 400, gross: true)])
        let net = Calories.netWorkoutKcal(grossKcal: 400, seconds: 3_600, profile: profile)
        XCTAssertEqual(typed.activeKcal - without.activeKcal, net, accuracy: 1e-9)
        XCTAssertLessThan(net, 400)
        XCTAssertEqual(typed.restingKcal, without.restingKcal, accuracy: 1e-9, "resting is not paid twice")
    }

    // 5b. A figure imported from Health is already active energy: added as is.
    func testUnseenSessionAddsHealthValueAsIs() {
        let hr = block(bpm: 60, from: 0, seconds: 3_600) + block(bpm: 60, from: 7_200, seconds: 3_600)
        let imported = energy(hr, [span(3_600, 7_200, kcal: 250, gross: false)])
        XCTAssertEqual(imported.activeKcal - energy(hr).activeKcal, 250, accuracy: 1e-9)
    }

    // 5c. A seen session: the larger of the strap's figure and the session's own net figure, counted once.
    func testSeenSessionCountsTheLargerFigureOnce() {
        let day = sessionDay
        let strapOnly = energy(day.hr, [span(day.start, day.end)])
        let net = Calories.netWorkoutKcal(grossKcal: 1_500, seconds: 3_600, profile: profile)
        XCTAssertGreaterThan(net, strapOnly.activeKcal)
        let typed = energy(day.hr, [span(day.start, day.end, kcal: 1_500)])
        XCTAssertEqual(typed.activeKcal, net, accuracy: 1e-9)
        // A figure below what the strap found adds nothing.
        let small = energy(day.hr, [span(day.start, day.end, kcal: 10, gross: false)])
        XCTAssertEqual(small.activeKcal, strapOnly.activeKcal, accuracy: 1e-9)
    }

    // 5d. Under half covered: the session's net figure, with the heart rate's own share inside it counted once.
    func testPartlySeenSessionCountsTheLargerFigureOnce() {
        // 1 000 s of a 3 600 s session at 130 bpm, the rest off the wrist.
        let hr = block(bpm: 60, from: 0, seconds: 3_600) + block(bpm: 130, from: 3_600, seconds: 1_000)
            + block(bpm: 60, from: 7_200, seconds: 3_600)
        let strapOnly = energy(hr, [span(3_600, 7_200)])
        let hrInSpan = strapOnly.activeKcal - energy(hr.filter { $0.ts < 3_600 || $0.ts >= 7_200 }).activeKcal
        XCTAssertGreaterThan(hrInSpan, 0)
        let net = Calories.netWorkoutKcal(grossKcal: 900, seconds: 3_600, profile: profile)
        XCTAssertGreaterThan(net, hrInSpan)
        let typed = energy(hr, [span(3_600, 7_200, kcal: 900)])
        XCTAssertEqual(typed.activeKcal - strapOnly.activeKcal, net - hrInSpan, accuracy: 1e-6)
        // A typed figure below what the heart rate found adds nothing.
        let small = energy(hr, [span(3_600, 7_200, kcal: 10, gross: false)])
        XCTAssertEqual(small.activeKcal, strapOnly.activeKcal, accuracy: 1e-9)
    }

    // 5e. No value, no addition.
    func testSessionWithoutCaloriesAddsNothingWhenUnseen() {
        let hr = block(bpm: 60, from: 0, seconds: 3_600) + block(bpm: 60, from: 7_200, seconds: 3_600)
        XCTAssertEqual(energy(hr, [span(3_600, 7_200)]), energy(hr))
    }

    // 7. Strength sessions: a MET floor of (MET − 1) × weight × hours above resting.
    private let lifter = UserProfile(weightKg: 70, heightCm: 175, age: 30, sex: "male")

    private func lifterEnergy(_ hr: [HRSample], _ spans: [Calories.WorkoutSpan] = []) -> Calories.DayEnergyEstimate {
        Calories.estimateDayEnergy(hr, profile: lifter, hrmax: maxHR, restingHR: rest, workoutSpans: spans)
    }

    /// 2 h resting, a 60 min session at `bpm`, 2 h resting, all at 1 Hz: the strap sees the whole session.
    private func liftDay(bpm: Int) -> [HRSample] {
        block(bpm: 60, from: 0, seconds: 7_200) + block(bpm: bpm, from: 7_200, seconds: 3_600)
            + block(bpm: 60, from: 10_800, seconds: 7_200)
    }

    func testSessionMET() {
        XCTAssertEqual(Calories.sessionMET(sport: "Strength Training"), 5.0)
        XCTAssertEqual(Calories.sessionMET(sport: "TraditionalStrengthTraining"), 5.0)
        XCTAssertEqual(Calories.sessionMET(sport: "Weightlifting"), 5.0)
        XCTAssertEqual(Calories.sessionMET(sport: "Vigorous weight lifting"), 6.0)
        XCTAssertNil(Calories.sessionMET(sport: "Running"))
        XCTAssertNil(Calories.sessionMET(sport: "Yoga"))
    }

    // 7a. A weight hour under the gate, fully seen: the day rises by (5 − 1) × 70 × 1 = 280 kcal.
    func testWeightSessionUnderTheGateAddsTheMETFloor() {
        let hr = liftDay(bpm: 90)
        XCTAssertLessThan(90.0, rest + Calories.activeHRRFraction * (maxHR - rest))
        let plain = lifterEnergy(hr)
        let quietSpan = lifterEnergy(hr, [span(7_200, 10_800)])
        XCTAssertEqual(quietSpan, plain, "a span without a floor and under the gate adds nothing")
        let lifted = lifterEnergy(hr, [.init(start: 7_200, end: 10_800, kcal: nil, kcalIsGross: true, met: 5.0)])
        XCTAssertEqual(lifted.activeKcal - plain.activeKcal, 280, accuracy: 1e-9)
        XCTAssertEqual(lifted.restingKcal, plain.restingKcal, accuracy: 1e-9)
    }

    // 7b. The bug as logged: a recorded weight session whose own gross figure is resting energy only (HR under
    // the gate), not typed. Its net is 0, so the MET floor carries it.
    func testRecordedWeightSessionWithRestingOnlyFigureStillAddsTheFloor() {
        let hr = liftDay(bpm: 90)
        let session = hr.filter { $0.ts >= 7_200 && $0.ts < 10_800 }
        let gross = Calories.estimateBoutCalories(session, profile: lifter, hrmax: maxHR, restingHR: rest).0
        XCTAssertEqual(Calories.netWorkoutKcal(grossKcal: gross, seconds: 3_600, profile: lifter), 0, accuracy: 1e-6)
        let lifted = lifterEnergy(hr, [.init(start: 7_200, end: 10_800, kcal: gross, kcalIsGross: true, met: 5.0)])
        XCTAssertEqual(lifted.activeKcal - lifterEnergy(hr).activeKcal, 280, accuracy: 1e-6)
    }

    // 7c. A hard session whose heart rate already counts more than the floor: unchanged.
    func testHardSessionAboveTheFloorIsUnchanged() {
        let hr = liftDay(bpm: 150)
        let strapOnly = lifterEnergy(hr, [span(7_200, 10_800)])
        XCTAssertGreaterThan(strapOnly.activeKcal, 280)
        let lifted = lifterEnergy(hr, [.init(start: 7_200, end: 10_800, kcal: nil, kcalIsGross: true, met: 5.0)])
        XCTAssertEqual(lifted, strapOnly)
    }

    // 7d. Typed calories win over MET: the app sends no MET with a typed figure, so the typed net stands,
    // even below the MET floor.
    func testTypedCaloriesWinOverMET() {
        let hr = liftDay(bpm: 90)
        let plain = lifterEnergy(hr)
        let typed = lifterEnergy(hr, [span(7_200, 10_800, kcal: 120, gross: false)])
        XCTAssertEqual(typed.activeKcal - plain.activeKcal, 120, accuracy: 1e-9)
        let typedHigh = lifterEnergy(hr, [span(7_200, 10_800, kcal: 450, gross: false)])
        XCTAssertEqual(typedHigh.activeKcal - plain.activeKcal, 450, accuracy: 1e-9)
    }

    // 7e. Days without sessions: identical to the call without spans, MET or not.
    func testNoSessionsIsIdenticalWithMET() {
        for bpm in [90, 150] {
            let hr = liftDay(bpm: bpm)
            XCTAssertEqual(lifterEnergy(hr, []),
                           Calories.estimateDayEnergy(hr, profile: lifter, hrmax: maxHR, restingHR: rest))
        }
    }

    // 7f. A MET span split at midnight keeps its MET: each half floors in proportion to its own hours.
    func testClippedSpanKeepsMET() {
        let s = Calories.WorkoutSpan(start: -1_800, end: 1_800, kcal: nil, kcalIsGross: true, met: 5.0)
        XCTAssertEqual(s.clipped(to: 0, 86_400)?.met, 5.0)
    }

    // 6. Health write value: gross less resting over the duration, never below 0.
    func testNetWorkoutKcal() {
        let restPerS = Calories.restingKcalPerS(Calories.resolveCoeffs("male"), weightKg: 80, heightCm: 180, age: 35)
        XCTAssertEqual(Calories.netWorkoutKcal(grossKcal: 500, seconds: 3_600, profile: profile),
                       500 - restPerS * 3_600, accuracy: 1e-9)
        XCTAssertEqual(Calories.netWorkoutKcal(grossKcal: 10, seconds: 3_600, profile: profile), 0)
        // A bout spent all under the bout's gate is resting energy only, so its net is 0, on a blank profile too.
        for person in [profile, UserProfile()] {
            let quiet = block(bpm: 60, from: 0, seconds: 3_600)
            let gross = Calories.estimateBoutCalories(quiet, profile: person, hrmax: maxHR, restingHR: rest).0
            XCTAssertGreaterThan(gross, 0)
            XCTAssertEqual(Calories.netWorkoutKcal(grossKcal: gross, seconds: 3_600, profile: person), 0,
                           accuracy: 1e-6)
        }
    }
}
