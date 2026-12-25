#if os(iOS)
import SwiftUI
import StrandTraining
import WhoopStore
import SafariServices
import StrandFitness

struct NoopFitnessExerciseDetail: View {
    let choice: NoopFitnessExerciseChoice
    var initialTab: NoopExerciseInsightsTab = .guide
    @State private var tab: NoopExerciseInsightsTab = .guide
    @State private var youTube = false
    @State private var ladders: [SkillLadder] = []
    /// Another step of a ladder, opened over this one.
    @State private var step: NoopFitnessExerciseChoice?
    @State private var insights = NoopExerciseInsightsModel()
    @Environment(Repository.self) private var repo
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @Environment(\.dismiss) private var dismiss

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.title3, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink).accessibilityAddTraits(.isHeader)
                    Text((choice.equipment ?? "Equipment not specified").noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                HStack(spacing: NoopSpace.xs) {
                    ForEach([("Guide", NoopExerciseInsightsTab.guide), ("About", .about), ("History", .history),
                             (String(localized: "records.best", defaultValue: "Records", comment: "Personal records: best results, not stored entries"), .records)], id: \.1) { title, value in
                        NoopChip(title: title, isOn: tab == value) { tab = value }
                    }
                }
                switch tab {
                case .guide: guide
                case .about: about
                case .history:
                    if !insights.exercise.sessions.isEmpty { NoopExerciseSummary(exercise: insights.exercise, units: units) }
                    NoopExerciseHistoryView(history: insights.history, exercise: insights.exercise, units: units)
                case .records:
                    NoopExerciseRecordsView(exercise: insights.exercise, units: units,
                                            broken: insights.broken, lastBrokenTs: insights.lastBrokenTs)
                }
            }.padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 10)
        }
        .noopSheetHeader {
            HStack { NoopCloseButton(label: "Close") { dismiss() }; Spacer() }
        }
        .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
        .tint(NoopHTMLColor.volt).background(NoopCanvasFill())
        .sheet(isPresented: $youTube) {
            if let url = youTubeSearch { NoopExerciseBrowser(url: url).ignoresSafeArea().noopSheetPane() }
        }
        .sheet(item: $step) { NoopFitnessExerciseDetail(choice: $0).noopSheet() }
        .task {
            tab = initialTab
            ladders = SkillLadder.containing(choice.name)
            await insights.load(name: choice.name, repo: repo)
        }
    }

    // MARK: Guide

    @ViewBuilder
    private var guide: some View {
        if choice.definition.flatMap(ExerciseBundledMedia.still) != nil {
            NoopExerciseMedia(choice: choice)
        }
        Button { youTube = true } label: {
            HStack(spacing: 14) {
                Image("YouTubeLogo").resizable().scaledToFit().frame(width: 32)
                Text("Video Instructions").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
            }
            .padding(.horizontal, NoopSpace.cardPadding).frame(minHeight: 60)
            .detailCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityHint("Opens YouTube videos of this exercise")
        steps(instructions)
        ForEach(ladders) { ladder($0) }
    }

    /// The easier and harder moves around this one, first step on top; a tap opens that exercise.
    private func ladder(_ ladder: SkillLadder) -> some View {
        let here = ladder.index(of: choice.name)
        return section("Skill ladder") {
            VStack(alignment: .leading, spacing: 0) {
                Text(ladder.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .padding(.horizontal, NoopSpace.cardPadding).padding(.top, NoopSpace.cardPadding).padding(.bottom, NoopSpace.xs)
                ForEach(Array(ladder.steps.enumerated()), id: \.element.id) { index, exercise in
                    if index > 0 { Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSpace.cardPadding + 38) }
                    Button { step = .choice(exercise) } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(NoopHTMLColor.ink)
                                .frame(width: 26, height: 26)
                                .background(NoopThemeFill(part: .raised), in: Circle())
                                .overlay(Circle().strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                            Text(exercise.title.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: index == here ? .semibold : .regular))
                                .foregroundStyle(index == here ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            if index == here {
                                Text("This one").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                            } else {
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.chevronDim)
                            }
                        }
                        .padding(.horizontal, NoopSpace.cardPadding).frame(minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .disabled(index == here)
                }
            }
            .padding(.bottom, NoopSpace.xs)
            .detailCard()
        }
    }

    /// The steps as one card, each number joined to the next by a thin line so the card reads as a sequence.
    @ViewBuilder
    private func steps(_ steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel("Instructions")
            VStack(alignment: .leading, spacing: 0) {
                if steps.isEmpty {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "play.rectangle").font(.system(size: 17)).foregroundStyle(NoopQuietInk())
                        Text("No written steps for this one yet. The video above shows the whole movement.")
                            .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 0) {
                            Text("\(index + 1)").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(NoopHTMLColor.ink)
                                .frame(width: 26, height: 26)
                                .background(NoopThemeFill(part: .raised), in: Circle())
                                .overlay(Circle().strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                            if index < steps.count - 1 {
                                Rectangle().fill(NoopHTMLColor.border).frame(width: 1).frame(maxHeight: .infinity)
                                    .padding(.vertical, 4)
                            }
                        }
                        Text(step.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 3)
                            .padding(.bottom, index < steps.count - 1 ? NoopSpace.m : 0)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("Step \(index + 1). \(step.noopLocalized)"))
                }
            }
            .padding(NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .detailCard()
        }
    }

    /// A YouTube search for the exercise, opened only when the wearer taps the row.
    private var youTubeSearch: URL? {
        var parts = URLComponents(string: "https://www.youtube.com/results")
        parts?.queryItems = [URLQueryItem(name: "search_query", value: "How to do \(choice.name)")]
        return parts?.url
    }

    // MARK: About

    @ViewBuilder
    private var about: some View {
        let primary = choice.definition?.primaryMuscleId ?? choice.primary?.rawValue
        let secondary = choice.definition?.secondaryMuscleIds ?? choice.secondaries.map(\.rawValue)
        let primaryGroup = primary.flatMap(FitnessMuscleGroup.forMuscleId)
        let secondaryGroups = Set(secondary.compactMap(FitnessMuscleGroup.forMuscleId))
        let muscles = (primary.map { [(muscleName($0), true)] } ?? []) + secondary.map { (muscleName($0), false) }
        let equipment = (choice.definition?.equipmentIds ?? []).map(NoopGearName.of)
        VStack(spacing: NoopSpace.s) {
            NoopFitnessBodyMap(color: { group in
                group == primaryGroup ? NoopHTMLColor.amber
                    : secondaryGroups.contains(group) ? NoopHTMLColor.blue.opacity(0.7) : NoopHTMLColor.muted.opacity(0.35)
            })
            .frame(height: 230).frame(maxWidth: .infinity)
            HStack(spacing: NoopSpace.m) {
                legend("Primary", NoopHTMLColor.amber)
                legend("Secondary", NoopHTMLColor.blue)
            }
        }
        .padding(NoopSpace.cardPadding)
        .detailCard()
        section("Muscles") {
            VStack(spacing: 0) {
                if muscles.isEmpty { emptyRow("Not specified") }
                ForEach(Array(muscles.enumerated()), id: \.offset) { index, muscle in
                    if index > 0 { Divider().overlay(NoopHTMLColor.border).padding(.leading, 34) }
                    let tint = muscle.1 ? NoopHTMLColor.amber : NoopHTMLColor.blue
                    HStack(spacing: 12) {
                        Circle().fill(tint).frame(width: 8, height: 8).frame(width: 10)
                        Text(muscle.0.noopLocalized).foregroundStyle(NoopHTMLColor.ink)
                        Spacer(minLength: 8)
                        Text(muscle.1 ? "Primary" : "Secondary")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(tint)
                            .padding(.horizontal, 10).frame(height: 24)
                            .background(tint.opacity(0.14), in: Capsule())
                    }
                    .padding(.horizontal, NoopSpace.cardPadding).frame(minHeight: 52)
                    .accessibilityElement(children: .combine)
                }
            }
            .detailCard()
        }
        section("Equipment") {
            Group {
                if equipment.isEmpty { emptyRow("Not specified") } else {
                    NoopFlowLayout(spacing: 8) {
                        ForEach(equipment, id: \.self) { item in
                            Text(item.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                                .foregroundStyle(NoopHTMLColor.ink)
                                .padding(.horizontal, 12).frame(height: 32)
                                .background(NoopThemeFill(part: .raised), in: Capsule())
                                .overlay(Capsule().strokeBorder(NoopHTMLColor.border, lineWidth: 1))
                        }
                    }
                    .padding(NoopSpace.cardPadding)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .detailCard()
        }
        section("How to log") {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "square.and.pencil").font(.system(size: 16, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                    .padding(.top, 1)
                Text(logTip.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(NoopSpace.cardPadding)
            .detailCard()
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel(title)
            content()
        }
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text.noopLocalized).foregroundStyle(NoopHTMLColor.copy).frame(maxWidth: .infinity, alignment: .leading)
            .padding(NoopSpace.cardPadding)
    }

    private var instructions: [String] {
        guard let definition = choice.definition else { return [] }
        if !definition.instructions.isEmpty { return definition.instructions }
        guard let media = definition.mediaId else { return [] }
        return BundledExerciseCatalog.exercises.first { $0.mediaId == media }?.instructions ?? []
    }

    private func muscleName(_ id: String) -> String {
        TrainingMuscleCatalog.all.first { $0.id == id }?.name ?? id.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private var logTip: String {
        switch choice.definition?.mode {
        case .bodyweightReps, .weightedBodyweight:
            "Weight 0 means bodyweight. Enter only added load for a vest or belt."
        case .duration, .distanceDuration:
            "Enter the time in seconds for each set."
        default:
            "Enter the load and completed repetitions for each set. Keep the same load convention between sessions."
        }
    }
}

private extension View {
    /// The exercise sheets' card: Aura's clear glass over the sheet, one radius for every card on these sheets.
    func detailCard(inset: CGFloat = NoopSpace.cardPadding) -> some View {
        modifier(NoopStackSurface(radius: NoopRadius.card, inset: inset))
    }
}

/// A filter sheet for the exercise library: options in titled groups on Aura's cards, the picks kept in
/// view as chips under the header, a Clear, and the result applied with one button. With `bodyMap` the
/// options are muscles: a body map stays pinned above the list, lights each pick, and toggles a muscle
/// when it is tapped on the figure.
struct NoopFitnessChecklist: View {
    struct OptionGroup: Identifiable {
        let title: String
        var symbol: String? = nil
        let options: [(id: String, label: String)]
        var id: String { title }
    }

    let title: String
    let groups: [OptionGroup]
    var bodyMap = false
    @Binding var selection: Set<String>
    @State private var draft = Set<String>()
    @Environment(\.dismiss) private var dismiss

    private var allOptions: [(id: String, label: String)] { groups.flatMap(\.options) }

    var body: some View {
        VStack(spacing: 0) {
            if bodyMap { map.padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.xs) }
            picked
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.l) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
                            HStack(spacing: 6) {
                                if let symbol = group.symbol {
                                    Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(NoopQuietInk())
                                        .accessibilityHidden(true)
                                }
                                NoopSectionLabel(group.title)
                            }
                            VStack(spacing: 0) {
                                ForEach(Array(group.options.enumerated()), id: \.element.id) { index, option in
                                    if index > 0 { Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSpace.cardPadding) }
                                    row(option.id, option.label)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                            .detailCard()
                        }
                    }
                }
                .padding(.horizontal, NoopSpace.gutter)
            }
            .noopScrollFade(top: NoopSpace.m, bottom: NoopSpace.l)
            // Below the list, not over it: nothing has to sit behind the button to hide the rows.
            NoopActionButton(title: draft.isEmpty ? "Show all exercises"
                             : "Show matching exercises") { selection = draft; dismiss() }
                .padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.m).padding(.bottom, NoopSpace.s)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: title, close: { dismiss() }) {
                NoopSheetAction(title: "Clear", enabled: !draft.isEmpty) {
                    noopWithAnimation(.smooth(duration: 0.25)) { draft.removeAll() }
                }
            }
        }
        .foregroundStyle(NoopHTMLColor.ink).font(NoopHTMLFont.sans(NoopType.subhead))
        .tint(NoopHTMLColor.volt).background(NoopCanvasFill()).noopSheet()
        .sensoryFeedback(.selection, trigger: draft)
        .onAppear { draft = selection }
    }

    /// The body with every pick lit, pinned while the list scrolls; tapping a muscle on it picks it.
    private var map: some View {
        let lit = Set(draft.compactMap(FitnessMuscleGroup.forMuscleId))
        return NoopFitnessBodyMap(color: { lit.contains($0) ? NoopHTMLColor.volt : NoopHTMLColor.muted.opacity(0.35) },
                                  onTap: toggle)
            .frame(height: 170).frame(maxWidth: .infinity)
            .padding(.vertical, NoopSpace.s)
            .detailCard(inset: 0)
            .overlay(alignment: .topTrailing) {
                Text(draft.isEmpty ? "Tap a muscle" : "Tap to change")
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopQuietInk())
                    .padding(10)
            }
            .accessibilityHidden(true)
    }

    /// The picks as chips in the order of the list, each one tap from gone.
    @ViewBuilder
    private var picked: some View {
        let chosen = allOptions.filter { draft.contains($0.id) }
        if !chosen.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chosen, id: \.id) { option in
                        Button { noopWithAnimation(.smooth(duration: 0.2)) { _ = draft.remove(option.id) } } label: {
                            HStack(spacing: 6) {
                                Text(option.label.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                            }
                            .foregroundStyle(NoopHTMLColor.volt)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(NoopHTMLColor.volt.opacity(0.14), in: Capsule())
                            .overlay(Capsule().strokeBorder(NoopHTMLColor.volt.opacity(0.5), lineWidth: 1))
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityLabel(Text("Remove \(option.label.noopLocalized)"))
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, NoopSpace.gutter)
            }
            .padding(.top, NoopSpace.s)
            .transition(.opacity)
        }
    }

    /// A tap on the figure toggles every option in that muscle group: on unless all of them already are.
    private func toggle(_ group: FitnessMuscleGroup) {
        let ids = allOptions.map(\.id).filter { FitnessMuscleGroup.forMuscleId($0) == group }
        guard !ids.isEmpty else { return }
        noopWithAnimation(.smooth(duration: 0.2)) {
            if ids.allSatisfy(draft.contains) { draft.subtract(ids) } else { draft.formUnion(ids) }
        }
    }

    private func row(_ id: String, _ label: String) -> some View {
        let on = draft.contains(id)
        let group = bodyMap ? FitnessMuscleGroup.forMuscleId(id) : nil
        return Button {
            noopWithAnimation(.smooth(duration: 0.2)) { if !draft.insert(id).inserted { draft.remove(id) } }
        } label: {
            HStack(spacing: 12) {
                if let group {
                    NoopFitnessBodyMap(color: { $0 == group ? (on ? NoopHTMLColor.volt : NoopHTMLColor.inkSoft)
                                                           : NoopHTMLColor.muted.opacity(0.25) },
                                       compact: true, only: NoopFitnessBodyMap.side(for: group))
                        .frame(width: 26, height: 44)
                        .frame(width: 36)
                        .accessibilityHidden(true)
                }
                Text(label.noopLocalized).foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: 8)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(on ? AnyShapeStyle(NoopHTMLColor.volt) : AnyShapeStyle(NoopQuietInk()))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, NoopSpace.cardPadding).frame(minHeight: 54)
            .background(on ? NoopHTMLColor.volt.opacity(0.07) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A new exercise of the wearer's own, built top to bottom: its name, how its sets are logged, its gear,
/// and the muscles it works on the same body map the exercise sheet shows. The first muscle tapped is the
/// main one (amber), any more are worked too (blue); tapping a lit muscle again takes it off.
struct NoopFitnessCustomExercise: View {
    let onSave: (NoopFitnessExerciseChoice) -> Void
    @Environment(Repository.self) private var repo
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var name = ""
    @State private var mode: TrainingMeasurementMode = .weightReps
    @State private var equipment = "dumbbell"
    @State private var allGear = false
    @State private var primary: String?
    @State private var secondaries: [String] = []
    @State private var error: String?
    @State private var saving = false
    @FocusState private var naming: Bool

    private static let modes: [(TrainingMeasurementMode, String, String)] = [
        (.weightReps, "Weight", "scalemass"),
        (.bodyweightReps, "Reps", "figure.strengthtraining.functional"),
        (.duration, String(localized: "exercise.mode.time", defaultValue: "Time",
                           comment: "How an exercise is logged: by how long each set lasts (a duration), not the clock time"), "timer"),
    ]
    /// The gear with a picture tile; every other known kind is a chip behind More.
    private static let tileGear = NoopFilterTile.Gear.allCases.map(\.rawValue)
    private static let otherGear = TrainingEquipmentCatalog.known.subtracting(tileGear).sorted()
    private static let regions: [(TrainingBodyRegion, String)] = [
        (.chest, "Chest"), (.shoulders, "Shoulders"), (.arms, "Arms"), (.back, NoopFitnessExercisePicker.areaName("Back")),
        (.core, NoopFitnessExercisePicker.areaName("Core")), (.legs, "Legs"),
    ]

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.l) {
                    TextField("Exercise name", text: $name)
                        .font(NoopHTMLFont.sans(NoopType.title3, weight: .semibold))
                        .focused($naming).submitLabel(.done)
                        .padding(.horizontal, NoopSpace.cardPadding).frame(height: 60)
                        .detailCard()
                    section("How you log it") {
                        HStack(spacing: NoopSpace.s) {
                            ForEach(Self.modes, id: \.1) { value, title, symbol in modeCard(value, title, symbol) }
                        }
                    }
                    section("Equipment") {
                        VStack(alignment: .leading, spacing: NoopSpace.s) {
                            NoopFilterTileRow(label: "Equipment") {
                                ForEach(NoopFilterTile.Gear.allCases, id: \.self) { kind in
                                    NoopFilterTile(title: label(kind.rawValue), picture: kind.picture, lit: equipment == kind.rawValue) {
                                        noopWithAnimation(NoopMotion.swap) { equipment = kind.rawValue }
                                    }
                                    .equatable()
                                }
                                NoopFilterTile(title: "More", picture: .symbol("ellipsis"), lit: !Self.tileGear.contains(equipment)) {
                                    noopWithAnimation(NoopMotion.swap) { allGear.toggle() }
                                }
                                .equatable()
                            }
                            if allGear {
                                NoopFlowLayout(spacing: 8) {
                                    ForEach(Self.otherGear, id: \.self) { id in
                                        NoopChip(title: label(id), isOn: equipment == id) { equipment = id }
                                    }
                                }
                            }
                        }
                    }
                    section("Muscles") {
                        VStack(alignment: .leading, spacing: NoopSpace.m) {
                            VStack(spacing: NoopSpace.s) {
                                NoopFitnessBodyMap(color: mapColor).frame(height: 240).frame(maxWidth: .infinity)
                                    .accessibilityHidden(true)
                                HStack(spacing: NoopSpace.m) {
                                    legend("Main", NoopHTMLColor.amber)
                                    legend("Also works", NoopHTMLColor.blue)
                                }
                            }
                            Text(primary == nil ? "Tap the muscle it works most." : "Tap any others it works too.")
                                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            ForEach(Self.regions, id: \.0) { region, title in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                        .foregroundStyle(NoopQuietInk())
                                    NoopFlowLayout(spacing: 6) {
                                        ForEach(TrainingMuscleCatalog.all.filter { TrainingBodyRegion.forMuscle($0.id) == region }) { muscle in
                                            muscleChip(muscle)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(NoopSpace.cardPadding)
                        .detailCard()
                    }
                    if let error {
                        Text(error.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopPageInk(NoopHTMLColor.red))
                    }
                }
                .padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.s)
            }
            .noopScrollFade(bottom: NoopSpace.l)
            .scrollDismissesKeyboard(.interactively)
            // Below the list, not over it: nothing has to sit behind a disabled button to hide the chips.
            HStack(spacing: NoopSpace.s) {
                // The muscles picked so far, kept in view while the chips scroll by.
                if primary != nil {
                    NoopFitnessBodyMap(color: mapColor, compact: true)
                        .frame(width: 64, height: 52)
                        .padding(.horizontal, 6)
                        .detailCard(inset: 0)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                        .accessibilityHidden(true)
                }
                NoopActionButton(title: saving ? "Saving…" : "Create exercise", enabled: !trimmed.isEmpty && primary != nil && !saving) {
                    Task { await save() }
                }
            }
            .noopAnimation(.smooth(duration: 0.25), value: primary == nil)
            .padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.m).padding(.bottom, NoopSpace.s)
        }
        .noopSheetHeader { NoopSheetHeader(title: "New exercise", close: { dismiss() }) { EmptyView() } }
        .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
        .tint(NoopHTMLColor.volt).background(NoopCanvasFill())
        .sensoryFeedback(.selection, trigger: secondaries.count + (primary == nil ? 0 : 100))
        .onAppear { naming = true }
    }

    private func label(_ id: String) -> String { NoopGearName.of(id) }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel(title)
            content()
        }
    }

    private func modeCard(_ value: TrainingMeasurementMode, _ title: String, _ symbol: String) -> some View {
        let on = mode == value
        return Button { noopWithAnimation(.smooth(duration: 0.2)) { mode = value } } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                    .accessibilityHidden(true)
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
            }
            .foregroundStyle(on ? NoopHTMLColor.volt : NoopHTMLColor.inkSoft)
            .frame(maxWidth: .infinity, minHeight: 84)
            .modifier(NoopStackSurface(tint: on ? NoopHTMLColor.volt : .clear, radius: NoopRadius.control, inset: 0))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                .strokeBorder(on ? NoopHTMLColor.volt.opacity(0.7) : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func muscleChip(_ muscle: TrainingMuscle) -> some View {
        let isMain = primary == muscle.id
        let isAlso = secondaries.contains(muscle.id)
        let tint: Color? = isMain ? NoopHTMLColor.amber : isAlso ? NoopHTMLColor.blue : nil
        return Button {
            noopWithAnimation(.smooth(duration: 0.2)) {
                if isMain { primary = secondaries.isEmpty ? nil : secondaries.removeFirst() }
                else if isAlso { secondaries.removeAll { $0 == muscle.id } }
                else if primary == nil { primary = muscle.id }
                else { secondaries.append(muscle.id) }
            }
        } label: {
            Text(muscle.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(tint ?? NoopHTMLColor.inkSoft)
                .padding(.horizontal, 12).frame(height: 32)
                .background(tint?.opacity(0.16) ?? NoopHTMLColor.card(sky: !reduceTransparency), in: Capsule())
                .overlay(Capsule().strokeBorder(tint?.opacity(0.6) ?? NoopHTMLColor.border, lineWidth: 1))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityValue(isMain ? Text("Main muscle") : isAlso ? Text("Also works") : Text(verbatim: ""))
        .accessibilityAddTraits(isMain || isAlso ? .isSelected : [])
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
        }
    }

    private func mapColor(_ group: FitnessMuscleGroup) -> Color {
        if primary.flatMap(FitnessMuscleGroup.forMuscleId) == group { return NoopHTMLColor.amber }
        if secondaries.contains(where: { FitnessMuscleGroup.forMuscleId($0) == group }) { return NoopHTMLColor.blue.opacity(0.7) }
        return NoopHTMLColor.muted.opacity(0.35)
    }

    private func save() async {
        guard let primary else { return }
        guard let store = await repo.storeHandle() else { error = String(localized: "Storage is unavailable. Try again."); return }
        saving = true
        defer { saving = false }
        let title = trimmed
        do {
            let existing = try await store.liftExercises(deviceId: repo.deviceId)
            guard !existing.contains(where: { NoopFitnessExercisePicker.fold($0.name) == NoopFitnessExercisePicker.fold(title) }) else {
                error = String(localized: "An exercise with this name already exists."); return
            }
            let exercise = TrainingExercise(id: "custom-\(UUID().uuidString)", title: title, mode: mode,
                                            primaryMuscleId: primary, secondaryMuscleIds: secondaries.filter { $0 != primary },
                                            equipmentIds: [equipment])
            let choice = NoopFitnessExerciseChoice.choice(exercise, yours: true)
            let json = String(decoding: try JSONEncoder().encode(exercise), as: UTF8.self)
            _ = try await store.upsertLiftExercises([.init(id: exercise.id, deviceId: repo.deviceId, name: title,
                primaryMuscle: choice.primary, secondaryMuscles: choice.secondaries,
                createdAt: Int(Date().timeIntervalSince1970), lastUsedTs: nil, definitionJSON: json)])
            onSave(choice); dismiss()
        } catch { self.error = String(localized: "The exercise could not be saved. Try again.") }
    }
}
#endif

#if os(iOS)
/// Safari inside the app for the YouTube search, so the wearer comes back to the exercise when done.
struct NoopExerciseBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let browser = SFSafariViewController(url: url)
        browser.dismissButtonStyle = .close
        return browser
    }

    func updateUIViewController(_ browser: SFSafariViewController, context: Context) {}
}
#endif
