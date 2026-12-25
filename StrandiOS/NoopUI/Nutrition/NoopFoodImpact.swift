import ImageIO
import SwiftUI
import WhoopStore

// MARK: - What a food does to your day (10 Nov 2026)
//
// Aura's own answer to "should I eat this, and how much?": the day's calories before and after, what it uses of
// each macro left, what it does to food quality, and one line from Biscuit worked out on the phone. Every piece
// follows the amount live as the dial is turned.

// MARK: Macros: what it uses of what is left

struct NoopFoodMacroUse: View {
    let nutrient: Nutrient
    let add: Double
    let eaten: Double
    let goal: Double

    private var left: Double { goal - eaten }

    var body: some View {
        let share = left > 0 ? add / left : 0
        let over = nutrient != .protein && add > max(0, left) + 0.5
        let line: String = {
            if goal <= 0 { return "\(Self.grams(add)) g" }
            if left <= 0.5 { return nutrient == .protein ? String(localized: "goal already met") : String(localized: "\(Self.grams(add)) g past the goal") }
            if over { return String(localized: "\(Self.grams(add - left)) g past the goal") }
            return String(localized: "\(Int((share * 100).rounded()))% of what's left")
        }()
        HStack(spacing: 10) {
            Text(NoopMacroTone.name(nutrient).noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(1).minimumScaleFactor(0.65)
                .frame(width: 54, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(NoopMacroTone.color(nutrient).opacity(0.14))
                    Capsule().fill(over ? NoopHTMLColor.warm : NoopMacroTone.color(nutrient))
                        .frame(width: add > 0 ? max(5, geo.size.width * min(1, left > 0 ? share : 1)) : 0)
                }
            }
            .frame(height: 6)
            .noopAnimation(NoopMotion.glide, value: share)
            Text(line.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(over ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 128, alignment: .trailing)
                .contentTransition(.numericText(value: share))
        }
        .accessibilityElement(children: .combine)
    }

    static func grams(_ v: Double) -> String {
        v < 10 ? v.formatted(.number.precision(.fractionLength(0...1))) : Int(v.rounded()).formatted()
    }
}

// MARK: Amount dial

/// A ruler scrubbed by the thumb: ticks every step, the pack's own servings marked, a tick of haptics per step.
struct NoopAmountDial: View {
    @Binding var servings: Double
    /// One step, in servings (5 g of a 100 g reference is 0.05).
    let step: Double
    /// Marks worth naming, in servings: "1 serving", "15 g".
    let marks: [(value: Double, label: String)]
    let maximum: Double

    @State private var startValue: Double?
    private let spacing: CGFloat = 9

    var body: some View {
        GeometryReader { geo in
            let mid = geo.size.width / 2
            let count = Int((maximum / step).rounded())
            let current = servings / step
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    let first = max(0, Int(current) - Int(mid / spacing) - 2)
                    let last = min(count, Int(current) + Int(mid / spacing) + 2)
                    guard first <= last else { return }
                    for i in first...last {
                        let x = mid + (CGFloat(i) - CGFloat(current)) * spacing
                        let major = i % 5 == 0
                        let h: CGFloat = major ? 22 : 12
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: 8))
                        p.addLine(to: CGPoint(x: x, y: 8 + h))
                        let fade = 1 - min(1, abs(x - mid) / mid)
                        ctx.stroke(p, with: .color(Color.white.opacity((major ? 0.55 : 0.28) * Double(fade) + 0.05)),
                                   style: StrokeStyle(lineWidth: major ? 2 : 1.5, lineCap: .round))
                    }
                    for mark in marks {
                        let x = mid + (CGFloat(mark.value / step) - CGFloat(current)) * spacing
                        guard x > -40, x < size.width + 40 else { continue }
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 3, y: 36, width: 6, height: 6)), with: .color(NoopHTMLColor.aqua))
                        ctx.draw(Text(mark.label).font(NoopHTMLFont.sans(11, weight: .medium)).foregroundStyle(NoopHTMLColor.copy),
                                 at: CGPoint(x: min(max(x, 40), size.width - 40), y: 52))
                    }
                }
                // The needle: where the amount stands.
                Capsule().fill(NoopHTMLColor.aqua)
                    .frame(width: 4, height: 36)
                    .shadow(color: NoopHTMLColor.aqua.opacity(0.7), radius: 6)
                    .position(x: mid, y: 22)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if startValue == nil { startValue = servings }
                        let moved = -Double(value.translation.width / spacing) * step
                        let raw = (startValue ?? servings) + moved
                        let snapped = max(step, min(maximum, (raw / step).rounded() * step))
                        if abs(snapped - servings) > step / 2 { servings = snapped }
                    }
                    .onEnded { _ in startValue = nil }
            )
        }
        .frame(height: 62)
        .sensoryFeedback(.selection, trigger: servings)
        .accessibilityElement()
        .accessibilityLabel("Amount")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: servings = min(maximum, servings + step)
            case .decrement: servings = max(step, servings - step)
            @unknown default: break
            }
        }
    }
}

// MARK: The pack, on a plain tile

struct NoopPackPicture: View {
    let url: URL?
    /// A food from My foods: its kept photo, if it has one.
    var localID: String? = nil
    let fallbackSymbol: String
    /// The food's name: with no picture, its group's drawn icon stands in for the plain symbol (11 Nov 2026).
    var name: String? = nil
    /// The tile's side; 72 on the found-food card, smaller in lists.
    var side: CGFloat = 72
    @State private var image: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            // A kept photo of your own food wins over the pack picture, so only a food without one reads the cache here.
            if let image = image ?? (localID == nil ? url.flatMap({ NoopPackPictures.cached($0, maxPixel: side * displayScale) }) : nil) {
                // Pack shots come on white, so the tile is white and the picture sits inside it.
                Color.white
                Image(uiImage: image).resizable().scaledToFit()
                    .padding(NoopSpace.xxs + 2)
                    .transition(.opacity)
            } else {
                symbol
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .task(id: url) {
            if image == nil, let localID, let kept = await NoopFoodPhotos.image(for: localID) {
                image = kept
                return
            }
            guard let url, image == nil else { return }
            let maxPixel = side * displayScale
            if let hit = NoopPackPictures.cached(url, maxPixel: maxPixel) { image = hit; return }
            guard let loaded = await NoopPackPictures.load(url, maxPixel: maxPixel) else { return }
            noopWithAnimation(NoopMotion.reveal) { image = loaded }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var symbol: some View {
        // No pack photo (yet): the food's own picture, or a generic one, never a bare symbol.
        if let name {
            NoopFoodGroupTile(name: name, size: side)
        } else {
            plainSymbol
        }
    }

    private var plainSymbol: some View {
        ZStack {
            Rectangle().fill(NoopThemeFill(part: .raised))
            Image(systemName: fallbackSymbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.aqua)
        }
    }
}

/// Pack pictures from Open Food Facts, decoded at the tile's size and kept by URL, so a list that scrolls back
/// or a sheet that opens again does not download and decode them again.
enum NoopPackPictures {
    /// A tile is at most 72 pt (about 0.2 MB at 3x); 16 MB holds a long food list.
    nonisolated(unsafe) private static let memory = noopImageCache(megabytes: 16)

    static func cached(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        memory.object(forKey: cacheKey(url, maxPixel))
    }

    /// Downloaded and decoded off the main thread.
    static func load(_ url: URL, maxPixel: CGFloat) async -> UIImage? {
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let image = noopDownsample(CGImageSourceCreateWithData(data as CFData, nil), maxPixel: maxPixel) else { return nil }
        memory.setObject(image, forKey: cacheKey(url, maxPixel), cost: noopPixelBytes(image))
        return image
    }

    private static func cacheKey(_ url: URL, _ maxPixel: CGFloat) -> NSString {
        "\(url.absoluteString)-\(Int(maxPixel))" as NSString
    }
}
