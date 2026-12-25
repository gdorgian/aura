import SwiftUI

// MARK: - Neon's parts
//
// Filled cards in two hues of their topic with one large airbrushed drawing, and thick rings that run from pale to deep.
// A card whose words have fixed places wears its topic's drawing; a card full of lines and figures
// wears the calm fill of the same topic. A page puts the topic into `noopNeon` beside `noopGlow`, and every shared card
// surface reads it. The drawings are stills (`NoopNeonStore`).

extension EnvironmentValues {
    /// The drawing the cards here are about; nil on every page that is not in Neon.
    @Entry var noopNeon: NeonTopic? = nil
}

// MARK: Lettering

/// Neon's lettering, in one place: the system sans for words and the system serif for figures, so every language falls
/// back to its own system letters. The page's title and its buttons keep Aura's font.
enum NoopNeonType {
    static func words(_ size: CGFloat, weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    static func figure(_ size: CGFloat) -> Font { .system(size: size, weight: .light, design: .serif) }

    /// About how wide `text` is, on the safe side: enough to know where a picture has to stay quiet, without setting it.
    static func width(_ text: String, _ size: CGFloat) -> CGFloat {
        text.unicodeScalars.reduce(0) { sum, c in
            let wide: CGFloat = switch c {
            case " ", ".", ",", ":", "'", "i", "l", "I", "|", "/", "\u{00A0}", "\u{202F}": 0.30
            case "m", "w", "M", "W", "%": 0.86
            case "0"..."9": 0.58
            case "A"..."Z", "\u{0410}"..."\u{042F}", "\u{10A0}"..."\u{10FF}": 0.68
            default: c.value < 0x250 ? 0.55 : 0.62
            }
            return sum + size * wide
        }
    }
}

/// The fonts a shared card asks for; which letters they are is the theme's. `title` is `outfit` for words, which stay
/// sans in Neon.
enum NoopCardFace {
    case sans(CGFloat, weight: Font.Weight = .regular)
    case outfit(CGFloat, weight: Font.Weight = .regular)
    case outfit200(CGFloat)
    case title(CGFloat, weight: Font.Weight = .regular)

    fileprivate var size: CGFloat {
        switch self { case let .sans(size, _), let .outfit(size, _), let .outfit200(size), let .title(size, _): size }
    }
    fileprivate var aura: Font {
        switch self {
        case let .sans(size, weight): NoopHTMLFont.sans(size, weight: weight)
        case let .outfit(size, weight), let .title(size, weight): NoopHTMLFont.outfit(size, weight: weight)
        case let .outfit200(size): NoopHTMLFont.outfit200(size)
        }
    }
    /// Outline sets every figure and title bold.
    fileprivate var outline: Font {
        if case .sans = self { aura } else { NoopHTMLFont.sans(size, weight: .bold) }
    }
    /// A recipe sets the figures in its own letters; words stay Aura's, but a serif sets the titles too. `scaled` has the
    /// wearer's text size in it, which a serif does not take on by itself.
    fileprivate func kit(_ recipe: NoopThemeRecipe?, _ scaled: CGFloat) -> Font? {
        let serif = recipe?.figures == .serif
        return switch self {
        case .sans: nil
        case let .title(size, weight): recipe?.figures == .thin ? NoopHTMLFont.outfit(size, weight: weight) : serif ? NoopKitSerif.title(scaled) : nil
        case .outfit, .outfit200: recipe?.font(serif ? scaled : size)
        }
    }
    /// `size` has the wearer's text size in it already.
    fileprivate func neon(_ size: CGFloat) -> Font {
        switch self {
        case let .sans(_, weight), let .title(_, weight): NoopNeonType.words(size, weight: weight)
        case .outfit, .outfit200: NoopNeonType.figure(size)
        }
    }
}

private struct NoopCardFontModifier: ViewModifier {
    let face: NoopCardFace
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopOutlineFigures) private var figures
    @Environment(\.noopKit) private var kit
    @ScaledMetric private var scaled: CGFloat

    init(face: NoopCardFace) {
        self.face = face
        _scaled = ScaledMetric(wrappedValue: face.size, relativeTo: NoopHTMLFont.textStyle(for: face.size) ?? .largeTitle)
    }

    func body(content: Content) -> some View {
        // Figures from 34 pt up keep their size, as Aura's do.
        content.font(neon == nil ? (outline && figures ? face.kit(kit, NoopHTMLFont.textStyle(for: face.size) == nil ? face.size : scaled) ?? face.outline : face.aura) : face.neon(NoopHTMLFont.textStyle(for: face.size) == nil ? face.size : scaled))
    }
}

extension View {
    /// Aura's font on a card, or Neon's letters in the same size on a Neon page.
    func noopCardFont(_ face: NoopCardFace) -> some View { modifier(NoopCardFontModifier(face: face)) }
}

/// Aura's faintest grey for small text, one step lighter on Neon's fills and in Glow's light.
struct NoopCardFaint: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        environment.noopKit?.quiet ?? (environment.noopNeon == nil && !environment.noopGlows ? NoopHTMLColor.faint : NoopHTMLColor.copy)
    }
}

extension ShapeStyle where Self == NoopCardFaint {
    static var noopCardFaint: NoopCardFaint { NoopCardFaint() }
}

/// The grey of a card's sentences, one step lighter on Neon's fills, where grey words on red and brown look dirty.
struct NoopCardCopy: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color { environment.noopNeon == nil ? NoopHTMLColor.copy : NoopHTMLColor.inkSoft }
}

extension ShapeStyle where Self == NoopCardCopy {
    static var noopCardCopy: NoopCardCopy { NoopCardCopy() }
}

/// The same for Aura's quietest grey, which there would stand at 2.8:1.
struct NoopCardMuted: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        environment.noopKit?.quiet ?? (environment.noopNeon == nil && !environment.noopGlows && !(environment.noopOutline && environment.noopOutlineFigures) ? NoopHTMLColor.muted : NoopHTMLColor.copy)
    }
}

extension ShapeStyle where Self == NoopCardMuted {
    static var noopCardMuted: NoopCardMuted { NoopCardMuted() }
}

/// A figure as the app words it ("7h 12m", "62 bpm"): large thin digits, smaller and paler units. Words alone are set
/// as words.
struct NoopNeonFigure: View {
    let text: String
    var size: CGFloat = 50
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.noopNeon) private var topic
    @ScaledMetric(relativeTo: .title3) private var word: CGFloat = 25

    var body: some View {
        let parts = NoopDotFigure.parts(text)
        Group {
            if Self.hasDigits(parts) {
                line(parts).tracking(-0.1).lineLimit(1).minimumScaleFactor(0.5)
            } else {
                Text(verbatim: text).font(text == "—" ? NoopNeonType.figure(size) : NoopNeonType.words(min(word, size), weight: .medium))
                    .lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.leading)
            }
        }
        .accessibilityLabel(Text(verbatim: text))
    }

    static func hasDigits(_ parts: [NoopDotFigure.Part]) -> Bool {
        parts.contains { if case .dots = $0 { true } else { false } }
    }

    private func line(_ parts: [NoopDotFigure.Part]) -> Text {
        let size = type > .large ? size * 1.06 : size
        return parts.enumerated().reduce(Text(verbatim: "")) { line, part in
            switch part.element {
            case .dots(let run):
                return line + Text(verbatim: (part.offset > 0 && parts[part.offset - 1] != .words("/") ? "\u{200A}\u{200A}" : "") + run).font(NoopNeonType.figure(size))
            case .words("/"):
                return line + Text(verbatim: "/").font(NoopNeonType.figure(size))
            case .words(let run):
                // "7h" stands together; a longer unit is small text and stands apart.
                let long = run.count > 2
                return line + Text(verbatim: (long ? "\u{2009}" : "\u{200A}") + run)
                    .font(NoopNeonType.figure(max(NoopType.eyebrow, size * (long ? 0.44 : 0.58)))).foregroundStyle(.white.opacity(topic == .vitals ? 1 : long ? 0.9 : 0.8))
            }
        }
    }
}

// MARK: Cards

/// The arrow beside a title: this card opens something.
struct NoopNeonTitle: View {
    enum End { case none, opens, menu, live }
    let text: String
    var end = End.opens
    /// Set smaller, on two lines: a title that would otherwise shrink until it cannot be read (Georgian).
    var long = false
    /// One long word ("Schlafregelmäßigkeit") shrinks on its line; it never breaks in the middle.
    private var wraps: Bool { long && text.contains(" ") }

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: text).noopCardFont(.sans(long ? 12.4 : 15.5, weight: .medium)).tracking(0.15)
                .lineLimit(wraps ? 2 : 1).minimumScaleFactor(wraps ? 0.9 : 0.74)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: wraps)
            switch end {
            case .none: EmptyView()
            case .opens: NoopFixedChevron(direction: .right, color: .white.opacity(0.72)).scaleEffect(0.88).accessibilityHidden(true)
            case .menu: Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.8)).accessibilityHidden(true)
            case .live: NoopLiveDot(color: .white)
            }
        }
        .frame(minHeight: 21)
    }
}

/// A square tile: its topic's drawing, what it is, its figure, and a word under it.
struct NoopNeonTile: View {
    let title: String
    /// The figure as the app words it; "—" when there is none.
    let figure: String
    let topic: NeonTopic
    var word = ""
    var detail = ""
    var end = NoopNeonTitle.End.opens
    var bar: NoopOutlineReach? = nil
    /// Digits the picture leaves room for at least, so a live pulse does not ask for a new one at 100.
    var digits = 0
    /// The calm fill instead of the drawing.
    var calm = false
    /// Room the word leaves at the end of the foot, for a button of the tile's own.
    var keepsFoot: CGFloat = 0
    /// False until its reading has been looked for: the tile waits on its plain colours, and paints once.
    var loaded = true
    @Environment(\.dynamicTypeSize) private var type

    static let side: CGFloat = 18
    static func height(_ type: DynamicTypeSize) -> CGFloat { type > .large ? 196 : 180 }

    private var long: Bool { NoopNeonType.width(title, 15.5) > 140 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopNeonTitle(text: title, end: end, long: long)
            NoopNeonFigure(text: figure).padding(.top, 1)
            Spacer(minLength: 0)
            if !word.isEmpty {
                Text(verbatim: word).noopCardFont(.sans(14.5, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.78)
                    .padding(.trailing, keepsFoot)
            }
            if !detail.isEmpty {
                Text(verbatim: detail).noopCardFont(.sans(14)).foregroundStyle(.white.opacity(topic.pale)).lineLimit(1).minimumScaleFactor(0.78)
            }
            if let bar { NoopNeonBar(reach: bar).padding(.top, 7) }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .padding(.horizontal, Self.side).padding(.vertical, 17)
        .frame(maxWidth: .infinity, minHeight: Self.height(type), maxHeight: .infinity, alignment: .topLeading)
        .background { NoopNeonGround(topic: topic, lit: figure != "—", whiteWords: calm, loaded: loaded, words: calm ? nil : { size in words(size) }) }
        .contentShape(RoundedRectangle(cornerRadius: NoopNeonGround.radius, style: .continuous))
    }

    private func words(_ size: CGSize) -> NeonWords {
        let grow: CGFloat = type > .large ? 1.12 : 1, inner = size.width - 2 * Self.side, foot = inner - keepsFoot
        /// Steps of 18 pt, so a new figure hardly ever needs a new picture.
        func step(_ width: CGFloat) -> CGFloat { Self.side + min(inner, (width / 18).rounded(.up) * 18) + 4 }
        let base = size.height - 17 - (bar == nil ? 0 : 11)
        let low = max(NoopNeonType.width(word, 14.5 * grow), NoopNeonType.width(detail, 14 * grow))
        let lines: CGFloat = (word.isEmpty ? 0 : 1) + (detail.isEmpty ? 0 : 1) + (NoopNeonType.width(word, 14.5 * grow) > foot ? 1 : 0)
        var areas = [CGRect(x: 0, y: long ? 12 : 17, width: step(long ? inner * 0.8 : NoopNeonType.width(title, 15.5 * grow) + 18), height: (long ? 31 : 21) * grow)]
        if lines > 0 { areas.append(CGRect(x: 0, y: base - 18.5 * lines * grow, width: step(low), height: 18.5 * lines * grow)) }
        var figures: [CGRect] = []
        let parts = NoopDotFigure.parts(figure), top = 17 + 21 * grow
        if NoopNeonFigure.hasDigits(parts) {
            let wide = parts.reduce(CGFloat(0)) { sum, part in
                switch part {
                case .dots(let run): sum + max(NoopNeonType.width(run, 47), CGFloat(digits) * 27)
                case .words(let run): sum + NoopNeonType.width(run, run.count > 2 ? 24 : 30) + 5
                }
            }
            figures = [CGRect(x: 0, y: top + 11, width: step(wide) - 4, height: 40)]
            // A long unit ("bpm") is small text too.
            if parts.contains(where: { if case .words(let run) = $0 { run.count > 2 } else { false } }) {
                areas.append(CGRect(x: 0, y: top + 24, width: step(wide), height: 26))
            }
        } else if figure != "—" {
            areas.append(CGRect(x: 0, y: top, width: step(NoopNeonType.width(figure, 25 * grow)), height: NoopNeonType.width(figure, 25 * grow) > inner ? 62 : 34))
        }
        let marks = bar == nil ? [] : [CGRect(x: Self.side, y: size.height - 23, width: inner, height: 8)]
        return NeonWords(areas: areas, figures: figures, marks: marks)
    }
}

/// How far along a tile is: a thin white bar, with the target as a lighter stretch of its track.
struct NoopNeonBar: View {
    let reach: NoopOutlineReach

    var body: some View {
        Canvas { context, size in
            let bar = CGRect(origin: .zero, size: size)
            func x(_ part: Double) -> CGFloat { size.width * CGFloat(min(1, max(0, part))) }
            context.fill(Path(roundedRect: bar, cornerRadius: size.height / 2), with: .color(.white.opacity(0.22)))
            if let aim = reach.aim {
                context.fill(Path(roundedRect: CGRect(x: x(aim.lowerBound), y: 0, width: x(aim.upperBound) - x(aim.lowerBound), height: size.height),
                                  cornerRadius: size.height / 2), with: .color(.white.opacity(0.34)))
            }
            if reach.fill > 0 {
                context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: max(size.height, x(reach.fill)), height: size.height), cornerRadius: size.height / 2),
                             with: .color(.white))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// The short card across the page: title and a word at the left, the figure beside them, the drawing at the right.
struct NoopNeonRow: View {
    let title: String
    /// Empty where the words say it all.
    var figure = ""
    let topic: NeonTopic
    var word = ""
    var lit = true
    var end = NoopNeonTitle.End.opens
    /// Lines the word may take.
    var lines = 2
    static let art: CGFloat = 138
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    NoopNeonTitle(text: title, end: end)
                    Spacer(minLength: 0)
                    words
                }
                Spacer(minLength: 0)
                number
            }
            // A long sentence, or a narrow phone: the words get the whole width under the figure.
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    NoopNeonTitle(text: title, end: end)
                    Spacer(minLength: 0)
                    number
                }
                words
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 18).padding(.leading, NoopNeonTile.side).padding(.trailing, Self.art)
        .frame(maxWidth: .infinity, minHeight: type > .large ? 100 : 92, alignment: .leading)
        .background { NoopNeonGround(topic: topic, lit: lit, words: Self.words) }
        .contentShape(RoundedRectangle(cornerRadius: NoopNeonGround.radius, style: .continuous))
    }

    @ViewBuilder private var words: some View {
        if !word.isEmpty {
            Text(verbatim: word).noopCardFont(.sans(14.5, weight: .semibold)).lineLimit(lines).minimumScaleFactor(0.78)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var number: some View {
        if !figure.isEmpty { NoopNeonFigure(text: figure, size: 40).layoutPriority(1) }
    }

    /// Everything left of the drawing.
    static func words(_ size: CGSize) -> NeonWords {
        NeonWords(areas: [CGRect(x: 0, y: -24, width: size.width - art + 6, height: size.height + 48)])
    }
}

extension NeonTopic {
    /// How white a card's second line is. The oranges and greens are light already, so there it stays nearly full.
    var pale: Double {
        switch self {
        case .vitals: 1
        case .food, .energy, .strength: 0.96
        default: 0.88
        }
    }

    // MARK: Which card gets which drawing

    /// Whether a section is a header, which draws in its own look on a Neon page too, letters included.
    static func isHeader(_ section: String) -> Bool {
        section == "hero" || section.hasPrefix("hero-") || section == "rings" || section.hasPrefix("rings-") || section == "breathe"
    }

    /// A section's drawing on the four pages; the page's own where the section has none. One drawing per meaning:
    /// two cards share one only when they are about the same thing.
    static func of(_ section: String, page: NeonTopic = .day) -> NeonTopic {
        switch section {
        case "tile-heart", "heart-big", "heart-zones", "sleep-vitals": .heart
        // Strain is the day's load, and calories what it burned.
        case "tile-effort", "energy", "energy-reservoir": .workout
        case "tile-calories", "energy-level": .energy
        case NoopTrainingGridCard.section.id: .workout
        case "tile-steps", "progress", "ages-plan", NoopSoFarCard.section.id: .steps
        case "tile-stress", "stress-card": .stress
        case "tile-bedtime", "inbed", "next", "fall-asleep", "experiment": .bedtime
        case "tile-debt", "overtime", "seven": .debt
        case "tile-weight": .weight
        case "tile-cycle", "status": .temperature
        case "tile-breathe": .breathing
        case "tile-recovery": .hrv
        case "tile-stacks", "stacks": .supplements
        case "tile-food", "fasting": .food
        case NoopStrainWeekCard.section.id, NoopStrainMonthCard.section.id, NoopEventCard.section.id, NoopMuscleLoadCard.section.id: .workout
        case "tile-rhythm", "day", "trophies": .day
        // A plan, and what was noted.
        case "tile-workout", "logged", "timeline": .journal
        case "alarm", "timer": .alarm
        case "detox": .sober
        case let id where id.hasPrefix("water"): .water
        case let id where id.hasPrefix("vitals") || id == NoopStoodOutCard.section.id || id == NoopSixCard.section.id: .vitals
        case let id where id.hasPrefix("tile-sleep") || id.hasPrefix("sleep") || id.hasPrefix("night") || id.hasPrefix("shape"): .sleep
        default: page
        }
    }

    /// A measure's drawing, by its key ("hrv", "sleep_debt_min"), and whether its tile wears the calm fill: with nine
    /// measures of one night side by side, no two neighbours may wear the same drawing.
    static func of(measure key: String) -> (topic: NeonTopic, calm: Bool) {
        switch key {
        case "hrv": (.hrv, false)
        case "rhr", "avg_hr": (.heart, false)
        case "resp_rate": (.breathing, false)
        case "recovery", "spo2": (.vitals, false)
        case "skin_temp": (.temperature, false)
        case "steps": (.steps, false)
        case "energy_kcal": (.energy, false)
        case let k where k.hasPrefix("hr_zones"): (.hrv, false)
        case "sleep_debt_min": (.debt, false)
        case "in_bed_min": (.bedtime, false)
        case "sleep_consistency": (.day, false)
        case "sleep_total_min": (.sleep, true)
        case "sleep_rem_min": (.hrv, true)
        case "sleep_deep_min": (.bedtime, true)
        case "restorative_pct": (.sleep, true)
        case let k where k.contains("sleep"): (.sleep, false)
        default: (.workout, false)
        }
    }
}
