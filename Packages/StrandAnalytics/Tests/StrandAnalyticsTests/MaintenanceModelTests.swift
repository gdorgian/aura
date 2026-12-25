import Foundation
import XCTest
@testable import StrandAnalytics

/// Maintenance from the start (strap or profile) and the scale (intake against the weight trend).
///
/// The method must track a varying input, not match one number: three different true burns are injected
/// through water noise, missed logs and a water spike, and each must come back.
final class MaintenanceModelTests: XCTestCase {
    private let profile = UserProfile(weightKg: 80, heightCm: 180, age: 35, sex: "male")
    private let today = "2026-03-01"

    /// A seeded generator, so a noisy history is the same on every run.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return state
        }
    }

    private func key(_ daysBack: Int) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let end = cal.date(from: DateComponents(year: 2026, month: 3, day: 1))!
        let d = cal.date(byAdding: .day, value: -daysBack, to: end)!
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// `days` of history ending yesterday: someone burning `burn` a day, eating `eat`, logging about
    /// `logShare` of days, weighing in every other day with ±`water` kg of water noise.
    private func history(burn: Double, eat: Double, days: Int, logShare: Double = 0.8, water: Double = 0.6,
                         strap: Double? = nil, seed: UInt64 = 7) -> (days: [MaintenanceModel.Day], weighIns: [(day: String, kg: Double)]) {
        var rng = Seeded(state: seed)
        let rho = MaintenanceModel.kcalPerKg(weightKg: 80, bodyFatPercent: nil, profile: profile)
        var out: [MaintenanceModel.Day] = []
        var weighIns: [(day: String, kg: Double)] = []
        for back in stride(from: days, through: 1, by: -1) {
            let elapsed = Double(days - back)
            let eaten = eat + Double.random(in: -300...300, using: &rng)
            let logged = Double.random(in: 0...1, using: &rng) < logShare
            out.append(.init(day: key(back), intakeKcal: logged ? eaten : nil, burnKcal: strap, wornShare: strap == nil ? nil : 1))
            if back % 2 == 0 {
                let trueKg = 80 + (eat - burn) * elapsed / rho
                weighIns.append((key(back), trueKg + Double.random(in: -water...water, using: &rng)))
            }
        }
        return (out, weighIns)
    }

    func testRecoversDifferentBurnsThroughNoise() {
        for (burn, eat) in [(1_900.0, 1_600.0), (2_500.0, 2_500.0), (3_100.0, 3_500.0)] {
            let h = history(burn: burn, eat: eat, days: 56)
            let e = MaintenanceModel.estimate(days: h.days, weighIns: h.weighIns, bodyFatPercent: nil, profile: profile, today: today)!
            XCTAssertEqual(e.scaleKcal!, burn, accuracy: burn * 0.08, "burn \(burn)")
            XCTAssertNotEqual(e.stage, .starting)
        }
    }

    func testMovesFromStartToScaleAsDataGrows() {
        // A profile start far from the truth: the figure should leave it as weeks pass.
        let early = history(burn: 3_000, eat: 2_600, days: 16)
        let late = history(burn: 3_000, eat: 2_600, days: 56)
        let a = MaintenanceModel.estimate(days: early.days, weighIns: early.weighIns, bodyFatPercent: nil, profile: profile, today: today)!
        let b = MaintenanceModel.estimate(days: late.days, weighIns: late.weighIns, bodyFatPercent: nil, profile: profile, today: today)!
        XCTAssertGreaterThan(a.startShare, b.startShare)
        XCTAssertGreaterThan(a.errorKcal, b.errorKcal)
        XCTAssertLessThan(abs(b.kcal - 3_000), abs(a.kcal - 3_000))
        XCTAssertEqual(b.stage, .measured)
    }

    func testNoDataStartsFromTheProfile() {
        let e = MaintenanceModel.estimate(days: [], weighIns: [], bodyFatPercent: nil, profile: profile, today: today)!
        XCTAssertEqual(e.stage, .starting)
        XCTAssertEqual(e.start, .profile)
        XCTAssertNil(e.scaleKcal)
        XCTAssertEqual(e.kcal, Calories.bmrKcalPerDay(profile: profile)! * 1.4, accuracy: 0.5)
    }

    func testStrapOnlyStartsFromTheStrap() {
        let days = (1...10).map { MaintenanceModel.Day(day: key($0), burnKcal: 2_750, wornShare: 0.99) }
        let e = MaintenanceModel.estimate(days: days, weighIns: [], bodyFatPercent: nil, profile: profile, today: today)!
        XCTAssertEqual(e.start, .strap)
        XCTAssertEqual(e.kcal, 2_750, accuracy: 0.5)
    }

    func testHalfWornDaysDoNotSetTheStart() {
        let days = (1...10).map { MaintenanceModel.Day(day: key($0), burnKcal: 1_400, wornShare: 0.5) }
        let e = MaintenanceModel.estimate(days: days, weighIns: [], bodyFatPercent: nil, profile: profile, today: today)!
        XCTAssertEqual(e.start, .profile)
    }

    func testWaterSpikeDoesNotBecomeABurn() {
        var h = history(burn: 2_500, eat: 2_500, days: 56, water: 0.3)
        let calm = MaintenanceModel.estimate(days: h.days, weighIns: h.weighIns, bodyFatPercent: nil, profile: profile, today: today)!
        h.weighIns.append((key(3), 84.5))     // a salty weekend
        let spiked = MaintenanceModel.estimate(days: h.days, weighIns: h.weighIns, bodyFatPercent: nil, profile: profile, today: today)!
        XCTAssertEqual(spiked.scaleKcal!, calm.scaleKcal!, accuracy: 60)
    }

    func testStrapAndScaleBothShownWhenTheyDisagree() {
        let h = history(burn: 2_400, eat: 2_400, days: 56, strap: 2_800)
        let e = MaintenanceModel.estimate(days: h.days, weighIns: h.weighIns, bodyFatPercent: nil, profile: profile, today: today)!
        XCTAssertEqual(e.start, .strap)
        XCTAssertEqual(e.wearableKcal!, 2_800, accuracy: 0.5)
        XCTAssertEqual(e.wearableRatio!, 2_400 / 2_800, accuracy: 0.08)
    }

    func testLeanerBodiesStoreLessEnergyPerKilo() {
        let lean = MaintenanceModel.kcalPerKg(weightKg: 80, bodyFatPercent: 10, profile: profile)
        let heavy = MaintenanceModel.kcalPerKg(weightKg: 80, bodyFatPercent: 40, profile: profile)
        XCTAssertLessThan(lean, heavy)
        XCTAssertTrue((4_000...7_500).contains(lean))
        XCTAssertTrue((7_000...9_440).contains(heavy))
    }

    func testNonbinaryProfileWorks() {
        let p = UserProfile(weightKg: 70, heightCm: 172, age: 29, sex: "nonbinary")
        XCTAssertNotNil(MaintenanceModel.estimate(days: [], weighIns: [], bodyFatPercent: nil, profile: p, today: today))
        let rho = MaintenanceModel.kcalPerKg(weightKg: 70, bodyFatPercent: nil, profile: p)
        XCTAssertTrue(rho.isFinite && rho > 0)
    }

    func testTodayIsLeftOut() {
        let days = [MaintenanceModel.Day(day: today, burnKcal: 9_000, wornShare: 1)] +
            (1...6).map { MaintenanceModel.Day(day: key($0), burnKcal: 2_500, wornShare: 1) }
        let e = MaintenanceModel.estimate(days: days, weighIns: [], bodyFatPercent: nil, profile: profile, today: today)!
        XCTAssertEqual(e.kcal, 2_500, accuracy: 0.5)
    }
}
