// Contact sheets for eyeballing the art: skipped unless BISCUIT_RENDER / BISCUIT_RENDER_PEEK name an output PNG.
import XCTest
import SwiftUI
@testable import Biscuit

@MainActor
final class BiscuitRenderMoods: XCTestCase {
    func testRender() throws {
        guard let out = ProcessInfo.processInfo.environment["BISCUIT_RENDER"] else { throw XCTSkip("no dir") }
        let grid = VStack(spacing: 4) {
            ForEach(0..<4) { row in
                HStack(spacing: 4) {
                    ForEach(0..<6) { col in
                        let mood = BiscuitMood.allCases[row * 6 + col]
                        VStack(spacing: 0) {
                            BiscuitStillView(mood: mood, bodyColor: .resting, framing: .head).frame(width: 90, height: 90)
                            Text(mood.rawValue).font(.system(size: 11)).foregroundStyle(.white)
                        }
                    }
                }
            }
        }.padding(8).background(Color.black)
        let r = ImageRenderer(content: grid); r.scale = 2
        let image = try XCTUnwrap(r.cgImage)
        let url = URL(fileURLWithPath: out)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}

@MainActor
final class BiscuitRenderPeek: XCTestCase {
    func testRenderPeek() throws {
        guard let out = ProcessInfo.processInfo.environment["BISCUIT_RENDER_PEEK"] else { throw XCTSkip("no dir") }
        var time = Date(timeIntervalSinceReferenceDate: 0)
        let outfits: Set<BiscuitOutfit> = ProcessInfo.processInfo.environment["BISCUIT_RENDER_GLASSES"] != nil ? [.glasses] : []
        let c = BiscuitController(mood: .curious, outfits: outfits, framing: .head, behaviorSeed: 1, clock: { time })
        c.looksAround = false; c.floats = false; c.cloudMotion = false
        time += 2
        _ = c.pose(at: time, reducedMotion: false)
        c.play(.peek)
        var frames: [[VectorObject]] = []
        for i in 0..<8 { frames.append(c.pose(at: time + Double(i) * 0.42, reducedMotion: false)) }
        let strip = HStack(spacing: 4) {
            ForEach(0..<frames.count, id: \.self) { i in
                BiscuitDrawing(objects: frames[i], framing: .head).frame(width: 90, height: 90)
            }
        }.padding(6).background(Color.black)
        let r = ImageRenderer(content: strip); r.scale = 2
        let image = try XCTUnwrap(r.cgImage)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}

@MainActor
final class BiscuitRenderEyes: XCTestCase {
    func testRenderEyes() throws {
        guard let out = ProcessInfo.processInfo.environment["BISCUIT_RENDER_EYES"] else { throw XCTSkip("no dir") }
        let moods: [BiscuitMood] = [.neutral, .happy, .angry, .sleepy, .sad]
        let grid = VStack(spacing: 4) {
            ForEach(BiscuitEyeStyle.allCases, id: \.self) { style in
                HStack(spacing: 4) {
                    ForEach(moods, id: \.self) { mood in
                        VStack(spacing: 0) {
                            BiscuitStillView(mood: mood, bodyColor: BiscuitColor(hex: 0x26A68F), eyes: style).frame(width: 110, height: 110)
                            Text("\(style.rawValue) \(mood.rawValue)").font(.system(size: 10)).foregroundStyle(.white)
                        }
                    }
                    BiscuitStillView(mood: .neutral, outfits: [.glasses], bodyColor: BiscuitColor(hex: 0x26A68F), framing: .head, eyes: style).frame(width: 110, height: 110)
                }
            }
        }.padding(8).background(Color.black)
        let r = ImageRenderer(content: grid); r.scale = 2
        let image = try XCTUnwrap(r.cgImage)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}

@MainActor
final class BiscuitRenderCloud: XCTestCase {
    func testRenderCloud() throws {
        guard let out = ProcessInfo.processInfo.environment["BISCUIT_RENDER_CLOUD"] else { throw XCTSkip("no dir") }
        var time = Date(timeIntervalSinceReferenceDate: 0)
        let c = BiscuitController(mood: .neutral, bodyColor: BiscuitColor(hex: 0x26A68F), behaviorSeed: 1, clock: { time })
        c.looksAround = false; c.floats = false
        time += 2
        var frames: [[VectorObject]] = []
        for i in 0..<4 { frames.append(c.pose(at: time + Double(i) * 1.5, reducedMotion: false)) }
        time += 6
        c.touchBegan(at: CGPoint(x: 50, y: 50), in: CGSize(width: 100, height: 100)); c.touchEnded()
        for i in 0..<4 { frames.append(c.pose(at: time + Double(i) * 0.5, reducedMotion: false)) }
        let strip = VStack(spacing: 4) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<4, id: \.self) { i in
                        BiscuitDrawing(objects: frames[row * 4 + i], framing: .body).frame(width: 150, height: 150)
                    }
                }
            }
        }.padding(6).background(Color(red: 0.05, green: 0.06, blue: 0.08))
        let r = ImageRenderer(content: strip); r.scale = 2
        let image = try XCTUnwrap(r.cgImage)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil); XCTAssertTrue(CGImageDestinationFinalize(dest))
    }
}
