import SwiftUI

/// The app's theme, chosen from small pictures of Today. A tap applies at once, unless a page
/// wears a look of its own: then it first asks what happens to those.
struct NoopThemePicker: View {
    @AppStorage(NoopTheme.key) private var current = NoopHeroFamily.noop
    @State private var asked: Question?
    @State private var asking = false
    @State private var picks = 0

    private struct Question {
        let theme: NoopTheme
        /// The customized pages, by name.
        let pages: [String]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: 2) {
                NoopRowTitle(text: "Theme")
                NoopRowInfo(title: "Theme", text: "How Aura is drawn, on every page. Pages you arranged keep their cards and order; on the others, a theme can bring its own. A header you add to a page changes only that page.")
            }
            NoopThemeGrid(selected: current) { theme in
                let pages = NoopTheme.customizedPages(for: theme)
                if !pages.isEmpty {
                    asked = Question(theme: theme, pages: pages)
                    asking = true
                } else if theme.family != current {
                    choose(theme, everything: false)
                }
            }
        }
        .padding(.vertical, 6)
        .sensoryFeedback(.selection, trigger: picks)
        .alert("Change your customized pages too?", isPresented: $asking, presenting: asked) { question in
            Button("Change everything") { choose(question.theme, everything: true) }
            Button("Keep my customized pages") { choose(question.theme, everything: false) }
            Button("Cancel", role: .cancel) {}
        } message: { question in
            Text("With a look of their own: \(question.pages.map(\.noopLocalized).formatted(.list(type: .and))). Their cards and order stay either way.")
        }
    }

    private func choose(_ theme: NoopTheme, everything: Bool) {
        NoopTheme.choose(theme, everything: everything)
        picks += 1
    }
}

/// Every theme as a small picture of Today, the picked one ringed. The list is `NoopTheme.all`. The pictures stand
/// still: a grid of live headers would run five clocks. All of them in view: in a sideways row the first ones were
/// scrolled away and looked missing.
struct NoopThemeGrid: View {
    let selected: NoopHeroFamily
    let pick: (NoopTheme) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NoopSpace.s), count: 3), spacing: NoopSpace.m) {
            ForEach(NoopTheme.all) { theme in card(theme, on: theme.family == selected) }
        }
    }

    private func card(_ theme: NoopTheme, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
        return Button { pick(theme) } label: {
            VStack(spacing: NoopSpace.xs) {
                NoopThemeMiniature(family: theme.family)
                    .frame(maxWidth: .infinity).frame(height: 132)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(on ? NoopHTMLColor.ink : Color.white.opacity(0.1), lineWidth: on ? 2 : 0.5))
                Text(theme.shownTitle)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(on ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(Text(theme.shownTitle))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Today in small: the theme's header over two cards on its surface.
struct NoopThemeMiniature: View {
    let family: NoopHeroFamily

    private static let green = Color(hex: 0x5BF0A6), amber = Color(hex: 0xF0A43C), night = Color(hex: 0x9C8CFF)

    var body: some View {
        if family == .glance {
            NoopKitDotMiniature()
        } else if let recipe = family.recipe {
            NoopKitMiniature(recipe: recipe)
        } else if family == .neon {
            NoopNeonMiniature()
        } else {
            picture
        }
    }

    private var picture: some View {
        VStack(spacing: 7) {
            header.frame(maxWidth: .infinity).frame(height: 66)
            HStack(spacing: 6) { block(.move); block(.night) }.frame(height: 20)
            block(.night)
        }
        .padding(8)
        .background(NoopHTMLColor.canvas)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func block(_ topic: NoopGlowTopic) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        if family == .glow {
            shape.fill(LinearGradient(colors: [Color(hex: 0x0C0C12), topic.hues.edge.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing))
        } else if family == .outline {
            shape.fill(Color(hex: 0x111314)).overlay(shape.strokeBorder(topic.bright.opacity(0.6), lineWidth: 1))
        } else {
            shape.fill(NoopHTMLColor.card).overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
        }
    }

    @ViewBuilder private var header: some View {
        switch family {
        case .noop:
            // Blue, as Aura's own orb on Today.
            Circle().fill(RadialGradient(colors: [NoopHTMLColor.blueLight.opacity(0.9), NoopHTMLColor.blue.opacity(0.55), .clear],
                                         center: .center, startRadius: 2, endRadius: 30))
                .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.75).padding(4))
        case .dials:
            HStack(spacing: 5) { ring(0.45, Color(hex: 0x0093E7), 2.5); ring(0.72, Color(hex: 0x16EC06), 2.5); ring(0.86, Color(hex: 0x7C93A8), 2.5) }
        case .donut:
            HStack(spacing: 5) { ring(0.45, Self.amber, 6); ring(0.72, Self.green, 6); ring(0.86, Self.night, 6) }
        case .glow:
            ZStack {
                Circle().fill(RadialGradient(colors: [Color(hex: 0x14080F), NoopGlowTopic.energy.hues.edge], center: .center, startRadius: 12, endRadius: 38))
                Canvas { context, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 - 5
                    for i in 0..<28 {
                        let a = Double(i) / 28 * 2 * .pi - .pi / 2, on = i < 20, dot: CGFloat = on ? 1.6 : 0.9
                        context.fill(Path(ellipseIn: CGRect(x: c.x + cos(a) * r - dot, y: c.y + sin(a) * r - dot, width: 2 * dot, height: 2 * dot)),
                                     with: .color(on ? Self.green : .white.opacity(0.4)))
                    }
                }
                NoopDotText(text: "72", pitch: 2).foregroundStyle(.white)
            }
            .frame(width: 66, height: 66)
        case .outline:
            // One card with thin lines between the rings.
            HStack(spacing: 0) {
                ring(0.45, NoopGlowTopic.body.bright, 4.5, side: 24).frame(maxWidth: .infinity)
                Rectangle().fill(.white.opacity(0.2)).frame(width: 0.75, height: 26)
                ring(0.72, Self.green, 4.5, side: 24).frame(maxWidth: .infinity)
                Rectangle().fill(.white.opacity(0.2)).frame(width: 0.75, height: 26)
                ring(0.86, Self.green, 4.5, side: 24).frame(maxWidth: .infinity)
            }
            .frame(height: 48)
            .background { block(.energy) }
        case .glance, .neon, .kit:
            // Their own pictures (`NoopKitDotMiniature`, `NoopNeonMiniature`, `NoopKitMiniature`).
            EmptyView()
        }
    }

    private func ring(_ fill: CGFloat, _ color: Color, _ width: CGFloat, side: CGFloat = 25) -> some View {
        ZStack {
            Circle().inset(by: width / 2).stroke(Color.white.opacity(0.12), lineWidth: width)
            Circle().inset(by: width / 2).trim(from: 0, to: fill).stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: side, height: side)
    }
}

/// Neon in small: three rings over filled cards, from Neon's own drawings. Painted small, once, beside the main
/// thread and held here, so the picker in another theme keeps nothing.
private struct NoopNeonMiniature: View {
    @State private var pictures: [CGImage] = []

    private static let rings: [NeonRing] = [.sleep(0.91), .recovery(0.64), .strain(0.54)]

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    let wide = 31 + 2 * NeonRing.margin(31)
                    Color.clear.frame(width: 31, height: 31).overlay { picture(i).frame(width: wide, height: wide) }
                }
            }
            .frame(height: 38)
            card(3).frame(height: 36)
            HStack(spacing: 6) { card(4); card(5) }.frame(height: 32)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NoopHTMLColor.canvas)
        .accessibilityHidden(true)
        .task {
            guard pictures.isEmpty else { return }
            pictures = await Task.detached(priority: .userInitiated) {
                Self.rings.compactMap { $0.picture(31, pixels: 3) }
                    + [NeonPicture(topic: .sleep, size: CGSize(width: 404, height: 150)), NeonPicture(topic: .vitals, size: CGSize(width: 195, height: 130)),
                       NeonPicture(topic: .stress, size: CGSize(width: 195, height: 130))].compactMap { $0.image(lit: 1, pixels: 1) }
            }.value
        }
    }

    private func card(_ i: Int) -> some View {
        NoopHTMLColor.card.overlay { picture(i).scaledToFill() }.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder private func picture(_ i: Int) -> some View {
        if pictures.indices.contains(i) { Image(decorative: pictures[i], scale: 1).resizable().interpolation(.high) }
    }
}
