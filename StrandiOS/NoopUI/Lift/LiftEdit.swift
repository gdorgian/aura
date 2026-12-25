#if os(iOS)
import SwiftUI
import StrandFitness
import StrandAnalytics
import UniformTypeIdentifiers
import Security
import WhoopStore
import StrandImport
import StrandTraining

// MARK: - lift-edit

struct NoopLiftEditScreen: View {
    var navigation: NoopNavigation
    let flow: NoopLiftFlowModel
    @Environment(Repository.self) private var repo
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @State private var rows: [LiftSetRow] = []
    @State private var deleted: Set<String> = []
    @State private var saving = false
    @State private var saved = false
    @State private var saveError: String?

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    private var kept: [LiftSetRow] { rows.filter { !deleted.contains($0.id) } }
    private var working: [LiftSetRow] { kept.filter { !$0.isWarmup } }
    private var volume: Double { working.compactMap(\.volumeKg).reduce(0, +) }
    private var selectedExercise: String { rows.first?.exercise ?? "Recorded sets" }
    /// Every exercise in the session, in the order it was done, each corrected in its own card.
    private var exercises: [String] {
        var seen: [String] = []
        for row in rows where !row.isWarmup && !seen.contains(row.exercise) { seen.append(row.exercise) }
        return seen.isEmpty ? [selectedExercise] : seen
    }
    private func displayIndices(_ exercise: String) -> [Int] {
        rows.indices.filter { rows[$0].exercise == exercise && !rows[$0].isWarmup }
    }

    var body: some View {
        NoopScreen(bottomInset: 40, topInset: 58, columns: true) {
            // A split window (the iPhone Duo open): cut once, where the two sides come out most even.
            NoopSpreadStack(spacing: 14) {
                HStack {
                    Button("Cancel") { navigation.back(or: .liftDetail) }
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.blueLight)
                        .buttonStyle(NoopPlainHitStyle()).frame(minHeight: 36)
                    Spacer()
                    NoopSectionLabel("Correcting")
                    Spacer()
                    Button(saving ? "Saving…" : "Save") { Task { await save() } }
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                        .buttonStyle(NoopPlainHitStyle()).disabled(saving)
                }
                NoopLiftTitle(title: editTitle,
                              subtitle: "Change what you logged. What was measured during the session — your pulse, the minutes, the cost — is not touched by anything here.")

                if saved {
                    HStack(spacing: 11) {
                        NoopCanonicalGlyph(name: .check, size: 19, color: Color(hex: 0x6FBF7F))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Saved").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(Color(hex: 0xA8E0B0))
                            Text("\(working.count) working sets, \(groupedWeight(volume)). The session’s figures are recomputed from what is here now.")
                                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                        }
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: 0x6FBF7F).opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(hex: 0x6FBF7F).opacity(0.22), lineWidth: 0.5))
                }

                ForEach(exercises, id: \.self) { exercise in
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        NoopSectionLabel(exercise)
                        Spacer()
                        Text(totalText(exercise))
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                            .monospacedDigit()
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(displayIndices(exercise).enumerated()), id: \.element) { position, index in
                            editRow(index, number: position + 1, first: position == 0)
                        }
                    }
                    Button { addSet(to: exercise) } label: {
                        HStack(spacing: 9) {
                            NoopCanonicalGlyph(name: .plus, size: 16, color: NoopHTMLColor.blueLight)
                            Text("Add a set you forgot")
                                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.blueLight)
                            Spacer()
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(NoopPlainHitStyle())
                    .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 0.5) }
                }
                .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 14)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                }

                Text("A corrected session is the session. Aura keeps one record and this screen edits it — there is no second, truer copy kept somewhere you cannot see.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
        }
        // The number pads have no return key; dragging the page down is the way out.
        .scrollDismissesKeyboard(.interactively)
        .task { await load() }
        .alert("Correction not saved", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) { saveError = nil }
        } message: {
            Text(saveError ?? "Your original session is still on this phone. Try saving again.")
        }
    }

    /// `number` is the set's place in its exercise, as the session summary numbers it.
    private func editRow(_ index: Int, number: Int, first: Bool) -> some View {
        let isDeleted = deleted.contains(rows[index].id)
        return HStack(spacing: 10) {
            Text("\(number)")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                .frame(width: 20, alignment: .leading)
            HStack(spacing: 7) {
                TextField("—", text: weightBinding(index))
                    .keyboardType(.decimalPad).multilineTextAlignment(.center)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(isDeleted ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    .frame(width: 76, height: 36)
                    .background(isDeleted ? Color.clear : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).strokeBorder(isDeleted ? Color.clear : Color.white.opacity(0.12), lineWidth: 0.5))
                    .strikethrough(isDeleted)
                    .disabled(isDeleted)
                Text("×").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                TextField("—", text: repsBinding(index))
                    .keyboardType(.numberPad).multilineTextAlignment(.center)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(isDeleted ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    .frame(width: 48, height: 36)
                    .background(isDeleted ? Color.clear : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).strokeBorder(isDeleted ? Color.clear : Color.white.opacity(0.12), lineWidth: 0.5))
                    .strikethrough(isDeleted)
                    .disabled(isDeleted)
                if isDeleted {
                    Text("deleted")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            Spacer(minLength: 4)
            Button {
                if isDeleted { deleted.remove(rows[index].id) } else { deleted.insert(rows[index].id) }
            } label: {
                if isDeleted {
                    Text("Undo").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.blueLight)
                } else {
                    NoopCanonicalGlyph(name: .trash, size: 17, color: NoopHTMLColor.copy.opacity(0.82))
                }
            }
            .buttonStyle(NoopPlainHitStyle()).frame(minWidth: 44, minHeight: 44)
        }
        .frame(minHeight: 48).opacity(isDeleted ? 0.5 : 1)
        .overlay(alignment: .top) {
            if !first { Rectangle().fill(Color.white.opacity(0.055)).frame(height: 0.5) }
        }
    }

    /// One exercise's working sets and what they moved, so a card counts only its own rows.
    private func totalText(_ exercise: String) -> String {
        let all = rows.filter { !$0.isWarmup && $0.exercise == exercise }
        let mine = working.filter { $0.exercise == exercise }
        let moved = mine.compactMap(\.volumeKg).reduce(0, +)
        let noun = mine.count == 1 ? String(localized: "working set") : String(localized: "working sets")
        let suffix = moved > 0 ? "\(mine.count) \(noun) · \(groupedWeight(moved))" : "\(mine.count) \(noun)"
        return all.count == mine.count ? suffix : "\(all.count) → \(suffix)"
    }

    private var editTitle: String {
        let record = flow.selectedSession
        let name = record?.programName ?? "A lift"
        let day = record.map { Date(timeIntervalSince1970: TimeInterval($0.startTs)).formatted(.dateTime.weekday(.wide)) }
        return day.map { "\(name), \($0)" } ?? name
    }

    private func load() async {
        if flow.sessionSets.isEmpty {
            await flow.loadSession(id: navigation.selectedLiftSessionID, repo: repo)
        }
        rows = flow.sessionSets
        deleted = flow.deletedSetIDs
    }

    private func addSet(to exercise: String) {
        guard let source = kept.last(where: { $0.exercise == exercise })
                ?? rows.last(where: { $0.exercise == exercise }),
              let session = flow.selectedSession ?? recordFallback else { return }
        let next = (rows.filter { $0.exercise == source.exercise }.map(\.setIndex).max() ?? 0) + 1
        rows.append(LiftSetRow(id: UUID().uuidString, deviceId: repo.deviceId, sessionId: session.id,
                               ord: rows.count, exercise: source.exercise,
                               primaryMuscle: source.primaryMuscle, secondaryMuscles: source.secondaryMuscles,
                               setIndex: next, weightKg: nil, reps: nil, rpe: nil,
                               isWarmup: false, startTs: nil, endTs: nil, restSec: nil, note: nil))
    }

    private var recordFallback: LiftSessionRow? {
        nil
    }

    private func save() async {
        guard !saving else { return }
        guard let store = await repo.storeHandle(),
              let sessionID = flow.selectedSession?.id ?? navigation.selectedLiftSessionID else {
            saveError = "The session could not be opened. Nothing was changed."
            return
        }
        saving = true
        defer { saving = false }
        let survivors = rows.filter { !deleted.contains($0.id) }.enumerated().map { ord, source -> LiftSetRow in
            var row = source; row.ord = ord; return row
        }
        do {
            try await store.replaceLiftSessionSets(sessionId: sessionID, rows: survivors)
            NoopFitnessModel.markChanged()
        } catch {
            saveError = "The corrected sets could not be written. Your original session is unchanged."
            return
        }
        flow.sessionSets = survivors; flow.deletedSetIDs = []; flow.editSaved = true
        noopWithAnimation(NoopMotion.swap) { saved = true }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        navigation.back(or: .liftDetail)
    }

    private func weightBinding(_ index: Int) -> Binding<String> {
        Binding(get: {
            guard rows.indices.contains(index), let kg = rows[index].weightKg else { return "" }
            return LiftFormat.trim(LiftFormat.display(fromKilograms: kg, system: units))
        }, set: {
            guard rows.indices.contains(index) else { return }
            rows[index].weightKg = Double($0.replacingOccurrences(of: ",", with: "."))
                .map { LiftFormat.kilograms(fromDisplay: $0, system: units) }
        })
    }
    private func repsBinding(_ index: Int) -> Binding<String> {
        Binding(get: { rows.indices.contains(index) ? rows[index].reps.map(String.init) ?? "" : "" },
                set: { if rows.indices.contains(index) { rows[index].reps = Int($0) } })
    }
    private func groupedWeight(_ kg: Double) -> String {
        guard kg > 0 else { return "no volume" }
        let shown = LiftFormat.display(fromKilograms: kg, system: units)
        return "\(shown.formatted(.number.precision(.fractionLength(0)).grouping(.automatic))) \(LiftFormat.weightUnit(units))"
    }
}
#endif
