#if os(iOS)
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// The import log says Aura, also for rows written while it still said Noop. The stored name is never changed.
final class NoopImportTitleTests: XCTestCase {
    func testOldBackupNamesReadAsAura() {
        for old in ["Noop backup", "Noop-Backup", "Copia de seguridad de Noop", "Noop\u{2011}ის სარეზერვო ასლი", "Копия Noop"] {
            XCTAssertEqual(AuraSourceStyle.title(kind: .backup, source: old), AuraSourceStyle.backup.name, old)
        }
        XCTAssertFalse(AuraSourceStyle.backup.name.contains("Noop"))
    }

    func testABackupFromAnotherAppKeepsItsOwnName() {
        // Added to a record it is logged as `.backup`, brought into an empty one as `.fork`.
        for kind in [ImportLog.Kind.backup, .fork] {
            let title = AuraSourceStyle.title(kind: kind, source: "Backup from another Noop app")
            XCTAssertFalse(title.contains("Noop"))
            XCTAssertNotEqual(title, AuraSourceStyle.backup.name)
        }
    }

    func testEveryOtherNameStaysAsStored() {
        XCTAssertEqual(AuraSourceStyle.title(kind: .file, source: "Garmin"), "Garmin")
        XCTAssertEqual(AuraSourceStyle.title(kind: .fork, source: "Your record before the rebuild"), "Your record before the rebuild")
        XCTAssertEqual(AuraSourceStyle.title(kind: .backup, source: "Aura backup"), "Aura backup")
    }
}
#endif
