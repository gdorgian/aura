import StrandFitness
import SwiftUI

// MARK: - The week's muscular load on the body
//
// The Muscular load view of "Muscle groups" as a card: the same seven days and the same colours by share of the most
// loaded muscle, with the three that took the most in words.

struct NoopMuscleLoad: Equatable {
    /// The most loaded first; only what was trained.
    let groups: [(group: FitnessMuscleGroup, load: Double)]
    private let whole: Double

    init(_ loads: [FitnessMuscleGroup: Double]) {
        groups = loads.filter { $0.value > 0 }.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }.map { ($0.key, $0.value) }
        whole = groups.reduce(0) { $0 + $1.load }
    }

    /// 0…1 of the most loaded muscle; nil when it was not trained.
    func strength(_ group: FitnessMuscleGroup) -> Double? {
        guard let top = groups.first?.load else { return nil }
        return groups.first { $0.group == group }.map { $0.load / top }
    }

    /// Its part of the week's load, in whole percent.
    func percent(_ load: Double) -> Int { whole > 0 ? Int((load / whole * 100).rounded()) : 0 }

    static func == (a: Self, b: Self) -> Bool { a.groups.elementsEqual(b.groups) { $0.group == $1.group && $0.load == $1.load } }
}

struct NoopMuscleLoadCard: View {
    static let section = NoopPageSection(id: "muscle-load", title: "Muscular load", detail: "The last seven days on the body, and the muscles that took the most",
                                         topic: .load, theme: NoopThemeRecipe.flare.id)
    /// A muscle that was not trained, and the body round it.
    private static let rest = Color(hex: 0x54545A), ground = Color(hex: 0x3B3B40)

    /// Nil until it was read.
    let load: NoopMuscleLoad?
    let open: () -> Void
    @Environment(\.noopKit) private var kit

    var body: some View {
        let look = kit ?? .aura, most = look.tone(.move)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Muscular load, last 7 days").font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(look.quiet)
                    Spacer(minLength: 0)
                    chevron(look)
                }
                Text(verbatim: title).font(.system(.title3, weight: .bold)).foregroundStyle(NoopHTMLColor.ink).padding(.top, NoopSpace.xxs)
                if load?.groups.isEmpty == true {
                    Text("Log a workout and the muscles it trained light up here.").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(look.quiet).padding(.top, NoopSpace.xxs)
                }
                NoopFitnessBodyMap(color: { group in load?.strength(group).map { NoopRingDial.mix(Self.rest, most, 0.3 + 0.7 * $0) } ?? Self.rest },
                                   ground: Self.ground)
                    .frame(height: 306).frame(maxWidth: .infinity).padding(.top, 18)
                if let load, !load.groups.isEmpty {
                    HStack(spacing: 10) {
                        Text("Less").fixedSize()
                        Capsule().fill(LinearGradient(colors: [Self.rest, most], startPoint: .leading, endPoint: .trailing)).frame(height: 7)
                        Text("More").fixedSize()
                    }
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(look.quiet).accessibilityHidden(true)
                    .padding(.vertical, 15)
                    ForEach(load.groups.prefix(3), id: \.group) { group, value in
                        NoopWhyLine()
                        ViewThatFits(in: .horizontal) {
                            HStack { name(group); Spacer(minLength: NoopSpace.xs); share(load.percent(value), look) }
                            VStack(alignment: .leading, spacing: 2) { name(group); share(load.percent(value), look) }
                        }
                        .padding(.vertical, 14)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(18)
            .padding(.bottom, load?.groups.isEmpty == false ? -14 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopKitSurface(recipe: look))
            .noopKitOpen(inset: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var title: String {
        guard let load else { return " " }
        return load.groups.first.map { String(localized: "\($0.group.title.noopLocalized) took the most") } ?? String(localized: "No sets logged yet")
    }

    private func name(_ group: FitnessMuscleGroup) -> some View {
        Text(verbatim: group.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
    }
    private func share(_ percent: Int, _ look: NoopThemeRecipe) -> some View {
        Text("\(percent)% of this week's load").font(NoopHTMLFont.sans(NoopType.subhead)).monospacedDigit().foregroundStyle(look.quiet)
    }
    private func chevron(_ look: NoopThemeRecipe) -> some View {
        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(look.quiet).accessibilityHidden(true)
    }
}

/// Adds the seven days up once per change of the training log.
struct NoopMuscleLoadReader: View {
    let history: NoopFitnessHistory
    let open: () -> Void
    @State private var load: NoopMuscleLoad?

    var body: some View {
        NoopMuscleLoadCard(load: load, open: open)
            .noopFrontTask(id: "\(history.muscleEvents.count)|\(history.now.timeIntervalSince1970)") { load = NoopMuscleLoad(history.loadByGroup(asOf: history.now)) }
    }
}
