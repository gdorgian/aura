import XCTest
@testable import NOOP_Staging

/// The download packs' rules that run without a network: what a failed transfer does next, what the
/// launch sweep removes, when Today asks existing AI users, and the pins the release script reads.
final class AuraDownloadsTests: XCTestCase {
    func testStopIsQuietEvenWithResumeData() {
        XCTAssertEqual(AuraDownloadRetry.next(stoppedByWearer: true, hasResumeData: true, resumes: 0, restarts: 0), .quiet)
    }

    func testFailureGoesOnFromResumeDataThenRestartsThenGivesUp() {
        XCTAssertEqual(AuraDownloadRetry.next(stoppedByWearer: false, hasResumeData: true, resumes: 0, restarts: 0), .resume)
        XCTAssertEqual(AuraDownloadRetry.next(stoppedByWearer: false, hasResumeData: true,
                                              resumes: AuraDownloadRetry.resumeLimit, restarts: 0), .restart)
        XCTAssertEqual(AuraDownloadRetry.next(stoppedByWearer: false, hasResumeData: false, resumes: 0, restarts: 1), .restart)
        XCTAssertEqual(AuraDownloadRetry.next(stoppedByWearer: false, hasResumeData: false, resumes: 0,
                                              restarts: AuraDownloadRetry.restartLimit), .give)
    }

    func testSweepKeepsResumeDataAndReadyPacksOnly() {
        let ready: Set<String> = ["logReader"]
        XCTAssertFalse(AuraDownloads.isLeftover(".resume-exerciseVideos", ready: ready))
        XCTAssertFalse(AuraDownloads.isLeftover("logReader", ready: ready))
        XCTAssertTrue(AuraDownloads.isLeftover("exerciseVideos", ready: ready))
        XCTAssertTrue(AuraDownloads.isLeftover(".download-logReader", ready: ready))
        XCTAssertTrue(AuraDownloads.isLeftover(".incoming-exerciseVideos", ready: ready))
        XCTAssertTrue(AuraDownloads.isLeftover(".trash-1234", ready: ready))
    }

    func testLogReaderOfferOnlyForAIUsersWithoutTheReader() {
        XCTAssertTrue(NoopLogReaderOfferCard.isDue(companionOn: true, answered: false, phase: .absent))
        XCTAssertFalse(NoopLogReaderOfferCard.isDue(companionOn: false, answered: false, phase: .absent))
        XCTAssertFalse(NoopLogReaderOfferCard.isDue(companionOn: true, answered: true, phase: .absent))
        XCTAssertFalse(NoopLogReaderOfferCard.isDue(companionOn: true, answered: false, phase: .downloading))
        XCTAssertFalse(NoopLogReaderOfferCard.isDue(companionOn: true, answered: false, phase: .ready))
    }

    func testPinsArePublicReleaseAssetsWithAFullHash() {
        for pack in AuraPack.allCases {
            XCTAssertTrue(pack.url.absoluteString.hasPrefix("https://github.com/gdorgian/aura/releases/download/"), pack.rawValue)
            XCTAssertEqual(pack.sha256.count, 64, pack.rawValue)
            XCTAssertTrue(pack.sha256.allSatisfy(\.isHexDigit), pack.rawValue)
            XCTAssertGreaterThan(pack.bytes, 100_000_000, pack.rawValue)
        }
    }

    func testPhonesWithTheFirstPacksKeepThem() {
        for pack in AuraPack.allCases {
            let first = AuraPack.firstStamps[pack]
            XCTAssertNotNil(first, pack.rawValue)
            XCTAssertNotEqual(first, pack.sha256, pack.rawValue)
            XCTAssertEqual(pack.stamps, [pack.sha256, first!], pack.rawValue)
        }
    }

    func testPublicNamesSayNothing() {
        for pack in AuraPack.allCases {
            let address = pack.url.absoluteString.lowercased()
            for word in ["video", "model", "gguf", "log", "reader", "exercise"] {
                XCTAssertFalse(address.contains(word), "\(pack.rawValue): \(word)")
            }
        }
    }
}
