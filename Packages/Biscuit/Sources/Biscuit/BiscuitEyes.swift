import Foundation

/// Both eyes the same. The art draws some moods with one big eye and one small, and turns the
/// face with the body, which reads as a fault once a mood is worn for hours. So every mood's own pose has a matching
/// pair, level with each other; only a passing clip (`BiscuitAnimation.wink`, `.peek`) tells them apart.
extension BiscuitScene {
    /// Moods whose two eyes are drawn as different shapes, and the side both take. The others meet half way.
    private static let sided: [BiscuitMood: String] = [.playful: "right", .skeptical: "left", .opinionated: "left", .overwhelmed: "left"]

    /// Clips that tell the eyes apart on purpose.
    static let unevenClips: Set<String> = [BiscuitAnimation.wink.rawValue, BiscuitAnimation.peek.rawValue]

    /// Puts a mood's pose on, with its eyes evened out.
    func applyMood(_ mood: BiscuitMood, to objects: inout [VectorObject]) {
        apply("aura_mood_" + mood.rawValue, to: &objects)
        guard let names = bindings.nameToObject["Noop Aura"] else { return }
        if let pose = names["Mood pose"] { objects[pose].values["rotation"] = 0 }
        let side = Self.sided[mood]
        /// Sets a left and a right value from the pair of them; `mirror` turns one side's value into the other's.
        func even(_ left: Int, _ leftKey: String, _ right: Int, _ rightKey: String, mirror: (Double) -> Double) {
            guard let l = objects[left].values[leftKey], let r = objects[right].values[rightKey] else { return }
            var other = mirror(r)
            // Angles a turn apart are the same angle.
            if leftKey.hasSuffix("Rotation") {
                while other - l > .pi { other -= 2 * .pi }
                while other - l < -.pi { other += 2 * .pi }
            }
            let value = side == "left" ? l : side == "right" ? other : (l + other) / 2
            objects[left].values[leftKey] = value
            objects[right].values[rightKey] = mirror(value)
        }
        for node in ["Aura eye", "Accent lashes", "Glasses", "Glasses arm %Path_v0", "Glasses arm %Path_v1"] {
            func named(_ side: String) -> Int? { names[node.contains("%") ? node.replacingOccurrences(of: "%", with: side) : "\(node) \(side)"] }
            guard let left = named("left"), let right = named("right") else { continue }
            for key in ["x", "rotation"] { even(left, key, right, key) { -$0 } }
            for key in ["y", "scaleX", "scaleY"] { even(left, key, right, key) { $0 } }
        }
        // Each eye is four points: top, right, bottom, left. Mirrored, the side points and the handles change places.
        for (l, r) in [(0, 0), (1, 3), (2, 2), (3, 1)] {
            guard let left = names["Aura pupil path left_v\(l)"], let right = names["Aura pupil path right_v\(r)"] else { continue }
            even(left, "x", right, "x") { -$0 }
            even(left, "y", right, "y") { $0 }
            for (a, b) in [("in", "out"), ("out", "in")] {
                even(left, a + "Distance", right, b + "Distance") { $0 }
                even(left, a + "Rotation", right, b + "Rotation") { .pi - $0 }
            }
        }
    }

    /// Evens out what a clip or a touch has done to the eyes this frame (a scroll stretches one and squashes the other).
    func levelEyes(_ objects: inout [VectorObject]) {
        guard let names = bindings.nameToObject["Noop Aura"], let left = names["Aura eye left"], let right = names["Aura eye right"] else { return }
        for key in ["scaleX", "scaleY", "y"] {
            guard let l = objects[left].values[key], let r = objects[right].values[key] else { continue }
            objects[left].values[key] = (l + r) / 2; objects[right].values[key] = (l + r) / 2
        }
    }
}
