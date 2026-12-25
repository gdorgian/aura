import XCTest
@testable import NOOP_Staging

final class CoachGhostChatTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func chat(ghost: Bool = false, vanishesIn: TimeInterval? = nil) -> CoachConversation {
        var c = CoachConversation(messages: [ChatMessage(role: .user, text: "hi")])
        if ghost { c.isUnsaved = true }
        c.vanishesAt = vanishesIn.map { now.addingTimeInterval($0) }
        return c
    }

    func testGhostUntilCloseNeverReachesTheDisk() {
        let files = CoachConversationStore.files(for: [chat(ghost: true), chat()], now: now)
        XCTAssertEqual(files.main.count, 1)
        XCTAssertNil(files.main.first?.isUnsaved)
    }

    func testTimedGhostIsKeptUntilItsTime() {
        let ghost = chat(ghost: true, vanishesIn: 3_600)
        XCTAssertEqual(CoachConversationStore.files(for: [ghost], now: now).main.map(\.id), [ghost.id])
        XCTAssertTrue(CoachConversationStore.files(for: [ghost], now: now.addingTimeInterval(3_601)).main.isEmpty)
    }

    func testTimedGhostStaysAGhostAfterARestart() throws {
        let ghost = chat(ghost: true, vanishesIn: 3_600)
        let back = try JSONDecoder().decode(CoachConversation.self, from: JSONEncoder().encode(ghost))
        XCTAssertEqual(back.isUnsaved, true)
        XCTAssertEqual(back.vanishesAt, ghost.vanishesAt)
    }

    func testOldChatsWithoutTheFieldsStillDecode() throws {
        var plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(chat())) as! [String: Any]
        plain.removeValue(forKey: "isUnsaved"); plain.removeValue(forKey: "vanishesAt")
        let back = try JSONDecoder().decode(CoachConversation.self, from: JSONSerialization.data(withJSONObject: plain))
        XCTAssertNil(back.isUnsaved)
        XCTAssertNil(back.vanishesAt)
    }

    func testGhostPastTheCapIsDroppedNotMovedToTheOlderFile() {
        let ghost = chat(ghost: true, vanishesIn: 3_600)
        let many = (0..<CoachConversationStore.maxConversations).map { _ in chat() }
        let files = CoachConversationStore.files(for: many + [ghost], now: now)
        XCTAssertFalse(files.older.contains { $0.id == ghost.id })
        XCTAssertFalse(files.main.contains { $0.id == ghost.id })
    }
}
