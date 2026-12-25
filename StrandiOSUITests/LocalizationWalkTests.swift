import XCTest

/// A walk over Aura's main screens for the translators' Localization Screenshots, run by the `AuraLocalization`
/// scheme and its test plan (one configuration per language). With that option on, XCTest saves a screenshot
/// and a "Localizable Strings" property list at each UI event, at each launch, and at each `exists` read made
/// straight from the test. Each screen is therefore read with `exists` once it has settled, and a named
/// screenshot follows, so the two can be paired by order. No step is wrapped in `XCTContext.runActivity`:
/// XCTest skips the capture inside a nested activity.
///
/// Only views are opened. Nothing is saved, deleted, started or sent.
final class LocalizationWalkTests: XCTestCase {
    /// The app's id comes from this bundle's own (`<app id>.perf`), so no identity is written here.
    private let app = XCUIApplication(bundleIdentifier: {
        let id = Bundle(for: LocalizationWalkTests.self).bundleIdentifier ?? ""
        return id.hasSuffix(".perf") ? String(id.dropLast(5)) : id
    }())

    /// Set by each configuration of `TestPlans/AuraLocalization.xctestplan`.
    private let environment = ProcessInfo.processInfo.environment

    override func setUp() {
        continueAfterFailure = true
    }

    func testWalk() throws {
        // Runs only under the localization test plan, never in a plain AuraPerf run on the phone.
        guard let language = environment["AURA_L10N_LANGUAGE"] else {
            throw XCTSkip("Runs only with the AuraLocalization scheme and its test plan")
        }
        let region = environment["AURA_L10N_REGION"] ?? "US"
        // Passed here as well, so the language does not depend on whether Xcode hands the test plan's language
        // to an app opened by bundle id. They live in the launch arguments only, so nothing is stored.
        let languageArguments = ["-AppleLanguages", "(\(language))", "-AppleLocale", "\(language)_\(region)"]

        relaunch(languageArguments)
        today()
        tabs()
        pages()
        sheets()
        // A sheet left up covers every route opened after it: a link does not close the Add sheet, and its
        // keyboard can take the swipe down. A fresh launch starts the rest on a bare Today, keyboard down.
        relaunch(languageArguments)
        settings()
        terms(languageArguments)
        onboarding(languageArguments)
    }

    /// A fresh launch on the demo record, with nothing open over Today.
    private func relaunch(_ languageArguments: [String]) {
        app.terminate()
        app.launchArguments = languageArguments + ["--demo-seed", "--noop-sky", "clear-noon"]
        app.launch()
        sleep(6)
    }

    private func today() {
        open("today")
        capture("today-top")
        app.swipeUp(velocity: .default)
        capture("today-scroll-1")
        app.swipeUp(velocity: .default)
        capture("today-scroll-2")
        open("today")
    }

    /// The other three tabs, each opened by its link (as a tab tap does, through `select(tab:)`), with one
    /// picture below the fold; then Water, the fourth tab's other page.
    private func tabs() {
        for route in ["trends", "fitness", "nutrition"] {
            open(route)
            capture(route)
            app.swipeUp(velocity: .default)
            capture("\(route)-scroll")
        }
        open("hydration?from=nutrition")
        capture("water")
        open("today")
    }

    private func pages() {
        for route in ["rest", "recovery", "strain"] {
            open("\(route)?from=today")
            capture("page-\(route == "rest" ? "sleep" : route)")
        }
        // The strap page, which the battery pill on Today opens.
        open("strap?from=today")
        capture("strap")
        // Two Fitness pages the widgets open: Body and the training calendar.
        open("fitness-body?from=fitness")
        capture("fitness-body")
        open("fitness-calendar?from=fitness")
        capture("fitness-calendar")
        open("today")
    }

    private func sheets() {
        for route in ["heart", "stress", "energy"] {
            // As `PerfPathsTests` opens them: the shell raises the sheet over Today.
            open(route)
            capture("sheet-\(route)")
            closeSheet()
        }
        // The tab bar's centre +. Biscuit takes its place when the companion is on; the place is the same.
        // Last of the sheets: the walk relaunches after it instead of closing it.
        let plus = app.buttons["+"]
        if plus.exists { plus.tap() } else { tap(0.5, 0.945) }
        capture("sheet-add")
    }

    /// Settings and its pages. The Guides list has no route: its row on About is tapped by the row's identifier.
    private func settings() {
        open("settings")
        capture("settings")
        for route in ["settings-devices", "settings-look", "settings-notifications", "settings-strap", "settings-about"] {
            open("\(route)?from=settings")
            capture(route)
        }
        let guides = app.buttons["about-guides"]
        if guides.waitForExistence(timeout: 3) {
            guides.tap()
            capture("settings-guides")
        }
    }

    /// The terms gate on its own, through `--demo-screen terms` (a Debug switch): its agreement does nothing
    /// there, and nothing is stored. The summary, then each of the four statements. The page's main button is
    /// its last button (after Back and the full agreement's link), so it is tapped by place, not by its words.
    /// The fourth statement's button is never tapped.
    private func terms(_ languageArguments: [String]) {
        app.terminate()
        app.launchArguments = languageArguments + ["--noop-sky", "clear-noon", "--demo-screen", "terms"]
        app.launch()
        sleep(4)
        capture("terms")
        for statement in 1...4 {
            guard let next = app.buttons.allElementsBoundByIndex.last else { break }
            next.tap()
            capture("terms-\(statement)")
        }
    }

    /// Onboarding pages, each on a fresh launch with `--noop-onboarding-step` (a Debug switch). `--demo-seed`
    /// hides onboarding, so it is left out here. `-noop.onboarded NO` shows onboarding for this launch, and
    /// `-noop.acceptedTermsVersion` keeps away the terms gate, which covers onboarding until the current version
    /// is accepted. Both sit in the launch arguments only and store nothing. The version must match
    /// `Terms.currentVersion` in `Strand/App/Terms.swift`: after a terms bump, the gate covers these pictures
    /// again. No page is answered, so nothing is saved. The Bluetooth, strap, Google and Health pages ask iOS
    /// or start a scan, and the summary finishes onboarding by itself, so those are left out.
    private func onboarding(_ languageArguments: [String]) {
        for step in ["welcome", "born", "sex", "weight", "height", "sleep", "device", "history", "notices", "theme"] {
            app.terminate()
            app.launchArguments = languageArguments + ["--noop-sky", "clear-noon", "-noop.onboarded", "NO",
                                                       "-noop.acceptedTermsVersion", "2.3",
                                                       "--noop-onboarding-step", step]
            app.launch()
            sleep(4)
            capture("onboarding-\(step)")
        }
        app.terminate()
    }

    // MARK: Helpers

    /// Opens one screen through the app's own `noop://open/<route>` link, as a widget does.
    private func open(_ route: String) {
        XCUIDevice.shared.system.open(URL(string: "noop://open/\(route)")!)
        // iOS may ask once whether to open the link in Aura.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let openButton = springboard.buttons["Open"]
        if openButton.waitForExistence(timeout: 1.5) { openButton.tap() }
    }

    /// Waits for the screen to settle, reads `exists` (which saves the localization screenshot and its strings
    /// list), then keeps a screenshot under `name` right after it.
    private func capture(_ name: String) {
        sleep(2)
        _ = app.exists
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func closeSheet() {
        app.swipeDown(velocity: .fast)
        sleep(1)
    }

    /// A point in the window, as a fraction of its size.
    private func tap(_ x: CGFloat, _ y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }
}
