import Foundation

/// Where an exercise's picture is: the app ships every still and clip, so nothing is downloaded.
public enum ExerciseMediaPolicy {
    /// The catalogue number the app's bundled stills and clips are filed under
    /// (`ExerciseMedia/still/<id>.webp`, `ExerciseMedia/clip/<id>.mp4`): openGym kept ExerciseDB's numbers,
    /// so one id space covers both catalogues. A starter resolves through its ExerciseDB media reference.
    public static func bundledId(for exercise: TrainingExercise) -> String? {
        switch exercise.source {
        case .openGym, .exerciseDB: return exercise.sourceId
        case .noop where exercise.id.hasPrefix("aura:"):
            return exercise.sourceId.flatMap { AuraExerciseCatalog.mediaNumbers[$0] }
        default:
            let key = exercise.id.replacingOccurrences(of: "noop:", with: "")
            guard let media = TrainingStarterCatalog.mediaReferences[key] ?? exercise.mediaId else { return nil }
            return BundledExerciseCatalog.exercises.first { $0.mediaId == media }?.sourceId
        }
    }

    /// The full-HD clip shipped for this exercise (`ExerciseMedia/hq/<name>.mp4`, 16:9), when Gym visual's
    /// high-quality set has one. `exercise-hq-clips.json` maps each matched exercise id to its clip (every
    /// clip was checked against a frame); an unmatched exercise sharing a matched one's catalogue number falls
    /// back to that number's clip, since one number means one movement.
    public static func hqClipName(for exercise: TrainingExercise) -> String? {
        HQClips.table.byExercise[exercise.id] ?? bundledId(for: exercise).flatMap { HQClips.table.byNumber[$0] }
    }

    /// Every full-HD clip for this exercise: the main one first, then other takes of the same movement (another
    /// camera angle or render), so the guide can offer each.
    public static func hqClipNames(for exercise: TrainingExercise) -> [String] {
        guard let main = hqClipName(for: exercise) else { return [] }
        return [main] + (HQClips.table.alternates?[exercise.id] ?? []).filter { $0 != main }
    }

    /// Exercise ids the clip map names, for tests.
    static var hqMappedExerciseIds: Set<String> {
        Set(HQClips.table.byExercise.keys).union((HQClips.table.alternates ?? [:]).keys)
    }

    private struct HQClips: Decodable {
        let byNumber: [String: String]
        let byExercise: [String: String]
        let alternates: [String: [String]]?

        static let table: HQClips = {
            guard let url = Bundle.module.url(forResource: "exercise-hq-clips", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let table = try? JSONDecoder().decode(HQClips.self, from: data) else {
                return HQClips(byNumber: [:], byExercise: [:], alternates: nil)
            }
            return table
        }()
    }
}
