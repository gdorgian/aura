import XCTest
@testable import StrandDesign

final class RulerLabelsTests: XCTestCase {
    private let width = 90.0, gap = 6.0, length = 320.0

    private func centres(_ marks: [Double]) -> [Double] {
        RulerLabels.centres(marks: marks, width: width, gap: gap, length: length)
    }

    /// No two labels overlap, none leaves the line, and they stand in the marks' order.
    private func check(_ marks: [Double], file: StaticString = #filePath, line: UInt = #line) {
        let c = centres(marks)
        XCTAssertEqual(c.count, marks.count, file: file, line: line)
        let sorted = c.sorted()
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b - a, width + gap - 0.001, file: file, line: line)
        }
        for x in c {
            XCTAssertGreaterThanOrEqual(x, width / 2 - 0.001, file: file, line: line)
            XCTAssertLessThanOrEqual(x, length - width / 2 + 0.001, file: file, line: line)
        }
        for i in marks.indices {
            for j in marks.indices where marks[i] < marks[j] { XCTAssertLessThan(c[i], c[j], file: file, line: line) }
        }
    }

    func testMarksFarApartKeepTheirLabelsOverThem() {
        XCTAssertEqual(centres([50, 160, 270]), [50, 160, 270])
    }

    func testCloseAgesDoNotCollide() {
        check([158, 160, 161])
        check([161, 158, 160])
        check([150, 150, 150])
        check([40, 160, 165])
    }

    func testMarksAtTheEndsStayInsideTheLine() {
        check([0, 2, 5])
        check([320, 318, 319])
        check([0, 160, 320])
    }

    func testOneAndTwoMarks() {
        XCTAssertEqual(centres([]), [])
        XCTAssertEqual(centres([10]), [45])
        check([160, 161])
    }

    func testEveryPairOfPlaces() {
        for a in stride(from: 0.0, through: 320, by: 16) {
            for b in stride(from: 0.0, through: 320, by: 16) { check([160, a, b]) }
        }
    }

    func testTheRangeHoldsEveryValueAndDoesNotEnlargeASmallGap() throws {
        let close = try XCTUnwrap(RulerLabels.range([43.2, 43.0], minSpan: 8))
        XCTAssertEqual(close.upperBound - close.lowerBound, 8, accuracy: 0.001)
        let wide = try XCTUnwrap(RulerLabels.range([43, 30, 55], minSpan: 8))
        XCTAssertLessThan(wide.lowerBound, 30)
        XCTAssertGreaterThan(wide.upperBound, 55)
        XCTAssertNil(RulerLabels.range([], minSpan: 8))
    }
}
