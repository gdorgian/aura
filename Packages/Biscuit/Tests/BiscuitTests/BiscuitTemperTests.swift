import XCTest
@testable import Biscuit

final class BiscuitTemperTests: XCTestCase {
    /// Taps in the middle of the body, 0.3 s apart; the reactions in order.
    private func taps(_ temper: BiscuitTemper, _ n: Int) -> [BiscuitReaction?] {
        var layer = BiscuitTouchLayer(); layer.temper = temper
        var date = Date(timeIntervalSinceReferenceDate: 0)
        return (0..<n).map { _ in
            layer.began(u: 0.8, v: 0, at: date)
            let (reaction, _) = layer.ended(at: date + 0.1, tapped: true)
            date += 0.3
            return reaction
        }
    }

    func testFuse() {
        XCTAssertEqual(taps(.usual, 6).last, .angry)
        XCTAssertEqual(taps(.touchy, 5).last, .angry)
        XCTAssertEqual(taps(.patient, 6).last, .eyeRoll)
        XCTAssertEqual(taps(.patient, 8).last, .angry)
        // The first three are always play.
        for t in BiscuitTemper.allCases { XCTAssertEqual(taps(t, 3).last, .bounce) }
    }

    func testLiveliness() {
        XCTAssertEqual(BiscuitLiveliness(pace: BiscuitLiveliness.calm.pace), .calm)
        XCTAssertEqual(BiscuitLiveliness(pace: BiscuitLiveliness.lively.pace), .lively)
    }
}
