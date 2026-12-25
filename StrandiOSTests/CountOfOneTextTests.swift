#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// A count of one reads as one ("1 thing", never "1 things"). The forms live in the text catalog.
final class CountOfOneTextTests: XCTestCase {

    private func text(_ language: String, _ key: String, _ args: CVarArg...) throws -> String {
        let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
        let format = try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: "Localizable")
        return String(format: format, locale: Locale(identifier: language), arguments: args)
    }

    func testMemoryCount() throws {
        let key = "%lld things, kept on this phone. Every chat reads them."
        XCTAssertEqual(try text("en", key, 1), "1 thing, kept on this phone. Every chat reads it.")
        XCTAssertEqual(try text("en", key, 2), "2 things, kept on this phone. Every chat reads them.")
        XCTAssertEqual(try text("de", key, 1), "1 Sache, auf diesem iPhone gespeichert. Jeder Chat liest sie.")
        XCTAssertEqual(try text("es", key, 1), "1 cosa, guardada en este teléfono. Cada chat la lee.")
        XCTAssertEqual(try text("ru", key, 21), "21 запись хранится на этом телефоне. Каждый чат её читает.")
        XCTAssertEqual(try text("ru", key, 3), "3 записи хранятся на этом телефоне. Каждый чат их читает.")
        XCTAssertEqual(try text("ka", key, 1), "1 რამ, ამ ტელეფონზე შენახული. ყოველი ჩატი მას კითხულობს.")
    }

    /// Lines with two counts vary each on its own.
    func testTwoCounts() throws {
        XCTAssertEqual(try text("en", "%lld sessions · %lld working sets", 1, 5), "1 session · 5 working sets")
        XCTAssertEqual(try text("en", "%lld more in %lld days", 3, 1), "3 more in 1 day")
        XCTAssertEqual(try text("en", "%@%@ · %lld sessions over %lld weeks", "Mon", " at 18:00", 1, 1),
                       "Mon at 18:00 · 1 session over 1 week")
    }
}
#endif
