import SwiftUI
import UIKit
import os

// MARK: - The serif of a recipe
//
// The system's own serif with its optical size set by hand: the display cut, with thin and thick strokes, for figures and
// titles, and a sturdier one for small figures. Its letters stop short of Georgian, so words in Georgian stay in the
// system's bold; figures are the serif's in every language.

enum NoopKitSerif {
    private static let kept = OSAllocatedUnfairLock(initialState: [CGFloat: Font]())
    /// The variable font's axes, as four-letter codes: optical size and weight.
    private static let optical = NSNumber(value: 0x6F70737A), weight = NSNumber(value: 0x77676874)

    static func font(_ size: CGFloat) -> Font {
        kept.withLock { fonts in
            if let font = fonts[size] { return font }
            let cut: [NSNumber: NSNumber] = [optical: NSNumber(value: Double(size >= 26 ? 256 : 64 + (size - 14) * 12)), weight: 640]
            let base = UIFont.systemFont(ofSize: size, weight: .bold).fontDescriptor
            let drawn = (base.withDesign(.serif) ?? base)
                .addingAttributes([UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): cut])
            let font = Font(UIFont(descriptor: drawn, size: size) as CTFont)
            fonts[size] = font
            return font
        }
    }

    /// A page's name, a section's, a card's headline.
    static func title(_ size: CGFloat) -> Font {
        AppLanguage.activeLocale.language.languageCode?.identifier == "ka" ? .system(size: size * 0.9, weight: .bold) : font(size)
    }
}

extension NoopThemeRecipe {
    /// Figures, and the names of pages and sections.
    var letters: Color { card.ink.map { Color(hex: $0) } ?? NoopHTMLColor.ink }
    /// Words and lines you can press, for a recipe that colours them; nil keeps Aura's.
    var action: Color? { style.controls == .colored ? selected.map { Color(hex: $0) } : nil }
    /// A card's headline.
    var headline: Font { figures == .serif ? NoopKitSerif.title(23) : NoopHTMLFont.sans(20, weight: .semibold) }
}

/// A sheet's name, centred between its buttons, so smaller than a page's.
struct NoopKitSheetName: ViewModifier {
    @Environment(\.noopRecipe) private var recipe

    func body(content: Content) -> some View {
        let own = recipe?.sheetTitle
        content.font(own ?? NoopHTMLFont.sheetTitle).tracking(own == nil ? -0.4 : 0)
            .foregroundStyle(own == nil ? NoopHTMLColor.ink : recipe?.letters ?? NoopHTMLColor.ink)
    }
}

/// The round buttons of a page in a recipe that colours its controls.
enum NoopKitColored {
    static let fill = Color(hex: 0x1C3341).opacity(0.80), line = Color(hex: 0x6F93A3).opacity(0.55)
    /// Words on a filled control.
    static let ink = Color(hex: 0x00301C)
}
