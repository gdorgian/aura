import CoreImage
import ImageIO
import Metal
import UIKit
import UniformTypeIdentifiers
import os

// MARK: - Drawing the mountains, once
//
// `NoopScenery.metal` walks a ray for every pixel, far too slow for every frame and fine for once. Each scene is drawn the
// first time it is wanted for a width of screen, in small squares so nothing else on the screen waits, and kept in the
// caches folder with a small blurred copy for the frosted glass. iOS may clear that folder; the scene is then drawn again.

/// The numbers a scene is lit with, as `NoopSceneLight` in the Metal file lays them out.
private struct NoopSceneLight {
    var sun, sunColor, ambient, top, mid, low, glow, mist, cloudLit, cloudDark, haze, shadow, mood, more: SIMD4<Float>
}

private struct NoopSceneTile { var at: SIMD2<UInt32>, full: SIMD2<UInt32> }

private func rgb(_ hex: UInt32, _ w: Float = 1) -> SIMD4<Float> {
    SIMD4(Float(hex >> 16 & 255) / 255, Float(hex >> 8 & 255) / 255, Float(hex & 255) / 255, w)
}

extension NoopKitScene {
    /// The sky at its top, its middle and over the ridges: what stands there until the first picture is drawn.
    var sky: [NoopKitColor] {
        switch self {
        case .dawn: [0x34477A, 0x8C82A8, 0xF0B49A]
        case .day: [0x104470, 0x2F6E9B, 0x9CBACB]
        case .evening: [0x33436B, 0x80667F, 0xEFA268]
        case .night: [0x071226, 0x10274A, 0x2C4F78]
        }
    }

    fileprivate var light: NoopSceneLight {
        let top = rgb(sky[0]), mid = rgb(sky[1]), low = rgb(sky[2])
        return switch self {
        case .dawn:
            NoopSceneLight(sun: [-0.55, 0.16, 0.75, 0], sunColor: [1, 0.66, 0.5, 1], ambient: [0.55, 0.66, 0.92, 1], top: top, mid: mid, low: low,
                           glow: rgb(0xFF9E6E, 0.55), mist: rgb(0xB99FB4), cloudLit: rgb(0xF3B3A4), cloudDark: rgb(0x75709C),
                           haze: rgb(0x7C7FA6, 0.8), shadow: rgb(0x141F38), mood: [0.5, 1.25, 0, 0], more: [0.75, 0.45, 0.92, 1])
        case .day:
            NoopSceneLight(sun: [-0.62, 0.62, -0.28, 0], sunColor: [1, 0.95, 0.84, 1], ambient: [0.4, 0.55, 0.74, 1], top: top, mid: mid, low: low,
                           glow: rgb(0xE8E0A8, 0.12), mist: rgb(0xA6BCB6), cloudLit: rgb(0xBECAD3), cloudDark: rgb(0x7F9DB6),
                           haze: rgb(0x4E86A8, 0.78), shadow: rgb(0x042436), mood: [0.45, 0.8, 0, 0], more: [0.15, 1, 1, 0.55])
        case .evening:
            NoopSceneLight(sun: [0.33, 0.055, 0.94, 0.9], sunColor: [1, 0.56, 0.26, 1], ambient: [0.42, 0.62, 0.92, 1], top: top, mid: mid, low: low,
                           glow: rgb(0xFFA24A, 0.55), mist: rgb(0x7F7F95), cloudLit: rgb(0xEE8C62), cloudDark: rgb(0x5C5474),
                           haze: rgb(0x4A6283, 0.9), shadow: rgb(0x0A1F33), mood: [0.535, 0.75, 0, 0], more: [1, 0.35, 1, 0.8])
        case .night:
            NoopSceneLight(sun: [-0.5, 0.55, 0.3, 0], sunColor: [0.36, 0.48, 0.7, 1], ambient: [0.17, 0.27, 0.44, 1], top: top, mid: mid, low: low,
                           glow: rgb(0x6E93C8, 0.1), mist: rgb(0x33506E), cloudLit: rgb(0x3A5678), cloudDark: rgb(0x14294A),
                           haze: rgb(0x1D3A5C, 0.85), shadow: rgb(0x020C1A), mood: [0.4, 0.85, 1, 0], more: [0.6, 0.1, 1, 1])
        }
    }
}

/// One scene as pictures: sharp, and small and blurred.
struct NoopKitPictures: Sendable {
    let sharp: UIImage
    let soft: UIImage
}

/// All of it waits for the disk or the graphics chip, so it runs on `line` through `NoopDrawing`, never in a `Task`.
nonisolated enum NoopKitSceneryArtist {
    /// One scene after the other, in a line of its own: a scene takes seconds, and no other picture waits for it.
    static let line = DispatchQueue(label: "aura.drawing.scenery", qos: .utility)

    /// Draw on the phone, or show pictures that ship with the app as `scenery-dawn` and so on, with `scenery-dawn-soft`.
    private static let draws = true
    /// Raised when the drawing changes, so the kept pictures are drawn again.
    private static let version = 1
    private static let side = 160
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Aura", category: "scenery")

    private static var folder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("scenery", isDirectory: true)
    }

    private static func file(_ scene: NoopKitScene, _ width: Int, soft: Bool) -> URL? {
        folder?.appendingPathComponent("\(scene.rawValue)-\(width)-v\(version)\(soft ? "-soft" : "").heic")
    }

    /// The small blurred copy alone: quick enough to read as the app opens, so the last scene stands there at once.
    static func kept(_ scene: NoopKitScene, width: Int) -> UIImage? {
        draws ? file(scene, width, soft: true).flatMap { UIImage(contentsOfFile: $0.path) } : UIImage(named: "scenery-\(scene.rawValue)-soft")
    }

    /// Nil when it could not be drawn: the app went to the background. Ask again later.
    static func pictures(_ scene: NoopKitScene, width: Int) -> NoopKitPictures? {
        guard draws else {
            guard let sharp = UIImage(named: "scenery-\(scene.rawValue)"), let soft = UIImage(named: "scenery-\(scene.rawValue)-soft") else { return nil }
            return NoopKitPictures(sharp: sharp, soft: soft)
        }
        guard let sharpFile = file(scene, width, soft: false), let softFile = file(scene, width, soft: true) else { return nil }
        if let sharp = UIImage(contentsOfFile: sharpFile.path)?.preparingForDisplay(), let soft = UIImage(contentsOfFile: softFile.path)?.preparingForDisplay() {
            return NoopKitPictures(sharp: sharp, soft: soft)
        }
        let began = ContinuousClock.now
        guard let sharp = draw(scene, width: width), let soft = blurred(sharp) else { return nil }
        #if DEBUG
        log.info("scene \(scene.rawValue, privacy: .public) at \(width) px drawn in \(String(describing: ContinuousClock.now - began), privacy: .public)")
        #endif
        if let folder = folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            write(sharp, to: sharpFile)
            write(soft, to: softFile)
        }
        return NoopKitPictures(sharp: UIImage(cgImage: sharp), soft: UIImage(cgImage: soft))
    }

    private static func draw(_ scene: NoopKitScene, width: Int) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let kernel = device.makeDefaultLibrary()?.makeFunction(name: "noopScenery"),
              let pipeline = try? device.makeComputePipelineState(function: kernel) else { return nil }
        let height = width * 840 / 440
        let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: false)
        shape.usage = .shaderWrite
        shape.storageMode = .shared
        guard let square = device.makeTexture(descriptor: shape) else { return nil }
        var light = scene.light
        var pixels = Data(count: width * height * 4)
        for y in stride(from: 0, to: height, by: side) {
            for x in stride(from: 0, to: width, by: side) {
                guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { return nil }
                var tile = NoopSceneTile(at: [UInt32(x), UInt32(y)], full: [UInt32(width), UInt32(height)])
                encoder.setComputePipelineState(pipeline)
                encoder.setTexture(square, index: 0)
                encoder.setBytes(&light, length: MemoryLayout<NoopSceneLight>.stride, index: 0)
                encoder.setBytes(&tile, length: MemoryLayout<NoopSceneTile>.stride, index: 1)
                encoder.dispatchThreadgroups(MTLSize(width: side / 16, height: side / 16, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
                encoder.endEncoding()
                buffer.commit()
                buffer.waitUntilCompleted()
                // iOS refuses the graphics chip to an app in the background: no half picture is ever kept.
                guard buffer.status == .completed else { return nil }
                let across = min(side, width - x), down = min(side, height - y)
                pixels.withUnsafeMutableBytes { all in
                    guard let start = all.baseAddress else { return }
                    square.getBytes(start + (y * width + x) * 4, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, across, down), mipmapLevel: 0)
                }
            }
        }
        guard let provider = CGDataProvider(data: pixels as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    /// A quarter of the size and out of focus by 13 pt.
    private static func blurred(_ sharp: CGImage) -> CGImage? {
        let small = CIImage(cgImage: sharp).transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25)), box = small.extent.integral
        let soft = small.clampedToExtent().applyingGaussianBlur(sigma: box.width / 440 * 13).cropped(to: box)
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(soft, from: box)
    }

    /// Whole or not at all: a file cut short would be read as a picture later.
    private static func write(_ image: CGImage, to file: URL) {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        if CGImageDestinationFinalize(out) { try? (data as Data).write(to: file, options: .atomic) }
    }
}
