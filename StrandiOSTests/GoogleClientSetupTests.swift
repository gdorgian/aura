import XCTest
@testable import NOOP_Staging

/// Step 5b of the Fitbit work: every wearer links Google with their own client, pasted in
/// Settings › Devices › Fitbit from the setup guide.
@MainActor
final class GoogleClientSetupTests: XCTestCase {
    private let id = "123456789012-abcdefghijklmnop0123456789abcdef.apps.googleusercontent.com"

    func testOnlyAnIOSClientIDIsAccepted() {
        XCTAssertTrue(GoogleHealthLink.isValidClientId(id))
        XCTAssertFalse(GoogleHealthLink.isValidClientId(""))
        XCTAssertFalse(GoogleHealthLink.isValidClientId("abc-def.apps.googleusercontent.com"), "starts with the project number")
        XCTAssertFalse(GoogleHealthLink.isValidClientId("123456789012-abc.example.com"))
        XCTAssertFalse(GoogleHealthLink.isValidClientId("123456789012-abc .apps.googleusercontent.com"))
    }

    func testTheWearersOwnClientComesFirstAndCanBeForgotten() {
        let saved = UserDefaults.standard.object(forKey: GoogleHealthLink.ownClientIdKey)
        defer { UserDefaults.standard.set(saved, forKey: GoogleHealthLink.ownClientIdKey) }
        UserDefaults.standard.set("  ", forKey: GoogleHealthLink.ownClientIdKey)
        XCTAssertNil(GoogleHealthLink.ownClientId, "a blank or broken paste is ignored")
        XCTAssertEqual(GoogleHealthLink.clientId, GoogleHealthLink.buildClientId)
        UserDefaults.standard.set(id, forKey: GoogleHealthLink.ownClientIdKey)
        XCTAssertEqual(GoogleHealthLink.clientId, id)
        XCTAssertTrue(GoogleHealthLink.isConfigured)
        XCTAssertEqual(GoogleHealthLink.redirectScheme(clientId: id),
                       "com.googleusercontent.apps.123456789012-abcdefghijklmnop0123456789abcdef")
    }

    /// Without Apple Health, opening Aura reads Google itself (step A1b): due when signed in and never read, then at
    /// most every half hour, and never without a sign-in.
    func testAnOpenReadsGoogleAtMostEveryHalfHourAndOnlyWhenSignedIn() {
        let now = Date()
        func due(_ state: GoogleHealthLink.State = .connected, enabled: Bool = true, busy: Bool = false,
                 force: Bool = false, last: Date?) -> Bool {
            GoogleHealthLink.syncIsDue(enabled: enabled, state: state, isBusy: busy, force: force, lastSync: last,
                                       now: now)
        }
        XCTAssertTrue(due(last: nil), "a Fitbit wearer without Health who never read Google")
        XCTAssertFalse(due(last: now.addingTimeInterval(-10 * 60)), "a second read inside half an hour")
        XCTAssertTrue(due(last: now.addingTimeInterval(-31 * 60)))
        XCTAssertTrue(due(force: true, last: now.addingTimeInterval(-10 * 60)), "pull down on Today skips the wait")
        XCTAssertFalse(due(busy: true, last: nil))
        XCTAssertFalse(due(.signedOut, last: nil), "Google not linked")
        XCTAssertFalse(due(.needsSignIn, last: nil))
        XCTAssertFalse(due(enabled: false, last: nil))
    }

    /// N9: a half-hourly read takes three days, the first read of a day the last two weeks, so a late correction
    /// still lands within a day.
    func testAReadTakesThreeDaysAndTheFirstOfADayTakesTwoWeeks() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        // 31 March 2026, 15:00: the clocks went forward on the 29th, inside the short window.
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 31, hour: 15))!
        func whole(force: Bool = false, _ lastWhole: Date?) -> Bool {
            GoogleHealthLink.wholeReadIsDue(force: force, lastWhole: lastWhole, now: now, calendar: calendar)
        }
        let morning = now.addingTimeInterval(-8 * 3_600)
        XCTAssertFalse(whole(morning))
        XCTAssertTrue(whole(now.addingTimeInterval(-16 * 3_600)), "the first read of a new day")
        XCTAssertTrue(whole(force: true, morning), "the wearer pulled down")
        XCTAssertTrue(whole(nil), "the first read after the update")
        XCTAssertTrue(whole(now.addingTimeInterval(3_600)), "the clock went back")

        let short = GoogleHealthLink.readStart(backfilled: true, whole: false, now: now, calendar: calendar)
        XCTAssertEqual(short, calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)), "a whole day, from midnight")
        XCTAssertEqual(GoogleHealthLink.readStart(backfilled: true, whole: true, now: now, calendar: calendar),
                       now.addingTimeInterval(-14 * 86_400))
        XCTAssertEqual(GoogleHealthLink.readStart(backfilled: false, whole: false, now: now, calendar: calendar),
                       now.addingTimeInterval(-180 * 86_400), "the first read after a sign-in is the long one")
    }
}
