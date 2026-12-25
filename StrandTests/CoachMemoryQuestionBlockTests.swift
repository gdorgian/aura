import XCTest
@testable import NOOP_Staging

/// Pins what memory a chat question carries (`CoachMemory.questionBlock`): how the person said they are
/// right now, with the day they said it, then the stored facts that match the question. The owner's case:
/// "I feel sick" yesterday must reach today's "I feel better".
@MainActor
final class CoachMemoryQuestionBlockTests: XCTestCase {

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// Mon 23 Nov 2026, 10:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_795_428_000)

    private func memory(_ facts: [CoachMemory.MemoryFact]) -> CoachMemory {
        let suite = "CoachMemoryQuestionBlockTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set(try! JSONEncoder().encode(facts), forKey: "ai.memory.facts")
        return CoachMemory(defaults: defaults)
    }

    private func fact(_ text: String, daysAgo: Double, until daysAhead: Double? = nil,
                      importance: CoachMemory.Importance = .normal,
                      verification: CoachMemory.Verification = .confirmed) -> CoachMemory.MemoryFact {
        CoachMemory.MemoryFact(text: text, importance: importance,
                               createdAt: now.addingTimeInterval(-daysAgo * 86_400),
                               verification: verification,
                               validUntil: daysAhead.map { now.addingTimeInterval($0 * 86_400) })
    }

    func testYesterdaysSickDayReachesTodaysQuestion() {
        let m = memory([fact("Feels sick but still wants to train", daysAgo: 1, until: 2)])
        let block = m.questionBlock(for: "I feel better today", now: now, calendar: calendar)

        XCTAssertTrue(block.contains("HOW THEY SAID THEY ARE"))
        XCTAssertTrue(block.contains("• Feels sick but still wants to train — told you yesterday (Sun 22 Nov), until Wed 25 Nov"),
                      block)
    }

    func testEndedStateIsLeftOut() {
        let m = memory([fact("Feels sick", daysAgo: 5, until: -1)])
        XCTAssertEqual(m.questionBlock(for: "I feel better", now: now, calendar: calendar), "")
    }

    func testStateWithAnEndDateIsSentWhateverTheQuestion() {
        let m = memory([fact("Sprained left ankle", daysAgo: 0, until: 7)])
        let block = m.questionBlock(for: "What should I eat tonight?", now: now, calendar: calendar)
        XCTAssertTrue(block.contains("Sprained left ankle — told you today (Mon 23 Nov)"), block)
    }

    func testMatchingFactIsSentAndUnrelatedFactIsNot() {
        let m = memory([fact("Left knee hurts when running downhill", daysAgo: 3),
                        fact("Prefers a consistent bedtime", daysAgo: 3)])
        let block = m.questionBlock(for: "Can I go running today with my knee?", now: now, calendar: calendar)

        XCTAssertTrue(block.contains("POSSIBLY-RELEVANT FACTS"))
        XCTAssertTrue(block.contains("Left knee hurts"))
        XCTAssertFalse(block.contains("bedtime"), "an unrelated fact must stay on the phone")
    }

    func testPinnedConfirmedFactIsLeftToTheSystemPrompt() {
        let m = memory([fact("Has asthma", daysAgo: 30, until: 30, importance: .pinned)])
        XCTAssertEqual(m.questionBlock(for: "Has asthma anything to do with it?", now: now, calendar: calendar), "")
    }

    func testStateThatAlsoMatchesIsSentOnce() {
        let m = memory([fact("Sick with a cold", daysAgo: 1, until: 2)])
        let block = m.questionBlock(for: "Is my cold why I slept badly?", now: now, calendar: calendar)
        XCTAssertEqual(block.components(separatedBy: "Sick with a cold").count - 1, 1, block)
    }

    func testGuessIsMarkedAsAGuess() {
        let m = memory([fact("Seems stressed by work this week", daysAgo: 2, until: 3, verification: .hypothesis)])
        let block = m.questionBlock(for: "hi", now: now, calendar: calendar)
        XCTAssertTrue(block.contains("2 days ago (Sat 21 Nov)"), block)
        XCTAssertTrue(block.contains("[your guess, not their words]"), block)
    }

    func testEmptyMemorySendsNothing() {
        XCTAssertEqual(memory([]).questionBlock(for: "anything", now: now, calendar: calendar), "")
    }

    func testQuestionContextSkipsEmptyParts() {
        XCTAssertEqual(AICoachEngine.questionContext(base: "DATA", memory: "", recentDays: "  "), "DATA")
        XCTAssertEqual(AICoachEngine.questionContext(base: "", memory: "MEM", recentDays: "DAYS"), "MEM\n\nDAYS")
        XCTAssertEqual(AICoachEngine.questionContext(base: "DATA", memory: "MEM", recentDays: "DAYS"),
                       "DATA\n\nMEM\n\nDAYS")
    }
}

/// Every chat shares what happened before it: summaries of recent chats ride each question, and a chat
/// the person asked not to save is never summarised or recalled.
@MainActor
final class CoachChatContinuityTests: XCTestCase {

    private func chat(_ summary: String?, unsaved: Bool = false, messages: [ChatMessage] = []) -> CoachConversation {
        var c = CoachConversation(title: "t", messages: messages, summary: summary)
        if unsaved { c.isUnsaved = true }
        return c
    }

    private let exchange = [ChatMessage(role: .user, text: "I feel sick"), ChatMessage(role: .assistant, text: "Rest today."),
                            ChatMessage(role: .user, text: "Light walk?"), ChatMessage(role: .assistant, text: "Yes, easy.")]

    func testSummariesOfOtherChatsAreSent() {
        let yesterday = chat("Felt sick; agreed on a light walk.")
        let today = chat(nil)
        let digest = AICoachEngine.summariesDigest([today, yesterday], activeID: today.id)
        XCTAssertTrue(digest.contains("Felt sick; agreed on a light walk."), digest)
    }

    func testUnsavedChatIsNeverRecalled() {
        let secret = chat("Something private", unsaved: true)
        XCTAssertEqual(AICoachEngine.summariesDigest([secret], activeID: nil), "")
    }

    func testUnsavedChatIsNeverSummarised() {
        XCTAssertFalse(AICoachEngine.isWorthSummarizing(chat(nil, unsaved: true, messages: exchange), threshold: 4))
        XCTAssertTrue(AICoachEngine.isWorthSummarizing(chat(nil, messages: exchange), threshold: 4))
    }

    func testChatWithoutTheirWordsIsNotSummarised() {
        let briefOnly = chat(nil, messages: [ChatMessage(role: .assistant, text: "Morning brief")])
        XCTAssertFalse(AICoachEngine.isWorthSummarizing(briefOnly, threshold: 1))
    }

    func testPastChatsSitBetweenMemoryAndRecentDays() {
        XCTAssertEqual(AICoachEngine.questionContext(base: "DATA", memory: "MEM", pastChats: "PAST", recentDays: "DAYS"),
                       "DATA\n\nMEM\n\nPAST\n\nDAYS")
    }
}

/// The memory page's groups and lines (`CoachMemory.shelf`, `sourceChatID`, `NoopSveaMemory.told`).
@MainActor
final class CoachMemoryShelfTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_428_000)

    private func fact(until: Double? = nil, importance: CoachMemory.Importance = .normal,
                      verification: CoachMemory.Verification = .confirmed,
                      source: CoachMemory.Source = .user) -> CoachMemory.MemoryFact {
        CoachMemory.MemoryFact(text: "x", importance: importance, createdAt: now.addingTimeInterval(-86_400),
                               verification: verification, source: source,
                               validUntil: until.map { now.addingTimeInterval($0 * 86_400) })
    }

    func testShelves() {
        XCTAssertEqual(CoachMemory.shelf(of: fact(until: -1), now: now), .ended)
        XCTAssertEqual(CoachMemory.shelf(of: fact(until: 2, importance: .pinned), now: now), .rightNow)
        XCTAssertEqual(CoachMemory.shelf(of: fact(verification: .hypothesis), now: now), .toCheck)
        XCTAssertEqual(CoachMemory.shelf(of: fact(importance: .pinned, verification: .pendingConfirmation), now: now), .toCheck,
                       "a pinned fact she isn't sure of is not used, so it must not look like Always")
        XCTAssertEqual(CoachMemory.shelf(of: fact(importance: .pinned), now: now), .always)
        XCTAssertEqual(CoachMemory.shelf(of: fact(), now: now), .other)
    }

    func testSourceChatIsTheNewestNamedChat() {
        let a = UUID(), b = UUID()
        var f = fact()
        f.evidence = [.init(source: .conversationSummary, referenceID: a.uuidString, recordedAt: now),
                      .init(source: .coachTool, referenceID: b.uuidString, recordedAt: now),
                      .init(source: .user, referenceID: nil, recordedAt: now)]
        XCTAssertEqual(CoachMemory.sourceChatID(of: f), b)
        f.evidence = [.init(source: .user, referenceID: nil, recordedAt: now)]
        XCTAssertNil(CoachMemory.sourceChatID(of: f))
    }

    func testToldLineSaysWhoAndWhen() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(NoopSveaMemory.told(fact(), now: now, calendar: cal), "You told it yesterday")
        XCTAssertEqual(NoopSveaMemory.told(fact(verification: .hypothesis, source: .coachTool), now: now, calendar: cal), "It noticed this yesterday")
    }
}

/// Undo under a reply may only delete a fact that reply created: a restated or edited fact was there before.
@MainActor
final class CoachMemoryUndoTests: XCTestCase {
    private func memory() -> CoachMemory {
        let suite = "CoachMemoryUndoTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return CoachMemory(defaults: defaults)
    }

    func testNewFactCanBeUndone() {
        let m = memory()
        m.add("Prefers training before work", category: .schedule, confirmedByUser: true)
        XCTAssertTrue(CoachMemory.isUntouchedSinceCreated(m.facts[0]))
    }

    func testRestatedFactCannotBeUndone() {
        let m = memory()
        m.add("Prefers training before work", category: .schedule, confirmedByUser: true)
        m.add("prefers training before work", category: .schedule, confirmedByUser: true)
        XCTAssertEqual(m.facts.count, 1)
        XCTAssertFalse(CoachMemory.isUntouchedSinceCreated(m.facts[0]))
    }

    func testEditedFactCannotBeUndone() {
        let m = memory()
        m.add("Prefers training before work", category: .schedule, confirmedByUser: true)
        m.update(m.facts[0].id, text: "Prefers training at lunch")
        XCTAssertFalse(CoachMemory.isUntouchedSinceCreated(m.facts[0]))
    }
}
