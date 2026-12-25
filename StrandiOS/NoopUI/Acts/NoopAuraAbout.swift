#if os(iOS)
import Biscuit
import SafariServices
import SwiftUI
import UIKit

/// Where Noop Aura lives outside the app: who makes it, where its people talk, and Get a Coffee.
enum NoopAuraLinks {
    static let maker = "Busy K"
    static let x = URL(string: "https://x.com/Busy__K")!
    static let discord = URL(string: "https://discord.com/servers/noop-community-1523991899336216696")!
    static let issues = URL(string: "https://github.com/gdorgian/aura/issues")!
    static let releases = URL(string: "https://github.com/gdorgian/aura/releases/latest")!

    /// One drink on the Get a Coffee menu. A drink without a `url` shows, but takes no payment yet.
    struct Drink: Identifiable, Hashable {
        let id: String
        let name: String
        let price: String
        /// Its picture in the asset catalog.
        let art: String
        let url: URL?

        /// The price in the app language's currency style: "$3" in English, "3 $" in German.
        var shownPrice: String {
            let amount = Double(price.trimmingCharacters(in: CharacterSet(charactersIn: "$+"))) ?? 0
            return NoopSupportCopy.dollars(amount) + (price.hasSuffix("+") ? "+" : "")
        }
    }

    static let drinks: [Drink] = [
        Drink(id: "black", name: "Black Coffee", price: "$3", art: "CafeBlackCoffee", url: URL(string: "https://buy.stripe.com/bJeeVeaH91wwbJh0gt14400")),
        Drink(id: "cappuccino", name: "Cappuccino", price: "$5", art: "CafeCappuccino", url: URL(string: "https://buy.stripe.com/bJe8wQ7uXdfe6oXgfr14401")),
        Drink(id: "double", name: "Double Cappuccino", price: "$8", art: "CafeDoubleCappuccino", url: URL(string: "https://buy.stripe.com/8x27sMdTl0ssfZx9R314402")),
        Drink(id: "matcha", name: "Matcha, Extra Large, Hand-Whisked by Monks", price: "$20", art: "CafeMatcha", url: URL(string: "https://buy.stripe.com/5kQaEY7uXfnm00zaV714403")),
        Drink(id: "cafe", name: "The Whole Café. Everyone’s Drinks Are On You.", price: "$50", art: "CafeWholeCafe", url: URL(string: "https://buy.stripe.com/28E3cwbLdfnmbJhd3f14404")),
        Drink(id: "surprise", name: "Surprise me", price: "$3+", art: "CafeSurprise", url: URL(string: "https://buy.stripe.com/4gMeVe7uX3EEdRp8MZ14405"))
    ]

    /// A wallet to pay into directly. The crypto section stays hidden while this is empty.
    struct CryptoWallet: Identifiable {
        let name: String
        let network: String
        let address: String
        var id: String { address }
    }

    static let cryptoWallets: [CryptoWallet] = [
        CryptoWallet(name: "USDC on Base", network: "0x476ebd8eb07725d3cbcec28273b7d27451347786",
                     address: "0x476ebd8eb07725d3cbcec28273b7d27451347786")
    ]
}

/// The top of About: the icon the wearer chose, the version, and who makes it.
struct NoopAboutHeader: View {
    var body: some View {
        HStack(spacing: NoopSpace.m) {
            NoopAppIconArtwork(choice: .current)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5))
                .accessibilityHidden(true)
            Text("Aura \(Self.version)")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
}

/// The terms the wearer accepted, to read again at any time.
struct NoopTermsReader: View {
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if let doc = TermsDocument.bundled {
                    if !doc.preamble.isEmpty { blocks(doc.preamble) }
                    ForEach(doc.sections) { section in
                        VStack(alignment: .leading, spacing: NoopSpace.xs) {
                            Text(section.number.map { "\($0). \(section.heading)" } ?? section.heading)
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .accessibilityAddTraits(.isHeader)
                            blocks(section.body)
                        }
                    }
                    if !doc.closing.isEmpty { blocks(doc.closing) }
                } else {
                    Text("The terms could not be read from this build.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        // The shared pinned header: the close button floated over the text as it scrolled, and the long Russian
        // title broke mid-word beside the version (17 Dec 2026).
        .noopSheetHeader {
            NoopSheetHeader(title: "Terms & Privacy", close: close) {
                if let v = TermsDocument.bundled?.version {
                    Text("v\(v)").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
        }
    }

    private func blocks(_ markdown: String) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            ForEach(Array(TermsGateView.legalBlocks(markdown).enumerated()), id: \.offset) { _, block in
                Text((try? AttributedString(markdown: block)) ?? AttributedString(block))
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Settings' way into Get a Coffee:
/// a lamp-lit card with the café's own drinks taking turns on the right, a note from the maker on the left.
struct NoopCoffeeCard: View {
    let open: () -> Void
    /// Settings shows the Roadmap inside the same card, as what the coffee pays for.
    var roadmap: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0

    private static let tone = NoopHTMLColor.warm

    var body: some View {
        let drinks = NoopAuraLinks.drinks
        let lowest = drinks.first?.shownPrice ?? NoopSupportCopy.dollars(3)
        VStack(spacing: 0) {
        Button(action: open) {
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Support the development")
                        .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                        .tracking(-0.3)
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Free forever. No ads, no account. Your coffee builds what comes next.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Image(systemName: "cup.and.saucer.fill").font(.system(size: 12, weight: .semibold))
                        // Two lines before the price is cut off ("Энергия для следующего…", Duo review 17 Dec 2026).
                        Text("Fuel what\u{2019}s next · \(lowest)").lineLimit(2).minimumScaleFactor(0.8)
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    }
                    .foregroundStyle(Color(hex: 0x2B1A05))
                    .padding(.horizontal, 13)
                    .padding(.vertical, NoopSpace.xxs)
                    .frame(minHeight: 32)
                    .background(Self.tone, in: Capsule())
                    .padding(.top, 8)
                }
                Spacer(minLength: 0)
                ZStack {
                    // The lamp's pool of light the cup sits in.
                    RadialGradient(colors: [Self.tone.opacity(0.3), .clear], center: .center, startRadius: 2, endRadius: 54)
                    ForEach(Array(drinks.enumerated()), id: \.element.id) { index, drink in
                        Image(drink.art)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 112, height: 112)
                            // The picture's black studio background drops away into the card.
                            .blendMode(.lighten)
                            .opacity(index == shown ? 1 : 0)
                            .scaleEffect(index == shown ? 1 : 0.94)
                    }
                }
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            }
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("Get a Coffee")
        .accessibilityHint("Buy the maker a coffee, from \(lowest). Aura stays free either way.")
        if let roadmap {
            Rectangle().fill(Self.tone.opacity(0.18)).frame(height: 0.5).padding(.leading, 18)
            Button(action: { NoopHaptics.play(.tick); roadmap() }) {
                HStack(spacing: 12) {
                    NoopSettingsGlyph.later.drawn(size: 22)
                        .foregroundStyle(Self.tone)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Roadmap")
                            .font(NoopHTMLFont.sans(NoopType.body, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text("See what your coffee builds")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopQuietInk())
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
        }
        .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(hex: 0x15110C))
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(LinearGradient(colors: [Self.tone.opacity(0.05), Self.tone.opacity(0.16)],
                                             startPoint: .leading, endPoint: .trailing))
                }
            }
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Self.tone.opacity(0.22), lineWidth: 0.5))
        // The drinks take turns while the card is on screen; Reduce Motion keeps the cappuccino.
        .task {
            guard !reduceMotion, drinks.count > 1 else { shown = min(1, drinks.count - 1); return }
            shown = 1
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3.2))
                guard !Task.isCancelled else { return }
                withAnimation(.smooth(duration: 0.6)) { shown = (shown + 1) % drinks.count }
            }
        }
    }
}

/// Get a Coffee: a note from the maker, a lamp-lit counter with Biscuit behind it, and the drinks as cards.
/// A drink slides onto the counter, Biscuit reacts in its own way, then the payment page opens.
struct NoopGetCoffeeSheet: View {
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var biscuit = BiscuitController(mood: .happy)
    /// The payment page, opened over the café so closing it lands back with Biscuit.
    @State private var paying: PaymentPage?
    @State private var order: Order?
    @State private var cupArrived = false
    @State private var served = 0
    @State private var burst: Burst?
    @State private var jitter = 0
    @State private var copiedWallet: String?
    @State private var visibleHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var drawnSceneHeight: CGFloat = 0

    private struct PaymentPage: Identifiable {
        let url: URL
        var id: URL { url }
    }

    /// How Biscuit takes each drink: a mood, a move, and what floats up (or rains down) around it.
    private struct Reaction: Equatable {
        let mood: BiscuitMood
        let move: BiscuitAnimation
        var coat: BiscuitColor? = nil
        let particle: String
        let count: Int
        var falls = false
        var jitters = false
    }

    private struct Burst: Equatable {
        let id: Int
        let reaction: Reaction
    }

    private static func reaction(to drink: NoopAuraLinks.Drink) -> Reaction {
        switch drink.id {
        case "black": Reaction(mood: .surprised, move: .startle, particle: "exclamationmark", count: 1)
        case "cappuccino": Reaction(mood: .affectionate, move: .tap, particle: "heart.fill", count: 3)
        case "double": Reaction(mood: .playful, move: .bounce, particle: "bolt.fill", count: 4, jitters: true)
        case "matcha": Reaction(mood: .calm, move: .sigh, coat: NoopCafeColor.matchaCoat, particle: "leaf.fill", count: 3)
        case "cafe": Reaction(mood: .radiant, move: .celebrate, particle: "cup.and.saucer.fill", count: 7, falls: true)
        default: Reaction(mood: .curious, move: .think, particle: "questionmark", count: 2)
        }
    }

    /// Each tap is its own order, so tapping the same drink twice serves it twice.
    private struct Order: Equatable {
        let drink: NoopAuraLinks.Drink
        let number: Int
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                note
                counter
                menu
                if !NoopAuraLinks.cryptoWallets.isEmpty { crypto }
                Text(NoopAuraLinks.drinks.contains { $0.url != nil }
                     ? String(localized: "Aura is free, and every feature stays free. This is only ever a thank-you.")
                     : String(localized: "The café opens soon. Thank you for wanting to."))
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xs)
            // The page fills the sheet exactly: the counter takes whatever height is left over, and
            // only a screen too short for it all scrolls.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { visibleHeight = $0 }
        .noopSheetHeader {
            NoopSheetHeader(title: "Get a Coffee", close: close)
        }
        .sensoryFeedback(.success, trigger: served)
        .task(id: order?.number) { await serve() }
        .sheet(item: $paying) { page in
            NoopPaymentBrowser(url: page.url).ignoresSafeArea().noopSheetPane()
        }
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("We’re not in the same room, but if we were in a coffee shop and I handed you this app for free, I bet you’d offer to buy me a coffee.")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.copy)
            Text("Well, now you can.")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            Text("— \(NoopAuraLinks.maker)")
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopQuietInk())
        }
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 2)
    }

    /// The counter: a pendant lamp, Biscuit standing behind, and the drink set down in front of it.
    private var counter: some View {
        let biscuitOn = NoopAISwitches.biscuitOn
        return ZStack(alignment: .bottom) {
            RadialGradient(colors: [NoopHTMLColor.warm.opacity(0.2), .clear], center: .top, startRadius: 4, endRadius: 190)
            lamp.frame(maxHeight: .infinity, alignment: .top)
            if biscuitOn {
                BiscuitView(controller: biscuit)
                    .frame(width: 92, height: 92)
                    .biscuitReactions(biscuit)
                    .keyframeAnimator(initialValue: CGFloat(0), trigger: jitter) { content, x in
                        content.offset(x: x)
                    } keyframes: { _ in
                        KeyframeTrack {
                            LinearKeyframe(5, duration: 0.05)
                            LinearKeyframe(-5, duration: 0.07)
                            LinearKeyframe(4, duration: 0.07)
                            LinearKeyframe(-4, duration: 0.07)
                            LinearKeyframe(2, duration: 0.07)
                            LinearKeyframe(0, duration: 0.06)
                        }
                    }
                    .offset(y: -Self.counterHeight + 22)
            }
            slab
            if let order {
                Image(order.drink.art)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 76, height: 76)
                    // The picture's black studio background drops away against the lit wall.
                    .blendMode(.lighten)
                    .offset(x: drinkX(biscuitOn), y: -Self.counterHeight + 24)
                    .opacity(cupArrived ? 1 : 0)
                    .accessibilityHidden(true)
            }
            if let burst {
                NoopCafeBurst(symbol: burst.reaction.particle, count: burst.reaction.count, falls: burst.reaction.falls,
                              tint: burst.reaction.coat == nil ? NoopHTMLColor.warm : NoopCafeColor.leaf)
                    .offset(y: burst.reaction.falls ? -Self.counterHeight + 4 : -Self.counterHeight - 80)
                    .id(burst.id)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: sceneHeight)
        .background(NoopCafeColor.wall)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { drawnSceneHeight = $0 }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private static let counterHeight: CGFloat = 36

    /// The scene's height: at least 158, plus whatever the sheet has left over, up to 340.
    private var sceneHeight: CGFloat {
        guard visibleHeight > 0, contentHeight > 0, drawnSceneHeight > 0 else { return 158 }
        let others = contentHeight - drawnSceneHeight
        return min(340, max(158, visibleHeight - others))
    }

    private var lamp: some View {
        VStack(spacing: 0) {
            Rectangle().fill(NoopHTMLColor.faint.opacity(0.4)).frame(width: 1, height: 12)
            UnevenRoundedRectangle(topLeadingRadius: 16, topTrailingRadius: 16, style: .continuous)
                .fill(NoopCafeColor.lampShade)
                .frame(width: 38, height: 15)
            Capsule().fill(NoopHTMLColor.warm).frame(width: 16, height: 3)
                .shadow(color: NoopHTMLColor.warm, radius: 6)
        }
        .accessibilityHidden(true)
    }

    private var slab: some View {
        VStack(spacing: 0) {
            Rectangle().fill(NoopHTMLColor.warm.opacity(0.45)).frame(height: 1)
            Rectangle().fill(NoopCafeColor.counterTop).frame(height: 7)
            Rectangle().fill(LinearGradient(colors: [NoopCafeColor.counterFront, NoopCafeColor.counterShadow], startPoint: .top, endPoint: .bottom))
        }
        .frame(height: Self.counterHeight)
        .accessibilityHidden(true)
    }

    private func drinkX(_ biscuitOn: Bool) -> CGFloat {
        let rest: CGFloat = biscuitOn ? -78 : 0
        return cupArrived || reduceMotion ? rest : -280
    }

    /// The drinks as cards, picture first, swiped sideways.
    private var menu: some View {
        ScrollView(.horizontal) {
            HStack(spacing: NoopSpace.s) {
                ForEach(NoopAuraLinks.drinks) { drink in
                    Button {
                        order = Order(drink: drink, number: (order?.number ?? 0) + 1)
                    } label: {
                        card(drink)
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(drink.name), \(drink.shownPrice)")
                    .accessibilityAddTraits(.isButton)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, NoopSpace.l)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .padding(.horizontal, -NoopSpace.l)
    }

    private func card(_ drink: NoopAuraLinks.Drink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(drink.art)
                .resizable()
                .scaledToFill()
                .frame(width: 112, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(drink.name.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.ink)
                .multilineTextAlignment(.leading)
                .lineLimit(3, reservesSpace: true)
            Text(drink.shownPrice)
                .font(NoopHTMLFont.outfit(NoopType.body, weight: .regular)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.warm)
        }
        .padding(8)
        .frame(width: 128, alignment: .leading)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(order?.drink == drink ? NoopHTMLColor.warm.opacity(0.6) : NoopHTMLColor.border, lineWidth: 1)
        }
    }

    private var crypto: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Donate with crypto").padding(.horizontal, 2)
            NoopHTMLCard(radius: 22, padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(NoopAuraLinks.cryptoWallets.enumerated()), id: \.element.id) { index, wallet in
                        if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                        Button {
                            UIPasteboard.general.string = wallet.address
                            copiedWallet = wallet.id
                        } label: {
                            HStack(spacing: 13) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(wallet.name.noopLocalized)
                                        .font(NoopHTMLFont.sans(NoopType.footnote))
                                        .foregroundStyle(NoopHTMLColor.ink)
                                    Text(wallet.network.noopLocalized)
                                        .font(NoopHTMLFont.sans(NoopType.caption))
                                        .foregroundStyle(NoopHTMLColor.copy)
                                }
                                Spacer(minLength: 8)
                                Text(copiedWallet == wallet.id ? "Copied" : "Copy address")
                                    .font(NoopHTMLFont.sans(NoopType.caption))
                                    .foregroundStyle(NoopHTMLColor.warm)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    /// Serves the order, lets Biscuit react, then opens its payment page. A newer tap or closing the sheet
    /// cancels this.
    private func serve() async {
        guard let order else { return }
        let reaction = Self.reaction(to: order.drink)
        cupArrived = false
        burst = nil
        biscuit.mood = .happy
        biscuit.bodyColor = .resting
        try? await Task.sleep(for: .milliseconds(30))
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? NoopMotion.arrive : .spring(duration: 0.5, bounce: 0.12)) { cupArrived = true }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 200 : 450))
        guard !Task.isCancelled else { return }
        served += 1
        biscuit.mood = reaction.mood
        if let coat = reaction.coat { biscuit.bodyColor = coat }
        biscuit.play(reaction.move)
        if !reduceMotion {
            burst = Burst(id: order.number, reaction: reaction)
            if reaction.jitters { jitter += 1 }
        }
        try? await Task.sleep(for: .milliseconds(1400))
        guard !Task.isCancelled, let url = order.drink.url else { return }
        paying = PaymentPage(url: url)
    }
}

/// The café's own colours: a warm wall under the lamp and a dark wooden counter.
private enum NoopCafeColor {
    static let wall = Color(hex: 0x100D0B)
    static let lampShade = Color(hex: 0x2B241F)
    static let counterTop = Color(hex: 0x4A3626)
    static let counterFront = Color(hex: 0x2A1E15)
    static let counterShadow = Color(hex: 0x15100C)
    static let leaf = Color(hex: 0x8DB660)
    static let matchaCoat = BiscuitColor(hex: 0x5E9440)
}

/// What a drink sets off: hearts, leaves or sparks float up from Biscuit and fade, or cups rain onto the counter
/// and stay.
private struct NoopCafeBurst: View {
    let symbol: String
    let count: Int
    let falls: Bool
    let tint: Color
    @State private var going = false

    var body: some View {
        ZStack {
            ForEach(0..<count, id: \.self) { i in
                let spread = CGFloat(i) - CGFloat(count - 1) / 2
                Image(systemName: symbol)
                    .font(.system(size: falls ? 17 : 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .offset(x: spread * (falls ? 36 : 24) + (i.isMultiple(of: 2) ? 0 : 6),
                            y: falls ? (going ? 0 : -170) : (going ? -64 : 0))
                    .opacity(falls ? (going ? 1 : 0) : (going ? 0 : 1))
                    .animation(.easeOut(duration: falls ? 0.6 : 1.3).delay(Double(i) * 0.07), value: going)
            }
        }
        .onAppear { going = true }
        .accessibilityHidden(true)
    }
}

/// Safari inside the app, so Apple Pay on the payment page shows its own sheet and the donor never leaves Aura.
struct NoopPaymentBrowser: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let browser = SFSafariViewController(url: url)
        browser.dismissButtonStyle = .close
        return browser
    }

    func updateUIViewController(_ browser: SFSafariViewController, context: Context) {}
}

/// Everyone Noop Aura is built on: the app it forks, the protocol work under it, and every person
/// whose code is in it. Each name opens their GitHub.
struct NoopThanksSheet: View {
    let close: () -> Void

    /// The work Aura stands on, first.
    static let foundations: [(handle: String, note: String)] = [
        ("ryanbr", String(localized: "made NOOP, the app Aura is built on")),
        ("DX23876", "the fork Aura grew from: coach, memory and goals"),
        ("johnmiddleton12", "decoded the WHOOP 4.0 protocol (my-whoop)"),
        ("b-nnett", "decoded the WHOOP 5.0 protocol (goose)"),
        ("DuarteSantos8", "Exercise data from openGym")
    ]

    /// The data Aura ships or reads, credited here and nowhere else in the app.
    static let dataSources: [String] = [
        String(localized: "Exercises: ExerciseDB via hasaneyldrm/exercises-dataset (MIT licence) and openGym."),
        String(localized: "Exercise stills and animations © Aliaksandr Makatserchyk / Gym visual."),
        String(localized: "Everyday foods: USDA FoodData Central."),
        String(localized: "European foods: BLS 4.0, Max Rubner-Institut (CC BY 4.0)."),
        String(localized: "Greek dishes: USDA FNDDS, UK CoFID and ANSES-CIQUAL."),
        String(localized: "Packaged foods: Open Food Facts (ODbL)."),
        String(localized: "Weather: Open-Meteo (CC BY 4.0)."),
    ]

    /// Code contributors to ryanbr/noop and DX23876/noop, most commits first. Regenerate with
    /// `gh api repos/ryanbr/noop/contributors --paginate --jq '.[].login'` (and the same for DX23876/noop);
    /// the maintainers above and the NoopApp account are listed once, at the top.
    static let contributors = [
        "kavemang", "pipiche38", "digitalerdude", "bhelm", "vishk23", "UtkuDenizAltiok", "evoveotech",
        "tanarchytan", "tigercraft4", "rodrigosa7", "Iskrata", "Zebsi235", "TheBoroer", "Quaii",
        "AlexSchmidt1999", "andigandhi", "kvnloo", "pagarsky", "fadkeprasad", "Trillient", "TAKEOFF69",
        "whisp0", "SpurgtBror", "jbergler", "paradix86", "matthiasthomas", "ayiskakov", "andremiliano",
        "ben-tsk", "moyasserr", "LPSebi", "akeschmidi", "jvascopf", "adrianlaureda", "dnesdan", "don86nl",
        "kiesstein", "liaolo", "longhoang2810", "maxkonoplin", "terry-zeng1134", "npapatheodorou",
        "MikaSchultes", "AveMonti", "Tartistbz", "Jordan2139", "Duzafizzl", "Dessalines39394", "dwehrmann",
        "Creanathan", "exzanimo", "adamstefanik", "horusbou"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopSectionLabel("Built on").padding(.horizontal, 2).padding(.top, NoopSpace.s)
                card(Self.foundations.map { ($0.handle, $0.note) })
                NoopSectionLabel("Data").padding(.horizontal, 2).padding(.top, NoopSpace.m)
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    ForEach(Self.dataSources, id: \.self) { line in
                        Text(line)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopQuietInk())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 2)
                NoopSectionLabel("Contributors").padding(.horizontal, 2).padding(.top, NoopSpace.m)
                card(Self.contributors.map { ($0, nil) })
                Text("And everyone who sent a strap log or filed a bug report: the fixes started with you.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                    .padding(.top, NoopSpace.xs)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "Thanks to", close: close)
        }
    }

    private func card(_ people: [(String, String?)]) -> some View {
        NoopHTMLCard(radius: 22, padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(people.enumerated()), id: \.element.0) { index, person in
                    if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                    Link(destination: URL(string: "https://github.com/\(person.0)")!) {
                        HStack(spacing: 13) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("@\(person.0)")
                                    .font(NoopHTMLFont.sans(NoopType.footnote))
                                    .foregroundStyle(NoopHTMLColor.ink)
                                if let note = person.1 {
                                    Text(note.noopLocalized)
                                        .font(NoopHTMLFont.sans(NoopType.caption))
                                        .foregroundStyle(NoopHTMLColor.copy)
                                }
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(NoopQuietInk())
                        }
                        .padding(.vertical, person.1 == nil ? 0 : NoopSpace.s)
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
            }
            .padding(.horizontal, 16)
        }
    }
}
#endif
