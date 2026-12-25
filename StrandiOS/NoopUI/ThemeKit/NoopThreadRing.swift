import Metal
import SwiftUI

// MARK: - The ring of threads
//
// `Ring.Style.threads`: a whole ring of glowing threads. The score sets how far they swing, how wide their light falls
// and how many sparks fly; it is never shown as a length. The graphics chip draws the ring once for its score, size and
// colour (`NoopThreadRing.metal`), away from the main thread, and the picture is kept.

struct NoopThreadRing: View {
    /// The score's share of its scale, 0…1; nil draws one still grey thread.
    let life: Double?
    let color: Color
    /// Which of its shapes it has: a score always wears the same one.
    var seed = NoopThreadSeed.other
    @State private var drawn: UIImage?
    @Environment(\.displayScale) private var scale
    @Environment(\.scenePhase) private var phase
    @Environment(\.noopDrawFinished) private var drawFinished

    /// Under this radius the threads run together: a few plain strokes say the same.
    static let small: CGFloat = 32

    var body: some View {
        GeometryReader { proxy in
            let radius = min(proxy.size.width, proxy.size.height) / 2
            ZStack {
                if let life {
                    if radius < Self.small {
                        NoopThreadMark(life: life, color: color, seed: seed)
                    } else {
                        picture(NoopThreadPress.Key(life: life, color: color, radius: radius, seed: seed, scale: scale))
                    }
                } else {
                    Circle().stroke(Color(hex: 0x93939C).opacity(0.55), lineWidth: 1.5)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func picture(_ key: NoopThreadPress.Key) -> some View {
        // A share card is drawn at once, by a renderer that waits for nothing.
        let image = NoopThreadPress.kept(key) ?? (drawFinished ? NoopThreadPress.draw(key) : drawn)
        let side = 2 * NoopThreadPress.reach * Double(key.points)
        return ZStack {
            if let image {
                Image(uiImage: image).resizable()
                    .frame(width: side, height: side)
                    // Its light falls past the ring, over what stands beside it.
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        // The chip refuses work in the background: asked again on return.
        .task(id: phase == .background ? nil : key) {
            guard phase != .background else { return }
            // Held here too: the cache empties in the background.
            if let kept = NoopThreadPress.kept(key) { drawn = kept; return }
            let next = await NoopDrawing.done { NoopThreadPress.draw(key) }
            guard !Task.isCancelled, let next else { return }
            noopWithAnimation(.easeOut(duration: 0.6)) { drawn = next }
        }
    }
}

/// One shape for each score, so its ring is known again.
enum NoopThreadSeed {
    static let recovery = 1.0, water = 2.6, age = 3.4, strain = 4.1, sleep = 5.3, other = 1.9

    static func of(_ kind: NoopHeroScore.Kind) -> Double {
        switch kind {
        case .recovery: recovery
        case .strain: strain
        case .sleep: sleep
        }
    }
    static func of(_ circle: NoopCircle) -> Double {
        switch circle {
        case .recovery: recovery
        case .strain: strain
        case .sleep: sleep
        case .energy, .food, .stress: other
        }
    }
}

/// Draws the rings and keeps their pictures.
enum NoopThreadPress {
    /// What a picture depends on, in whole steps, so a hair's difference draws no new one.
    struct Key: Hashable, Sendable {
        /// 0…100.
        let life: Int
        let color, points, seed, scale: Int

        init(life: Double, color: Color, radius: CGFloat, seed: Double, scale: CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            UIColor(color).getRed(&r, green: &g, blue: &b, alpha: nil)
            func byte(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
            self.life = Int((min(1, max(0, life.isFinite ? life : 0)) * 100).rounded())
            self.color = byte(r) << 16 | byte(g) << 8 | byte(b)
            points = Int(min(160, max(1, radius)).rounded())
            self.seed = Int((seed * 10).rounded())
            self.scale = Int(min(3, max(1, scale)).rounded())
        }

        fileprivate var name: NSString { "\(life) \(color) \(points) \(seed) \(scale)" as NSString }
        /// Across the picture, in pixels. Even, so no pixel lies on the axis, where the angle has no value.
        var side: Int { 2 * Int((Double(points * scale) * reach).rounded(.up)) }
    }

    /// Half the picture, in radii: the light of a full score ends at 1.72.
    static let reach = 1.78
    static let megabytes = 16
    private static let pictures = noopImageCache(megabytes: megabytes)

    static func kept(_ key: Key) -> UIImage? { pictures.object(forKey: key.name) }

    // Must match `ThreadRing` in the Metal file.
    private struct Sums { var color, lit, how: SIMD4<Float> }

    private struct Chip: @unchecked Sendable {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let sums: MTLComputePipelineState

        init?() {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
                  let sums = device.makeDefaultLibrary()?.makeFunction(name: "noopThreadRing"),
                  let state = try? device.makeComputePipelineState(function: sums) else { return nil }
            (self.device, self.queue, self.sums) = (device, queue, state)
        }
    }
    private static let chip = Chip()

    /// Nil where the chip gave none; that is not kept, so the next asking tries again.
    static func draw(_ key: Key) -> UIImage? {
        if let kept = kept(key) { return kept }
        guard let chip else { return nil }
        let side = key.side, shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: false)
        shape.usage = .shaderWrite
        shape.storageMode = .shared
        let color = SIMD3(Float(key.color >> 16 & 255), Float(key.color >> 8 & 255), Float(key.color & 255)) / 255
        // The threads are the score's colour, brighter and then a quarter of the way to white.
        let lit = (color * 1.15).clamped(lowerBound: SIMD3(repeating: 0), upperBound: SIMD3(repeating: 1)) * 0.75 + 0.25
        var sums = Sums(color: SIMD4(color, 1), lit: SIMD4(lit, 1),
                        how: SIMD4(Float(key.life) / 100, Float(key.points), Float(key.scale), Float(key.seed) / 10))
        guard let texture = chip.device.makeTexture(descriptor: shape), let work = chip.queue.makeCommandBuffer(),
              let pass = work.makeComputeCommandEncoder() else { return nil }
        pass.setComputePipelineState(chip.sums)
        pass.setTexture(texture, index: 0)
        pass.setBytes(&sums, length: MemoryLayout<Sums>.stride, index: 0)
        pass.dispatchThreadgroups(MTLSize(width: (side + 15) / 16, height: (side + 15) / 16, depth: 1),
                                  threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
        pass.endEncoding()
        work.commit()
        work.waitUntilCompleted()
        guard work.status == .completed else { return nil }
        var bytes = Data(count: side * side * 4)
        bytes.withUnsafeMutableBytes { texture.getBytes($0.baseAddress!, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let from = CGDataProvider(data: bytes as CFData),
              let picture = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: from, decode: nil,
                                    shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        let image = UIImage(cgImage: picture, scale: CGFloat(key.scale), orientation: .up)
        pictures.setObject(image, forKey: key.name, cost: noopPixelBytes(image))
        return image
    }
}

/// The ring at the size of a button: its light, and three threads as plain strokes.
struct NoopThreadMark: View {
    let life: Double
    let color: Color
    var seed = NoopThreadSeed.other

    var body: some View {
        Canvas { context, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2 * 0.86
            let swing = 0.02 + 0.075 * pow(life, 1.3), wide = r * (0.16 + 0.12 * life)
            let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            for (part, alpha) in [(2.0, 0.14), (1.2, 0.2), (0.55, 0.28)] {
                context.stroke(ring, with: .color(color.opacity(alpha * (0.55 + 0.45 * life))), lineWidth: wide * part)
            }
            for i in 0..<3 {
                let phase = seed + Double(i) * 2.05
                var thread = Path()
                for step in 0..<144 {
                    let t = Double(step) / 144 * 2 * .pi, at = r * (1 + swing * (0.78 + 0.2 * sin(2 * t + seed)) * cos(9 * t + phase))
                    let p = CGPoint(x: c.x + at * sin(t), y: c.y - at * cos(t))
                    if step == 0 { thread.move(to: p) } else { thread.addLine(to: p) }
                }
                thread.closeSubpath()
                context.stroke(thread, with: .color(color), lineWidth: max(0.7, r * (i == 0 ? 0.055 : 0.032)))
                if i == 0 { context.stroke(thread, with: .color(.white.opacity(0.42)), lineWidth: max(0.5, r * 0.028)) }
            }
        }
        .accessibilityHidden(true)
    }
}
