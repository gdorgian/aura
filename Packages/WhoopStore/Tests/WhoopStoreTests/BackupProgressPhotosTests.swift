import XCTest
@testable import WhoopStore

final class BackupProgressPhotosTests: XCTestCase {
    private let id = "6A7D99FE-82C2-4E8D-B15E-4332D2335E0D"

    func testAPhotoTheAppWroteIsAccepted() {
        XCTAssertEqual(BackupProgressPhotos.photoName(forEntry: "progress-photos/\(id).jpg"), "\(id).jpg")
    }

    func testAnythingElseIsRefused() {
        for path in ["progress-photos/../\(id).jpg", "progress-photos/evil.jpg", "\(id).jpg",
                     "other/\(id).jpg", "progress-photos/\(id).png", "progress-photos/a/\(id).jpg"] {
            XCTAssertNil(BackupProgressPhotos.photoName(forEntry: path), path)
        }
    }
}
