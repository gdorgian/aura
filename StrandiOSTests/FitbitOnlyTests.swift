import XCTest
@testable import NOOP_Staging

/// Step 5d of the Fitbit work: a wearer with a Fitbit and no strap sees no strap-only card,
/// page or notice.
@MainActor
final class FitbitOnlyTests: XCTestCase {
    private let keys = [OnboardingDevice.key, Repository.fitbitModelKey, "noop.googleHealth.carriesFitbit"]

    private func withDefaults(_ body: () -> Void) {
        let saved = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) } }
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        body()
    }

    func testNoStrapAndNoFitbitIsNotAFitbitUser() {
        withDefaults { XCTAssertFalse(NoopStraps.fitbitOnly([])) }
    }

    func testEachSignOfAFitbitCounts() {
        withDefaults {
            UserDefaults.standard.set(OnboardingDevice.fitbit.rawValue, forKey: OnboardingDevice.key)
            XCTAssertTrue(NoopStraps.fitbitOnly([]), "chose a Fitbit in onboarding")
        }
        withDefaults {
            UserDefaults.standard.set("Fitbit Air", forKey: Repository.fitbitModelKey)
            XCTAssertTrue(NoopStraps.fitbitOnly([]), "its model was seen")
        }
        withDefaults {
            UserDefaults.standard.set(true, forKey: "noop.googleHealth.carriesFitbit")
            XCTAssertTrue(NoopStraps.fitbitOnly([]), "linked through Google")
        }
        withDefaults {
            UserDefaults.standard.set(OnboardingDevice.whoop.rawValue, forKey: OnboardingDevice.key)
            XCTAssertFalse(NoopStraps.fitbitOnly([]), "a strap wearer before pairing")
        }
    }
}
