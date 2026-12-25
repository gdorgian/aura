import ImageIO
import SwiftUI

// MARK: - The lake behind Today
//
// `Page.scene`: finished pictures of one lake in four lights, 440 points across at two pixels a point, clear from the
// horizon down so they end in the page. A small blurred copy of each lies under dark glass, and stands in until the
// picture has been read.

enum NoopLake: String, CaseIterable, Sendable {
    case dawn, day, evening, night

    /// The lake at this time of day, by the clock.
    @MainActor static var now: NoopLake { of(NoopSoberSky.now) }

    static func of(_ light: DaySky.Light) -> NoopLake {
        switch light {
        case .blue, .night: .night
        case .dawn: .dawn
        case .morning, .noon, .evening: .day
        case .golden: .evening
        }
    }

    /// Whether the theme's lake lies behind Today. The weather sky, turned on by the wearer, takes its place.
    static func isBehindToday(weather: Bool, theme: NoopHeroFamily) -> Bool { !weather && theme.recipe?.page.scene == .lake }

    /// The far shore, from the picture's top; a picture is `width` by `height` points.
    static let width: CGFloat = 440, height: CGFloat = 760, shore: CGFloat = 366

    enum Cut: String { case full = "", soft = "-soft", small = "-small" }

    func picture(_ cut: Cut) -> UIImage? {
        let name = rawValue + cut.rawValue
        if let kept = Self.kept.object(forKey: name as NSString) { return kept }
        guard let url = Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: "AuraArt/Lake"),
              let image = noopDownsample(CGImageSourceCreateWithURL(url as CFURL, nil), maxPixel: 1520) else { return nil }
        Self.kept.setObject(image, forKey: name as NSString, cost: noopPixelBytes(image))
        return image
    }
    /// Room for one large picture and the small ones.
    private static let kept = noopImageCache(megabytes: 6)
}

/// The lake at the top of Today. It scrolls with the page; pulled down, the sky goes on above it.
struct NoopLakeBackdrop: View {
    let lake: NoopLake
    /// How far the page's content begins under the screen's top.
    let pageTop: CGFloat
    @State private var picture: UIImage?
    @State private var across: CGFloat = NoopLake.width
    private static let above: CGFloat = 160

    var body: some View {
        let scale = max(across, 1) / NoopLake.width
        // A window wider than a phone keeps the shore where a phone has it and lets the sky run off the top.
        let shore = NoopLake.shore * min(scale, 1), rise = shore - NoopLake.shore * scale
        Color.clear
            .frame(height: NoopLake.height * scale)
            .overlay {
                ZStack {
                    if picture == nil, let soft = lake.picture(.soft) { Image(uiImage: soft).resizable() }
                    if let picture {
                        Image(uiImage: picture).resizable()
                        // The same sky, turned over: no edge shows above it.
                        Image(uiImage: picture).resizable().scaleEffect(y: -1)
                            .mask(alignment: .bottom) { Rectangle().frame(height: Self.above) }
                            .offset(y: -NoopLake.height * scale)
                    }
                }
            }
            .offset(y: rise)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { across = $0 }
            .noopPageWideBackdrop()
            .offset(y: -pageTop)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: lake) {
                let next = await Task.detached(priority: .userInitiated) { [lake] in lake.picture(.full) }.value
                guard !Task.isCancelled else { return }
                noopWithAnimation(picture == nil ? nil : NoopMotion.fade) { picture = next }
            }
    }
}

/// Dark glass over the lake: its blurred picture, held in place, under nearly closed graphite. Plain graphite where no
/// lake lies behind. Nothing is blurred while the app runs.
struct NoopLakeGlass: View {
    var corner: CGFloat = 36
    /// A colour that comes in from the top.
    var tint: Color? = nil
    var shut = 0.84
    @Environment(\.noopLake) private var lake
    @State private var at = CGPoint.zero

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        shape.fill(Color(hex: 0x1B1C20))
            .overlay(alignment: .topLeading) {
                if let lake, let soft = lake.shown.picture(.soft) {
                    Image(uiImage: soft).resizable().frame(width: NoopLake.width, height: NoopLake.height)
                        .offset(x: -NoopSpace.gutter, y: -at.y - lake.pageTop)
                        // A clip hides the rest of the picture but still catches its touches: every card's lay over
                        // the whole page and no button worked (25 Dec 2026).
                        .allowsHitTesting(false)
                }
            }
            .overlay(LinearGradient(colors: [Color(hex: 0x222228).opacity(shut), Color(hex: 0x17181B).opacity(min(1, shut + 0.08))], startPoint: .top, endPoint: .bottom))
            .overlay { if let tint { LinearGradient(colors: [tint.opacity(0.24), tint.opacity(0.03)], startPoint: .top, endPoint: .bottom) } }
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.17), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75))
            // In the page's own space, so a scroll changes nothing.
            .onGeometryChange(for: CGPoint.self) { [space = lake?.space] proxy in
                space.map { proxy.frame(in: .named($0)).origin } ?? .zero
            } action: { at = $0 }
    }
}

/// The lake behind a page: which one, where its content begins, and the space its places are measured in.
struct NoopLakeBehind: Equatable {
    let shown: NoopLake
    let pageTop: CGFloat
    let space: String
    /// The morning's score, washed into the coach's glass.
    var tone: Color? = nil
}

extension EnvironmentValues {
    @Entry var noopLake: NoopLakeBehind? = nil
}

/// The lake in a theme's small picture, on the main thread as the rest of it.
struct NoopLakePreview: View {
    var body: some View {
        if let small = NoopLake.day.picture(.small) {
            Image(uiImage: small).resizable().scaledToFill().allowsHitTesting(false)
        }
    }
}
