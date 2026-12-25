#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// From 12.3.0 every release's notes are translated: What's New, the Roadmap stop and the Today update
/// card read each English line as a catalog key. 12.2.x and older stay English on purpose.
final class WhatsNewLocalizationTests: XCTestCase {

    private let languages = AppLanguage.shipped.filter { $0 != .system && $0 != .english }.map(\.rawValue)

    private func translated(_ version: String) -> Bool {
        version.compare("12.3.0", options: .numeric) != .orderedAscending
    }

    /// Every English text of a translated release, as the screens look it up.
    private var keys: [String] {
        var keys: [String] = []
        for release in AppChangelog.releases where translated(release.version) {
            keys.append(release.title)
            if let phrase = release.title.split(separator: ":", maxSplits: 1).dropFirst().first {
                keys.append(phrase.trimmingCharacters(in: .whitespaces))
            }
            keys += NoopRoadmapItem.released.first { $0.id == "done-\(release.version)" }?.features ?? []
        }
        for patch in WhatsNewView.patchNotes where translated(patch.version) {
            for group in patch.groups { keys += [group.title] + group.lines }
        }
        if translated(AppChangelog.currentVersion) {
            keys += AppChangelog.latestHighlights
            keys += WhatsNewView.highlightTexts
        }
        return keys.filter { !$0.isEmpty }
    }

    func testReleaseNotesFrom12_3_0AreInEveryShippedLanguage() throws {
        var missing: [String] = []
        for language in languages {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in Set(keys) where bundle.localizedString(forKey: key, value: "\u{0}", table: "Localizable") == "\u{0}" {
                missing.append("\(language): \(key)")
            }
        }
        XCTAssertTrue(missing.isEmpty, "Release notes without a translation:\n" + missing.sorted().joined(separator: "\n"))
    }
}
#endif
