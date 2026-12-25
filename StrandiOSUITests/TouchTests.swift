import XCTest

/// A real tap on Today opens what it shows, in the theme Aura was started with. The picture walk draws every page and
/// presses nothing, so a picture lying over the buttons passed it (Flare, 25 Dec 2026).
/// Launch arguments set here do not reach Aura on the phone: start it first with `-noop.theme <id>`.
final class TouchTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: Bundle(for: TouchTests.self).bundleIdentifier?
        .replacingOccurrences(of: ".perf", with: "") ?? "")

    override func setUp() {
        continueAfterFailure = true
        app.activate()
    }

    func testTodayTakesTaps() {
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "Today is not open")
        for name in ["Settings", "Sleep", "Recovery", "Strain", "Fasting"] {
            // Several can carry the name: a page behind keeps its own.
            let named = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).allElementsBoundByIndex
            let seen = named.filter { $0.frame.minY > 0 && $0.frame.maxY < app.frame.maxY - 90 }
            guard !seen.isEmpty else { print("TOUCH \(name): not on screen"); continue }
            let button = seen.first(where: \.isHittable) ?? seen[0]
            let note = button.isHittable ? "" : " (said to be covered at \(button.frame))"
            // At its place on the glass, as a finger does. `tap()` alone may reach a covered button.
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            // What opened covers Today's own Settings button, or Today is gone.
            let left = expectation(for: NSPredicate { _, _ in !settings.exists || !settings.isHittable }, evaluatedWith: nil)
            let opened = XCTWaiter().wait(for: [left], timeout: 6) == .completed
            print("TOUCH \(name): \(opened ? "opened" : "NOTHING HAPPENED")\(note)")
            XCTAssertTrue(opened, "\(name) did nothing\(note)")
            // Last on purpose: Today's link leaves the Fasting sheet open.
            if name != "Fasting" { home() }
        }
    }

    /// Back to Today by its link, which closes what opened. The app keeps running, with its theme.
    private func home() {
        let settings = app.buttons["Settings"].firstMatch
        XCUIDevice.shared.system.open(URL(string: "noop://open/today")!)
        let back = expectation(for: NSPredicate { _, _ in settings.exists && settings.isHittable }, evaluatedWith: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [back], timeout: 6), .completed, "no way back to Today")
    }
}
