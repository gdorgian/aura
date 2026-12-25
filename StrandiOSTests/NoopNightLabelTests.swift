#if os(iOS)
import XCTest
import StrandAnalytics
@testable import NOOP_Staging

/// The words of an unusual night: the chart pill, the Sleep page line and the sheet's rows come from one label.
final class NoopNightLabelTests: XCTestCase {

    private let usual = PersonalNormal([7.0, 7.2, 7.4, 7.1, 7.3, 7.5, 6.9])!

    private func label(value: Double, found: [NightFinding], answer: NightAnswer? = nil) -> NoopNightLabel {
        NoopNightLabel(metric: .asleep, date: Date(timeIntervalSince1970: 1_796_000_000), value: value, normal: usual,
                       measure: .asleep, found: found, links: [:], answer: answer)
    }

    func testShortNightLeadsWithTheBedtimeAndKeepsTheRestForAlso() {
        let bed = 1_795_950_000
        let night = label(value: 5.2, found: [NightFinding(cause: .lateBedtime, time: bed, lateMin: 95),
                                              NightFinding(cause: .alcohol, time: bed - 7_200)])
        XCTAssertFalse(night.above)
        XCTAssertEqual(night.likely?.cause, .lateBedtime)
        XCTAssertEqual(night.line, "Short for you · likely the \(AppClock.hourMinute(unix: bed)) bedtime")
        XCTAssertTrue(night.chip.hasSuffix(" · late bedtime"))
        // Alcohol does not shorten sleep in the physiology table, so it is only "also that night".
        XCTAssertEqual(night.also, "Alcohol")
        XCTAssertEqual(night.low, usual.low)
        XCTAssertEqual(night.high, usual.high)
    }

    func testNothingMatchingIsAQuestionMark() {
        let night = label(value: 5.2, found: [NightFinding(cause: .hardDay)])
        XCTAssertNil(night.likely)
        XCTAssertTrue(night.chip.hasSuffix(" · ?"))
        XCTAssertEqual(night.line, "Short for you")
        XCTAssertEqual(night.also, "Hard day")
    }

    func testARejectedCauseIsNotLedWith() {
        let night = label(value: 5.2, found: [NightFinding(cause: .lateCaffeine)],
                          answer: NightAnswer(confirmed: nil, rejected: [.lateCaffeine]))
        XCTAssertNil(night.likely)
    }

    func testOtherMeasuresSayHighOrLowForYou() {
        XCTAssertEqual(NoopNightLabel.read(.hrv, above: false, short: "HRV"), "HRV low for you")
        XCTAssertEqual(NoopNightLabel.read(.restingPulse, above: true, short: "Resting HR"), "Resting HR high for you")
        XCTAssertEqual(NoopNightLabel.read(.asleep, above: true, short: "Asleep"), "Long for you")
    }
}
#endif
