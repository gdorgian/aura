import XCTest
@testable import StrandTraining

final class StrandTrainingTests: XCTestCase {
    func testRoutineMoveKeepsSupersetTogether() {
        let group = UUID()
        var exercises = [
            RoutineExercise(exerciseId: "a", sets: [], supersetId: group),
            RoutineExercise(exerciseId: "b", sets: [], supersetId: group),
            RoutineExercise(exerciseId: "c", sets: []),
            RoutineExercise(exerciseId: "d", sets: []),
        ]
        RoutineEditing.move(&exercises, from: IndexSet(integer: 0), to: 4)
        XCTAssertEqual(exercises.map(\.exerciseId), ["c", "d", "a", "b"])
        XCTAssertEqual(exercises.suffix(2).compactMap(\.supersetId), [group, group])
    }

    func testRoutineCopyRegeneratesNestedIdentifiers() {
        let group = UUID()
        let original = TrainingRoutine(title: "Push", exercises: [
            RoutineExercise(exerciseId: "bench", sets: [.init(repsMin: 8, repsMax: 10)],
                            supersetId: group),
            RoutineExercise(exerciseId: "row", sets: [.init(repsMin: 8, repsMax: 10)],
                            supersetId: group),
        ])
        let copy = RoutineEditing.duplicate(original, title: "Push copy", now: 123)
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertNotEqual(copy.exercises[0].id, original.exercises[0].id)
        XCTAssertNotEqual(copy.exercises[0].sets[0].id, original.exercises[0].sets[0].id)
        XCTAssertEqual(copy.exercises[0].supersetId, copy.exercises[1].supersetId)
        XCTAssertNotEqual(copy.exercises[0].supersetId, group)
        XCTAssertEqual(copy.exercises.map(\.exerciseId), ["bench", "row"])
    }
    func testReviewedExerciseAnatomyCatalogueHasNoInvalidMappings() {
        XCTAssertEqual(ExerciseAnatomyCatalog.validationIssues(), [])
        XCTAssertGreaterThanOrEqual(ExerciseAnatomyCatalog.all.count, 45)
    }

    func testEveryBundledStarterExerciseHasReviewedDetailedAnatomy() {
        for exercise in TrainingStarterCatalog.exercises {
            let anatomy = TrainingMuscleProjection.anatomy(for: exercise)
            XCTAssertEqual(anatomy?.confidence, .reviewed, exercise.title)
        }
    }

    func testExerciseAnatomyResolvesProviderIdentityAndTranslatedAliasesOffline() throws {
        let provider = try XCTUnwrap(ExerciseAnatomyCatalog.resolve(
            title: "ignored", source: .noopNative, sourceId: "noop:barbell-bench-press"))
        XCTAssertEqual(provider.id, "barbell-bench-press")
        XCTAssertEqual(provider.primaryMuscleIds, ["chest"])

        let translated = try XCTUnwrap(ExerciseAnatomyCatalog.resolve(title: "Rumänisches Kreuzheben"))
        XCTAssertEqual(translated.id, "romanian-deadlift")
        XCTAssertEqual(Set(translated.primaryMuscleIds), Set(["glutes", "hamstrings"]))
        XCTAssertTrue(translated.stabilizerMuscleIds.contains("lats"))
    }

    func testStabilizersNeverOverlapCreditedMusclesInReviewedEntry() throws {
        let row = try XCTUnwrap(ExerciseAnatomyCatalog.resolve(title: "Face Pull"))
        let credited = Set(row.primaryMuscleIds + row.secondaryMuscleIds)
        XCTAssertTrue(credited.isDisjoint(with: row.stabilizerMuscleIds))
    }

    func testCatalogueArchiveRequiresVersionAndKeepsRightsMetadata() throws {
        let rights = ExerciseContentRights(provider: "Local pack", licence: "MIT",
                                           allowsOfflineCache: true, allowsRedistribution: true)
        let archive = ExerciseCatalogArchive(provider: "Local pack", rights: rights,
            exercises: [TrainingExercise(id: "local:squat", title: "Squat", mode: .weightReps)])
        let decoded = try ExerciseCatalogArchive.decode(JSONEncoder().encode(archive))
        XCTAssertEqual(decoded.rights, rights)
        XCTAssertEqual(decoded.exercises.first?.id, "local:squat")

        let future = ExerciseCatalogArchive(formatVersion: 2, provider: "Future", rights: rights, exercises: [])
        XCTAssertThrowsError(try ExerciseCatalogArchive.decode(JSONEncoder().encode(future)))
    }

    func testEffortScalesShareProximity() {
        XCTAssertEqual(TrainingEffortRating(scale: .rpe, value: 8)?.proximityToFailure, 0.6)
        XCTAssertEqual(TrainingEffortRating(scale: .rir, value: 2)?.proximityToFailure, 0.6)
        XCTAssertNil(TrainingEffortRating(scale: .rpe, value: 11))
    }

    func testDayOverrideReplacesWeekWithoutMutatingIt() {
        let a = TrainingRoutine(title: "Push")
        let b = TrainingRoutine(title: "Pull")
        let plan = TrainingPlan(routines: [a, b], schedule: [.monday: [a.id]],
                                overrides: [.init(day: "2026-09-14", routineIds: [b.id])])
        XCTAssertEqual(plan.effectiveRoutineIds(day: "2026-09-14", weekday: .monday), [b.id])
        XCTAssertEqual(plan.effectiveRoutineIds(day: "2026-09-21", weekday: .monday), [a.id])
    }

    func testDraftRoundTripKeepsBackdatedEndAndOldDraftCanOmitIt() throws {
        let draft = WorkoutDraft(title: "Past", startedAt: 100, plannedDay: "1970-01-01",
                                 plannedEndTs: 3_700)
        let decoded = try JSONDecoder().decode(WorkoutDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(decoded.plannedEndTs, 3_700)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as? [String: Any])
        object.removeValue(forKey: "plannedEndTs")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(try JSONDecoder().decode(WorkoutDraft.self, from: legacy).plannedEndTs)
    }

    func testLegacyDraftDecodesWithoutLifecycleAndSetSemantics() throws {
        let origin = UUID()
        let cluster = UUID()
        let draft = WorkoutDraft(
            title: "Interrupted", startedAt: 100, plannedDay: "1970-01-01",
            exercises: [.init(exerciseId: "row", sets: [
                .init(id: origin, index: 0, weightKg: 50, reps: 8, clusterId: cluster),
                .init(index: 1, intensifier: .restPause, weightKg: 50, reps: 3,
                      clusterId: cluster, parentSetId: origin, segmentIndex: 1)
            ], equipmentSnapshot: .init(equipmentIds: ["cable"], loadSemantics: .machineValue))],
            cursor: .init(exerciseId: UUID(), setId: origin),
            timer: .init(kind: .rest, startedAtTs: 110, endsAtTs: 170),
            interruptionReason: .appBackgrounded, lifecycleVersion: 2)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(draft)) as? [String: Any])
        ["cursor", "timer", "interruptionReason", "lifecycleVersion"].forEach {
            object.removeValue(forKey: $0)
        }
        var exercises = try XCTUnwrap(object["exercises"] as? [[String: Any]])
        exercises[0].removeValue(forKey: "equipmentSnapshot")
        var sets = try XCTUnwrap(exercises[0]["sets"] as? [[String: Any]])
        for index in sets.indices {
            ["targetDurationS", "clusterId", "parentSetId", "segmentIndex"].forEach {
                sets[index].removeValue(forKey: $0)
            }
        }
        exercises[0]["sets"] = sets
        object["exercises"] = exercises

        let legacy = try JSONDecoder().decode(WorkoutDraft.self,
            from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(legacy.cursor)
        XCTAssertNil(legacy.timer)
        XCTAssertNil(legacy.interruptionReason)
        XCTAssertNil(legacy.lifecycleVersion)
        XCTAssertNil(legacy.exercises[0].equipmentSnapshot)
        XCTAssertNil(legacy.exercises[0].sets[1].parentSetId)
    }

    func testTimedSetAndTimerKeepTargetSeparateFromResult() throws {
        var set = NativeWorkoutSet(index: 0, targetDurationS: 60, durationS: 53)
        set.isCompleted = true
        let timer = WorkoutTimerState(kind: .timedSet, exerciseId: UUID(), setId: set.id,
                                      startedAtTs: 100, endsAtTs: 160, pausedRemainingSeconds: 7)
        let draft = WorkoutDraft(title: "Core", startedAt: 90, plannedDay: "1970-01-01",
                                 exercises: [.init(exerciseId: "plank", sets: [set])], timer: timer)
        let decoded = try JSONDecoder().decode(WorkoutDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(decoded.exercises[0].sets[0].targetDurationS, 60)
        XCTAssertEqual(decoded.exercises[0].sets[0].durationS, 53)
        XCTAssertEqual(decoded.timer, timer)
    }

    func testLinearAndDoubleProgression() {
        let success = ProgressionSession(weightKg: 100, completedReps: [6, 6, 6],
                                         targetReps: [6, 6, 6])
        var config = ProgressionConfiguration(policy: .linear, weightIncrementKg: 2.5)
        XCTAssertEqual(TrainingProgressionEngine.next(configuration: config, history: [success],
                                                       mode: .weightReps).weightKg, 102.5)
        config.policy = .doubleProgression
        config.repsMin = 6
        config.repsMax = 10
        let top = ProgressionSession(weightKg: 100, completedReps: [10, 10, 10],
                                     targetReps: [10, 10, 10])
        let prescription = TrainingProgressionEngine.next(configuration: config, history: [top],
                                                           mode: .weightReps)
        XCTAssertEqual(prescription.weightKg, 102.5)
        XCTAssertEqual(prescription.reps, 6)
        XCTAssertEqual(prescription.reason, .topOfRepRange)
    }

    func testBodyweightProgressesRepsThenSets() {
        let config = ProgressionConfiguration(policy: .linear, repsMin: 6, repsMax: 10,
                                              bodyweightMaxSets: 4)
        let top = ProgressionSession(weightKg: nil, completedReps: [10, 10, 10],
                                     targetReps: [10, 10, 10])
        let p = TrainingProgressionEngine.next(configuration: config, history: [top],
                                               mode: .bodyweightReps)
        XCTAssertEqual(p.reps, 6)
        XCTAssertEqual(p.setCount, 4)
        XCTAssertEqual(p.reason, .addSet)
    }

    func testGreyskullExceptionalAMRAPDoublesIncrement() {
        let config = ProgressionConfiguration(policy: .greyskullLP, weightIncrementKg: 2.5)
        let session = ProgressionSession(weightKg: 80, completedReps: [5, 5, 11],
                                         targetReps: [5, 5, 5])
        let p = TrainingProgressionEngine.next(configuration: config, history: [session],
                                               mode: .weightReps)
        XCTAssertEqual(p.weightKg, 85)
        XCTAssertEqual(p.reason, .exceptionalAMRAP)
    }

    func testDeloadAfterConfiguredFailures() {
        let config = ProgressionConfiguration(policy: .linear, weightIncrementKg: 2.5,
                                              failuresBeforeDeload: 2, deloadFactor: 0.9)
        let failed = ProgressionSession(weightKg: 100, completedReps: [4], targetReps: [5])
        let p = TrainingProgressionEngine.next(configuration: config, history: [failed, failed],
                                               mode: .weightReps)
        XCTAssertEqual(p.weightKg, 90)
        XCTAssertEqual(p.reason, .stalledDeload)
    }

    func testRoutineAndWorkoutPreviewsUseSameCreditsAndExcludeStabilizers() {
        let exercise = TrainingExercise(id: "noop:barbell-bench-press", title: "Bench Press",
                                        mode: .weightReps, source: .noop,
                                        sourceId: "noop:barbell-bench-press")
        let planned = RoutineExercise(exerciseId: exercise.id, sets: [
            .init(phase: .warmup), .init(), .init(), .init()
        ])
        let routine = TrainingRoutine(title: "Push", exercises: [planned])
        let preview = TrainingMuscleProjection.routine(routine, exercises: [exercise.id: exercise])
        XCTAssertEqual(preview["chest"], 3)
        XCTAssertEqual(preview["triceps"], 1.5)
        XCTAssertNil(preview["serratus"])

        var complete = NativeWorkoutSet(index: 0, weightKg: 80, reps: 8)
        complete.isCompleted = true
        let incomplete = NativeWorkoutSet(index: 1, weightKg: 80, reps: 8)
        let workout = NativeWorkout(id: UUID(), title: "Push", startedAt: 1, endedAt: 2,
                                    plannedDay: "1970-01-01", routineIds: [],
                                    exercises: [.init(exerciseId: exercise.id,
                                                      sets: [complete, incomplete])], tracker: nil)
        let summary = TrainingMuscleProjection.workout(workout, exercises: [exercise.id: exercise])
        XCTAssertEqual(summary["chest"], 1)
        XCTAssertEqual(summary["triceps"], 0.5)
        XCTAssertNil(summary["serratus"])
    }

    func testSourceCapabilitiesRoundTrip() throws {
        let value: TrainingSourceCapabilities = [.workoutEnvelope, .heartRate, .distance]
        let decoded = try JSONDecoder().decode(TrainingSourceCapabilities.self,
                                               from: JSONEncoder().encode(value))
        XCTAssertEqual(decoded, value)
    }

    func testWarmupPlannerNeverReachesFirstWorkSetAndSkipsBodyweight() {
        let ramp = WarmupPlanner.suggestedSets(firstWorkSetKg: 100, mode: .weightReps,
                                                incrementKg: 2.5, count: 3)
        XCTAssertEqual(ramp.count, 3)
        XCTAssertTrue(ramp.allSatisfy { ($0.targetWeightKg ?? .infinity) < 100 })
        XCTAssertTrue(WarmupPlanner.suggestedSets(firstWorkSetKg: 100, mode: .bodyweightReps,
                                                   incrementKg: 2.5).isEmpty)
    }

    func testProgressionPreservesAnOffGridLoadAndOnlyUsesExplicitEffortTarget() {
        let success = ProgressionSession(weightKg: 101, completedReps: [6], targetReps: [6])
        let linear = ProgressionConfiguration(policy: .linear, weightIncrementKg: 2.5)
        XCTAssertEqual(TrainingProgressionEngine.next(configuration: linear, history: [success],
                                                       mode: .weightReps).weightKg, 103.5)

        let hard = ProgressionSession(weightKg: 100, completedReps: [6], targetReps: [6],
                                      efforts: [TrainingEffortRating(scale: .rpe, value: 10)!])
        XCTAssertEqual(TrainingProgressionEngine.next(configuration: linear, history: [hard],
                                                       mode: .weightReps).reason, .successfulSession)
        var capped = linear
        capped.targetEffort = TrainingEffortRating(scale: .rpe, value: 8)
        XCTAssertEqual(TrainingProgressionEngine.next(configuration: capped, history: [hard],
                                                       mode: .weightReps).reason, .repeatTarget)
    }
}
