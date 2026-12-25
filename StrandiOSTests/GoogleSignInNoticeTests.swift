import XCTest
@testable import NOOP_Staging

/// Step A2 of the Fitbit plan (16 Dec 2026): a lapsed Google sign-in is told once per lapse, outside Settings.
@MainActor
final class GoogleSignInNoticeTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "GoogleSignInNoticeTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testALapseIsToldOnce() {
        XCTAssertTrue(GoogleHealthLink.signInNoticeDue(.needsSignIn, defaults: defaults))
        XCTAssertFalse(GoogleHealthLink.signInNoticeDue(.needsSignIn, defaults: defaults), "not again on the next sync or launch")
    }

    func testASignInRearmsIt() {
        XCTAssertTrue(GoogleHealthLink.signInNoticeDue(.needsSignIn, defaults: defaults))
        GoogleHealthLink.rearmSignInNotice(defaults: defaults)
        XCTAssertFalse(GoogleHealthLink.signInNoticeDue(.connected, defaults: defaults), "signed in: nothing to tell")
        XCTAssertTrue(GoogleHealthLink.signInNoticeDue(.needsSignIn, defaults: defaults), "the next lapse is told")
    }

    func testNothingWhenGoogleWasNeverLinked() {
        XCTAssertFalse(GoogleHealthLink.signInNoticeDue(.signedOut, defaults: defaults))
        XCTAssertNil(defaults.object(forKey: GoogleHealthLink.signInNoticedKey), "and nothing is marked")
    }
}
