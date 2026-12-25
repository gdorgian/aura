import Observation
import SwiftUI
import StrandDesign
import Biscuit
import UIKit

// MARK: - Canonical HTML tokens

/// Native equivalents of the values used by the canonical eight HTML Acts.
/// Keep these fixed: appearance settings must not recolour this UI.
enum NoopHTMLColor {
    static let canvas = Color(hex: 0x0A0C0B)
    static let card = Color(hex: 0x141817)
    static let cardRaised = Color(hex: 0x171C1A)
    static let ink = Color(hex: 0xEDF1EF)
    static let inkSoft = Color(hex: 0xC6CEC9)
    /// Sub-lines and supporting copy. Lifted from #939C97 on 25 Oct 2026: beside a measured
    /// #C1C2C8 it read as dimmed-out rather than secondary.
    static let copy = Color(hex: 0xABB3AE)
    static let muted = Color(hex: 0x6C7570)
    /// Quiet ink, #7F8A85 (5.5:1 on canvas). Carries captions and every other former use of #57605C
    /// since design's 20 September contrast pass retired #57605C for type. The name is kept so the
    /// ~190 call sites did not churn; it no longer means "dimmer than quiet".
    static let faint = Color(hex: 0x7F8A85)
    /// #57605C, 3.0:1 — legal only for graphical marks the final HTML still draws in it: the row
    /// chevron's 1.5–1.6 pt stroke, Act 6's bullet dot and optional-input tick. Never type.
    static let chevronDim = Color(hex: 0x57605C)
    static let blue = Color(hex: 0x17A2E6)
    static let blueLight = Color(hex: 0x8FD3F5)
    static let blueInk = Color(hex: 0x04121A)
    static let night = Color(hex: 0x8B99D6)
    static let nightLight = Color(hex: 0x9AA7E0)
    /// Your bubbles in Svea's chat: a deep cut of her colour, white text on it.
    static let nightDeep = Color(hex: 0x5462BC)
    static let amber = Color(hex: 0xF0742C)
    static let warm = Color(hex: 0xF2B45C)
    static let warmInk = Color(hex: 0x1E1405)
    static let blush = Color(hex: 0xE08A9B)
    static let blushInk = Color(hex: 0x2A0E14)
    static let green = Color(hex: 0x2ECC80)
    /// Fitness's own character: an electric volt, the colour of effort rather than of a warning.
    static let volt = Color(hex: 0xD2F04A)
    /// Nutrition's own colour (9 Nov 2026): fresh aqua, clear of the status hues (green met, amber over, red
    /// past a limit) so a page tint never reads as a verdict.
    static let aqua = Color(hex: 0x3CD7C9)
    static let aquaInk = Color(hex: 0x04201D)
    static let voltInk = Color(hex: 0x161C05)
    static let red = Color(hex: 0xE66F62)
    static let gold = Color(hex: 0xD5AE62)
    /// Behind exercise stills and clips, which are drawn on white and multiplied by this grey so the art
    /// and its card read as one surface.
    static let paper = Color(hex: 0xDCDFDE)
    /// Trials only (a new reading on test, a study): never real data, so a test never reads as the wearer's
    /// numbers. Used through `noopTestCard()` and `NoopTestBadge`.
    static let test = Color(hex: 0xFFB224)
    static let testInk = Color(hex: 0x1F1400)
    static let border = Color.white.opacity(0.06)
    static let borderStrong = Color.white.opacity(0.09)
}

extension NoopHTMLColor {
    /// A Today card over the weather sky is see-through like the tiles and Detox: this
    /// glass in place of `card`, so whatever cards the wearer set up, the weather shows through every one.
    static let skyGlassTop = Color.white.opacity(0.075)
    static let skyGlass = Color.white.opacity(0.045)
    /// The colour a card fades into: the dark card, or the glass over the sky.
    static func card(sky: Bool) -> Color { sky ? skyGlass : card }
}

/// A card's plain fill: the dark card, or the sky glass when the weather sky is behind it.
struct NoopCardFill<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.noopSkyBehind) private var skyBehind
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopRecipe) private var recipe
    func body(content: Content) -> some View {
        content.background {
            if let glow {
                NoopGlowSurface(topic: glow)
            } else if let recipe {
                NoopKitSurface(recipe: recipe)
            } else if skyBehind {
                shape.fill(LinearGradient(colors: [NoopHTMLColor.skyGlassTop, NoopHTMLColor.skyGlass], startPoint: .top, endPoint: .bottom))
            } else {
                shape.fill(NoopHTMLColor.card)
            }
        }
        .noopKitOpen()
    }
}

extension View {
    func noopCardFill<S: Shape>(_ shape: S) -> some View { modifier(NoopCardFill(shape: shape)) }
}

/// Trends' character follows body age: green while body age sits at or under the calendar age, amber
/// once it is above. One value, read by the Trends cards, the ambient glow and the tab pill alike.
@MainActor
@Observable
final class NoopAgeTone {
    static let shared = NoopAgeTone()
    private(set) var older = false
    /// The body-age orb's colour position, so the page accent always matches the orb.
    private(set) var colorScore = 0.0

    func update(bodyAge: Double?, chronoAge: Double) {
        let next = bodyAge.map { chronoAge > 0 && $0 > chronoAge } ?? false
        if next != older { older = next }
        let difference = bodyAge.flatMap { chronoAge > 0 ? $0 - chronoAge : nil }
        let score = NoopAuraOrbModel.colorScore(yearsDifference: difference)
        if score != colorScore { colorScore = score }
    }

    var accent: Color { NoopAuraOrbModel.palette(colorScore).top }
    var accentLight: Color { NoopAuraOrbModel.palette(colorScore).bottom }
}

/// A native linear gradient whose angle follows CSS conventions exactly.
/// SwiftUI's `.topLeading` → `.bottomTrailing` shortcut is 135°, while the
/// canonical Noop featured surfaces consistently use `linear-gradient(158deg, …)`.
struct NoopCSSLinearGradient: View {
    let gradient: Gradient
    let degrees: Double

    init(colors: [Color], degrees: Double = 158) {
        self.gradient = Gradient(colors: colors)
        self.degrees = degrees
    }

    init(stops: [Gradient.Stop], degrees: Double = 158) {
        self.gradient = Gradient(stops: stops)
        self.degrees = degrees
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let height = max(1, proxy.size.height)
            let radians = degrees * .pi / 180
            let dx = CGFloat(sin(radians))
            let dy = CGFloat(-cos(radians))
            let halfLine = (width * abs(dx) + height * abs(dy)) / 2
            let start = UnitPoint(
                x: 0.5 - halfLine * dx / width,
                y: 0.5 - halfLine * dy / height
            )
            let end = UnitPoint(
                x: 0.5 + halfLine * dx / width,
                y: 0.5 + halfLine * dy / height
            )
            LinearGradient(gradient: gradient, startPoint: start, endPoint: end)
        }
    }
}

enum NoopHTMLFont {
    /// Text follows the iPhone's Text Size the way system text does: each design size grows with the
    /// text style nearest to it, so captions and titles keep their proportions. Hero numerals
    /// (34 pt and up) stay fixed, since they are already sized to their rings and cards; the app
    /// clamps the range and lets lines shrink before they truncate (see `StrandiOSApp`).
    static func outfit(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        scaled("Outfit", size).weight(weight)
    }

    /// Every sheet's title, in `NoopSheetHeader` and anywhere else a sheet names itself.
    static var sheetTitle: Font { outfit(22, weight: .semibold) }

    /// CSS `font-weight: 200` for the variable Outfit face.
    /// SwiftUI's `.thin` is weight 200; `.ultraLight` would incorrectly select 100.
    static func outfit200(_ size: CGFloat) -> Font {
        scaled("Outfit", size).weight(.thin)
    }

    /// Act 1's large numerals use CSS Outfit 200. Select the variable font's named
    /// ExtraLight instance directly so CoreText does not resolve it to Outfit Thin (100).
    static func act1Outfit200(_ size: CGFloat) -> Font {
        scaled("Outfit-Thin_ExtraLight", size)
    }

    /// Instrument Sans's Regular cut is lighter and narrower than SF's, and on the dark canvas it read
    /// as thin and unfinished next to Medium copy (25 Oct 2026), so Regular renders as Medium.
    /// Every other weight is as asked.
    static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        scaled("Instrument Sans", size).weight(weight == .regular ? .medium : weight)
    }

    static func serif(_ size: CGFloat, italic: Bool = false) -> Font {
        scaled(italic ? "Instrument Serif Italic" : "Instrument Serif", size)
    }

    private static func scaled(_ name: String, _ size: CGFloat) -> Font {
        guard let style = textStyle(for: size) else { return .custom(name, fixedSize: size) }
        return .custom(name, size: size, relativeTo: style)
    }

    static func textStyle(for size: CGFloat) -> Font.TextStyle? {
        switch size {
        case ..<11.5: .caption2
        case ..<12.5: .caption
        case ..<14.5: .footnote
        case ..<16: .subheadline
        case ..<17: .callout
        case ..<19: .body
        case ..<21.5: .title3
        case ..<26: .title2
        case ..<34: .title
        default: nil
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255,
            opacity: alpha
        )
    }
}

// MARK: - Shared screen chrome

/// 52 pt while a session is running: the live bar's 46 pt plus its 6 pt gap. Set once by the shell.
private struct NoopLiveBarInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var noopLiveBarInset: CGFloat {
        get { self[NoopLiveBarInsetKey.self] }
        set { self[NoopLiveBarInsetKey.self] = newValue }
    }
}

/// How far a page scrolls before its soft top edge shows. Today raises it while the sky is behind the page: the
/// edge darkened the sky under the clock in one step as soon as the page moved.
private struct NoopTopEdgeAfterKey: EnvironmentKey {
    static let defaultValue: CGFloat = 6
}

extension EnvironmentValues {
    var noopTopEdgeAfter: CGFloat {
        get { self[NoopTopEdgeAfterKey.self] }
        set { self[NoopTopEdgeAfterKey.self] = newValue }
    }
}

/// How much of a page's bottom the floating tab bar covers, live bar included; 0 where there is none.
/// Set once by the shell and reset by the sheet styles, since a sheet inherits the page's environment.
private struct NoopTabBarCoverKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var noopTabBarCover: CGFloat {
        get { self[NoopTabBarCoverKey.self] }
        set { self[NoopTabBarCoverKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// The part of a page's bottom inset kept for the tab bar, given back where the tabs are a rail beside the
    /// pages (a split window). Set by the shell; zero elsewhere.
    @Entry var noopRailReclaim: CGFloat = 0
}

private struct NoopScreenTopCapKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    /// A page shown inside a sheet has no status bar to clear: its screens cap their top inset here.
    var noopScreenTopCap: CGFloat? {
        get { self[NoopScreenTopCapKey.self] }
        set { self[NoopScreenTopCapKey.self] = newValue }
    }
}

struct NoopScreen<Content: View>: View {
    var bottomInset: CGFloat = 116
    var topInset: CGFloat = 10
    var horizontalInset: CGFloat = NoopSpace.gutter
    /// Optional deterministic launch anchor used by Debug visual-parity fixtures. Production
    /// screens leave this nil and always arrive at the top.
    var initialScrollID: String? = nil
    /// Pull to sync, only for a page that passes it (Today).
    var pullToSync: NoopPullSync? = nil
    /// The page lays its sections out in two columns on a wide window (`NoopSectionFlow`), so it takes the full
    /// width, centred on the fold. Any other page is held to a readable width there.
    var columns: Bool = false
    @ViewBuilder var content: Content

    @Environment(\.noopWindow) private var window
    @Environment(\.noopLiveBarInset) private var liveBarInset
    @Environment(\.noopTabBarCover) private var tabBarCover
    @Environment(\.noopRailReclaim) private var railReclaim
    @Environment(\.noopScreenTopCap) private var topCap
    @State private var overscroll = NoopOverscroll()
    /// `extraStatusInset` for where the page begins in the window, worked out when the page moves, never while
    /// the page is drawn. Read in the drawing (the global frame and the window's insets inside the
    /// GeometryReader), it kept the content from taking the page's own state changes: a card answered on
    /// Today stayed until the next launch (5 Nov 2026).
    @State private var statusClearance: CGFloat = 0

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        GeometryReader { proxy in
            let span = contentSpan(pageWidth: proxy.size.width)
            ScrollViewReader { scrollProxy in
                ScrollView {
                    // Boxed: each modifier below copied the whole page on the stack. Energy with a day's data, opened
                    // over Today, ran out of the phone's 1 MB (Forest, 25 Dec 2026).
                    AnyView(content)
                        .noopSheetEntrance()
                        .frame(width: span.width, alignment: .topLeading)
                        .padding(.leading, span.x)
                        .padding(.trailing, max(0, proxy.size.width - span.x - span.width))
                        .padding(.top, min(topInset, topCap ?? topInset)
                                 + statusClearance)
                        .padding(.bottom, max(0, bottomInset - span.reclaim) + liveBarInset)
                        .id("noop-screen-top")
                        .coordinateSpace(.named(NoopPinnedPane.contentSpace))
                }
                .scrollIndicators(.hidden)
                .modifier(NoopTopScrollEdge())
                .modifier(NoopTabBarScrollReporter())
                .modifier(NoopTabBarFade(cover: tabBarCover))
                .modifier(NoopScrollRestore(enabled: initialScrollID == nil))
                .modifier(NoopOverscrollReader(overscroll: overscroll))
                .modifier(NoopPullToSyncModifier(sync: pullToSync, overscroll: overscroll))
                .environment(\.noopOverscroll, overscroll)
                .onAppear {
                    guard let initialScrollID else { return }
                    DispatchQueue.main.async {
                        scrollProxy.scrollTo(initialScrollID, anchor: .center)
                    }
                }
                // A section just added from "New on this page" is brought into view (9 Nov 2026).
                .onReceive(NotificationCenter.default.publisher(for: NoopPageLayout.showSection)) { note in
                    guard let id = note.object as? String else { return }
                    noopWithAnimation(NoopMotion.glide) { scrollProxy.scrollTo(NoopPageLayout.anchor(id), anchor: .center) }
                }
                .modifier(NoopTabTapScrollTop(proxy: scrollProxy))
            }
            // The shell paints the canvas. Keep the scrolling layer transparent so the
            // canonical HTML's ambient aura remains visible behind the page content.
            .background(Color.clear)
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { pageTop in
            statusClearance = Self.extraStatusInset(pageTop: pageTop, topInset: min(topInset, topCap ?? topInset))
        }
        .background(Color.clear)
    }

    /// Where the content sits across the page. A page drawn edge to edge in the window keeps clear of its side
    /// insets and follows the window's shape, as does one the shell keeps inside the safe area; a page in a sheet
    /// keeps its plain margin. `reclaim` is the bottom inset a page in the window gives back to its content.
    private func contentSpan(pageWidth: CGFloat) -> (x: CGFloat, width: CGFloat, reclaim: CGFloat) {
        if window.full > 0, abs(pageWidth - window.full) < 1 {
            let span = window.contentSpan(margin: horizontalInset, columns: columns)
            return (span.x, span.width, railReclaim)
        }
        // Beside a status column the root keeps left of it (the iPhone Duo closed), so a page off the canvas is that wide.
        if window.width > 0, abs(pageWidth - (window.width - window.column)) < 1 {
            let span = window.insideSafeArea.contentSpan(margin: horizontalInset, columns: columns)
            return (span.x, span.width, railReclaim)
        }
        return (horizontalInset, max(0, pageWidth - horizontalInset * 2), 0)
    }

    /// Page tops are drawn so the header starts 6 pt above the end of the status area (56 pt on a 62 pt area,
    /// every iOS 27 Pro phone). On iOS 26.5 a tester's back button and title sat under the clock (4 Nov 2026):
    /// where the page really begins in the window is measured, and the top moves down by whatever is needed to
    /// keep that line. Where it already holds, as on iOS 27, nothing changes.
    static func extraStatusInset(pageTop: CGFloat, topInset: CGFloat) -> CGFloat {
        guard topInset >= 24 else { return 0 }
        return max(0, (NoopWindow.statusInset - 6) - (pageTop + topInset))
    }
}

/// Settings → Look and feel → "Hide the tab bar while scrolling": the bar slides away as a page scrolls
/// down and comes back as soon as it scrolls up, nears the top, or the page changes. Never with VoiceOver,
/// where the bar must stay reachable.
@MainActor
@Observable
final class NoopTabBarScroll {
    static let shared = NoopTabBarScroll()
    static let enabledKey = "noop.tabBarHidesOnScroll"

    private(set) var hidden = false
    /// The page is scrolled past its top: Svea's pill folds to her orb.
    private(set) var pageScrolled = false
    /// Each step of a page's scroll, for the tab bar's Biscuit to glance along with.
    @ObservationIgnored var onScroll: ((Double) -> Void)?
    @ObservationIgnored private var last: CGFloat = 0
    /// Distance scrolled in the current direction; a small wobble never flips the bar.
    @ObservationIgnored private var travel: CGFloat = 0

    func report(_ y: CGFloat) {
        defer { last = y }
        let scrolled = y > 140
        if scrolled != pageScrolled { pageScrolled = scrolled }
        // A jump is a different page reporting (a page opened or gone back to, at its own scroll position),
        // not a scroll: it starts a new measure. It used to count as one, so going back to a page left
        // further down slid the bar away, and the route change brought it back (5 Nov 2026).
        guard abs(y - last) < 80 else { travel = 0; return }
        onScroll?(Double(y - last))
        guard UserDefaults.standard.bool(forKey: Self.enabledKey), !UIAccessibility.isVoiceOverRunning else {
            show()
            return
        }
        guard y > 60 else { show(); travel = 0; return }
        let dy = y - last
        if (dy > 0) != (travel > 0) { travel = 0 }
        travel += dy
        if travel > 28, !hidden { hidden = true }
        if travel < -14, hidden { hidden = false }
    }

    func show() {
        if hidden { hidden = false }
    }

    /// A new page: the bar is shown and the next report from it starts a new measure.
    func pageChanged() {
        show()
        pageScrolled = false
        travel = 0
        last = .greatestFiniteMagnitude
    }
}

private struct NoopScrollReportsKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    /// False for a page drawn beneath a back swipe: only the page in front moves the tab bar.
    var noopScrollReports: Bool {
        get { self[NoopScrollReportsKey.self] }
        set { self[NoopScrollReportsKey.self] = newValue }
    }
}

/// Feeds a page's scroll position to `NoopTabBarScroll` (iOS 18 and later; older systems keep the bar).
private struct NoopTabBarScrollReporter: ViewModifier {
    @Environment(\.noopScrollReports) private var reports

    func body(content: Content) -> some View {
        // Gated inside, not by a branch: the page kept beneath a pushed page turns this on when it comes back
        // to the front, and a branch would rebuild it then, which is what keeping it alive avoids.
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { _, y in
                if reports { NoopTabBarScroll.shared.report(y) }
            }
        } else {
            content
        }
    }
}

/// The window's status-bar inset. Pages draw under the status bar (the shell ignores the safe area), so
/// they read it from the window instead of their own, which is zero.
enum NoopWindow {
    static var statusInset: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.windows.first { $0.isKeyWindow }?.safeAreaInsets.top ?? 54
    }

    /// The home indicator's inset, for a bar that sits on the bottom edge.
    static var bottomInset: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.windows.first { $0.isKeyWindow }?.safeAreaInsets.bottom ?? 34
    }
}

/// The window Aura draws in, measured once at the root (iPhone Duo, 17 Dec 2026). The screen's size is not the
/// window's: on the Duo the window moves between a 466 pt outer screen and a 951 pt inner one while Aura runs,
/// and only a measured value redraws what depends on it. Widths only: the keyboard changes the height, and a
/// height here would redraw every page each time it rose.
struct NoopWindowMetrics: Equatable {
    /// The width inside the safe area; the whole window where it does not split (`init(_:)`).
    var width: CGFloat = 0
    var leading: CGFloat = 0
    var trailing: CGFloat = 0
    /// Where an upright fold runs, from the window's leading edge; nil where there is none.
    var fold: CGFloat?
    /// What the tab rail of a split window needs beyond the trailing inset it sits in; zero where the inset
    /// holds it (the status column of the iPhone Duo open).
    var railExtra: CGFloat = 0
    /// The status column of a window that does not split (the iPhone Duo closed): its width at the trailing edge,
    /// where the tab rail and a tab page's header buttons stand. Zero elsewhere.
    var column: CGFloat = 0

    /// A column of a split page holds a phone's content.
    static let columnWidth: CGFloat = 320
    /// Kept clear on both sides of the fold, so no card sits on the crease.
    static let foldGap: CGFloat = 2 * NoopSpace.gutter
    /// A page of rows on a wide window is held to a width that still reads as one column.
    static let readableWidth: CGFloat = 640
    /// The tab rail of a split window and the room around it.
    static let railLane: CGFloat = NoopBottomNavigation.height + 2 * NoopSpace.xs
    /// Where the iPhone Duo's status items (camera, clock, Wi-Fi) end, from the screen's top: in the closed Duo's
    /// column and on the open Duo. No API reports either; read from screenshots.
    static let statusItemsEnd: CGFloat = 156
    static let splitStatusItemsEnd: CGFloat = 100
    /// The middle of iOS's status column (camera, clock, Wi-Fi) from the window's trailing edge. iOS lines the
    /// column up with the camera, not with the middle of the inset it reserves (84 pt), so the inset's middle is
    /// 6 pt too far right. No API reports it; the same in the closed and the open Duo's screenshots (24 Dec 2026).
    static let statusItemsMiddle: CGFloat = 48
    /// Below the status items, room for a tab page's header buttons in the closed Duo's column (three, upright).
    static let columnActionsEnd: CGFloat = statusItemsEnd + NoopSpace.s + 3 * NoopCloseButton.side + 2 * NoopSpace.xs
    /// The rail stands in the middle of the free column below what sits above it (the status items open, the
    /// header buttons closed) and above the bottom edge. At the bottom edge it sat low under an empty column.
    var railTop: CGFloat { (column > 0 ? Self.columnActionsEnd : Self.splitStatusItemsEnd) + NoopSpace.m }

    init() {}

    init(_ proxy: GeometryProxy) {
        width = proxy.size.width
        leading = proxy.safeAreaInsets.leading
        trailing = proxy.safeAreaInsets.trailing
        railExtra = max(0, Self.railLane - trailing)
        if #available(iOS 27.1, *),
           let crease = proxy.reservedRegions(kind: .division, options: .includeInactive).map(\.frame)
               .first(where: { $0.height > $0.width }) {
            fold = leading + crease.midX
        }
        // Too narrow for two columns and a rail (an iPad upright): the tabs stay at the bottom, and the columns get
        // the rail's lane.
        if !splits, fold == nil, trailing == 0 {
            railExtra = 0
            if !splits { railExtra = Self.railLane }
        }
        // A window that does not split is a phone's: drawn edge to edge, its side insets ignored as a phone in
        // portrait has none. Kept, the iPhone Duo's status column (closed) pushed every page left of the
        // centred tab bar: 20 pt margin on the left, about 105 pt on the right (17 Dec 2026).
        // The status column stays known: the tabs and a tab page's header buttons stand in it, and the page keeps
        // left of it.
        if !splits {
            column = trailing
            width = full
            leading = 0
            trailing = 0
        }
    }

    /// The whole window, edge to edge, as the pages are drawn.
    var full: CGFloat { leading + width + trailing }
    /// The same, or nil before the root has measured it (a frame given nil keeps its content's width).
    var fullIfMeasured: CGFloat? { full > 0 ? full : nil }
    /// The tabs are an upright rail at the trailing edge: on a split window with a lane for it and beside a status
    /// column.
    var hasRail: Bool { column > 0 || (splits && trailing + railExtra > 0) }
    /// Where the tab rail's middle runs, from the window's leading edge: on the status column's own line where the
    /// inset holds the rail, else the middle of the lane made for it.
    var railCentre: CGFloat {
        full - (railExtra > 0 ? (trailing + column + railExtra) / 2 : Self.statusItemsMiddle)
    }

    /// The two columns of a window split at the fold, across the whole window, each running from its own edge
    /// (inside the safe area, the tab rail and the page margin) to the gap on the fold. The status column makes one
    /// side shorter; split in equal halves, the other side kept an empty margin as wide. Nil where the window
    /// cannot hold two columns.
    func panes(margin: CGFloat) -> (first: (x: CGFloat, width: CGFloat), second: (x: CGFloat, width: CGFloat))? {
        let middle = fold ?? full / 2
        let left = leading + margin
        let right = full - trailing - railExtra - margin
        let first = (x: left, width: middle - Self.foldGap / 2 - left)
        let secondX = middle + Self.foldGap / 2
        let second = (x: secondX, width: right - secondX)
        guard first.width >= Self.columnWidth, second.width >= Self.columnWidth else { return nil }
        return (first, second)
    }

    /// The window holds two columns of pages at the fold.
    var splits: Bool { panes(margin: NoopSpace.gutter) != nil }

    /// Where a page's content sits across the whole window: inside the safe area and the page margin. On a
    /// split window a page in columns spans both, and any other page takes the column after the fold, so
    /// nothing sits on the crease; elsewhere a page of rows is held to a readable width in the middle.
    func contentSpan(margin: CGFloat, columns: Bool) -> (x: CGFloat, width: CGFloat) {
        if let panes = panes(margin: margin) {
            return columns ? (panes.first.x, panes.second.x + panes.second.width - panes.first.x) : panes.second
        }
        let left = leading + margin
        // Beside a status column the page keeps left of it, clear of the rail and the header buttons there.
        let right = full - trailing - column - margin
        if columns { return (left, max(0, right - left)) }
        let span = max(0, min(right - left, Self.readableWidth))
        return ((left + right - span) / 2, span)
    }

    /// The same window seen from inside its safe area, for a page laid out there.
    var insideSafeArea: NoopWindowMetrics {
        var inside = self
        inside.leading = 0
        inside.trailing = 0
        inside.fold = fold.map { $0 - leading }
        return inside
    }

    /// The same window for a page that stays in one column where the tabs are at the bottom of two.
    var singleColumn: NoopWindowMetrics {
        guard splits, !hasRail else { return self }
        var single = self
        single.railExtra = Self.railLane
        return single
    }

    /// How wide a sheet on `side` may be on a split window: from that edge of the window to the gap on the fold.
    /// Nil where the window does not split.
    func sheetWidth(_ side: NoopSheetSide) -> CGFloat? {
        guard panes(margin: NoopSpace.gutter) != nil else { return nil }
        let middle = fold ?? full / 2
        return side == .leading ? middle - Self.foldGap / 2 : full - middle - Self.foldGap / 2
    }

    /// The column after the fold on a window wide enough to split, across the whole window; nil otherwise.
    func secondPane(margin: CGFloat) -> (x: CGFloat, width: CGFloat)? {
        panes(margin: margin)?.second
    }

    /// The width a card or column Aura draws over a container gets, and how far it moves from the container's
    /// middle: the column after the fold, margins included, on a split window; else a readable width in the
    /// middle.
    func readingColumn(in proxy: GeometryProxy) -> (width: CGFloat, shift: CGFloat) {
        guard let pane = secondPane(margin: NoopSpace.gutter) else {
            // A layer drawn under the closed iPhone Duo's status column keeps its content left of it, as the pages do.
            // A phone has no column, and its layers keep their width.
            let under = column > 0 ? max(0, proxy.size.width - (full - column)) : 0
            return (min(proxy.size.width - under, Self.readableWidth), -under / 2)
        }
        return (pane.width + 2 * NoopSpace.gutter, pane.x + pane.width / 2 - proxy.frame(in: .global).midX)
    }

    /// As `readingColumn(in:)`, for a page spread over both sides of a split window (`NoopSpreadStack`): both
    /// columns and the gap between them, margins included.
    func spreadColumn(in proxy: GeometryProxy) -> (width: CGFloat, shift: CGFloat) {
        guard let panes = panes(margin: NoopSpace.gutter) else { return readingColumn(in: proxy) }
        let start = panes.first.x - NoopSpace.gutter
        let end = panes.second.x + panes.second.width + NoopSpace.gutter
        return (end - start, (start + end) / 2 - proxy.frame(in: .global).midX)
    }
}

extension EnvironmentValues {
    /// The window Aura draws in. Set by the root; zero before it is measured.
    @Entry var noopWindow = NoopWindowMetrics()
}

extension View {
    /// On a page split at the fold, holds a header to the column before the fold, so nothing centred in it sits on
    /// the crease; it then heads that column's hero. Unchanged where the page does not split.
    func noopFirstColumn() -> some View {
        modifier(NoopFirstColumn())
    }
}

extension View {
    /// A backdrop drawn behind a page's content (a score page's sky, Today's weather): the window's width plus
    /// `extra`, centred on the page instead of the content column. On a split window the column ends at the tab
    /// rail, and a backdrop centred on it stopped about 40 pt short of the right edge (Duo, 17 Dec 2026). On a
    /// phone the two share a middle, so nothing moves there.
    func noopPageWideBackdrop(extra: CGFloat = 0) -> some View {
        modifier(NoopPageWideBackdrop(extra: extra))
    }
}

private struct NoopPageWideBackdrop: ViewModifier {
    let extra: CGFloat
    @Environment(\.noopWindow) private var window

    func body(content: Content) -> some View {
        content
            .frame(width: window.fullIfMeasured.map { $0 + extra })
            // Read from the layout, so it holds through a scroll and a back swipe.
            .visualEffect { content, proxy in
                content.offset(x: proxy.bounds(of: .scrollView).map { $0.midX - proxy.size.width / 2 } ?? 0)
            }
    }
}

private struct NoopFirstColumn: ViewModifier {
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet

    func body(content: Content) -> some View {
        // A page in a sheet does not split, whatever the window does.
        let width = inSheet ? nil : window.panes(margin: NoopSpace.gutter)?.first.width
        content
            .frame(width: width)
            .frame(maxWidth: width == nil ? nil : .infinity, alignment: .leading)
    }
}

/// Beside a split window's other pane, a bar drawn across the page (Svea's header and typing bar beside the docked
/// chats, the live lift's session bar) keeps to the column after the fold (`NoopWindowMetrics.secondPane`) instead
/// of running across the crease. Unchanged where the window does not split.
struct NoopSecondPaneColumn: ViewModifier {
    let on: Bool
    /// The column before the fold instead (the journal's week beside its day).
    var first = false
    @Environment(\.noopWindow) private var window
    /// Where the bar runs across the window, measured on a full-width frame, so the padding never moves it.
    @State private var span: ClosedRange<CGFloat> = 0...0

    func body(content: Content) -> some View {
        if on, let panes = window.panes(margin: NoopSpace.gutter) {
            let pane = first ? panes.first : panes.second
            content
                .padding(.leading, max(0, pane.x - NoopSpace.gutter - span.lowerBound))
                .padding(.trailing, max(0, span.upperBound - pane.x - pane.width - NoopSpace.gutter))
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: ClosedRange<CGFloat>.self) { proxy in
                    let frame = proxy.frame(in: .global)
                    return frame.minX...frame.maxX
                } action: { span = $0 }
        } else {
            content
        }
    }
}

extension View {
    /// Keeps a pane beside a scrolling column in view while the column scrolls (a split page's hero), between the status bar and the tab bar. A pane taller than that scrolls until its end is in
    /// view, then stays (a tall trophy or muscle map scrolled away and left its half empty, Duo review 17 Dec
    /// 2026). Drawn in place, so the page's layout never moves.
    func noopPinnedPane(on: Bool = true) -> some View {
        modifier(NoopPinnedPane(on: on))
    }
}

struct NoopPinnedPane: ViewModifier {
    /// The scrolling page's content, named by the scroll views that hold a pinned pane (`NoopScreen`, Svea's):
    /// a place in it does not move while the page scrolls, so it is where the pane rests.
    static let contentSpace = "noop.scroll-content"

    let on: Bool
    @Environment(\.noopTabBarCover) private var cover

    func body(content: Content) -> some View {
        let bottom = cover
        let on = on
        content.visualEffect { view, proxy in
            let frame = proxy.frame(in: .scrollView)
            let rest = proxy.frame(in: .named(Self.contentSpace)).minY
            let visible = proxy.bounds(of: .scrollView)?.height ?? 0
            // A pane that fits stays exactly where the page put it; a taller one scrolls until its end is in view
            // above the tab bar, then stays. Held at the status bar instead, it first rode up with the page by the
            // header's height and then stopped, which read as a jump (Duo, Today, owner video 18 Dec 2026).
            let hold = min(rest, visible - bottom - frame.height)
            return view.offset(y: on ? max(0, hold - frame.minY) : 0)
        }
    }
}

/// A page of rows laid out as a spread on a split window (the iPhone Duo open: both screens
/// carry the page, neither half sits empty). With a `lead`, the lead is the side before the fold and stays in view
/// while the rows scroll after it; without one, the rows are cut once, where the two sides come out most even,
/// so the page still reads top to bottom, then left to right. Anywhere else a plain leading `VStack`, so a
/// phone draws exactly what it drew before. The page's `NoopScreen` passes `columns: true`.
struct NoopSpreadStack<Lead: View, Content: View>: View {
    var spacing: CGFloat
    var lead: Lead
    var content: Content
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet

    init(spacing: CGFloat, @ViewBuilder lead: () -> Lead, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.lead = lead()
        self.content = content()
    }

    var body: some View {
        // A page in a sheet does not split, whatever the window does.
        let first = inSheet ? nil : window.panes(margin: NoopSpace.gutter)?.first.width
        let leads = Lead.self != EmptyView.self
        let layout = first.map { AnyLayout(NoopSpreadLayout(spacing: spacing, firstColumn: $0, leads: leads)) }
            ?? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
        layout {
            if leads {
                VStack(alignment: .leading, spacing: spacing) { lead }
                    .noopPinnedPane(on: first != nil)
            }
            content
        }
    }
}

extension NoopSpreadStack where Lead == EmptyView {
    init(spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.init(spacing: spacing, lead: { EmptyView() }, content: content)
    }
}

/// `split` on a window split at the fold (the iPhone Duo open) outside a sheet, `single` anywhere else, for a page
/// whose two sides hold other parts than its one column does. The window is read here, not in the page's body.
struct NoopSplitSwitch<Split: View, Single: View>: View {
    var split: Split
    var single: Single
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet

    init(@ViewBuilder split: () -> Split, @ViewBuilder single: () -> Single) {
        self.split = split()
        self.single = single()
    }

    var body: some View {
        if !inSheet, window.splits { split } else { single }
    }
}

/// `NoopSpreadStack` on a split window: the column before the fold, the gap, the column after it. Led, the first
/// row has the first column; else the rows are cut where the taller column is shortest (the first row, the
/// page's header, always before the fold). Narrower than two columns (a page in a sheet), one leading stack.
struct NoopSpreadLayout: Layout {
    var spacing: CGFloat
    var firstColumn: CGFloat
    var leads: Bool

    private func plan(_ subviews: Subviews, width: CGFloat) -> (places: [CGRect], height: CGFloat) {
        let second = width - firstColumn - NoopWindowMetrics.foldGap
        // A lead with nothing after it yet still keeps to its own column.
        guard second >= NoopWindowMetrics.columnWidth, subviews.count > 1 || leads else {
            var y: CGFloat = 0
            let places = subviews.map { view in
                let h = view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                defer { y += h + spacing }
                return CGRect(x: 0, y: y, width: width, height: h)
            }
            return (places, max(0, y - spacing))
        }
        let left = subviews.map { $0.sizeThatFits(ProposedViewSize(width: firstColumn, height: nil)).height }
        let right = subviews.map { $0.sizeThatFits(ProposedViewSize(width: second, height: nil)).height }
        func column(_ heights: ArraySlice<CGFloat>) -> CGFloat {
            heights.isEmpty ? 0 : heights.reduce(0, +) + spacing * CGFloat(heights.count - 1)
        }
        let cut = leads ? 1 : (1...subviews.count).min { a, b in
            max(column(left[..<a]), column(right[a...])) < max(column(left[..<b]), column(right[b...]))
        } ?? 1
        var tops: (CGFloat, CGFloat) = (0, 0)
        var places: [CGRect] = []
        for index in subviews.indices {
            if index < cut {
                places.append(CGRect(x: 0, y: tops.0, width: firstColumn, height: left[index]))
                tops.0 += left[index] + spacing
            } else {
                places.append(CGRect(x: firstColumn + NoopWindowMetrics.foldGap, y: tops.1, width: second, height: right[index]))
                tops.1 += right[index] + spacing
            }
        }
        return (places, max(0, max(tops.0, tops.1) - spacing))
    }

    /// The last plan and the width it was made for: measuring and placing ask for the same one, and each child
    /// is measured at two widths to make it.
    struct Cache {
        var width: CGFloat?
        var plan: (places: [CGRect], height: CGFloat) = ([], 0)
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache.width = nil }

    private func plan(_ subviews: Subviews, width: CGFloat, cache: inout Cache) -> (places: [CGRect], height: CGFloat) {
        if cache.width != width {
            cache.plan = plan(subviews, width: width)
            cache.width = width
        }
        return cache.plan
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: plan(subviews, width: width, cache: &cache).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (view, place) in zip(subviews, plan(subviews, width: bounds.width, cache: &cache).places) {
            view.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), anchor: .topLeading,
                       proposal: ProposedViewSize(width: place.width, height: nil))
        }
    }
}

/// The pages' soft top edge: content scrolling up under the status bar softens into it instead of running
/// through the clock, shown only once the page has moved (at rest the band reached the page title and blurred
/// it, tester 27 Oct 2026). Shared with pinned sheet headers so a sheet fades exactly as a page does.
///
/// iOS 26 draws the scroll edge effect in the scroll view's top inset. A page that draws under the status bar
/// (the shell ignores the safe area for it) has none, so nothing showed there (tester on iOS 26.5, 4 Nov
/// 2026); iOS 27 draws it at the window's top. Below iOS 27, a scroll view that starts at the window's top
/// gets a plain canvas fade the height of the status bar instead.
struct NoopTopScrollEdge: ViewModifier {
    @State private var scrolled = false
    @State private var atWindowTop = false
    @Environment(\.noopTopEdgeAfter) private var after

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            edge(content)
                .onScrollGeometryChange(for: Bool.self) { [after] geo in
                    geo.contentOffset.y + geo.contentInsets.top > after
                } action: { _, now in
                    scrolled = now
                }
                .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY < 1 } action: { atWindowTop = $0 }
                .overlay(alignment: .top) {
                    if Self.needsFade, atWindowTop {
                        Rectangle().fill(NoopThemeFill(part: .page))
                            .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                            .frame(height: NoopWindow.statusInset + NoopSpace.l)
                            .opacity(scrolled ? 1 : 0)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            content
        }
    }

    /// Below iOS 27 the system draws nothing for a scroll view without a top inset.
    private static var needsFade: Bool {
        if #available(iOS 27.0, *) { return false }
        return true
    }

    @ViewBuilder private func edge(_ content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(!scrolled, for: .top)
        } else {
            content
        }
    }
}

/// The soft edge Apple's own tab bars give a page (28 Oct 2026): content fades out as it reaches the
/// floating bar instead of reading sharply through its glass. The glass itself, and the system's Clear
/// or Tinted setting for it, are untouched. Every page keeps a bottom inset taller than the fade, so
/// the last card still scrolls fully clear of it.
private struct NoopTabBarFade: ViewModifier {
    let cover: CGFloat

    func body(content: Content) -> some View {
        if cover > 0 {
            content.mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black.opacity(0.35), location: 0.55),
                                           .init(color: .black.opacity(0), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: cover)
                }
                .ignoresSafeArea()
            }
        } else {
            content
        }
    }
}

extension View {
    /// A scroll view's content dissolves into its top and bottom edges, where a header or a button bar sits
    /// next to it, instead of sliding under them. The content margins keep the content at rest clear of the fade.
    func noopScrollFade(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        contentMargins(.top, top, for: .scrollContent)
            .contentMargins(.bottom, bottom, for: .scrollContent)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top)
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom)
                }
                // With no bottom fade the content still runs under the home indicator, as a scroll view's does: a mask
                // held to the frame cut it there, and every sheet with a pinned header ended in a 34 pt band.
                .ignoresSafeArea(.container, edges: bottom == 0 ? .bottom : [])
            }
    }
}

extension View {
    /// A row of chips that scrolls sideways fades out at its trailing end while more of it lies past that end, so a
    /// chip cut there reads as more to scroll rather than as clipped (Duo review, 17 Dec 2026: longer translations
    /// cut the last chip mid-word). `bleed` is how far the row draws past its own frame on each side
    /// (`scrollClipDisabled`), so the fade sits where the drawing really ends. Apply it to the `ScrollView`.
    func noopRowFade(bleed: CGFloat = 0) -> some View {
        modifier(NoopRowFade(bleed: bleed))
    }
}

private struct NoopRowFade: ViewModifier {
    let bleed: CGFloat
    /// More of the row lies past the trailing end. Changes only at the row's ends, never per frame.
    @State private var more = false

    func body(content: Content) -> some View {
        // iOS 17 has no scroll geometry to tell the end; the row stays as it was there.
        let bleed = bleed
        if #available(iOS 18.0, *) {
            content
                .onScrollGeometryChange(for: Bool.self, of: { $0.contentOffset.x + $0.containerSize.width + bleed < $0.contentSize.width - 1 }) { _, now in
                    more = now
                }
                .mask {
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, more ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                            .frame(width: NoopSpace.xxl)
                    }
                    .padding(.horizontal, -bleed)
                }
        } else {
            content
        }
    }
}

/// iOS 18 draws Aura's own pull ring; iOS 17, without scroll phases, keeps the system pull to refresh.
private struct NoopPullToSyncModifier: ViewModifier {
    let sync: NoopPullSync?
    let overscroll: NoopOverscroll

    func body(content: Content) -> some View {
        if let sync {
            if #available(iOS 18.0, *) {
                content
                    .modifier(NoopPullRelease(sync: sync, overscroll: overscroll))
                    .overlay(alignment: .top) { NoopPullRing(sync: sync, overscroll: overscroll) }
                    .accessibilityAction(named: Text("Sync")) { if sync.state.acts { sync.action() } }
            } else {
                content.refreshable {
                    if sync.state.acts { sync.action() }
                    try? await Task.sleep(for: .seconds(0.6))
                }
            }
        } else {
            content
        }
    }
}

/// How far a page is pulled down past its top. Only a page's backdrop reads it, to stretch with the
/// pull as a photo header does, so the page itself is not redrawn while the finger moves.
@Observable
final class NoopOverscroll {
    var pull: CGFloat = 0
    /// A pull to sync let go past its line; cleared once the page is back at rest.
    var released = false
}

private struct NoopOverscrollReader: ViewModifier {
    let overscroll: NoopOverscroll

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: CGFloat.self, of: { max(0, -($0.contentOffset.y + $0.contentInsets.top)) }) { _, pull in
                // Publish only while pulled, and once on the way back to rest.
                if pull != overscroll.pull { overscroll.pull = pull }
            }
        } else {
            content
        }
    }
}

extension View {
    /// Stretches a backdrop pinned to a page's top as the page is pulled down: it grows from its
    /// bottom edge so its top stays at the top of the screen, and never shows the page behind it.
    func noopStretchesOnPull(height: CGFloat) -> some View {
        modifier(NoopStretchOnPull(height: height))
    }
}

private struct NoopOverscrollKey: EnvironmentKey { static let defaultValue: NoopOverscroll? = nil }

extension EnvironmentValues {
    var noopOverscroll: NoopOverscroll? {
        get { self[NoopOverscrollKey.self] }
        set { self[NoopOverscrollKey.self] = newValue }
    }
}

private struct NoopStretchOnPull: ViewModifier {
    let height: CGFloat
    @Environment(\.noopOverscroll) private var overscroll

    func body(content: Content) -> some View {
        if let overscroll {
            NoopStretchBody(content: content, height: height, overscroll: overscroll)
        } else {
            content
        }
    }
}

private struct NoopStretchBody<C: View>: View {
    let content: C
    let height: CGFloat
    var overscroll: NoopOverscroll

    var body: some View {
        content.scaleEffect((height + overscroll.pull) / height, anchor: .bottom)
    }
}

/// A tap on the tab already in front scrolls its page to the top, as a system tab bar does. Its own view, so
/// a page going out of sight redraws this and not the page.
private struct NoopTabTapScrollTop: ViewModifier {
    let proxy: ScrollViewProxy
    @Environment(\.noopPageHidden) private var pageHidden

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: NoopNavigation.tabTappedAgain)) { _ in
            guard !pageHidden else { return }
            noopWithAnimation(NoopMotion.reveal) { proxy.scrollTo("noop-screen-top", anchor: .top) }
        }
    }
}

/// Where each screen in the navigation path was scrolled to, keyed by its depth and route. A screen
/// returned to by back opens where it was left; a newly opened one starts at the top, because
/// `NoopNavigation` forgets the offsets at and beyond any depth a forward move reaches.
final class NoopScrollMemory {
    var offsets: [String: CGFloat] = [:]
}

private struct NoopScrollKeyKey: EnvironmentKey { static let defaultValue: String? = nil }
private struct NoopScrollMemoryKey: EnvironmentKey { static let defaultValue: NoopScrollMemory? = nil }

extension EnvironmentValues {
    var noopScrollKey: String? {
        get { self[NoopScrollKeyKey.self] }
        set { self[NoopScrollKeyKey.self] = newValue }
    }
    var noopScrollMemory: NoopScrollMemory? {
        get { self[NoopScrollMemoryKey.self] }
        set { self[NoopScrollMemoryKey.self] = newValue }
    }
}

private struct NoopScrollRestore: ViewModifier {
    let enabled: Bool
    @Environment(\.noopScrollKey) private var key
    @Environment(\.noopScrollMemory) private var memory

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), enabled, let key, let memory {
            NoopScrollRestoreBody(content: content, key: key, memory: memory)
        } else {
            content
        }
    }
}

@available(iOS 18.0, *)
private struct NoopScrollRestoreBody<C: View>: View {
    let content: C
    let key: String
    let memory: NoopScrollMemory
    @State private var position = ScrollPosition(edge: .top)
    /// Read once, as the screen is made: the fresh scroll view reports 0 before it is restored,
    /// and recording that first would overwrite the offset it is about to return to.
    @State private var pending: CGFloat?

    init(content: C, key: String, memory: NoopScrollMemory) {
        self.content = content
        self.key = key
        self.memory = memory
        let saved = memory.offsets[key] ?? 0
        _pending = State(initialValue: saved > 1 ? saved : nil)
        // Start at the saved offset, so the first frame is already where the page was left. Starting at the
        // top and scrolling after appearing drew one frame of the page's top (the Sleep ring) on every return.
        _position = State(initialValue: saved > 1 ? ScrollPosition(y: saved) : ScrollPosition(edge: .top))
    }

    var body: some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { _, y in
                if let target = pending {
                    // Recording resumes once the scroll view has reached the offset it was given.
                    guard abs(y - target) < 2 else { return }
                    pending = nil
                }
                memory.offsets[key] = y
            }
            .onAppear {
                guard let target = pending else { return }
                DispatchQueue.main.async { position.scrollTo(y: target) }
                // A page shorter than it was (its content changed) never reaches the target.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { pending = nil }
            }
    }
}

struct NoopScreenHeader<Trailing: View>: View {
    let eyebrow: String
    let title: String
    /// A tab's own page: the title in the same weight and size as Today's.
    var tabRoot = false
    /// Makes the line under the title a control, with what it does for VoiceOver.
    var eyebrowAction: (label: String, action: () -> Void)? = nil
    @ViewBuilder var trailing: Trailing
    @Environment(\.noopPageFamily) private var family
    @Environment(\.noopRecipe) private var recipe

    init(_ title: String, eyebrow: String, tabRoot: Bool = false,
         eyebrowAction: (label: String, action: () -> Void)? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.eyebrow = eyebrow
        self.tabRoot = tabRoot
        self.eyebrowAction = eyebrowAction
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: tabRoot ? 2 : 4) {
                // A tab's own page leads with its name, the line under it says what it shows.
                if !tabRoot { eyebrowText }
                if family == .glow { NoopGlowPageTitle(text: title.noopLocalized).padding(.bottom, NoopSpace.xxs) } else { name }
                if tabRoot { eyebrowText }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.top, 2)
        .padding(.bottom, 16)
    }

    private var name: some View {
        Text(title.noopLocalized)
            .font(recipe?.pageTitle ?? (tabRoot ? NoopHTMLFont.outfit(NoopType.title3, weight: .medium) : NoopHTMLFont.outfit(23, weight: .regular)))
            .tracking(recipe?.pageTitle != nil ? 0 : tabRoot ? -0.4 : -0.45)
            .foregroundStyle(recipe?.letters ?? NoopHTMLColor.ink)
            .lineLimit(1)
            .minimumScaleFactor(recipe?.pageTitle == nil ? 0.82 : 0.6)
            .allowsTightening(true)
    }
}

extension NoopScreenHeader {
    @ViewBuilder
    fileprivate var eyebrowText: some View {
        let text = Text(eyebrow.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.footnote))
            .foregroundStyle(NoopHTMLColor.copy)
        if let eyebrowAction {
            Button(action: eyebrowAction.action) { text.noopHitTarget() }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(eyebrow.noopLocalized)
                .accessibilityHint(eyebrowAction.label)
        } else {
            text
        }
    }
}

extension NoopScreenHeader where Trailing == EmptyView {
    init(_ title: String, eyebrow: String) {
        self.init(title, eyebrow: eyebrow) { EmptyView() }
    }
}

/// A tab page's header buttons in its header row. Beside a status column (the iPhone Duo closed) they stand in the
/// column instead (`noopColumnActions`), and the row leaves them out. `upright` is false here.
struct NoopHeaderActions<Actions: View>: View {
    var spacing: CGFloat
    @ViewBuilder var actions: (_ upright: Bool) -> Actions
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet

    var body: some View {
        if window.column == 0 || inSheet {
            HStack(spacing: spacing) { actions(false) }
        }
    }
}

extension View {
    /// Beside a status column (the iPhone Duo closed) a tab page's header buttons stand in it, one under the
    /// other below the status items, still while the page scrolls. The same buttons as the
    /// header's `NoopHeaderActions`, built `upright`. Elsewhere nothing is drawn.
    func noopColumnActions<Actions: View>(@ViewBuilder _ actions: @escaping (_ upright: Bool) -> Actions) -> some View {
        overlay(alignment: .topTrailing) { NoopColumnActions(actions: actions) }
    }
}

private struct NoopColumnActions<Actions: View>: View {
    let actions: (_ upright: Bool) -> Actions
    @Environment(\.noopWindow) private var window
    @Environment(\.noopInSheet) private var inSheet

    var body: some View {
        if window.column > 0, !inSheet {
            VStack(spacing: NoopSpace.xs) { actions(true) }
                // Trailing in the page, so half this width from the edge is the rail's line.
                .frame(width: 2 * (window.full - window.railCentre))
                .padding(.top, NoopWindowMetrics.statusItemsEnd + NoopSpace.s)
                .ignoresSafeArea()
        }
    }
}

struct NoopBackHeader: View {
    let label: String
    /// The page's own name when the route's is too general for it.
    var title: String? = nil
    let action: () -> Void
    /// The screen this back really returns to, when there is history; otherwise the designed label.
    @Environment(\.noopBackLabel) private var realBackLabel

    var body: some View {
        HStack(spacing: 12) {
            NoopBackButton(label: "Back to \(realBackLabel ?? label)", action: action)
            NoopBackTitle(title ?? label, named: title != nil)
            Spacer()
        }
        .padding(.top, 2)
        .padding(.bottom, 14)
    }
}

struct NoopBatteryChip: View {
    /// The active device's reported charge. Nil when nothing has reported one: the chip keeps its
    /// place and its door to the strap screen, and prints an em dash over an empty cell — absent is
    /// never drawn as 0% or as a remembered number (copy law rule 11).
    var percent: Int?
    /// Inside another capsule: no capsule of its own unless the charge is low.
    var bare = false
    /// The strap is syncing history: a short green line runs around the pill.
    var syncing = false
    /// On the charger: the cell fills green, a bolt sits in it and light sweeps along the charge.
    var charging = false
    /// The closed iPhone Duo's status column: the figure small under the cell, in the round header button's disc
    /// and glass, so the band looks like the buttons under it.
    var upright = false
    var action: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopRecipe) private var recipe

    private var isLow: Bool { !charging && (percent.map { $0 <= 20 } ?? false) }
    private var fillFraction: CGFloat {
        CGFloat(max(0, min(100, percent ?? 0))) / 100
    }
    private var tint: Color {
        if charging { return NoopHTMLColor.green }
        guard let percent else { return NoopHTMLColor.blueLight }
        if percent <= 10 { return NoopHTMLColor.amber }
        if percent <= 20 { return NoopHTMLColor.warm }
        return NoopHTMLColor.blueLight
    }

    var body: some View {
        Button {
            action?()
        } label: {
            if let recipe, recipe.filled, !upright {
                NoopKitBattery(recipe: recipe, percent: percent, charging: charging, tint: isLow ? tint : NoopHTMLColor.ink)
                    .overlay { if syncing { NoopSyncTrace(percent: NoopSyncProgress.shown?.percent) } }
                    .noopHitTarget()
            } else {
                cell
            }
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityValue(syncing && NoopSyncProgress.shown?.progress != nil
                            ? Text(NoopSyncProgress.shown?.progress ?? "") : Text(charging ? "charging" : syncing ? "syncing" : ""))
    }

    private var cell: some View {
        let row = upright ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 7))
        return row {
            // CSS uses gap:1 plus a 1pt left margin on the nub.
            // Inside Today's header capsule the battery is drawn at the eye-height of the icons
            // beside it (25 Oct 2026); everywhere else at its original size.
            let k: CGFloat = bare ? 1.23 : 1
            let outline = isLow ? tint : NoopHTMLColor.ink.opacity(bare ? 0.6 : 0.4)
            HStack(spacing: 2 * k) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3.4 * k, style: .continuous)
                        .strokeBorder(outline, lineWidth: bare ? 1.2 : 1)
                        .frame(width: 21 * k, height: 11 * k)
                    RoundedRectangle(cornerRadius: 2.2 * k, style: .continuous)
                        .fill(tint)
                        .frame(width: 18.6 * k * fillFraction, height: 8.6 * k)
                        .overlay { if charging && !reduceMotion { NoopChargeSweep() } }
                        .clipShape(RoundedRectangle(cornerRadius: 2.2 * k, style: .continuous))
                        .offset(x: 1.2 * k)
                    if charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 7.5 * k, weight: .black))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 0.6)
                            .frame(width: 21 * k, height: 11 * k)
                            .transition(.scale(scale: 0.3).combined(with: .opacity))
                    }
                }
                .noopAnimation(NoopMotion.dock, value: charging)
                .noopAnimation(NoopMotion.driftLonger, value: fillFraction)
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 1.5,
                    topTrailingRadius: 1.5
                )
                .fill(outline)
                .frame(width: 1.6 * k, height: 4.4 * k)
            }
            Text(percent.map { "\($0)%" } ?? "\u{2014}")
                .font(NoopHTMLFont.sans(upright ? NoopType.eyebrow : NoopType.caption, weight: .semibold))
                .tracking(-0.12)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(percent ?? 0)))
                .noopAnimation(.smooth(duration: 0.5), value: percent)
                .foregroundStyle(isLow ? tint : NoopHTMLColor.inkSoft)
        }
        .padding(.horizontal, upright ? 0 : 11)
        .frame(width: upright ? NoopHeaderButton<EmptyView>.side : nil,
               height: upright ? NoopHeaderButton<EmptyView>.side : NoopControlSize.small.height)
        .background(
            isLow ? NoopHTMLColor.warm.opacity(0.12) : Color.white.opacity(bare || upright ? 0 : 0.06),
            in: Capsule()
        )
        .overlay(
            Capsule().stroke(
                isLow ? NoopHTMLColor.warm.opacity(0.34) : Color.white.opacity(bare || upright ? 0 : 0.10),
                lineWidth: 0.5
            )
        )
        .modifier(NoopHeaderGlass(shape: Capsule(), on: upright))
        .overlay { if syncing { NoopSyncTrace(percent: NoopSyncProgress.shown?.percent) } }
        .noopAnimation(.easeInOut(duration: 0.3), value: syncing)
    }
}

/// A soft band of light running along a charging cell, left to right, every two seconds.
struct NoopChargeSweep: View {
    var body: some View {
        NoopAnimatedTimeline(minimumInterval: 1.0 / 30.0) { context in
            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) / 2
            // Ease in and out so the light gathers, crosses and leaves rather than ticking past.
            let x = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
            GeometryReader { geo in
                let band = max(8, geo.size.width * 0.7)
                LinearGradient(colors: [.white.opacity(0), .white.opacity(0.75), .white.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: band)
                    .offset(x: -band + (geo.size.width + band) * x)
                    .blendMode(.plusLighter)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A short green line circling a capsule, for as long as it is on screen. Still under Reduce Motion. While a backlog's
/// size is known (`percent`) the line stands still and is as long as the share read.
struct NoopSyncTrace: View {
    var percent: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1), h = max(geo.size.height, 1)
            let perimeter = 2 * (w - h) + .pi * h
            let length = perimeter * 0.22
            if let percent {
                Capsule().stroke(NoopHTMLColor.green.opacity(0.22), lineWidth: 1.6)
                Capsule().trim(from: 0, to: CGFloat(percent) / 100)
                    .stroke(NoopHTMLColor.green, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .noopAnimation(.easeOut(duration: 0.4), value: percent)
            } else if reduceMotion {
                Capsule().stroke(NoopHTMLColor.green.opacity(0.7), lineWidth: 1.4)
            } else {
                NoopAnimatedTimeline() { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.6) / 1.6) * perimeter
                    Capsule()
                        .stroke(NoopHTMLColor.green,
                                style: StrokeStyle(lineWidth: 1.6, lineCap: .round,
                                                   dash: [length, perimeter - length], dashPhase: -phase))
                        .shadow(color: NoopHTMLColor.green.opacity(0.6), radius: 3)
                }
            }
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

// MARK: - Cards, rows and controls

/// Apple's dark Settings values, used on Settings pages only.
enum NoopSettingsColor {
    static let card = Color(hex: 0x1C1C1E)
    static let secondary = Color(hex: 0x98989F)
    static let chevron = Color(hex: 0x636366)
    static let selected = Color(hex: 0x636366)
    static let track = Color(hex: 0x2C2C2E)
    static let on = Color(hex: 0x34C759)
    /// Notes under a section, and a dimmed row's icon: 4.8:1 on the card.
    static let note = Color(hex: 0x7F8A85)
    /// When a switch can work: 5.5:1 on the card.
    static let gate = Color(hex: 0x8B92AE)
    /// A row that deletes, as iOS draws one.
    static let destructive = Color(hex: 0xFF453A)
    /// Tile tints, as iOS colours its Settings icons.
    static let tileBlue = Color(hex: 0x0A84FF)
    static let tileGreen = Color(hex: 0x30D158)
}

/// One geometry for every Settings row, on the hub and on its pages.
enum NoopSettingsRow {
    static let minHeight: CGFloat = 52
    static let verticalPadding: CGFloat = 10
    static let tile: CGFloat = 29
    /// Between a row's tile and its title.
    static let spacing: CGFloat = 13
    /// A card of Settings rows.
    static let cardRadius: CGFloat = 22
    /// Tile plus the row's spacing: where a row's title starts, and where its separator starts.
    static let separatorInset: CGFloat = tile + 13
}

/// A Settings icon the way iOS draws them in dark mode: a coloured glyph on a dark, softly lit tile.
struct NoopSettingsTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 29
    /// A drawn logo from the asset catalog, for what SF Symbols doesn't have.
    var asset: String? = nil
    /// Pass as `symbol` to draw Biscuit's face instead of a glyph. A `NoopSettingsGlyph` raw value draws Aura's own icon.
    static let biscuitFace = "noop.biscuit.face"
    @Environment(\.noopRecipe) private var recipe

    var body: some View {
        let icon = glyph
            .foregroundStyle(LinearGradient(colors: [tint.opacity(0.88), tint], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
        Group {
            if recipe?.settings.tinted == true {
                icon.background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            } else {
                icon.noopSettingsTileGround(size: size)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        if symbol == Self.biscuitFace {
            // Biscuit's own face, the drawing the tab bar shows (not a paw).
            BiscuitStillView(framing: .head, eyes: NoopBiscuitStyle.shared.eyes).frame(width: size * 0.84, height: size * 0.84)
        } else if let drawing = NoopSettingsGlyph(rawValue: symbol) {
            drawing.drawn(size: size * 0.72)
        } else if let asset {
            Image(asset).resizable().scaledToFit().frame(width: size * 0.62, height: size * 0.62)
        } else {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: size * 0.58, weight: .medium))
        }
    }
}

extension View {
    /// The dark, softly lit tile behind a Settings icon.
    func noopSettingsTileGround(size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        return background(shape.fill(LinearGradient(colors: [Color(hex: 0x303032), Color(hex: 0x0E0E10)], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
    }
}

struct NoopHTMLCard<Content: View>: View {
    var radius: CGFloat = 22
    var padding: CGFloat = 16
    var tint: Color? = nil
    @ViewBuilder var content: Content
    @Environment(\.noopSettingsSurface) private var settingsSurface
    @Environment(\.noopTheme) private var theme

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardGround(
                RoundedRectangle(cornerRadius: settingsSurface ? theme.settingsCorner : radius, style: .continuous)
                    .fill(tint?.opacity(0.09) ?? (settingsSurface ? NoopSettingsColor.card : NoopHTMLColor.card)),
                // Without one, its rows bring the usual padding.
                inset: padding > 0 ? padding : NoopSpace.cardPadding
            )
            .noopCardRim(
                RoundedRectangle(cornerRadius: settingsSurface ? theme.settingsCorner : radius, style: .continuous)
                    .strokeBorder(tint?.opacity(0.22) ?? (settingsSurface ? .clear : NoopHTMLColor.border), lineWidth: 0.5)
            )
    }
}

/// Letter-spacing for small capital labels. Dropped in a language without capitals (Georgian), where
/// the label stays in its normal letters and the wide spacing only pulls the word apart.
extension Text {
    func noopCapsTracking(_ value: CGFloat) -> Text { tracking(String.noopHasCaps ? value : 0) }
}

extension View {
    func noopCapsTracking(_ value: CGFloat) -> some View { tracking(String.noopHasCaps ? value : 0) }
}

struct NoopSectionLabel: View {
    let text: String
    var color: Color = NoopHTMLColor.faint
    @Environment(\.noopSettingsSurface) private var settingsSurface
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopGlow) private var topic
    @Environment(\.noopKit) private var kit
    @Environment(\.noopRecipe) private var recipe
    /// The name of a section on the page, over its cards.
    var heading = false

    init(_ text: String, color: Color = NoopHTMLColor.faint, heading: Bool = false) {
        self.text = text
        self.color = color
        self.heading = heading
    }

    var body: some View {
        if recipe?.spaced == true, !settingsSurface {
            NoopKitWords(text: text.noopLocalized, heading: heading).layoutPriority(1).accessibilityAddTraits(.isHeader)
        } else if heading, let recipe, recipe.figures == .serif, !settingsSurface {
            NoopKitHeading(text).lineLimit(2).minimumScaleFactor(0.8).layoutPriority(1)
        } else {
            label
        }
    }

    private var label: some View {
        let line = settingsSurface || kit?.titles == .page || kit?.titles == .signed
        return Text(verbatim: line ? text.noopLocalized : text.noopLocalized.noopCaps)
            .font(!settingsSurface && line ? kit!.sectionTitle : settingsSurface ? .subheadline.weight(.semibold) : neon != nil ? NoopNeonType.words(NoopType.eyebrow, weight: .semibold) : NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
            .tracking(line || !String.noopHasCaps ? 0 : 1.2)
            .foregroundStyle(settingsSurface ? NoopSettingsColor.secondary : color == NoopHTMLColor.faint || heading && kit?.titlesInk == true ? kit.map { $0.titles == .toned && !heading ? $0.tone(topic ?? .neutral) : $0.titlesInk ? NoopHTMLColor.ink : $0.quiet } ?? (neon != nil ? NoopHTMLColor.copy : color) : color)
            // A label is one line: at large text it shrinks before it gives way to the row's detail.
            .lineLimit(1).minimumScaleFactor(0.8)
            .layoutPriority(1)
            .accessibilityAddTraits(.isHeader)
    }
}

struct NoopChevron: View {
    var color: Color = NoopHTMLColor.chevronDim
    @Environment(\.noopSettingsSurface) private var settingsSurface

    var body: some View {
        NoopFixedChevron(direction: .right, color: settingsSurface ? NoopSettingsColor.chevron : color)
    }
}

struct NoopFixedChevron: View {
    enum Direction { case left, right }
    let direction: Direction
    let color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            if direction == .left {
                path.move(to: CGPoint(x: 8.2, y: 2.2))
                path.addLine(to: CGPoint(x: 3.2, y: 7))
                path.addLine(to: CGPoint(x: 8.2, y: 11.8))
            } else {
                path.move(to: CGPoint(x: 3.8, y: 2.2))
                path.addLine(to: CGPoint(x: 8.8, y: 7))
                path.addLine(to: CGPoint(x: 3.8, y: 11.8))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 12, height: 14)
    }
}

struct NoopIconDisc: View {
    let symbol: String
    var color: Color = NoopHTMLColor.blue
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.38, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.11), in: Circle())
            .overlay(Circle().stroke(color.opacity(0.22), lineWidth: 0.5))
    }
}

struct NoopPill: View {
    let text: String
    var color: Color = NoopHTMLColor.blue
    var filled = false

    var body: some View {
        Text(text.noopLocalized)
            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(filled ? NoopHTMLColor.blueInk : color)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .frame(minHeight: 28)
            // A capsule on one line; a wrapped translation keeps the same ends instead of turning into a blob.
            .background(filled ? color : color.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .circular))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .circular).stroke(color.opacity(filled ? 0 : 0.26), lineWidth: 0.5))
    }
}

/// The app's text-button style, on NoopSystem's medium control: 40 pt, 15 pt label, the section accent
/// for primary. `NoopActionButton` is the same look as a ready-made view.
struct NoopHTMLButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, destructive }
    let kind: Kind
    var fullWidth = false

    @Environment(\.noopAccent) private var accent
    @Environment(\.noopRecipe) private var recipe

    func makeBody(configuration: Configuration) -> some View {
        let size = NoopControlSize.medium
        let foreground: Color = {
            switch kind {
            case .primary: accent.ink
            case .destructive: recipe?.page.red.map { Color(hex: $0) } ?? NoopHTMLColor.red
            case .quiet: accent.fill
            case .secondary: NoopHTMLColor.ink
            }
        }()
        let background: Color = {
            switch kind {
            case .primary: accent.fill
            case .destructive: NoopHTMLColor.red.opacity(0.12)
            case .secondary: Color.white.opacity(0.07)
            case .quiet: .clear
            }
        }()

        configuration.label
            .font(NoopHTMLFont.sans(size.text, weight: .semibold))
            .lineLimit(2).multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .quiet ? 0 : size.padding)
            .padding(.vertical, 6)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: size.height)
            .background(background, in: RoundedRectangle(cornerRadius: size.height / 2, style: .circular))
            .noopHitTarget()
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .noopAnimation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct NoopHTMLPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(NoopMinHitShape())
            .scaleEffect(configuration.isPressed ? 0.988 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            // Pressed at once on touch-down, eased only on release.
            .noopAnimation(configuration.isPressed ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A Settings row's press, as Apple's Settings draws it: a grey fill across the whole row on touch-down,
/// no shrink, fading out on release. The card clips it to its corners.
struct NoopSettingsRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background {
                Rectangle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.08 : 0))
                    .padding(.horizontal, -NoopSpace.cardPadding)
            }
            // On instantly at touch-down, off over 0.15 s.
            .animation(configuration.isPressed ? nil : .smooth(duration: 0.15), value: configuration.isPressed)
    }
}

extension View {
    /// Settings rows highlight; the same row elsewhere keeps the app's press.
    @ViewBuilder
    func noopRowPressStyle(settings: Bool) -> some View {
        if settings { buttonStyle(NoopSettingsRowPressStyle()) } else { buttonStyle(NoopHTMLPressStyle()) }
    }
}

struct NoopHTMLToggle: View {
    let isOn: Bool
    var color: Color = NoopHTMLColor.blue
    var action: () -> Void

    /// Drawn as Aura's one switch; `color` is kept for callers and no longer changes the look.
    var body: some View { NoopSwitch(isOn: isOn, action: action) }
}

// MARK: - Graphic primitives

// MARK: - App-icon artwork shared with the live orbs

/// The cyan sphere used by Breathe. The screen and icon use one drawing primitive; the icon's
/// palette is the flattened, top-of-inhale treatment specified by the final five-icon sheet.
struct NoopBreatheSphereArtwork: View {
    enum Treatment { case screen, icon }

    let treatment: Treatment
    let diameter: CGFloat
    var shadowBlur: CGFloat = 0
    var shadowY: CGFloat = 0
    var shadowOpacity: Double = 0
    @Environment(\.noopNeon) private var neon

    var body: some View {
        let icon = treatment == .icon
        let center = icon ? UnitPoint(x: 0.42, y: 0.36) : UnitPoint(x: 0.38, y: 0.32)
        let farthestX = max(center.x, 1 - center.x)
        let farthestY = max(center.y, 1 - center.y)
        let farthestCorner = diameter * sqrt(farthestX * farthestX + farthestY * farthestY)

        Circle()
            .fill(
                RadialGradient(
                    stops: icon
                        ? [
                            .init(color: Color(hex: 0xE4F6FF), location: 0),
                            .init(color: NoopHTMLColor.blueLight, location: 0.50),
                            .init(color: NoopHTMLColor.blue, location: 1)
                        ]
                        : neon != nil ? [
                            // The violet blue of Neon's breathing card.
                            .init(color: Color(hex: 0x5163CC), location: 0),
                            .init(color: Color(hex: 0x2D3A9E), location: 0.55),
                            .init(color: Color(hex: 0x24196C), location: 1)
                        ] : [
                            .init(color: Color(hex: 0x9FE2FB), location: 0),
                            .init(color: Color(hex: 0x2FB2F0), location: 0.55),
                            .init(color: Color(hex: 0x0A5F92), location: 1)
                        ],
                    center: center,
                    startRadius: 0,
                    endRadius: farthestCorner
                )
            )
            .frame(width: diameter, height: diameter)
            .shadow(
                color: Color(hex: neon == nil ? 0x0B6FA8 : 0x4A3FD0).opacity(shadowOpacity),
                radius: shadowBlur / 2,
                y: shadowY
            )
    }
}

/// Svea's small lit blob. The alternate icon scales this same source and composes the bloom inside
/// the tile; the gate's large hollow aura remains its own, deliberately different drawing.
struct NoopSveaBlobArtwork: View {
    let diameter: CGFloat
    /// Light centre, body and dark rim; Svea's own night violet unless an icon asks for another.
    var colors: (light: Color, body: Color, rim: Color) = (Color(hex: 0xDDE3F6), NoopHTMLColor.night, Color(hex: 0x4A56A8))

    var body: some View {
        let center = UnitPoint(x: 0.44, y: 0.38)
        let farthestX = max(center.x, 1 - center.x)
        let farthestY = max(center.y, 1 - center.y)

        NoopA4BlobShape(radii: .init(
            tlx: 0.58, tly: 0.49,
            trx: 0.42, try_: 0.55,
            brx: 0.46, bry: 0.45,
            blx: 0.54, bly: 0.51
        ))
        .fill(
            RadialGradient(
                stops: [
                    .init(color: colors.light, location: 0),
                    .init(color: colors.body, location: 0.58),
                    .init(color: colors.rim, location: 1)
                ],
                center: center,
                startRadius: 0,
                endRadius: diameter * sqrt(farthestX * farthestX + farthestY * farthestY)
            )
        )
        .frame(width: diameter, height: diameter)
    }
}

/// A settings-style icon: a white mark on a small lit tile of its own colour, the way the system's own
/// settings tell one row from the next at a glance. A very light tint takes a dark mark.
struct NoopIconTile<Mark: View>: View {
    let tint: Color
    var size: CGFloat = 30
    @ViewBuilder let mark: (Color) -> Mark
    @Environment(\.noopSettingsSurface) private var settingsSurface

    private var ink: Color {
        var white: CGFloat = 0
        UIColor(tint).getWhite(&white, alpha: nil)
        return white > 0.72 ? Color(hex: 0x0F1312) : .white
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        if settingsSurface {
            mark(tint)
                .frame(width: NoopSettingsRow.tile, height: NoopSettingsRow.tile)
                .noopSettingsTileGround(size: NoopSettingsRow.tile)
                .accessibilityHidden(true)
        } else {
        mark(ink)
            .frame(width: size, height: size)
            .background(shape.fill(LinearGradient(colors: [tint.opacity(0.82), tint], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.32), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.5))
            .shadow(color: tint.opacity(0.22), radius: size * 0.16, y: size * 0.06)
            .accessibilityHidden(true)
        }
    }
}

extension NoopIconTile where Mark == AnyView {
    init(symbol: String, tint: Color, size: CGFloat = 30) {
        self.init(tint: tint, size: size) { ink in
            // A Settings row wears Aura's own drawn icon.
            if let glyph = NoopSettingsGlyph(rawValue: symbol) { return AnyView(glyph.drawn(size: size * 0.7).foregroundStyle(ink)) }
            return AnyView(Image(systemName: symbol).font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(ink))
        }
    }
}

enum NoopAppIconChoice: String, CaseIterable, Identifiable {
    /// The default from 12.3.0: the Aura ring in ice with a glowing snowflake at its centre,
    /// snow falling in front of and behind it. Skies, the 12.2.3 default, Dusk, the 12.1.6 one, and Spooky, the 12.1.x one,
    /// are alternates.
    case winter = "Winter"
    case skies = "Skies"
    case dusk = "Dusk"
    case spooky = "Spooky"
    case titanium = "Titanium"
    case aura = "Aura"
    /// The Aura ring in Fitness lime and in Sleep violet (6 Nov 2026, asked for by testers).
    case volt = "Volt"
    /// The Aura ring in flat white on pure black: no glow, no gradient, no shine (asked for by a tester, 9 Nov 2026).
    case mono = "Mono"
    case navy = "Navy"
    case breathe = "Breathe"
    case orb = "Orb"
    /// Svea's orb in the You pink, Aura's green and Aura's blue (6 Nov 2026).
    case orbRose = "Rose"
    case orbMint = "Mint"
    case orbSky = "Sky"
    case ember = "Ember"
    case frost = "Frost"
    case aurora = "Aurora"
    /// The Aura ring in crema on espresso: only for supporters.
    case crema = "Crema"

    var id: String { rawValue }

    /// The chest item that unlocks this icon; nil for those everyone has.
    var wonWith: String? {
        switch self {
        case .ember: "icon-ember"
        case .frost: "icon-frost"
        case .aurora: "icon-aurora"
        case .crema: "icon-crema"
        default: nil
        }
    }

    /// The flame a won icon shows.
    var flame: NoopFlameSkin? {
        switch self {
        case .ember: .ember
        case .frost: NoopFlameSkin.named("ice")
        case .aurora: NoopFlameSkin.named("aurora")
        default: nil
        }
    }

    /// What the picker offers: won icons appear only once a chest has given them.
    static func available(owned: [String]) -> [Self] {
        allCases.filter { c in c.wonWith.map(owned.contains) ?? true }
    }

    var alternateIconName: String? {
        switch self {
        case .titanium: "AppIcon-Titanium"
        case .spooky: "AppIcon-Spooky"
        case .aura: "AppIcon-Aura"
        case .volt: "AppIcon-Volt"
        case .mono: "AppIcon-Mono"
        case .crema: "AppIcon-Crema"
        case .winter: nil
        case .skies: "AppIcon-Skies"
        case .dusk: "AppIcon-Dusk"
        case .navy: "AppIcon-Navy"
        case .breathe: "AppIcon-Breathe"
        case .orb: "AppIcon-Orb"
        case .orbRose: "AppIcon-Rose"
        case .orbMint: "AppIcon-Mint"
        case .orbSky: "AppIcon-Sky"
        case .ember: "AppIcon-Ember"
        case .frost: "AppIcon-Frost"
        case .aurora: "AppIcon-Aurora"
        }
    }

    var detail: String {
        switch self {
        case .titanium: "Titanium · the one that matches the strap"
        case .spooky: String(localized: "Spooky · the Halloween one")
        case .aura: "Aura · on the app’s own ground with the bloom"
        case .volt: "Volt · the Aura ring in Fitness lime"
        case .mono: String(localized: "Mono · the ring in white on black, nothing else")
        case .winter: String(localized: "Winter · the snowy one, the default")
        case .skies: String(localized: "Skies · the weather one")
        case .dusk: String(localized: "Dusk · the Aura ring in Sleep violet")
        case .navy: "Navy · the blue alternate you already had"
        case .breathe: "Breathe · the today orb, caught mid-breath"
        case .orb: "Orb · Svea, rendered from the app’s own drawing"
        case .orbRose: "Rose · Svea’s orb in the You pink"
        case .orbMint: "Mint · Svea’s orb in Aura’s green"
        case .orbSky: "Sky · Svea’s orb in Aura blue"
        case .ember: "Ember · won from a chest"
        case .frost: "Frost · won from a chest"
        case .aurora: "Aurora · won from a chest"
        case .crema: String(localized: "Crema · for supporters")
        }
    }

    static var current: Self {
        switch UIApplication.shared.alternateIconName {
        case "AppIcon-Aura": .aura
        case "AppIcon-Volt": .volt
        case "AppIcon-Mono": .mono
        case "AppIcon-Skies": .skies
        case "AppIcon-Dusk": .dusk
        case "AppIcon-Spooky": .spooky
        case "AppIcon-Titanium": .titanium
        case "AppIcon-Navy": .navy
        case "AppIcon-Breathe": .breathe
        case "AppIcon-Orb": .orb
        case "AppIcon-Rose": .orbRose
        case "AppIcon-Mint": .orbMint
        case "AppIcon-Sky": .orbSky
        case "AppIcon-Ember": .ember
        case "AppIcon-Frost": .frost
        case "AppIcon-Aurora": .aurora
        case "AppIcon-Crema": .crema
        default: .winter
        }
    }
}

enum NoopAppIconAppearance: CaseIterable {
    case standard
    case dark

    var exportSuffix: String {
        switch self {
        case .standard: ""
        case .dark: "-Dark"
        }
    }
}

/// The exact five-up artwork used by Settings and by the DEBUG asset exporter. Breathe and Orb
/// compose the same sphere/blob primitives as their in-app counterparts, which prevents a second
/// hand-maintained orb from drifting away from the app.
struct NoopAppIconArtwork: View {
    let choice: NoopAppIconChoice
    var appearance: NoopAppIconAppearance = .standard

    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                ground(size)
                switch choice {
                case .spooky:
                    Image("IconSpooky").resizable().scaledToFill()
                case .winter:
                    Image("IconWinter").resizable().scaledToFill()
                case .skies:
                    Image("IconSkies").resizable().scaledToFill()
                case .titanium, .aura, .volt, .dusk, .mono, .crema:
                    instrument(size)
                case .navy:
                    if appearance == .dark {
                        instrument(size)
                    } else {
                        Image("NavyTitanium")
                            .resizable()
                            .interpolation(.high)
                            .frame(width: size, height: size)
                    }
                case .breathe:
                    breathingOrb(size)
                case .orb, .orbRose, .orbMint, .orbSky:
                    sveaOrb(size)
                case .ember, .frost, .aurora:
                    NoopTierFlame(skin: choice.flame ?? .ember, size: size * 0.62)
                }
            }
            .frame(width: size, height: size)
            .clipped()
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func ground(_ size: CGFloat) -> some View {
        if appearance == .dark {
            // iOS supplies the dark Home Screen ground. Keeping our variant transparent lets that
            // system surface show through while the icon's identity and exact geometry stay ours.
            Color.clear
        } else {
            switch choice {
            case .spooky, .mono, .skies, .winter:
                Color.black
            case .titanium:
                NoopCSSLinearGradient(
                    stops: [
                        .init(color: Color(hex: 0xE7E3DA), location: 0),
                        .init(color: Color(hex: 0xC2BCB0), location: 0.38),
                        .init(color: Color(hex: 0xDAD5CA), location: 0.58),
                        .init(color: Color(hex: 0xA49E92), location: 1)
                    ],
                    degrees: 147
                )
            case .aura:
                iconRadial(
                    size: size,
                    center: UnitPoint(x: 0.40, y: 0.34),
                    stops: [
                        .init(color: Color(hex: 0x1D2E38), location: 0),
                        .init(color: Color(hex: 0x0C1216), location: 0.46),
                        .init(color: Color(hex: 0x060808), location: 1)
                    ]
                )
            case .volt:
                iconRadial(
                    size: size,
                    center: UnitPoint(x: 0.40, y: 0.34),
                    stops: [
                        .init(color: Color(hex: 0x252D16), location: 0),
                        .init(color: Color(hex: 0x10130B), location: 0.46),
                        .init(color: Color(hex: 0x070806), location: 1)
                    ]
                )
            case .crema:
                iconRadial(
                    size: size,
                    center: UnitPoint(x: 0.40, y: 0.34),
                    stops: [
                        .init(color: Color(hex: 0x3A2618), location: 0),
                        .init(color: Color(hex: 0x1A110A), location: 0.46),
                        .init(color: Color(hex: 0x0A0705), location: 1)
                    ]
                )
            case .dusk:
                iconRadial(
                    size: size,
                    center: UnitPoint(x: 0.40, y: 0.34),
                    stops: [
                        .init(color: Color(hex: 0x22243C), location: 0),
                        .init(color: Color(hex: 0x0E0F1A), location: 0.46),
                        .init(color: Color(hex: 0x06070A), location: 1)
                    ]
                )
            case .navy:
                Color.clear
            case .breathe:
                iconRadial(
                    size: size,
                    center: UnitPoint(x: 0.44, y: 0.36),
                    stops: [
                        .init(color: Color(hex: 0x0E2430), location: 0),
                        .init(color: Color(hex: 0x071016), location: 0.52),
                        .init(color: Color(hex: 0x04080B), location: 1)
                    ]
                )
            case .orb, .orbRose, .orbMint, .orbSky:
                iconRadial(
                    size: size,
                    center: UnitPoint(x: 0.44, y: 0.36),
                    stops: [
                        .init(color: Color(hex: 0x161B28), location: 0),
                        .init(color: Color(hex: 0x0A0C12), location: 0.52),
                        .init(color: Color(hex: 0x06070A), location: 1)
                    ]
                )
            case .ember, .frost, .aurora:
                iconRadial(
                    size: size,
                    center: UnitPoint(x: 0.5, y: 0.52),
                    stops: [
                        .init(color: (choice.flame?.glow ?? .white).opacity(0.28), location: 0),
                        .init(color: Color(hex: 0x0F1312), location: 0.62),
                        .init(color: Color(hex: 0x070909), location: 1)
                    ]
                )
            }
        }
    }

    private func iconRadial(size: CGFloat, center: UnitPoint, stops: [Gradient.Stop]) -> some View {
        let farthestX = max(center.x, 1 - center.x)
        let farthestY = max(center.y, 1 - center.y)
        return Rectangle()
            .fill(
                RadialGradient(
                    stops: stops,
                    center: center,
                    startRadius: 0,
                    endRadius: size * sqrt(farthestX * farthestX + farthestY * farthestY)
                )
            )
            .frame(width: size, height: size)
    }

    private func instrument(_ size: CGFloat) -> some View {
        let glowColor: Color? = switch choice {
        case .aura: NoopHTMLColor.blue
        case .volt: NoopHTMLColor.volt
        case .dusk: NoopHTMLColor.night
        case .crema: Color(hex: 0xE3A867)
        default: nil
        }
        let glow = glowColor != nil
        return ZStack {
            NoopInstrumentArc(choice: choice, appearance: appearance)
                .frame(width: size, height: size)
                .shadow(
                    color: glow ? (glowColor ?? .clear).opacity(appearance == .dark ? 0.56 : 0.70) : .clear,
                    radius: glow ? size * 0.045 : 0
                )

            Circle()
                .fill(instrumentCoreColor)
                .frame(width: size * 0.18, height: size * 0.18)
                .shadow(
                    color: glow ? (glowColor ?? .clear).opacity(appearance == .dark ? 0.56 : 0.70) : .clear,
                    radius: glow ? size * 0.045 : 0
                )
        }
    }

    private var instrumentCoreColor: Color {
        switch (choice, appearance) {
        case (.aura, _): NoopHTMLColor.blueLight
        case (.volt, _): Color(hex: 0xE6F79A)
        case (.dusk, _): Color(hex: 0xC4CCF2)
        case (.mono, _): .white
        case (.crema, _): Color(hex: 0xF7E4C8)
        case (.navy, .dark): Color(hex: 0xE8B84B)
        case (.titanium, .dark): Color(hex: 0xDAD5CA)
        default: NoopHTMLColor.blue
        }
    }

    private func breathingOrb(_ size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: NoopHTMLColor.blue.opacity(0.50), location: 0),
                            .init(color: NoopHTMLColor.blue.opacity(0), location: 0.68),
                            .init(color: .clear, location: 1)
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: size * 0.66 / 2 * sqrt(2)
                    )
                )
                .frame(width: size * 0.66, height: size * 0.66)

            Circle()
                .stroke(NoopHTMLColor.blueLight, lineWidth: max(2, size * 0.055))
                .frame(width: size * 0.78, height: size * 0.78)

            NoopBreatheSphereArtwork(treatment: .icon, diameter: size * 0.40)
        }
    }

    /// The orb's colours: Svea's night violet, or the pink and green variants.
    private var orbColors: (light: Color, body: Color, rim: Color) {
        switch choice {
        case .orbRose: (Color(hex: 0xFBE4EA), NoopHTMLColor.blush, Color(hex: 0x9C3F56))
        case .orbMint: (Color(hex: 0xDDF8EA), Color(hex: 0x5FD8A0), Color(hex: 0x1E7A53))
        case .orbSky: (Color(hex: 0xE0F3FC), Color(hex: 0x4FB8EC), Color(hex: 0x0B6591))
        default: (Color(hex: 0xDDE3F6), NoopHTMLColor.night, Color(hex: 0x4A56A8))
        }
    }

    private func sveaOrb(_ size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: orbColors.body.opacity(0.42), location: 0),
                            .init(color: orbColors.body.opacity(0), location: 0.66),
                            .init(color: .clear, location: 1)
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: size * 0.84 / 2 * sqrt(2)
                    )
                )
                .frame(width: size * 0.84, height: size * 0.84)

            NoopSveaBlobArtwork(diameter: size * 0.50, colors: orbColors)
        }
    }
}

private struct NoopInstrumentArc: View {
    let choice: NoopAppIconChoice
    let appearance: NoopAppIconAppearance

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let stroke = side * 0.135
            let centerRadius = side * 0.39 - stroke / 2
            let dabRadius = stroke / 2
            let steps = max(240, Int(side * 1.65))
            let palette: [UInt32]
            switch (choice, appearance) {
            case (.aura, _):
                palette = [0x9BDDF8, 0x17A2E6, 0x0B6591]
            case (.volt, _):
                palette = [0xEDFBAE, 0xD2F04A, 0x6F8A16]
            case (.dusk, _):
                palette = [0xD3D9F8, 0x8B99D6, 0x46508F]
            case (.mono, _):
                palette = [0xFFFFFF, 0xFFFFFF]
            case (.crema, _):
                palette = [0xFBEBD3, 0xDDA566, 0x8C5A2C]
            case (.navy, .dark):
                palette = [0xFCEBA8, 0xE8B84B, 0xC8902F]
            case (.titanium, .dark):
                palette = [0xF4F0E6, 0xB8B0A2, 0x736E66]
            default:
                palette = [0x4A453C, 0x2A2720, 0x171510]
            }

            for index in 0...steps {
                let t = Double(index) / Double(steps)
                // The repo generator's exact family geometry: 302° of ink with round caps, the
                // 58° cap-centre gap symmetrical about twelve o'clock.
                let degrees = 241 - 302 * t
                let radians = degrees * Double.pi / 180
                let point = CGPoint(
                    x: center.x + centerRadius * cos(radians),
                    y: center.y + centerRadius * sin(radians)
                )
                let color = interpolate(palette, t)
                context.fill(
                    Path(ellipseIn: CGRect(
                        x: point.x - dabRadius,
                        y: point.y - dabRadius,
                        width: stroke,
                        height: stroke
                    )),
                    with: .color(color)
                )
            }
        }
    }

    private func interpolate(_ colors: [UInt32], _ t: Double) -> Color {
        let segment = min(colors.count - 2, Int(t * Double(colors.count - 1)))
        let local = t * Double(colors.count - 1) - Double(segment)
        func channel(_ hex: UInt32, _ shift: UInt32) -> Double {
            Double((hex >> shift) & 0xff) / 255
        }
        let a = colors[segment]
        let b = colors[segment + 1]
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * local }
        return Color(
            .sRGB,
            red: mix(channel(a, 16), channel(b, 16)),
            green: mix(channel(a, 8), channel(b, 8)),
            blue: mix(channel(a, 0), channel(b, 0)),
            opacity: 1
        )
    }
}

#if DEBUG
@MainActor
enum NoopAppIconAssetExporter {
    static func exportIfRequested() {
        guard CommandLine.arguments.contains("--export-noop-icons") else { return }
        DispatchQueue.main.async {
            let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("NoopIconExports", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for choice in NoopAppIconChoice.allCases {
                for appearance in NoopAppIconAppearance.allCases {
                    let view = NoopAppIconArtwork(choice: choice, appearance: appearance)
                        .frame(width: 1024, height: 1024)
                        .environment(\.colorScheme, appearance == .dark ? .dark : .light)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 1
                    renderer.isOpaque = appearance == .standard
                    renderer.proposedSize = ProposedViewSize(width: 1024, height: 1024)
                    guard let data = renderer.uiImage?.pngData() else { continue }
                    let name = "AppIcon-\(choice.rawValue)\(appearance.exportSuffix)-1024.png"
                    try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
                }
            }
        }
    }
}
#endif

struct NoopProgressBar: View {
    var progress: Double
    var color: Color = NoopHTMLColor.blue
    var height: CGFloat = 7
    var trackOpacity: Double = 0.06
    @Environment(\.noopKit) private var kit

    var body: some View {
        if kit?.dotted == true { NoopKitDotAmount(fill: progress) } else { bar }
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(trackOpacity))
                Capsule().fill(color).frame(width: geo.size.width * max(0, min(1, progress)))
            }
        }
        .frame(height: height)
    }
}

// MARK: - Bottom-sheet surface

/// Low-intensity visual-effect blur matching CSS `backdrop-filter: blur(3px)` without
/// cross-fading the sharp background back over the blur.
struct NoopBackdropBlur: UIViewRepresentable {
    let style: UIBlurEffect.Style
    let intensity: CGFloat

    final class Coordinator {
        var animator: UIViewPropertyAnimator?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: nil)
        // Reduce Transparency: a plain dimming instead of the blur; callers lay their own dark scrim on top.
        if context.environment.accessibilityReduceTransparency {
            view.backgroundColor = UIColor(white: 0, alpha: 0.3)
            return view
        }
        let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) {
            view.effect = UIBlurEffect(style: style)
        }
        animator.fractionComplete = min(max(intensity, 0), 1)
        context.coordinator.animator = animator
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        context.coordinator.animator?.fractionComplete = min(max(intensity, 0), 1)
    }

    static func dismantleUIView(_ view: UIVisualEffectView, coordinator: Coordinator) {
        coordinator.animator?.stopAnimation(true)
        coordinator.animator = nil
    }
}

struct NoopBottomSheet<Content: View>: View {
    let title: String
    let dismiss: () -> Void
    let showsDone: Bool
    @ViewBuilder var content: Content
    @Environment(\.noopWindow) private var window

    init(
        title: String,
        dismiss: @escaping () -> Void,
        showsDone: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.dismiss = dismiss
        self.showsDone = showsDone
        self.content = content()
    }

    var body: some View {
        GeometryReader { proxy in
            // On a wide window the sheet keeps a reading width: after the fold where the window splits.
            let column = window.readingColumn(in: proxy)
            let viewportWidth = column.width
            ZStack(alignment: .bottom) {
                NoopBackdropBlur(style: .regular, intensity: 0.18)
                Color(hex: 0x040605, alpha: 0.66)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)

                VStack(spacing: 16) {
                    NoopSheetGrabber()
                        .padding(.top, 10)
                    HStack {
                        Text(title.noopLocalized)
                            .font(NoopHTMLFont.sheetTitle)
                            .foregroundStyle(NoopHTMLColor.ink)
                        Spacer()
                        if showsDone {
                            Button("Done", action: dismiss)
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.blue)
                        }
                    }
                    content
                }
                .frame(width: max(0, viewportWidth - 40))
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .background(NoopHTMLColor.card, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
                .overlay(alignment: .top) {
                    UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                        .stroke(NoopHTMLColor.borderStrong, lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.6), radius: 22, y: -8)
                .noopDragToDismiss(dismiss)
                .offset(x: column.shift)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        // Extend the dimmer and sheet through the device chrome, but continue respecting the
        // keyboard so goal fields and their save action cannot be covered while editing.
        .ignoresSafeArea(.container, edges: .all)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// `.plain`, but the whole frame takes the tap. A plain button only hit-tests its drawn pixels, so a
/// row whose title is short could not be tapped in the empty space beside it — on the You page,
/// "Your journey" ignored every tap that missed its eleven letters.
struct NoopPlainHitStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(NoopMinHitShape())
            // Dim while held, at once; back with a short ease.
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(configuration.isPressed ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}


/// Drag a sheet down to put it away, as an iOS sheet does: it follows the finger (resisting upward),
/// and a pull of 110 pt or a downward flick dismisses; anything less springs back. Owner request,
/// 21 Oct 2026 — the + sheets could only be closed by tapping outside them.
private struct NoopDragToDismiss: ViewModifier {
    let dismiss: () -> Void
    @State private var drag: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(y: drag)
            .gesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { value in
                        let dy = value.translation.height
                        // Down follows the finger; up gives a little and stops, so the sheet feels held.
                        drag = dy > 0 ? dy : -sqrt(-dy) * 2
                    }
                    .onEnded { value in
                        if value.translation.height > 110 || value.predictedEndTranslation.height > 260 {
                            noopWithAnimation(.timingCurve(0.22, 0.61, 0.36, 1, duration: 0.24)) { drag = 900 }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                dismiss()
                                drag = 0
                            }
                        } else {
                            noopWithAnimation(NoopMotion.pop) { drag = 0 }
                        }
                    }
            )
    }
}

// MARK: - Sheets: one engine

/// Noop sheets carry no grabber (25 Oct 2026); they still swipe down to close, and those with a header
/// carry `NoopCloseButton`. Overlay sheets that place one in their stack get nothing.
struct NoopSheetGrabber: View {
    var body: some View { EmptyView() }
}

/// Every native sheet in the app: no grabber, the canvas behind it,
/// the same corner radius, and the system's own swipe-down to close (never disabled unless saving).
/// How many full-height sheets are open. The pages under them rest their clocks (`NoopSheetCoverState`)
/// while one covers them: the sheet's glass blurs the page every frame it changes, and an orb or sky drawing at
/// 60 fps under it made sheets open, scroll and close with hitches.
@MainActor
final class NoopSheetCover {
    static let shared = NoopSheetCover()
    private var count = 0
    private var pending: Task<Void, Never>?
    /// How long a sheet takes to rise. What must wait for the sheet to stand still waits this long.
    static let rise = Duration.milliseconds(450)
    /// The pages rest only once the sheet has risen: resting them as it starts made the rise hitch.
    func opened() {
        count += 1
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: Self.rise)
            guard !Task.isCancelled, self.count > 0 else { return }
            NoopSheetCoverState.shared.set(true)
        }
    }
    func closed() {
        count = max(0, count - 1)
        if count == 0 { pending?.cancel(); NoopSheetCoverState.shared.set(false) }
    }
}

private struct NoopSheetStyle: ViewModifier {
    let detents: Set<PresentationDetent>
    @Environment(\.noopAccent) private var accent
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    func body(content: Content) -> some View {
        content
            // A sheet has no Glow of its own yet, wherever it is opened from.
            .environment(\.noopGlow, nil).environment(\.noopOutline, false).environment(\.noopNeon, nil)
            // Its cards and titles are the theme's; read here, as a sheet can hang outside the page that sets it.
            .environment(\.noopRecipe, theme.recipe).environment(\.noopTheme, theme).environment(\.noopKitClosed, true)
            .transformEnvironment(\.noopPageFamily) { if $0 == .glow { $0 = .noop } }
            .presentationDetents(detents)
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(32)
            .modifier(NoopSheetPlacement())
            // The canvas with its section's colour glowing at the top, as the section's pages do: a sheet reads as
            // part of the page it came from. Screens paint `NoopCanvasFill`,
            // which is clear in a sheet, so this shows behind every one of them.
            .presentationBackground {
                // The section's colour across the whole sheet, deeper at the top (12 Nov 2026: every sheet
                // reads as its page's room, as the metric sheet first did), over the page frosted behind it.
                // A theme with pages of its own draws its page instead.
                NoopSheetGround { NoopFrostedSheetFill(tint: accent.fill) }
            }
            .environment(\.noopInSheet, true)
            // A sheet with two heights is pulled taller from its content, as iOS's own; with one it only scrolls.
            .presentationContentInteraction(detents.count > 1 ? .resizes : .scrolls)
            // A sheet covers the tab bar, so its pages must not fade for it.
            .environment(\.noopTabBarCover, 0)
            // A sheet opened from Today keeps its own soft top edge.
            .environment(\.noopTopEdgeAfter, 6)
            // The sheet's own drawing runs; only the page beneath rests.
            .environment(\.noopPageHidden, false)
            .environment(\.noopOnSheet, true)
            .onAppear { if detents.contains(.large) { NoopSheetCover.shared.opened() } }
            .onDisappear { if detents.contains(.large) { NoopSheetCover.shared.closed() } }
            // A toast raised in a sheet shows in it, not hidden on the page beneath.
            .noopToastHost(bottom: 24)
            .modifier(NoopSheetStackHost())
    }
}

/// Which side of the fold a sheet takes on a split window: the side away from what opened it, so it stands in
/// for that pane and the other one stays whole. After the fold unless a pane says otherwise.
enum NoopSheetSide { case leading, trailing }

extension EnvironmentValues {
    @Entry var noopSheetSide: NoopSheetSide = .trailing
}

extension EnvironmentValues {
    /// In a sheet beside the closed iPhone Duo's status column: the column's width, kept clear by what stands beside
    /// its items at the sheet's top. Zero elsewhere.
    @Entry var noopSheetShoulder: CGFloat = 0
}

extension View {
    /// Keeps a sheet's top row clear of the closed iPhone Duo's status items (`noopSheetShoulder`); nothing elsewhere.
    func noopSheetShoulder(_ on: Bool = true) -> some View { modifier(NoopSheetShoulder(on: on)) }
}

private struct NoopSheetShoulder: ViewModifier {
    let on: Bool
    @Environment(\.noopSheetShoulder) private var shoulder

    func body(content: Content) -> some View {
        content.padding(.trailing, on ? shoulder : 0)
    }
}

extension View {
    /// The pane placement of Aura's sheets, for a sheet that sets its own look (Svea's chat in a sheet).
    func noopSheetPane() -> some View { modifier(NoopSheetPlacement()) }
}

/// On a split window a sheet is one pane of the spread: it takes the side `noopSheetSide` names, as wide as that
/// side up to the fold, never a card across the crease and never wider than its half (the trailing sheet covered the
/// fold and cut the hero beside it mid-word). Elsewhere the system's own.
private struct NoopSheetPlacement: ViewModifier {
    @Environment(\.noopWindow) private var window
    @Environment(\.noopSheetSide) private var side

    func body(content: Content) -> some View {
        // Only a split window gets a placement and a size; a phone keeps the system's sheet untouched.
        if #available(iOS 27.0, *), let width = window.sheetWidth(side) {
            content
                // A sheet after the fold runs over the status column: its inset ended the cards about 75 pt before
                // the sheet's edge (Duo review, 17 Dec 2026). The sheet's own margins hold on both sides instead.
                .ignoresSafeArea(.container, edges: .horizontal)
                // The pane sheet floats above the screen's bottom edge, and the last card of a list ended under its
                // rounded foot (Smart alarm's Timer, Heart's HRV row; Duo review, 18 Dec 2026): room under it.
                .contentMargins(.bottom, NoopSpace.xl, for: .scrollContent)
                .presentationPlacement(side == .leading ? .leading : .trailing)
                .presentationSizing(NoopPaneSizing(width: width))
        } else if window.column > 0 {
            // Beside the closed iPhone Duo's status column a sheet runs the full width: the column's items (camera,
            // clock, Wi-Fi) sit only at its top, and kept clear down the whole height the sheet left an empty strip
            // beside its chart and buttons. What stands beside those items keeps clear of them
            // through `noopSheetShoulder` (the header, a metric's figures).
            content
                .ignoresSafeArea(.container, edges: .horizontal)
                .environment(\.noopSheetShoulder, window.column)
        } else {
            // A phone keeps the system's sheet as it is.
            content
        }
    }
}

/// The system's own sheet size, held to the width of one side of the fold.
@available(iOS 18.0, *)
private struct NoopPaneSizing: PresentationSizing {
    let width: CGFloat

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: width, height: AutomaticPresentationSizing.automatic.proposedSize(for: root, context: context).height)
    }
}

// MARK: - Zoom into a shell sheet

private struct NoopShellZoomKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }

extension EnvironmentValues {
    /// The shell's namespace, for a row whose sheet the shell presents: the row grows into that sheet.
    var noopShellZoom: Namespace.ID? {
        get { self[NoopShellZoomKey.self] }
        set { self[NoopShellZoomKey.self] = newValue }
    }
}

extension View {
    /// Marks the row a shell sheet grows out of. `id` matches the one the shell gives the sheet.
    func noopShellZoomSource(_ id: String) -> some View { modifier(NoopShellZoomSource(id: id)) }
}

/// A shell sheet that grows out of the card it was opened from (`NoopNavigation.sheetZoom`), Apple's zoom. A sheet
/// opened another way keeps its usual rise, so it never grows out of a card that was not touched.
struct NoopShellZoomInto: ViewModifier {
    let id: String
    let navigation: NoopNavigation
    let namespace: Namespace.ID

    @ViewBuilder func body(content: Content) -> some View {
        if navigation.sheetZoom == id {
            content.zoomDestination(id: id, namespace: namespace).onDisappear { navigation.sheetZoom = nil }
        } else {
            content
        }
    }
}

private struct NoopShellZoomSource: ViewModifier {
    let id: String
    @Environment(\.noopShellZoom) private var zoom

    @ViewBuilder func body(content: Content) -> some View {
        if let zoom { content.zoomSource(id: id, namespace: zoom) } else { content }
    }
}

// MARK: - Push origin

/// Holds the on-screen frame of a ring or tile without redrawing its owner as the page scrolls.
final class NoopPushOriginBox { var frame: CGRect = .zero }

extension View {
    /// Keeps `box` at this view's frame on screen, for `NoopNavigation.pushOriginFrame`.
    func noopTracksFrame(_ box: NoopPushOriginBox) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { box.frame = $0 }
    }
}

/// A card that opens a page: the page grows out of the card, and back shrinks it there (11 Nov 2026).
/// `open` pushes the route from the card's frame.
struct NoopOriginCard<Content: View>: View {
    let navigation: NoopNavigation
    @ViewBuilder let content: (_ open: @escaping (NoopRoute) -> Void) -> Content
    @State private var box = NoopPushOriginBox()

    var body: some View {
        content { route in
            navigation.pushOriginFrame = box.frame
            navigation.push(route)
        }
        .noopTracksFrame(box)
    }
}

// MARK: - Canvas

private struct NoopInSheetKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True inside a full sheet (`noopSheet`), which paints the canvas and its glow itself.
    var noopInSheet: Bool {
        get { self[NoopInSheetKey.self] }
        set { self[NoopInSheetKey.self] = newValue }
    }
}

/// A screen's full background: the canvas on a page, clear inside a sheet so the sheet's own background,
/// with its section glow, shows through. Screens that open both as a page and as a sheet use it at their root.
struct NoopCanvasFill: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        (environment.noopInSheet ? Color.clear : NoopHTMLColor.canvas).resolve(in: environment)
    }
}

extension View {
    /// Inside a sheet, settles this block in just after the sheet's header lands: a short rise and fade,
    /// `index` steps of 40 ms behind the first, the whole entrance under 300 ms. On a
    /// page it does nothing; with Reduce Motion it only fades.
    func noopSheetEntrance(_ index: Int = 0) -> some View { modifier(NoopSheetEntrance(index: index)) }
}

private struct NoopSheetEntrance: ViewModifier {
    let index: Int
    @Environment(\.noopInSheet) private var inSheet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(!inSheet || shown ? 1 : 0)
            .offset(y: !inSheet || shown || reduceMotion ? 0 : 12)
            .onAppear {
                guard inSheet, !shown else { return }
                withAnimation(NoopMotion.settle.delay(0.04 + 0.04 * Double(min(index, 4)))) { shown = true }
            }
    }
}

// MARK: - Stacked sheets

/// What a sheet needs to open another sheet on top of itself: the navigation that holds the stack, and
/// the shell's builder for a route's sheet page. The shell sets it once for everything under it.
struct NoopSheetStackContext {
    let navigation: NoopNavigation
    let build: (NoopRoute) -> AnyView
}

private struct NoopSheetStackKey: EnvironmentKey { static let defaultValue: NoopSheetStackContext? = nil }
private struct NoopSheetLevelKey: EnvironmentKey { static let defaultValue = 0 }

extension EnvironmentValues {
    var noopSheetStack: NoopSheetStackContext? {
        get { self[NoopSheetStackKey.self] }
        set { self[NoopSheetStackKey.self] = newValue }
    }

    /// How many sheets sit under this one; 0 for a sheet opened from a page.
    var noopSheetLevel: Int {
        get { self[NoopSheetLevelKey.self] }
        set { self[NoopSheetLevelKey.self] = newValue }
    }
}

/// Every sheet carries this: it reports itself while on screen, and presents the stacked sheet that was
/// opened from it, so sheets pile up natively (the one behind recedes) and close one layer at a time.
private struct NoopSheetStackHost: ViewModifier {
    @Environment(\.noopSheetStack) private var stack
    @Environment(\.noopSheetLevel) private var level

    func body(content: Content) -> some View {
        if let stack {
            content.modifier(NoopSheetStackLayer(navigation: stack.navigation, build: stack.build, level: level))
        } else {
            content
        }
    }
}

private struct NoopSheetStackLayer: ViewModifier {
    var navigation: NoopNavigation
    let build: (NoopRoute) -> AnyView
    let level: Int

    func body(content: Content) -> some View {
        content
            // A sheet opened from this one sees one more level beneath it.
            .environment(\.noopSheetLevel, level + 1)
            .onAppear { navigation.sheetOpened(level: level) }
            .onDisappear { navigation.sheetClosed(level: level) }
            .sheet(item: Binding(get: { navigation.stackedSheets.first { $0.parentLevel == level } },
                                 set: { if $0 == nil, let top = navigation.stackedSheets.first(where: { $0.parentLevel == level }) {
                                     navigation.closeStackedSheet(top.id)
                                 } })) { entry in
                build(entry.route)
                    .environment(\.noopSheetLevel, level + 1)
            }
    }
}

/// A short sheet that floats: the system's inset sheet with every corner rounded, on a surface lifted
/// a shade off the page. It is as tall as its content, measured, so a longer month
/// or larger text grows it instead of cutting the bottom off; `height` is only the first guess.
/// A sheet's background: the page behind it frosted and darkened, as X's menus, with the
/// section's colour over it when there is one. Solid with Reduce Transparency.
struct NoopFrostedSheetFill: View {
    let tint: Color?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if reduceTransparency {
                NoopHTMLColor.canvas
            } else if #available(iOS 26.0, *) {
                // Clear glass blurs far less than a material, so the page reads through (the material was "barely
                // visible"); a light dark tint keeps the text readable.
                Color.clear.glassEffect(.clear.tint(.black.opacity(0.35)), in: Rectangle())
            } else {
                Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                NoopHTMLColor.canvas.opacity(0.15)
            }
            if let tint {
                LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.07)], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

private struct NoopFloatingSheetStyle: ViewModifier {
    let height: CGFloat
    let key: String
    @State private var measured: CGFloat?
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    /// Each sheet's last measured height, kept across launches, so an open starts at it. Opened at the guess, a
    /// sheet rose 571 pt tall and then sank to its 356 pt over half a second, on every open (10 Dec 2026,
    /// measured on an iPhone 11 Pro Max). Setting the first measure without animation did not stop it.
    @MainActor private static var known = store.dictionary(forKey: knownKey) as? [String: Double] ?? [:]
    private static let knownKey = "noop.sheet.heights"
    private static var store: UserDefaults { .bookkeeping(moving: []) }

    init(height: CGFloat, key: String) {
        self.height = height
        self.key = key
        _measured = State(initialValue: Self.known[key].map { CGFloat($0) })
    }

    func body(content: Content) -> some View {
        content
            .environment(\.noopGlow, nil).environment(\.noopOutline, false).environment(\.noopNeon, nil)
            .environment(\.noopRecipe, theme.recipe).environment(\.noopTheme, theme).environment(\.noopKitClosed, true)
            .transformEnvironment(\.noopPageFamily) { if $0 == .glow { $0 = .noop } }
            .padding(.top, 6)
            .fixedSize(horizontal: false, vertical: true)
            // Whole points, so a fraction from one layout to the next never sets the detent again.
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { h in
                guard measured != h else { return }
                measured = h
                Self.known[key] = h
                Self.store.set(Self.known, forKey: Self.knownKey)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(measured ?? height)])
            .presentationDragIndicator(.hidden)
            .presentationBackground { NoopFrostedSheetFill(tint: nil) }
            .presentationContentInteraction(.scrolls)
            .modifier(NoopSheetPlacement())
            // A sheet covers the tab bar, so its pages must not fade for it.
            .environment(\.noopTabBarCover, 0)
            // A sheet opened from Today keeps its own soft top edge.
            .environment(\.noopTopEdgeAfter, 6)
            .modifier(NoopSheetStackHost())
    }
}

extension View {
    /// `key` names the sheet when one line opens several (Today's tiles); otherwise the line and guess do.
    func noopFloatingSheet(height: CGFloat, key: String? = nil, file: String = #fileID, line: Int = #line) -> some View {
        modifier(NoopFloatingSheetStyle(height: height, key: key ?? "\(file):\(line):\(height)"))
    }

    func noopSheet(_ detents: Set<PresentationDetent> = [.large]) -> some View {
        modifier(NoopSheetStyle(detents: detents))
    }

    func noopDragToDismiss(_ dismiss: @escaping () -> Void) -> some View {
        modifier(NoopDragToDismiss(dismiss: dismiss))
    }
}
