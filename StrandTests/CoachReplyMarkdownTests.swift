import XCTest
@testable import NOOP_Staging

final class CoachReplyMarkdownTests: XCTestCase {

    func testBoldLosesItsMarkers() {
        XCTAssertEqual(String(CoachReplyMarkdown.inline("HRV is **56 ms** today").characters), "HRV is 56 ms today")
    }

    func testAnUnclosedMarkerStillShowsItsText() {
        XCTAssertTrue(String(CoachReplyMarkdown.inline("HRV is **56").characters).contains("56"))
    }

    func testBlocks() {
        let text = "### Plan\nEasy day.\n- Walk\n* Stretch\n2. Sleep early\n---\n```\ntext"
        XCTAssertEqual(CoachReplyMarkdown.blocks(text), [
            .heading("Plan"), .paragraph("Easy day."), .bullet("Walk"), .bullet("Stretch"),
            .numbered("2", "Sleep early"), .paragraph("text"),
        ])
    }

    func testTableDropsItsRuleLine() {
        XCTAssertEqual(CoachReplyMarkdown.blocks("| Day | Plan |\n|---|:--|\n| Mon | Run |"),
                       [.table([["Day", "Plan"], ["Mon", "Run"]])])
    }

    func testPlainPreview() {
        XCTAssertEqual(CoachReplyMarkdown.plain("### Plan\n- **Walk** now"), "Plan Walk now")
    }

    func testBareHashAndNumberAreNotStructure() {
        XCTAssertEqual(CoachReplyMarkdown.blocks("#1 pick\n7.5 hours"), [.paragraph("#1 pick"), .paragraph("7.5 hours")])
    }
}
