import SwiftUI
import UIKit

// MARK: - The mountains behind Today, and the glass over them
//
// The scene is a picture at the top of the page and scrolls with it. Further down it goes out of focus and sinks into
// the page's colour. It changes when Today looks at the hour again, never on a clock of its own.

/// The scene in view, for the backdrop and for the glass over it.
@MainActor @Observable
final class NoopKitScenery {
    private(set) var scene: NoopKitScene
    /// Nil until it is read from the disk or drawn: the sky's own colours stand there.
    private(set) var sharp: UIImage?
    private(set) var soft: UIImage?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var width = 0
    /// What was shown last, so the next launch opens on it.
    private static let lastKey = "noop.kit.scene"

    init() { scene = UserDefaults.standard.string(forKey: Self.lastKey).flatMap(NoopKitScene.init) ?? Self.wanted() }

    /// The one for this minute.
    static func wanted(at date: Date = Date()) -> NoopKitScene {
        let place = DayWeather.source == .off ? nil : DayWeather.place
        return .at(date, sun: place.map { DaySky.sunPosition(at: date, lat: $0.lat, lon: $0.lon) })
    }

    /// The page's width, in points: before it is measured there is nothing to draw for.
    func lay(points: CGFloat, scale: CGFloat) {
        // No more pixels than the drawing was made for.
        let width = min(1320, Int((points * scale).rounded()))
        guard width > 0, width != self.width else { return }
        self.width = width
        sharp = nil
        soft = NoopKitSceneryArtist.kept(scene, width: width)
        look()
    }

    /// Shows the scene for this minute.
    func look() {
        guard width > 0 else { return }
        let next = Self.wanted(), width = width
        guard next != scene || sharp == nil else { return }
        work?.cancel()
        work = Task {
            guard let drawn = await NoopDrawing.done(on: NoopKitSceneryArtist.line, { NoopKitSceneryArtist.pictures(next, width: width) }), !Task.isCancelled else { return }
            withAnimation(NoopMotion.fadeSlow) {
                scene = next
                sharp = drawn.sharp
                soft = drawn.soft
            }
            UserDefaults.standard.setIfChanged(next.rawValue, forKey: Self.lastKey)
        }
    }

    /// Another theme or the weather sky is on: the pictures leave the memory.
    func rest() {
        work?.cancel()
        width = 0
        sharp = nil
        soft = nil
    }
}

/// A picture of the scene, laid out as the page has it: as wide as the window, and never taller than on the largest phone.
struct NoopKitScenePicture: View {
    let image: UIImage
    static func height(_ width: CGFloat) -> CGFloat { min(980, width * 840 / 440) }

    var body: some View {
        GeometryReader { frame in
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: frame.size.width, height: frame.size.height)
                .clipped()
        }
    }
}

/// The scene behind the top of Today.
struct NoopKitSceneBackdrop: View {
    let recipe: NoopThemeRecipe
    let scenery: NoopKitScenery
    /// How far under the screen's top the page's content begins.
    let pageTop: CGFloat
    @Environment(\.noopWindow) private var window
    @Environment(\.displayScale) private var scale
    /// Mirrored above the scene, for a page pulled down.
    private static let above: CGFloat = 200

    var body: some View {
        let width = max(window.full, 320), height = NoopKitScenePicture.height(width), page = Color(hex: recipe.page.foot), day = scenery.scene == .day
        let shade = Color(hex: 0x0B1C2E), pool = Color(hex: day ? 0x0F3B60 : 0x1A2340)
        ZStack(alignment: .top) {
            LinearGradient(stops: [.init(color: Color(hex: 0x102832), location: 0), .init(color: Color(hex: 0x112C35), location: 0.55), .init(color: page, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: height * 1.4)
            if scenery.sharp == nil, scenery.soft == nil {
                LinearGradient(colors: scenery.scene.sky.map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom)
                    .frame(height: height).mask(fade(0.3, 0.75))
            }
            if let soft = scenery.soft {
                // Until the sharp one is read, the soft one stands in for it.
                NoopKitScenePicture(image: soft).frame(height: height)
                    .mask(scenery.sharp == nil ? fade(0.67, 1) : LinearGradient(stops: [
                        .init(color: .clear, location: 0.571), .init(color: .black, location: 0.69), .init(color: .black.opacity(0.75), location: 0.786), .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom))
                    .id("soft-\(scenery.scene.rawValue)").transition(.opacity)
            }
            if let sharp = scenery.sharp {
                NoopKitScenePicture(image: sharp).frame(height: height).mask(fade(0.667, 0.833))
                    .background(alignment: .top) {
                        NoopKitScenePicture(image: sharp).frame(height: height).scaleEffect(y: -1).offset(y: -height)
                            .frame(height: 0, alignment: .bottom).mask(alignment: .bottom) { Rectangle().frame(height: Self.above) }
                    }
                    .id("sharp-\(scenery.scene.rawValue)").transition(.opacity)
            }
            // Shade under the words at the top, and a pool of deep sky behind the date and the title.
            LinearGradient(stops: [.init(color: shade.opacity(day ? 0.16 : 0.42), location: 0), .init(color: shade.opacity(day ? 0.24 : 0.3), location: 0.6), .init(color: shade.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 300)
            EllipticalGradient(stops: [.init(color: pool.opacity(day ? 0.86 : 0.4), location: 0), .init(color: pool.opacity(day ? 0.66 : 0.28), location: 0.5), .init(color: pool.opacity(0), location: 1)],
                               center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                .frame(width: 460, height: 190).offset(x: 90 - width / 2, y: 72)
        }
        .frame(width: width)
        .noopPageWideBackdrop()
        .offset(y: -pageTop)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: window.full, initial: true) { _, width in scenery.lay(points: width, scale: scale) }
        .onAppear { scenery.lay(points: window.full, scale: scale) }
    }

    private func fade(_ from: CGFloat, _ to: CGFloat) -> LinearGradient {
        LinearGradient(stops: [.init(color: .black, location: from), .init(color: .clear, location: to)], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: Frosted glass

/// Where the glass finds the scene behind it.
struct NoopKitGlassPlace: Equatable {
    let scenery: NoopKitScenery
    /// The page's own coordinates.
    let space: String
    /// How far under the screen's top the page's content begins.
    let pageTop: CGFloat
    static func == (a: Self, b: Self) -> Bool { a.scenery === b.scenery && a.space == b.space && a.pageTop == b.pageTop }
}

extension EnvironmentValues {
    /// Set on a page with the scene behind it.
    @Entry var noopKitGlass: NoopKitGlassPlace? = nil
    /// Today's recovery in its colour, for the coach's note over the scene.
    @Entry var noopKitMood: Color? = nil
}

/// Glass over the scene: the blurred picture in its place, a light wash and a fine bright line. Nothing is blurred live.
/// Where there is no scene behind, where the page splits and its header scrolls alone, or where the wearer reduced
/// transparency, it is the recipe's card.
struct NoopKitFrost: ViewModifier {
    let recipe: NoopThemeRecipe
    let corner: CGFloat
    /// How much of the scene the glass takes away: small quiet words need 0.9 over the brightest mist, the header's bright ones 0.2.
    var dim = 0.9
    var tint: Color? = nil
    @Environment(\.noopKitGlass) private var place
    @Environment(\.noopWindow) private var window
    @Environment(\.accessibilityReduceTransparency) private var solid

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content.background {
            ZStack {
                shape.fill(Color(hex: recipe.card.fill))
                if !solid, !window.splits, let place, let soft = place.scenery.soft { glass(soft, place).clipShape(shape).allowsHitTesting(false) }
                if let tint { shape.fill(LinearGradient(colors: [tint.opacity(0.07), tint.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)) }
                if let tint {
                    shape.strokeBorder(tint.opacity(0.62), lineWidth: 1.25)
                } else {
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(place == nil ? recipe.card.rim : 0.42), .white.opacity(place == nil ? recipe.card.rim : 0.16)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
            }
        }
    }

    private func glass(_ soft: UIImage, _ place: NoopKitGlassPlace) -> some View {
        let width = max(window.full, 320), height = NoopKitScenePicture.height(width), deep = Color(hex: 0x10242E)
        return GeometryReader { g in
            let here = g.frame(in: .named(place.space)), column = g.bounds(of: .named(place.space))?.width ?? width
            NoopKitScenePicture(image: soft).frame(width: width, height: height)
                .offset(x: -here.minX - (width - column) / 2, y: -here.minY - place.pageTop)
        }
        .overlay(deep.opacity(dim))
        .overlay(LinearGradient(stops: [.init(color: deep.opacity(0), location: 0.3), .init(color: deep.opacity(tint == nil ? 0.72 : 0), location: 0.66)], startPoint: .top, endPoint: .bottom))
        .overlay(LinearGradient(colors: [.white.opacity(dim > 0.5 ? 0.06 : 0.13), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom))
    }
}

// MARK: The other pages

/// The theme's picture in the picker: its ridges, small, under a clear sky.
struct NoopKitSmallScene: View {
    let recipe: NoopThemeRecipe

    var body: some View {
        Canvas { g, size in
            var small = g
            small.scaleBy(x: 0.4, y: 0.4)
            NoopKitRidges.draw(small, CGSize(width: size.width / 0.4, height: size.height / 0.4), top: Color(hex: 0x4E7391))
        }
        .overlay(LinearGradient(stops: [.init(color: Color(hex: recipe.page.foot).opacity(0), location: 0.45), .init(color: Color(hex: recipe.page.foot), location: 1)],
                                startPoint: .top, endPoint: .bottom))
    }
}

/// Four ridges in mist at the top of a page, paler at the foot of each, and gone 250 pt down. Drawn once per width.
struct NoopKitRidges: View {
    let recipe: NoopThemeRecipe
    let top: Color

    var body: some View {
        let page = Color(hex: recipe.page.foot)
        VStack(spacing: 0) {
            Canvas { g, size in Self.draw(g, size, top: top) }
                .frame(height: 250)
                .overlay(LinearGradient(stops: [.init(color: page.opacity(0), location: 0.42), .init(color: page, location: 1)], startPoint: .top, endPoint: .bottom))
            page
        }
    }

    /// Crest height, how high it swings, how fine and which stretch of the noise, colour at the crest and at the foot.
    private static let rows: [(y: Double, swing: Double, grain: Double, from: Double, crest: NoopKitColor, foot: NoopKitColor)] = [
        (62, 40, 0.012, 3.1, 0x213A50, 0x2B455B), (98, 46, 0.01, 17.4, 0x1D3349, 0x294258),
        (136, 44, 0.0085, 41.9, 0x1B3044, 0x263D51), (176, 40, 0.0075, 66.2, 0x192B3C, 0x213546),
    ]

    static func draw(_ g: GraphicsContext, _ size: CGSize, top: Color) {
        func hash(_ k: Double) -> Double { let v = sin(k * 127.1 + 11.7) * 43758.5453; return v - floor(v) }
        func noise(_ x: Double) -> Double { let i = floor(x), f = x - i, u = f * f * (3 - 2 * f); return hash(i) * (1 - u) + hash(i + 1) * u }
        func rough(_ x: Double) -> Double { noise(x) * 0.52 + noise(x * 2.1 + 9) * 0.26 + noise(x * 4.3 + 31) * 0.13 + noise(x * 9.1 + 5) * 0.06 + noise(x * 21 + 2) * 0.03 }
        g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [top, Color(hex: 0x243A4E)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: 110)))
        for row in rows {
            var ridge = Path()
            ridge.move(to: CGPoint(x: 0, y: size.height))
            for x in stride(from: 0.0, through: Double(size.width) + 1, by: 1.5) {
                ridge.addLine(to: CGPoint(x: x, y: row.y + row.swing * (0.5 - rough(x * row.grain + row.from)) * 1.7))
            }
            ridge.addLine(to: CGPoint(x: size.width, y: size.height))
            ridge.closeSubpath()
            g.fill(ridge, with: .linearGradient(Gradient(colors: [Color(hex: row.crest), Color(hex: row.foot)]),
                                                startPoint: CGPoint(x: 0, y: row.y - 14), endPoint: CGPoint(x: 0, y: row.y + 62)))
        }
    }
}
