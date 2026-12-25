import Foundation

/// The angles a gym bench is usually set to, and the exercises one is worth noting for.
public enum BenchAngle {
    public static let choices = [-30, -15, 0, 15, 30, 45, 60, 75, 90]

    private static let lowerBody: Set<String> = ["quadriceps", "glutes", "hamstrings", "adductors", "abductors", "calves"]

    /// Upper-body lifts with a weight that use a bench, or say so in their name.
    public static func applies(to exercise: TrainingExercise) -> Bool {
        guard exercise.mode == .weightReps, !lowerBody.contains(exercise.primaryMuscleId ?? "") else { return false }
        if exercise.equipmentIds.contains("bench") { return true }
        let words = exercise.title.lowercased().split { !$0.isLetter }
        return words.contains { $0 == "bench" || $0 == "incline" || $0 == "decline" }
    }
}
