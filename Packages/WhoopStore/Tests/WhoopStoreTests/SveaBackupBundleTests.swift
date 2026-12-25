import XCTest
@testable import WhoopStore

final class SveaBackupBundleTests: XCTestCase {
    private func dir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func fresh(_ name: String) -> UserDefaults {
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testRoundTrip() throws {
        let from = try dir(), to = try dir()
        try Data("chats".utf8).write(to: from.appendingPathComponent("coach-conversations.json"))
        let source = fresh("svea.from")
        source.set(Data([9]), forKey: "ai.memory.facts")
        let bundle = try XCTUnwrap(SveaBackupBundle.encode(directory: from, defaults: source))
        let target = fresh("svea.to")
        SveaBackupBundle.apply(bundle, directory: to, defaults: target)
        XCTAssertEqual(try Data(contentsOf: to.appendingPathComponent("coach-conversations.json")), Data("chats".utf8))
        XCTAssertEqual(target.data(forKey: "ai.memory.facts"), Data([9]))
    }

    func testNothingYetIsNoEntry() throws {
        XCTAssertNil(SveaBackupBundle.encode(directory: try dir(), defaults: fresh("svea.empty")))
    }

    func testACraftedEntryCannotReachOtherFilesOrKeys() throws {
        let to = try dir()
        let evil = try PropertyListSerialization.data(fromPropertyList: [
            "files": ["../evil.json": Data([1]), "other.json": Data([1])], "defaults": ["ai.key": "x"],
        ], format: .binary, options: 0)
        let target = fresh("svea.evil")
        SveaBackupBundle.apply(evil, directory: to, defaults: target)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: to.path), [])
        XCTAssertNil(target.string(forKey: "ai.key"))
    }

    func testGarbageChangesNothing() throws {
        let to = try dir()
        SveaBackupBundle.apply(Data("nope".utf8), directory: to, defaults: fresh("svea.garbage"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: to.path), [])
    }
}
