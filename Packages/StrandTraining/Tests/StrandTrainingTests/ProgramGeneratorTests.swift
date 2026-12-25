import XCTest
@testable import StrandTraining

final class ProgramGeneratorTests: XCTestCase {

    private let fullGym: Set<ProgramGenerator.Equipment> = Set(ProgramGenerator.Equipment.allCases)

    func testSplitFollowsDaysPerWeek() {
        func titles(_ days: Int, _ level: ProgramGenerator.Level = .intermediate) -> [String] {
            ProgramGenerator.generate(.init(goal: .muscle, level: level, daysPerWeek: days, minutes: 60, equipment: fullGym))
                .days.map(\.title)
        }
        XCTAssertEqual(titles(2), ["Full body A", "Full body B"])
        XCTAssertEqual(titles(3), ["Full body A", "Full body B", "Full body C"])
        XCTAssertEqual(titles(3, .advanced), ["Push", "Pull", "Legs"])
        XCTAssertEqual(titles(4), ["Upper A", "Lower A", "Upper B", "Lower B"])
        XCTAssertEqual(titles(6).count, 6)
    }

    func testSessionLengthSetsHowManyExercisesADayKeeps() {
        let short = ProgramGenerator.generate(.init(goal: .muscle, level: .intermediate, daysPerWeek: 4, minutes: 30, equipment: fullGym))
        let long = ProgramGenerator.generate(.init(goal: .muscle, level: .intermediate, daysPerWeek: 4, minutes: 75, equipment: fullGym))
        XCTAssertTrue(short.days.allSatisfy { $0.exercises.count <= 4 })
        XCTAssertGreaterThan(long.days[0].exercises.count, short.days[0].exercises.count)
        XCTAssertTrue(short.days[0].exercises.first?.compound ?? false, "compounds come first and survive the cut")
    }

    func testOnlyEquipmentAtHandIsUsed() {
        let p = ProgramGenerator.generate(.init(goal: .general, level: .beginner, daysPerWeek: 3, minutes: 45, equipment: []))
        let all = p.days.flatMap(\.exercises)
        XCTAssertFalse(all.isEmpty)
        for e in all {
            let option = ProgramGenerator.options.first { $0.id == e.id }!
            XCTAssertTrue(option.needs.contains { $0.isEmpty }, "\(e.title) needs equipment that is not there")
        }
    }

    func testSparedJointsAreNotLoaded() {
        let p = ProgramGenerator.generate(.init(goal: .strength, level: .intermediate, daysPerWeek: 4, minutes: 60,
                                                equipment: fullGym, spare: [.lowerBack, .knee]))
        for e in p.days.flatMap(\.exercises) {
            let option = ProgramGenerator.options.first { $0.id == e.id }!
            XCTAssertTrue(option.loads.isDisjoint(with: [.lowerBack, .knee]), "\(e.title) loads a spared joint")
        }
        XCTAssertFalse(p.days.flatMap(\.exercises).contains { $0.id == "back-squat" || $0.id == "deadlift" })
    }

    func testPrescriptionFollowsGoalAndTheFirstLiftWarmsUp() {
        let strength = ProgramGenerator.generate(.init(goal: .strength, level: .intermediate, daysPerWeek: 4, minutes: 60, equipment: fullGym))
        let first = strength.days[0].exercises[0]
        XCTAssertEqual(first.plan.sets.filter { $0.phase == .warmup }.count, 2)
        let work = first.plan.sets.filter { $0.phase == .work }
        XCTAssertGreaterThanOrEqual(work.count, 4)
        XCTAssertEqual(work.first?.repsMax, 6)
        XCTAssertEqual(first.plan.progression?.policy, .doubleProgression)
        let general = ProgramGenerator.generate(.init(goal: .general, level: .beginner, daysPerWeek: 4, minutes: 60, equipment: fullGym))
        XCTAssertEqual(general.days[0].exercises[0].plan.sets.filter { $0.phase == .work }.count, 2, "beginners do a set less on compounds")
    }

    func testFocusAddsSetsAndEveryGroupIsTrained() {
        let base = ProgramGenerator.generate(.init(goal: .muscle, level: .intermediate, daysPerWeek: 4, minutes: 60, equipment: fullGym))
        let focused = ProgramGenerator.generate(.init(goal: .muscle, level: .intermediate, daysPerWeek: 4, minutes: 60,
                                                      equipment: fullGym, focus: [.chest]))
        XCTAssertGreaterThan(focused.weeklySets[.chest] ?? 0, base.weeklySets[.chest] ?? 0)
        for days in 2...6 {
            for goal in [ProgramGenerator.Goal.muscle, .strength] {
                let p = ProgramGenerator.generate(.init(goal: goal, level: .intermediate, daysPerWeek: days, minutes: 60, equipment: fullGym))
                for g in ProgramGenerator.majorGroups {
                    XCTAssertGreaterThanOrEqual(p.weeklySets[g] ?? 0, 10, "\(days)-day \(goal): \(g) under ten sets")
                }
                XCTAssertTrue(p.days.flatMap(\.exercises).allSatisfy { ProgramGenerator.workSets($0) <= 5 })
            }
        }
    }

    func testTheSameAnswersGiveTheSameProgram() {
        let input = ProgramGenerator.Input(goal: .muscle, level: .advanced, daysPerWeek: 5, minutes: 75, equipment: fullGym)
        XCTAssertEqual(ProgramGenerator.generate(input), ProgramGenerator.generate(input))
    }

    /// With only dumbbells a leg compound keeps the small step; a barbell one takes 5 kg (openGym #1659).
    func testHandHeldLegLiftsKeepTheSmallStep() {
        let lunge = ProgramGenerator.options.first { $0.id == "lunge" }!
        XCTAssertEqual(ProgramGenerator.weightStep(lunge, equipment: [.dumbbell]), 2.5)
        let rdl = ProgramGenerator.options.first { $0.id == "romanian-deadlift" }!
        XCTAssertEqual(ProgramGenerator.weightStep(rdl, equipment: [.dumbbell]), 2.5)
        XCTAssertEqual(ProgramGenerator.weightStep(rdl, equipment: [.barbell, .dumbbell]), 5)
    }

    // MARK: The finer choices

    private func program(_ extras: ProgramGenerator.Extras, level: ProgramGenerator.Level = .intermediate, days: Int = 4,
                         equipment: Set<ProgramGenerator.Equipment>? = nil) -> ProgramGenerator.Program {
        ProgramGenerator.generate(.init(goal: .muscle, level: level, daysPerWeek: days, minutes: 75,
                                        equipment: equipment ?? fullGym, extras: extras))
    }

    func testDefaultExtrasChangeNothingAndOthersKeepTheVolume() {
        let base = ProgramGenerator.generate(.init(goal: .muscle, level: .intermediate, daysPerWeek: 4, minutes: 75, equipment: fullGym))
        XCTAssertEqual(program(.init()), base)
        let all = program(.init(warmups: .bigLifts, lastSetToFailure: true, dropSets: true, supersets: true, coolDown: true))
        XCTAssertEqual(all.weeklySets, base.weeklySets, "none of them is another working set")
        XCTAssertEqual(all.days.map { Set($0.exercises.map(\.id)).subtracting([ProgramGenerator.coolDownID]) },
                       base.days.map { Set($0.exercises.map(\.id)) })
    }

    func testWarmups() {
        func counts(_ w: ProgramGenerator.Extras.Warmups) -> [Int] {
            program(.init(warmups: w)).days[0].exercises.map { $0.plan.sets.filter { $0.phase == .warmup }.count }
        }
        XCTAssertTrue(counts(.none).allSatisfy { $0 == 0 })
        XCTAssertEqual(counts(.firstLift).reduce(0, +), 2)
        XCTAssertGreaterThan(counts(.bigLifts).filter { $0 == 1 }.count, 0)
        XCTAssertEqual(counts(.bigLifts)[0], 2)
    }

    func testABeginnerNeverFailsOrDropsACompound() {
        for level in ProgramGenerator.Level.allCases {
            for days in 2...6 {
                let p = program(.init(lastSetToFailure: true, dropSets: true), level: level, days: days)
                for e in p.days.flatMap(\.exercises) {
                    let hard = e.plan.sets.filter { $0.intensifier != .none }
                    XCTAssertLessThanOrEqual(hard.count, 1)
                    XCTAssertTrue(hard.isEmpty || e.plan.sets.last == hard[0], "only the last set")
                    if e.compound {
                        XCTAssertFalse(hard.contains { $0.intensifier == .dropSet })
                        if level == .beginner { XCTAssertTrue(hard.isEmpty, e.title) }
                        if ["back-squat", "front-squat", "goblet-squat", "deadlift", "romanian-deadlift", "barbell-row",
                            "barbell-bench-press", "overhead-press"].contains(e.id) { XCTAssertTrue(hard.isEmpty, e.title) }
                    }
                }
                XCTAssertTrue(p.days.flatMap(\.exercises).contains { $0.plan.sets.contains { $0.intensifier == .dropSet } })
            }
        }
    }

    func testSupersetsPairMovesThatShareNoMuscle() {
        for days in 2...6 {
            for kit in [fullGym, [.dumbbell, .bench], []] {
                let p = program(.init(supersets: true), days: days, equipment: kit)
                for day in p.days {
                    let groups = Dictionary(grouping: day.exercises.indices.filter { day.exercises[$0].plan.supersetId != nil },
                                            by: { day.exercises[$0].plan.supersetId! })
                    for pair in groups.values {
                        XCTAssertEqual(pair.count, 2)
                        XCTAssertEqual(pair[1], pair[0] + 1, "side by side")
                        let a = day.exercises[pair[0]], b = day.exercises[pair[1]]
                        XCTAssertTrue(Set(a.primaryMuscleIds + a.secondaryMuscleIds).isDisjoint(with: b.primaryMuscleIds + b.secondaryMuscleIds),
                                      "\(a.title) + \(b.title)")
                    }
                    XCTAssertNil(day.exercises.first?.plan.supersetId, "the day's main lift stands alone")
                }
                if kit == fullGym { XCTAssertTrue(p.days.contains { $0.exercises.contains { $0.plan.supersetId != nil } }) }
            }
        }
    }

    func testExcludedExercisesNeverComeBack() {
        let base = program(.init())
        let out = Set(base.days.flatMap(\.exercises).prefix(6).map(\.id))
        let p = program(.init(excluded: out))
        XCTAssertTrue(Set(p.days.flatMap(\.exercises).map(\.id)).isDisjoint(with: out))
        XCTAssertEqual(p.days.map(\.exercises.count), base.days.map(\.exercises.count), "another suitable one takes the place")
        // With every squat out, the slot is dropped and named, not filled with an excluded one.
        let squats = Set(ProgramGenerator.options.filter { $0.pattern == .squat }.map(\.id))
        XCTAssertTrue(program(.init(excluded: squats)).missing.contains("Squat"))
        XCTAssertEqual(Set(ProgramGenerator.choices(.init(goal: .muscle, level: .beginner, daysPerWeek: 3, minutes: 60, equipment: fullGym))
            .flatMap { $0.exercises.map(\.id) }), Set(ProgramGenerator.options.map(\.id)), "every exercise can be left out")
    }

    func testCoolDownClosesEveryDay() {
        let p = program(.init(coolDown: true))
        XCTAssertTrue(p.days.allSatisfy { $0.exercises.last?.id == ProgramGenerator.coolDownID })
        XCTAssertNotNil(TrainingExerciseLibrary.all.first { $0.title == p.days[0].exercises.last?.title })
    }
}
