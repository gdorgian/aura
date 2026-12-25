import XCTest
@testable import WhoopProtocol

final class AuraReleaseNotesTests: XCTestCase {

    private let body = """
    # Noop Aura 12.1.0

    Opening words that are not a section.

    ## New: the Fitness tab

    **Home**
    - Swipe between weeks. The chosen day drives the
      activity list.
    - Week strip with marks.

    ## Fixes

    - **Sync** no longer stalls.

    ## Thanks

    - @someone
    """

    func testOfficialRowsComeFromSections() {
        let notes = AuraReleaseNotes(body: body)
        XCTAssertEqual(notes.highlights.map(\.title), ["the Fitness tab", "Fixes"])
        XCTAssertEqual(notes.highlights[0].symbol, "figure.run")
    }

    func testBetaLinesSplitNewFromFixedAndJoinWrappedBullets() {
        let notes = AuraReleaseNotes(body: body)
        XCTAssertEqual(notes.new, ["Swipe between weeks. The chosen day drives the activity list.", "Week strip with marks."])
        XCTAssertEqual(notes.fixed, ["Sync no longer stalls."])
    }

    func testAuthoredBlockWinsAndStaysOutOfTheText() {
        let authored = """
        <!-- aura-highlights
        [{"symbol":"scalemass.fill","tint":"5A8DEE","title":"Smart scales","detail":"Weigh in.","star":true}]
        -->
        ## Fixes
        - One.
        """
        let notes = AuraReleaseNotes(body: authored)
        XCTAssertEqual(notes.highlights, [.init(symbol: "scalemass.fill", tint: "5A8DEE", title: "Smart scales", detail: "Weigh in.", star: true)])
        XCTAssertEqual(notes.fixed, ["One."])
    }

    func testFixReleaseListComesFromItsHiddenBlock() {
        let body = """
        <!-- aura-highlights
        [{"title":"Faster"}]
        -->
        <!-- aura-notes
        ## Speed, heat and battery
        - Faster open.
        - New **Battery and heat** page.

        ## Sport files
        - Export a session as FIT.
        -->
        # Aura 12.1.6

        - **Short public line.**
        """
        let notes = AuraReleaseNotes(body: body)
        XCTAssertEqual(notes.groups, [.init(title: "Speed, heat and battery", lines: ["Faster open.", "New Battery and heat page."]),
                                      .init(title: "Sport files", lines: ["Export a session as FIT."])])
        XCTAssertEqual(notes.highlights.map(\.title), ["Faster"])
        XCTAssertEqual(AuraReleaseNotes(body: "## Sleep\n- Better.").groups, [])
    }

    func testBrokenBlockFallsBackToSections() {
        let notes = AuraReleaseNotes(body: "<!-- aura-highlights not json -->\n## Sleep\n- Better.")
        XCTAssertEqual(notes.highlights.map(\.title), ["Sleep"])
    }

    func testReadsTheIpaFromGitHubOnly() {
        var json: [String: Any] = ["tag_name": "v12.1.0-aura.1240", "html_url": "https://github.com/a/b", "prerelease": false, "body": "x",
                                   "assets": [["name": "n.ipa", "size": 5, "browser_download_url": "https://github.com/a/n.ipa"]]]
        let good = AuraRelease(gitHub: json)
        XCTAssertEqual(good?.ipaName, "n.ipa")
        XCTAssertEqual(good?.ipaSize, 5)
        json["assets"] = [["name": "n.ipa", "size": 5, "browser_download_url": "https://evil.example/n.ipa"]]
        XCTAssertNil(AuraRelease(gitHub: json)?.ipaURL)
        json["draft"] = true
        XCTAssertNil(AuraRelease(gitHub: json))
    }

    func testBetasOnlyWhenAsked() {
        let url = URL(string: "https://github.com/a")!
        let list = [AuraRelease(version: "1", build: 2, prerelease: true, name: "", url: url, notes: ""),
                    AuraRelease(version: "1", build: 1, prerelease: false, name: "", url: url, notes: "")]
        XCTAssertEqual(AuraRelease.onChannel(list, betas: false).map(\.build), [1])
        XCTAssertEqual(AuraRelease.onChannel(list, betas: true).map(\.build), [2, 1])
    }

    // MARK: - Notes in the app's language

    private let multi = """
    <!-- aura-highlights
    [{"symbol":"sparkles","tint":"FFFFFF","title":"Weather on Today","detail":"The sky follows the weather."}]
    -->
    <!-- aura-highlights ru
    [{"symbol":"sparkles","tint":"FFFFFF","title":"Погода на «Сегодня»","detail":"Небо следует за погодой."}]
    -->
    <!-- aura-notes
    ## Today
    - English line.
    -->
    <!-- aura-notes ru
    ## Сегодня
    - Русская строка.
    -->
    """

    func testTheBlockInTheAppsLanguageIsShown() {
        let notes = AuraReleaseNotes(body: multi, language: "ru")
        XCTAssertEqual(notes.highlights.map(\.title), ["Погода на «Сегодня»"])
        XCTAssertEqual(notes.groups.first?.lines, ["Русская строка."])
    }

    func testEnglishAndLanguagesWithoutABlockReadTheEnglishOne() {
        for language in ["en", "de", nil] as [String?] {
            let notes = AuraReleaseNotes(body: multi, language: language)
            XCTAssertEqual(notes.highlights.map(\.title), ["Weather on Today"])
            XCTAssertEqual(notes.groups.first?.lines, ["English line."])
        }
    }

    func testARegionalCodeFallsBackToItsLanguage() {
        XCTAssertEqual(AuraReleaseNotes(body: multi, language: "ru-RU").highlights.map(\.title), ["Погода на «Сегодня»"])
    }

    func testALanguageBlockNeverShowsInPlainText() {
        let notes = AuraReleaseNotes(body: multi, language: "de")
        XCTAssertFalse((notes.new + notes.fixed).joined().contains("Русская"))
    }

    // MARK: - Notes from the release's aura-notes.json asset

    private let asset = Data("""
    {"ru": {"highlights": [{"symbol":"sparkles","tint":"FFFFFF","title":"Из файла","detail":"Д."}],
            "notes": "## Файл\\n- Строка из файла.\\n"},
     "pt-PT": {"highlights": [{"symbol":"sparkles","tint":"FFFFFF","title":"Do ficheiro","detail":"D."}]},
     "de": {"highlights": "broken"}}
    """.utf8)

    func testTheAssetParsesAndDropsOnlyABrokenLanguage() throws {
        let t = try XCTUnwrap(AuraReleaseNotes.Translations(json: asset))
        XCTAssertEqual(Set(t.languages.keys), ["ru", "pt-PT", "de"])
        XCTAssertNil(t.languages["de"]?.highlights)
        XCTAssertEqual(t.languages["ru"]?.highlights?.first?.title, "Из файла")
        XCTAssertNil(AuraReleaseNotes.Translations(json: Data("not json".utf8)))
    }

    func testTheAssetWinsOverABodyBlockInTheSameLanguage() {
        let t = AuraReleaseNotes.Translations(json: asset)
        let notes = AuraReleaseNotes(body: multi, translations: t, language: "ru-RU")
        XCTAssertEqual(notes.highlights.map(\.title), ["Из файла"])
        XCTAssertEqual(notes.groups, [.init(title: "Файл", lines: ["Строка из файла."])])
    }

    func testFallbackOrderAssetThenBodyThenEnglish() {
        let t = AuraReleaseNotes.Translations(json: asset)
        // pt-PT: highlights from the asset, no notes there and none in the body: English notes.
        let pt = AuraReleaseNotes(body: multi, translations: t, language: "pt-PT")
        XCTAssertEqual(pt.highlights.map(\.title), ["Do ficheiro"])
        XCTAssertEqual(pt.groups.first?.lines, ["English line."])
        // de: its asset entry is broken, so English.
        XCTAssertEqual(AuraReleaseNotes(body: multi, translations: t, language: "de").highlights.map(\.title), ["Weather on Today"])
        // ru without the asset (an older release): the body block.
        XCTAssertEqual(AuraReleaseNotes(body: multi, language: "ru").highlights.map(\.title), ["Погода на «Сегодня»"])
        // English never reads the asset.
        XCTAssertEqual(AuraReleaseNotes(body: multi, translations: t, language: "en").highlights.map(\.title), ["Weather on Today"])
    }

    func testReadsTheNotesAssetFromGitHubOnly() {
        let ipa: [String: Any] = ["name": "Noop-Aura-iOS-unsigned-v12.3.0-aura.1300.ipa", "size": 5,
                                  "browser_download_url": "https://github.com/a/n.ipa"]
        var json: [String: Any] = ["tag_name": "v12.3.0", "html_url": "https://github.com/a/b", "body": "x",
                                   "assets": [ipa, ["name": "aura-notes.json", "browser_download_url": "https://github.com/a/aura-notes.json"]]]
        XCTAssertEqual(AuraRelease(gitHub: json)?.translationsURL?.absoluteString, "https://github.com/a/aura-notes.json")
        XCTAssertNil(AuraRelease(gitHub: json)?.translations)
        json["assets"] = [ipa, ["name": "aura-notes.json", "browser_download_url": "https://evil.example/aura-notes.json"]]
        XCTAssertNil(AuraRelease(gitHub: json)?.translationsURL)
        json["assets"] = [ipa]
        XCTAssertNotNil(AuraRelease(gitHub: json))
        XCTAssertNil(AuraRelease(gitHub: json)?.translationsURL)
    }
}
