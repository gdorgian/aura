#if os(iOS)
import MetalKit
import simd
import StrandAnalytics
import SwiftUI

// MARK: - Striking chips (25 Dec 2026)
//
// A chip is a medal of the trophy room (`StruckMedal`) with the days of its counter on it. The one on the stage is live;
// everywhere else a chip is a still, made once by the same shader.

/// How a chip stands to the eye, in radians. At rest it leans a little, so its edge and its thickness show.
nonisolated struct NoopChipPose: Equatable, Sendable {
    var pitch: Double = -0.055
    var yaw: Double = -0.17

    static let rest = NoopChipPose()
    var attitude: simd_quatd { NoopCoinTurn.attitude(yaw: yaw, pitch: pitch) }
}

/// A live chip's own metal: its two sides, and a year's front as it is before its ring closes.
struct NoopChipMetal: Sendable {
    let closed: StruckMedal
    let open: StruckMedal?
}

/// The pipelines every chip is struck with. Any thread may ask.
nonisolated final class NoopChipPress: @unchecked Sendable {
    static let shared = NoopChipPress()
    static let samples = 4
    /// A still never turns, so it fills its picture; the live chip keeps this much room to turn in.
    static let fill: CGFloat = 1.09
    /// The same for a trophy's still.
    static let trophyFill: CGFloat = 1.07

    /// A still up to this many pixels wide is struck from half the dots.
    private static let small = 300

    private let lock = NSLock()
    private var gpu: MedalGPU?

    private func ready() -> MedalGPU? {
        lock.withLock {
            if gpu == nil { gpu = MedalGPU(samples: Self.samples) }
            return gpu
        }
    }

    private func strike(_ chip: SoberChip, _ front: CGImage?, _ back: CGImage?, of other: StruckMedal? = nil, small: Bool = false) -> StruckMedal? {
        guard let gpu = ready(), let item = AuraMedalArt.item("sober-\(chip.days)"), let front else { return nil }
        return StruckMedal(item, front: front, back: back, of: other, small: small, on: gpu)
    }

    /// The chip for the stage. `opens`: with the front its ring closes on.
    func live(_ chip: SoberChip, back: NoopChipBack, opens: Bool) -> NoopChipMetal? {
        guard let words = NoopChipArt.back(chip, back), let closed = strike(chip, NoopChipArt.front(chip, language: back.language), words) else { return nil }
        return NoopChipMetal(closed: closed, open: opens ? strike(chip, NoopChipArt.front(chip, closed: false, language: back.language), nil, of: closed) : nil)
    }

    /// The chip lying still, `side` pixels wide.
    func still(_ chip: SoberChip, side: Int, detail: NoopChipArt.Detail) -> CGImage? {
        guard side > 0, let medal = strike(chip, NoopChipArt.front(chip, detail: detail), nil, small: side <= Self.small) else { return nil }
        // Drawn larger and brought down, so 365 lines become a sheen and never a pattern.
        return medal.picture(side: side, drawn: side * max(1, min(3, 2_000 / side)), pose: .rest, zoom: Self.fill)
    }

    /// A trophy or a season lying still, `side` pixels wide.
    func still(_ key: String, side: Int) -> CGImage? {
        guard let gpu = ready(), let item = AuraMedalArt.item(key), let front = AuraMedalArt.face(key) else { return nil }
        return StruckMedal(item, front: front, back: nil, small: side <= Self.small, on: gpu)?
            .picture(side: side, drawn: side * max(1, min(4, 2_000 / side)), pose: .rest, zoom: Self.trophyFill)
    }
}

extension StruckMedal {
    func picture(side: Int, drawn: Int, pose: NoopChipPose, zoom: CGFloat = 1) -> CGImage? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: drawn, height: drawn, mipmapped: false)
        d.usage = .renderTarget
        d.storageMode = .shared
        guard let target = gpu.device.makeTexture(descriptor: d), let buffer = gpu.queue.makeCommandBuffer(),
              let pass = MedalTargets().pass(into: target, on: gpu) else { return nil }
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        let wide = Double(drawn) * zoom, off = (Double(drawn) - wide) / 2
        encoder.setViewport(MTLViewport(originX: off, originY: off, width: wide, height: wide, znear: 0, zfar: 1))
        draw(pose.attitude, with: encoder)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        // Aura in the background may not draw: no picture then, and the next look asks again.
        guard buffer.status == .completed, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let large = CGContext(data: nil, width: drawn, height: drawn, bitsPerComponent: 8, bytesPerRow: drawn * 4, space: space, bitmapInfo: info),
              let bytes = large.data else { return nil }
        target.getBytes(bytes, bytesPerRow: drawn * 4, from: MTLRegionMake2D(0, 0, drawn, drawn), mipmapLevel: 0)
        guard drawn > side else { return large.makeImage() }
        guard let picture = large.makeImage(),
              let small = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space, bitmapInfo: info) else { return nil }
        small.interpolationQuality = .high
        small.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        return small.makeImage()
    }
}

/// The live chip's surface. It draws when its turn or its light changes and never by itself.
struct NoopChipSurface: UIViewRepresentable {
    let medal: StruckMedal
    let attitude: simd_quatd
    let light: CGPoint

    func makeUIView(context: Context) -> Canvas { Canvas(medal) }

    func updateUIView(_ view: Canvas, context: Context) {
        view.show(medal, attitude, SIMD2(Float(light.x), Float(light.y)))
    }

    final class Canvas: MTKView {
        private var medal: StruckMedal
        private var attitude = NoopChipPose.rest.attitude
        private var light = SIMD2<Float>()
        private let targets = MedalTargets()

        init(_ medal: StruckMedal) {
            self.medal = medal
            super.init(frame: .zero, device: medal.gpu.device)
            isPaused = true
            enableSetNeedsDisplay = true
            isOpaque = false
            backgroundColor = .clear
            colorPixelFormat = .bgra8Unorm
            // The first picture comes with the view, so there is no empty frame as it takes the still's place.
            presentsWithTransaction = true
            // The gestures and the words belong to the view around it.
            isUserInteractionEnabled = false
        }

        required init(coder: NSCoder) { fatalError("Use init(_:)") }

        func show(_ medal: StruckMedal, _ attitude: simd_quatd, _ light: SIMD2<Float>) {
            self.medal = medal
            self.attitude = attitude
            self.light = light
            setNeedsDisplay()
        }

        override func draw(_ rect: CGRect) {
            guard window != nil, let drawable = currentDrawable, let pass = targets.pass(into: drawable.texture, on: medal.gpu),
                  let buffer = medal.gpu.queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
            medal.draw(attitude, light: light, with: encoder)
            encoder.endEncoding()
            guard presentsWithTransaction else {
                buffer.present(drawable)
                buffer.commit()
                return
            }
            buffer.commit()
            buffer.waitUntilScheduled()
            drawable.present()
            presentsWithTransaction = false
        }
    }
}
#endif
