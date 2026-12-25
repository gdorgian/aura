import SwiftUI
import StrandDesign

// MARK: - Slot tiles
//
// The small tiles a page can hold two to a row: a glossy symbol pill, one figure, the line under it,
// and an accessory at the end. Every tile shares this chrome, so a row of two reads as a pair whatever
// they show.

/// A pill in its own colour, lit from the top, with a symbol in white.
struct NoopGlossTile: View {
    let symbol: String
    /// The light and deep ends of its colour.
    let tint: (Color, Color)
    /// The pill's height; it is a little wider than tall.
    var side: CGFloat = 34
    /// A pulse to beat the symbol at, in beats a minute.
    var beat: Int? = nil
    /// Nothing to show yet: the colour drains and the pill steps back.
    var dimmed = false
    /// A photoreal picture (an asset name) drawn in place of the white symbol, on the same tinted pill.
    var picture: String? = nil

    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [tint.0, tint.1], startPoint: .top, endPoint: .bottom))
            .overlay {
                // A soft sheen on the upper half, and a fine light rim.
                Capsule().fill(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0)], startPoint: .top, endPoint: .center))
                    .padding(1.5)
                Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75).blendMode(.plusLighter)
            }
            .overlay {
                if let picture {
                    Image(picture).resizable().interpolation(.high).scaledToFit()
                        .frame(width: side * 0.96, height: side * 0.96)
                        .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                } else {
                    NoopBeatingSymbol(symbol: symbol, size: side * 0.44, beat: dimmed ? nil : beat)
                }
            }
            .frame(width: side * 1.18, height: side)
            .saturation(dimmed ? 0 : 1)
            .opacity(dimmed ? 0.5 : 1)
            .shadow(color: tint.1.opacity(dimmed ? 0 : 0.45), radius: 7, y: 3)
    }
}

/// The tile's symbol, which beats like a pulse when given one: a quick swell, a smaller echo, rest.
private struct NoopBeatingSymbol: View {
    let symbol: String
    let size: CGFloat
    let beat: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let glyph = Image(systemName: symbol).font(.system(size: size, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.22), radius: 1, y: 1)
        // The swell is Core Animation's (`NoopBeat`): a SwiftUI loop here kept Today redrawing every frame.
        NoopBeat(bpm: reduceMotion ? nil : beat) { glyph }
    }
}

/// One slot tile.
struct NoopSlotPill: View {
    /// What sits at the tile's end.
    enum Accessory {
        case none
        /// Opens a page.
        case chevron
        /// Opens a picker in place.
        case menu
        /// How far along something is, 0 to 1, in the tile's colour.
        case progress(Double)
        /// How far along against a target band, both 0 to 1 of the ring: the band drawn lighter on the
        /// track, a white tick at its middle.
        case target(Double, ClosedRange<Double>)
        /// A reading that is live right now.
        case live
    }

    static let height: CGFloat = 60
    /// In Glow, where the figure stands under its label.
    static let glowHeight: CGFloat = 104
    /// In Outline, a square tile.
    static let outlineHeight: CGFloat = 132

    let symbol: String
    let tint: (Color, Color)
    let title: String
    let subtitle: String
    var accessory: Accessory = .chevron
    var accessibility: String? = nil
    /// Beats the symbol at this pulse.
    var beat: Int? = nil
    /// Nothing to show yet.
    var dimmed = false
    /// Lit up: something here wants attention soon.
    var glow = false
    /// The colour of the score the figure is, which Outline sets it in.
    var score: Color? = nil
    /// What the tile is, where `subtitle` says how it stands; Neon and Clay set both.
    var name: String? = nil
    /// The numbers at the ends of its bar.
    var ends: NoopOutlineReach.Ends? = nil
    let action: () -> Void

    /// False for the first frame on screen: figures roll up from zero and rings fill from empty,
    /// so every pill arrives together with the rings above them.
    @State private var entered = false
    /// Scrolled into view. A live figure rolls only then (see `NoopReduceMotionAnimation`).
    @State private var onScreen = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A page gone back to: the pills are already there, as they were left.
    @Environment(\.noopReturning) private var returning
    @Environment(\.noopGlow) private var topic
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit

    /// The title with each digit at zero, which the numeric transition rolls up from.
    private var shownTitle: String {
        entered || returning ? title : String(title.map { $0.isNumber ? "0" : $0 })
    }

    private var fill: Double { entered || returning ? 1 : 0 }

    var body: some View {
        Button(action: action) {
            if let neon { neonTile(neon) } else if let topic { if outline { outlineTile(topic) } else { glowTile(topic) } } else { pill }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .modifier(NoopSlotVisibility(onScreen: $onScreen))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility ?? "\(subtitle), \(title)")
        .accessibilityAddTraits(.isButton)
        .onAppear {
            guard !entered else { return }
            if reduceMotion || returning { entered = true; return }
            withAnimation(NoopMotion.float.delay(0.12)) { entered = true }
        }
    }

    /// In Glow: the figure in dots under what it is, and a line of dots for how far along it is.
    private func glowTile(_ topic: NoopGlowTopic) -> some View {
        NoopGlowTile(label: subtitle.noopLocalized, figure: title.noopLocalized, topic: topic, symbol: symbol) {
            switch accessory {
            case .progress(let value):
                NoopGlowDotLine(fill: dimmed ? 0 : value, color: topic.bright).frame(width: 46)
            case .target(let value, let band):
                NoopGlowDotLine(fill: dimmed ? 0 : value, color: topic.bright, aim: band).frame(width: 46)
            case .live: NoopLiveDot(color: tint.0)
            case .menu: accessoryView
            case .none, .chevron: EmptyView()
            }
        }
    }

    /// In Outline: the figure big and bold, and a flat bar with the target as two ticks.
    private func outlineTile(_ topic: NoopGlowTopic) -> some View {
        let bar: NoopOutlineReach? = switch accessory {
        case .progress(let value): NoopOutlineReach(fill: dimmed ? 0 : value, ends: ends)
        case .target(let value, let band): NoopOutlineReach(fill: dimmed ? 0 : value, aim: band, ends: ends)
        case .none, .chevron, .menu, .live: nil
        }
        // Clay writes the tile's name over the figure and how it stands under it, each word once.
        let named = kit?.titles == .page ? name?.noopLocalized : nil, line = subtitle.noopLocalized, figure = title.noopLocalized
        let twice = figure == named
        return NoopOutlineTile(label: named ?? line, figure: twice ? line : figure, topic: topic, symbol: symbol,
                               note: named == nil || line == named || twice ? nil : line, bar: bar, score: score) {
            switch accessory {
            case .live: NoopLiveDot(color: tint.0)
            case .menu, .chevron: accessoryView
            case .none, .progress, .target: EmptyView()
            }
        }
    }

    /// In Neon: the topic's drawing, the tile's name over its figure, and how it stands at the foot.
    private func neonTile(_ topic: NeonTopic) -> some View {
        let name = (name ?? subtitle).noopLocalized, title = title.noopLocalized, note = subtitle.noopLocalized
        let bar: NoopOutlineReach? = switch accessory {
        case .progress(let value): NoopOutlineReach(fill: dimmed ? 0 : value)
        case .target(let value, let band): NoopOutlineReach(fill: dimmed ? 0 : value, aim: band)
        case .none, .chevron, .menu, .live: nil
        }
        let end: NoopNeonTitle.End = switch accessory {
        case .live: .live
        case .menu: .menu
        case .none: .none
        case .chevron, .progress, .target: .opens
        }
        // A tile whose figure is its own name ("Breathe") says it once.
        return NoopNeonTile(title: name, figure: title == name ? note : title, topic: topic, word: note == name || title == name ? "" : note,
                            end: end, bar: bar, digits: beat == nil ? 0 : 3)
    }

    private var pill: some View {
            HStack(spacing: 8) {
                NoopGlossTile(symbol: symbol, tint: tint, side: 36, beat: beat, dimmed: dimmed)
                VStack(alignment: .leading, spacing: 1) {
                    Text(shownTitle.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(dimmed ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .noopAnimation(onScreen ? .smooth(duration: 0.45) : nil, value: shownTitle)
                    Text(subtitle.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .layoutPriority(1)
                Spacer(minLength: 0)
                accessoryView
            }
            .padding(.leading, 9).padding(.trailing, 13).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: Self.height)
            .background {
                Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.075), Color.white.opacity(0.045)],
                                              startPoint: .top, endPoint: .bottom))
            }
            .overlay(Capsule().strokeBorder(glow ? tint.0.opacity(0.55) : NoopHTMLColor.borderStrong, lineWidth: glow ? 1 : 0.5))
            .background {
                if glow {
                    Capsule().fill(tint.1.opacity(0.18)).blur(radius: 14)
                }
            }
            .contentShape(Capsule())
    }

    @ViewBuilder
    private var accessoryView: some View {
        switch accessory {
        case .none:
            EmptyView()
        case .chevron:
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                .foregroundStyle(NoopQuietInk())
        case .menu:
            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                .foregroundStyle(NoopQuietInk())
        case .progress(let value):
            // Inset by half the line so the ring stays inside its 20 pt, as the target ring does.
            ZStack {
                Circle().inset(by: 1.5).stroke(Color.white.opacity(0.1), lineWidth: 3)
                Circle().inset(by: 1.5).trim(from: 0, to: max(0.001, min(1, value * fill)))
                    .stroke(tint.0, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 20, height: 20)
            .animation(NoopMotion.drift, value: value)
        case .target(let value, let band):
            ZStack {
                Circle().inset(by: 1.5).stroke(Color.white.opacity(0.1), lineWidth: 3)
                Circle().inset(by: 1.5).trim(from: band.lowerBound, to: band.upperBound)
                    .stroke(Color.white.opacity(0.22), lineWidth: 3)
                    .rotationEffect(.degrees(-90))
                Circle().inset(by: 1.5).trim(from: 0, to: max(0.001, min(1, value * fill)))
                    .stroke(tint.0, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Capsule().fill(.white).frame(width: 1.6, height: 3)
                    .offset(y: -8.5)
                    .rotationEffect(.degrees(360 * (band.lowerBound + band.upperBound) / 2))
            }
            .frame(width: 20, height: 20)
            .animation(NoopMotion.drift, value: value)
        case .live:
            NoopLiveDot(color: tint.0)
        }
    }
}

// `NoopLiveDot` is in NoopLayerMotion.swift: its breath is Core Animation's.
