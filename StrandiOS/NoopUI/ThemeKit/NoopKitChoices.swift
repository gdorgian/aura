import SwiftUI

// MARK: - Choices between whole ways of drawing
//
// Each of these changes a family of parts at once: every chart, every round control, every list of measures. The first
// case is what a recipe theme draws without a word about it.

extension NoopThemeRecipe {
    struct Style: Hashable, Sendable {
        var marks = Marks.solid
        var controls = Controls.glass
        var words = Words.labels
        var rows = Rows.sheet
        /// The line across a card between two parts of it; nil keeps a pale one.
        var line: NoopKitColor? = nil
        /// A workout's strain and a nap's minutes stand on a block of this colour in the Timeline; nil keeps them plain.
        var pill: NoopKitColor? = nil
    }

    /// Charts, bars and range bars: solid shapes, or fields of fine dots that fade from their own top.
    enum Marks: Hashable, Sendable { case solid, dots }
    /// The round buttons, the day switch and the segments: Aura's glass, or dark round ones with a white segment,
    /// or flat ones with the day, the segment and the edge of a second button in the colour of the selected tab.
    enum Controls: Hashable, Sendable { case glass, filled, colored }
    /// A section's name and a card's: small labels, or wide thin capitals over a section and a plain line on a card.
    enum Words: Hashable, Sendable { case labels, spaced }
    /// A tap on a measure in a list opens its sheet, or the row itself with the week in it.
    enum Rows: Hashable, Sendable { case sheet, opening }
}

extension NoopThemeRecipe {
    var dotted: Bool { style.marks == .dots }
    var filled: Bool { style.controls == .filled }
    /// Titles are plain white words, not in their card's colour.
    var titlesInk: Bool { titles == .white || titles == .page || titles == .signed }
    var spaced: Bool { style.words == .spaced }
    var opens: Bool { style.rows == .opening }
    /// Aura's colours for good news and for stress as the recipe's own, where calm needs no colour; any other as it is.
    func said(_ color: Color) -> Color {
        switch color {
        case NoopHTMLColor.green: Color(hex: scores.high)
        case NoopStressPalette.low: .white
        case NoopStressPalette.medium: Color(hex: scores.medium)
        case NoopStressPalette.high: Color(hex: scores.low)
        default: color
        }
    }
    /// A round control's fill, and the breath of white around it.
    var control: Color { Color(hex: card.raised) }
    static let controlEdge = 0.07
}

// MARK: The dark round controls

private struct NoopKitControl<S: InsettableShape>: ViewModifier {
    let recipe: NoopThemeRecipe
    let shape: S

    func body(content: Content) -> some View {
        content.background(recipe.control, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(NoopThemeRecipe.controlEdge), lineWidth: 1))
    }
}

extension View {
    func noopKitControl<S: InsettableShape>(_ recipe: NoopThemeRecipe, in shape: S) -> some View { modifier(NoopKitControl(recipe: recipe, shape: shape)) }
}

/// The strap's charge as a round control: the figure alone, in amber when it runs low, a bolt while it charges.
struct NoopKitBattery: View {
    let recipe: NoopThemeRecipe
    let percent: Int?
    let charging: Bool
    let tint: Color

    var body: some View {
        HStack(spacing: 1) {
            if charging { Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold)).foregroundStyle(NoopHTMLColor.green) }
            Text(verbatim: percent.map { "\($0)%" } ?? "—").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(tint)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 4)
        .frame(width: NoopCloseButton.side, height: NoopCloseButton.side)
        .noopKitControl(recipe, in: Circle())
        .contentShape(Circle())
    }
}

/// A page's day in three controls: a step back, the day with its calendar, a step forward.
struct NoopKitDaySwitch: View {
    let recipe: NoopThemeRecipe
    let label: String
    let backOn: Bool
    let nextOn: Bool
    let back: () -> Void
    let next: () -> Void
    let openCalendar: () -> Void
    private static let side: CGFloat = 36

    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            arrow("chevron.left", "Previous day", backOn, back)
            Button(action: openCalendar) {
                HStack(spacing: 7) {
                    Image(systemName: "calendar").font(.system(size: 13, weight: .medium)).accessibilityHidden(true)
                    Text(verbatim: label).font(NoopHTMLFont.sans(NoopType.caption)).noopCapsTracking(1.7).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(NoopHTMLColor.ink)
                .padding(.horizontal, 14)
                .frame(minWidth: 110, minHeight: Self.side)
                .noopKitControl(recipe, in: Capsule())
                .noopHitTarget()
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel("\(label), open the calendar")
            arrow("chevron.right", "Next day", nextOn, next)
        }
    }

    private func arrow(_ symbol: String, _ name: LocalizedStringKey, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.chevronDim)
                .frame(width: Self.side, height: Self.side)
                .noopKitControl(recipe, in: Circle())
                .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(!on)
        .accessibilityLabel(name)
    }
}

// MARK: Words

/// A section's name on the page, thin and widely spaced, or a card's name on the card.
struct NoopKitWords: View {
    let text: String
    var heading = false

    var body: some View {
        Text(verbatim: heading ? text.noopCaps : text)
            .font(heading ? NoopHTMLFont.outfit(20, weight: .light) : NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
            .noopCapsTracking(heading ? 2 : 0)
            .foregroundStyle(NoopHTMLColor.ink)
            .lineLimit(heading ? 2 : 1).minimumScaleFactor(0.8)
    }
}

/// The name of a part of a page in Aura's type, or as the recipe writes it.
struct NoopKitHeading: View {
    let text: String
    @Environment(\.noopRecipe) private var recipe
    init(_ text: String) { self.text = text }

    var body: some View {
        Group {
            if recipe?.spaced == true {
                NoopKitWords(text: text.noopLocalized, heading: true)
            } else if let recipe, recipe.figures == .serif {
                Text(verbatim: text.noopLocalized).font(recipe.sectionTitle).foregroundStyle(recipe.letters)
            } else {
                Text(verbatim: text.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3)).tracking(-0.4).foregroundStyle(NoopHTMLColor.ink)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// Small spaced capitals behind a dot in the same colour: where a reading stands.
struct NoopKitVerdict: View {
    let text: String
    let color: Color
    var dot = true

    var body: some View {
        HStack(spacing: 6) {
            if dot { Circle().fill(color).frame(width: 6, height: 6).accessibilityHidden(true) }
            Text(verbatim: text.noopCaps).font(NoopHTMLFont.sans(NoopType.caption)).noopCapsTracking(1.7).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
    }
}

struct NoopKitLine: View {
    let recipe: NoopThemeRecipe
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle().fill(recipe.style.line.map { Color(hex: $0) } ?? .white.opacity(0.13)).frame(height: 2 / max(2, scale)).accessibilityHidden(true)
    }
}
