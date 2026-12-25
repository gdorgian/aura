import XCTest
@testable import NOOP_Staging

/// Today's note card holds three lines: the note is cut at a sentence end and its title always has an emoji.
@MainActor
final class SveaTodayNoteTextTests: XCTestCase {

    func testBodyKeepsTwoSentencesThatFit() {
        let text = "Short night, so go easy today. An early bed tonight will help."
        XCTAssertEqual(SveaTodayNoteText.body(text), text)
    }

    func testBodyDropsAThirdSentence() {
        let text = "Short night, so go easy today. An early bed helps. Also drink water."
        XCTAssertEqual(SveaTodayNoteText.body(text), "Short night, so go easy today. An early bed helps.")
    }

    func testBodyCutsAtASentenceEndUnderTheLimit() {
        let first = "Your recovery is low after a short night, so keep today gentle and easy."
        let second = "Your deep sleep held up well, and an early night tonight would put you right back on track."
        XCTAssertGreaterThan(first.count + 1 + second.count, SveaTodayNoteText.bodyLimit)
        XCTAssertEqual(SveaTodayNoteText.body(first + " " + second), first)
    }

    func testALongFirstSentenceStaysWholeWithoutAnEllipsis() {
        let text = String(repeating: "very ", count: 40) + "long sentence."
        let out = SveaTodayNoteText.body(text)
        XCTAssertEqual(out, text)
        XCTAssertFalse(out.contains("…"))
    }

    func testBodyDoesNotSplitDecimals() {
        let text = "You slept 7.5 hours, right on your usual. Enjoy the day."
        XCTAssertEqual(SveaTodayNoteText.body(text), text)
    }

    func testTitleKeepsTheModelsEmoji() {
        XCTAssertEqual(SveaTodayNoteText.title("🔋 Running low today", page: "morning"), "🔋 Running low today")
    }

    func testTitleWithoutEmojiTakesItsKinds() {
        XCTAssertEqual(SveaTodayNoteText.title("Easy does it", page: "windDown"), "🌙 Easy does it")
        XCTAssertEqual(SveaTodayNoteText.title("Nice work", page: "workout.1765000000"), "💪 Nice work")
        XCTAssertEqual(SveaTodayNoteText.title("Hello", page: "unknown"), "💬 Hello")
    }

    func testDigitsAndSymbolsAreNotEmoji() {
        XCTAssertEqual(SveaTodayNoteText.title("3 coffees today", page: "midday"), "🌤️ 3 coffees today")
        XCTAssertEqual(SveaTodayNoteText.title("32% low", page: "morning"), "☀️ 32% low")
        XCTAssertEqual(SveaTodayNoteText.title("#1 day", page: "summary"), "🌆 #1 day")
    }

    func testTitleIsCutToFiveWords() {
        XCTAssertEqual(SveaTodayNoteText.title("☕ Recovery low, sleep holding steady today", page: "morning"),
                       "☕ Recovery low, sleep holding steady")
        XCTAssertEqual(SveaTodayNoteText.title("☕ One two three four, five six", page: "morning"),
                       "☕ One two three four, five")
    }

    func testTodayNoteParsesDetailAndHoldsTheLimits() throws {
        let raw = """
        TITLE: Recovery low, sleep holding steady
        NOTE: Your body's still catching up. Take it easy today. Three coffees is a lot.
        DETAIL: Recovery is 32% and HRV 28 ms, both under your usual. Sleep was 7h 06m.
        ASK: Should I train today?
        """
        let note = try XCTUnwrap(AICoachEngine.parseTodayNote(raw, page: "morning"))
        XCTAssertEqual(note.title, "☀️ Recovery low, sleep holding steady")
        XCTAssertEqual(note.text, "Your body's still catching up. Take it easy today.")
        XCTAssertEqual(note.detail, "Recovery is 32% and HRV 28 ms, both under your usual. Sleep was 7h 06m.")
        XCTAssertEqual(note.followUps, ["Should I train today?"])
        XCTAssertNil(AICoachEngine.parseTodayNote("NOTE: no title", page: "morning"))
    }

    func testTodayPromptKeepsTheSafetyRulesAndTheLimits() {
        let prompt = AICoachEngine.todayNoteSystem(emoji: false, persona: .analyst)
        XCTAssertTrue(prompt.contains("never invent a number"))
        XCTAssertTrue(prompt.contains("Never diagnose"))
        XCTAssertTrue(prompt.contains("At most ONE number"))
        XCTAssertTrue(prompt.contains("\(SveaTodayNoteText.promptBodyLimit) characters"))
        XCTAssertTrue(prompt.contains("No emoji in NOTE."))
        XCTAssertTrue(prompt.contains("limits above come first"))
        XCTAssertFalse(AICoachEngine.todayNoteSystem(emoji: true, persona: .friend).contains("No emoji in NOTE."))
    }

    /// The chat opened from the card starts with the note, then its long read; a note without one, with its text.
    func testTheChatOpensWithTheLongRead() {
        let engine = AICoachEngine(repo: Repository(deviceId: "test-today-note-\(UUID().uuidString)"))
        let note = SveaPageNote(page: "morning", title: "☀️ Easy day", text: "Go easy today.",
                                followUps: [], writtenAt: Date(), figures: "f",
                                detail: "Recovery is 32%, under your usual 45 to 60%.")
        engine.openPageNote(note, label: "Today")
        XCTAssertEqual(engine.messages.first?.text, "**☀️ Easy day**\n\nGo easy today.\n\nRecovery is 32%, under your usual 45 to 60%.")
    }

    func testANoteStoredBeforeDetailStillDecodes() throws {
        let old = #"{"page":"morning","title":"t","text":"x","followUps":[],"writtenAt":0,"figures":"f"}"#
        let note = try JSONDecoder().decode(SveaPageNote.self, from: Data(old.utf8))
        XCTAssertNil(note.detail)
        XCTAssertEqual(note.text, "x")
    }
}
