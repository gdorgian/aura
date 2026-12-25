import SwiftUI

/// The day in three figures: steps, exercise and energy. A past day shows its own, whole.
struct NoopSoFarCard: View {
    static let section = NoopPageSection(id: "so-far", title: "So far today", detail: "Steps, exercise and energy in one row",
                                         topic: .load, theme: NoopThemeRecipe.grain.id)

    /// A figure is nil where the day has no source for it: a dash, never a zero.
    struct Figures: Equatable {
        var steps: Int? = nil
        /// Minutes.
        var exercise: Double? = nil
        /// Kilocalories.
        var energy: Double? = nil

        /// Zero minutes is a reading only once the strap has recorded some of the day.
        static func exercise(_ minutes: Double, recorded: Bool) -> Double? { recorded || minutes > 0 ? minutes : nil }
    }

    let figures: Figures
    var isToday = true
    let open: (NoopTodayTile) -> Void
    @Environment(\.noopKit) private var kit

    var body: some View {
        let look = kit ?? .aura
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopKitTitle(recipe: look, text: isToday ? String(localized: "So far today") : String(localized: "That day"), topic: .move)
            HStack(alignment: .top, spacing: NoopSpace.s) {
                item(String(localized: "Steps"), "shoeprints.fill", figures.steps.map { $0.formatted() }, .steps, look)
                item(String(localized: "so-far.exercise", defaultValue: "Exercise", comment: "Minutes trained today"), "stopwatch", figures.exercise.map(NoopRestRecord.duration), .workout, look)
                item(String(localized: "Energy"), "flame", figures.energy.map { String(localized: "\(Int($0.rounded()).formatted()) kcal") }, .calories, look)
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardFill(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
    }

    private func item(_ name: String, _ symbol: String, _ figure: String?, _ tile: NoopTodayTile, _ look: NoopThemeRecipe) -> some View {
        Button { open(tile) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: symbol).font(.system(size: 13, weight: .medium)).accessibilityHidden(true)
                    Text(verbatim: name).lineLimit(1).minimumScaleFactor(0.7)
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(look.quiet)
                NoopOutlineFigure(text: figure ?? "—", size: 24, unitColor: look.quiet).foregroundStyle(figure == nil ? look.quiet : NoopHTMLColor.ink)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: figure ?? String(localized: "no reading yet")))
        .accessibilityAddTraits(.isButton)
    }
}
