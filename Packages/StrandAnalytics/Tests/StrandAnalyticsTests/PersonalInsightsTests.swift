import XCTest
@testable import StrandAnalytics

/// The one effect engine, on synthetic days with carry-over (AR(1) noise), clustered habits, strain and
/// weekends. Every expected number is planted, so each test says what the engine must recover.
final class PersonalInsightsTests: XCTestCase {

    /// "2026-01-05" (a Monday) + n days.
    private func day(_ n: Int) -> String { CorrelationEngine.shiftDay("2026-01-05", by: n)! }
    private func isWeekend(_ n: Int) -> Bool { (n % 7) >= 5 }

    /// A habit that tends to repeat from one day to the next: yes with `p`, kept from yesterday with `stay`.
    private func habitDays(_ rng: inout SplitMix, days: Int, p: Double, stay: Double = 0.4) -> [Bool] {
        var out: [Bool] = []
        for n in 0..<days {
            if n > 0, rng.nextDouble() < stay { out.append(out[n - 1]) } else { out.append(rng.nextDouble() < p) }
        }
        return out
    }

    /// AR(1) noise with φ = 0.5 and step spread `sd`.
    private func noise(_ rng: inout SplitMix, days: Int, sd: Double) -> [Double] {
        var out: [Double] = [], last = 0.0
        for _ in 0..<days { last = 0.5 * last + sd * rng.nextGaussian(); out.append(last) }
        return out
    }

    private func input(_ name: String, _ yes: [Bool], first: Int = 0, count: Int? = nil,
                       adjustForStrain: Bool = true) -> InsightInput {
        let range = first..<(first + (count ?? yes.count - first))
        return InsightInput(name: name,
                            withDays: Set(range.filter { yes[$0] }.map(day)),
                            controlDays: Set(range.filter { !yes[$0] }.map(day)),
                            adjustForStrain: adjustForStrain)
    }

    // MARK: Planted effects

    /// Three habits with three different planted sizes on three outcomes, plus strain on Charge and weekends
    /// on deep sleep. Over 40 seeds: each planted effect is found in at least 36, and its interval holds the
    /// true size in at least 35 (95 % nominal). Pairs with nothing planted may pass: Benjamini–Hochberg
    /// controls the share of false findings among all findings, so that share must stay near q.
    func testRecoversSeveralDifferentPlantedEffects() {
        let planted: [(String, String, Double)] = [("Alcohol", "Charge", -8), ("Sauna", "HRV", 5),
                                                   ("Late meal", "Deep sleep", -15)]
        var found = [Int](repeating: 0, count: 3), covered = [Int](repeating: 0, count: 3), extra = 0
        for seed in 0..<40 {
            let report = plantedReport(seed: UInt64(seed))
            for (i, (habit, outcome, size)) in planted.enumerated() {
                guard let f = report.findings.first(where: { $0.input == habit && $0.outcome == outcome }) else { continue }
                found[i] += 1
                XCTAssertEqual(f.level, .clear, habit)
                if f.low <= size && size <= f.high { covered[i] += 1 }
            }
            extra += report.findings.filter { f in !planted.contains { $0.0 == f.input && $0.1 == f.outcome } }.count
        }
        let share = Double(extra) / Double(extra + found.reduce(0, +))
        print("planted found \(found), interval held it \(covered), false \(extra) of 240, false share \(share)")
        for i in 0..<3 {
            XCTAssertGreaterThanOrEqual(found[i], 36, planted[i].0)
            XCTAssertGreaterThanOrEqual(covered[i], 35, planted[i].0)
        }
        XCTAssertLessThanOrEqual(share, 0.12)
    }

    private func plantedReport(seed: UInt64) -> InsightReport {
        var rng = SplitMix(seed: seed)
        let n = 150
        let alcohol = habitDays(&rng, days: n, p: 0.35)
        let sauna = habitDays(&rng, days: n, p: 0.4)
        let lateMeal = habitDays(&rng, days: n, p: 0.45)
        let strain = (0..<n).map { _ in 8 + 8 * rng.nextDouble() }
        let charge = noise(&rng, days: n + 1, sd: 6), hrv = noise(&rng, days: n + 1, sd: 5)
        let deep = noise(&rng, days: n + 1, sd: 12)
        var chargeByDay: [String: Double] = [:], hrvByDay: [String: Double] = [:], deepByDay: [String: Double] = [:]
        var strainByDay: [String: Double] = [:]
        for w in 0...n {
            let h = w - 1   // the habit day this morning follows
            chargeByDay[day(w)] = 65 + charge[w] - 1.0 * (h >= 0 ? strain[h] - 12 : 0)
                + (h >= 0 && alcohol[h] ? -8 : 0)
            hrvByDay[day(w)] = 50 + hrv[w] + (h >= 0 && sauna[h] ? 5 : 0)
            deepByDay[day(w)] = 90 + deep[w] + (h >= 0 && lateMeal[h] ? -15 : 0) + (isWeekend(w) ? 6 : 0)
        }
        for h in 0..<n { strainByDay[day(h)] = strain[h] }
        return PersonalInsights.find(
            inputs: [input("Alcohol", alcohol), input("Sauna", sauna), input("Late meal", lateMeal)],
            outcomes: [InsightOutcome(name: "Charge", unit: "", byDay: chargeByDay, higherIsBetter: true),
                       InsightOutcome(name: "HRV", unit: "ms", byDay: hrvByDay, higherIsBetter: true),
                       InsightOutcome(name: "Deep sleep", unit: "min", byDay: deepByDay, higherIsBetter: true)],
            strainByDay: strainByDay)
    }

    func testEarlySignWithSevenToNineDaysAndProgressBelowIt() {
        var rng = SplitMix(seed: 11)
        let n = 18
        let yes = (0..<n).map { $0 % 4 < 2 }
        let e = noise(&rng, days: n + 1, sd: 2)
        var hrv: [String: Double] = [:]
        for w in 0...n { hrv[day(w)] = 50 + e[w] + (w > 0 && yes[w - 1] ? 12 : 0) }
        let outcome = InsightOutcome(name: "HRV", unit: "ms", byDay: hrv, higherIsBetter: true)

        let early = PersonalInsights.find(inputs: [input("Sauna", yes, count: 17)], outcomes: [outcome])
        XCTAssertEqual(early.findings.first?.level, .early)
        XCTAssertEqual(early.findings.first?.nWith, 8)
        XCTAssertTrue(early.findings.first!.sentence().hasPrefix("Early sign, on days with sauna, HRV the next morning"),
                      early.findings.first!.sentence())

        let thin = PersonalInsights.find(inputs: [input("Sauna", yes, count: 13)], outcomes: [outcome])
        XCTAssertTrue(thin.findings.isEmpty)
        XCTAssertEqual(thin.progress, [InsightProgress(input: "Sauna", nWith: 6, nWithout: 6)])
        XCTAssertEqual(thin.progress.first?.needWith, 1)
        XCTAssertEqual(thin.progress.first?.needWithout, 1)
    }

    // MARK: Null

    func testNoiseAloneShowsNothingAcrossManyTests() {
        var rng = SplitMix(seed: 42)
        let n = 180
        var outcomes: [InsightOutcome] = []
        for name in ["Charge", "HRV", "Deep sleep"] {
            let e = noise(&rng, days: n, sd: 8)
            outcomes.append(InsightOutcome(name: name, unit: "",
                                           byDay: Dictionary(uniqueKeysWithValues: (0..<n).map { (day($0), 60 + e[$0]) }),
                                           higherIsBetter: true))
        }
        let inputs = (0..<20).map { i in input("Habit \(i)", habitDays(&rng, days: n - 2, p: 0.4)) }
        let report = PersonalInsights.find(inputs: inputs, outcomes: outcomes)
        XCTAssertTrue(report.findings.isEmpty, "\(report.findings)")
    }

    /// Across 400 null runs (8 habits × 3 outcomes, 90 days, carry-over, habits that repeat from day to day),
    /// the share of runs that show anything must stay at or under the family's q of 0.10.
    func testFalseFindingRateStaysUnderQ() {
        var runsWithAny = 0
        let runs = 400
        for seed in 0..<runs {
            var rng = SplitMix(seed: UInt64(1000 + seed))
            let n = 90
            let outcomes = ["Charge", "HRV", "Deep sleep"].map { name -> InsightOutcome in
                let e = noise(&rng, days: n, sd: 8)
                return InsightOutcome(name: name, unit: "",
                                      byDay: Dictionary(uniqueKeysWithValues: (0..<n).map { (day($0), 60 + e[$0]) }),
                                      higherIsBetter: true)
            }
            let inputs = (0..<8).map { i in input("H\(i)", habitDays(&rng, days: n - 2, p: 0.4, stay: 0.6)) }
            if !PersonalInsights.find(inputs: inputs, outcomes: outcomes).findings.isEmpty { runsWithAny += 1 }
        }
        let rate = Double(runsWithAny) / Double(runs)
        print("null runs with any finding: \(runsWithAny) of \(runs)")
        XCTAssertLessThanOrEqual(rate, PersonalInsights.fdrQ)
    }

    // MARK: Confounded

    /// The habit falls on hard days; only strain lowers Charge. A plain with/without test flags it; the
    /// adjusted engine does not.
    func testStrainConfoundDisappearsAfterAdjustment() {
        var rng = SplitMix(seed: 5)
        let n = 160
        let strain = (0..<n).map { _ in 6 + 12 * rng.nextDouble() }
        let yes = strain.map { rng.nextDouble() < ($0 > 12 ? 0.8 : 0.15) }
        let e = noise(&rng, days: n + 1, sd: 4)
        var charge: [String: Double] = [:], strainByDay: [String: Double] = [:]
        for w in 0...n { charge[day(w)] = 70 + e[w] - (w > 0 ? 2.5 * (strain[w - 1] - 12) : 0) }
        for h in 0..<n { strainByDay[day(h)] = strain[h] }
        let outcome = InsightOutcome(name: "Charge", unit: "", byDay: charge, higherIsBetter: true)

        XCTAssertLessThan(rawWelchP(yes: yes, outcome: charge), 0.001, "the raw gap must be there to remove")
        let report = PersonalInsights.find(inputs: [input("Late beer", yes)], outcomes: [outcome],
                                           strainByDay: strainByDay)
        XCTAssertTrue(report.findings.isEmpty, "\(report.findings)")
    }

    /// The habit falls on Friday and Saturday evenings; weekend mornings are lower for everyone.
    func testWeekendConfoundDisappearsAfterAdjustment() {
        var rng = SplitMix(seed: 9)
        let n = 168
        let yes = (0..<n).map { h in rng.nextDouble() < ((h % 7 == 4 || h % 7 == 5) ? 0.85 : 0.1) }
        let e = noise(&rng, days: n + 1, sd: 4)
        var hrv: [String: Double] = [:]
        for w in 0...n { hrv[day(w)] = 55 + e[w] + (isWeekend(w) ? -8 : 0) }
        let outcome = InsightOutcome(name: "HRV", unit: "ms", byDay: hrv, higherIsBetter: true)

        XCTAssertLessThan(rawWelchP(yes: yes, outcome: hrv), 0.001)
        let report = PersonalInsights.find(inputs: [input("Night out", yes)], outcomes: [outcome])
        XCTAssertTrue(report.findings.isEmpty, "\(report.findings)")
    }

    /// Colds: 3 sick days every 15, with Charge 25 lower on each sick morning. Tea is taken on the evening a
    /// cold starts and on the sick days, rarely otherwise, and does nothing. Without the rule tea shows up;
    /// with sick days and the day after left out it does not.
    func testSickDaysLeftOutRemoveAFalseLink() {
        var rng = SplitMix(seed: 13)
        let n = 180
        let sick = (0..<(n + 1)).map { $0 % 15 >= 12 }   // mornings 12, 13, 14 of every 15
        let tea = (0..<n).map { h in sick[h] || sick[h + 1] || rng.nextDouble() < 0.1 }
        let e = noise(&rng, days: n + 1, sd: 4)
        var charge: [String: Double] = [:]
        for w in 0...n { charge[day(w)] = 65 + e[w] + (sick[w] ? -25 : 0) }
        let outcome = InsightOutcome(name: "Charge", unit: "", byDay: charge, higherIsBetter: true)

        let plain = PersonalInsights.find(inputs: [input("Tea", tea)], outcomes: [outcome])
        XCTAssertEqual(plain.findings.first?.input, "Tea", "the false link must be there to remove")
        var left = Set<String>()
        for w in 0...n where sick[w] { left.insert(day(w)); left.insert(day(w + 1)) }
        let ruled = PersonalInsights.find(inputs: [input("Tea", tea)], outcomes: [outcome], excludedDays: left)
        XCTAssertTrue(ruled.findings.isEmpty, "\(ruled.findings)")

        // The Sick outcome itself keeps its days.
        let sickOutcome = InsightOutcome(name: "Sick", unit: "%",
                                         byDay: Dictionary(uniqueKeysWithValues: (0...n).map { (day($0), sick[$0] ? 100.0 : 0) }),
                                         higherIsBetter: false, excludable: false)
        let rows = PersonalInsights.find(inputs: [input("Tea", tea)], outcomes: [sickOutcome], excludedDays: left)
        XCTAssertTrue(rows.progress.isEmpty, "Sick is measured on all its days, so tea is not short of days")
    }

    /// For a habit that is effort itself, strain is not corrected for, so its effect stays visible.
    func testEffortHabitIsNotAdjustedForStrain() {
        var rng = SplitMix(seed: 3)
        let n = 120
        let strain = (0..<n).map { _ in 6 + 12 * rng.nextDouble() }
        let hard = strain.map { $0 > 14 }
        let e = noise(&rng, days: n + 1, sd: 3)
        var charge: [String: Double] = [:], strainByDay: [String: Double] = [:]
        for w in 0...n { charge[day(w)] = 70 + e[w] - (w > 0 ? 2 * (strain[w - 1] - 12) : 0) }
        for h in 0..<n { strainByDay[day(h)] = strain[h] }
        let report = PersonalInsights.find(
            inputs: [input("Hard training day", hard, adjustForStrain: false)],
            outcomes: [InsightOutcome(name: "Charge", unit: "", byDay: charge, higherIsBetter: true)],
            strainByDay: strainByDay)
        XCTAssertEqual(report.findings.first?.input, "Hard training day")
        XCTAssertLessThan(report.findings.first?.delta ?? 0, 0)
    }

    // MARK: Dose and timing

    /// Drinks on about a third of 150 days, 1 to 5 each; Charge 3 lower per drink, on top of strain.
    private func doseFixture(seed: UInt64, perDrink: Double, jump: Double = 0)
        -> (dose: DoseInput, input: InsightInput, charge: InsightOutcome, strain: [String: Double]) {
        var rng = SplitMix(seed: seed)
        let n = 150
        let yes = habitDays(&rng, days: n, p: 0.35)
        let drinks = (0..<n).map { _ in Double(1 + Int(rng.nextDouble() * 5)) }
        let strain = (0..<n).map { _ in 8 + 8 * rng.nextDouble() }
        let e = noise(&rng, days: n + 1, sd: 5)
        var charge: [String: Double] = [:], amount: [String: Double] = [:], strainByDay: [String: Double] = [:]
        for w in 0...n {
            let h = w - 1
            charge[day(w)] = 65 + e[w] - (h >= 0 ? strain[h] - 12 : 0)
                + (h >= 0 && yes[h] ? jump + perDrink * drinks[h] : 0)
        }
        for h in 0..<n {
            strainByDay[day(h)] = strain[h]
            if yes[h] { amount[day(h)] = drinks[h] }
        }
        let noDays = Set((0..<n).filter { !yes[$0] }.map(day))
        return (DoseInput(name: "Alcohol", amountByDay: amount, unit: "drinks", noDays: noDays),
                input("Alcohol", yes),
                InsightOutcome(name: "Charge", unit: "", byDay: charge, higherIsBetter: true), strainByDay)
    }

    func testRecoversAPlantedDoseSlope() {
        var found = 0, covered = 0
        for seed in 0..<20 {
            let f = doseFixture(seed: UInt64(300 + seed), perDrink: -3)
            let report = PersonalInsights.find(inputs: [], outcomes: [f.charge], doses: [f.dose], strainByDay: f.strain)
            guard let s = report.slopes.first(where: { $0.kind == .dose }) else { continue }
            found += 1
            XCTAssertEqual(s.step, 1)
            XCTAssertFalse(s.isGood)
            if s.low <= -3 && -3 <= s.high { covered += 1 }
        }
        print("dose slope found \(found) of 20, interval held it \(covered)")
        XCTAssertGreaterThanOrEqual(found, 18)
        XCTAssertGreaterThanOrEqual(covered, 17)
        let one = PersonalInsights.find(inputs: [], outcomes: [doseFixture(seed: 300, perDrink: -3).charge],
                                        doses: [doseFixture(seed: 300, perDrink: -3).dose],
                                        strainByDay: doseFixture(seed: 300, perDrink: -3).strain)
        XCTAssertTrue(one.slopes.first!.sentence().hasPrefix("Each extra 1 drinks of alcohol: charge the next morning about"),
                      one.slopes.first!.sentence())
    }

    /// Any drink costs 10 points, whatever the amount: the yes/no test finds it, the dose test does not.
    func testAYesNoJumpIsNotADose() {
        let f = doseFixture(seed: 41, perDrink: 0, jump: -10)
        let report = PersonalInsights.find(inputs: [f.input], outcomes: [f.charge], doses: [f.dose], strainByDay: f.strain)
        XCTAssertEqual(report.findings.first?.input, "Alcohol")
        XCTAssertTrue(report.slopes.isEmpty, "\(report.slopes)")
    }

    func testTwoAmountsAreNotEnoughForADose() {
        let f = doseFixture(seed: 42, perDrink: -3)
        let two = DoseInput(name: "Alcohol", amountByDay: f.dose.amountByDay.mapValues { $0 > 2 ? 4 : 1 }, unit: "drinks")
        let report = PersonalInsights.find(inputs: [], outcomes: [f.charge], doses: [two], strainByDay: f.strain)
        XCTAssertTrue(report.slopes.isEmpty, "two amounts make a yes/no jump, not a dose")
        let flat = DoseInput(name: "Alcohol", amountByDay: f.dose.amountByDay.mapValues { _ in 2 }, unit: "drinks")
        XCTAssertTrue(PersonalInsights.find(inputs: [], outcomes: [f.charge], doses: [flat], strainByDay: f.strain).slopes.isEmpty)
    }

    /// Coffee on most days at 2 to 14 hours before bed; deep sleep 2 min higher per hour earlier, and the
    /// cup size (unrelated to time) costs 4 min per cup.
    func testRecoversAPlantedTimingSlope() {
        var found = 0, covered = 0
        for seed in 0..<20 {
            var rng = SplitMix(seed: UInt64(500 + seed))
            let n = 120
            let hours = (0..<n).map { _ in 2 + 12 * rng.nextDouble() }
            let cups = (0..<n).map { _ in Double(1 + Int(rng.nextDouble() * 3)) }
            let e = noise(&rng, days: n + 1, sd: 8)
            var deep: [String: Double] = [:], hoursByDay: [String: Double] = [:], cupsByDay: [String: Double] = [:]
            for w in 0...n { deep[day(w)] = 80 + e[w] + (w > 0 ? 2 * hours[w - 1] - 4 * cups[w - 1] : 0) }
            for h in 0..<n { hoursByDay[day(h)] = hours[h]; cupsByDay[day(h)] = cups[h] }
            let report = PersonalInsights.find(
                inputs: [], outcomes: [InsightOutcome(name: "Deep sleep", unit: "min", byDay: deep, higherIsBetter: true)],
                doses: [DoseInput(name: "Coffee", amountByDay: cupsByDay, unit: "", hoursBeforeBedByDay: hoursByDay)])
            guard let s = report.slopes.first(where: { $0.kind == .timing }) else { continue }
            found += 1
            XCTAssertEqual(s.stepUnit, "h")
            XCTAssertTrue(s.isGood)
            if s.low <= 2 && 2 <= s.high { covered += 1 }
        }
        print("timing slope found \(found) of 20, interval held it \(covered)")
        XCTAssertGreaterThanOrEqual(found, 18)
        XCTAssertGreaterThanOrEqual(covered, 17)
    }

    /// 300 null runs, 4 dosed habits × 2 outcomes: runs with any slope stay at or under q.
    func testSlopeFalseFindingRateStaysUnderQ() {
        var any = 0
        for seed in 0..<300 {
            var rng = SplitMix(seed: UInt64(7000 + seed))
            let n = 90
            let outcomes = ["Charge", "HRV"].map { name -> InsightOutcome in
                let e = noise(&rng, days: n, sd: 8)
                return InsightOutcome(name: name, unit: "",
                                      byDay: Dictionary(uniqueKeysWithValues: (0..<n).map { (day($0), 60 + e[$0]) }),
                                      higherIsBetter: true)
            }
            let doses = (0..<4).map { i -> DoseInput in
                let yes = habitDays(&rng, days: n - 2, p: 0.5, stay: 0.6)
                var amount: [String: Double] = [:], hours: [String: Double] = [:]
                for h in 0..<(n - 2) where yes[h] {
                    amount[day(h)] = Double(1 + Int(rng.nextDouble() * 4)); hours[day(h)] = 1 + 10 * rng.nextDouble()
                }
                return DoseInput(name: "D\(i)", amountByDay: amount, unit: "", hoursBeforeBedByDay: hours)
            }
            if !PersonalInsights.find(inputs: [], outcomes: outcomes, doses: doses).slopes.isEmpty { any += 1 }
        }
        print("null slope runs with any slope: \(any) of 300")
        XCTAssertLessThanOrEqual(Double(any) / 300, PersonalInsights.fdrQ)
    }

    // MARK: Honesty rules

    func testUnloggedDaysAreNotControls() {
        // Habit logged on 12 days, never a "no": there is nothing to compare with.
        let with = Set((0..<12).map(day))
        let outcome = InsightOutcome(name: "HRV", unit: "ms",
                                     byDay: Dictionary(uniqueKeysWithValues: (0..<80).map { (day($0), Double(50 + $0 % 3)) }),
                                     higherIsBetter: true)
        let report = PersonalInsights.find(inputs: [InsightInput(name: "Sauna", withDays: with, controlDays: [])],
                                           outcomes: [outcome])
        XCTAssertTrue(report.findings.isEmpty)
        XCTAssertEqual(report.progress.first?.needWithout, PersonalInsights.earlyPairs)
        // The yes days still count, so only the missing side is named (11: the first day has no day before).
        XCTAssertEqual(report.progress.first?.nWith, 11)
        XCTAssertEqual(report.progress.first?.needWith, 0)
    }

    func testSameDayIsNeverTested() {
        // The outcome moves only on the habit's own day key (a morning measured before the habit). The noise
        // here has no carry-over: with carry-over, a habit that tracks a one-off dip of that same morning can
        // still produce a next-morning link once that morning is adjusted for (a limit of the model).
        var rng = SplitMix(seed: 21)
        let n = 120
        let yes = habitDays(&rng, days: n, p: 0.5, stay: 0)
        let e = (0..<(n + 2)).map { _ in 2 * rng.nextGaussian() }
        var charge: [String: Double] = [:]
        for w in 0..<(n + 2) { charge[day(w)] = 60 + e[w] + (w < n && yes[w] ? -15 : 0) }
        let report = PersonalInsights.find(inputs: [input("Hard training day", yes)],
                                           outcomes: [InsightOutcome(name: "Charge", unit: "", byDay: charge, higherIsBetter: true)])
        XCTAssertTrue(report.findings.isEmpty, "\(report.findings)")
    }

    func testControlDaysNeverOverlapWithDays() {
        let input = InsightInput(name: "X", withDays: ["2026-01-01", "2026-01-02"], controlDays: ["2026-01-02", "2026-01-03"])
        XCTAssertEqual(input.controlDays, ["2026-01-03"])
    }

    func testAnInputIsNeverTestedAgainstItself() {
        let yes = (0..<60).map { $0 % 3 == 0 }
        let byDay = Dictionary(uniqueKeysWithValues: (0..<61).map { (day($0), $0 > 0 && yes[$0 - 1] ? 100.0 : 0) })
        let report = PersonalInsights.find(inputs: [input("Headache", yes)],
                                           outcomes: [InsightOutcome(name: "Headache", unit: "%", byDay: byDay, higherIsBetter: false)])
        XCTAssertTrue(report.findings.isEmpty)
    }

    func testAHabitOnlySeenOnWeekendsGivesNoResultNotACrash() {
        let yes = (0..<70).map { isWeekend($0 + 1) }
        let byDay = Dictionary(uniqueKeysWithValues: (0..<71).map { (day($0), 50.0 + Double($0 % 4)) })
        let report = PersonalInsights.find(inputs: [input("Brunch", yes)],
                                           outcomes: [InsightOutcome(name: "HRV", unit: "ms", byDay: byDay, higherIsBetter: true)])
        XCTAssertTrue(report.findings.isEmpty)
    }

    // MARK: Student t

    func testStudentTMatchesTables() {
        XCTAssertEqual(StudentT.twoSidedP(2.228, df: 10), 0.05, accuracy: 0.0005)
        XCTAssertEqual(StudentT.twoSidedP(2.0, df: 10), 0.0734, accuracy: 0.0005)
        XCTAssertEqual(StudentT.twoSidedP(1.96, df: 10_000), 0.05, accuracy: 0.0005)
        XCTAssertEqual(StudentT.quantile(twoSidedP: 0.05, df: 5), 2.571, accuracy: 0.001)
        XCTAssertEqual(StudentT.twoSidedP(0, df: 7), 1, accuracy: 1e-9)
    }

    func testDayNumbersAndWeekends() {
        XCTAssertEqual(DayNumber.of("1970-01-01"), 0)
        XCTAssertEqual(DayNumber.of("2026-01-05").map { DayNumber.of("2026-01-06")! - $0 }, 1)
        XCTAssertEqual(DayNumber.of("2024-03-01")! - DayNumber.of("2024-02-28")!, 2)
        XCTAssertFalse(DayNumber.isWeekend(DayNumber.of("2026-01-09")!))   // Friday
        XCTAssertTrue(DayNumber.isWeekend(DayNumber.of("2026-01-10")!))    // Saturday
        XCTAssertTrue(DayNumber.isWeekend(DayNumber.of("2026-01-11")!))    // Sunday
        XCTAssertFalse(DayNumber.isWeekend(DayNumber.of("2026-01-12")!))   // Monday
    }

    // MARK: Shaping

    func testBelowUsualSplitsAtTheMedian() {
        var water: [String: Double] = [:]
        for n in 0..<20 { water[day(n)] = Double(1000 + n * 100) }
        let split = PersonalInsights.belowUsual(water)!
        XCTAssertEqual(split.with.count, 10)
        XCTAssertEqual(split.control.count, 10)
        XCTAssertTrue(split.with.contains(day(0)))
        XCTAssertNil(PersonalInsights.belowUsual(Dictionary(uniqueKeysWithValues: (0..<5).map { (day($0), 1.0) })))
    }

    func testTopThird() {
        var strain: [String: Double] = [:]
        for n in 0..<30 { strain[day(n)] = Double(n) }
        let split = PersonalInsights.topThird(strain)!
        XCTAssertEqual(split.with.count, 10)
        XCTAssertEqual(split.control.count, 20)
        XCTAssertTrue(split.with.contains(day(29)))
    }

    func testLateBedtimeCountsAfterMidnightAsLate() {
        var bed: [String: Int] = [:]
        for n in 0..<20 { bed[day(n)] = 23 * 60 }      // usual 23:00
        bed[day(20)] = 30                               // 00:30, 90 min late
        bed[day(21)] = 23 * 60 + 30                     // 30 min late: not late enough
        bed[day(22)] = 22 * 60                          // early
        let split = PersonalInsights.lateBedtime(bed)!
        XCTAssertEqual(split.with, [day(20)])
        XCTAssertTrue(split.control.contains(day(21)))
        XCTAssertTrue(split.control.contains(day(22)))
    }

    func testLateLastMeal() {
        let bed = 1_800_000_000
        let split = PersonalInsights.lateLastMeal(
            lastMealTs: ["a": bed - 3600, "b": bed - 5 * 3600, "c": bed + 600, "d": bed - 13 * 3600],
            bedTs: ["a": bed, "b": bed, "c": bed, "d": bed])!
        XCTAssertEqual(split.with, ["a"])
        XCTAssertEqual(split.control, ["b"])
    }

    func testSentenceKeepsAcronymsAndGivesTheRange() {
        let f = PersonalInsight(input: "Alcohol", outcome: "HRV", unit: "ms", delta: -10.76, low: -16.2,
                                high: -5.1, meanWithout: 52.0, nWith: 12, nWithout: 40, cohensD: -0.8, adjustedP: 0.01,
                                level: .clear, higherIsBetter: true, tags: [])
        XCTAssertEqual(f.sentence(),
                       "On days with alcohol, HRV the next morning is about 11 ms lower (95% range -16 ms to -5.1 ms, "
                       + "adjusted for that morning, the day's strain and weekends where known; "
                       + "12 days with, 40 without; a link, not proof of cause).")
    }

    // MARK: Helpers

    /// Plain Welch p on next-morning values, what the old engines decided on.
    private func rawWelchP(yes: [Bool], outcome: [String: Double]) -> Double {
        var a: [Double] = [], b: [Double] = []
        for (h, y) in yes.enumerated() { if let v = outcome[day(h + 1)] { if y { a.append(v) } else { b.append(v) } } }
        func mv(_ v: [Double]) -> (Double, Double) {
            let m = v.reduce(0, +) / Double(v.count)
            return (m, v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count - 1))
        }
        let (m1, v1) = mv(a), (m2, v2) = mv(b)
        let s1 = v1 / Double(a.count), s2 = v2 / Double(b.count)
        let df = (s1 + s2) * (s1 + s2) / (s1 * s1 / Double(a.count - 1) + s2 * s2 / Double(b.count - 1))
        return StudentT.twoSidedP((m1 - m2) / (s1 + s2).squareRoot(), df: df)
    }
}

private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func nextDouble() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// Box–Muller.
    mutating func nextGaussian() -> Double {
        let u = max(nextDouble(), 1e-12), v = nextDouble()
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * v)
    }
}
