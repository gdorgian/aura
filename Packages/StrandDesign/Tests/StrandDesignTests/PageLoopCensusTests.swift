import XCTest
@testable import StrandDesign

/// A source census: no new animation that never ends may be added inside an Aura page.
///
/// One such loop makes SwiftUI update its whole page on every frame. With a strap live, the heart tile's
/// beat, its live dot, the moving rings and Svea's orb together kept the main thread 54 % busy while
/// nothing was touched (phone profile, 2 Dec 2026); it fell to about 13 % once each ran outside the page
/// graph. The cost does not add up loop by loop: the first loop on a page costs nearly all of it, so one
/// new loop can undo the whole gain, and it only shows on a phone with a strap connected.
///
/// The loops that exist today are listed, per file, in `Tools/page_loop_baseline.txt`. A file may hold
/// fewer than its line says, never more. To add motion that never stops, host it in `NoopOwnGraph`
/// (a drawing with its own clock) or `NoopBeat` / a Core Animation layer (a whole drawing that pulses),
/// both in `StrandiOS/NoopUI`. A loop that truly must run in the page raises the baseline, with the
/// reason on its line.
final class PageLoopCensusTests: XCTestCase {
    private static let roots = ["StrandiOS/NoopUI"]

    /// Matched with all whitespace removed, as `QuietMotionCoverageTests` does and for its reason: a
    /// wrapped call must count the same as one written on a line.
    private static let markers = [
        "repeatForever(", "repeating:true", "phaseAnimator(", "TimelineView(.animation",
        "NoopAnimatedTimeline(", "NoopSlotClock(", "NoopSlotClock{", "noopEndless(",
    ]

    private static let baselinePath = "Tools/page_loop_baseline.txt"

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ d: String) { description = d }
    }

    private func repoRoot() throws -> URL {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("project.yml").path) else {
            throw Failure("repo root not found from #filePath (looked at \(root.path))")
        }
        return root
    }

    /// Marker count per file, for files that hold at least one. `//` comments do not count.
    private func census(_ root: URL) -> [String: Int] {
        var counts: [String: Int] = [:]
        for dir in Self.roots {
            guard let files = FileManager.default.enumerator(at: root.appendingPathComponent(dir), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in files where url.pathExtension == "swift" {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                var flat = ""
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    let code = line.range(of: "//").map { line[line.startIndex..<$0.lowerBound] } ?? line[...]
                    flat.append(contentsOf: code.filter { !$0.isWhitespace })
                }
                let count = Self.markers.reduce(0) { $0 + flat.components(separatedBy: $1).count - 1 }
                if count > 0 { counts[url.path.replacingOccurrences(of: root.path + "/", with: "")] = count }
            }
        }
        return counts
    }

    private func baseline(_ root: URL) throws -> [String: Int] {
        let text = try String(contentsOf: root.appendingPathComponent(Self.baselinePath), encoding: .utf8)
        var out: [String: Int] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ", maxSplits: 2)
            if parts.count >= 2, let count = Int(parts[0]) { out[String(parts[1])] = count }
        }
        return out
    }

    func testNoNewNeverEndingAnimationInAPage() throws {
        let root = try repoRoot()
        let counts = census(root)
        XCTAssertGreaterThan(counts.count, 10, "the census found almost nothing: the roots or markers are wrong")
        if ProcessInfo.processInfo.environment["PAGE_LOOP_PRINT"] != nil {
            print(counts.sorted { $0.key < $1.key }.map { "PAGELOOP \($0.value) \($0.key)" }.joined(separator: "\n"))
        }
        let allowed = try baseline(root)
        let over = counts.filter { $0.value > (allowed[$0.key] ?? 0) }.sorted { $0.key < $1.key }
        XCTAssertTrue(over.isEmpty, """
            A never-ending animation was added inside a page. It makes SwiftUI update the whole page on \
            every frame. Host it in NoopOwnGraph or NoopBeat, or move it to a Core Animation layer; if it \
            must stay, raise its line in \(Self.baselinePath) and give the reason.
            \(over.map { "  \($0.key): \($0.value), allowed \(allowed[$0.key] ?? 0)" }.joined(separator: "\n"))
            """)
    }

    /// The baseline only ever shrinks: a file that lost its loops must lose its line, so the room it
    /// leaves cannot be used by a new loop without a review.
    func testTheBaselineHoldsNoSpareRoom() throws {
        let root = try repoRoot()
        let counts = census(root)
        let spare = try baseline(root).filter { $0.value > (counts[$0.key] ?? 0) }.sorted { $0.key < $1.key }
        XCTAssertTrue(spare.isEmpty, """
            \(Self.baselinePath) allows more loops than these files hold. Lower or remove their lines:
            \(spare.map { "  \($0.key): allowed \($0.value), holds \(counts[$0.key] ?? 0)" }.joined(separator: "\n"))
            """)
    }
}
