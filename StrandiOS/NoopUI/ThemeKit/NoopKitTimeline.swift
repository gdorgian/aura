import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - The Timeline's moments, a row each

/// What a workout or a nap came to, on a block of the recipe's colour. Nothing else in the Timeline wears one.
struct NoopTimelinePill: View {
    struct Value: Equatable {
        let figure: String
        /// "strain" or "min", not yet translated.
        let unit: String

        /// A workout's stored strain on the wearer's scale, nil when none was stored, or a nap's minutes.
        static func of(_ span: LogTimeline.Span, scale: EffortScale) -> Value? {
            switch span.kind {
            case .workout: span.strain.map { Value(figure: UnitFormatter.effortDisplay($0, scale: scale), unit: "Strain") }
            case .sleep: span.isNap ? Value(figure: "\(span.duration / 60)", unit: "min") : nil
            }
        }
    }

    let value: Value
    let ground: NoopKitColor

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(verbatim: value.figure).font(NoopHTMLFont.outfit(20)).foregroundStyle(.white)
            Text(verbatim: value.unit.noopLocalized.noopCaps).font(NoopHTMLFont.sans(11)).noopCapsTracking(1.5).foregroundStyle(Color(hex: 0xD5E2EA))
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 5)
        .frame(minWidth: 84, minHeight: 36)
        .background(Color(hex: ground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// One moment: its icon, when, what, and what it came to.
struct NoopKitMoment<Icon: View>: View {
    let recipe: NoopThemeRecipe
    let time: String
    let title: String
    var detail: String? = nil
    var macros: Nutrients? = nil
    /// Plain words at the right.
    var right: String? = nil
    var pill: NoopTimelinePill.Value? = nil
    let open: () -> Void
    @ViewBuilder var icon: Icon
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                icon.frame(width: 30).accessibilityHidden(true)
                if type.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 6) { words; end }
                    Spacer(minLength: 0)
                } else {
                    words.layoutPriority(1)
                    Spacer(minLength: 0)
                    end
                }
                NoopFixedChevron(direction: .right, color: recipe.quiet)
            }
            .padding(.leading, 15).padding(.trailing, 17).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background { NoopKitSurface(recipe: recipe) }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Text(verbatim: time).foregroundStyle(NoopHTMLColor.copy)
                Text(verbatim: title).foregroundStyle(NoopHTMLColor.ink)
            }
            .font(NoopHTMLFont.sans(17))
            if let macros {
                NoopMacroLine(kcal: macros[.energy] ?? macros.energyFromMacros, nutrients: macros)
            } else if let detail, !detail.isEmpty {
                Text(verbatim: detail).font(NoopHTMLFont.sans(13)).foregroundStyle(recipe.quiet)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
    }

    @ViewBuilder private var end: some View {
        if let pill, let ground = recipe.style.pill {
            NoopTimelinePill(value: pill, ground: ground)
        } else if let right {
            Text(verbatim: right).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(recipe.quiet).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

/// A moment's own symbol, plain and white.
struct NoopKitSymbol: View {
    let name: String
    var body: some View { Image(systemName: name).symbolVariant(.fill).font(.system(size: 18, weight: .medium)).foregroundStyle(.white) }
}
