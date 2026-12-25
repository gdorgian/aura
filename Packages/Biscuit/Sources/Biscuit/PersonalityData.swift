import Foundation

struct VectorObject: Codable, Sendable {
    let type: String
    var values: [String: Double]
}

struct PersonalityArtboard: Codable, Sendable {
    let name: String
    let width: Double
    let height: Double
    let objects: [VectorObject]
    let animations: [PersonalityAnimation]

    func animation(named name: String) -> PersonalityAnimation? {
        // Duplicate names occur in the source. Prefer the last nonempty timeline.
        animations.last { $0.name == name && !$0.tracks.isEmpty }
    }
}

struct PersonalityAnimation: Codable, Sendable {
    let name: String
    let fps: Double
    let duration: Double
    let speed: Double
    let loop: Int
    let start: Double
    let end: Double
    let quantize: Bool
    let tracks: [AnimationTrack]
    var seconds: Double { (end - start) / fps / max(speed, 0.0001) }

    func frame(at seconds: Double, looping: Bool) -> Double {
        let span = end - start
        guard span > 0 else { return start }
        var offset = max(0, seconds) * fps * speed
        if looping && loop != 0 {
            if loop == 2 {
                offset.formTruncatingRemainder(dividingBy: span * 2)
                if offset > span { offset = span * 2 - offset }
            } else {
                offset.formTruncatingRemainder(dividingBy: span)
            }
        } else { offset = min(span, offset) }
        let result = start + offset
        return quantize ? floor(result) : result
    }
}

struct AnimationTrack: Codable, Sendable {
    let object: Int
    let property: String
    let color: Bool
    let keys: [AnimationKey]
}

struct AnimationKey: Codable, Sendable {
    let frame: Double
    let value: Double
    let interpolation: Int
    let interpolator: Int
}

struct PersonalityLibrary: Sendable {
    let artboards: [PersonalityArtboard]
    static let result: Result<PersonalityLibrary, Error> = Result {
        guard let url = Bundle.module.url(forResource: "noop-aura", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return PersonalityLibrary(artboards: try JSONDecoder().decode(
            [PersonalityArtboard].self, from: Data(contentsOf: url)))
    }
    func artboard() -> PersonalityArtboard? { artboards.first }
}
