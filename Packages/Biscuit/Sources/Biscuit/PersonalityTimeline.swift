import Foundation

/// Samples the extracted scalar, color and path-control-point tracks entirely in Swift.
enum PersonalityTimeline {
    static func apply(_ animation: PersonalityAnimation?, at seconds: Double,
                      looping: Bool = false, mix: Double = 1,
                      to objects: inout [VectorObject]) {
        guard let animation, mix > 0 else { return }
        let frame = animation.frame(at: seconds, looping: looping)
        for track in animation.tracks where objects.indices.contains(track.object) {
            guard let value = sample(track, frame: frame, objects: objects) else { continue }
            let old = objects[track.object].values[track.property] ?? 0
            objects[track.object].values[track.property] = track.color
                ? colorLerp(old, value, mix)
                : old + (value - old) * mix
        }
    }

    static func sample(_ track: AnimationTrack, frame: Double,
                       objects: [VectorObject]) -> Double? {
        guard let first = track.keys.first, let last = track.keys.last else { return nil }
        if frame <= first.frame { return first.value }
        if frame >= last.frame { return last.value }
        guard let nextIndex = track.keys.firstIndex(where: { $0.frame >= frame }), nextIndex > 0 else {
            return last.value
        }
        let from = track.keys[nextIndex - 1], to = track.keys[nextIndex]
        if frame == to.frame { return to.value }
        if from.interpolation == 0 { return from.value }
        var t = (frame - from.frame) / (to.frame - from.frame)
        if objects.indices.contains(from.interpolator) {
            t = ease(t, using: objects[from.interpolator])
        }
        return track.color ? colorLerp(from.value, to.value, t) : from.value + (to.value - from.value) * t
    }

    static func colorLerp(_ from: Double, _ to: Double, _ t: Double) -> Double {
        let a = UInt32(clamping: Int64(from)), b = UInt32(clamping: Int64(to))
        var result: UInt32 = 0
        for shift in [0, 8, 16, 24] {
            let x = Double((a >> shift) & 255), y = Double((b >> shift) & 255)
            let channel = UInt32(min(255, max(0, (x + (y - x) * t).rounded(.towardZero))))
            result |= channel << shift
        }
        return Double(result)
    }

    static func ease(_ t: Double, using object: VectorObject) -> Double {
        let v = object.values
        if object.type == "CubicEaseInterpolator" {
            let x1 = v["x1"] ?? 0.42, x2 = v["x2"] ?? 0.58
            func bezier(_ u: Double, _ a: Double, _ b: Double) -> Double {
                3 * (1 - u) * (1 - u) * u * a + 3 * (1 - u) * u * u * b + u * u * u
            }
            // Monotonic x; bisection also handles near-vertical tangents safely.
            var lo = 0.0, hi = 1.0
            for _ in 0..<24 {
                let mid = (lo + hi) / 2
                if bezier(mid, x1, x2) < t { lo = mid } else { hi = mid }
            }
            return bezier((lo + hi) / 2, v["y1"] ?? 0, v["y2"] ?? 1)
        }
        if object.type == "ElasticInterpolator" {
            let amplitude = v["amplitude"] ?? 1
            let period = max(0.00001, v["period"] == 0 ? 0.5 : (v["period"] ?? 1))
            let s = amplitude < 1 ? period / 4 : period / (2 * .pi) * asin(1 / amplitude)
            func actualAmplitude(_ time: Double) -> Double {
                if amplitude < 1, abs(time) < abs(s), abs(s) > 0 {
                    let fraction = abs(time) / abs(s)
                    return amplitude * fraction + 1 - fraction
                }
                return amplitude
            }
            switch Int(v["easingValue"] ?? 1) {
            case 0:
                let time = t - 1
                return -actualAmplitude(time) * pow(2, 10 * time) * sin((-time - s) * 2 * .pi / period)
            case 2:
                let time = 2 * t - 1
                if time < 0 {
                    return -0.5 * actualAmplitude(time) * pow(2, 10 * time) * sin((-time - s) * 2 * .pi / period)
                }
                return 0.5 * actualAmplitude(time) * pow(2, -10 * time) * sin((time - s) * 2 * .pi / period) + 1
            default:
                return actualAmplitude(t) * pow(2, -10 * t) * sin((t - s) * 2 * .pi / period) + 1
            }
        }
        return t
    }
}
