#if os(iOS)
import ImageIO
import StrandDesign
import SwiftUI

/// Which of a background's pictures the light and the weather outside call for.
struct NoopLandLight: Equatable, Sendable {
    /// 0 by day, 1 at night.
    var night: Double
    /// 0 dry, 1 in rain, snow or fog.
    var rain: Double
    /// 1 with the sun near the horizon and through the night after it.
    var dusk: Double

    /// In steps of a twelfth, so a picture is made again only when the eye could tell.
    init(night: Double, rain: Double, dusk: Double = 0) {
        func step(_ v: Double) -> Double { (min(1, max(0, v)) * 12).rounded() / 12 }
        self.night = step(night)
        self.rain = step(rain)
        self.dusk = step(dusk)
    }

    /// From the sun's height in degrees, the weather and how covered the sky is (0...1).
    init(sunAltitude: Double, condition: DaySky.Condition, overcast: Double) {
        let rain: Double = switch condition {
        case .rain, .downpour, .storm, .snow, .fog: 1
        case .drizzle: 0.7
        default: 0.5 * overcast
        }
        // The land darkens from just before sunset to the end of the blue hour.
        self.init(night: (3 - sunAltitude) / 11, rain: rain, dusk: (9 - sunAltitude) / 7)
    }

    /// The pictures to lay over each other, bottom first, with how much of each shows. With an `evening` picture the
    /// night waits until the sun is down.
    func layers(evening: Bool = false) -> [(name: String, alpha: Double)] {
        if night >= 1 { return [("night", 1)] }
        let night = evening ? max(0, (night * 11 - 4) / 7) : night
        var out: [(String, Double)] = rain >= 1 ? [("rain", 1)] : [("day", 1)]
        if rain > 0, rain < 1 { out.append(("rain", rain)) }
        if evening, dusk > 0, rain < 1 { out.append(("evening", dusk * (1 - rain))) }
        if night > 0 { out.append(("night", night)) }
        return out
    }
}

/// A background the wearer won, as the land under Today's sky. Its pictures are read, blended and faded once, off
/// the main thread, into one picture as wide as the page; scrolling only moves that picture.
struct NoopSkyPainting: View {
    let scene: String
    let light: NoopLandLight
    let width: CGFloat
    @Environment(\.displayScale) private var scale
    @State private var picture: CGImage?

    /// The pictures' own shape. Their far shore lies halfway down.
    static let aspect: CGFloat = 1800.0 / 1200.0
    static let shore: CGFloat = 0.5

    private struct Wanted: Equatable {
        let scene: String
        let light: NoopLandLight
        let pixels: Int
    }

    var body: some View {
        ZStack {
            if let picture {
                Image(decorative: picture, scale: scale).resizable().transition(.opacity)
            }
        }
        .frame(width: width, height: width / Self.aspect)
        .task(id: Wanted(scene: scene, light: light, pixels: Int(width * scale))) {
            guard width > 1 else { return }
            let pixels = Int(width * scale)
            let made = await Task.detached(priority: .userInitiated) { [scene, light] in
                Self.render(scene, light: light, pixels: pixels)
            }.value
            guard !Task.isCancelled, let made else { return }
            noopWithAnimation(.easeInOut(duration: 0.6)) { picture = made }
        }
    }

    /// The blended land, `pixels` wide at most, clear at its foot so it thins into the page.
    nonisolated static func render(_ scene: String, light: NoopLandLight, pixels: Int) -> CGImage? {
        let width = min(pixels, 1800), height = Int(CGFloat(width) / aspect)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let g = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        for layer in light.layers(evening: AuraPremium.scenes.contains(scene)) {
            guard let image = AuraMedalArt.land(scene, layer.name, pixels: width) else { return nil }
            g.setAlpha(layer.alpha)
            g.draw(image, in: all)
        }
        g.setAlpha(1)
        // Today's line under the rings is white: daylight on the land is held back, on snow the most.
        let shade = (["winter": 0.38, "frost": 0.28, "terraces": 0.24, "moongate": 0.2, "clouds": 0.2][scene] ?? 0.1) * (1 - light.night)
        g.setBlendMode(.sourceAtop)
        g.setFillColor(CGColor(srgbRed: 0.05, green: 0.08, blue: 0.16, alpha: shade))
        g.fill(all)
        // The context's zero is the foot of the picture.
        let stops: [(CGFloat, CGFloat)] = [(0, 0), (0.12, 0.10), (0.24, 0.42), (0.36, 0.85), (0.44, 1)]
        guard let fade = CGGradient(colorsSpace: space, colors: stops.map { CGColor(srgbRed: 0, green: 0, blue: 0, alpha: $0.1) } as CFArray,
                                    locations: stops.map(\.0)) else { return nil }
        g.setBlendMode(.destinationIn)
        g.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 0, y: height), options: [.drawsAfterEndLocation])
        return g.makeImage()
    }
}
#endif
