import SwiftUI
import WhoopStore

// MARK: - Neon on Nutrition, Energy, Stress and Breathe
//
// What their cards are about, and Neon's headers for them: one big ring in the page's own colours. Full is the day's
// goal, a full charge or the top of the stress scale, and the words beside it say what that means.

extension NoopGlowTopic {
    /// A Nutrition card's topic.
    static func nutrition(_ section: String) -> NoopGlowTopic {
        switch section {
        case let id where id.hasPrefix("water") || id.hasPrefix("intake-water"): .body
        case "intake-stacks", "intake-micros", "intake-electrolytes", "intake-weight": .body
        case "intake-alcohol": .breath
        case "intake-nights", "nights": .night
        case "net", "netbar", "intake-caffeine": .energy
        case "checkin", "history": .neutral
        default: .move
        }
    }
}

extension NeonTopic {
    /// A Nutrition card's drawing.
    static func nutrition(_ section: String) -> NeonTopic {
        switch section {
        case let id where id.hasPrefix("water") || id.hasPrefix("intake-water"): .water
        case "intake-alcohol": .sober
        case "intake-stacks", "intake-micros", "intake-electrolytes": .supplements
        case "intake-nights", "nights": .sleep
        case "intake-weight": .weight
        case "training", "intake-pretraining": .workout
        case "net", "netbar", "intake-caffeine": .energy
        case "checkin", "history": .journal
        default: .food
        }
    }
}

/// The colour of a small word that says something, a step lighter where it would fall under 4.5:1: on Neon's fills and
/// in Glow's light.
struct NoopNeonInk: ShapeStyle {
    let color: Color
    /// Its own colour on Neon's fills, where the list below has none.
    var neon: Color?
    init(_ color: Color, neon: Color? = nil) { self.color = color; self.neon = neon }

    func resolve(in environment: EnvironmentValues) -> Color {
        guard environment.noopNeon != nil || environment.noopGlows else {
            return color == NoopHTMLColor.muted && environment.noopOutline && environment.noopOutlineFigures ? NoopHTMLColor.copy : color
        }
        if environment.noopNeon != nil, let neon { return neon }
        return switch color {
        case NoopHTMLColor.muted, NoopHTMLColor.faint, NoopBreatheScreens.sub: NoopHTMLColor.copy
        case NoopHTMLColor.red: Color(hex: 0xF29186)
        case NoopMacroTone.color(.protein): Color(hex: 0x78B0FF)
        default: color
        }
    }
}

// MARK: Rings

extension NeonRing {
    /// A ring in a page's own colours. In two hundredths, as the scores' rings are, so a figure that creeps through the
    /// day seldom asks for a new picture.
    static func page(_ fill: Double?, _ hues: [UInt32]) -> NeonRing {
        NeonRing(fill: fill.map { (min(1, max(0, $0)) * 200).rounded() / 200 }, hues: hues)
    }
}

/// The rings' colours, pale to deep: the topic's own, whatever the figure is.
enum NoopNeonHues {
    static let food: [UInt32] = [0xF0FFC4, 0xCFF28E, 0x9FE070, 0x68C962, 0x38AE62, 0x1E946A]
    static let energy: [UInt32] = [0xFFF1BC, 0xFFD978, 0xFFBB45, 0xF9982C, 0xE97722]
    static let stress: [UInt32] = [0xFFD3DA, 0xFFA0B2, 0xF66C8C, 0xDC4783, 0xAA3D98]
    static let water: [UInt32] = [0xC8F7FF, 0x82E5FA, 0x42CAF1, 0x24A2DE]
    static let caffeine: [UInt32] = [0xFFE9BF, 0xFBCD86, 0xF0AB50, 0xDC8832]
    static let supplements: [UInt32] = [0xD0FFE6, 0x95F3C5, 0x60E3A7, 0x37C38B]
    static let score: [UInt32] = [0xE8D8FF, 0xCBAAFF, 0xAA7FFF, 0x8C60F5]
    static let calories: [UInt32] = food

    static func macro(_ n: Nutrient) -> [UInt32] {
        switch n {
        case .protein: [0xC6E3FF, 0x8FC3FF, 0x5CA1FF, 0x3F83F8]
        case .carbs: [0xDFD7FF, 0xBCADFF, 0x9C89FF, 0x7E69F2]
        default: [0xFFD2EF, 0xF99FDA, 0xED73C6, 0xD352AB]
        }
    }
}

/// A page's header: one big ring straight on the page, with its figure and what it is inside.
struct NoopNeonPageRing: View {
    /// "—" when there is none.
    let figure: String
    /// Smaller where the figure is a length of time.
    var size: CGFloat = 72
    /// What the figure rolls by.
    var value = 0.0
    let caption: String
    var line = ""
    let ring: NeonRing
    static let side: CGFloat = 244

    var body: some View {
        let none = figure == "—"
        VStack(spacing: 3) {
            NoopNeonFigure(text: figure, size: size).monospacedDigit()
                .foregroundStyle(none ? NoopNeonRingView.quiet : NoopNeonRingView.figure)
                .contentTransition(.numericText(value: value))
                .noopAnimation(NoopMotion.reveal, value: value)
            Text(verbatim: caption.noopCaps).noopCardFont(.sans(14, weight: .medium)).noopCapsTracking(0.6)
                .lineLimit(2).minimumScaleFactor(0.7)
            if !line.isEmpty {
                Text(verbatim: line).noopCardFont(.sans(13)).monospacedDigit().lineLimit(2).minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(NoopNeonRingView.quiet).multilineTextAlignment(.center)
        // At the largest text the words shrink before they reach the arc.
        .frame(maxWidth: 158, maxHeight: 150)
        .frame(width: Self.side, height: Self.side)
        .background { NoopNeonRingView(ring: ring, side: Self.side) }
        // The ring's light runs past its frame, onto the page.
        .padding(.top, NoopSpace.m)
        .frame(maxWidth: .infinity)
        .environment(\.noopNeon, .day)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: caption))
        .accessibilityValue(Text(verbatim: [figure, line].filter { !$0.isEmpty }.joined(separator: ", ")))
    }
}

/// Two or three figures side by side under a page's ring.
struct NoopNeonPageDetails: View {
    let items: [(figure: String, title: String)]

    var body: some View {
        HStack(alignment: .top, spacing: NoopSpace.xs) {
            ForEach(items, id: \.title) { item in
                VStack(spacing: 2) {
                    NoopNeonFigure(text: item.figure, size: 28)
                        .foregroundStyle(item.figure == "—" ? NoopNeonRingView.quiet : NoopNeonRingView.figure)
                    Text(verbatim: item.title).noopCardFont(.sans(13)).foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .environment(\.noopNeon, .day)
    }
}

/// The Stress page's ring: full is the top of the scale, 3. The word says the band, the ring keeps the topic's colour.
struct NoopNeonStressRing: View {
    let level: Double?
    let updated: Date?
    let comparison: String?
    let note: String?

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            NoopNeonPageRing(figure: level.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—", value: level ?? 0,
                             caption: level.map { NoopStressPalette.name($0).noopLocalized } ?? String(localized: "Stress"),
                             line: note ?? updated.map { String(localized: "Updated \(AppClock.hourMinuteFormatter().string(from: $0))") }
                                 ?? String(localized: "No scored hour yet today"),
                             ring: .page(level.map { $0 / 3 }, NoopNeonHues.stress))
                .accessibilityLabel(level.map { String(localized: "Stress \($0.formatted(.number.precision(.fractionLength(1)))) of 3, \(NoopStressPalette.name($0))") } ?? String(localized: "No stress score yet"))
            if let comparison {
                Text(verbatim: comparison).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: The half tile with a sentence

/// A half-width tile of Nutrition: its topic's drawing, its figure, up to four lines of words, and what stands at its foot.
struct NoopNeonNoteTile<Foot: View>: View {
    let title: String
    let figure: String
    var unit = ""
    let topic: NeonTopic
    let note: String
    var end = NoopNeonTitle.End.opens
    /// The height the foot takes, with its gap.
    var footHeight: CGFloat = 0
    @ViewBuilder var foot: Foot
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopNeonTitle(text: title, end: end)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                NoopNeonFigure(text: figure).layoutPriority(1)
                if !unit.isEmpty { Text(verbatim: unit).noopCardFont(.sans(14.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7) }
            }
            .padding(.top, 1)
            Spacer(minLength: 6)
            Text(verbatim: note).noopCardFont(.sans(14, weight: .medium)).lineLimit(4).minimumScaleFactor(0.78)
                .multilineTextAlignment(.leading)
            if footHeight > 0 { foot.frame(height: footHeight, alignment: .bottom) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, NoopNeonTile.side).padding(.vertical, 17)
        .frame(maxWidth: .infinity, minHeight: NoopNeonTile.height(type), maxHeight: .infinity, alignment: .topLeading)
        .background { NoopNeonGround(topic: topic, words: { size in words(size) }) }
        .contentShape(RoundedRectangle(cornerRadius: NoopNeonGround.radius, style: .continuous))
    }

    private func words(_ size: CGSize) -> NeonWords {
        let grow: CGFloat = type > .large ? 1.12 : 1, side = NoopNeonTile.side, inner = max(1, size.width - 2 * side)
        let lines = min(4, (NoopNeonType.width(note, 14 * grow) / inner).rounded(.up)), height = lines * 18.5 * grow
        /// Steps of 18 pt, so a new figure hardly ever needs a new picture.
        func step(_ width: CGFloat) -> CGFloat { side + min(inner, (width / 18).rounded(.up) * 18) + 4 }
        var areas = [CGRect(x: 0, y: 17, width: step(NoopNeonType.width(title, 15.5 * grow) + 18), height: 21 * grow)]
        if lines > 0 {
            areas.append(CGRect(x: 0, y: size.height - 17 - footHeight - height, width: lines > 1 ? size.width : step(NoopNeonType.width(note, 14 * grow)), height: height))
        }
        let top = 17 + 21 * grow, wide = NoopNeonType.width(figure, 47)
        if !unit.isEmpty { areas.append(CGRect(x: side + wide, y: top + 24, width: NoopNeonType.width(unit, 14.5 * grow) + 12, height: 26)) }
        return NeonWords(areas: areas, figures: [CGRect(x: 0, y: top + 11, width: step(wide), height: 40)])
    }
}

extension NoopNeonNoteTile where Foot == EmptyView {
    init(title: String, figure: String, unit: String = "", topic: NeonTopic, note: String, end: NoopNeonTitle.End = .opens) {
        self.init(title: title, figure: figure, unit: unit, topic: topic, note: note, end: end) { EmptyView() }
    }
}
