import XCTest

/// A finger on a medal, a Sober chip or the Sober dial turns it, and the page, the row and the sheet under it stay still.
/// Launch arguments set here do not reach Aura on the phone (see `PerfPathsTests`), so start it first with
/// `--noop-route sober --noop-sober-demo three`. The medal test needs one trophy earned in the phone's own data.
/// A pull at a page's top springs back and would pass by itself, so the drags that must not scroll go up.
final class PlayTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: Bundle(for: PlayTests.self).bundleIdentifier?
        .replacingOccurrences(of: ".perf", with: "") ?? "")

    override func setUp() {
        continueAfterFailure = false
        app.activate()
    }

    // MARK: The dial

    func testTheDialTurnsAndThePageStays() throws {
        let dial = try soberPage()
        let before = dial.frame, name = dial.label
        // Along the top of the ring, both ways: far enough to bring the next counter.
        drag(dial, from: (0.25, 0.10), to: (0.90, 0.02))
        turns(dial)
        same(shownDial(), before, name)
        drag(dial, from: (0.75, 0.10), to: (0.10, 0.02))
        same(shownDial(), before, name)
        // Down the side and round, as a wheel is turned.
        drag(dial, from: (0.78, 0.12), to: (0.98, 0.42))
        same(shownDial(), before, name)
    }

    /// Up the right and the left side of the resting dial, where a scrolling thumb passes. It scrolls, so the dial got nothing:
    /// `NoopTurnTests.testAScrollUpTheSideLeavesTheDialAtZero` holds its angle at zero through the same gesture.
    func testASwipeUpTheSideOfTheRestingDialScrollsThePage() throws {
        for x in [0.95, 0.05] {
            let dial = try soberPage(), top = dial.frame.minY
            drag(dial, from: (x, 0.5), to: (x, -0.6))
            XCTAssertLessThan(dial.frame.minY, top - 60, "a swipe up at \(x) of the dial must scroll")
        }
    }

    func testASwipeUpTheSideOfASpinningDialKeepsItGoing() throws {
        let dial = try soberPage()
        let before = dial.frame, name = dial.label
        for _ in 0..<3 { drag(dial, from: (0.25, 0.10), to: (0.90, 0.02), speed: Self.flick) }
        // At once: it runs for ten seconds, and two pictures of it would use most of them.
        drag(dial, from: (0.05, 0.5), to: (0.05, -0.6), speed: .fast)
        same(shownDial(), before, name)
        turns(dial)
    }

    func testAFlickSpinsTheDialAndThePageStays() throws {
        let dial = try soberPage()
        let before = dial.frame, name = dial.label
        for _ in 0..<3 { drag(dial, from: (0.25, 0.10), to: (0.90, 0.02), speed: Self.flick) }
        same(shownDial(), before, name)
        turns(dial)
        // While it still runs, the middle scrolls the page.
        drag(dial, from: (0.5, 0.5), to: (0.5, -0.6))
        XCTAssertLessThan(dial.frame.minY, before.minY - 60)
    }

    func testASwipeUpOnTheDialScrollsThePage() throws {
        for (x, y) in [(0.5, 0.5), (0.5, 0.08), (0.2, 0.8)] {
            let dial = try soberPage(), top = dial.frame.minY
            drag(dial, from: (x, y), to: (x, y - 1.1))
            XCTAssertLessThan(dial.frame.minY, top - 60, "a swipe up from \(x), \(y) of the dial must scroll")
        }
    }

    func testASwipeBesideTheDialScrollsThePage() throws {
        let dial = try soberPage(), top = dial.frame.minY
        drag(dial, from: (-0.15, 0.5), to: (-0.15, -0.6))
        XCTAssertLessThan(dial.frame.minY, top - 60)
    }

    func testTheMiddleOfTheDialBringsTheNextCounter() throws {
        let dial = try soberPage(), name = dial.label
        drag(dial, from: (0.6, 0.5), to: (-0.3, 0.5), speed: .fast)
        sleep(1)
        XCTAssertNotEqual(shownDial().label, name)
        drag(shownDial(), from: (0.4, 0.5), to: (1.3, 0.5), speed: .fast)
        sleep(1)
        XCTAssertEqual(shownDial().label, name)
    }

    // MARK: The chip

    func testTheChipTurnsEveryWayAndStaysInTheHand() throws {
        _ = try soberPage()
        let well = any("chip-well")
        for _ in 0..<6 where !(well.exists && well.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(well.waitForExistence(timeout: 3), "no chips in the case")
        sleep(1)
        let page = well.frame
        well.tap()
        let chip = any("chip")
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        sleep(1)
        let place = chip.frame, front = chip.label
        // Hard down and up: once this put it away.
        drag(chip, from: (0.5, 0.15), to: (0.5, 1.3), speed: .fast)
        drag(chip, from: (0.5, 0.85), to: (0.5, -0.3), speed: .fast)
        sleep(2)
        XCTAssertTrue(chip.exists, "a drag down must not put the chip away")
        XCTAssertEqual(chip.frame.minY, place.minY, accuracy: 1)
        XCTAssertEqual(chip.label, front, "up and down it comes back to the same face")
        // From one side to the other: the back.
        drag(chip, from: (0.08, 0.5), to: (0.92, 0.5))
        sleep(1)
        XCTAssertNotEqual(chip.label, front, "the drag must turn it over")
        chip.tap()
        sleep(1)
        XCTAssertEqual(chip.label, front, "a tap turns it over")
        // Beside it: put away, and the page is where it was.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86)).tap()
        XCTAssertTrue(chip.waitForNonExistence(timeout: 4), "a tap beside it puts it away")
        XCTAssertEqual(well.frame.minY, page.minY, accuracy: 1)
    }

    // MARK: The medal

    func testTheMedalTurnsAndTheSheetStays() throws {
        open("you-trophies")
        let tiles = app.descendants(matching: .any).matching(identifier: "trophy-held"), medal = any("medal")
        guard tiles.firstMatch.waitForExistence(timeout: 8) else { throw XCTSkip("no trophy earned on this phone") }
        // Clear Run shows a chip and no medal; the next one is tried then.
        for i in 0..<min(4, tiles.count) where !medal.exists {
            tiles.element(boundBy: i).tap()
            if !medal.waitForExistence(timeout: 5) { app.swipeDown(velocity: .fast); sleep(1) }
        }
        XCTAssertTrue(medal.exists)
        sleep(1)
        let place = medal.frame, front = medal.value as? String
        for (from, to) in [((0.5, 0.9), (0.5, -0.5)), ((0.5, 0.1), (0.5, 2.0))] as [((Double, Double), (Double, Double))] {
            drag(medal, from: from, to: to, speed: .fast)
            sleep(2)
            XCTAssertTrue(medal.exists, "the sheet must not be pulled down")
            XCTAssertEqual(medal.frame.minY, place.minY, accuracy: 1)
        }
        XCTAssertEqual(medal.value as? String, front)
        drag(medal, from: (0.08, 0.5), to: (0.92, 0.5))
        sleep(1)
        XCTAssertNotEqual(medal.value as? String, front, "the drag must turn it over")
        // The same pull beside it takes the sheet down.
        let edge = medal.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 14 - place.minX, dy: 40))
        edge.press(forDuration: 0, thenDragTo: edge.withOffset(CGVector(dx: 0, dy: 600)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(medal.waitForNonExistence(timeout: 4), "a pull beside the medal closes the sheet")
    }

    // MARK: Helpers

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// The counter in front: the others wait beside the screen.
    private func shownDial() -> XCUIElement {
        let window = app.windows.firstMatch.frame
        let dials = app.descendants(matching: .any).matching(identifier: "sober-dial").allElementsBoundByIndex
        return dials.first { window.contains(CGPoint(x: $0.frame.midX, y: window.midY)) } ?? any("sober-dial")
    }

    /// The Sober page at its top.
    private func soberPage() throws -> XCUIElement {
        open("sober")
        guard any("sober-dial").waitForExistence(timeout: 10) else {
            XCTFail("start Aura with --noop-route sober --noop-sober-demo three")
            throw XCTSkip()
        }
        for _ in 0..<3 { app.swipeDown(velocity: .fast) }
        sleep(2)
        return shownDial()
    }

    private func same(_ dial: XCUIElement, _ frame: CGRect, _ name: String) {
        XCTAssertEqual(dial.label, name, "the row must not move to another counter")
        // Its middle: the frame holds the glow and the turning lines too, so its edges may move while it spins.
        XCTAssertEqual(dial.frame.midY, frame.midY, accuracy: 1, "the page must not scroll")
        XCTAssertEqual(dial.frame.midX, frame.midX, accuracy: 1)
    }

    /// It moves by itself: two pictures a second apart differ. Also fails when another page lies over it, where every other
    /// check would pass without a finger on the dial.
    private func turns(_ dial: XCUIElement) {
        let first = dial.screenshot().pngRepresentation
        sleep(1)
        XCTAssertNotEqual(dial.screenshot().pngRepresentation, first, "the dial must be turning")
    }

    /// Of a thumb. `.fast` is 750 points a second: the dial is at rest again within four seconds, too soon for these checks.
    private static let flick: XCUIGestureVelocity = 2500
    /// `NoopSoberDial.size`. The element is 302 points wide, because its frame holds the glow.
    private static let dialSide = 236.0

    /// A place on it, in shares of its size.
    private func place(_ e: XCUIElement, _ at: (Double, Double)) -> XCUICoordinate {
        guard e.identifier == "sober-dial" else { return e.coordinate(withNormalizedOffset: CGVector(dx: at.0, dy: at.1)) }
        return e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: (at.0 - 0.5) * Self.dialSide, dy: (at.1 - 0.5) * Self.dialSide))
    }

    /// In shares of the element's size. After a slow drag it rests before it lifts, so nothing glides on.
    private func drag(_ e: XCUIElement, from: (Double, Double), to: (Double, Double), speed: XCUIGestureVelocity = 400) {
        place(e, from).press(forDuration: 0, thenDragTo: place(e, to), withVelocity: speed, thenHoldForDuration: speed == 400 ? 0.3 : 0)
    }

    private func open(_ route: String) {
        XCUIDevice.shared.system.open(URL(string: "noop://open/\(route)")!)
        // iOS may ask once whether to open the link in Aura.
        let button = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if button.waitForExistence(timeout: 1.5) { button.tap() }
    }
}
