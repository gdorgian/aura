import Combine
import StrandDesign
import SwiftUI

// MARK: - No-provider gate and Off

/// Where any stray door to Svea lands while the AI companion is off.
struct NoopSveaOff: View {
    var navigation: NoopNavigation

    var body: some View {
        NoopSveaScrollScreen(bottomInset: 130) {
            VStack(spacing: 11) {
                Text("The AI companion is off.")
                    .font(NoopHTMLFont.outfit(27, weight: .light))
                    .tracking(-0.81)
                Text("Nothing in Aura talks to a model while it is off. Your numbers are still worked out on this phone.")
                    .font(NoopHTMLFont.sans(13.5))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
                Button("Open AI settings") { navigation.push(.settingsSvea) }
                    .buttonStyle(NoopSveaPrimaryButtonStyle())
                    .padding(.top, 18)
            }
            .padding(.horizontal, 22)
            .padding(.top, 150)
        }
    }
}

struct NoopSveaGate: View {
    var navigation: NoopNavigation
    @Environment(\.auraDayStore) private var dayStore
    private let facts: [(String, String, NoopSveaGlyphName)] = [
        ("A key stays yours", "billed to your account, revocable by you, stored in the keychain and left out of backups.", .key),
        ("It reads all your data", "you agreed to this when you turned it on. Sensitive journal topics have their own switch.", .lock),
        ("It can decline", "on a night with missing data it will say so rather than write a plausible paragraph.", .pause)
    ]

    /// What you could ask, in your own numbers where there are any.
    private var examples: some View {
        let recovery = dayStore?.record.rings.recovery.map { Int($0.rounded()) }
        let lines = [
            recovery.map { String(localized: "My recovery is \($0) today. Should I train?") } ?? String(localized: "Should I train today?"),
            "Am I getting fatter than last year?",
            "Build me a four-week running plan."
        ]
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(lines, id: \.self) { line in
                Text("\u{201C}\(line)\u{201D}")
                    .font(NoopHTMLFont.sans(13))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
    }

    var body: some View {
        NoopSveaScrollScreen(bottomInset: 130) {
            VStack(spacing: 0) {
                VStack(spacing: 20) {
                    NoopSveaBlobArtwork(diameter: 76)
                        .frame(width: 150, height: 150)
                    VStack(spacing: 11) {
                        Text("Choose who answers.")
                            .font(NoopHTMLFont.outfit(27, weight: .light))
                            .tracking(-0.81)
                            .multilineTextAlignment(.center)
                            .frame(minHeight: 32.4)
                        Text("Every other number in this app is worked out on your phone. The coach needs a model: a company's, with your own key, or Apple's, on this iPhone. You choose.")
                            .font(NoopHTMLFont.sans(13.5))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .multilineTextAlignment(.center)
                            .noopSveaLineBox(fontSize: 13.5, ratio: 1.65)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 74)

                VStack(spacing: 10) {
                    examples
                    NoopSveaPlainCard(radius: 24, horizontalPadding: 16, topPadding: 6, bottomPadding: 6) {
                        VStack(spacing: 0) {
                            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                                HStack(alignment: .center, spacing: 12) {
                                    NoopSveaGlyph(name: fact.2, size: 19, color: Color(hex: 0xA9B4E0))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(fact.0)
                                            .font(NoopHTMLFont.sans(13))
                                            .foregroundStyle(NoopHTMLColor.ink)
                                        Text(fact.1)
                                            .font(NoopHTMLFont.sans(11.5))
                                            .foregroundStyle(Color(hex: 0x7F8A85))
                                            .noopSveaLineBox(fontSize: 11.5, ratio: 1.5)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(minHeight: 62)
                                .padding(.vertical, 13)
                                if index < facts.count - 1 {
                                    Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
                                }
                            }
                        }
                    }

                    Button("Choose a model") { navigation.push(.setup) }
                        .buttonStyle(NoopSveaPrimaryButtonStyle())
                    Button("See what it would be allowed to read") { navigation.push(.consent) }
                        .buttonStyle(NoopSveaSecondaryButtonStyle(height: 52, radius: 18, fontSize: 14))
                    Text("Without a provider the rest of the app is unchanged — sleep, strain, trends and your ages are all computed locally and none of them need this. The coach is the one thing you can leave switched off forever.")
                        .font(NoopHTMLFont.sans(11))
                        .foregroundStyle(NoopQuietInk())
                        .noopSveaLineBox(fontSize: 11, ratio: 1.6)
                        .padding(.horizontal, 2)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
            }
        }
    }
}
