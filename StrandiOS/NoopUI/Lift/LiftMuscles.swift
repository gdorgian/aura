#if os(iOS)
import SwiftUI
import StrandFitness
import StrandAnalytics
import UniformTypeIdentifiers
import Security
import WhoopStore
import StrandImport
import StrandTraining

// MARK: - lift-muscles

struct NoopLiftMuscleRegion: Identifiable {
    let region: TrainingBodyRegion
    let muscles: [TrainingMuscle]
    let total: Double
    let recoveryRead: String?
    var id: String { region.rawValue }
}

struct NoopLiftMusclesScreen: View {
    var navigation: NoopNavigation
    let flow: NoopLiftFlowModel
    @Environment(Repository.self) private var repo
    @State private var weekSets: [LiftSetRow] = []
    @State private var weekSessionCount = 0
    @State private var loaded = false

    private static let visibleRegions: [TrainingBodyRegion] = [.chest, .shoulders, .arms, .back, .core, .legs]
    private static let indentedMuscles: Set<String> = [
        "upper_traps", "lower_traps", "upper_abs", "lower_abs",
        "inner_quadriceps", "outer_quadriceps",
    ]

    private var workingSets: [LiftSetRow] { weekSets.filter { !$0.isWarmup } }
    private var uniqueExercises: [String] { Array(Set(workingSets.map(\.exercise))).sorted() }
    private var unresolvedExercises: [String] {
        uniqueExercises.filter { ExerciseAnatomyCatalog.resolve(title: $0) == nil }
    }
    private var isAbsent: Bool { loaded && workingSets.isEmpty }
    private var isCalibrating: Bool {
        loaded && !workingSets.isEmpty && (weekSessionCount < 5 || !unresolvedExercises.isEmpty)
    }
    private var credits: [String: Double] {
        var result: [String: Double] = [:]
        for set in workingSets {
            guard let anatomy = ExerciseAnatomyCatalog.resolve(title: set.exercise) else { continue }
            for id in anatomy.primaryMuscleIds { result[id, default: 0] += 1 }
            for id in anatomy.secondaryMuscleIds { result[id, default: 0] += 0.5 }
        }
        return result
    }
    private var regions: [NoopLiftMuscleRegion] {
        Self.visibleRegions.map { region in
            let muscles = TrainingMuscleCatalog.all.filter { TrainingBodyRegion.forMuscle($0.id) == region }
            let total = muscles.reduce(0.0) { value, muscle in
                value + (Self.indentedMuscles.contains(muscle.id) ? 0 : credits[muscle.id, default: 0])
            }
            return NoopLiftMuscleRegion(region: region, muscles: muscles, total: total,
                                        recoveryRead: nil)
        }
    }
    private var maxCredit: Double { max(1, credits.values.max() ?? 1) }

    var body: some View {
        // A split window (the iPhone Duo open): the title and how sets are counted before the fold, kept in view,
        // the regions after it.
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 14) {
                NoopLiftBackHeader(label: "Session") { navigation.back(or: .liftDetail) }
                NoopLiftTitle(title: "Muscles", subtitle: intro)
                if !isAbsent { arithmeticCard }
                if isCalibrating { calibratingCard }
            } content: {
                if loaded && !isAbsent && !isCalibrating {
                    VStack(spacing: 9) { ForEach(regions) { regionCard($0) } }
                    provenanceCard
                }
                if isAbsent { absentCard }
                Text("Seven regions and thirty-three muscles, which is what the catalogue actually knows. Credited sets are a count of work, not a target: there is no weekly figure to hit here and nothing on this screen goes red.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
            }
        }
        .task { await loadWeek() }
    }

    private var intro: String {
        if isAbsent { return "What your lifting credited, once there is some." }
        if isCalibrating { return "What your lifting credited, over seven days. Too little of it yet to state a figure." }
        return weekSessionCount == 1 ? "Credited sets over seven days, from the one session in them."
            : String(localized: "Credited sets over seven days, from the \(weekSessionCount) sessions in them.")
    }

    private var arithmeticCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            NoopSectionLabel("How a set is credited")
            (Text("A working set counts ").foregroundStyle(NoopHTMLColor.inkSoft)
             + Text("1.0").fontWeight(.semibold).foregroundStyle(NoopHTMLColor.ink)
             + Text(" to the muscle the exercise is built around and ").foregroundStyle(NoopHTMLColor.inkSoft)
             + Text("0.5").fontWeight(.semibold).foregroundStyle(NoopHTMLColor.ink)
             + Text(" to the ones it also uses. Stabilisers count nothing — they are written down, not credited. Warm-ups count nothing either.").foregroundStyle(NoopHTMLColor.inkSoft))
                .font(NoopHTMLFont.sans(NoopType.caption)).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 15)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private var calibratingCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(weekSessionCount) sessions recorded")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text("still learning").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.blueLight).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(NoopHTMLColor.blue.opacity(0.13), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            Text(calibratingReason.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(NoopHTMLColor.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.blue.opacity(0.26), lineWidth: 0.5))
    }

    private var calibratingReason: String {
        if !unresolvedExercises.isEmpty {
            return String(localized: "Aura is withholding the figures because \(unresolvedExercises.count) exercises have no reviewed muscle mapping yet. Nothing is guessed from the exercise name.")
        }
        return "Credited sets are held back until a week of lifting is on record, because four sessions in one part of the body would read as a plan rather than a sample. The count is what there is to show, so the count is what is shown."
    }

    private func regionCard(_ group: NoopLiftMuscleRegion) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(regionName(group.region)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer()
                Text(group.total > 0 ? "\(creditString(group.total)) credited" : "nothing this week")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(group.total > 0 ? AnyShapeStyle(NoopHTMLColor.blueLight) : AnyShapeStyle(NoopQuietInk(.muted)))
            }
            VStack(spacing: 9) { ForEach(group.muscles) { muscleRow($0) } }
            if let read = group.recoveryRead, !read.isEmpty {
                Text(read.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.nightLight)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 15)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private func muscleRow(_ muscle: TrainingMuscle) -> some View {
        let value = credits[muscle.id, default: 0]
        let indented = Self.indentedMuscles.contains(muscle.id)
        return HStack(spacing: 10) {
            Text(muscle.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(value > 0 ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(NoopQuietInk(.muted)))
                .padding(.leading, indented ? 12 : 0).frame(width: indented ? 112 : 100, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.06))
                    Capsule().fill(value >= 4 ? NoopHTMLColor.blue : NoopHTMLColor.blue.opacity(0.55))
                        .frame(width: proxy.size.width * min(1, value / maxCredit))
                }
            }
            .frame(height: 5)
            Text(value > 0 ? creditString(value) : "—")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(value > 0 ? NoopHTMLColor.inkSoft : NoopHTMLColor.copy)
                .monospacedDigit().frame(width: 26, alignment: .trailing)
        }
    }

    private var provenanceCard: some View {
        let mapped = uniqueExercises.count - unresolvedExercises.count
        return VStack(alignment: .leading, spacing: 9) {
            NoopSectionLabel("Where the mapping comes from")
            Text("Each credited exercise is resolved through Aura’s reviewed local anatomy catalogue. An exercise without an unambiguous mapping is withheld rather than guessed.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                provenanceChip(String(localized: "\(mapped) checked"), highlighted: true)
                provenanceChip("0 fallbacks")
                provenanceChip("0 you confirmed")
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 15)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private func provenanceChip(_ text: String, highlighted: Bool = false) -> some View {
        Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
            .foregroundStyle(highlighted ? NoopHTMLColor.blueLight : NoopHTMLColor.copy)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(highlighted ? NoopHTMLColor.blue.opacity(0.13) : Color.white.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var absentCard: some View {
        Text("No lifting on record. This screen fills itself the first time you finish a session — there is nothing to set up and nothing to connect.")
            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private func loadWeek() async {
        await flow.refresh(repo: repo)
        guard let store = await repo.storeHandle() else { loaded = true; return }
        let cutoff = Int(Date().timeIntervalSince1970) - 7 * 86_400
        let sessions = flow.sessions.filter { $0.startTs >= cutoff }
        var rows: [LiftSetRow] = []
        for session in sessions {
            rows.append(contentsOf: (try? await store.liftSets(sessionId: session.id)) ?? [])
        }
        weekSessionCount = sessions.count
        weekSets = rows
        loaded = true
    }

    private func regionName(_ region: TrainingBodyRegion) -> String {
        region.rawValue.prefix(1).uppercased() + region.rawValue.dropFirst()
    }

    private func creditString(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", locale: AppLanguage.activeLocale, value)
    }

}
#endif
