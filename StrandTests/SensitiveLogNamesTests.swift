import XCTest
@testable import NOOP_Staging

final class SensitiveLogNamesTests: XCTestCase {
    /// A medicine on the wearer's list needs the private grant, by its name and by its log id.
    func testAMedicineOnTheListIsSensitive() {
        let d = UserDefaults.standard, before = d.object(forKey: SensitiveLogNames.key)
        defer { d.set(before, forKey: SensitiveLogNames.key) }
        d.removeObject(forKey: SensitiveLogNames.key)
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "Metformin"))
        SensitiveLogNames.add(["Metformin"])
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "Metformin"))
        XCTAssertTrue(CoachSensitiveJournalPolicy.isSensitive(label: "q:Metformin"))
        XCTAssertFalse(CoachSensitiveJournalPolicy.isSensitive(label: "Magnesium"))
    }
}
