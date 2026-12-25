import Foundation
import XCTest
@testable import StrandTraining

/// Compares the whole generated program for a fixed set of answers with a stored text file per profile.
///
/// The rule tests in `ProgramGeneratorTests` check single properties. This test catches any change in the
/// output, so a change in an exercise, a set, a rest time or a plan id shows as a diff.
///
/// The golden files are in `Tests/Golden/ProgramGenerator/`. To write them again after an intended change:
/// `UPDATE_GOLDEN=1 swift test --filter ProgramGeneratorGoldenTests`, then read the diff before you commit.
final class ProgramGeneratorGoldenTests: XCTestCase {

    private typealias G = ProgramGenerator

    private static let profiles: [(name: String, input: G.Input)] = [
        ("beginner-2day-general-bodyweight",
         G.Input(goal: .general, level: .beginner, daysPerWeek: 2, minutes: 30, equipment: [])),
        ("beginner-3day-muscle-dumbbell-bench",
         G.Input(goal: .muscle, level: .beginner, daysPerWeek: 3, minutes: 45, equipment: [.dumbbell, .bench])),
        ("beginner-3day-general-kettlebell-pullupbar",
         G.Input(goal: .general, level: .beginner, daysPerWeek: 3, minutes: 40, equipment: [.kettlebell, .pullUpBar])),
        ("advanced-3day-strength-fullgym",
         G.Input(goal: .strength, level: .advanced, daysPerWeek: 3, minutes: 75, equipment: Set(G.Equipment.allCases))),
        ("intermediate-4day-strength-fullgym-spare-back-knee",
         G.Input(goal: .strength, level: .intermediate, daysPerWeek: 4, minutes: 60, equipment: Set(G.Equipment.allCases),
                 spare: [.lowerBack, .knee])),
        ("intermediate-5day-muscle-fullgym",
         G.Input(goal: .muscle, level: .intermediate, daysPerWeek: 5, minutes: 60, equipment: Set(G.Equipment.allCases))),
        ("advanced-6day-muscle-fullgym-focus",
         G.Input(goal: .muscle, level: .advanced, daysPerWeek: 6, minutes: 90, equipment: Set(G.Equipment.allCases),
                 focus: [.arms, .calves])),
    ]

    private static let goldenFolder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()      // StrandTrainingTests
        .deletingLastPathComponent()      // Tests
        .appendingPathComponent("Golden/ProgramGenerator", isDirectory: true)

    func testGeneratedProgramsMatchGoldenFiles() throws {
        let update = ProcessInfo.processInfo.environment["UPDATE_GOLDEN"] == "1"
        for profile in Self.profiles {
            let actual = try Self.render(profile.input, name: profile.name)
            let url = Self.goldenFolder.appendingPathComponent("\(profile.name).txt")
            if update {
                try FileManager.default.createDirectory(at: Self.goldenFolder, withIntermediateDirectories: true)
                try actual.write(to: url, atomically: true, encoding: .utf8)
                continue
            }
            guard let expected = try? String(contentsOf: url, encoding: .utf8) else {
                XCTFail("No golden file \(url.path). Create it with: UPDATE_GOLDEN=1 swift test --filter ProgramGeneratorGoldenTests")
                continue
            }
            if actual != expected {
                XCTFail("Program for \(profile.name) differs from \(url.lastPathComponent):\n"
                        + Self.firstDifference(expected: expected, actual: actual)
                        + "\nIf the change is intended: UPDATE_GOLDEN=1 swift test --filter ProgramGeneratorGoldenTests")
            }
        }
    }

    // MARK: - Rendering

    /// Plain text with a fixed order: sets sorted by name, weekly sets in `Group.allCases` order, plans as
    /// JSON with sorted keys. Plan ids come from a hash of the answers, so they are stable too.
    private static func render(_ input: G.Input, name: String) throws -> String {
        let program = G.generate(input)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var out: [String] = []
        out.append("profile: \(name)")
        out.append("input: goal=\(input.goal.rawValue) level=\(input.level.rawValue) days=\(input.daysPerWeek) minutes=\(input.minutes)")
        out.append("  equipment=\(list(input.equipment.map(\.rawValue)))")
        out.append("  spare=\(list(input.spare.map(\.rawValue)))")
        out.append("  focus=\(list(input.focus.map(\.rawValue)))")
        out.append("program: \(program.name)")
        out.append("split: \(program.split)")
        out.append("missing: [\(program.missing.joined(separator: ", "))]")
        out.append("weekly sets:")
        for g in G.Group.allCases {
            out.append("  \(g.rawValue): \(program.weeklySets[g].map { "\($0)" } ?? "-")")
        }
        for (d, day) in program.days.enumerated() {
            out.append("")
            out.append("day \(d + 1): \(day.title)")
            for (i, e) in day.exercises.enumerated() {
                out.append("  \(i + 1). \(e.id) | \(e.title) | compound=\(e.compound) | mode=\(e.mode.rawValue)")
                out.append("     groups=[\(e.groups.map(\.rawValue).joined(separator: ", "))]"
                           + " primary=[\(e.primaryMuscleIds.joined(separator: ", "))]"
                           + " secondary=[\(e.secondaryMuscleIds.joined(separator: ", "))]")
                let json = String(decoding: try encoder.encode(e.plan), as: UTF8.self)
                for line in json.split(separator: "\n", omittingEmptySubsequences: false) {
                    out.append("     \(line)")
                }
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    private static func list(_ values: [String]) -> String { "[\(values.sorted().joined(separator: ", "))]" }

    /// The first differing line and a few after it, from both sides.
    private static func firstDifference(expected: String, actual: String) -> String {
        let e = expected.components(separatedBy: "\n"), a = actual.components(separatedBy: "\n")
        guard let first = (0..<max(e.count, a.count)).first(where: { $0 >= e.count || $0 >= a.count || e[$0] != a[$0] })
        else { return "(no line differs)" }
        let range = first..<(first + 5)
        func lines(_ s: [String], _ mark: String) -> String {
            range.filter { $0 < s.count }.map { "\(mark) \($0 + 1): \(s[$0])" }.joined(separator: "\n")
        }
        return "first difference at line \(first + 1)\n" + lines(e, "expected") + "\n" + lines(a, "actual  ")
    }
}
