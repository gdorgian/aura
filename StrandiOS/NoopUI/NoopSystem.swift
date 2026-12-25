#if os(iOS)
import SwiftUI
import UIKit
import StrandDesign

// NoopSystem — the one place sizes are decided.
//
// Screens choose from these and never set a font size, control height, corner radius or spacing value of
// their own. The structure follows how mature SwiftUI design systems are organised (tokens first, then a
// small set of components that only take a size and a variant), and the values follow Apple's iOS text
// styles and 44 pt hit-area rule. Colours and font families stay in NoopDesign (`NoopHTMLColor`,
// `NoopHTMLFont`); this file decides how big things are and how they pair.

// MARK: - Tokens

/// The type scale. The roles are the 11.7 handoff's (`NoopSpecType`: caption, subline, row label, row
/// title, card title…), set larger than the handoff draws them, for a roomier read, so the hierarchy is the
/// designer's and the sizes are Apple-sized. Every screen
/// uses a step, never a number, so the whole app moves together when a step changes.
enum NoopType {
    /// Uppercase section captions, chart axes, badges. (Handoff caption 10.)
    static let eyebrow: CGFloat = 12
    /// Sub-lines under a row or value: units, dates, explanations. (Handoff subline 11.5.)
    static let caption: CGFloat = 14
    /// Row labels and supporting copy. (Handoff rowLabel / body 13.5.)
    static let footnote: CGFloat = 15
    /// Row titles, button labels, table values. (Handoff cardTitle 14, buttonLabel 12.5.)
    static let subhead: CGFloat = 17
    /// Card titles and primary values in a row. (Handoff rowFigure 17.)
    static let body: CGFloat = 18
    /// Values inside cards, section heads. (Handoff sectionHead 19, headline 23.)
    static let title3: CGFloat = 24
    /// Page values and screen titles. (Handoff screenTitle 25.)
    static let title2: CGFloat = 30
    /// The largest numbers.
    static let title1: CGFloat = 36
    /// One number filling a full-screen story page: Year in Sport, and the year's bar as it is set. Nowhere else.
    static let display: CGFloat = 84
}

/// Spacing on a 4 pt grid. Gaps between things use these and nothing else.
enum NoopSpace {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let s: CGFloat = 12
    static let m: CGFloat = 16
    static let l: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32

    // Layout roles (12.1.5): the space BETWEEN blocks comes from these and nothing else, so every page
    // keeps the same rhythm. Micro spacing inside a component (a value over its label) stays local.
    /// Page edge to content: 20 pt, Apple's margin on the large phones.
    static let gutter: CGFloat = 20
    /// Card edge to its content.
    static let cardPadding: CGFloat = m
    /// Card to card on a page, and tile to tile in a row.
    static let cardGap: CGFloat = s
    /// One group of cards to the next, where the next opens with a header.
    static let sectionGap: CGFloat = xl
    /// A section header to the card it names.
    static let headerToCard: CGFloat = xs
    /// Row to row inside a card.
    static let rowGap: CGFloat = s
}

/// Corner radii. Three shapes, so every surface reads as one family.
/// Reduce Motion for every animation the app starts (28 Oct 2026): with it on, a change lands without
/// the movement — no slide, no bounce, no loop; otherwise the animation runs exactly as given. Screens
/// call these instead of `withAnimation` and `.animation(_:value:)`.
@discardableResult
func noopWithAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result) rethrows -> Result {
    try withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : animation, body)
}

@discardableResult
func noopWithAnimation<Result>(_ animation: Animation? = .default, _ body: () throws -> Result,
                               completion: @escaping () -> Void) rethrows -> Result {
    try withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : animation, body, completion: completion)
}

extension View {
    /// A whole card that opens something: the buttons' press response on touch-down, and a button to
    /// VoiceOver. A button inside the card keeps its own tap; give VoiceOver the same as a named action.
    /// Not for a card that is also swiped or dragged: a button still fires when the finger lifts.
    func noopPressableCard(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { self }.buttonStyle(NoopHTMLPressStyle())
    }

    /// The same for a card that opens something only at times; otherwise it is plain, and its own buttons still
    /// work. When `opens` changes the card is built anew: where it has no buttons of its own, use `.disabled`.
    @ViewBuilder
    func noopPressableCard(if opens: Bool, _ action: @escaping () -> Void) -> some View {
        if opens { noopPressableCard(action) } else { self }
    }

    func noopAnimation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
        modifier(NoopReduceMotionAnimation(animation: animation, value: value))
    }

    /// A page's reload, keyed on its data. Out of sight (another app in front, a locked phone) it is held and
    /// runs once on return, not on every strap sync. A hidden tab still reloads, a moment after the page in
    /// front, so it shows current data the moment it is opened.
    func noopFrontTask<ID: Equatable & Sendable>(id: ID, _ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(NoopFrontTask(id: id, action: action))
    }
}

private struct NoopFrontTask<ID: Equatable & Sendable>: ViewModifier {
    let id: ID
    let action: @MainActor () async -> Void
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.scenePhase) private var scenePhase
    /// The `id` of the last finished load.
    @State private var done: ID?

    func body(content: Content) -> some View {
        let held = scenePhase == .background
        content.task(id: held ? done : id) {
            guard !held || done == nil else { return }
            let started = id
            if pageHidden, done != nil {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            await action()
            if !Task.isCancelled { done = started }
        }
    }
}

private struct NoopReduceMotionAnimation<V: Equatable>: ViewModifier {
    let animation: Animation?
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden

    func body(content: Content) -> some View {
        // A page kept alive under another tab or a pushed page still gets its values. Animated there, a
        // live number rolled its digits unseen on every change, and the roll is drawn by the CPU (phone
        // profile, 2 Dec 2026: 3 to 6 % of the main thread and 10 to 20 % of a core beside it).
        content.animation(reduceMotion || pageHidden ? nil : animation, value: value)
    }
}

enum NoopRadius {
    /// Fields, table cells, small tiles.
    static let control: CGFloat = 12
    /// Buttons of the large size.
    static let button: CGFloat = 16
    /// Cards and panels.
    static let card: CGFloat = 20
    /// The page cards most screens are built from (205 uses when this was named, 28 Oct 2026).
    static let panel: CGFloat = 22
}

/// The three control sizes, taken from the 11.7 design handoff, measured across
/// every drawn screen: 34 pt is its round icon button (57 uses) and its chip (68 uses), 44 its secondary
/// button, 52 its main action. Height, label, icon and padding move together, so a control can never be
/// big with a tiny label. Every size is tappable over at least 44 × 44 pt (`noopHitTarget`).
enum NoopControlSize {
    /// Header icon buttons (bell, gear, calendar), header chips, filter chips, period tabs, buttons beside
    /// a section label. Everything at the top of a screen is this size.
    case small
    /// Secondary buttons in a card or sheet.
    case medium
    /// The main action of a screen or sheet.
    case large

    var height: CGFloat { switch self { case .small: 34; case .medium: 44; case .large: 52 } }
    var text: CGFloat { switch self { case .small: NoopType.footnote; case .medium, .large: NoopType.subhead } }
    var icon: CGFloat { switch self { case .small: 15; case .medium: 16; case .large: 17 } }
    var padding: CGFloat { switch self { case .small: 12; case .medium: 16; case .large: 20 } }
}

/// The accent a section of the app speaks in — the same colour as its ambient glow (`NoopAmbient`): Rest
/// night, Goals warm, You blush, Fitness volt and so on. The shell sets it once per section; every
/// component below reads it, so a section's buttons and links always match its own colour.
struct NoopAccent {
    let fill: Color
    /// Text and icons on top of `fill`.
    let ink: Color
    /// Words and signs in the accent, off the fill.
    let words: Color

    init(fill: Color, ink: Color = NoopHTMLColor.canvas, words: Color? = nil) {
        self.fill = fill
        self.ink = ink
        self.words = words ?? fill
    }

    static let blue = NoopAccent(fill: NoopHTMLColor.blue, ink: NoopHTMLColor.blueInk)
    static let volt = NoopAccent(fill: NoopHTMLColor.volt, ink: NoopHTMLColor.voltInk)
    static let aqua = NoopAccent(fill: NoopHTMLColor.aqua, ink: NoopHTMLColor.aquaInk)
    static let test = NoopAccent(fill: NoopHTMLColor.test, ink: NoopHTMLColor.testInk)

    /// A page's accent: the theme's own colour for the selected tab and the main button, else the section's.
    static func page(_ color: Color) -> NoopAccent { page(of(color)) }

    /// `theme` is given by a view that stays open while the theme changes, so it is drawn again with it.
    static func page(_ own: NoopAccent, _ theme: NoopHeroFamily = .current) -> NoopAccent { theme.main ?? own }

    /// The pair for a section colour, keeping the tuned ink colours where the palette has one.
    static func of(_ color: Color) -> NoopAccent {
        if color == NoopHTMLColor.volt { return .volt }
        if color == NoopHTMLColor.aqua { return .aqua }
        if color == NoopHTMLColor.blue { return .blue }
        return NoopAccent(fill: color)
    }
}

extension NoopHeroFamily {
    /// The theme's one colour for what is pressed or selected; nil where each section speaks in its own, as in Aura.
    var main: NoopAccent? {
        switch self {
        case .noop, .dials, .donut: return nil
        // White dots on black: the button is white, and what is lit is the violet pink of its light.
        case .glow: return NoopAccent(fill: Color(hex: 0xF4F1F6), words: Color(hex: 0xF08CCB))
        case .outline: return NoopAccent(fill: Color(hex: 0x30D158))
        case .neon: return NoopAccent(fill: Color(hex: 0x55B4FF))
        case .glance, .kit:
            guard let recipe, let selected = recipe.selected else { return nil }
            return NoopAccent(fill: Color(hex: recipe.button ?? selected), ink: recipe.button == nil ? Color(hex: recipe.page.foot) : .white, words: Color(hex: selected))
        }
    }

    /// The corners of a group of Settings: those of the theme's own cards.
    var settingsCorner: CGFloat {
        switch self {
        case .glow: NoopGlowSurface.radius
        case .outline: NoopOutlineSurface.radius
        case .neon: NoopNeonGround.radius
        default: recipe.map { CGFloat($0.card.corner) } ?? 26
        }
    }
}

/// Words and signs that ask for a tap, on a card: the theme's main colour, else `own`. A colour with a meaning (fasting,
/// water, a sport, a score) does not go through here.
struct NoopActStyle: ShapeStyle {
    let own: Color
    func resolve(in environment: EnvironmentValues) -> Color { environment.noopTheme.main?.words ?? own }
}

extension ShapeStyle where Self == NoopActStyle {
    static func noopAct(_ own: Color) -> NoopActStyle { NoopActStyle(own: own) }
}

extension EnvironmentValues {
    /// The theme on the pages of the shell.
    @Entry var noopTheme = NoopHeroFamily.noop
}

/// The one look for every trial in the app: an amber tint, a dashed border and amber controls, so a test
/// never passes for the wearer's real numbers. Pair it with `NoopTestBadge` in the card's header.
extension View {
    func noopTestCard() -> some View {
        padding(NoopSpace.m)
            .background(NoopHTMLColor.test.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .strokeBorder(NoopHTMLColor.test.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            .environment(\.noopAccent, .test)
    }
}

/// "Test" with a flask, for the header of a `noopTestCard()`.
struct NoopTestBadge: View {
    var body: some View {
        Label("Test", systemImage: "flask.fill")
            .labelStyle(.titleAndIcon)
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.test)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(NoopHTMLColor.test.opacity(0.14), in: Capsule())
    }
}

/// A page's accent as `NoopAccent.page` has it, for a page or sheet that sets its own over the shell's.
private struct NoopPageAccent: ViewModifier {
    let own: NoopAccent
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    func body(content: Content) -> some View { content.environment(\.noopAccent, .page(own, theme)) }
}

extension View {
    /// `own` in the themes that keep a page's own colour, the theme's in the others.
    func noopPageAccent(_ own: NoopAccent) -> some View { modifier(NoopPageAccent(own: own)) }
}

private struct NoopAccentKey: EnvironmentKey { static let defaultValue = NoopAccent.blue }

extension EnvironmentValues {
    var noopAccent: NoopAccent {
        get { self[NoopAccentKey.self] }
        set { self[NoopAccentKey.self] = newValue }
    }
}

/// A view's own rectangle, grown evenly to at least 44 × 44 pt: the hit area iOS asks for. A view that is
/// already that large keeps its rectangle.
struct NoopMinHitShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: min(0, (rect.width - 44) / 2), dy: min(0, (rect.height - 44) / 2)))
    }
}

extension View {
    /// Gives a small-looking control the 44 × 44 pt hit area iOS asks for, WITHOUT changing its size: only
    /// the shape that takes the touch grows, so layout and any background added after this call keep the
    /// view's own size. (It used to set a 44 pt frame, which grew every circle drawn after it — the bell on
    /// Today, the gear on You. Then a clear 44 pt layer behind the view, which its own rectangle cut away.)
    func noopHitTarget() -> some View {
        contentShape(NoopMinHitShape())
    }
}

// MARK: - Components

/// A text button. `primary` is the one thing a screen is for; `secondary` the rest; `plain` a text-only
/// action; `destructive` removes something.
struct NoopActionButton: View {
    enum Variant { case primary, secondary, plain, destructive }

    let title: String
    var systemImage: String? = nil
    var variant: Variant = .primary
    var size: NoopControlSize = .large
    var fullWidth = true
    var enabled = true
    let action: () -> Void

    @Environment(\.noopAccent) private var accent
    @Environment(\.noopRecipe) private var recipe

    var body: some View {
        Button(action: action) {
            HStack(spacing: NoopSpace.xs) {
                if let systemImage { Image(systemName: systemImage).font(.system(size: size.icon, weight: .semibold)) }
                // A long translation takes a second line; the button grows, its radius stays.
                Text(title.noopLocalized).font(NoopHTMLFont.sans(size.text, weight: .semibold))
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.9)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, variant == .plain ? 0 : size.padding)
            .padding(.vertical, 6)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: size.height)
            .background(background, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(variant == .secondary && recipe?.action != nil ? recipe!.action!.opacity(0.55) : variant == .secondary || variant == .destructive ? Color.white.opacity(0.08) : .clear,
                              lineWidth: variant == .secondary && recipe?.action != nil ? 1 : 0.5))
            .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(!enabled)
        // A disabled primary turns a neutral grey with white text instead of fading the accent; the
        // others still fade.
        .opacity(enabled || variant == .primary ? 1 : 0.45)
        .noopAnimation(NoopMotion.arrive, value: enabled)
    }

    /// The primary 52 is a capsule; 15 on the 44 secondary; a capsule on chips.
    private var radius: CGFloat { switch size { case .large: size.height / 2; case .medium: recipe?.filled == true ? size.height / 2 : 15; case .small: size.height / 2 } }

    private var foreground: Color {
        switch variant {
        case .primary: enabled ? accent.ink : NoopHTMLColor.ink
        case .secondary: recipe?.action ?? NoopHTMLColor.ink
        case .plain: accent.words
        case .destructive: recipe?.page.red.map { Color(hex: $0) } ?? NoopHTMLColor.red
        }
    }

    private var background: Color {
        switch variant {
        case .primary: enabled ? accent.fill : Color.white.opacity(0.22)
        case .secondary, .destructive: Color.white.opacity(0.07)
        case .plain: .clear
        }
    }
}

/// A round icon button: small beside a section label, medium in a page header, large as a floating action.
struct NoopIconButton: View {
    let systemImage: String
    var size: NoopControlSize = .medium
    var label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            NoopIconDiscShape(size: size) {
                Image(systemName: systemImage).font(.system(size: size.icon, weight: .semibold))
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(label.noopLocalized)
    }
}

/// Every sheet's close button: one size app-wide, a 42 pt disc lifted off the sheet with a light rim,
/// so it reads as the way out rather than as a secondary icon (42 pt).
struct NoopCloseButton: View {
    var label = "Close"
    let action: () -> Void

    static let side: CGFloat = 42

    var body: some View {
        NoopGlassDisc(symbol: "xmark", label: label, action: action)
    }
}

/// A page header's round buttons (6 Nov 2026, Fitness): the same Liquid Glass circle as back and close, at
/// the same 42 pt, with a 17 pt glyph, Apple's toolbar button size and weight. Today keeps its own flat,
/// smaller controls by choice.
struct NoopHeaderButton<Glyph: View>: View {
    let label: String
    let action: () -> Void
    @ViewBuilder var glyph: Glyph

    static var side: CGFloat { NoopCloseButton.side }
    static var icon: CGFloat { 17 }

    var body: some View {
        Button(action: action) {
            glyph
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(width: Self.side, height: Self.side)
                .modifier(NoopHeaderGlass(shape: Circle()))
                .noopKitLit(inner: true)
                .noopHitTarget()
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityLabel(label.noopLocalized)
    }
}

/// The glass behind a header control: interactive Liquid Glass on iOS 26, the frosted fill before.
struct NoopHeaderGlass<S: Shape>: ViewModifier {
    let shape: S
    /// Off: the content as it is, for a control that is a header button only in one place (the battery chip).
    var on = true
    @Environment(\.noopRecipe) private var recipe
    func body(content: Content) -> some View {
        // A recipe that lights its buttons draws them itself (`noopKitLit`).
        if !on || recipe?.lit == true {
            content
        } else if recipe?.style.controls == .colored {
            content.background(NoopKitColored.fill, in: shape).overlay(shape.stroke(NoopKitColored.line, lineWidth: 1))
        } else if let control = recipe?.controlFill {
            content.background(Color(hex: control), in: shape).overlay(shape.stroke(NoopThemeRecipe.controlRim, lineWidth: 1))
        } else if let recipe, recipe.filled {
            content.background(recipe.control, in: shape).overlay(shape.stroke(.white.opacity(NoopThemeRecipe.controlEdge), lineWidth: 1))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content
                .background(Color.white.opacity(0.13), in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.10), lineWidth: 0.5))
        }
    }
}

/// The close and back discs: Liquid Glass that swells and catches the light under the finger, the
/// system's own press (27 Oct 2026), and the old frosted disc before iOS 26.
struct NoopGlassDisc: View {
    let symbol: String
    let label: String
    var nudge: CGFloat = 0
    var tint: Color = NoopHTMLColor.ink
    let action: () -> Void
    @Environment(\.noopRecipe) private var recipe

    var body: some View {
        if let recipe, recipe.filled {
            Button(action: action) { glyph.noopKitControl(recipe, in: Circle()).noopHitTarget() }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(label.noopLocalized)
        } else if #available(iOS 26.0, *) {
            Button(action: action) {
                glyph
                    .modifier(NoopHeaderGlass(shape: Circle()))
                    .noopKitLit(inner: true)
                    .noopHitTarget()
            }
            .buttonStyle(NoopPlainHitStyle())
            .accessibilityLabel(label.noopLocalized)
        } else {
            Button(action: action) {
                glyph
                    .background(Color.white.opacity(recipe?.lit == true ? 0 : 0.13), in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(recipe?.lit == true ? 0 : 0.10), lineWidth: 0.5))
                    .noopKitLit(inner: true)
                    .noopHitTarget()
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(label.noopLocalized)
        }
    }

    private var glyph: some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
            .foregroundStyle(tint)
            .offset(x: nudge)
            .frame(width: NoopCloseButton.side, height: NoopCloseButton.side)
            .contentShape(Circle())
    }
}

/// The back control at the top of every pushed page: the close button's disc with a chevron,
/// so back and close read as one family. Change its size or look here only.
struct NoopBackButton: View {
    var label = "Back"
    let action: () -> Void

    var body: some View {
        NoopGlassDisc(symbol: "chevron.left", label: label, nudge: -1, action: action)
    }
}

/// Every sheet's top (27 Oct 2026), the system's own sheet layout: the glass close disc leading, the
/// title centred at sheet size, and an optional action trailing. The two sides take the same width, so
/// the title stays centred whatever sits on the right. Change the sheet header here only.
struct NoopSheetHeader<Trailing: View>: View {
    let title: String
    /// A short line under the title: the day, the exercise.
    var subtitle: String? = nil
    var closeLabel = "Close"
    let close: () -> Void
    @ViewBuilder var trailing: Trailing

    @State private var side: CGFloat = NoopCloseButton.side

    var body: some View {
        HStack(spacing: NoopSpace.s) {
            NoopCloseButton(label: closeLabel, action: close)
                .frame(width: side, alignment: .leading)
            VStack(spacing: 1) {
                Text(title.noopLocalized)
                    .modifier(NoopKitSheetName())
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    // Two lines for a long translation, which one line cut ("…без оц…", Duo review 17 Dec 2026).
                    Text(subtitle.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity)
            trailing
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
                    side = max(NoopCloseButton.side, $0)
                }
                .frame(width: side, alignment: .trailing)
        }
        .frame(minHeight: NoopCloseButton.side)
        .noopSheetShoulder()
    }
}

/// Every sheet's header, pinned (28 Oct 2026): it stays put while the sheet scrolls, so the close disc is
/// always in reach, and the list below it fades into it. Attach it to
/// the sheet's ScrollView with `.noopSheetHeader`; `inset` is the sheet's own side margin, so the disc
/// lines up with the content beneath it.
private struct NoopPinnedSheetHeader<Header: View>: ViewModifier {
    let inset: CGFloat
    let top: CGFloat
    /// The list runs under the header, as every sheet's did before 17 Dec 2026: for a page that draws its own top
    /// band and title row (Your ages, whose orb docks by the close button).
    let under: Bool
    let header: Header
    @Environment(\.noopWindow) private var window
    @Environment(\.noopSheetSide) private var side

    /// A sheet after the fold runs over the window's trailing inset (`NoopSheetPlacement`), and the status items sit
    /// at its top: a trailing header button sat under them (Duo review, 17 Dec 2026). Only that side keeps clear of
    /// them: kept on both, the title had a third of the row and wrapped ("What it / can read", Duo review 18 Dec).
    private var trailingInset: CGFloat {
        inset + (window.splits && side == .trailing ? window.trailing : 0)
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), under {
            content
                .safeAreaBar(edge: .top, spacing: 0) { bar }
                .modifier(NoopTopScrollEdge())
        } else if #available(iOS 26.0, *) {
            // Above the list, never over it: on a sheet's clear glass the cards and names scrolling under the title
            // read through it (guides, thanks, jet lag, profile, zones, route privacy, doctor report; 17 Dec 2026).
            // The list dissolves into the bar instead (`noopScrollFade`, design rule 12).
            // The fade takes the bar's bottom gap, so the content rests where it did under the bar.
            VStack(spacing: 0) {
                header
                    .padding(.leading, inset)
                    .padding(.trailing, trailingInset)
                    .padding(.top, top)
                content.noopScrollFade(top: NoopSpace.xs)
            }
        } else {
            content.safeAreaInset(edge: .top, spacing: 0) { bar.background(NoopHTMLColor.canvas) }
        }
    }

    private var bar: some View {
        header
            .padding(.leading, inset)
            .padding(.trailing, trailingInset)
            .padding(.top, top)
            .padding(.bottom, NoopSpace.xs)
    }
}

extension View {
    func noopSheetHeader<Header: View>(inset: CGFloat = NoopSpace.l, top: CGFloat = NoopSpace.l, under: Bool = false,
                                       @ViewBuilder _ header: () -> Header) -> some View {
        modifier(NoopPinnedSheetHeader(inset: inset, top: top, under: under, header: header()))
    }
}

extension View {
    /// A page opened as a sheet: the pinned close header on the sheet's canvas. Close dismisses this sheet
    /// only, so a stacked sheet goes back to the one beneath it.
    func noopPageSheetHeader(_ title: String) -> some View {
        noopSheetHeader { NoopDismissSheetHeader(title: title) }
    }
}

private struct NoopDismissSheetHeader: View {
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NoopSheetHeader(title: title) { dismiss() }
    }
}

extension NoopSheetHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, closeLabel: String = "Close", close: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, closeLabel: closeLabel, close: close) { EmptyView() }
    }
}

/// A sheet header's trailing action: a word on the same glass as the close disc, the system's
/// confirm placement.
struct NoopSheetAction: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(enabled ? NoopHTMLColor.ink : NoopHTMLColor.faint)
                .padding(.horizontal, 16)
                .frame(height: NoopCloseButton.side)
                .modifier(NoopGlassCapsule())
                .noopHitTarget()
        }
        .buttonStyle(NoopPlainHitStyle())
        .disabled(!enabled)
    }
}

private struct NoopGlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content
                .background(Color.white.opacity(0.13), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5))
        }
    }
}

/// The name beside a back button: the same size and weight as a tab page's title.
/// The name of the page you are on, beside the back button. The shell supplies it, so every header says
/// the same thing; `named` is for a page whose name is its content (a session, a routine).
struct NoopBackTitle: View {
    let text: String
    let named: Bool
    @Environment(\.noopPageTitle) private var pageTitle
    @Environment(\.noopSettingsSurface) private var settingsSurface
    @Environment(\.noopPageFamily) private var family
    @Environment(\.noopRecipe) private var recipe
    init(_ text: String, named: Bool = false) {
        self.text = text
        self.named = named
    }

    var body: some View {
        if family == .glow, !settingsSurface { NoopGlowPageTitle(text: (named ? text : (pageTitle ?? text)).noopLocalized) } else { plain }
    }

    private var plain: some View {
        Text((named ? text : (pageTitle ?? text)).noopLocalized)
            .accessibilityAddTraits(.isHeader)
            .font(recipe?.pageTitle ?? (settingsSurface ? .system(size: 20, weight: .semibold) : NoopHTMLFont.outfit(NoopType.title3, weight: .medium)))
            .tracking(settingsSurface ? 0 : -0.4)
            .foregroundStyle(recipe?.pageTitle == nil ? settingsSurface ? .white : NoopHTMLColor.ink : recipe?.letters ?? NoopHTMLColor.ink)
            .lineLimit(1)
            // A recipe's own letters are larger, and a long word in Russian or German is wider still.
            .minimumScaleFactor(recipe?.pageTitle == nil ? 0.82 : 0.6)
    }
}

/// The disc behind an icon control, for a menu label or a custom glyph: same sizes as `NoopIconButton`.
struct NoopIconDiscShape<Content: View>: View {
    var size: NoopControlSize = .medium
    @ViewBuilder var content: Content

    var body: some View {
        content
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .frame(width: size.height, height: size.height)
            .background(Color.white.opacity(0.06), in: Circle())
            .overlay(Circle().stroke(NoopHTMLColor.borderStrong, lineWidth: 0.5))
            .noopHitTarget()
    }
}

/// A selectable pill (handoff primitive §6): unselected on the control fill; selected takes the section
/// hue as a tint — 12 % fill, 30 % border, the hue as text — never a solid block.
struct NoopChip: View {
    let title: String
    var systemImage: String? = nil
    /// A colour key before the title (a status or series dot).
    var dot: Color? = nil
    let isOn: Bool
    var size: NoopControlSize = .small
    let action: () -> Void

    @Environment(\.noopAccent) private var accent
    @Environment(\.noopRecipe) private var recipe
    private var white: Bool { recipe?.filled == true }

    var body: some View {
        Button { noopWithAnimation(NoopMotion.swap) { action() } } label: {
            HStack(spacing: NoopSpace.xxs + 2) {
                if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                if let systemImage { Image(systemName: systemImage).font(.system(size: size.icon, weight: .semibold)) }
                Text(title.noopLocalized).font(NoopHTMLFont.sans(size.text, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(isOn ? white ? .black : accent.words : NoopHTMLColor.inkSoft)
            .padding(.horizontal, size.padding + 2)
            .frame(height: size.height)
            .background(isOn ? white ? .white : accent.fill.opacity(0.12) : Color.white.opacity(0.07), in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? accent.fill.opacity(0.30) : Color.white.opacity(0.06), lineWidth: 0.5))
            .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Equal-width tabs in a track (handoff primitive §5, the segmented control): a 5 % track, the selected
/// option tinted in the section hue — 20 % fill, 42 % border, the hue as text.
struct NoopTabs<Value: Hashable>: View {
    let options: [(label: String, value: Value)]
    @Binding var selection: Value
    /// Options shown but not choosable on this device.
    var disabled: Set<Value> = []
    /// Options drawn as a symbol instead of their label; the label is still what VoiceOver says.
    var symbols: [Value: String] = [:]
    /// Options selected in their own colour instead of the section accent.
    var tints: [Value: Color] = [:]
    /// On a Settings page, the selected option filled in its row's colour instead of Apple's grey
    /// (Look and feel, 21 Nov 2026). Nil keeps the grey.
    var settingsTint: Color? = nil

    @Environment(\.noopAccent) private var accent
    /// On a Settings page the control wears Apple's grey segmented look.
    @Environment(\.noopSettingsSurface) private var settingsSurface
    @Environment(\.noopRecipe) private var recipe
    /// A recipe's white segment with dark letters. A Settings page keeps Apple's.
    private var white: Bool { recipe?.filled == true && !settingsSurface }
    /// A recipe that colours its controls fills the selected option.
    private var filled: Color? { settingsSurface ? nil : recipe?.action }
    @Namespace private var pill

    var body: some View {
        HStack(spacing: settingsSurface ? 4 : NoopSpace.xxs) {
            ForEach(options, id: \.value) { option in
                let off = disabled.contains(option.value)
                let on = !off && option.value == selection
                let hue = white ? Color.black : tints[option.value] ?? filled ?? accent.fill
                Button { noopWithAnimation(NoopMotion.pop) { selection = option.value } } label: {
                    Group {
                        if let symbol = symbols[option.value] {
                            Image(systemName: symbol)
                                .font(.system(size: NoopControlSize.small.icon, weight: on ? .bold : .semibold))
                                .accessibilityLabel(option.label.noopLocalized)
                        } else {
                            Text(option.label.noopLocalized)
                                .font(settingsSurface ? .subheadline.weight(on ? .semibold : .regular)
                                                      : NoopHTMLFont.sans(NoopType.footnote, weight: on ? .semibold : .regular))
                                // A long translation ("% от максимума") takes a second line in its own segment
                                // instead of running into the next one (Duo review, 17 Dec 2026).
                                .lineLimit(2).minimumScaleFactor(0.75)
                                .multilineTextAlignment(.center)
                        }
                    }
                        .foregroundStyle(on ? (settingsSurface ? (settingsTint == nil ? .white : Color.black.opacity(0.82)) : filled == nil ? hue : NoopKitColored.ink)
                                            : (settingsSurface ? NoopSettingsColor.secondary : NoopHTMLColor.copy))
                        .frame(maxWidth: .infinity).frame(height: NoopControlSize.small.height)
                        // One pill travels from the old option to the new one, as the bottom bar's does.
                        .background {
                            if on { selectedPill(hue).matchedGeometryEffect(id: "pill", in: pill) }
                        }
                        .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .disabled(off)
                .opacity(off ? 0.34 : 1)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(settingsSurface || white ? 3 : 4)
        .background { track }
        .sensoryFeedback(.selection, trigger: selection)
    }

    @ViewBuilder private func selectedPill(_ hue: Color) -> some View {
        if settingsSurface {
            Capsule().fill(settingsTint ?? NoopSettingsColor.selected)
        } else if filled != nil {
            Capsule().fill(hue)
        } else if white {
            Capsule().fill(.white)
        } else {
            RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                .fill(hue.opacity(0.20))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                    .strokeBorder(hue.opacity(0.42), lineWidth: 0.5))
        }
    }

    @ViewBuilder private var track: some View {
        if settingsSurface {
            Capsule().fill(NoopSettingsColor.track)
        } else if filled != nil {
            Capsule().fill(.white.opacity(0.05)).overlay(Capsule().strokeBorder(.white.opacity(0.1), lineWidth: 1))
        } else if white {
            Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 1)
        } else {
            RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).fill(Color.white.opacity(0.05))
        }
    }
}

/// A row that switches something (handoff primitives §2 + §4): title, an optional sub-line saying what
/// it changes, and the custom toggle in the section hue. The whole row is the tap target.
/// Aura's one switch (6 Nov 2026): Apple's own, in Aura's green, at the system size. On iOS 26 its thumb
/// turns to liquid glass while it is held and dragged; six hand-drawn switches of different sizes and
/// colours used to stand in for it. Every on/off control in the app is this one.
struct NoopSwitch: View {
    let isOn: Bool
    /// What VoiceOver calls the switch: the title of its row, which is drawn beside it.
    var label: String? = nil
    let action: () -> Void
    static let tint = NoopHTMLColor.green
    @Environment(\.noopRecipe) private var recipe

    var body: some View {
        Toggle((label ?? "").noopLocalized, isOn: Binding(get: { isOn }, set: { if $0 != isOn { action() } }))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(recipe?.settings.on.map { Color(hex: $0) } ?? Self.tint)
            .fixedSize()
    }
}

struct NoopToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var enabled = true

    var body: some View {
        HStack(alignment: .center, spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                if let subtitle {
                    Text(subtitle.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The words still flip it, as a Settings row does.
            .contentShape(Rectangle())
            .onTapGesture { if enabled { isOn.toggle() } }
            NoopSwitch(isOn: isOn) { if enabled { isOn.toggle() } }
                .disabled(!enabled)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction { if enabled { isOn.toggle() } }
    }
}

/// A section's header: its label, then an optional text action and trailing controls sized to match.
struct NoopSectionHeader<Trailing: View>: View {
    let title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    @ViewBuilder var trailing: Trailing

    @Environment(\.noopAccent) private var accent

    var body: some View {
        HStack(spacing: NoopSpace.s) {
            NoopSectionLabel(title, heading: true)
            Spacer(minLength: 0)
            if let actionTitle, let action {
                Button(actionTitle.noopLocalized, action: action)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(accent.words)
                    .noopHitTarget()
            }
            trailing
        }
        .frame(minHeight: 44)
    }
}

/// A page section that opens with a label: the section gap above it, the label sitting `headerToCard` over
/// its content, so a header can never drift away from the card it names. For a page whose sections carry
/// their own space (`NoopEditableSections(spacing: 0)`).
struct NoopLabeledSection<Content: View>: View {
    let title: String
    var color: Color = NoopHTMLColor.faint
    /// The space above. A page that already stacks its sections a card gap apart passes the rest of the
    /// section gap (`NoopSpace.sectionGap - NoopSpace.cardGap`), so the total is the same everywhere.
    var topGap: CGFloat = NoopSpace.sectionGap
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            NoopSectionLabel(title, color: color, heading: true)
                .padding(.horizontal, 2)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(.top, topGap)
    }
}

extension View {
    /// A card that continues the group above it on a page whose sections carry their own space.
    func noopCardGap() -> some View { padding(.top, NoopSpace.cardGap) }
    /// A section without a label that still starts a new group. `stacked`: the page already puts a card
    /// gap between sections, so only the rest of the section gap is added.
    func noopSectionGap(stacked: Bool = false) -> some View {
        padding(.top, stacked ? NoopSpace.sectionGap - NoopSpace.cardGap : NoopSpace.sectionGap)
    }
}

extension NoopSectionHeader where Trailing == EmptyView {
    init(_ title: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        self.init(title: title, actionTitle: actionTitle, action: action) { EmptyView() }
    }
}
/// A message on a page that wants an answer: tinted through, so it can't be mistaken for the cards around it.
/// The one size every card in Today's stack takes, folded and in the overview, its picture behind it: cards of
/// different heights could not stack. 16 pt from the screen's edges and between
/// cards, 176 pt tall.
enum NoopStackLook {
    static let height: CGFloat = 176
    /// The cards' margin and the gap between them.
    static let margin: CGFloat = 16
    /// Added to the page's own margin to bring the cards out to `margin`.
    static let widen = margin - NoopSpace.gutter
}

/// True where a surface sits in a lazy list, as the Add gallery's live section previews do: there it is the
/// see-through card fill, not live glass, which is moved again on every scrolled frame. Set by the gallery only.
private struct NoopSurfaceInListKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var noopSurfaceInList: Bool {
        get { self[NoopSurfaceInListKey.self] }
        set { self[NoopSurfaceInListKey.self] = newValue }
    }
}

/// The surface every card in Today's stack sits on: clear Liquid Glass on iOS 26, dimmed
/// over the weather sky so it shows through, tinted with the card's own colour without it. The dark card with a
/// faint wash of its colour before iOS 26.
struct NoopStackSurface: ViewModifier {
    var tint: Color = .clear
    /// Off, the content is left as it is: for a card drawn both in the stack and on a page.
    var on = true
    /// The corner radius: the stack card's 24, or a smaller card's own (the exercise library's sheets).
    var radius: CGFloat = 24
    /// The card's own side padding, given back where the theme draws no ground.
    var inset = NoopSpace.cardPadding
    /// The coach's note: over a theme's scenery it is tinted by today's recovery.
    var note = false
    @Environment(\.noopKitMood) private var mood
    @Environment(\.noopSkyBehind) private var skyBehind
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.noopSurfaceInList) private var inList
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopRecipe) private var recipe
    @Environment(\.noopLake) private var lake
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let wash = LinearGradient(colors: [(skyBehind ? .clear : tint).opacity(0.13), .clear],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        if !on {
            content
        } else if let lake {
            content.background { NoopLakeGlass(corner: recipe?.card.corner ?? radius, tint: lake.tone, shut: 0.8) }
        } else if let glow {
            content.background { NoopGlowSurface(topic: glow) }.noopKitOpen(inset: inset)
        } else if let recipe, recipe.page.scene == .mountains {
            content.modifier(NoopKitFrost(recipe: recipe, corner: radius, tint: note ? mood : nil))
        } else if let recipe {
            content.background { NoopKitSurface(recipe: recipe) }.noopKitOpen(inset: inset)
        } else if inList {
            content.background(NoopHTMLColor.card(sky: !reduceTransparency), in: shape)
        } else if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            // Reduce Transparency and Increase Contrast get the solid card below.
            // Clear glass, dimmed a little so the words still read: over the sky the weather
            // shows through; without it the card's own colour tints the glass. The glass draws over anything
            // behind the content, so the colour goes into the glass itself.
            content.glassEffect(.clear.tint(skyBehind || tint == .clear ? .black.opacity(0.22) : tint.opacity(0.2)), in: shape)
        } else {
            content.background {
                shape.fill(NoopHTMLColor.card)
                    .overlay(shape.fill(wash))
                    .overlay(shape.strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
            }
        }
    }
}

/// A popup's surface (toasts, undo pills, "Your report is ready"): clear Liquid Glass tinted with the page's
/// accent, as X's new-posts pill. The frosted pill before iOS 26.
struct NoopPopupGlass<S: Shape>: ViewModifier {
    let shape: S
    /// The colour through the glass; the page's accent when nil.
    var tint: Color? = nil
    @Environment(\.noopAccent) private var accent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency, contrast != .increased {
            content.glassEffect(.clear.tint((tint ?? accent.fill).opacity(0.55)).interactive(), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(NoopHTMLColor.border, lineWidth: 0.5))
        }
    }
}

extension View {
    func noopPopupGlass<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        modifier(NoopPopupGlass(shape: shape, tint: tint))
    }
}

// MARK: - The data pages' cards (Backups, Storage, Shortcuts export, Apple Health, Siri)

/// A row of those pages' cards: its colour in a disc, what it is and what it says, and what it does.
struct NoopDiscRow<Trailing: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    var detail: String? = nil
    var detailColor: Color = NoopHTMLColor.copy
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized)
                    .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(detailColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // The words take all the room the trailing control leaves. Beside a spacer they got half of it, and a
            // long translation stood in a column ten letters wide next to its button (Duo review, 17 Dec 2026).
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
                .fixedSize()
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

extension NoopDiscRow where Trailing == EmptyView {
    init(symbol: String, tint: Color, title: String, detail: String? = nil, detailColor: Color = NoopHTMLColor.copy) {
        self.init(symbol: symbol, tint: tint, title: title, detail: detail, detailColor: detailColor) { EmptyView() }
    }
}

/// Those pages' card: one surface; rows split by `NoopDiscDivider`.
struct NoopDiscCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, NoopSpace.cardPadding)
            .noopCardGround(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(NoopHTMLColor.card))
            .noopCardRim(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }
}

/// The hairline between disc rows, starting past the disc.
struct NoopDiscDivider: View {
    var body: some View { Divider().overlay(NoopHTMLColor.border).padding(.leading, 48) }
}

/// A small capsule action at a disc row's end, in the row's colour.
struct NoopCapsuleAction: View {
    let title: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(tint.opacity(0.14), in: Capsule())
                .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

struct NoopNoticeCard<Icon: View>: View {
    let tint: Color
    var eyebrow: String? = nil
    let title: String
    let message: String
    let decline: String
    let accept: String
    var enabled = true
    let onDecline: () -> Void
    let onAccept: () -> Void
    /// In the stack, what a tap on the message does.
    var onOpen: (() -> Void)? = nil
    /// A thin bar under the message, 0...1, for something under way (an update downloading).
    var progress: Double? = nil
    /// When the notice was written, already formatted, at the foot of the card in the stack.
    var time: String? = nil
    /// What the card is about: in the stack it says which picture fades into the glass behind the words.
    var card: NoopTodayCard = .system
    /// In the stack, `decline` is also a small x beside the title, for a card the wearer closes for good.
    var closes = false
    /// Drawn dark on the solid disc.
    @ViewBuilder let icon: () -> Icon

    @State private var arrived = false
    /// In the overview, a card with nowhere to open opens in place: its whole message and both answers.
    @State private var expanded = false
    /// A page gone back to shows it already there.
    @Environment(\.noopReturning) private var returning
    /// In Today's stack every card takes one shape (`stackBody`), and one height unless its picture adds to it.
    @Environment(\.noopInStack) private var inStack
    @Environment(\.noopStackTap) private var stackTap
    @Environment(\.noopStackOpened) private var stackOpened
    @Environment(\.noopStackTime) private var stackTime
    /// The quiet grey cannot be read on glass over Today's day sky.
    @Environment(\.noopSkyBehind) private var skyBehind
    @Environment(\.noopTheme) private var theme
    /// Aura's own news is in Aura's blue, which gives way to a theme's main colour; every other tint says what the card is about.
    private var shade: Color { tint == NoopHTMLColor.blue ? theme.main?.words ?? tint : tint }
    /// The message's size at the reader's text size, and its whole height, to fade its last line only when cut.
    @ScaledMetric(relativeTo: .subheadline) private var messageSize: CGFloat = NoopType.footnote
    @State private var messageHeight: CGFloat = 0

    var body: some View {
        if inStack { stackBody } else { pageBody }
    }

    /// The stack's shape, as Svea's notes are drawn: a small disc and a bold title, the message up to four lines
    /// (the whole of it shows where the card opens), then its time and a quiet arrow at the foot. The answers are
    /// where the card opens, and a long press away. Every card the same height, its picture inside it, so the stack
    /// keeps its size as cards come and go.
    private var stackBody: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let art = card.art
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                icon()
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(NoopHTMLColor.canvas)
                    .frame(width: 24, height: 24)
                    .background(shade, in: Circle())
                    .accessibilityHidden(true)
                Text(title.noopLocalized)
                    .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    // A long translation takes a second line before it shrinks: on one line it still cut ("Твой
                    // день заканчивается, когда ты засыпае…", 18 Dec 2026).
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                if closes {
                    Spacer(minLength: 0)
                    Button(action: declined) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.1), in: Circle())
                            .noopHitTarget()
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel(decline.noopLocalized)
                }
            }
            // Up to four lines, as many as the card has room for under its title; a cut message fades out on its
            // last line instead of ending in "…". Opened in place, all of it.
            Group {
                if expanded {
                    messageText.fixedSize(horizontal: false, vertical: true)
                } else {
                    ViewThatFits(in: .vertical) {
                        messageLines(4)
                        messageLines(3)
                        messageLines(2)
                        messageLines(1)
                    }
                }
            }
            .layoutPriority(1)
            if let progress {
                ProgressView(value: min(1, max(0, progress)))
                    .tint(shade)
                    .animation(NoopMotion.quick, value: progress)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                // When it was written, or when it first came to the stack.
                if let foot = time ?? stackTime {
                    Text(verbatim: foot)
                        .noopCardFont(.sans(NoopType.caption))
                        .monospacedDigit()
                        .foregroundStyle(skyBehind ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(.noopCardFaint))
                        .lineLimit(1)
                        // Clear of a picture rising from the foot.
                        .frame(maxWidth: art == nil ? nil : 150, alignment: .leading)
                }
                Spacer(minLength: 4)
                if expanded {
                    // A card that leads nowhere opens in place: both answers, quiet.
                    Button(decline.noopLocalized, action: declined)
                        .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .buttonStyle(NoopHTMLPressStyle())
                        .frame(minHeight: 44)
                        .padding(.horizontal, 4)
                        .disabled(!enabled)
                    NoopCapsuleAction(title: accept, tint: shade, action: accepted)
                        .disabled(!enabled)
                        .frame(minHeight: 44)
                        .layoutPriority(1)
                } else {
                    // The way in: a small quiet arrow. The whole card is the button.
                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.1), in: Circle())
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 14)
        .frame(maxWidth: .infinity, minHeight: NoopStackLook.height, maxHeight: expanded ? nil : NoopStackLook.height,
               alignment: .topLeading)
        // Part of the content, under the words: the glass draws over anything behind the content.
        .background { if let art { NoopCardArtBand(art: art, tint: shade) } }
        .modifier(NoopStackSurface(tint: shade))
        .contentShape(shape)
        .onTapGesture(perform: open)
        .contentShape(.contextMenuPreview, shape)
        .contextMenu {
            Button(accept.noopLocalized, action: accepted).disabled(!enabled)
            Button(decline.noopLocalized, action: declined).disabled(!enabled)
        }
        // One button until its answers show; both answers are actions of it either way.
        .accessibilityElement(children: expanded ? .contain : .combine)
        .accessibilityAddTraits(expanded ? [] : .isButton)
        .accessibilityAction { open() }
        .accessibilityAction(named: Text(accept.noopLocalized)) { if enabled { accepted() } }
        .accessibilityAction(named: Text(decline.noopLocalized)) { if enabled { declined() } }
    }

    private static var messageSpacing: CGFloat { 1 }

    private var messageText: some View {
        Text(message.noopLocalized)
            .noopCardFont(.sans(NoopType.footnote))
            .foregroundStyle(NoopHTMLColor.copy)
            .lineSpacing(Self.messageSpacing)
    }

    /// The message cut to `lines`: whole lines only, the last one fading out towards its end when there is more.
    private func messageLines(_ lines: Int) -> some View {
        let line = messageSize * 1.22 + Self.messageSpacing
        let shown = line * CGFloat(lines)
        let cut = messageHeight > shown + 1
        return messageText
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { messageHeight = $0 }
            .frame(maxWidth: .infinity, maxHeight: shown, alignment: .topLeading)
            .clipped()
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: cut ? 120 : 0)
                    }
                    .frame(height: line)
                }
            }
    }

    /// Folded, the stack opens the overview; there, the card opens where it leads, or in place when it leads nowhere.
    private func open() {
        if let stackTap { stackTap(); return }
        if let onOpen { stackOpened?(); onOpen(); return }
        NoopHaptics.play(.tick)
        noopWithAnimation(NoopMotion.reveal) { expanded.toggle() }
    }

    private func accepted() { stackOpened?(); onAccept() }
    private func declined() { stackOpened?(); onDecline() }

    private var pageBody: some View {
        let shape = RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                icon()
                    .foregroundStyle(NoopHTMLColor.canvas)
                    .frame(width: 34, height: 34)
                    .background(shade, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if let eyebrow {
                        Text(eyebrow.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                            .noopCapsTracking(0.8)
                            .textCase(String.noopHasCaps ? .uppercase : nil)
                            .foregroundStyle(shade)
                    }
                    Text(title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                NoopActionButton(title: decline, variant: .secondary, size: .small, fullWidth: true, enabled: enabled, action: onDecline)
                NoopActionButton(title: accept, size: .small, fullWidth: true, enabled: enabled, action: onAccept)
                    .environment(\.noopAccent, tint == NoopHTMLColor.blue ? theme.main ?? .blue : NoopAccent.of(tint))
            }
        }
        .padding(16)
        .background(shade.opacity(0.17), in: shape)
        .background(NoopHTMLColor.card, in: shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [shade.opacity(0.85), shade.opacity(0.4)], startPoint: .top, endPoint: .bottom),
                                    lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .opacity(arrived || returning ? 1 : 0)
        .offset(y: arrived || returning ? 0 : 8)
        .onAppear { noopWithAnimation(NoopMotion.arrive) { arrived = true } }
    }
}

// MARK: - Skeleton
//
// What a page shows while its data is read: grey shapes where the content will be, in the same
// layout, with a slow light sweeping across them. Used instead of a spinner for page-load waits only;
// a small spinner stays right for an action that is working (sending, importing).

/// One placeholder shape. `width: nil` fills the line.
struct NoopSkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    var radius: CGFloat = 6
    /// Set inside the light's mask, so the light covers the whole shape rather than the shape's faint fill.
    @Environment(\.noopSkeletonMask) private var isMask

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(isMask ? Color.white : NoopHTMLColor.ink.opacity(0.07))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// Sweeps a soft light across the placeholder shapes it is applied to. The light rests (shapes stay,
/// no sweep) with Reduce Motion, quiet motion, or when the page is not seen; heat only slows it.
private struct NoopShimmer: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    private static let period: TimeInterval = 1.6

    func body(content: Content) -> some View {
        content
            .overlay {
                if !motion.poseStill(reduceMotion) {
                    NoopAnimatedTimeline(minimumInterval: 1.0 / 30.0) { t in
                        GeometryReader { g in
                            let phase = t.date.timeIntervalSinceReferenceDate
                                .truncatingRemainder(dividingBy: Self.period) / Self.period
                            let band = g.size.width * 0.6
                            LinearGradient(colors: [.clear, NoopHTMLColor.ink.opacity(0.08), .clear],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: band)
                                .offset(x: -band + phase * (g.size.width + band))
                        }
                    }
                    .mask(content.environment(\.noopSkeletonMask, true))
                    .allowsHitTesting(false)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Loading"))
    }
}

/// A Today card's time at its foot: the clock today, "Yesterday", then the date.
enum NoopStackTime {
    static func text(_ date: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDateInToday(date) { return AppClock.hourMinute(date) }
        if calendar.isDateInYesterday(date) { return String(localized: "Yesterday") }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

extension EnvironmentValues {
    @Entry var noopSkeletonMask = false
    /// Drawn inside Today's stack: cards take the stack's one shape.
    @Entry var noopInStack = false
    /// Today's stack folded, as the Lock Screen's notifications are: a tap on its top card opens the overview, and a
    /// tap on a card there opens that card. Nil in the overview.
    @Entry var noopStackTap: (() -> Void)? = nil
    /// Today's stack puts a card away once it is answered or opened; an expand in place or the folded stack's tap
    /// opening the overview does not count.
    @Entry var noopStackOpened: (() -> Void)? = nil
    /// When the card first came to Today's stack, as its foot reads it (`NoopStackTime`).
    @Entry var noopStackTime: String? = nil
    /// The weather sky is behind the cards: stack cards drop their own colour, so the sky shows through.
    @Entry var noopSkyBehind = false
}

extension View {
    /// Marks a group of `NoopSkeletonBlock`s as one loading placeholder with a moving light.
    func noopSkeleton() -> some View { modifier(NoopShimmer()) }
}
#endif
