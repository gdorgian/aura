import XCTest
import StrandFitness
@testable import NOOP_Staging

/// Next up on Goals: what comes first, what is left out, and that it never runs past three.
final class NoopNextUpTests: XCTestCase {

    private let chest = RewardChest(id: "ch-1", tier: .rare, reason: "Day 14", earnedAt: Date())

    private func quest(_ tier: WeeklyQuests.Tier, done: Double, of target: Double) -> NoopGoalsStore.QuestReading {
        NoopGoalsStore.QuestReading(quest: WeeklyQuests.Quest(kind: .sessions, tier: tier, target: target), done: done)
    }

    func testAWaitingChestComesFirstThenTheClosestQuest() {
        let items = NoopNextUp.items(unopened: [chest, chest],
                                     quests: [quest(.bronze, done: 1, of: 4), quest(.silver, done: 3, of: 4)],
                                     goals: [], chestIn: 5)
        XCTAssertEqual(items.map(\.id), ["chest-ch-1", "quest-\(WeeklyQuests.Tier.silver.rawValue)", "next-chest"])
        if case let .chest(_, waiting) = items[0] { XCTAssertEqual(waiting, 2) } else { XCTFail("chest first") }
    }

    /// Chests are for everyone (U-D2); a done quest is left out.
    func testDoneQuestsAreLeftOutAndChestsAreForEveryone() {
        let items = NoopNextUp.items(unopened: [chest], quests: [quest(.gold, done: 4, of: 4)], goals: [], chestIn: nil)
        XCTAssertEqual(items.map(\.id), ["chest-ch-1"])
    }

    func testTheDaysToTheNextChestFillWhatIsLeft() {
        let items = NoopNextUp.items(unopened: [], quests: [], goals: [], chestIn: 6)
        XCTAssertEqual(items, [.nextChest(days: 6)])
        XCTAssertTrue(NoopNextUp.items(unopened: [], quests: [], goals: [], chestIn: 0).isEmpty)
    }
}
