import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// What Sober says: every pack is complete, every claim names its source, and every line is in all five languages.
@MainActor
final class SoberTextTests: XCTestCase {
    func testEveryFactAndSafetyNoteHasASource() {
        for pack in SoberPack.allCases {
            for fact in NoopSoberFact.facts(pack) {
                XCTAssertFalse(fact.source.isEmpty, fact.text)
                XCTAssertEqual(fact.url.scheme, "https", fact.text)
            }
            for drug in SoberDrug.allCases.map(Optional.some) + [nil] {
                for note in NoopSoberSafety.notes(pack, drug: drug, own: .own("Test")) {
                    XCTAssertFalse(note.source.isEmpty, note.text)
                    XCTAssertEqual(note.url.scheme, "https", note.text)
                }
            }
        }
        for pack in [SoberPack.smoking, .alcohol, .vaping, .cannabis, .caffeine, .porn, .phone] {
            XCTAssertFalse(NoopSoberFact.facts(pack).isEmpty, "\(pack)")
        }
        for pack in [SoberPack.alcohol, .drugs, .gambling] {
            XCTAssertFalse(NoopSoberSafety.notes(pack, drug: nil, own: .own("Test")).isEmpty, "\(pack)")
        }
    }

    func testEveryPackHasItsWords() {
        for pack in SoberPack.allCases {
            XCTAssertGreaterThanOrEqual(pack.firstDays.count, 3, "\(pack)")
            XCTAssertLessThanOrEqual(pack.firstDays.count, 7, "\(pack)")
            XCTAssertEqual(pack.urgeHelp.count, 6, "\(pack)")
            XCTAssertEqual(Set(pack.urgeHelp).count, 6, "\(pack)")
        }
    }

    /// The compiled catalogs, asked with a value of our own so that a missing line cannot pass as its English.
    func testEveryLineIsInAllFiveLanguages() throws {
        try XCTSkipUnless(Bundle.main.preferredLocalizations.first == "en", "the English lines are the keys")
        var lines: [String] = []
        for pack in SoberPack.allCases {
            lines += [pack.title, pack.promise, pack.beforeHardHour, pack.eveningQuestion, pack.dayAfter, pack.startLine, pack.slipLine]
            lines += pack.firstDays + pack.urgeHelp.map(\.text) + NoopSoberFact.facts(pack).map(\.text)
            for drug in SoberDrug.allCases { lines += NoopSoberSafety.notes(pack, drug: drug, own: .own("Test")).map(\.text) }
        }
        lines += SoberDrug.allCases.map(\.title) + SoberDay.Felt.allCases.map(\.title) + SoberGoal.Unit.allCases.map(\.title)
        lines += SoberUrge.Trigger.allCases.map(\.title) + SoberUrge.Help.allCases.map(\.title)
        for pool in SoberNoticePlan.Pool.allCases { lines += NoopSoberNoticeText.shared(pool) }
        for pack in SoberPack.allCases { lines += NoopSoberNoticeText.named(pack).values.flatMap { $0 } }
        lines += ["Show details", "Turn it on again", "Check on me in 20 minutes", "Good to see you."]
        lines += ["End this counter", "What's going on?", "Hold to end the counter", "Ended counters", "Did you stay free in the meantime?", "Delete forever"]
        // What Sober says outside its page, and its lock.
        lines += ["Lock",
                  "Lock Sober",
                  "Sober is locked",
                  "Sober is locked, so they name nothing.",
                  "Face ID, Touch ID or your passcode opens it. It locks again when you have been away from Aura for a minute.",
                  "This iPhone has no passcode, so there is nothing to lock Sober with. Set one in iOS Settings, then come back.",
                  "Today and the Timeline then name no habit. Widgets show an empty ring, and Siri and notifications name nothing.",
                  "“I have an urge” always opens. While Sober is locked it shows no habit, reason or person.",
                  "Unlock to see what you wrote",
                  "A number in a ring, with no word for what it counts.",
                  "Take a moment",
                  "A slow breath, one tap from your Lock Screen.",
                  "your days as a number in a ring, with no word for what it counts",
                  "a slow breath, one tap from your Lock Screen or Control Center",
                  "Opens a slow breath in Aura, for when an urge comes.",
                  "Open Aura on a slow breath.",
                  "“Take a moment in Aura” — a slow breath when an urge comes; also a Control Center button",
                  "A slow breath when an urge comes",
                  "Take your time",
                  "Passed",
                  "The urge passed",
                  "Open the urge",
                  "How long have I been free",
                  "Says the days on your counter in Sober. On a locked phone, or with Sober locked, it asks you to open Aura.",
                  "Counter",
                  "Leave empty with one counter. With more, Aura asks which.",
                  "Open Aura to see that.",
                  "No counter is running in Aura.",
                  "Which one?",
                  "Days free",
                  "“How long have I been free in Aura” — the days on your counter, on an unlocked phone only",
                  "After a break the body takes less of a drug or medicine than before. The old amount can kill. Do not be alone. In an emergency, call your local emergency number.",
                  "%@ free", "Unlock", "Next"]
        for language in ["de", "es", "ka", "ru"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for line in Set(lines) {
                XCTAssertNotEqual(bundle.localizedString(forKey: line, value: "missing", table: "Localizable"), "missing", "\(language): \(line)")
            }
        }
    }

    /// What a lock screen shows by default: no habit, no count, nothing about being sober or a slip, no reproach, in any
    /// of the five languages.
    func testTheLockScreenSaysNothing() throws {
        try XCTSkipUnless(Bundle.main.preferredLocalizations.first == "en", "the English lines are the keys")
        let never = ["sober", "slip", "chip", "alcohol", "smok", "cigar", "vape", "cannabis", "gambl", "porn", "sugar", "caffeine", "drug", "clean", "missed", "streak", "should", "only",
                     "nüchtern", "ausrutsch", "alkohol", "rauch", "sauber", "verpasst", "desliz", "ficha", "fumar", "limpi", "racha",
                     "გადაცდ", "ფხიზ", "ჟეტონ", "ალკოჰ", "осеч", "трезв", "жетон", "алког", "сигар", "чист", "пропущ"]
        // The widgets, the control, the banner and Siri say no more than the notices.
        let panels = ["Take a moment", "Take your time", "Passed", "Open", "Open Aura on a slow breath.", "Open Aura to see that.",
                      "A slow breath, one tap from your Lock Screen."]
        for lines in SoberNoticePlan.Pool.allCases.map({ NoopSoberNoticeText.shared($0) }) + [panels] {
            for line in lines {
                for language in ["en", "de", "es", "ka", "ru"] {
                    let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
                    let text = try XCTUnwrap(Bundle(path: path)).localizedString(forKey: line, value: line, table: "Localizable").lowercased()
                    XCTAssertFalse(never.contains { text.contains($0) }, "\(language): \(text)")
                    XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), "\(language): \(text)")
                }
            }
        }
    }

    /// A line rests for a fortnight, so a notice that may come every day needs as many lines as that has days.
    func testThereAreLinesForAFortnight() {
        for pool in [SoberNoticePlan.Pool.hard, .planned, .morning, .evening] {
            XCTAssertGreaterThanOrEqual(Set(NoopSoberNoticeText.shared(pool)).count, SoberNoticePlan.freshDays, pool.rawValue)
        }
        for pack in SoberPack.allCases {
            let named = NoopSoberNoticeText.named(pack)
            XCTAssertEqual([.morning, .hard, .evening, .after].map { Set(named[$0] ?? []).count }, [4, 4, 3, 1], "\(pack)")
        }
    }

    func testANoticesLinkNamesItsCounterAndItself() {
        defer { SoberNoticeState.shared.tapped = nil }
        XCTAssertEqual(SoberReminders.arrive("evening|detox-1"), "detox-1")
        XCTAssertEqual(SoberNoticeState.shared.tapped, .evening)
        XCTAssertNil(SoberReminders.arrive("weekly|"), "the week is about no counter")
        SoberNoticeState.shared.tapped = nil
        XCTAssertEqual(SoberReminders.arrive("own:Late | snacks"), "own:Late | snacks", "a link from elsewhere stays as it is")
        XCTAssertNil(SoberNoticeState.shared.tapped)
    }

    func testTheTimelinesWayOutIsAskedForOnce() throws {
        let name = "sober-text-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let navigation = NoopNavigation(defaults: defaults, resetsDay: false)
        navigation.openSober("detox-1", leaving: true)
        XCTAssertEqual(navigation.soberCounter, "detox-1")
        XCTAssertTrue(navigation.soberLeaving)
        navigation.openSober("detox-1")
        XCTAssertFalse(navigation.soberLeaving, "a plain tap never asks")
    }
}
