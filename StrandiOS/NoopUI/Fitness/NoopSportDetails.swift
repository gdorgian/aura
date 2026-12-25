import SwiftUI
import StrandFitness
import WhoopStore

/// The wearer's entries for a session, beside the workout record and keyed by its start. On this phone only.
@MainActor
@Observable
final class NoopSportDetailStore {
    static let shared = NoopSportDetailStore()
    private(set) var sessions: [String: [String: String]]

    /// In UserDefaults so it travels in backups: see `BackupAuraState`, which names this key.
    private static let key = "noop.sport.details"

    private init() {
        let data = UserDefaults.standard.data(forKey: Self.key)
        sessions = data.flatMap { try? JSONDecoder().decode([String: [String: String]].self, from: $0) } ?? [:]
    }

    func values(startTs: Int) -> [String: String] { sessions[String(startTs)] ?? [:] }

    func save(_ values: [String: String], startTs: Int) {
        sessions[String(startTs)] = values.isEmpty ? nil : values
        guard let data = try? JSONEncoder().encode(sessions) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    func clear() {
        sessions = [:]
        UserDefaults.standard.removeObject(forKey: Self.key)
    }
}

/// A session's own figures, or the one line that invites them. Nothing for a sport with no profile.
struct NoopSportDetailsCard: View {
    let row: WorkoutRow
    private let store = NoopSportDetailStore.shared
    @State private var editing = false

    var body: some View {
        if let profile = SportDetailProfile.forSport(row.sport) {
            let figures = profile.figures(store.values(startTs: row.startTs), durationS: row.durationS)
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                if figures.isEmpty {
                    NoopActionButton(title: profile.prompt, systemImage: "plus", variant: .secondary) { editing = true }
                } else {
                    NoopSessionHeading(title: row.sport) {
                        NoopChip(title: "Edit", systemImage: "pencil", isOn: false) { editing = true }
                    }
                    NoopSessionFigures(items: figures.map { .init(label: $0.label, value: $0.value) })
                }
            }
            .sheet(isPresented: $editing) {
                NoopSportDetailsSheet(row: row, profile: profile).noopSheet([.medium, .large])
            }
        }
    }
}

struct NoopSportDetailsSheet: View {
    let row: WorkoutRow
    let profile: SportDetailProfile
    private let store = NoopSportDetailStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String] = [:]
    @State private var scaleIndex: Int?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                ForEach(profile.entries, id: \.field) { entry in
                    switch entry.input {
                    case .count: countRow(entry)
                    case .grade(let scales): gradeRow(entry, scales)
                    case .choice(let options): chips(entry, options)
                    }
                }
                NoopActionButton(title: "Save") {
                    store.save(values, startTs: row.startTs)
                    dismiss()
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xl)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: row.sport) { dismiss() }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            values = store.values(startTs: row.startTs)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
    }

    private func countRow(_ entry: SportDetailProfile.Entry) -> some View {
        let key = entry.field.rawValue
        let value = values[key].flatMap(Int.init)
        return HStack(spacing: NoopSpace.s) {
            label(entry.title)
            Spacer(minLength: NoopSpace.xs)
            NoopIconButton(systemImage: "minus", label: String(localized: "\(entry.title.noopLocalized), one less")) {
                let next = (value ?? 0) - 1
                values[key] = next > 0 ? String(next) : (value == nil ? nil : next == 0 ? "0" : nil)
            }
            Text(value.map(String.init) ?? "—")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .frame(minWidth: 44)
                .contentTransition(.numericText(value: Double(value ?? 0)))
                .accessibilityLabel(entry.title.noopLocalized)
                .accessibilityValue(value.map(String.init) ?? "Not set")
            NoopIconButton(systemImage: "plus", label: String(localized: "\(entry.title.noopLocalized), one more")) {
                values[key] = String((value ?? 0) + 1)
            }
        }
        .sensoryFeedback(.selection, trigger: value)
    }

    /// A saved grade opens on the scale it belongs to; otherwise the first scale.
    private func gradeRow(_ entry: SportDetailProfile.Entry, _ scales: [SportDetailProfile.GradeScale]) -> some View {
        let key = entry.field.rawValue
        let saved = values[key].flatMap { grade in scales.firstIndex { $0.grades.contains(grade) } }
        let index = scaleIndex ?? saved ?? 0
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack {
                label(entry.title)
                Spacer(minLength: NoopSpace.xs)
                ForEach(Array(scales.enumerated()), id: \.offset) { i, scale in
                    NoopChip(title: scale.name, isOn: i == index) { scaleIndex = i }
                }
            }
            chipStrip(entry, scales[index].grades)
        }
    }

    private func chips(_ entry: SportDetailProfile.Entry, _ options: [String]) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            label(entry.title)
            chipStrip(entry, options)
        }
    }

    /// Tapping the chosen one clears it: nothing here is required.
    private func chipStrip(_ entry: SportDetailProfile.Entry, _ options: [String]) -> some View {
        let key = entry.field.rawValue
        return ScrollView(.horizontal) {
            HStack(spacing: NoopSpace.xs) {
                ForEach(options, id: \.self) { option in
                    NoopChip(title: option, isOn: values[key] == option) {
                        values[key] = values[key] == option ? nil : option
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}
