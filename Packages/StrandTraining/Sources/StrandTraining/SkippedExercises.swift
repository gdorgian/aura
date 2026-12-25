import Foundation

/// An exercise the last workout planned and never did, kept with its plan so the next one can offer it.
public struct SkippedExercise: Codable, Equatable, Sendable {
    public var exercise: String
    public var plan: RoutineExercise

    public init(exercise: String, plan: RoutineExercise) {
        self.exercise = exercise
        self.plan = plan
    }
}

/// Which exercises a finished workout skipped, and which of them the next one offers.
public enum SkippedExercises {
    /// The skips of one workout, with the day it was done (a whole-day number).
    public struct Record: Codable, Equatable, Sendable {
        public var day: Int
        public var exercises: [SkippedExercise]

        public init(day: Int, exercises: [SkippedExercise]) {
            self.day = day
            self.exercises = exercises
        }
    }

    /// One line of the finished workout.
    public struct Line: Sendable {
        public var exercise: SkippedExercise
        public var setsDone: Int
        /// Another exercise was done in its place.
        public var swapped: Bool
        /// Added during the workout, not planned.
        public var added: Bool

        public init(exercise: SkippedExercise, setsDone: Int, swapped: Bool, added: Bool) {
            self.exercise = exercise
            self.setsDone = setsDone
            self.swapped = swapped
            self.added = added
        }
    }

    /// A skip older than this is not worth bringing up.
    static let keepDays = 14
    /// A workout cut short does not double the next one.
    static let most = 3

    /// Planned lines with no set done. A workout run lighter on purpose skips nothing.
    public static func skipped(_ lines: [Line], lighter: Bool) -> [SkippedExercise] {
        guard !lighter else { return [] }
        let done = Set(lines.filter { $0.setsDone > 0 }.map(\.exercise.exercise))
        return lines.filter { $0.setsDone == 0 && !$0.swapped && !$0.added && !done.contains($0.exercise.exercise) }
            .map(\.exercise)
    }

    /// What to offer at the start of the next workout: the skips it does not already plan, on their own
    /// (out of any superset), at most three.
    public static func offer(_ record: Record?, planned: [String], today: Int) -> [SkippedExercise] {
        guard let record, (0...keepDays).contains(today - record.day) else { return [] }
        var seen = Set(planned)
        return Array(record.exercises.filter { seen.insert($0.exercise).inserted }.prefix(most)).map {
            var item = $0
            item.plan.supersetId = nil
            return item
        }
    }
}
