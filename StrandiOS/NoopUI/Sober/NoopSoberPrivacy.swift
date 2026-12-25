#if os(iOS)
import SwiftUI
import StrandFitness

/// Sober is private by default: its trophy stays out of share cards, the Year in Sport story and
/// Biscuit's lines until the wearer turns sharing on; Svea needs the sensitive-topics grant. Everything stays on the
/// phone either way.
enum SoberPrivacy {
    static let shareKey = "noop.sober.share"

    static var shared: Bool { UserDefaults.standard.bool(forKey: shareKey) }

    static func shows(_ t: Trophy) -> Bool { !t.isPrivate || shared }

    /// An award id ("clear-run.2"), or any other award, which always shows.
    static func shows(award id: String) -> Bool {
        ProgressRules.trophyTier(id).map { shows($0.trophy) } ?? true
    }
}

/// A discreet way to talk to someone: Find A Helpline's page for the phone's country, on the pack's topic where it has one
/// (free and confidential, 175+ countries), never a number written into Aura.
struct NoopSoberSupportLink: View {
    let pack: SoberPack
    var tint: Color = NoopHTMLColor.copy

    static func url(_ pack: SoberPack) -> URL { url(topic: pack.helpTopics.first) }
    /// The crisis lines, for a habit linked with suicide.
    static let crisisTopic = "suicidal-thoughts"

    static func url(topic: String?) -> URL {
        guard let region = Locale.current.region?.identifier.lowercased(), region.count == 2,
              let url = URL(string: "https://findahelpline.com/countries/\(region)" + (topic.map { "/topics/" + $0 } ?? "")) else {
            return URL(string: "https://findahelpline.com")!
        }
        return url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            link("Need support?", Self.url(pack))
            if pack.helpTopics.contains(Self.crisisTopic) { link("Thoughts of ending your life? Talk to someone now", Self.url(topic: Self.crisisTopic)) }
        }
    }

    private func link(_ title: String, _ url: URL) -> some View {
        Link(destination: url) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "hand.raised.fill").font(.system(size: 12, weight: .semibold))
                Text(title.noopLocalized).multilineTextAlignment(.leading)
            }
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
            .foregroundStyle(tint)
            .noopHitTarget()
        }
        .accessibilityHint("Opens a list of free, confidential helplines")
    }
}

/// Who sees Sober: the share switch, where Svea stands, and help. The page's foot, with no card of its own.
struct NoopSoberPrivacyFoot: View {
    let pack: SoberPack
    @AppStorage(SoberPrivacy.shareKey) private var shared = false

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.s) {
                Text("Show Sober in share cards and your year story")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: NoopSpace.xs)
                NoopSwitch(isOn: shared, label: "Show Sober in share cards and your year story") { shared.toggle() }
            }
            Text("Sober stays on this phone. Svea reads it only if you share sensitive journal topics with her.".noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
            NoopSoberSupportLink(pack: pack)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
