#if os(iOS)
import SwiftUI
import StrandFitness
import StrandAnalytics
import UniformTypeIdentifiers
import Security
import WhoopStore
import StrandImport
import StrandTraining

// MARK: - lift-live

struct NoopLiftLiveScreen: View {
    var navigation: NoopNavigation
    let flow: NoopLiftFlowModel
    @Environment(Repository.self) private var repo
    @Environment(LiftSessionController.self) private var live
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var loadText = ""
    /// Ticks on each swap to a backup exercise, for its haptic.
    @State private var swapFeedback = 0
    @State private var repsText = ""
    @State private var showFinish = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var addingExercise = false
    @State private var vocabulary: [LiftExerciseRow] = []
    @State private var confirmDiscard = false
    @State private var ratingEffort = false
    /// The lifter's few words on the session, written as it is saved.
    @State private var reflection = ""
    @State private var sessionRpe = 6.0
    @State private var lastTime: [String: [Int: LiftSetCarry]] = [:]
    @State private var lastTimeFor: NoopLiftExerciseName?
    /// Each exercise's sets last time, in order, for the arrow beside each set done today.
    @State private var lastSets: [String: [SetTrend.Entry]] = [:]
    @FocusState private var focused: Field?
    @Environment(LiveState.self) private var heart
    @Environment(ProfileStore.self) private var profile
    /// The bpm under which a rest reads as ready: the top of the wearer's zone 1, read once per session.
    @State private var readyBelow: Int?
    @AppStorage(LiftSessionController.restAlertsKey) private var restAlerts = true
    @AppStorage(LiftSessionController.autoScrollKey) private var autoScroll = true
    @AppStorage(LiftSessionController.barKgKey) private var barKg = 20.0
    /// Every earlier session of each exercise on the sheet, for the records a set can break.
    @State private var priorHistory: [String: [LiftHistorySet]] = [:]
    @State private var celebration: NoopLiftCelebration?
    @State private var insightsFor: NoopFitnessExerciseChoice?
    /// The note of the routine this workout runs.
    @State private var routineNote: String?
    /// The exercise whose guide is open, from a tap on its picture.
    @State private var guideFor: NoopFitnessExerciseChoice?
    /// Sets said out loud. Nil where this iPhone can't hear the app's language on its own.
    @State private var voice: NoopLiftVoice?
    @State private var voiceChecked = false
    @State private var askingForVoice = false
    @Environment(\.scenePhase) private var scenePhase

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    private var presentation: LiftSessionController.Presentation? { live.presentation(system: units) }
    private var slot: LiftSlot? { live.engine?.currentSlot ?? live.engine?.nextPendingSlot }

    /// A rest after an exercise's last set: when it ends, and the exercise that comes next. Nil otherwise.
    private var restBeforeNextExercise: [Int]? {
        guard let engine = live.engine, case .resting(let rested, let endsAt) = engine.stage,
              let next = engine.slotAfter(rested), next.exerciseIndex != rested.exerciseIndex else { return nil }
        return [endsAt, next.exerciseIndex]
    }

    var body: some View {
        Group {
            if let engine = live.engine, let presentation, let slot,
               let item = engine.planItem(for: slot) {
                session(engine: engine, presentation: presentation, slot: slot, item: item)
            } else {
                noSession
            }
        }
        .task { await prepare() }
        .noopWorkoutScreenAwake(activity: "\(live.engine?.sets.count ?? 0)|\(live.engine?.stageStartedAt ?? 0)")
        .task(id: live.engine?.plan.count) { await loadPriorHistory() }
        .onChange(of: slot) { _, _ in syncFields() }
        // The mic never stays open behind another screen or app, and its set keeps its place in the plan.
        .onDisappear { voice?.cancel() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { voice?.cancel() } }
        .onChange(of: live.engine?.plannedWorkingSets) { _, _ in voice?.cancel() }
        .onChange(of: live.engine?.sets.count) { old, new in
            syncFields()
            if (new ?? 0) > (old ?? 0) { celebrateRecords() }
        }
        .alert("Lift not saved", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "Your session and its sets are still here. Try saving again.")
        }
    }

    private enum Field: Hashable { case weight, reps }

    private static func exerciseAnchor(_ index: Int) -> String { "lift-exercise-\(index)" }

    /// One warm-up step on the bar: 2.5 kg, or 5 lb.
    private var plateStepKg: Double { units == .metric ? 2.5 : LiftFormat.kilograms(fromDisplay: 5, system: units) }

    private func session(engine: LiftSessionEngine,
                         presentation: LiftSessionController.Presentation,
                         slot: LiftSlot,
                         item: LiftPlanItem) -> some View {
        ZStack(alignment: .bottom) {
            ScrollViewReader { scroll in
            // A split window (the iPhone Duo open): the exercises cut once, where the two sides come out most even;
            // the session bar keeps to the column after the fold.
            NoopScreen(bottomInset: 120, topInset: 54, columns: true) {
                NoopSpreadStack(spacing: 14) {
                    liveHeader(presentation)
                    if let offer = live.startOffer, engine.sets.isEmpty {
                        LiftStartOfferCard(offer: offer, navigation: navigation, stepKg: plateStepKg)
                            .transition(.opacity)
                    }
                    if !live.skippedOffer.isEmpty, engine.sets.isEmpty {
                        LiftSkippedOfferCard(exercises: live.skippedOffer).transition(.opacity)
                    }
                    if let routineNote { NoopRoutineNote(text: routineNote) }
                    ForEach(Array(engine.plan.enumerated()), id: \.offset) { index, line in
                        exerciseBlock(engine: engine, index: index, line: line, current: slot,
                                      isResting: presentation.isResting)
                            .id(Self.exerciseAnchor(index))
                    }
                    Button { addingExercise = true } label: {
                        HStack(spacing: 8) {
                            NoopCanonicalGlyph(name: .plus, size: 14, color: NoopHTMLColor.inkSoft)
                            Text("Add exercise").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                        }
                        .frame(maxWidth: .infinity).frame(minHeight: 50)
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    Text("Warm-ups are left out of every figure. Sets you never reach are not saved.")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
                        .frame(maxWidth: .infinity).multilineTextAlignment(.center)
                }
            }
            // The next set is on another exercise — the other half of a superset, or the next line
            // once one is finished: bring it into view, so the lifter never hunts for the row to tap.
            // Not while a number is being typed, which would pull the field out from under the finger.
            .onChange(of: slot.exerciseIndex) { _, index in
                guard autoScroll, focused == nil else { return }
                noopWithAnimation(NoopMotion.swap) { scroll.scrollTo(Self.exerciseAnchor(index), anchor: UnitPoint(x: 0.5, y: 0.12)) }
            }
            // The last set of an exercise is done and its rest has run out: the next exercise comes up then,
            // ready for its first set, rather than only once that set is started.
            .task(id: restBeforeNextExercise) {
                guard let rest = restBeforeNextExercise else { return }
                let wait = rest[0] - LiftSessionController.unixNow
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled, !live.isPaused, autoScroll, focused == nil else { return }
                noopWithAnimation(NoopMotion.swap) { scroll.scrollTo(Self.exerciseAnchor(rest[1]), anchor: UnitPoint(x: 0.5, y: 0.12)) }
            }
            }
            // While a number is typed the keypad and its own bar (−, +, plates, Reps) own the bottom of
            // the screen: the session bar steps aside rather than sit on top of them, and returns with
            // the keyboard's own timing when the field is let go.
            if focused == nil {
                liveBar(engine: engine, presentation: presentation, slot: slot, item: item)
                    // Clear of the home indicator: this screen runs edge to edge, so the bar keeps the same
                    // distance from the bottom the tab bar does on every other screen.
                    .padding(.horizontal, 14).padding(.bottom, 26)
                    .modifier(NoopSecondPaneColumn(on: true))
                    .transition(.opacity.combined(with: .offset(y: 24)))
            }
        }
        .noopAnimation(NoopMotion.fade, value: focused == nil)
        // The session's state as light rising behind the bar: warm while a set is worked, cool at rest,
        // green once every set is done. Felt from the corner of the eye, before anything is read.
        .background {
            NoopLiftStateGlow(phase: NoopLiftSessionBar.phase(engine: engine, presentation: presentation))
        }
        .overlay(alignment: .top) {
            if let celebration {
                NoopLiftRecordBanner(celebration: celebration)
                    .padding(.horizontal, 14).padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { noopWithAnimation(NoopMotion.swap) { self.celebration = nil } }
            }
        }
        // A record set mid-session: the same proud double pop as a record run.
        .onChange(of: celebration?.id) { _, id in
            guard id != nil else { return }
            NoopHaptics.play(.newBest)
            NoopBiscuitStage.note(.best)
        }
        .sheet(item: $guideFor) { NoopFitnessExerciseDetail(choice: $0).noopSheet() }
        .sheet(item: $insightsFor) { choice in
            NoopFitnessExerciseDetail(choice: choice, initialTab: .records).noopSheet()
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) { keypadBar(slot: slot) }
        }
        .sheet(isPresented: $askingForVoice) {
            NoopPermissionPrimer(kind: .liftVoice) { voice?.input.requestAuthorization { _ in askingForVoice = false } }
        }
        .sheet(isPresented: $addingExercise) {
            NoopFitnessExercisePicker(yours: vocabulary) { choice in
                _ = live.addExercise(choice.name, primaryMuscle: choice.primary, secondaryMuscles: choice.secondaries)
            }
            .noopSheet()
        }
        .sheet(item: $lastTimeFor) { target in
            NoopLiftLastTimeSheet(exercise: target.name, sets: lastTime[target.name] ?? [:], units: units)
                .noopSheet([.medium])
        }
        .sheet(isPresented: $ratingEffort) {
            NoopLiftEffortSheet(rating: $sessionRpe, reflection: $reflection) {
                ratingEffort = false
                Task { await finish(includeShownValues: true) }
            }
            .noopSheet()
            .interactiveDismissDisabled(saving)
        }
        .alert("End the workout?", isPresented: $showFinish) {
            Button("Keep going", role: .cancel) { }
            Button("End workout") { ratingEffort = true }
        } message: {
            Text("The sets you completed are saved. Sets you never reached stay out of your record.")
        }
        .alert("Discard this workout?", isPresented: $confirmDiscard) {
            Button("Keep it", role: .cancel) { }
            Button("Discard", role: .destructive) {
                live.discard()
                navigation.replace(with: .fitness)
            }
        } message: {
            Text("Nothing from this session will be saved.")
        }
    }

    // MARK: Header

    private func liveHeader(_ presentation: LiftSessionController.Presentation) -> some View {
        HStack(alignment: .center, spacing: 10) {
            // The lift page opens as the only page, so stepping away lands on Fitness (4 Nov 2026).
            NoopLiveMinimizeButton { navigation.back(or: .fitness) }
            VStack(alignment: .leading, spacing: 1) {
                // The clock reads the wall clock once a second, because the session publishes nothing
                // between taps (upstream 12.0).
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(liftClock(liveElapsed(presentation, at: context.date), long: true))
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(live.isPaused ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                }
                HStack(spacing: 6) {
                    NoopSportIcon(sport: NoopSportIcon.strength, size: 13, color: NoopHTMLColor.warm)
                    Text(live.isPaused ? "Paused" : (live.programName ?? "Lift"))
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(live.isPaused ? NoopHTMLColor.copy : NoopHTMLColor.warm)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button {
                if live.engine?.allCompleted == true { ratingEffort = true } else { showFinish = true }
            } label: {
                Text("Finish").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk), ink: true))
                    .padding(.horizontal, 18).frame(minHeight: 40)
                    .background(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk)), in: Capsule())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .disabled(saving)
            Menu {
                Button { live.togglePause() } label: {
                    Label(live.isPaused ? String(localized: "Resume workout") : String(localized: "Pause workout"), systemImage: live.isPaused ? "play" : "pause")
                }
                Button { live.undo() } label: { Label("Undo last step", systemImage: "arrow.uturn.backward") }
                    .disabled(!(live.engine?.canUndo ?? false))
                Toggle(isOn: Binding(get: { restAlerts }, set: { on in
                    restAlerts = on
                    if on { LiftSessionController.askForRestAlertsIfUndecided() }
                    live.refreshRestAlert()
                })) {
                    Label("Alert when rest ends", systemImage: "bell")
                }
                if voiceChecked, voice == nil {
                    Button {} label: {
                        Text("No voice logging")
                        Text("This iPhone has no on-device speech for \(spokenLanguage).")
                        Image(systemName: "mic.slash")
                    }
                    .disabled(true)
                }
                Divider()
                Button(role: .destructive) { confirmDiscard = true } label: { Label("Discard workout", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.06), in: Circle())
                    .overlay(Circle().stroke(NoopHTMLColor.borderStrong, lineWidth: 0.5))
            }
        }
    }

    // MARK: Exercise

    private func exerciseBlock(engine: LiftSessionEngine, index: Int, line: LiftPlanItem,
                               current: LiftSlot, isResting: Bool) -> some View {
        let slots = engine.slots(forExercise: index)
        let working = slots.filter { !live.isWarmup($0) }
        let done = working.filter { engine.isCompleted($0) }.count
        let isCurrent = current.exerciseIndex == index
        let group = line.supersetGroup
        let next = engine.plan.indices.contains(index + 1) ? engine.plan[index + 1] : nil
        let ramp = live.warmupSuggestion(forExercise: index, incrementKg: plateStepKg)
        let coach = done < working.count ? coachNote(forExercise: index) : nil
        let trends = setTrends(slots, line: line)
        let offer = nextSetOffer(engine: engine, index: index, line: line)
        return VStack(alignment: .leading, spacing: 8) {
            if group != nil {
                supersetLabel(engine: engine, index: index, group: group)
            }
            HStack(spacing: 11) {
                if let choice = NoopFitnessExerciseChoice.lookup(line.exercise),
                   choice.definition.flatMap(ExerciseBundledMedia.still) != nil {
                    // The exercise's own picture, so each card reads at a glance; a tap opens its guide.
                    Button { guideFor = choice } label: {
                        NoopExerciseMedia(choice: choice, thumbnail: true, tile: 44)
                            .overlay(RoundedRectangle(cornerRadius: 44 * 0.26, style: .continuous)
                                .strokeBorder(NoopHTMLColor.warm.opacity(isCurrent ? 0.85 : 0), lineWidth: 1.5))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .noopAnimation(NoopMotion.swap, value: isCurrent)
                    .accessibilityLabel("How to do \(line.exercise)")
                } else {
                    NoopSportIcon(sport: NoopSportIcon.strength, size: 16, color: isCurrent ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                        .frame(width: 36, height: 36)
                        .background((isCurrent ? NoopHTMLColor.warm : Color.white).opacity(isCurrent ? 0.14 : 0.05),
                                    in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        insightsFor = .named(line.exercise, primary: line.primaryMuscle, secondaries: line.secondaryMuscles)
                    } label: {
                        Text(line.exercise.noopLocalized).font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityHint("Opens this exercise's records and history")
                    Text(exerciseMeta(line, done: done, of: working.count, warmups: slots.count - working.count))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
                }
                Spacer(minLength: 4)
                // The rests between this exercise's sets: hidden until asked for, as the sheet reads cleaner
                // without them; a tap shows the planned rest under each set, and the rest taken once done.
                let showsRests = restsShown.contains(line.exercise)
                Button {
                    noopWithAnimation(NoopMotion.swap) {
                        if showsRests { restsShown.remove(line.exercise) } else { restsShown.insert(line.exercise) }
                    }
                    restToggles += 1
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "timer").font(.system(size: 10.5, weight: .semibold))
                        Text(liftClock(line.restSec)).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                    }
                    .foregroundStyle(showsRests ? NoopHTMLColor.canvas : NoopHTMLColor.copy)
                    .padding(.horizontal, 9).frame(height: 26)
                    .background(showsRests ? NoopHTMLColor.inkSoft : Color.white.opacity(0.05), in: Capsule())
                    .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .sensoryFeedback(.selection, trigger: restToggles)
                .accessibilityLabel("Rest \(liftClock(line.restSec)) between sets")
                .accessibilityValue(showsRests ? "Shown under each set" : "Hidden")
                .accessibilityHint(showsRests ? "Hides the rests between sets" : "Shows the rests between sets")
                Menu {
                    Button { _ = live.addSet(toExercise: index) } label: { Label("Add a set", systemImage: "plus") }
                    Button { _ = live.removeSet(fromExercise: index) } label: { Label("Remove the last set", systemImage: "minus") }
                        .disabled(slots.count <= 1 || engine.isCompleted(slots.last ?? current))
                    Button { _ = live.insertWarmups(intoExercise: index, incrementKg: plateStepKg) } label: {
                        if let top = ramp.last?.targetWeightKg, let first = ramp.first?.targetWeightKg {
                            Label("Add \(ramp.count) warm-up sets, \(LiftFormat.shown(LiftFormat.display(fromKilograms: first, system: units)))–\(LiftFormat.shown(LiftFormat.display(fromKilograms: top, system: units))) \(LiftFormat.weightUnit(units))",
                                  systemImage: "flame")
                        } else {
                            Label("Add warm-up sets", systemImage: "flame")
                        }
                    }
                    .disabled(ramp.isEmpty)
                    Section {
                        if let next, group == nil || group != next.supersetGroup {
                            Button { live.linkSuperset(index) } label: {
                                Label("Superset with \(next.exercise)", systemImage: "link")
                            }
                        }
                        if group != nil {
                            Button { live.unlinkSuperset(index) } label: {
                                Label("Remove from superset", systemImage: "minus.circle")
                            }
                        }
                    }
                    Button { lastTimeFor = .init(name: line.exercise) } label: { Label("Last time", systemImage: "clock.arrow.circlepath") }
                    if let backup = engine.backup(forExercise: index) {
                        Button { swapToBackup(index, backup) } label: { Label("Swap to \(backup.noopLocalized)", systemImage: "arrow.left.arrow.right") }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.copy).frame(width: 32, height: 32).noopHitTarget()
                }
            }
            NoopExerciseNoteRow(exercise: line.exercise)
            if let backup = engine.backup(forExercise: index) {
                // A line already swapped no longer matches the exercise its routine planned.
                let swapped = line.routinePlan.map { NoopFitnessExerciseChoice.lookup(line.exercise)?.id != $0.exerciseId } ?? false
                backupPill(backup, index: index, swappedBack: swapped)
            }
            if let coach { coachLine(coach) }
            HStack(spacing: 8) {
                Text("SET").lineLimit(1).minimumScaleFactor(0.6).frame(width: 34, alignment: .leading)
                if isTimed(line) {
                    Text("TIME").frame(maxWidth: .infinity)
                } else {
                    Text(LiftFormat.weightUnit(units).uppercased()).frame(maxWidth: .infinity)
                    Text("REPS").frame(maxWidth: .infinity)
                }
                Color.clear.frame(width: 38, height: 1)
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(0.8).foregroundStyle(NoopQuietInk())
            .padding(.top, 4)
            ForEach(slots, id: \.self) { row in
                setRow(row, engine: engine, active: row == current && !isResting, trend: trends[row],
                       offer: offer?.slot == row ? offer : nil)
                restLine(after: row, engine: engine, isLast: row == slots.last)
            }
            HStack(spacing: 8) {
                if isCurrent, voice != nil, !live.isPaused, engine.planItem(for: current).map(isTimed) == false {
                    Button { listen(for: current) } label: {
                        Image(systemName: "mic.fill").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.warm)
                            .frame(width: 48, height: 36)
                            .background(NoopHTMLColor.warm.opacity(0.1), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                            .noopHitTarget()
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Say set \(current.setIndex)")
                    .accessibilityHint("Say the weight and the reps, then confirm them")
                }
                // This exercise over time: its records, best sets and history, one tap from the card.
                Button {
                    insightsFor = .named(line.exercise, primary: line.primaryMuscle, secondaries: line.secondaryMuscles)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chart.line.uptrend.xyaxis").font(.system(size: 11, weight: .semibold))
                        Text("Progression").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    }
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .frame(maxWidth: .infinity).frame(minHeight: 36)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityHint("Opens this exercise's records and history")
                Button { _ = live.addSet(toExercise: index) } label: {
                    HStack(spacing: 5) {
                        NoopCanonicalGlyph(name: .plus, size: 11, color: NoopHTMLColor.inkSoft)
                        Text("Add set").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    .frame(maxWidth: .infinity).frame(minHeight: 36)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
            .padding(.top, 4)
        }
        .padding(14)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
            .strokeBorder(isCurrent ? NoopHTMLColor.warm.opacity(0.28) : NoopHTMLColor.border, lineWidth: isCurrent ? 0.8 : 0.5))
        .overlay(alignment: .leading) {
            // A superset reads as one block: the same rail down every line in it.
            if group != nil {
                Capsule().fill(NoopHTMLColor.night).frame(width: 3).padding(.vertical, 20).offset(x: -1.5)
            }
        }
        .noopAnimation(NoopMotion.swap, value: group)
    }

    /// Above a superset line: which group it is in, and where the session goes after this line's set.
    private func supersetLabel(engine: LiftSessionEngine, index: Int, group: UUID?) -> some View {
        let members = engine.plan.indices.filter { engine.plan[$0].supersetGroup == group }
        let position = (members.firstIndex(of: index) ?? 0) + 1
        let letter = String(UnicodeScalar(UInt8(64 + min(26, supersetOrdinal(engine: engine, group: group)))))
        return HStack(spacing: 6) {
            Image(systemName: "link").font(.system(size: 10, weight: .bold))
            Text(members.count > 2 ? "CIRCUIT \(letter) · \(position) OF \(members.count)" : "SUPERSET \(letter) · \(position) OF \(members.count)")
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1)
        }
        .foregroundStyle(NoopHTMLColor.nightLight)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(members.count > 2
            ? "Circuit \(letter), exercise \(position) of \(members.count). One set of each, then the next round."
            : "Superset \(letter), exercise \(position) of \(members.count). Sets alternate between them.")
    }

    /// Supersets are lettered in the order they appear on the sheet: A, B, C.
    private func supersetOrdinal(engine: LiftSessionEngine, group: UUID?) -> Int {
        var seen: [UUID] = []
        for line in engine.plan { if let g = line.supersetGroup, !seen.contains(g) { seen.append(g) } }
        return (group.flatMap { seen.firstIndex(of: $0) } ?? 0) + 1
    }

    /// The planned backup, offered until the line's first set is logged: one tap when the machine is taken.
    private func backupPill(_ backup: String, index: Int, swappedBack: Bool) -> some View {
        Button { swapToBackup(index, backup) } label: {
            HStack(spacing: 7) {
                Image(systemName: swappedBack ? "arrow.uturn.backward" : "arrow.left.arrow.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.warm)
                    .contentTransition(.symbolEffect(.replace))
                Text(swappedBack ? "Back to" : "Taken? Swap to").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                Text(backup.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 11).frame(height: 30)
            .background(NoopHTMLColor.warm.opacity(0.1), in: Capsule())
            .overlay(Capsule().strokeBorder(NoopHTMLColor.warm.opacity(0.28), lineWidth: 0.75))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .sensoryFeedback(.impact(weight: .light), trigger: swapFeedback)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Swap to \(backup)")
        .accessibilityHint("Does the backup exercise instead, with the same sets and reps")
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
    }

    private func swapToBackup(_ index: Int, _ backup: String) {
        let choice = NoopFitnessExerciseChoice.lookup(backup)
        noopWithAnimation(NoopMotion.swap) {
            guard live.swapToBackup(exerciseIndex: index, primaryMuscle: choice?.primary,
                                    secondaryMuscles: choice?.secondaries ?? []) else { return }
            swapFeedback += 1
        }
        // The new exercise's last session fills its weights.
        Task { await loadLastSessionValues() }
    }

    private func exerciseMeta(_ line: LiftPlanItem, done: Int, of total: Int, warmups: Int) -> String {
        var parts = [String(localized: "\(done) of \(total) sets")]
        if warmups > 0 { parts.append(String(localized: "\(warmups) warm-up")) }
        // The angle belongs to the planned exercise, not to a backup done in its place.
        if let plan = line.routinePlan, let angle = plan.benchAngle,
           NoopFitnessExerciseChoice.lookup(line.exercise).map({ $0.id == plan.exerciseId }) ?? true {
            parts.append(LiftFormat.bench(angle))
        }
        let muscles = LiftMuscleSummary.line(primary: line.primaryMuscle, secondaries: line.secondaryMuscles)
        if !muscles.isEmpty { parts.append(muscles) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func setRow(_ row: LiftSlot, engine: LiftSessionEngine, active: Bool, trend: SetTrend?,
                        offer: NextSetOffer?) -> some View {
        let done = engine.isCompleted(row)
        let values = live.values(of: row)
        let entered = live.enteredValues(for: row)
        let resting: Bool = {
            if case .resting(let s, _) = engine.stage { return s == row }
            return false
        }()
        let type = NoopLiftSetType(warmup: live.isWarmup(row), kind: live.kind(of: row))
        VStack(spacing: 10) {
        HStack(spacing: 8) {
            Menu {
                Picker("Set type", selection: Binding(get: { type }, set: { apply($0, to: row) })) {
                    ForEach(NoopLiftSetType.allCases, id: \.self) { option in
                        Label(option.title, systemImage: option.symbol).tag(option)
                    }
                }
                Divider()
                Button { lastTimeFor = .init(name: engine.planItem(for: row)?.exercise ?? "") } label: {
                    Label("Last time", systemImage: "clock.arrow.circlepath")
                }
            } label: {
                ZStack {
                    Circle().fill(done ? NoopHTMLColor.green.opacity(0.16) : type.tint.map { $0.opacity(0.14) } ?? Color.clear)
                    Circle().strokeBorder(active ? NoopHTMLColor.warm : done ? .clear : type.tint?.opacity(0.5) ?? Color.white.opacity(0.12), lineWidth: 1.2)
                    Text(type.letter ?? "\(workingNumber(row, engine: engine))")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(type.tint ?? (done ? NoopHTMLColor.green : active ? NoopHTMLColor.warm : NoopHTMLColor.inkSoft))
                }
                .frame(width: 30, height: 30)
                .contentTransition(.numericText())
            }
            .frame(width: 34, alignment: .leading)
            .accessibilityLabel("\(type.title) set \(row.setIndex). Change the set type or see last time.")
            if let line = engine.planItem(for: row), isTimed(line) {
                // A timed exercise is measured by the set itself: the clock runs while it is the set
                // in progress and stops on the tick. There is no weight or count to type.
                if active {
                    // Counts down to the hold's time, then on in green past it.
                    let target = holdLength(line, row) ?? 0
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let left = target - max(0, Self.second(context.date) - engine.stageStartedAt)
                        cell(left >= 0 ? Self.clock(left) : "+" + Self.clock(-left), done: left < 0, typed: true)
                    }
                } else if done, let set = engine.sets.first(where: { $0.slot == row }) {
                    cell(Self.clock(max(0, set.endTs - set.startTs)), done: true, typed: true)
                } else {
                    cell(holdLength(line, row).map { Self.clock($0) } ?? "—", done: false, typed: false)
                }
            } else if active {
                field($loadText, placeholder: values.weightKg.map { LiftFormat.trim(LiftFormat.display(fromKilograms: $0, system: units)) } ?? "—",
                      focus: .weight, slot: row)
                field($repsText, placeholder: values.reps.map(String.init) ?? "—", focus: .reps, slot: row)
            } else {
                cell(values.weightKg.map { LiftFormat.shown(LiftFormat.display(fromKilograms: $0, system: units)) } ?? "—",
                     done: done, typed: entered.weightKg != nil)
                cell(values.reps.map(String.init) ?? "—", done: done, typed: entered.reps != nil)
                    .overlay(alignment: .trailing) {
                        if done, let trend { trendMark(trend) }
                    }
            }
            Button {
                guard !live.isPaused else { return }
                if active {
                    focused = nil
                    writeFields(slot: row)
                    live.advance()
                } else if !done, !resting, let current = slot {
                    writeFields(slot: current)
                    live.start(row)
                }
            } label: {
                ZStack {
                    Circle().fill(done ? NoopHTMLColor.green : active ? NoopHTMLColor.warm : Color.white.opacity(0.06))
                    if done {
                        NoopCanonicalGlyph(name: .check, size: 14, color: NoopHTMLColor.canvas)
                    } else if active {
                        NoopCanonicalGlyph(name: .check, size: 14, color: NoopHTMLColor.warmInk)
                    } else {
                        NoopCanonicalGlyph(name: .play, size: 12, color: NoopHTMLColor.inkSoft)
                    }
                }
                .frame(width: 34, height: 34)
            }
            .buttonStyle(NoopHTMLPressStyle())
            .disabled(done)
            .frame(width: 38)
            .accessibilityLabel(done ? String(localized: "Done") : active ? String(localized: "Log set \(row.setIndex)") : String(localized: "Start set \(row.setIndex)"))
        }
        // While the weight is being typed, the bar as it will be loaded.
        if active, focused == .weight, let load = plateBreakdown(for: engine.planItem(for: row)?.exercise) {
            NoopPlateBar(load: load)
                .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity))
        }
        if let voice, voice.target == row {
            NoopLiftVoicePanel(voice: voice, units: units,
                               title: String(localized: "\((engine.planItem(for: row)?.exercise ?? "").noopLocalized), set \(row.setIndex)"),
                               logs: engine.stage == .working(row), retry: { listen(for: row) }) { useHeard($0, for: row) }
                .transition(.opacity)
        }
        if let rpe = entered.rpe { effortPill(rpe, slot: row) }
        if let offer { offerPill(offer) }
        }
        .opacity(done || active ? 1 : 0.86)
        .noopAnimation(NoopMotion.swap, value: done)
        .noopAnimation(NoopMotion.swap, value: focused == .weight && active)
        .noopAnimation(NoopMotion.swap, value: voice?.target == row)
    }

    /// Under a set: the effort said for it. A tap corrects or removes one heard wrong.
    private func effortPill(_ rpe: Double, slot row: LiftSlot) -> some View {
        Menu {
            Picker("Effort", selection: Binding(get: { rpe }, set: { setEffort($0, on: row) })) {
                ForEach(Array(stride(from: 10, through: 1, by: -1)), id: \.self) { Text("RPE \($0)").tag(Double($0)) }
            }
            Button(role: .destructive) { setEffort(nil, on: row) } label: { Label("Remove the effort", systemImage: "trash") }
        } label: {
            Text("RPE \(LiftFormat.shown(rpe))")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .padding(.horizontal, NoopSpace.s).frame(height: 24)
                .background(Color.white.opacity(0.05), in: Capsule())
                .noopHitTarget()
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Effort \(LiftFormat.shown(rpe)) of 10")
        .accessibilityHint("Changes or removes the effort of this set")
        .transition(.opacity)
    }

    private func setEffort(_ rpe: Double?, on row: LiftSlot) {
        let entered = live.enteredValues(for: row)
        live.updateSet(row, weightKg: entered.weightKg, reps: entered.reps, rpe: rpe, isWarmup: live.isWarmup(row))
    }

    /// A weight offered for the next set of an exercise, in the unit shown.
    struct NextSetOffer: Equatable {
        let slot: LiftSlot
        let display: Double
        let up: Bool
    }

    /// The offer for the next working set of an exercise, from the working set logged last and the line's rep
    /// range (`NextSetLoad`). Nil when nothing is offered, and once the wearer has changed that set's weight:
    /// a weight still equal to the grey one counts as untouched, because the set in progress writes its grey
    /// weight into its field itself.
    private func nextSetOffer(engine: LiftSessionEngine, index: Int, line: LiftPlanItem) -> NextSetOffer? {
        guard line.targetRepsLow != nil, line.targetRepsHigh != nil, !isTimed(line),
              let logged = engine.sets.last(where: { $0.exerciseIndex == index && !$0.isWarmup })?.slot,
              let next = engine.slots(forExercise: index).first(where: { $0.setIndex > logged.setIndex && !engine.isCompleted($0) }),
              !live.isWarmup(next), live.kind(of: next) != .drop else { return nil }
        func shown(_ kg: Double?) -> Double? { kg.map { LiftFormat.display(fromKilograms: $0, system: units) } }
        let done = live.values(of: logged)
        guard let weight = shown(done.weightKg),
              let suggested = NextSetLoad.suggest(weight: weight, reps: done.reps, repsLow: line.targetRepsLow,
                                                  repsHigh: line.targetRepsHigh, step: weightStep(for: line.exercise),
                                                  isWarmup: false, isDrop: live.kind(of: logged) == .drop,
                                                  nextWorkingSetFollows: true) else { return nil }
        // Dumbbells and kettlebells come in the sizes owned: the next one up or down instead.
        let offered = abs(suggested - weight) < 0.01 ? suggested
            : NoopGymKit.ownedStep(from: weight, exercise: line.exercise, routine: line.routinePlan, metric: units == .metric,
                                   up: suggested > weight) ?? suggested
        if let typed = shown(live.enteredValues(for: next).weightKg),
           !(shown(live.carry(for: next).weightKg).map { abs($0 - typed) < 0.05 } ?? false) { return nil }
        if let current = shown(live.values(of: next).weightKg), abs(current - offered) < 0.05 { return nil }
        return NextSetOffer(slot: next, display: offered, up: offered > weight)
    }

    /// Under the next set: the offered weight, taken with one tap. The rest pill's shape in the coach line's colour.
    private func offerPill(_ offer: NextSetOffer) -> some View {
        Button { take(offer) } label: {
            HStack(spacing: NoopSpace.xxs) {
                Image(systemName: offer.up ? "arrow.up.right" : "arrow.down.right").font(.system(size: 10, weight: .bold))
                    .accessibilityHidden(true)
                Text("Try \(LiftFormat.shown(offer.display)) \(LiftFormat.weightUnit(units).noopLocalized)").lineLimit(1).minimumScaleFactor(0.8)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
            }
            .foregroundStyle(NoopHTMLColor.warm)
            .padding(.horizontal, NoopSpace.s).frame(height: 24)
            .background(NoopHTMLColor.warm.opacity(0.1), in: Capsule())
            .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .frame(maxWidth: .infinity)
        .transition(.opacity)
    }

    /// The offer becomes the set's weight, as if typed; its reps stay as they are.
    private func take(_ offer: NextSetOffer) {
        let kg = LiftFormat.kilograms(fromDisplay: offer.display, system: units)
        live.updateSet(offer.slot, weightKg: kg, reps: live.enteredValues(for: offer.slot).reps, rpe: live.enteredValues(for: offer.slot).rpe,
                       isWarmup: live.isWarmup(offer.slot))
        // The set in progress shows its weight in the field: the field takes it too.
        if offer.slot == slot { loadText = LiftFormat.trim(offer.display) }
    }

    /// The smallest weight step for an exercise, in the unit shown: a bar steps by the lightest pair owned,
    /// anything else by the usual 2.5 kg or 5 lb.
    private func weightStep(for exercise: String?) -> Double {
        let barred = exercise.flatMap { NoopGymKit.bar(for: $0) } != nil
        return barred ? NoopGymKit.step(metric: units == .metric) : (units == .metric ? 2.5 : 5)
    }

    /// Each set of an exercise against the same working set last time (`SetTrend`), by slot. A timed line
    /// has no count to compare, and a first time has nothing to compare with.
    private func setTrends(_ slots: [LiftSlot], line: LiftPlanItem) -> [LiftSlot: SetTrend] {
        guard let last = lastSets[line.exercise], !last.isEmpty, !isTimed(line) else { return [:] }
        let now = slots.map { slot in
            let values = live.values(of: slot)
            return SetTrend.Entry(load: LiftLoad(weightKg: values.weightKg, reps: values.reps),
                                  isWarmup: live.isWarmup(slot), isDrop: live.kind(of: slot) == .drop)
        }
        var out: [LiftSlot: SetTrend] = [:]
        for (slot, trend) in zip(slots, SetTrend.trends(now: now, last: last)) { out[slot] = trend }
        return out
    }

    /// Today's aim for an exercise (`LiftCoachNote`), with a weight to go up to that the lifter owns (`NoopGymKit.owned`).
    private func coachNote(forExercise index: Int) -> LiftCoachNote? {
        guard let note = live.coachNote(forExercise: index, incrementKg: plateStepKg),
              let plan = live.engine?.plan, plan.indices.contains(index) else { return nil }
        return NoopGymKit.owned(note, exercise: plan[index].exercise, routine: plan[index].routinePlan, system: units)
    }

    /// Up, down or equal against the same set last time, inside the reps cell of a set that is done.
    private func trendMark(_ trend: SetTrend) -> some View {
        let (symbol, tint, label): (String, Color, String) = {
            switch trend {
            case .up: return ("arrow.up", NoopHTMLColor.green, String(localized: "More than last time"))
            case .down: return ("arrow.down", NoopHTMLColor.amber, String(localized: "Less than last time"))
            case .same: return ("equal", NoopHTMLColor.faint, String(localized: "Same as last time"))
            }
        }()
        return Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
            .padding(.trailing, NoopSpace.xs)
            .accessibilityLabel(label)
    }

    /// Today's aim for the exercise, from last time: a quiet line with its reason, under the name.
    private func coachLine(_ note: LiftCoachNote) -> some View {
        let unit = LiftFormat.weightUnit(units)
        func w(_ kg: Double) -> String { LiftFormat.shown(LiftFormat.display(fromKilograms: kg, system: units)) }
        let last = note.lastReps.map(String.init).joined(separator: ", ")
        let (symbol, headline, reason): (String, String, String) = {
            switch (note.advice, note.reason) {
            case (.addWeight(let to, let by, let reps), .feltEasy):
                return ("arrow.up.right", String(localized: "Go up to \(w(to)) \(unit.noopLocalized) for \(reps)"), String(localized: "+\(w(by)) \(unit.noopLocalized) · last time felt easy (\(last))"))
            case (.addWeight(let to, let by, let reps), _):
                return ("arrow.up.right", String(localized: "Go up to \(w(to)) \(unit.noopLocalized) for \(reps)"), String(localized: "+\(w(by)) \(unit.noopLocalized) · every set reached the top last time (\(last))"))
            case (.addRep(let kg, let reps), _):
                return ("plus", String(localized: "\(w(kg ?? 0)) \(unit.noopLocalized) again, aim for \(reps) reps"), String(localized: "One more than last time (\(last))"))
            case (.repeatTarget(let kg, let reps), .feltTooHard):
                return ("arrow.counterclockwise", String(localized: "Hold \(w(kg ?? 0)) \(unit.noopLocalized) for \(reps)"), String(localized: "Last time was at your limit (\(last)), so it is the same target"))
            case (.repeatTarget(let kg, let reps), _):
                return ("arrow.counterclockwise", String(localized: "Hold \(w(kg ?? 0)) \(unit.noopLocalized) for \(reps)"), String(localized: "Last time fell a little short (\(last)), so it is the same target"))
            }
        }()
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(NoopHTMLColor.warm)
                .frame(width: 22, height: 22).background(NoopHTMLColor.warm.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(headline.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                Text(reason.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(NoopHTMLColor.warm.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// A working set's number counts working sets only: three warm-ups and then the first working set
    /// read W W W 1, the way a lifter counts them.
    private func workingNumber(_ row: LiftSlot, engine: LiftSessionEngine) -> Int {
        max(1, (1...row.setIndex).filter { !live.isWarmup(LiftSlot(exerciseIndex: row.exerciseIndex, setIndex: $0)) }.count)
    }

    private func apply(_ type: NoopLiftSetType, to row: LiftSlot) {
        switch type {
        case .working: live.setKind(row, nil); live.setWarmup(row, false)
        case .warmup: live.setWarmup(row, true)
        case .drop: live.setKind(row, .drop)
        case .failure: live.setKind(row, .failure)
        }
    }

    /// Under a set: the rest running after it, or the rest that was taken.
    @ViewBuilder
    private func restLine(after row: LiftSlot, engine: LiftSessionEngine, isLast: Bool) -> some View {
        let shown = engine.planItem(for: row).map { restsShown.contains($0.exercise) } ?? false
        if case .resting(let s, _) = engine.stage, s == row {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = presentation?.heldClockSeconds ?? engine.restRemaining(now: Self.second(context.date)) ?? 0
                HStack(spacing: 8) {
                    Capsule().fill(NoopHTMLColor.blueLight.opacity(0.35)).frame(height: 1)
                    HStack(spacing: 5) {
                        Image(systemName: "timer").font(.system(size: 10, weight: .bold))
                        Text(remaining > 0 ? liftClock(remaining) : "Rest done")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                    }
                    .foregroundStyle(NoopHTMLColor.blueInk)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(remaining > 0 ? NoopHTMLColor.blueLight : NoopHTMLColor.green, in: Capsule())
                    Capsule().fill(NoopHTMLColor.blueLight.opacity(0.35)).frame(height: 1)
                }
                .padding(.vertical, 2)
            }
        } else if shown, let rest = engine.recordedSet(for: row)?.restSec, !isLast {
            Text("rested \(liftClock(rest))")
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).monospacedDigit().foregroundStyle(NoopQuietInk())
                .frame(maxWidth: .infinity)
        } else if shown, !isLast, engine.recordedSet(for: row) == nil, let planned = engine.planItem(for: row)?.restSec, planned > 0 {
            // The rest still to come, so the whole exercise's pace reads at a glance; it lights up when it runs.
            HStack(spacing: 8) {
                Capsule().fill(Color.white.opacity(0.05)).frame(height: 1)
                Text(liftClock(planned))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.muted.opacity(0.8))
                Capsule().fill(Color.white.opacity(0.05)).frame(height: 1)
            }
            .padding(.horizontal, 44)
            .accessibilityLabel("Rest \(liftClock(planned)) after this set")
        }
    }

    private func cell(_ t: String, done: Bool, typed: Bool) -> some View {
        Text(t.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: done ? .semibold : .regular))
            .foregroundStyle(done ? NoopHTMLColor.ink : typed ? NoopHTMLColor.inkSoft : NoopHTMLColor.muted)
            .monospacedDigit()
            .frame(maxWidth: .infinity).frame(minHeight: 40)
            .background(done ? NoopHTMLColor.green.opacity(0.08) : Color.white.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
    }

    /// The active set's value, typed on the number pad; the bar above the pad nudges it.
    private func field(_ text: Binding<String>, placeholder: String, focus: Field, slot: LiftSlot) -> some View {
        TextField(placeholder, text: text)
            .keyboardType(focus == .weight ? .decimalPad : .numberPad)
            .multilineTextAlignment(.center)
            .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.ink)
            .monospacedDigit()
            .focused($focused, equals: focus)
            .onChange(of: text.wrappedValue) { _, _ in writeFields(slot: slot) }
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(NoopHTMLColor.warm.opacity(focused == focus ? 0.16 : 0.08),
                        in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                .strokeBorder(NoopHTMLColor.warm.opacity(focused == focus ? 0.8 : 0.4), lineWidth: focused == focus ? 1.2 : 0.8))
    }

    /// Above the number pad: step the value, read the plates for it, move on.
    @ViewBuilder
    private func keypadBar(slot: LiftSlot) -> some View {
        if let f = focused {
            Button { nudge(isWeight: f == .weight, amount: -1, slot: slot) } label: { Image(systemName: "minus") }
            Button { nudge(isWeight: f == .weight, amount: 1, slot: slot) } label: { Image(systemName: "plus") }
            Spacer()
            if f == .weight, let plates = plateLine(for: live.engine?.planItem(for: slot)?.exercise) {
                Text(plates.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
            }
            Button(f == .weight ? "Reps" : "Done") {
                if f == .weight { focused = .reps } else { focused = nil; writeFields(slot: slot) }
            }
            .fontWeight(.semibold)
        }
    }

    /// Plates per side for the typed weight on this exercise's own bar (barbell, EZ or trap bar, 20 kg read as
    /// 45 lb), from the plates the lifter owns, largest first, and what no owned pair can make. Nil for an
    /// exercise that does not load a bar: a push-up or a dumbbell press has no plates to show.
    private func plateBreakdown(for exercise: String?) -> NoopPlateBar.Load? {
        guard let exercise, let kind = NoopGymKit.bar(for: exercise),
              let total = Double(loadText.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let metric = units == .metric
        let barKg = NoopGymKit.barKg(kind)
        let bar = metric ? barKg : (kind == .barbell ? (barKg >= 19 ? 45 : barKg >= 14 ? 35 : 25)
                                    : LiftFormat.display(fromKilograms: barKg, system: units).rounded())
        guard total > bar else { return nil }
        var side = (total - bar) / 2
        var used: [Double] = []
        for p in NoopGymKit.plates(metric: metric) {
            while side + 0.001 >= p { side -= p; used.append(p) }
        }
        guard !used.isEmpty else { return nil }
        return .init(bar: bar, perSide: used, leftover: side > 0.01 ? side : 0, metric: metric)
    }

    private func plateLine(for exercise: String?) -> String? {
        guard let load = plateBreakdown(for: exercise) else { return nil }
        var groups: [(Double, Int)] = []
        for p in load.perSide {
            if let i = groups.firstIndex(where: { $0.0 == p }) { groups[i].1 += 1 } else { groups.append((p, 1)) }
        }
        let used = groups.map { $0.1 > 1 ? "\($0.1)×\(LiftFormat.shown($0.0))" : LiftFormat.shown($0.0) }
        return "Each side: " + used.joined(separator: " + ") + (load.leftover > 0 ? " (+\(LiftFormat.shown(load.leftover)))" : "")
    }

    // MARK: Bottom bar

    private func liveBar(engine: LiftSessionEngine, presentation: LiftSessionController.Presentation,
                         slot: LiftSlot, item: LiftPlanItem) -> some View {
        NoopLiftSessionBar(units: units, bpm: heart.heartRate, full: true, saving: saving,
                           advance: {
                               focused = nil
                               if engine.allCompleted { ratingEffort = true; return }
                               if !presentation.isResting { writeFields(slot: slot) }
                               live.advance()
                           },
                           addRest: { live.adjustRest(by: 30); restBumps += 1 },
                           readyBelow: readyBelow)
        .sensoryFeedback(.increase, trigger: restBumps)
        // A set done rises a few weights from the button; an exercise finished sweeps green across the bar;
        // the routine's last set sweeps and rises more. Each moment keeps its own haptic.
        .noopCelebrate(barBurst, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous), originX: 0.88)
        // A set ticked off clicks; the last one lands harder, once every set is done.
        .onChange(of: engine.completedWorkingSets) { old, new in
            guard new > old else { return }
            if engine.allCompleted { return }
            NoopHaptics.play(.setDone)
            let exercise = engine.sets.last { !$0.isWarmup }?.exerciseIndex
            let exerciseDone = exercise.map { i in engine.slots(forExercise: i).allSatisfy(engine.isCompleted) } ?? false
            barBurst = exerciseDone
                ? NoopCelebration(symbol: "checkmark.circle.fill", tint: NoopHTMLColor.green, count: 5, sweep: true)
                : NoopCelebration(symbol: "dumbbell.fill", tint: NoopHTMLColor.warm, count: 3)
        }
        .onChange(of: engine.allCompleted) { _, done in
            guard done else { return }
            NoopHaptics.play(.lastSet)
            barBurst = NoopCelebration(symbol: "flame.fill", tint: NoopHTMLColor.green, count: 7, sweep: true)
        }
    }

    /// The moment the bar is celebrating, if any.
    @State private var barBurst: NoopCelebration?

    /// Counts +30 taps, for their haptic.
    @State private var restBumps = 0
    /// Counts taps on the rest pills, for their haptic.
    @State private var restToggles = 0
    /// Exercises whose rests show between their sets; hidden until the rest pill is tapped.
    @State private var restsShown: Set<String> = []

    private static func second(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }

    /// "0:45", "1:30": a set's own duration.
    private static func clock(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }

    /// How long a timed set is held, with the lifter's own timed exercises counted.
    private func holdLength(_ line: LiftPlanItem, _ slot: LiftSlot) -> Int? {
        NoopLiftHold.seconds(line, slot, own: vocabulary)
    }

    private func isTimed(_ line: LiftPlanItem) -> Bool { NoopLiftHold.isTimed(line, own: vocabulary) }

    /// Elapsed session time at `date`: the controller's figure as of its last change, carried forward
    /// by the wall clock unless the session is paused.
    private func liveElapsed(_ presentation: LiftSessionController.Presentation, at date: Date) -> Int {
        guard !live.isPaused else { return presentation.sessionElapsedSeconds }
        return presentation.sessionElapsedSeconds + max(0, Self.second(date) - live.now)
    }


    private var noSession: some View {
        NoopScreen(bottomInset: 26, topInset: 58, columns: true) {
            NoopSpreadStack(spacing: 14) {
                NoopLiftTitle(title: "No lift is running",
                              subtitle: "Start from one of your programs. The session will remain live if you leave this screen.")
                NoopHTMLCard {
                    Text("Nothing is timed, inferred or saved until you start a session.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
                NoopLiftActionButton(title: "Choose a program") { navigation.replace(with: .liftLibrary) }
            }
        }
    }

    private func prepare() async {
        readyBelow = RestReady.threshold(zoneLowerBounds: profile.hrZoneSet.zones.map(\.lower))
        await loadLastSessionValues()
        if let store = await repo.storeHandle() {
            vocabulary = (try? await store.liftExercises(deviceId: repo.deviceId)) ?? []
            if let id = live.programId {
                routineNote = ((try? await store.liftPrograms(deviceId: repo.deviceId, includeArchived: true)) ?? [])
                    .first { $0.id == id }?.ownNote
            }
        }
        live.holdLength = { [self] line, slot in holdLength(line, slot) }
        syncFields()
        if !voiceChecked { voice = NoopLiftVoice(); voiceChecked = true }
    }

    /// Each exercise's sessions before this one. Loaded for a line added mid-session too, so its sets can
    /// break records as well.
    private func loadPriorHistory() async {
        guard let engine = live.engine, true, let store = await repo.storeHandle() else { return }
        for name in Set(engine.plan.map(\.exercise)) where priorHistory[name] == nil {
            let rows = (try? await store.liftExerciseHistory(deviceId: repo.deviceId, exercise: name)) ?? []
            priorHistory[name] = rows.filter { $0.sessionStartTs < engine.startTs }
        }
    }

    /// The set just done broke a record: say which, briefly, at the top. Judged on the numbers the set
    /// counts as (typed, else grey) against every earlier session plus the sets already done today, so
    /// a second heavier set today is a record too — over the first. An exercise never logged before
    /// breaks nothing (`LiftRecords.broken`).
    private func celebrateRecords() {
        guard ProgressMedals.shown(), let engine = live.engine, let last = engine.sets.last, !live.isWarmup(last.slot),
              let line = engine.planItem(for: last.slot),
              let prior = priorHistory[line.exercise], !prior.isEmpty else { return }
        func row(_ slot: LiftSlot, id: String) -> LiftSetRow {
            let shown = live.values(of: slot)
            return LiftSetRow(id: id, deviceId: repo.deviceId, sessionId: "live", ord: 0, exercise: line.exercise,
                              primaryMuscle: line.primaryMuscle, setIndex: slot.setIndex, weightKg: shown.weightKg,
                              reps: shown.reps, rpe: nil, isWarmup: live.isWarmup(slot), startTs: nil, endTs: nil,
                              restSec: nil, note: nil)
        }
        let today = engine.sets.dropLast()
            .filter { engine.planItem(for: $0.slot)?.exercise == line.exercise }
            .map { LiftHistorySet(set: row($0.slot, id: "live-\($0.exerciseIndex)-\($0.setIndex)"), sessionStartTs: engine.startTs) }
        let set = row(last.slot, id: "live-now")
        let kinds = LiftRecords.broken(by: set, against: LiftRecords.exercise(prior + today))
        guard let first = kinds.first else { return }
        let shown = kinds.prefix(2).map { kind -> String in
            switch kind {
            case .heaviestWeight: return String(localized: "Heaviest \(NoopExerciseFormat.kg(set.weightKg ?? 0, units))")
            case .bestOneRepMax:
                return String(localized: "Est. max \(NoopExerciseFormat.kg(LiftMetrics.estimatedOneRepMaxKg(weightKg: set.weightKg, reps: set.reps) ?? 0, units))")
            case .bestSetVolume: return String(localized: "Best set \(NoopExerciseFormat.set(set.weightKg, set.reps, units))")
            case .mostReps: return String(localized: "Most reps \(set.reps ?? 0)")
            default: return NoopExerciseFormat.title(kind)
            }
        }
        let item = NoopLiftCelebration(exercise: line.exercise, lines: shown, symbol: NoopExerciseFormat.symbol(first),
                                       more: max(0, kinds.count - 2))
        noopWithAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { celebration = item }
        Task {
            try? await Task.sleep(nanoseconds: 3_400_000_000)
            if celebration?.id == item.id { noopWithAnimation(NoopMotion.swap) { celebration = nil } }
        }
    }

    private func loadLastSessionValues() async {
        guard let engine = live.engine, let store = await repo.storeHandle() else { return }
        var result: [String: [Int: LiftSetCarry]] = [:]
        var effort: [String: NextLoad.Effort] = [:]
        var sets: [String: [SetTrend.Entry]] = [:]
        // Each session's own rating, for an exercise whose sets carry no RPE.
        let ratings = Dictionary(((try? await store.liftSessions(deviceId: repo.deviceId, fromTs: 0, toTs: engine.startTs)) ?? [])
            .map { ($0.id, $0.sessionRpe) }, uniquingKeysWith: { first, _ in first })
        for name in NSOrderedSet(array: engine.plan.map(\.exercise)).compactMap({ $0 as? String }) {
            let rows = (try? await store.lastLiftSets(deviceId: repo.deviceId, exercise: name, before: engine.startTs)) ?? []
            result[name] = LiftSetCarry.bySetNumber(rows)
            effort[name] = LiftCoachNote.effort(sets: rows, sessionRpe: rows.first.flatMap { ratings[$0.sessionId] ?? nil })
            sets[name] = rows.map {
                SetTrend.Entry(load: LiftLoad(weightKg: $0.weightKg, reps: $0.reps), isWarmup: $0.isWarmup, isDrop: $0.setKind == .drop)
            }
        }
        live.setLastSession(result, effort: effort)
        lastTime = result
        lastSets = sets
    }

    private func syncFields() {
        guard let slot else { loadText = ""; repsText = ""; return }
        let entered = live.enteredValues(for: slot)
        let shown = live.values(of: slot)
        let kg = entered.weightKg ?? shown.weightKg
        let reps = entered.reps ?? shown.reps
        loadText = kg.map { LiftFormat.trim(LiftFormat.display(fromKilograms: $0, system: units)) } ?? ""
        repsText = reps.map(String.init) ?? ""
    }

    private func writeFields(slot: LiftSlot) {
        let displayWeight = Double(loadText.replacingOccurrences(of: ",", with: "."))
        let kg = displayWeight.map { LiftFormat.kilograms(fromDisplay: $0, system: units) }
        live.updateSet(slot, weightKg: kg, reps: Int(repsText), rpe: live.enteredValues(for: slot).rpe,
                       isWarmup: live.isWarmup(slot))
    }

    // MARK: Said out loud

    private var spokenLanguage: String {
        let locale = AppLanguage.activeLocale
        return locale.language.languageCode.flatMap { locale.localizedString(forLanguageCode: $0.identifier) } ?? locale.identifier
    }

    private func listen(for slot: LiftSlot) {
        guard let voice else { return }
        focused = nil
        if voice.input.authorization == .notDetermined { askingForVoice = true; return }
        voice.start(for: slot) { read($0, for: slot) }
    }

    /// The set the words make on this exercise, with what was not said from the set's own grey numbers, or from the
    /// set before for "same again".
    private func read(_ said: SpokenSet, for slot: LiftSlot) -> NoopLiftVoice.Phase {
        guard let engine = live.engine, let line = engine.planItem(for: slot) else { return .idle }
        var base = live.values(of: slot)
        if said.sameAsLast {
            guard let before = engine.sets.last(where: { $0.exerciseIndex == slot.exerciseIndex && $0.slot != slot }) else {
                return .unclear(String(localized: "There is no set of this exercise to repeat yet. Say the weight and the reps."))
            }
            base = live.values(of: before.slot)
        }
        let semantics = line.routinePlan?.loadSemantics
            ?? NoopFitnessExerciseChoice.lookup(line.exercise)?.definition?.effectiveLoadSemantics
        let weight: Double?
        switch said.fit(semantics) {
        case .keep: weight = base.weightKg
        case .store(let value):
            weight = LiftFormat.kilograms(fromDisplay: value, system: said.unit.map { $0 == .pounds ? .imperial : .metric } ?? units)
        case .mismatch:
            return .unclear(String(localized: "That way of loading does not fit this exercise. Say the weight on its own."))
        }
        return .heard(.init(weightKg: weight, reps: said.reps ?? base.reps, rpe: said.rpe))
    }

    /// The one tap that writes what was heard. On the set in progress it also logs it, as its own tick would.
    private func useHeard(_ heard: NoopLiftVoice.Heard, for slot: LiftSlot) {
        voice?.cancel()
        guard !live.isPaused else { return }
        live.updateSet(slot, weightKg: heard.weightKg, reps: heard.reps, rpe: heard.rpe ?? live.enteredValues(for: slot).rpe,
                       isWarmup: live.isWarmup(slot))
        syncFields()
        if live.engine?.stage == .working(slot) { live.advance() } else { NoopHaptics.play(.save) }
    }

    private func nudge(isWeight: Bool, amount: Int, slot: LiftSlot) {
        if isWeight {
            let current = Double(loadText.replacingOccurrences(of: ",", with: ".")) ?? 0
            let item = live.engine?.planItem(for: slot)
            let exercise = item?.exercise
            if let owned = NoopGymKit.ownedStep(from: current, exercise: exercise, routine: item?.routinePlan,
                                                metric: units == .metric, up: amount > 0) {
                loadText = LiftFormat.trim(owned)
            } else {
                loadText = LiftFormat.trim(max(0, current + Double(amount) * weightStep(for: exercise)))
            }
        } else {
            repsText = String(max(0, (Int(repsText) ?? 0) + amount))
        }
        writeFields(slot: slot)
    }

    private func finish(includeShownValues: Bool) async {
        guard !saving, live.engine != nil else { return }
        saving = true
        defer { saving = false }
        if let slot { writeFields(slot: slot) }
        // The last rest ends here; without this its measured duration never reached the record.
        live.closeRunningRest()
        guard let engine = live.engine else { return }
        // A retry after a partial write must address the same natural session and replace the same
        // set list, not mint a second collection of sets under a new random session id.
        let sessionID = "manual-lift-\(repo.deviceId)-\(engine.startTs)"
        let finished: [LiftSessionController.FinishedSet]
        if includeShownValues {
            finished = engine.sets.map { set in
                let shown = live.values(of: set.slot)
                return .init(slot: set.slot, weightKg: shown.weightKg, reps: shown.reps,
                             rpe: set.rpe, isWarmup: set.isWarmup, startTs: set.startTs,
                             endTs: set.endTs, restSec: set.restSec,
                             kind: set.isWarmup ? nil : live.kind(of: set.slot))
            }
        } else {
            finished = live.setsToSave(completingUnfinished: false)
        }
        guard !finished.isEmpty else {
            live.discard()
            navigation.replace(with: .liftLibrary)
            return
        }
        // Finish freezes the clock before the disk work. If a write fails, the same session stays
        // paused on disk and can be retried without charging the failed-save wait as exercise time.
        if !live.isPaused { live.togglePause() }
        let end = live.now
        let activeDuration = live.sessionElapsedSeconds
        guard live.beginSaving() else { return }
        var saved = false
        defer { if !saved { live.saveFailed() } }
        guard let store = await repo.storeHandle() else {
            saveError = "The record is unavailable. Your session and its sets are still here. Try saving again."
            return
        }
        let sessionRow = LiftSessionRow(
            id: sessionID, deviceId: repo.deviceId, startTs: engine.startTs, endTs: end,
            sport: LiftingImporter.sport, programId: live.programId,
            programName: live.programName, sessionRpe: sessionRpe,
            // The reflection, when one was written; the routine's name as before otherwise.
            note: NoopLiftReflection.text(reflection) ?? live.programName
        )
        let rows = finished.enumerated().map { ord, value -> LiftSetRow in
            let line = engine.planItem(for: value.slot)
            return LiftSetRow(
                id: "\(sessionID)-set-\(ord)", deviceId: repo.deviceId, sessionId: sessionID,
                ord: ord, exercise: line?.exercise ?? "", primaryMuscle: line?.primaryMuscle,
                secondaryMuscles: line?.secondaryMuscles ?? [], setIndex: value.slot.setIndex,
                weightKg: value.weightKg, reps: value.reps, rpe: value.rpe,
                isWarmup: value.isWarmup, startTs: value.startTs, endTs: value.endTs,
                restSec: value.restSec, note: nil, setKind: value.kind
            )
        }
        let workout = WorkoutRow(
            startTs: engine.startTs, endTs: end, sport: LiftingImporter.sport, source: "manual",
            durationS: Double(activeDuration), energyKcal: nil, avgHr: nil,
            maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil,
            notes: live.programName, steps: nil, kcalTyped: nil, avgHrTyped: nil
        )
        do {
            _ = try await store.upsertLiftSessions([sessionRow])
            // Replace in one transaction so a retried save cannot duplicate sets from an earlier
            // partial attempt. The in-flight controller remains intact until all writes succeed.
            _ = try await store.replaceLiftSessionSets(sessionId: sessionID, rows: rows)
            _ = try await store.upsertWorkouts([workout], deviceId: repo.deviceId)
            NoopFitnessModel.markChanged()
        } catch {
            saveError = "The session could not be written. Your session and its sets are still here. Try saving again."
            return
        }
        saved = true
        LiftSkippedOfferCard.remember(engine, eased: live.eased)
        // For the trophies (`TrophyHistory`): the rotation's step, and each suggested load increase done for every set.
        let finishedAt = Date(timeIntervalSince1970: TimeInterval(end))
        let order = NoopFitnessRotationStore.decode(UserDefaults.standard.string(forKey: NoopFitnessRotationStore.key) ?? "")
        let stepped = engine.plan.indices.compactMap { i -> String? in
            guard case let .addWeight(toKg, _, reps)? = coachNote(forExercise: i)?.advice else { return nil }
            let sets = finished.filter { $0.slot.exerciseIndex == i && !$0.isWarmup }.map { (weightKg: $0.weightKg, reps: $0.reps) }
            return TrophyHistory.stepDone(toKg: toKg, reps: reps, sets: sets) ? engine.plan[i].exercise : nil
        }
        TrophyHistoryLog.record { h in
            if let id = live.programId, order.contains(id) { h.rotation.append(.init(date: finishedAt, routine: id, order: order)) }
            h.loadSteps += stepped.map { TrophyEvent(date: finishedAt, group: $0) }
        }
        navigation.recordFinishedLift(sessionID: sessionID, title: live.programName,
                                      durationSeconds: activeDuration,
                                      at: Date(timeIntervalSince1970: TimeInterval(end)))
        live.finishedSaving()
        await repo.refresh(changedSince: Date(timeIntervalSince1970: TimeInterval(engine.startTs)))
        await flow.refresh(repo: repo)
        flow.selectedSession = sessionRow
        flow.sessionSets = rows
        navigation.selectedLiftSessionID = sessionID
        navigation.justFinishedLiftID = sessionID
        navigation.liftDetailReturnRoute = .fitness
        navigation.land(on: .liftDetail, over: .fitness)
    }

    private func setLine(_ slot: LiftSlot) -> String {
        let values = live.values(of: slot)
        switch (liftWeight(values.weightKg, system: units), values.reps) {
        case let (weight?, reps?): return "\(weight) × \(reps)"
        case let (weight?, nil): return weight
        case let (nil, reps?): return String(localized: "\(reps) reps")
        default: return slot == self.slot ? String(localized: "logging") : "—"
        }
    }


    private func targetSummary(_ item: LiftPlanItem) -> String {
        guard item.targetWeightKg != nil || item.targetRepsLow != nil else { return String(localized: "no targets") }
        var pieces: [String] = []
        if let reps = item.targetRepsLow { pieces.append("\(item.targetSets) × \(reps)") }
        if let weight = liftWeight(item.targetWeightKg, system: units) { pieces.append(weight) }
        return pieces.joined(separator: " · ")
    }

}

/// A record a set just broke, as the live screen announces it.
struct NoopLiftCelebration: Equatable {
    let id = UUID()
    let exercise: String
    let lines: [String]
    let symbol: String
    let more: Int
}

/// The banner that drops in when a set breaks a record, and leaves on its own.
struct NoopLiftRecordBanner: View {
    let celebration: NoopLiftCelebration
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "trophy.fill").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.voltInk)
                .frame(width: 40, height: 40).background(NoopHTMLColor.volt, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("New record · \(celebration.exercise)")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(celebration.lines.joined(separator: " · ") + (celebration.more > 0 ? " · +\(celebration.more)" : ""))
                    .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.volt)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10).padding(.trailing, 16).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .background(NoopThemeFill(part: .raised).opacity(0.9), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(NoopHTMLColor.volt.opacity(0.35), lineWidth: 0.8))
        .shadow(color: NoopHTMLColor.volt.opacity(0.18), radius: 18, y: 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }
}

/// What kind of set a row is, as the live sheet and the session detail show it.
enum NoopLiftSetType: CaseIterable, Hashable {
    case working, warmup, drop, failure

    init(warmup: Bool, kind: LiftSetKind?) {
        if warmup { self = .warmup; return }
        switch kind {
        case .drop: self = .drop
        case .failure: self = .failure
        case nil: self = .working
        }
    }

    var title: String {
        switch self {
        case .working: "Working"
        case .warmup: "Warm-up"
        case .drop: "Drop set"
        case .failure: "Failure"
        }
    }

    var symbol: String {
        switch self {
        case .working: "number"
        case .warmup: "flame"
        case .drop: "arrow.down.right"
        case .failure: "bolt"
        }
    }

    /// The letter in place of the set number. A working set shows its number.
    var letter: String? {
        switch self {
        case .working: nil
        case .warmup: "W"
        case .drop: "D"
        case .failure: "F"
        }
    }

    var tint: Color? {
        switch self {
        case .working: nil
        case .warmup: NoopHTMLColor.warm
        case .drop: NoopHTMLColor.nightLight
        case .failure: NoopHTMLColor.red
        }
    }
}
#endif
