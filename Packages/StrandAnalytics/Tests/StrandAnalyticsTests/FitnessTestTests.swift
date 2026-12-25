import XCTest
@testable import StrandAnalytics

final class FitnessTestTests: XCTestCase {
    private func row(_ test: FitnessTest, _ age: Int?, _ male: Bool?) -> FitnessTest.Reference? {
        if case .table(let r) = test.comparison(age: age, male: male) { return r }
        return nil
    }

    /// Dodds 2014, Table 2.
    func testGripAgainstTheStudy() {
        XCTAssertEqual(row(.grip, 35, true), .init(ages: 35...35, male: true, usual: 45...58))
        XCTAssertEqual(row(.grip, 60, false), .init(ages: 60...60, male: false, usual: 22...31))
        XCTAssertEqual(row(.grip, 90, true), .init(ages: 90...90, male: true, usual: 20...29))
        XCTAssertEqual(row(.grip, 33, true)?.ages, 35...35)
        XCTAssertEqual(row(.grip, 32, true)?.ages, 30...30)
        XCTAssertEqual(FitnessTest.grip.comparison(age: 17, male: true), .outsideAges(18...92))
        XCTAssertEqual(FitnessTest.grip.comparison(age: 93, male: false), .outsideAges(18...92))
    }

    /// Five-Times-Sit-to-Stand reference values, Tables 2 (women) and 3 (men).
    func testChairStandAgainstTheStudy() {
        XCTAssertEqual(row(.chairStand, 50, true), .init(ages: 50...54, male: true, usual: 7...12))
        XCTAssertEqual(row(.chairStand, 69, false), .init(ages: 65...69, male: false, usual: 9...15))
        XCTAssertEqual(row(.chairStand, 88, true), .init(ages: 85...89, male: true, usual: 10...18))
        XCTAssertEqual(row(.chairStand, 95, false), .init(ages: 90...100, male: false, usual: 12...21))
        XCTAssertEqual(FitnessTest.chairStand.comparison(age: 49, male: true), .outsideAges(50...100))
    }

    /// Seino 2014, Tables 5 (men) and 6 (women).
    func testBalanceAgainstTheStudy() {
        XCTAssertEqual(row(.balance, 65, true), .init(ages: 65...69, male: true, usual: 25...60))
        XCTAssertEqual(row(.balance, 74, false), .init(ages: 70...74, male: false, usual: 12...60))
        XCTAssertEqual(row(.balance, 84, false), .init(ages: 80...84, male: false, usual: 3...39))
        XCTAssertEqual(FitnessTest.balance.comparison(age: 64, male: true), .outsideAges(65...84))
        XCTAssertEqual(FitnessTest.balance.comparison(age: 85, male: true), .outsideAges(65...84))
    }

    func testDeadHangIsNeverCompared() {
        XCTAssertEqual(FitnessTest.deadHang.comparison(age: 40, male: true), .noTable)
    }

    func testNoAgeOrNoSexAsksForThem() {
        XCTAssertEqual(FitnessTest.grip.comparison(age: nil, male: true), .needsProfile)
        XCTAssertEqual(FitnessTest.grip.comparison(age: 40, male: nil), .needsProfile)
        XCTAssertEqual(FitnessTest.chairStand.comparison(age: 60, male: nil), .needsProfile)
        XCTAssertEqual(FitnessTest.balance.comparison(age: nil, male: true), .needsProfile)
    }

    func testStandingFollowsWhichWayIsBetter() {
        let grip = row(.grip, 35, true)!, chair = row(.chairStand, 60, true)!, balance = row(.balance, 82, false)!
        XCTAssertEqual(FitnessTest.grip.standing(60, in: grip), .better)
        XCTAssertEqual(FitnessTest.grip.standing(45, in: grip), .usual)
        XCTAssertEqual(FitnessTest.grip.standing(40, in: grip), .worse)
        XCTAssertEqual(FitnessTest.chairStand.standing(6.5, in: chair), .better)
        XCTAssertEqual(FitnessTest.chairStand.standing(20, in: chair), .worse)
        XCTAssertEqual(FitnessTest.balance.standing(45, in: balance), .better)
        XCTAssertEqual(FitnessTest.balance.standing(2.9, in: balance), .worse)
    }

    /// The tables are in whole units, so a result is read in whole units too.
    func testStandingReadsTheResultAsTheTableDoes() {
        let grip = row(.grip, 35, true)!, chair = row(.chairStand, 50, true)!
        XCTAssertEqual(FitnessTest.grip.standing(44.6, in: grip), .usual)
        XCTAssertEqual(FitnessTest.grip.standing(44.4, in: grip), .worse)
        XCTAssertEqual(FitnessTest.chairStand.standing(12.3, in: chair), .usual)
        XCTAssertEqual(FitnessTest.chairStand.standing(12.6, in: chair), .worse)
    }

    func testBest() {
        XCTAssertEqual(FitnessTest.grip.best([40, 44, 42]), 44)
        XCTAssertEqual(FitnessTest.chairStand.best([9.5, 8.1, 10]), 8.1)
        XCTAssertNil(FitnessTest.balance.best([]))
    }

    func testEveryTableRowIsInOrder() {
        for r in FitnessTest.gripRows { for c in [r.men, r.women] { XCTAssertLessThan(c.p25, c.p75, "\(r.age)") } }
        for r in FitnessTest.chairRows { for c in [r.men, r.women] { XCTAssertLessThan(c.fast, c.slow, "\(r.from)") } }
        for (a, b) in zip(FitnessTest.chairRows, FitnessTest.chairRows.dropFirst()) { XCTAssertEqual(a.to + 1, b.from) }
        for (a, b) in zip(FitnessTest.balanceRows, FitnessTest.balanceRows.dropFirst()) { XCTAssertEqual(a.to + 1, b.from) }
    }
}
