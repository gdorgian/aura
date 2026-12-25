#if os(iOS)
import SwiftUI
import StrandFitness

/// Aura's own pictures for the What's New rows, drawn still on the row's tile: the thing itself as the app
/// shows it (a chest and a trophy), where the plain symbol says less. Nothing here
/// moves. Rows from GitHub's notes keep their symbol, so older apps read the same notes.
enum NoopWhatsNewArt {
    case trophies
}

struct NoopWhatsNewArtView: View {
    let art: NoopWhatsNewArt
    /// The tile's mark colour: white, or dark on a very light tint.
    let ink: Color
    let size: CGFloat

    var body: some View {
        switch art {
        case .trophies: trophies
        }
    }

    /// A chest with a trophy medal in front of it.
    private var trophies: some View {
        ZStack {
            NoopChestArt(tier: .legendary, size: size * 0.6)
                .frame(width: size * 0.6, height: size * 0.54)
                .offset(x: -size * 0.08, y: -size * 0.06)
            NoopMedal(title: String(localized: "Trophies"), symbol: "trophy.fill", enamel: Color(hex: 0x2A4D8F),
                      state: .earned(.three), size: .chip)
                .scaleEffect(size * 0.56 / NoopMedal.Size.chip.side)
                .offset(x: size * 0.17, y: size * 0.15)
        }
        .frame(width: size, height: size)
    }
}
#endif
