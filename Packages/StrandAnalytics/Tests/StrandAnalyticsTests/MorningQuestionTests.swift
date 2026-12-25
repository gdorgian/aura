import XCTest
@testable import StrandAnalytics

final class MorningQuestionTests: XCTestCase {
    private let normal = PersonalNormal([80, 82, 78, 84, 76, 81])

    func testARoughNightIsAskedAboutAndANormalOneIsNot() {
        XCTAssertTrue(MorningQuestion.isRough(feel: "rough", score: 90, normal: normal), "how it felt decides")
        XCTAssertFalse(MorningQuestion.isRough(feel: "rested", score: 40, normal: normal), "how it felt decides")
        XCTAssertTrue(MorningQuestion.isRough(feel: nil, score: 55, normal: normal))
        XCTAssertFalse(MorningQuestion.isRough(feel: nil, score: 80, normal: normal))
        XCTAssertFalse(MorningQuestion.isRough(feel: nil, score: 74, normal: normal), "under their usual, but no rough night")
        XCTAssertFalse(MorningQuestion.isRough(feel: nil, score: 60, normal: PersonalNormal([55, 62, 58, 65, 60])), "usual for them")
        XCTAssertTrue(MorningQuestion.isRough(feel: nil, score: 45, normal: nil))
        XCTAssertFalse(MorningQuestion.isRough(feel: nil, score: 60, normal: nil))
        XCTAssertFalse(MorningQuestion.isRough(feel: nil, score: nil, normal: nil))
    }

    func testAnEmptyYesterdayIsAskedAboutOnce() {
        func asks(_ day: String, empty: Bool = true, keeps: Bool = true, _ quiet: String?) -> Bool {
            MorningQuestion.asksAboutYesterday(day, empty: empty, keepsJournal: keeps, quietThrough: quiet)
        }
        XCTAssertTrue(asks("2026-12-08", nil), "empty")
        XCTAssertFalse(asks("2026-12-08", empty: false, nil), "full")
        XCTAssertFalse(asks("2026-12-08", keeps: false, nil), "only answers the morning sheet, or nothing at all")
        let asked = MorningQuestion.quiet(after: "2026-12-08", filled: false)
        XCTAssertFalse(asks("2026-12-08", asked), "asked already")
        XCTAssertFalse(asks("2026-12-11", asked), "three quiet days")
        XCTAssertTrue(asks("2026-12-12", asked))
        let filled = MorningQuestion.quiet(after: "2026-12-08", filled: true)
        XCTAssertFalse(asks("2026-12-08", filled), "asked already")
        XCTAssertTrue(asks("2026-12-09", filled), "the next empty day")
    }

    func testNeverBothOnOneMorning() {
        func pick(_ feel: String?, _ rough: Bool, _ asked: MorningQuestion?) -> MorningQuestion? {
            MorningQuestion.pick(feel: feel, rough: rough, yesterdayEmpty: true, asked: asked)
        }
        XCTAssertNil(pick(nil, false, nil), "waits for how the night was")
        XCTAssertEqual(pick("okay", false, nil), .yesterday)
        XCTAssertEqual(pick("rough", true, nil), .night, "the rough night goes first")
        XCTAssertEqual(pick("rough", true, .yesterday), .yesterday, "changed their mind: still one question")
        XCTAssertEqual(pick("rested", false, .night), .night)
        XCTAssertNil(MorningQuestion.pick(feel: "okay", rough: false, yesterdayEmpty: false, asked: nil))
    }
}
