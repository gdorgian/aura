import CoreText
import ImageIO
import StrandDesign
import StrandFitness
import UIKit

/// Local, immutable artwork shared by the grid and the interactive renderer.
/// Only public design IDs index artwork. A person's dates and counter names never enter the cache.
nonisolated enum AuraMedalArt {
    struct Item: Decodable, Hashable, Sendable {
        var key, id, name: String
        let mesh, icon, kind, tone, light, tint, finish, family, metal: String
        let isPrivate: Bool
        let threshold: Double?
        let stampY: Int?
        var tier: Int
    }

    private struct Catalog: Decodable {
        let items: [Item]
        let annual: [String]
    }

    private static let root = Bundle.main.resourceURL?.appendingPathComponent("AuraArt", isDirectory: true)
    private static let catalog: Catalog? = {
        guard let url = root?.appendingPathComponent("Catalog.json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Catalog.self, from: data)
    }()
    static let items = catalog?.items ?? []
    private static let byKey = Dictionary(uniqueKeysWithValues: items.map { ($0.key, $0) })

    static func item(_ key: String) -> Item? {
        if let found = byKey[key] { return found }
        if key.hasPrefix("season-"), key.hasSuffix(".1") {
            let id = String(key.dropLast(2))
            guard let (year, season) = SeasonMedal.parse(id), year > 0,
                  var design = byKey["season-2027-\(season.rawValue).1"] else { return nil }
            design.key = key
            design.id = id
            design.name = "\(season.name) \(year)"
            return design
        }
        guard key.hasPrefix("sober-"), let days = Int(key.dropFirst(6)), days >= 365,
              days.isMultiple(of: 365), key == "sober-\(days)",
              let annual = catalog?.annual, !annual.isEmpty else { return nil }
        let years = days / 365
        let finish = annual[(years - 1) % annual.count]
        guard var design = items.first(where: { $0.kind == "chip" && $0.finish == finish }) else { return nil }
        design.key = key
        design.id = key
        design.name = "\(years) years"
        design.tier = 0
        return design
    }

    // NSCache provides thread-safe access from both SwiftUI and the rendering queue.
    private final class Previews: @unchecked Sendable {
        let images = NSCache<NSString, UIImage>()
        init() { images.totalCostLimit = 12 * 1024 * 1024 }
    }
    private static let previews = Previews()

    private static func preview(_ path: String, load: () -> UIImage?) -> UIImage? {
        if let image = previews.images.object(forKey: path as NSString) { return image }
        guard let image = load() else { return nil }
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        previews.images.setObject(image, forKey: path as NSString, cost: cost)
        return image
    }

    private static func bitmap(_ path: String) -> CGImage? {
        guard let url = root?.appendingPathComponent(path),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A trophy's or a season's small picture. A season of another year is struck, so read this off the main thread.
    /// A Sober chip has none: its still is struck from its days (`NoopChipPress`).
    static func thumbnail(_ key: String) -> UIImage? {
        guard let art = item(key), art.kind != "chip" else { return nil }
        return preview(key) {
            if byKey[key] != nil, let image = bitmap("Thumbnails/\(key).webp") {
                return UIImage(cgImage: image)
            }
            // A season of another year is struck here, with its own numeral.
            return NoopChipPress.shared.still(key, side: 248).map { UIImage(cgImage: $0) }
        }
    }

    /// The small picture without striking one: nil for a season of another year that was not struck yet.
    static func thumbnailMade(_ key: String) -> UIImage? {
        byKey[key] != nil ? thumbnail(key) : previews.images.object(forKey: key as NSString)
    }

    /// A trophy's picture as large as an opened one, for a card that is shared. Strike it off the main thread.
    static func portrait(_ key: String) -> UIImage? {
        preview("portrait-\(key)") { NoopChipPress.shared.still(key, side: 840).map { UIImage(cgImage: $0) } }
    }

    static func portraitMade(_ key: String) -> UIImage? { previews.images.object(forKey: "portrait-\(key)" as NSString) }

    /// A background's small picture, for a grid.
    static func tile(_ kind: String) -> UIImage? {
        guard AuraRoomStore.isBackground(kind) else { return nil }
        return preview("tile-\(kind)") { bitmap("Tiles/\(kind).jpg").map { UIImage(cgImage: $0) } }
    }

    /// A background's whole picture with its painted sky, `pixels` across at most. Read it off the main thread.
    static func scene(_ kind: String, pixels: Int) -> UIImage? {
        guard AuraRoomStore.isBackground(kind) else { return nil }
        return scaled("Scenes/\(kind).heic", pixels: pixels).map { UIImage(cgImage: $0) }
    }

    /// A background's land with no sky, for Today: `time` is day, night or rain, and evening for a premium one. Read it off the main thread.
    static func land(_ kind: String, _ time: String, pixels: Int) -> CGImage? {
        guard AuraRoomStore.isBackground(kind) else { return nil }
        return scaled("Land/\(kind)-\(time).heic", pixels: pixels)
    }

    private static func scaled(_ path: String, pixels: Int) -> CGImage? {
        guard let url = root?.appendingPathComponent(path),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    static func face(_ key: String) -> CGImage? {
        guard let art = item(key), let base = bitmap("Masks/\(art.kind == "season" ? art.icon : art.id).webp") else { return nil }
        if let y = art.stampY {
            let name = art.kind == "sport" ? "tier-\(art.tier)" : key
            guard let stamp = bitmap("Stamps/\(name).png") else { return nil }
            return compose(base) { g in
                g.draw(stamp, in: CGRect(x: -90, y: 512 - y - stamp.height, width: 180, height: stamp.height))
            }
        }
        return art.kind == "season" ? compose(base) { engraveFront(art, in: $0) } : base
    }

    private static func engraveFront(_ art: Item, in g: CGContext) {
        if let (year, _) = SeasonMedal.parse(art.id) {
            text(String(year), at: 313, size: 50, spacing: 9, in: g)
        }
    }

    static func back(_ key: String, title: String, subtitle: String, earned: Date?) -> CGImage? {
        guard let art = item(key) else { return nil }
        let hex = art.mesh == "hex"
        guard let base = bitmap(hex ? "Masks/back-hex.webp" : "Masks/back-coin.webp") else { return nil }
        return compose(base) { g in
            if hex { g.scaleBy(x: 0.925, y: 0.925) }
            let heading = art.isPrivate ? String(localized: "Milestone") : title
            let detail: String
            if art.isPrivate {
                detail = String(localized: "Tier \(art.tier) of 5")
            } else { detail = subtitle }
            engraveName(heading, in: g)
            caps(detail, at: 49, size: NoopChipArt.small(32), spacing: 6, in: g)
            g.setLineWidth(1.8)
            g.setLineCap(.round)
            for x: CGFloat in [-1, 1] {
                g.move(to: CGPoint(x: 40 * x, y: -119))
                g.addLine(to: CGPoint(x: 131 * x, y: -119))
            }
            g.strokePath()
            g.move(to: CGPoint(x: 0, y: -102))
            for (x, y): (CGFloat, CGFloat) in [(1, 1), (1, -1), (-1, -1), (-1, 1)] {
                let end = x == y ? CGPoint(x: x * 13, y: -119) : CGPoint(x: 0, y: -119 + y * 17)
                g.addQuadCurve(to: end, control: CGPoint(x: x * 1.5, y: -119 + y * 1.7))
            }
            g.fillPath()
            let caption: String
            let value: String
            if let earned {
                caption = String(localized: "Earned")
                value = earned.formatted(.dateTime.day().month(.abbreviated).year())
            } else {
                caption = String(localized: "Enamel")
                value = art.finish
            }
            caps(caption, at: 185, size: NoopChipArt.small(21), spacing: 6, in: g)
            text(value, at: 241, size: 40, spacing: 1, in: g)
        }
    }

    // Template artwork uses a 1024 px dial. Keep image data in sRGB bytes without a linear transfer.
    // Without a `base` it begins as plain enamel.
    static func compose(_ base: CGImage?, body: (CGContext) -> Void) -> CGImage? {
        let width = base?.width ?? 1024
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let g = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                    CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
        g.interpolationQuality = .none
        let whole = CGRect(x: 0, y: 0, width: width, height: width)
        if let base {
            g.draw(base, in: whole)
        } else {
            g.setFillColor(red: 0, green: 128 / 255, blue: 0, alpha: 1)
            g.fill(whole)
        }
        g.translateBy(x: CGFloat(width) / 2, y: CGFloat(width) / 2)
        // R = metal, G = brightness, B = relief. This is shader data, not a UI color.
        g.setFillColor(red: 1, green: 157 / 255, blue: 228 / 255, alpha: 1)
        g.setStrokeColor(red: 1, green: 157 / 255, blue: 228 / 255, alpha: 1)
        body(g)
        return g.makeImage()
    }

    /// The name on a back: on one line, or on two when one would make it small.
    private static func engraveName(_ name: String, in g: CGContext) {
        let size: CGFloat = 105, wide = width(name, size: size, serif: true)
        let words = name.split(separator: " ").map(String.init)
        guard wide > 530 / 0.68, words.count > 1 else { return text(name, at: -56, size: size, serif: true, in: g) }
        // Cut where the two lines are the most alike.
        let halves = (1..<words.count).map { (words[..<$0].joined(separator: " "), words[$0...].joined(separator: " ")) }
        func longer(_ lines: (String, String)) -> CGFloat { max(width(lines.0, size: size, serif: true), width(lines.1, size: size, serif: true)) }
        guard let lines = halves.min(by: { longer($0) < longer($1) }) else { return }
        // One size for both.
        let fitted = min(64, size * 560 / longer(lines))
        text(lines.0, at: -95, size: fitted, serif: true, width: 560, in: g)
        text(lines.1, at: -28, size: fitted, serif: true, width: 560, in: g)
    }

    /// A small label in capitals; as written and unspaced in a script without them (`String.noopHasCaps`).
    static func caps(_ value: String, at y: CGFloat, size: CGFloat, spacing: CGFloat, in g: CGContext) {
        text(value.noopCaps, at: y, size: size, spacing: String.noopHasCaps ? spacing : 0, in: g)
    }

    /// One line about the middle, `y` below it, made smaller to fit `width`.
    static func text(_ value: String, at y: CGFloat, size: CGFloat, spacing: CGFloat = 0,
                     serif: Bool = false, width: CGFloat? = nil, in g: CGContext) {
        let line = Self.line(value, size: size, spacing: spacing, serif: serif)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        let limit: CGFloat = width ?? (y > 210 ? 405 : (serif ? 530 : 614))
        let fit = min(1, limit / max(1, bounds.width))
        g.saveGState()
        g.translateBy(x: 0, y: -y)
        g.scaleBy(x: fit, y: fit)
        g.textMatrix = .identity
        g.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, g)
        g.restoreGState()
    }

    private static func line(_ value: String, size: CGFloat, spacing: CGFloat = 0, serif: Bool) -> CTLine {
        let name = serif ? NoopSpecType.Face.serifRegular : NoopSpecType.Face.outfitMedium
        let font = CTFontCreateWithName(name as CFString, size, nil)
        return CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
            .font: font, .kern: spacing, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]))
    }

    private static func width(_ value: String, size: CGFloat, serif: Bool) -> CGFloat {
        CTLineGetBoundsWithOptions(line(value, size: size, serif: serif), .useGlyphPathBounds).width
    }
}
