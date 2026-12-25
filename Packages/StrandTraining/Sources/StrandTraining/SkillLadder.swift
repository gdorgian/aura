import Foundation

/// A skill in steps, from the first one most people can do to the full move. It only orders exercises the
/// library already has: nothing is locked, scored or stored.
public struct SkillLadder: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let steps: [TrainingExercise]

    /// The ladders this exercise is a step of. By name, because the library holds a few movements twice.
    public static func containing(_ title: String) -> [SkillLadder] {
        all.filter { $0.index(of: title) != nil }
    }

    public func index(of title: String) -> Int? {
        let name = ExerciseAnatomyCatalog.normalize(title)
        return steps.firstIndex { ExerciseAnatomyCatalog.normalize($0.title) == name }
    }

    static let order: [(id: String, title: String, steps: [String])] = [
        ("pull-up", "One-arm chin-up", ["aura:dead-hang", "exdb:0688", "og:9511", "og:7385", "noop:pull-up", "exdb:3293", "exdb:0638"]),
        ("push-up", "Archer push-up", ["exdb:0659", "exdb:0493", "og:1182", "noop:push-up", "exdb:3294"]),
        ("handstand-push-up", "Handstand push-up", ["og:2921", "og:2831", "og:6545", "exdb:0471"]),
        ("muscle-up", "Muscle-up", ["noop:pull-up", "exdb:2462", "og:5801", "exdb:0631"]),
        ("front-lever", "Front lever", ["og:9043", "og:9044", "og:9045", "exdb:3295"]),
        ("planche", "Planche", ["exdb:3301", "og:10989", "exdb:3298", "exdb:3299"]),
        ("pistol-squat", "Pistol squat", ["og:1197", "og:1762", "og:2984", "exdb:1759"]),
        ("dragon-flag", "Dragon flag", ["og:9319", "og:9318", "og:4982", "aura:dragon-flag"]),
        ("finger-strength", "One-arm edge hang", ["aura:feet-on-edge-hang", "og:3834", "aura:hangboard-max-hang",
                                                  "aura:small-edge-hang", "aura:one-arm-edge-hang"]),
        ("campus-board", "Campus board", ["aura:bouldering-session", "aura:limit-bouldering", "aura:campus-board-touches",
                                          "aura:campus-board-ladder"]),
    ]

    public static let all: [SkillLadder] = {
        let wanted = Set(order.flatMap(\.steps))
        var byId: [String: TrainingExercise] = [:]
        for exercise in TrainingExerciseLibrary.all where wanted.contains(exercise.id) { byId[exercise.id] = exercise }
        return order.map { SkillLadder(id: $0.id, title: $0.title, steps: $0.steps.compactMap { byId[$0] }) }
    }()
}
