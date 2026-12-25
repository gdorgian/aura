import XCTest
import PDFKit
import UIKit
@testable import NOOP_Staging

/// A whole report in one read: a two-page PDF (its own text) and two page photos (the phone's scan).
@MainActor
final class LabMultiPageReadTests: XCTestCase {
    private let bloodPage = ["LAB REPORT   Date: 12/09/2026", "Haemoglobin   14.2 g/dL   13.0 - 17.0",
                             "Ferritin   310 ng/mL   30 - 300", "TSH   2.1 mIU/L   0.4 - 4.0"]
    private let urinePage = ["URINE", "Colour   Yellow", "Protein   Negative   Negative", "Nitrite   Positive   Negative"]

    private func draw(_ lines: [String], in context: CGContext? = nil, size: CGSize) {
        UIColor.white.setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 26), .foregroundColor: UIColor.black]
        for (index, line) in lines.enumerated() {
            (line as NSString).draw(at: CGPoint(x: 50, y: 60 + CGFloat(index) * 50), withAttributes: attributes)
        }
    }

    func testAPDFIsReadFromItsTextAcrossPages() async throws {
        let size = CGSize(width: 820, height: 1100)
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
            for page in [bloodPage, urinePage] { context.beginPage(); draw(page, size: size) }
        }
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        let draft = NoopLabReviewDraft()
        let pages = try XCTUnwrap(draft.begin(pdf: pdf, filename: "report.pdf"))
        XCTAssertEqual(draft.pages.count, 2)
        await draft.read(pages)

        XCTAssertEqual(draft.state, .read)
        XCTAssertEqual(draft.reportDay, "2026-09-12")
        let byKey = Dictionary(draft.candidates.map { ($0.markerKey, $0) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(byKey["ferritin"]?.value, "310")
        XCTAssertEqual(byKey["ferritin"]?.referenceText, "30 - 300")
        XCTAssertEqual(byKey["custom_nitrite"]?.value, "Positive")
        XCTAssertEqual(byKey["custom_nitrite"]?.isWord, true)
        XCTAssertEqual(byKey["custom_nitrite"]?.page, 1)
        XCTAssertEqual(byKey["custom_urine_protein"]?.referenceText, "Negative")
    }

    func testTwoPhotosAreReadAsOneReport() async throws {
        let size = CGSize(width: 1200, height: 1600)
        let photos = [bloodPage, urinePage].map { lines in
            NoopPickedLabPhoto(data: UIGraphicsImageRenderer(size: size).image { _ in draw(lines, size: size) }
                .jpegData(compressionQuality: 0.9)!, filename: "page.jpg")
        }
        let draft = NoopLabReviewDraft()
        XCTAssertTrue(draft.begin(photos))
        XCTAssertEqual(draft.filename, "2 pages")
        await draft.read(photos.map(\.data))
        if draft.state == .askingConsent { await draft.answerConsent(send: false) }

        XCTAssertEqual(draft.state, .read)
        XCTAssertEqual(draft.reportDay, "2026-09-12")
        let keys = Set(draft.candidates.map(\.markerKey))
        XCTAssertTrue(keys.isSuperset(of: ["haemoglobin", "ferritin", "tsh"]), "\(keys)")
        XCTAssertTrue(draft.candidates.contains { $0.isWord && $0.page == 1 && $0.value == "Negative" },
                      "\(draft.candidates.map { "\($0.markerKey)=\($0.value)" })")
    }
}
