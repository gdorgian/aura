import SwiftUI
import UIKit

// MARK: - Guides (11 Dec 2026)
//
// The one list of what Aura teaches. Each lesson comes as one card a day on Today (`NoopLessonCard`); a tap opens
// its feature, and when the feature has a control on Today or in the tab bar, a guide lights it: the page dims,
// the control stays lit inside a bright rim, and one line says what it does. A tap anywhere ends it. Nothing here
// shows by itself. Settings › About › Guides lists every lesson and opens any of them again.

enum NoopGuide: String, CaseIterable, Identifiable {
    case plus
    case day
    case cards
    case hold
    case slideTabs = "slide-tabs"
    case battery
    case fourthTab = "fourth-tab"
    case scanFood = "scan-food"
    case foodMemory = "food-memory"

    var id: String { rawValue }

    /// The control is on Today's own page; the others sit in the tab bar or in the + sheet.
    var onToday: Bool { self == .day || self == .cards || self == .hold || self == .battery }

    /// A guide can light its control. The food lessons lead into the + sheet, which the guide's dim cannot cover.
    var lights: Bool { self != .scanFood && self != .foodMemory }

    var title: String {
        switch self {
        case .plus: String(localized: "The + button")
        case .day: String(localized: "Any day")
        case .cards: String(localized: "Today's cards")
        case .hold: String(localized: "Make Today yours")
        case .slideTabs: String(localized: "Slide between tabs")
        case .battery: String(localized: "Strap battery")
        case .fourthTab: String(localized: "Your fourth tab")
        case .scanFood: String(localized: "Scan your food")
        case .foodMemory: String(localized: "Foods Aura remembers")
        }
    }

    /// The one line the card and the guide say.
    var line: String {
        switch self {
        case .plus: String(localized: "Tap + to log a workout, food, water or anything else.")
        case .day: String(localized: "Tap the date to look back at any day. Every card follows.")
        case .cards: String(localized: "Your day's cards come here. Tap one to open it, or swipe it away.")
        case .hold: String(localized: "Hold any tile to move it, remove it or add others.")
        case .slideTabs: String(localized: "Press the tab bar and slide your finger along it to move between pages.")
        case .battery: String(localized: "Your battery. Tap it to see your devices, streak and chests.")
        case .fourthTab: String(localized: "This tab is yours. Choose what it shows in Settings › Look and feel.")
        case .scanFood: String(localized: "Tap the camera in the + sheet to scan a barcode or a nutrition label.")
        case .foodMemory: String(localized: "Foods the AI works out are kept. Type them again and they log at once, with no AI.")
        }
    }

    var symbol: String {
        switch self {
        case .plus: "plus.circle.fill"
        case .day: "calendar"
        case .cards: "rectangle.stack.fill"
        case .hold: "hand.tap.fill"
        case .slideTabs: "hand.draw.fill"
        case .battery: "battery.75percent"
        case .fourthTab: "square.grid.2x2.fill"
        case .scanFood: "camera.viewfinder"
        case .foodMemory: "sparkles"
        }
    }

    /// Worth a card for this wearer: no strap lesson without a strap, no food lesson with food tracking off.
    @MainActor var wanted: Bool {
        switch self {
        case .battery: UserDefaults.standard.string(forKey: BLEManager.lastConnectedPeripheralKey) != nil
        case .scanFood: NoopFood.on
        case .foodMemory: NoopFood.on && FoodAI.canAsk
        default: true
        }
    }
}

/// The guide on screen, and where its control is. Only the targets and the guide layer read it.
@MainActor
@Observable
final class NoopGuideCenter {
    static let shared = NoopGuideCenter()

    /// The guide asked for; its control reports where it is once it is laid out.
    private(set) var showing: NoopGuide?
    /// The control's frame on screen; nil until it reported. The guide draws only with it.
    private(set) var frame: CGRect?

    /// The lessons seen, in the bookkeeping store; `--noop-auto-guides` puts it back as it was after its pictures.
    static let seenKey = "noop.guides.seen"
    /// No view reads it: kept out of the standard store, whose every write redraws the `@AppStorage` views.
    static let store = UserDefaults.bookkeeping(moving: [seenKey])
    static var seen: Set<String> { Set(store.stringArray(forKey: seenKey) ?? []) }

    static func markSeen(_ guide: NoopGuide) {
        let seen = Self.seen
        guard !seen.contains(guide.rawValue) else { return }
        store.set(Array(seen.union([guide.rawValue])).sorted(), forKey: seenKey)
    }

    /// Once, at the first launch of a build without the old tips: for anyone who ran a build with them (their store
    /// is there), the three tips that could show count as seen, and the store goes. The camera tip never had its
    /// sign, so it never showed.
    static func moveOldTips() {
        let movedKey = "noop.guides.tipsMoved"
        guard !store.bool(forKey: movedKey) else { return }
        store.set(true, forKey: movedKey)
        UserDefaults.standard.removeIfPresent(forKey: "noop.tips.resetNextLaunch")
        guard let tips = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(".tipkit"), FileManager.default.fileExists(atPath: tips.path) else { return }
        store.set(Array(seen.union([NoopGuide.slideTabs, .day, .foodMemory].map(\.rawValue))).sorted(), forKey: seenKey)
        try? FileManager.default.removeItem(at: tips)
    }

    /// Opens a lesson's feature, from its card on Today or from Settings › Guides: the + sheet, or Today with the
    /// lesson's control lit.
    func open(_ guide: NoopGuide, navigation: NoopNavigation) {
        Self.markSeen(guide)
        guard guide.lights else {
            navigation.plus()
            return
        }
        navigation.select(tab: .today)
        Task {
            // A card that was tapped leaves the stack 0.6 s later; a control in Today's header comes into view.
            try? await Task.sleep(for: .seconds(0.3))
            if guide.onToday { NotificationCenter.default.post(name: NoopNavigation.tabTappedAgain, object: nil) }
            try? await Task.sleep(for: .seconds(0.45))
            show(guide)
        }
    }

    private func show(_ guide: NoopGuide) {
        frame = nil
        showing = guide
        // A control that never came (Biscuit in the +'s place) must not light up later by surprise.
        Task {
            try? await Task.sleep(for: .seconds(2))
            if showing == guide, frame == nil { showing = nil }
        }
    }

    /// The control's place; the first report draws the guide.
    func found(_ guide: NoopGuide, at rect: CGRect) {
        guard showing == guide, rect.width > 0, rect.height > 0 else { return }
        guard frame == nil else {
            if frame != rect { frame = rect }
            return
        }
        noopWithAnimation(NoopMotion.fade) { frame = rect }
        UIAccessibility.post(notification: .screenChanged, argument: guide.line)
    }

    func dismiss() {
        noopWithAnimation(NoopMotion.fade) {
            showing = nil
            frame = nil
        }
    }

    /// Aura went to the background: the guide ends.
    func appLeft() {
        if frame != nil { dismiss() } else { showing = nil }
    }
}

/// Marks a control as a guide's target. It measures nothing until its guide is the one asked for.
private struct NoopGuideTarget: ViewModifier {
    let guide: NoopGuide
    let on: Bool
    private let center = NoopGuideCenter.shared

    func body(content: Content) -> some View {
        content.background {
            if on && center.showing == guide {
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { center.found(guide, at: $0) }
            }
        }
    }
}

extension View {
    /// `on`: this is the guide's control (one tab of four). `ready` is no longer read: a guide comes only when
    /// asked for, so it shows its control in every state.
    func noopGuideTarget(_ guide: NoopGuide, on: Bool = true, ready: Bool = true) -> some View {
        modifier(NoopGuideTarget(guide: guide, on: on))
    }
}

/// Puts the guide over the shell and ends it when Aura leaves. Read here, not in the shell's body.
struct NoopGuidePresenter: ViewModifier {
    var navigation: NoopNavigation
    private let center = NoopGuideCenter.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .overlay { NoopGuideLayer(center: center) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { center.appLeft() }
            }
            // `--noop-guide <id>`: that lesson opened at once, for pictures of it.
            .task {
                let arguments = CommandLine.arguments
                guard let flag = arguments.firstIndex(of: "--noop-guide"), arguments.indices.contains(flag + 1),
                      let guide = NoopGuide(rawValue: arguments[flag + 1]) else { return }
                center.open(guide, navigation: navigation)
            }
    }
}

/// The dim, the rim round the control and the line, drawn once the control reported where it is.
private struct NoopGuideLayer: View {
    let center: NoopGuideCenter

    var body: some View {
        if let guide = center.showing, let frame = center.frame {
            GeometryReader { proxy in
                let origin = proxy.frame(in: .global).origin
                let hole = frame.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -NoopSpace.xs, dy: -NoopSpace.xs)
                let radius = min(hole.height / 2, NoopRadius.card + NoopSpace.xs)
                let below = hole.midY < proxy.size.height / 2
                ZStack(alignment: .topLeading) {
                    NoopGuideDim(hole: hole, radius: radius)
                        .fill(NoopHTMLColor.canvas.opacity(0.72), style: FillStyle(eoFill: true))
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.8), Color.white.opacity(0.3)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
                        .frame(width: hole.width, height: hole.height)
                        .offset(x: hole.minX, y: hole.minY)
                    Text(guide.line)
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, NoopSpace.m)
                        .padding(.vertical, NoopSpace.s)
                        .noopPopupGlass(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                        .padding(.horizontal, NoopSpace.gutter)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: below ? .top : .bottom)
                        .padding(below ? Edge.Set.top : Edge.Set.bottom,
                                 max(0, below ? hole.maxY + NoopSpace.m : proxy.size.height - hole.minY + NoopSpace.m))
                }
            }
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { center.dismiss() }
            .transition(.opacity)
            // VoiceOver reads the line as one modal element; a double-tap or the escape gesture ends it.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(guide.line)
            .accessibilityHint(Text("Double-tap to close."))
            .accessibilityAddTraits(.isModal)
            .accessibilityAction { center.dismiss() }
            .accessibilityAction(.escape) { center.dismiss() }
        }
    }
}

/// The whole screen with the control's place cut out.
private struct NoopGuideDim: Shape {
    let hole: CGRect
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: hole, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return path
    }
}

/// One row of Settings › About › Guides: its symbol, its name and what it says.
private struct NoopGuideRow: View {
    let guide: NoopGuide

    var body: some View {
        HStack(alignment: .top, spacing: NoopSpace.s) {
            Image(systemName: guide.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.blueLight)
                .frame(width: 36, height: 36)
                .background(NoopHTMLColor.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(guide.title)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(guide.line)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(NoopSpace.cardPadding)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }
}

/// Settings › About › Guides: every lesson, each opened again with a tap.
struct NoopGuidesSheet: View {
    /// Closes Settings and opens the lesson's feature.
    let show: (NoopGuide) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                ForEach(NoopGuide.allCases) { guide in
                    Button { show(guide) } label: { NoopGuideRow(guide: guide) }
                        .buttonStyle(NoopHTMLPressStyle())
                        .accessibilityHint(guide.lights ? Text("Shows it on your screen.") : Text("Opens it."))
                }
                Text("A guide shows the real control on your own screen. Tap anywhere to close it.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .padding(.top, NoopSpace.xs)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Guides") { dismiss() } }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }
}
