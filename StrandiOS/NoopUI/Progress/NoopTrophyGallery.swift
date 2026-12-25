#if os(iOS) && DEBUG
import SwiftUI
import StrandFitness

/// Debug only: every state of the progress units on one page, for screenshots and the owner's look check.
/// `--noop-trophy-gallery` opens it in dark, `--noop-trophy-gallery light` in light; the switch at the top flips it.
struct NoopTrophyGallery: View {
    static var requested: NoopTrophyGallery? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-trophy-gallery") else { return nil }
        return NoopTrophyGallery(light: i + 1 < args.count && args[i + 1] == "light")
    }

    @State private var light: Bool
    @State private var streak = 6

    init(light: Bool) { _light = State(initialValue: light) }

    private var scheme: ColorScheme { light ? .light : .dark }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.sectionGap) {
                Picker(selection: $light) {
                    Text(verbatim: "Dark").tag(false)
                    Text(verbatim: "Light").tag(true)
                } label: { EmptyView() }
                .pickerStyle(.segmented)

                medals
                streaks
                chests
            }
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.vertical, NoopSpace.xl)
        }
        .background(field.ignoresSafeArea())
        .environment(\.colorScheme, scheme)
    }

    /// The plan's page field (§4): deep navy in dark, pale in light.
    private var field: LinearGradient {
        LinearGradient(colors: light ? [Color(hex: 0xF2F6FA), Color(hex: 0xDCE6EE)] : [Color(hex: 0x04121A), Color(hex: 0x0C2A4A)],
                       startPoint: .top, endPoint: .bottom)
    }

    private var ink: Color { NoopProgressInk.primary(scheme) }
    private var copy: Color { NoopProgressInk.secondary(scheme) }

    private func header(_ text: String) -> some View {
        Text(verbatim: text.noopCaps)
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(0.8)
            .foregroundStyle(copy)
    }

    // MARK: Medals

    private struct Sample: Identifiable {
        let id: String
        let symbol: String
        let enamel: Color
        let shape: NoopMedal.Silhouette
        let state: NoopMedal.Status
    }

    private static let volt = NoopHTMLColor.volt
    private static let rest = Color(hex: 0x9AA5FF)

    private static let shapes: [Sample] = [
        Sample(id: "Iron Diary", symbol: "dumbbell.fill", enamel: volt, shape: .coin, state: .earned(.three)),
        Sample(id: "Big Days", symbol: "waveform.path.ecg", enamel: Color(hex: 0xFF8A3D), shape: .hexagon, state: .earned(.one)),
        Sample(id: "Green Days", symbol: "bolt.heart.fill", enamel: Color(hex: 0x3DE6A5), shape: .seal, state: .earned(.two)),
        Sample(id: "Always On", symbol: "applewatch", enamel: NoopHTMLColor.aqua, shape: .narrowSeal, state: .earned(.four)),
        Sample(id: "New Best", symbol: "arrow.up", enamel: NoopHTMLColor.gold, shape: .octagon, state: .earned(.five)),
        Sample(id: "First Night", symbol: "moon.fill", enamel: rest, shape: .token, state: .earned(.two)),
        Sample(id: "Rare find", symbol: "sparkles", enamel: Color(hex: 0x7FC9EE), shape: .crystal, state: .earned(.five)),
    ]

    private static let locked: [Sample] = [
        Sample(id: "Long Road", symbol: "road.lanes", enamel: volt, shape: .coin, state: .locked(done: 21, target: 30)),
        Sample(id: "Clockwork", symbol: "clock.fill", enamel: rest, shape: .seal, state: .locked(done: 34, target: 40)),
        Sample(id: "Green Streak", symbol: "leaf.fill", enamel: Color(hex: 0x3DE6A5), shape: .hexagon, state: .locked(done: 0, target: 10)),
        Sample(id: "Rare", symbol: "sparkles", enamel: Color(hex: 0x7FC9EE), shape: .crystal, state: .hidden),
        Sample(id: "First Lift", symbol: "dumbbell.fill", enamel: volt, shape: .token, state: .locked(done: 0, target: 1)),
    ]

    private var medals: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            header("Medal · hero")
            NoopMedal(title: "Iron Diary", symbol: "dumbbell.fill", enamel: Self.volt, shape: .coin, state: .earned(.three), size: .hero)
                .frame(maxWidth: .infinity)

            header("Tiers")
            HStack(spacing: NoopSpace.xs) {
                ForEach(NoopMedal.Tier.allCases, id: \.self) { tier in
                    VStack(spacing: NoopSpace.xxs) {
                        NoopMedal(title: "Full Nights", symbol: "moon.fill", enamel: Self.rest, shape: .seal, state: .earned(tier), size: .grid,
                                  artKey: "full-nights.\(tier.rawValue)")
                            .scaleEffect(0.68).frame(width: 66, height: 66)
                        Text(verbatim: tier.name).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(copy)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            header("Shapes")
            grid(Self.shapes)

            header("Locked")
            grid(Self.locked)

            header("Chips")
            HStack(spacing: NoopSpace.s) {
                ForEach(NoopMedal.Tier.allCases, id: \.self) { tier in
                    NoopMedal(title: "Iron Diary", symbol: "dumbbell.fill", enamel: Self.volt, shape: .coin, state: .earned(tier), size: .chip,
                              artKey: "iron-diary.\(tier.rawValue)")
                }
                NoopMedal(title: "Long Road", symbol: "road.lanes", enamel: Self.volt, shape: .coin, state: .locked(done: 21, target: 30), size: .chip)
            }
        }
    }

    private func grid(_ samples: [Sample]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NoopSpace.cardGap), count: 3), spacing: NoopSpace.cardGap) {
            ForEach(samples) { sample in
                VStack(spacing: NoopSpace.xs) {
                    NoopMedal(title: sample.id, symbol: sample.symbol, enamel: sample.enamel, shape: sample.shape, state: sample.state)
                    Text(verbatim: sample.state == .hidden ? "?" : sample.id)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if case let .locked(done, target) = sample.state {
                        Text(verbatim: "\(done) / \(target)")
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(copy).monospacedDigit()
                    }
                }
                .padding(.vertical, NoopSpace.s)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).fill(ink.opacity(0.05)))
            }
        }
    }

    // MARK: Streaks

    /// The wear streak's rungs, for the samples.
    private static let ladder = [0, 3, 7, 14, 20, 30, 50, 75, 100, 150, 200, 250, 300, 365]

    /// A count on a rung shows the ring full (its rung is the next one), so a +1 onto a rung fills rather than empties.
    private static func rungs(_ count: Int) -> (last: Int, next: Int) {
        let last = ladder.last { $0 < count } ?? 0
        return (last, ladder.first { $0 >= max(1, count) } ?? last + 365)
    }

    private func ring(_ count: Int, atRisk: Double? = nil, skin: NoopFlameSkin = .ember, size: NoopStreakRing.Size = .card) -> some View {
        let r = Self.rungs(count)
        return NoopStreakRing(count: count, lastRung: r.last, nextRung: r.next, skin: skin, atRisk: atRisk, size: size)
    }

    private var streaks: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            header("Streak · 0, 1, 29, 30 at its rung, 23 at risk")
            HStack(spacing: NoopSpace.m) {
                ring(0)
                ring(1)
            }
            HStack(spacing: NoopSpace.m) {
                ring(29)
                // The moment's view: 30 reached, rolling in from 29.
                NoopStreakRing(count: 30, lastRung: 20, nextRung: 30, size: .card, rollingFrom: 29)
            }
            HStack(spacing: NoopSpace.m) {
                ring(23, atRisk: 0.75)
                ring(23, atRisk: 0.2)
            }

            header("Streak · hero, tap +1")
            ring(streak, size: .hero)
                .frame(maxWidth: .infinity)
            HStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "+1", variant: .secondary, size: .small) { streak += 1 }
                NoopActionButton(title: "Reset", variant: .secondary, size: .small) { streak = 6 }
            }

            header("Streak · small, flame skins")
            HStack(spacing: NoopSpace.s) {
                ForEach(["ember", "ocean", "jade", "gold", "aurora"], id: \.self) { id in
                    ring(12, skin: NoopFlameSkin.named(id), size: .small)
                }
            }

            header("Streak · three digits")
            HStack(spacing: NoopSpace.m) {
                ring(100, size: .small)
                ring(365, size: .small)
                ring(365)
            }
        }
    }

    // MARK: Chests

    private var chests: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            header("Chest badges")
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                ForEach(RewardChest.Tier.allCases, id: \.self) { tier in NoopChestBadge(tier: tier) }
            }
            header("Waiting dots and rings")
            HStack(spacing: NoopSpace.l) {
                ForEach(RewardChest.Tier.allCases, id: \.self) { tier in
                    VStack(spacing: NoopSpace.s) {
                        NoopChestRing(tier: tier, size: 40)
                        NoopChestDot(tier: tier)
                    }
                }
            }
        }
    }
}
#endif
