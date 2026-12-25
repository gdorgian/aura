import XCTest
@testable import StrandAnalytics

final class SyncBannerPushTests: XCTestCase {
    /// One chunk a second for `seconds`; the banner starts with a count on it.
    private func pushes(seconds: Int, inBackground: Bool) -> [SyncBannerPush] {
        var last = 0, numbers = true, out: [SyncBannerPush] = []
        for t in 1...seconds {
            guard let push = SyncBannerPush.onProgress(inBackground: inBackground, countChanged: true, showsNumbers: numbers,
                                                       sinceLastPush: Double(t - last), staleAfter: 600) else { continue }
            out.append(push); last = t; numbers = push == .numbers
        }
        return out
    }

    func testABackgroundHourTakesAHandfulOfPushes() {
        let background = pushes(seconds: 3_600, inBackground: true)
        XCTAssertEqual(background.count, 8, "the plain line, then one every 8 minutes")
        XCTAssertEqual(Set(background.map { $0 == .plain }), [true])
        XCTAssertEqual(pushes(seconds: 3_600, inBackground: false).count, 1_800)
    }

    func testInFrontTheSameCountIsNotSentTwice() {
        XCTAssertNil(SyncBannerPush.onProgress(inBackground: false, countChanged: false, showsNumbers: true,
                                               sinceLastPush: 60, staleAfter: 600))
    }

    func testAPlainBannerIsLeftAlone() {
        XCTAssertNil(SyncBannerPush.onProgress(inBackground: true, countChanged: true, showsNumbers: false,
                                               sinceLastPush: 60, staleAfter: 600))
    }
}
