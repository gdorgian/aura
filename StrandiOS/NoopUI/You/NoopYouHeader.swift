#if os(iOS)
import StrandAnalytics
import SwiftUI

/// The top of You: the photo and name (both open Your details), the level from every day worn, and body age, which
/// opens the one Your ages.
struct NoopYouHeader: View {
    let navigation: NoopNavigation
    let agesStore: NoopAgesStore

    var body: some View {
        NoopYouRow(spacing: NoopSpace.m) {
            Button { navigation.openProfile() } label: { NoopProfileAvatar(size: 84) }
                .buttonStyle(NoopHTMLPressStyle())
                // The name beside it opens the same.
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                NoopYouName { navigation.openProfile() }
                NoopYouLevel()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NoopYouAgeColumn(navigation: navigation, store: agesStore)
        }
    }
}

/// The name, and while the four facts are missing, what a tap adds.
private struct NoopYouName: View {
    let open: () -> Void
    @Environment(ProfileStore.self) private var profile
    @AppStorage("noop.energy.profileConfirmed") private var confirmed = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: NoopSpace.xs) {
                    Text(verbatim: profile.displayName
                         ?? (confirmed ? String(localized: "Your details") : String(localized: "Add your details")))
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(2).minimumScaleFactor(0.8)
                        .multilineTextAlignment(.leading)
                    NoopChevron()
                }
                if !confirmed, profile.displayName != nil {
                    Text("Add your details")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.aqua)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens your photo, name, date of birth and sex")
        .accessibilityAddTraits(.isHeader)
    }
}

/// "Level 8 · 284 days worn", how far the level is, and the days to the next one.
private struct NoopYouLevel: View {
    private let progress = NoopProgressStore.shared
    private static let bar = LinearGradient(colors: [Color(hex: 0x2F9BBF), Color(hex: 0x6FE0BD)], startPoint: .leading, endPoint: .trailing)

    var body: some View {
        let level = progress.level
        VStack(alignment: .leading, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: NoopSpace.xs) { name(level); Spacer(minLength: 0); worn(level) }
                VStack(alignment: .leading, spacing: 0) { name(level); worn(level) }
            }
            GeometryReader { geo in
                Capsule().fill(Color.white.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Self.bar)
                            .frame(width: level.done == 0 ? 0 : max(5, geo.size.width * CGFloat(level.done) / CGFloat(level.needed)))
                    }
            }
            .frame(height: 5)
            .noopAnimation(NoopMotion.swap, value: level)
            Text(level.daysToNext == 1 ? String(localized: "1 day to Level \(level.level + 1)")
                 : String(localized: "\(level.daysToNext) days to Level \(level.level + 1)"))
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ level: WearLevel) -> some View {
        Text("Level \(level.level)")
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            .monospacedDigit().lineLimit(1)
    }

    private func worn(_ level: WearLevel) -> some View {
        Text(level.days == 1 ? String(localized: "1 day worn") : String(localized: "\(level.days) days worn"))
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            .monospacedDigit().lineLimit(1)
    }
}

/// What the body-age column says.
enum NoopYouAge: Equatable {
    /// Under 18, or no birthday confirmed: no column.
    case hidden
    /// Too few nights so far: how many of how many.
    case learning(Int, of: Int)
    /// A week too thin for a reading.
    case missing
    case age(String)

    init(record: NoopAgesRecord, confirmed: Bool, age: Int) {
        if !confirmed || age < 18 { self = .hidden }
        else if let body = record.bodyAge { self = .age(AgesFormat.plain(body)) }
        else if record.loaded, record.calibrating { self = .learning(record.totalNights, of: VitalityEngine.calibrationNights) }
        else { self = .missing }
    }
}

private struct NoopYouAgeColumn: View {
    let navigation: NoopNavigation
    let store: NoopAgesStore
    @State private var sheet: NoopNavigation?
    @Environment(ProfileStore.self) private var profile
    @Environment(\.noopWindow) private var window
    @AppStorage("noop.energy.profileConfirmed") private var confirmed = false

    var body: some View {
        let shown = NoopYouAge(record: store.record, confirmed: confirmed, age: profile.age)
        if shown != .hidden {
            Button(action: open) {
                VStack(spacing: NoopSpace.xxs) {
                    figure(shown)
                    HStack(spacing: NoopSpace.xxs) {
                        Text("Body age").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .multilineTextAlignment(.center)
                            .lineLimit(2).minimumScaleFactor(0.8)
                        NoopChevron()
                    }
                }
                .frame(maxWidth: 92)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, NoopSpace.s)
                .overlay(alignment: .leading) { Rectangle().fill(NoopHTMLColor.border).frame(width: 0.5) }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Body age")
            .accessibilityValue(Text(verbatim: spoken(shown)))
            .accessibilityHint("Opens Your ages")
            .sheet(isPresented: Binding(get: { sheet != nil }, set: { if !$0 { sheet = nil } })) {
                if let sheet {
                    NoopAgesSheet(navigation: sheet, measured: store.record, close: { self.sheet = nil }, openBody: {
                        self.sheet = nil
                        navigation.push(.fitnessBody)
                    })
                    .noopSheet()
                }
            }
            .modifier(NoopClosesWhenHidden { if sheet != nil { sheet = nil } })
        }
    }

    @ViewBuilder private func figure(_ shown: NoopYouAge) -> some View {
        switch shown {
        case let .age(text):
            Text(verbatim: text).font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7)
        case let .learning(nights, of):
            VStack(spacing: 0) {
                Text("Learning").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text("\(nights) of \(of) nights").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                    .monospacedDigit().multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            }
        case .missing, .hidden:
            Text(verbatim: "—").font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium)).foregroundStyle(NoopQuietInk())
        }
    }

    private func spoken(_ shown: NoopYouAge) -> String {
        switch shown {
        case let .age(text): text
        case let .learning(nights, of): String(localized: "Learning") + ", " + String(localized: "\(nights) of \(of) nights")
        case .missing, .hidden: String(localized: "Not yet available")
        }
    }

    /// The one Your ages: its sheet over this page once there is an age, a page on a split window; and until there is
    /// one, the page that says what is still missing.
    private func open() {
        guard store.record.bodyAge != nil, !window.splits else { navigation.push(.ages); return }
        let own = NoopNavigation()
        own.reset(to: .ages)
        sheet = own
    }
}
#endif
