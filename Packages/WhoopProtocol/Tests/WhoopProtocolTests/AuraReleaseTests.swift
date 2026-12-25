import XCTest
@testable import WhoopProtocol

final class AuraReleaseTests: XCTestCase {

    private func release(_ tag: String, pre: Bool = false) -> AuraRelease {
        let p = AuraRelease.parseTag(tag)!
        return AuraRelease(version: p.version, build: p.build, prerelease: pre, name: tag,
                           url: URL(string: "https://example.com/\(tag)")!, notes: "")
    }

    func testParsesAuraTags() {
        XCTAssertEqual(AuraRelease.parseTag("v12.0.0-aura.1220")?.version, "12.0.0")
        XCTAssertEqual(AuraRelease.parseTag("v12.0.0-aura.1220")?.build, 1220)
        XCTAssertNil(AuraRelease.parseTag("v12.0.0"))
        XCTAssertNil(AuraRelease.parseTag("v12.0.0-dx"))
    }

    func testSameVersionNewerBuildIsAnnounced() {
        // The bug: 12.0.0 (1206) installed, 12.0.0 beta (1220) out, and the bell said nothing.
        let out = AuraRelease.announcements([release("v12.0.0-aura.1220", pre: true), release("v12.0.0-aura.1206")],
                                            installedBuild: 1206)
        XCTAssertEqual(out.map(\.build), [1220])
        XCTAssertEqual(out.first?.kind(installedVersion: "12.0.0"), .beta)
    }

    func testNothingWhenCaughtUp() {
        XCTAssertTrue(AuraRelease.announcements([release("v12.0.0-aura.1206")], installedBuild: 1225).isEmpty)
    }

    func testOneRowPerChannelAndBetaOnlyPastStable() {
        let all = [release("v12.0.0-aura.1220", pre: true), release("v12.0.0-aura.1230", pre: true),
                   release("v12.1.0-aura.1240"), release("v13.0.0-aura.1250", pre: true)]
        XCTAssertEqual(AuraRelease.announcements(all, installedBuild: 1210).map(\.build), [1250, 1240])
        let older = [release("v12.0.0-aura.1220", pre: true), release("v12.1.0-aura.1240")]
        XCTAssertEqual(AuraRelease.announcements(older, installedBuild: 1210).map(\.build), [1240])
    }

    func testMajorAgainstInstalled() {
        XCTAssertEqual(release("v13.0.0-aura.1300").kind(installedVersion: "12.0.0"), .major)
        XCTAssertEqual(release("v12.1.0-aura.1300").kind(installedVersion: "12.0.0"), .release)
    }

    func testPlainVersionTagTakesItsBuildFromTheIPA() {
        let parsed = AuraRelease.parsePlainTag("v12.1.0", ipaName: "Noop-Aura-iOS-unsigned-v12.1.0-aura.1238.ipa")
        XCTAssertEqual(parsed?.version, "12.1.0")
        XCTAssertEqual(parsed?.build, 1238)
        XCTAssertNil(AuraRelease.parsePlainTag("v12.1.0", ipaName: nil))
        XCTAssertNil(AuraRelease.parsePlainTag("log-model-1", ipaName: "x-aura.5.ipa"))
        XCTAssertNil(AuraRelease.parsePlainTag("v12.1", ipaName: "Noop-Aura-iOS-unsigned-v12.1-aura.9.ipa"))
    }

    func testPlainTagReleaseReadsFromGitHub() {
        let json: [String: Any] = [
            "tag_name": "v12.1.1", "html_url": "https://github.com/gdorgian/aura/releases/tag/v12.1.1",
            "name": "Noop Aura 12.1.1", "prerelease": false, "body": "",
            "assets": [["name": "Noop-Aura-iOS-unsigned-v12.1.1-aura.1250.ipa",
                        "browser_download_url": "https://github.com/gdorgian/aura/releases/download/v12.1.1/Noop-Aura-iOS-unsigned-v12.1.1-aura.1250.ipa",
                        "size": 1000]]
        ]
        let release = AuraRelease(gitHub: json)
        XCTAssertEqual(release?.version, "12.1.1")
        XCTAssertEqual(release?.build, 1250)
        XCTAssertNotNil(release?.ipaURL)
    }
}
