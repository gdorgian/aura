import XCTest

/// The five lag paths (lag week, 7 Dec 2026), driven on the phone while `tools/phone-trace.sh` records.
/// It drives the installed Aura by bundle id, so a trace needs no fresh app build. Fixed waits keep each
/// run the same length; every step is marked with a log line so a trace can be cut by path.
final class PerfPathsTests: XCTestCase {
    /// The app's id comes from this runner's own (`<app id>.perf.xctrunner`), so no identity is written here.
    private let app = XCUIApplication(bundleIdentifier: Bundle(for: PerfPathsTests.self).bundleIdentifier?
        .replacingOccurrences(of: ".perf", with: "") ?? "")

    override func setUp() {
        continueAfterFailure = true
    }

    private func mark(_ step: String) { print("PERF-PATH \(Date().timeIntervalSince1970) \(step)") }

    private func open(_ route: String) {
        XCUIDevice.shared.system.open(URL(string: "noop://open/\(route)")!)
        // iOS may ask once whether to open the link in Aura.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let openButton = springboard.buttons["Open"]
        if openButton.waitForExistence(timeout: 1.5) { openButton.tap() }
    }

    /// A point in the window, as a fraction of its size.
    private func tap(_ x: CGFloat, _ y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    func testFivePaths() {
        coldOpen(); todayScroll(); tabs(); sheets(); trends()
        mark("end")
    }

    /// Every path but the cold open, in the app as the recording script started it: the cold open starts Aura
    /// again from here, without the script's fixed sky, so the paths after it ran under the real one.
    func testWarmPaths() {
        fresh()
        todayScroll(); tabs(); open("today"); sleep(2); sheets(); trends()
        mark("end")
    }

    // One path at a time, for heavier recordings (the SwiftUI instrument) that cannot hold all five.
    func testTodayScroll() { fresh(); todayScroll(); mark("end") }
    func testTabs() { fresh(); tabs(); mark("end") }
    /// Sheets open over Today, the page with the most drawing behind them: over a quiet page the same
    /// sheets cost a tenth as much, so a run from wherever the app was left compares nothing.
    func testSheets() { fresh(); open("today"); sleep(2); sheets(); mark("end") }

    /// Nothing is touched: Today at rest, then a sheet at rest over it. This is what the sky alone costs. A path
    /// with gestures varies too much from run to run to tell one sky layer from another (7 Dec 2026).
    func testRest() {
        fresh()
        open("today"); sleep(3)
        mark("rest-today"); sleep(15)
        // What was on the page: its top card changes through the day, and a large glass card costs by itself.
        mark("snap"); snap("page")
        open("heart"); sleep(3)
        mark("rest-sheet"); sleep(15)
        mark("end")
    }

    /// The app as the recording script left it: `phone-baseline.sh` starts it from the Mac under a fixed sky
    /// (`--noop-sky`), because the weather behind a page decides much of what a frame costs. Launch
    /// arguments set here did not reach the app on the phone (7 Dec 2026), so the script passes them.
    /// `XCTHitchMetric` was tried the same day and counted no hitches on a path Instruments counts 367 on.
    private func fresh() { app.activate(); sleep(2) }

    /// Not a lag path: pictures of Today and of a sheet over it, to check a change's look on the phone.
    func testLook() {
        fresh()
        open("today"); sleep(3); snap("today")
        for route in ["heart", "stress", "energy"] {
            open(route); sleep(3); snap(route)
            app.swipeDown(velocity: .fast); sleep(1)
        }
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func coldOpen() {
        mark("cold-open")
        app.terminate()
        app.launch()
        sleep(6)
    }

    private func todayScroll() {
        mark("today-scroll")
        open("today")
        sleep(2)
        for _ in 0..<4 { app.swipeUp(velocity: .default) }
        for _ in 0..<4 { app.swipeDown(velocity: .default) }
        sleep(1)
    }

    /// The four tabs beside the centre button, twice round.
    private func tabs() {
        mark("tabs")
        for _ in 0..<2 {
            for x in [0.30, 0.70, 0.86, 0.14] as [CGFloat] { tap(x, 0.945); sleep(1) }
        }
    }

    private func sheets() {
        for (i, route) in ["heart", "stress", "energy", "heart", "stress"].enumerated() {
            // Each sheet is its own stretch of the recording: one route can cost many times another.
            mark("sheet\(i + 1)-\(route)")
            open(route)
            sleep(2)
            app.swipeDown(velocity: .fast)
            sleep(1)
        }
    }

    private func trends() {
        mark("trends")
        tap(0.30, 0.945)
        sleep(2)
        for _ in 0..<3 { app.swipeUp(velocity: .default) }
        sleep(1)
    }
}
