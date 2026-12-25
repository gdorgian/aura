import XCTest
@testable import NOOP_Staging

final class CoachModelWatchTests: XCTestCase {
    func testFirstLookIsNeverNews() {
        XCTAssertEqual(CoachModelWatch.news(fetched: ["claude-sonnet-5-5"], known: nil,
                                            provider: .anthropic, currentModel: "claude-sonnet-5-5"), [])
    }

    func testOnlyUnseenChatModelsAreNews() {
        let news = CoachModelWatch.news(fetched: ["gpt-6-luna", "gpt-7", "text-embedding-4", "gpt-7-realtime"],
                                        known: ["gpt-6-luna"], provider: .openAI, currentModel: "gpt-6-luna")
        XCTAssertEqual(news, ["gpt-7"])
    }

    func testDatedSnapshotsAndVariantsAreNotReleases() {
        XCTAssertFalse(CoachModelWatch.isChatRelease("claude-haiku-4-5-20251001"))
        XCTAssertFalse(CoachModelWatch.isChatRelease("gpt-6-2026-10-01"))
        XCTAssertFalse(CoachModelWatch.isChatRelease("anthropic/claude-opus-5.5:batch"))
        XCTAssertTrue(CoachModelWatch.isChatRelease("claude-opus-5-5"))
    }

    func testOpenRouterOnlyReportsTheVendorInUse() {
        let news = CoachModelWatch.news(fetched: ["anthropic/claude-new", "openai/gpt-7"], known: [],
                                        provider: .openRouter, currentModel: "anthropic/claude-sonnet-5.5")
        XCTAssertEqual(news, ["anthropic/claude-new"])
    }
}
