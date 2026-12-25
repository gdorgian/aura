import Foundation

/// How a Hevy import counts two things Hevy leaves open. Empty keeps the file as written: the weight of one
/// dumbbell, and warm-ups outside every figure.
public struct HevyChoices: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// An exercise done with a dumbbell in each hand counts the weight of both.
    public static let bothDumbbells = HevyChoices(rawValue: 1)
    /// Warm-up sets come in as working sets.
    public static let warmupsCount = HevyChoices(rawValue: 2)

    public func weightKg(_ kg: Double?, exercise: String) -> Double? {
        contains(.bothDumbbells) && Self.isPair(exercise) ? kg.map { $0 * 2 } : kg
    }

    public func isWarmup(_ warmup: Bool) -> Bool { warmup && !contains(.warmupsCount) }

    /// The choices a workout already stored was brought in with, read from its sets, so bringing it in again
    /// counts it the same way whatever is picked now. `file` is Hevy's version, `stored` Aura's, both in order.
    public static func counted(file: [(exercise: String, weightKg: Double?, isWarmup: Bool)],
                               stored: [(weightKg: Double?, isWarmup: Bool)]) -> HevyChoices {
        func matches(_ choices: HevyChoices) -> Int {
            zip(file, stored).filter { set, row in
                choices.isWarmup(set.isWarmup) == row.isWarmup
                    && abs((choices.weightKg(set.weightKg, exercise: set.exercise) ?? 0) - (row.weightKg ?? 0)) < 0.01
            }.count
        }
        var best = HevyChoices(), most = matches([])
        for choices in [.bothDumbbells, .warmupsCount, [.bothDumbbells, .warmupsCount]] as [HevyChoices] where matches(choices) > most {
            best = choices
            most = matches(choices)
        }
        return best
    }

    /// Hevy's set type once the choice is made.
    func setType(_ type: String) -> String {
        contains(.warmupsCount) && ["warmup", "warm_up", "warm-up"].contains(type) ? "normal" : type
    }

    private static let pairs = ["press", "curl", "fly", "flye", "raise", "shrug", "lunge", "split squat", "step up", "deadlift",
                                "bent over row", "chest supported", "skullcrusher", "skull crusher", "thruster", "squat"]
    private static let single = ["single arm", "one arm", "single leg", "one leg", "goblet", "concentration", "preacher", "sumo",
                                 "calf", "triceps extension", "wrist"]

    /// A dumbbell in each hand, by the exercise's name. When the name does not say so, it is not doubled.
    static func isPair(_ exercise: String) -> Bool {
        let name = exercise.lowercased().replacingOccurrences(of: "-", with: " ")
        return name.contains("dumbbell") && pairs.contains(where: name.contains) && !single.contains(where: name.contains)
    }
}
