import XCTest
@testable import StrandAnalytics

final class InsightCautionTests: XCTestCase {
    /// "2026-01-05" (a Monday) + n days.
    private func day(_ n: Int) -> String { CorrelationEngine.shiftDay("2026-01-05", by: n)! }
    private func input(with: [Int], without: [Int]) -> InsightInput {
        InsightInput(name: "Alcohol", withDays: Set(with.map(day)), controlDays: Set(without.map(day)))
    }

    func testManyCopiedDaysAreWeak() {
        let mixed = input(with: (0..<60).filter { $0 % 3 == 0 }, without: (0..<60).filter { $0 % 3 != 0 })
        XCTAssertNil(InsightCaution.of(mixed, copied: []))
        XCTAssertNil(InsightCaution.of(mixed, copied: Set([0, 3, 6].map(day))), "3 of 20")
        XCTAssertEqual(InsightCaution.of(mixed, copied: Set((0..<30).filter { $0 % 3 == 0 }.map(day))), .copied, "10 of 20 with")
        XCTAssertEqual(InsightCaution.of(mixed, copied: Set((0..<30).filter { $0 % 3 != 0 }.map(day))), .copied, "20 of 40 without")
    }

    func testAHabitOnlyOnWeekendsIsWeak() {
        let weekends = (0..<70).filter { $0 % 7 >= 5 }, weekdays = (0..<70).filter { $0 % 7 < 5 }
        XCTAssertEqual(InsightCaution.of(input(with: weekends, without: weekdays), copied: []), .weekdays)
        // Friday and Saturday evenings, the same thing.
        XCTAssertEqual(InsightCaution.of(input(with: (0..<70).filter { [4, 5].contains($0 % 7) },
                                               without: (0..<70).filter { ![4, 5].contains($0 % 7) }), copied: []), .weekdays)
        // Weekends with it against other weekends without: a fair comparison.
        XCTAssertNil(InsightCaution.of(input(with: weekends.filter { $0 < 35 }, without: weekends.filter { $0 >= 35 }), copied: []))
        // Spread over the week, or too few days to say.
        XCTAssertNil(InsightCaution.of(input(with: Array(0..<14), without: Array(14..<60)), copied: []))
        XCTAssertNil(InsightCaution.of(input(with: [5, 6, 12, 13], without: weekdays), copied: []))
    }

    func testOnlyTheCautionIsAdded() throws {
        let yes = (0..<70).filter { $0 % 7 >= 5 }
        let habit = input(with: yes, without: (0..<70).filter { $0 % 7 < 5 })
        var hrv: [String: Double] = [:]
        for n in 0...70 { hrv[day(n)] = 60 + Double((n * 37) % 11) - (n > 0 && (n - 1) % 7 >= 5 ? 20 : 0) }
        let plain = PersonalInsights.find(inputs: [habit], outcomes: [InsightOutcome(name: "HRV", unit: "ms", byDay: hrv, higherIsBetter: true)])
        let found = try XCTUnwrap(plain.findings.first)
        XCTAssertNil(found.caution)

        let told = plain.cautioned(inputs: [habit], copied: [:])
        XCTAssertEqual(told.findings.first?.caution, .weekdays)
        XCTAssertTrue(told.findings.first?.sentence().contains("weak data") == true)
        XCTAssertFalse(found.sentence().contains("weak data"))
        var back = told.findings
        for i in back.indices { back[i].caution = nil }
        XCTAssertEqual(back, plain.findings, "size, range, order and level stay")
        XCTAssertEqual(told.progress, plain.progress)
        XCTAssertEqual(told.slopes, plain.slopes)
    }

    func testAReportSavedBeforeCautionsStillOpens() throws {
        let old = PersonalInsight(input: "Alcohol", outcome: "HRV", unit: "ms", delta: -10, low: -15, high: -5, meanWithout: 60,
                                  nWith: 12, nWithout: 40, cohensD: -0.8, adjustedP: 0.01, level: .clear, higherIsBetter: true, tags: [])
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("caution"), "nothing is written while there is nothing to say")
        XCTAssertEqual(try JSONDecoder().decode(PersonalInsight.self, from: data), old)
        var weak = old
        weak.caution = .copied
        XCTAssertEqual(try JSONDecoder().decode(PersonalInsight.self, from: JSONEncoder().encode(weak)).caution, .copied)
    }
}
