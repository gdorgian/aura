import SwiftUI
import UIKit

// MARK: - Photos of foods the wearer made (9 Nov 2026)
//
// A food added by hand can carry a picture, so it is easy to recognise later in My foods. Kept on the phone
// only, one small JPEG per library food, next to the database; never backed up or sent anywhere.

enum NoopFoodPhotos {
    static var folder: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("FoodPhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func url(_ id: String) -> URL? {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        return folder?.appendingPathComponent(safe + ".jpg")
    }

    /// At most 600 px on its long side: plenty for a 44 pt thumbnail and a sheet header.
    static func save(_ image: UIImage, for id: String) {
        let side = max(image.size.width, image.size.height)
        let scale = min(1, 600 / max(side, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let small = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.8), let url = url(id) else { return }
        try? data.write(to: url, options: .atomic)
        memory.removeObject(forKey: url.lastPathComponent as NSString)
    }

    /// Decoded photos by file name, so every list row that shows a food does not read and decode it again.
    /// Saving or removing a photo drops its entry.
    // NSCache is safe to use from any thread.
    /// A photo is at most 600 px (about 1.4 MB decoded); 32 MB holds every row of a long food list.
    nonisolated(unsafe) private static let memory = noopImageCache(megabytes: 32)

    /// The kept photo: from memory at once, else read and decoded off the main thread, then kept.
    /// On the main actor so a hit returns without a hop.
    @MainActor static func image(for id: String) async -> UIImage? {
        guard let url = url(id) else { return nil }
        let key = url.lastPathComponent as NSString
        if let hit = memory.object(forKey: key) { return hit }
        let path = url.path
        guard let picture = await Task.detached(priority: .userInitiated, operation: {
            UIImage(contentsOfFile: path).map { $0.preparingForDisplay() ?? $0 }
        }).value else { return nil }
        memory.setObject(picture, forKey: key, cost: noopPixelBytes(picture))
        return picture
    }

    static func remove(for id: String) {
        guard let url = url(id) else { return }
        try? FileManager.default.removeItem(at: url)
        memory.removeObject(forKey: url.lastPathComponent as NSString)
    }
}

// MARK: - A picture chosen for your own food (15 Nov 2026)
//
// Your own food can wear one of the 3D food pictures. Kept on the phone like the photos above (settings, not the
// database, so no migration and no backup key), by the food's id and by its name, so typing that name again
// shows the same picture everywhere `NoopFoodEmoji.icon` is asked.

enum NoopFoodPictures {
    private static let byNameKey = "noop.food.picture.byName"
    private static let byIdKey = "noop.food.picture.byId"

    private static func key(_ name: String) -> String {
        name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The asset name (`food3d-…`) chosen for this food, by id first, then by name.
    static func chosen(id: String? = nil, name: String) -> String? {
        let defaults = UserDefaults.standard
        if let id, let hit = (defaults.dictionary(forKey: byIdKey) as? [String: String])?[id] { return hit }
        let k = key(name)
        guard !k.isEmpty else { return nil }
        return (defaults.dictionary(forKey: byNameKey) as? [String: String])?[k]
    }

    /// Keeps `picture` (nil clears it) for the food with this id and name.
    static func set(_ picture: String?, id: String?, name: String) {
        let defaults = UserDefaults.standard
        var names = defaults.dictionary(forKey: byNameKey) as? [String: String] ?? [:]
        let k = key(name)
        if !k.isEmpty { names[k] = picture }
        defaults.set(names, forKey: byNameKey)
        if let id {
            var ids = defaults.dictionary(forKey: byIdKey) as? [String: String] ?? [:]
            ids[id] = picture
            defaults.set(ids, forKey: byIdKey)
        }
    }

    /// Every food picture, in the picker's groups (asset names without the `food3d-` prefix).
    // picker-groups:begin
    static let groups: [(title: String, pictures: [String])] = [
        (String(localized: "Fruit"), ["apple", "green-apple", "apricot", "avocado", "banana", "blueberry", "cherry", "coconut", "dates", "fig", "grape", "grapefruit", "kiwi", "lemon", "lime", "mango", "melon", "orange", "peach", "pear", "pineapple", "pomegranate", "raspberry", "strawberry", "watermelon", "olive", "chestnut"]),
        (String(localized: "Vegetables"), ["asparagus", "beetroot", "broccoli", "carrot", "cauliflower", "corn", "cucumber", "eggplant", "garlic", "ginger", "green-beans", "lettuce", "mushroom", "onion", "peas", "pepper", "chili", "potato", "spinach", "sweet-potato", "tomato", "zucchini", "sauerkraut", "salad", "greek-salad", "beans"]),
        (String(localized: "Meat and fish"), ["bacon", "beef-mince", "chicken", "chicken-breast", "chicken-nuggets", "chicken-thigh", "chicken-whole", "chicken-wings", "fried-chicken", "ham", "hotdog", "kebab", "lamb-chops", "meat-on-bone", "meatballs", "mtsvadi", "pork-chop", "sausage", "steak", "souvlaki", "bbq-ribs", "schnitzel", "currywurst", "leberkaese", "fish", "salmon", "tuna-can", "shrimp", "crab", "lobster", "oyster", "squid", "tofu"]),
        (String(localized: "Eggs and dairy"), ["egg", "boiled-egg", "fried-egg", "poached-egg", "scrambled-eggs", "omelette", "cheese", "feta", "halloumi", "mozzarella", "cottage-cheese", "quark", "yogurt", "greek-yogurt-honey", "kefir", "ryazhenka", "butter", "milk", "oat-milk"]),
        (String(localized: "Bread and grains"), ["bread", "baguette", "broetchen", "schwarzbrot", "bagel", "bagel-cream-cheese", "croissant", "flatbread", "koulouri", "pretzel", "toast", "avocado-toast", "french-toast", "pancake", "waffle", "blini", "syrniki", "mchadi", "tsoureki", "oats", "cereal", "granola", "buckwheat", "rice", "quinoa", "noodles", "pasta", "crackers", "rice-cracker"]),
        (String(localized: "Dishes"), ["burger", "pizza", "sandwich", "pbj", "pulled-pork", "corn-dog", "mac-and-cheese", "wrap", "gyros", "doner", "taco", "sushi", "bento", "rice-ball", "curry", "dumpling", "fried-rice", "fries", "paella", "fondue", "tempura", "takeout", "tamale", "falafel", "canned-food", "moussaka", "pastitsio", "spanakopita", "tiropita", "gemista", "dolmades", "bamies", "gigantes", "hummus", "tzatziki", "taramosalata", "khachapuri", "khinkali", "khinkali-cheese", "khinkali-mushroom", "khinkali-potato", "lobiani", "pkhali", "badrijani", "lobio", "satsivi", "chakhokhbili", "chakapuli", "ajapsandali", "ojakhuri", "elarji", "spaetzle", "kartoffelsalat", "pelmeni", "vareniki", "olivier", "herring-under-fur-coat", "pirozhki"]),
        (String(localized: "Soups and stews"), ["soup", "chicken-soup", "lentil-soup", "fasolada", "stew", "borscht", "shchi", "solyanka", "kharcho", "chikhirtma"]),
        (String(localized: "Sweets and snacks"), ["cake", "birthday-cake", "cheesecake", "cupcake", "brownie", "cookie", "donut", "pie", "apple-pie", "apfelstrudel", "baklava", "galaktoboureko", "bougatsa", "loukoumades", "custard", "chocolate", "candy", "lollipop", "churchkhela", "gozinaki", "tklapi", "dango", "mooncake", "fortune-cookie", "sundae", "shaved-ice", "honey", "jam", "peanut-butter", "popcorn", "chips", "nuts", "almonds", "walnuts", "pistachios", "granola-bar", "protein-bar", "chia-pudding"]),
        (String(localized: "Drinks"), ["water", "sparkling-water", "mineral-water", "coffee", "espresso", "americano", "latte", "cappuccino", "iced-latte", "freddo-espresso", "freddo-cappuccino", "frappe", "greek-coffee", "bulletproof-coffee", "tea", "teapot", "iced-tea", "matcha-latte", "bubble-tea", "mate", "hot-chocolate", "juice", "orange-juice", "apfelschorle", "lemonade", "smoothie", "milkshake", "soda", "root-beer", "energy-drink", "sports-drink", "coconut-water", "kombucha", "kvass", "probiotic-drink", "protein-shake", "protein-drink", "electrolyte", "beer", "radler", "wine", "champagne", "cocktail", "spritz", "sake", "whisky", "ice"]),
        (String(localized: "Supplements"), ["multivitamin", "vitamin-capsule", "vitamin-c", "vitamin-d", "vitamin-b12", "iron", "calcium", "zinc", "capsule", "tablet", "gummy", "coq10", "melatonin", "collagen", "probiotic", "fiber", "protein-powder", "creatine", "bcaa", "pre-workout", "caffeine", "ashwagandha", "turmeric", "spirulina", "greens-powder", "lions-mane", "apple-cider-vinegar", "ginger-shot", "cod-liver-oil", "elderberry-syrup", "sea-moss", "royal-jelly", "bee-pollen", "propolis", "nutritional-yeast", "flaxseed", "chia-seeds", "pumpkin-seeds", "sunflower-seeds", "hemp-seeds"]),
        (String(localized: "Sauces and spreads"), ["ketchup", "mayonnaise", "mustard", "olive-oil", "soy-sauce", "pesto", "tahini", "hot-sauce", "tkemali", "salt"]),
    ]
    // picker-groups:end
}

/// Choose one of the 3D food pictures: grouped, with a search over each picture's words.
struct NoopFoodPicturePicker: View {
    let current: String?
    var onPick: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var shown: [(title: String, pictures: [String])] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return NoopFoodPictures.groups }
        return NoopFoodPictures.groups.compactMap { group in
            let hits = group.pictures.filter { picture in
                picture.replacingOccurrences(of: "-", with: " ").contains(q)
                    || NoopFoodEmoji.words(for: picture).contains { $0.contains(q) }
            }
            return hits.isEmpty ? nil : (group.title, hits)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                field
                if shown.isEmpty {
                    Text("No picture matches that.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
                ForEach(shown, id: \.title) { group in
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        Text(group.title.noopCaps)
                            .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2)
                            .foregroundStyle(NoopQuietInk())
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: NoopSpace.xs)], spacing: NoopSpace.xs) {
                            ForEach(group.pictures, id: \.self) { cell($0) }
                        }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader {
            NoopSheetHeader(title: "Choose a picture", closeLabel: "Cancel") { dismiss() } trailing: {
                if current != nil {
                    NoopSheetAction(title: "Remove", enabled: true) {
                        onPick(nil)
                        dismiss()
                    }
                }
            }
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
    }

    private var field: some View {
        HStack(spacing: NoopSpace.xs) {
            Image(systemName: "magnifyingglass").foregroundStyle(NoopQuietInk())
            TextField("", text: $query, prompt: Text("Search pictures").foregroundStyle(NoopQuietInk()))
                .autocorrectionDisabled()
                .font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(NoopHTMLColor.ink)
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(minHeight: 52)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private func cell(_ picture: String) -> some View {
        let asset = "food3d-" + picture
        let on = asset == current
        return Button {
            NoopHaptics.play(.tick)
            onPick(asset)
            dismiss()
        } label: {
            Image(asset).resizable().interpolation(.high).scaledToFit()
                .padding(8)
                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                .background(on ? NoopHTMLColor.aqua.opacity(0.22) : Color.white.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                    .strokeBorder(on ? NoopHTMLColor.aqua : .clear, lineWidth: 1.5))
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityLabel(picture.replacingOccurrences(of: "-", with: " "))
    }
}

/// A food's picture everywhere it is listed (14 Nov 2026): its own photo when one was kept, else its emoji or its
/// group's icon on a soft tile (`NoopFoodGroupTile`), so every food reads at a glance.
struct NoopFoodIcon: View {
    var id: String?
    let name: String
    var size: CGFloat = 40
    /// The emoji alone, no tile behind it: beside a big figure, where a tile reads as a placeholder.
    var bare = false
    @State private var image: UIImage?

    /// The name has its own picture (an emoji or a food group), not only the plain fork and knife.
    static func knows(_ name: String) -> Bool {
        NoopFoodEmoji.icon(name) != nil || NoopFoodEmoji.of(name) != nil || FoodQuality.group(of: name) != nil
    }

    var body: some View {
        ZStack {
            // A picture you chose for this food wins over its photo and its name's own picture.
            if let chosen = NoopFoodPictures.chosen(id: id, name: name) {
                if bare {
                    Image(chosen).resizable().interpolation(.high).scaledToFit()
                        .frame(width: size * 0.92, height: size * 0.92)
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                            .fill(NoopHTMLColor.aqua.opacity(0.10))
                        Image(chosen).resizable().interpolation(.high).scaledToFit().padding(size * 0.1)
                    }
                }
            } else if let image {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    .transition(.opacity)
            } else if bare, let icon = NoopFoodEmoji.icon(name) {
                Image(icon).resizable().interpolation(.high).scaledToFit()
                    .frame(width: size * 0.92, height: size * 0.92)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            } else if bare, let emoji = NoopFoodEmoji.of(name) {
                Text(emoji).font(.system(size: size * 0.86))
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
            } else {
                NoopFoodGroupTile(name: name, size: size)
            }
        }
        .frame(width: size, height: size)
        .task(id: id) {
            guard let id else { image = nil; return }
            image = await NoopFoodPhotos.image(for: id)
        }
        .accessibilityHidden(true)
    }
}

/// A food's own colour, read from its emoji: the average of the picture's coloured pixels, made a little richer, so a
/// banana's card glows yellow and a salad's green. Nil when the name has no emoji. Kept once worked out.
@MainActor
enum NoopFoodTint {
    private static var cache: [String: Color] = [:]

    static func of(_ name: String) -> Color? {
        guard let emoji = NoopFoodEmoji.of(name) else { return nil }
        if let hit = cache[emoji] { return hit }
        let renderer = ImageRenderer(content: Text(emoji).font(.system(size: 40)))
        renderer.scale = 1
        guard let cg = renderer.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] > 200 {
            let pr = Double(px[i]), pg = Double(px[i + 1]), pb = Double(px[i + 2])
            // Greys and near-whites (a plate, a wrapper) say little about the food.
            guard max(pr, pg, pb) - min(pr, pg, pb) > 40 else { continue }
            r += pr; g += pg; b += pb; n += 1
        }
        guard n > 0 else { return nil }
        let base = UIColor(red: r / n / 255, green: g / n / 255, blue: b / n / 255, alpha: 1)
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, a: CGFloat = 0
        base.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &a)
        let color = Color(hue: hue, saturation: min(1, sat * 1.25 + 0.1), brightness: max(0.75, bri))
        cache[emoji] = color
        return color
    }
}

/// A food sheet card: with the food's colour, the premium surface the water page's cards wear (a wash from the top,
/// a quiet light edge, depth); without, the plain card. The colour fades in when the food is named.
struct NoopFoodCardSurface: ViewModifier {
    let tint: Color?
    let on: Bool
    var radius: CGFloat = NoopRadius.card

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(NoopThemeFill())
                    if on, let tint {
                        shape.fill(LinearGradient(colors: [Color(hex: 0x1A2120), Color(hex: 0x111615)], startPoint: .top, endPoint: .bottom))
                        shape.fill(RadialGradient(colors: [tint.opacity(0.22), tint.opacity(0.05), .clear],
                                                  center: .top, startRadius: 0, endRadius: 320))
                            .transition(.opacity)
                    }
                }
                .shadow(color: .black.opacity(on && tint != nil ? 0.45 : 0), radius: 18, y: 10)
            }
            .overlay {
                if on, tint != nil {
                    shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.03)],
                                                      startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
            }
            .animation(.smooth(duration: 0.35), value: tint == nil)
    }
}
