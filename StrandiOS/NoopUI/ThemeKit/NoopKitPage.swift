import SwiftUI

// MARK: - The page behind the cards

extension NoopThemeRecipe {
    /// The colour at the top of a page.
    @MainActor func wash(_ route: NoopRoute) -> Color {
        let hex = switch route {
        case .today: page.today
        case .recovery: page.recovery
        case .strain: page.strain
        default: route.act == .night ? page.sleep : route.act == .fitness || route.act == .effort || route.act == .lift ? page.strain : page.other
        }
        return Color(hex: hex)
    }
}

/// The backdrop of a page in the shell: the recipe's on every page of the app, settings too, else Aura's.
struct NoopThemeBackdrop<Aura: View>: View {
    let route: NoopRoute
    @ViewBuilder var aura: Aura
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    var body: some View {
        if let recipe = theme.recipe {
            // Today brings its own scene, which scrolls with the page.
            NoopKitGround(recipe: recipe, top: recipe.wash(route), ridges: route != .today)
        } else {
            aura
        }
    }
}

/// A recipe's page, still: its colour at the top running into its foot, or its ridges.
struct NoopKitGround: View {
    let recipe: NoopThemeRecipe
    let top: Color
    var ridges = true

    var body: some View {
        Group {
            if recipe.page.scene == .mountains {
                if ridges { NoopKitRidges(recipe: recipe, top: top) } else { Color(hex: recipe.page.foot) }
            } else {
                // From the top corner across, as light falls into a room.
                LinearGradient(colors: [top, Color(hex: recipe.page.foot)], startPoint: .topLeading, endPoint: UnitPoint(x: 1, y: 0.7))
                    .overlay { if let light = recipe.page.light { NoopKitTopLight(color: light) } }
            }
        }
            .ignoresSafeArea()
            // On the GPU, as NoopPremiumCanvas.
            .drawingGroup()
            .allowsHitTesting(false)
    }
}

// MARK: - The ground of a sheet

/// A sheet stands on the theme's page, whatever it is about and wherever it was opened. Aura, Dials and Donuts keep
/// `plain`: their sheets take a colour.
struct NoopSheetGround<Plain: View>: View {
    @ViewBuilder var plain: Plain
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    var body: some View {
        if let recipe = theme.recipe {
            NoopKitGround(recipe: recipe, top: Color(hex: recipe.page.other))
        } else if theme.lightsCards {
            // Glow, Outline and Neon: the shell's own dark page, without a colour.
            LinearGradient(colors: [Color(hex: 0x111615), NoopHTMLColor.canvas, Color(hex: 0x070908)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .drawingGroup()
                .allowsHitTesting(false)
        } else {
            plain
        }
    }
}

/// The strip of that ground behind something pinned at a sheet's top.
struct NoopSheetBand<Plain: View>: View {
    @ViewBuilder var plain: Plain
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    var body: some View {
        if let recipe = theme.recipe {
            Color(hex: recipe.page.other)
        } else if theme.lightsCards {
            Color(hex: 0x111615)
        } else {
            plain
        }
    }
}

// MARK: - Colours that follow the theme

/// A card's plain fill where the shape stays the page's own: a row, a capsule, a small tile, a box in a list.
/// `noopCardGround` is for whole cards.
struct NoopThemeFill: ShapeStyle {
    /// `page` is what the cards of a page lie on.
    enum Part { case card, raised, page }
    var part = Part.card

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        color(environment.noopRecipe).resolve(in: environment)
    }

    /// The same as a colour, for a gradient or a list's row.
    func color(_ recipe: NoopThemeRecipe?) -> Color {
        guard let recipe else { return part == .card ? NoopHTMLColor.card : part == .raised ? NoopHTMLColor.cardRaised : NoopHTMLColor.canvas }
        return Color(hex: part == .card ? recipe.card.fill : part == .raised ? recipe.card.raised : recipe.page.panel ?? recipe.page.foot)
    }
}

/// Colours that run into the card's fill.
struct NoopThemeFade: ShapeStyle {
    let colors: [Color]
    let from, to: UnitPoint
    /// How solid the card's fill is.
    let solid: Double
    init(_ colors: [Color], from: UnitPoint, to: UnitPoint, solid: Double = 1) { self.colors = colors; self.from = from; self.to = to; self.solid = solid }

    func resolve(in environment: EnvironmentValues) -> LinearGradient {
        LinearGradient(colors: colors + [NoopThemeFill().color(environment.noopRecipe).opacity(solid)], startPoint: from, endPoint: to)
    }
}

/// The quietest words. Aura's grey is too dark on a lighter page or card, so a recipe's own takes its place.
struct NoopQuietInk: ShapeStyle {
    enum Own { case faint, muted }
    let own: Own
    init(_ own: Own = .faint) { self.own = own }

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        (environment.noopRecipe?.quiet ?? (environment.noopNeon != nil || environment.noopGlows ? NoopHTMLColor.copy
            : own == .faint ? NoopHTMLColor.faint : NoopHTMLColor.muted)).resolve(in: environment)
    }
}

/// Aura's red or blue as a word on the page itself, not on a card.
struct NoopPageInk: ShapeStyle {
    let color: Color
    init(_ color: Color) { self.color = color }

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        let page = environment.noopRecipe?.page
        let own = color == NoopHTMLColor.red ? page?.red : color == NoopHTMLColor.blue ? page?.blue : nil
        return (own.map { Color(hex: $0) } ?? color).resolve(in: environment)
    }
}

/// What is picked in a row of days or tabs: the theme's selected colour, else white as in Aura.
struct NoopThemePick: ShapeStyle {
    /// The words on it, and its small ones.
    var ink = false
    var soft = false
    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        guard let recipe = environment.noopRecipe, let selected = recipe.selected else {
            return (ink ? NoopHTMLColor.canvas.opacity(soft ? 0.6 : 1) : NoopHTMLColor.ink).resolve(in: environment)
        }
        return Color(hex: ink ? recipe.page.foot : selected).resolve(in: environment)
    }
}

/// `NoopNeonInk` for a word that is grey at times: the theme's quiet ink then.
struct NoopCardInk: ShapeStyle {
    let color: Color
    init(_ color: Color) { self.color = color }

    func resolve(in environment: EnvironmentValues) -> Color {
        if let recipe = environment.noopRecipe, color == NoopHTMLColor.faint || color == NoopHTMLColor.muted { return recipe.quiet }
        return NoopNeonInk(color).resolve(in: environment)
    }
}

/// A main button that a page paints itself: `own`, or the theme's button, and with `ink` the words on it.
struct NoopActionFill: ShapeStyle {
    let own: NoopAccent
    var ink = false
    init(_ own: NoopAccent, ink: Bool = false) { self.own = own; self.ink = ink }

    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        let accent = NoopAccent.page(own, environment.noopTheme)
        return (ink ? accent.ink : accent.fill).resolve(in: environment)
    }
}

/// A whole card of a page without topics of its own, `corner` round in Aura. Glow, Outline and Neon draw theirs under it.
private struct NoopPageCard: ViewModifier {
    let corner: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content
            .noopCardGround(NoopHTMLColor.card, in: shape)
            .noopCardRim(shape.strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
            .noopPageTopics()
            .environment(\.noopKitClosed, true)
    }
}

/// Glow, Outline and Neon give their cards a topic. A page that has none gets the neutral one, or its cards stay Aura's.
private struct NoopPageTopics: ViewModifier {
    @Environment(\.noopGlow) private var topic
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    func body(content: Content) -> some View {
        let own = topic == nil && (theme == .glow || theme == .outline || theme == .neon)
        content
            .transformEnvironment(\.noopGlow) { if own { $0 = .neutral } }
            .transformEnvironment(\.noopOutline) { if own { $0 = theme.outlines } }
            .transformEnvironment(\.noopNeon) { if own, theme == .neon { $0 = .day } }
    }
}

extension View {
    func noopPageTopics() -> some View { modifier(NoopPageTopics()) }
    func noopPageCard(_ corner: CGFloat = NoopRadius.panel) -> some View { modifier(NoopPageCard(corner: corner)) }
}

/// Puts the recipe on a page of the shell, so the shared card surfaces of a page without a topic wear it too.
private struct NoopThemePage: ViewModifier {
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    func body(content: Content) -> some View { content.environment(\.noopRecipe, theme.recipe).environment(\.noopTheme, theme) }
}

/// The panel from under a page's header down, for the cards to lie on. It hangs from the header, so it moves with the
/// page, and is far longer than any page.
private struct NoopKitPanel: ViewModifier {
    let on: Bool
    /// Under the section's end, or behind the whole of a section that is a card itself.
    var behind = false
    @Environment(\.noopRecipe) private var recipe
    @Environment(\.noopPageEditing) private var editing
    @Environment(\.noopWindow) private var window
    /// How far above the header's end it begins.
    private static let rise: CGFloat = 16

    func body(content: Content) -> some View {
        content.background(alignment: behind ? .top : .bottom) {
            // Split at the fold, the header stands beside the cards, not over them.
            if on, let fill = recipe?.page.panel, !window.splits {
                VStack(spacing: 0) {
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous).fill(Color(hex: fill)).frame(height: 56)
                    Color(hex: fill).frame(height: 12_000)
                }
                .noopPageWideBackdrop()
                .frame(height: 0, alignment: .top)
                .offset(y: behind ? -Self.rise / 2 : -Self.rise)
                .opacity(editing ? 0 : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

/// A section of a page in a recipe theme. A header the wearer put there keeps its own drawing, and the panel begins
/// under it.
struct NoopKitOwnLook: ViewModifier {
    let section: String
    @Environment(\.noopRecipe) private var recipe

    func body(content: Content) -> some View {
        let header = NeonTopic.isHeader(section)
        content
            .transformEnvironment(\.noopGlow) { if header, recipe != nil { $0 = nil } }
            .transformEnvironment(\.noopOutline) { if header, recipe != nil { $0 = false } }
            .transformEnvironment(\.noopRecipe) { $0 = header ? nil : $0?.about(section: section) }
            // Sleep's "night" holds the page's header and its buttons.
            .modifier(NoopKitPanel(on: header || section == "night"))
    }
}

extension View {
    /// A card in the place of the header: the panel begins above it, so its edge does not cross the card.
    func noopKitPanelBehind() -> some View { modifier(NoopKitPanel(on: true, behind: true)) }
    func noopThemePage() -> some View { modifier(NoopThemePage()) }
    /// What the kit draws itself: `recipe`'s look, whatever theme the page is in.
    func noopKit(_ recipe: NoopThemeRecipe, _ topic: NoopGlowTopic) -> some View {
        environment(\.noopRecipe, recipe).environment(\.noopOutline, true).environment(\.noopGlow, topic).environment(\.noopNeon, nil)
    }
}
