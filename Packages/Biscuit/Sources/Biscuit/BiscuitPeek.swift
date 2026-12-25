import Foundation

/// The magnifier peek: one eye shuts while the other swells and comes forward, as if pressed to a
/// glass to get a better look at you; it scans, then the eyes swap, then it settles back.
enum BiscuitPeek {
    static let seconds = 3.1

    /// Keyframes: (time, left eye open, right eye open, which eye is big: -1 left … 1 right, lean).
    private static let keys: [(t: Double, side: Double, lean: Double)] = [
        (0.00, 0, 0), (0.38, 1, 1), (1.20, 1, 1), (1.62, -1, 1), (2.45, -1, 1), (3.10, 0, 0)
    ]

    private static func smooth(_ x: Double) -> Double { let x = min(1, max(0, x)); return x * x * (3 - 2 * x) }

    /// The side of the big eye and how far forward Biscuit leans, at `t`.
    static func sample(at t: Double) -> (side: Double, lean: Double) {
        guard let next = keys.firstIndex(where: { $0.t > t }), next > 0 else { return (0, 0) }
        let a = keys[next - 1], b = keys[next]
        let u = smooth((t - a.t) / (b.t - a.t))
        return (a.side + (b.side - a.side) * u, a.lean + (b.lean - a.lean) * u)
    }

    static func apply(at t: Double, mix: Double, glasses: Bool, scene: BiscuitScene, to objects: inout [VectorObject]) {
        guard let names = scene.bindings.nameToObject["Noop Aura"], mix > 0 else { return }
        let (side, lean) = sample(at: t)
        // A slow scan while the big eye looks, as if moving the glass over the screen.
        let scan = sin(t * 2.6) * 5 * abs(side)
        func set(_ node: String, _ key: String, _ change: (Double) -> Double, rest: Double) {
            guard let id = names[node], objects.indices.contains(id) else { return }
            let value = objects[id].values[key] ?? rest
            objects[id].values[key] = value + (change(value) - value) * mix
        }
        // Positive side: the right eye is the big one and the left is shut.
        let rightBig = max(0, side), leftBig = max(0, -side)
        for (node, big, shut, toward) in [("Aura eye right", rightBig, leftBig, -1.0), ("Aura eye left", leftBig, rightBig, 1.0)] {
            // Behind glasses the lens does the magnifying, so the eye stays inside its rim.
            let grow = 1 + (glasses ? 0.38 : 0.62) * big
            set(node, "scaleX", { $0 * grow * (1 - 0.15 * shut) }, rest: 1)
            set(node, "scaleY", { $0 * grow * (1 - 0.94 * shut) }, rest: 1)
            // The big eye drifts toward the middle of the face, so it reads as one eye up close.
            set(node, "x", { $0 + toward * 3 * big + scan * big }, rest: 0)
            set(node, "y", { $0 + 3 * big }, rest: 0)
        }
        // The head turns to bring the looking eye to the front: the face slides that way across the
        // body, the body narrows a little as it turns, and it tips toward the eye.
        set("Aura eyes", "x", { $0 - 22 * side }, rest: 0)
        set("Aura eyes", "scaleX", { $0 * (1 - 0.1 * abs(side)) }, rest: 1)
        // Glasses ride the face, and the lens over the looking eye swells with it: a magnifier.
        set("Outfit glasses", "x", { $0 - 22 * side }, rest: 0)
        set("Outfit glasses", "scaleX", { $0 * (1 - 0.1 * abs(side)) }, rest: 1)
        for (lens, big, toward) in [("Glasses right", rightBig, -1.0), ("Glasses left", leftBig, 1.0)] {
            set(lens, "scaleX", { $0 * (1 + 0.62 * big) }, rest: 1)
            set(lens, "scaleY", { $0 * (1 + 0.62 * big) }, rest: 1)
            set(lens, "x", { $0 + toward * 3 * big + scan * big }, rest: 0)
            set(lens, "y", { $0 + 1 * big }, rest: 0)
        }
        // Hats turn with the head, a little less than the face.
        for hat in ["Outfit crown", "Outfit nightcap", "Outfit coach", "Outfit cap", "Outfit witch", "Outfit santa", "Outfit flower", "Outfit headphones"] { set(hat, "x", { $0 - 10 * side }, rest: 0) }
        // Leaning in: a touch bigger and lower.
        set("Reaction", "scaleX", { $0 * (1 + 0.05 * lean - 0.05 * abs(side)) }, rest: 1)
        set("Reaction", "scaleY", { $0 * (1 + 0.05 * lean) }, rest: 1)
        set("Reaction", "y", { $0 + 4 * lean }, rest: 0)
        set("Reaction", "x", { $0 - 9 * side }, rest: 0)
        set("Reaction", "rotation", { $0 - 0.12 * side }, rest: 0)
    }
}
