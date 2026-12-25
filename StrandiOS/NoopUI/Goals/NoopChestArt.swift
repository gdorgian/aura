#if os(iOS)
import SwiftUI
import StrandFitness

/// The reward chest, small and still: the very box the opening draws (`Tools/aura-chest` makes these pictures), in the
/// enamel of its rarity. One that waits to be opened stands a little open, with its light showing.
struct NoopChestArt: View {
    let tier: RewardChest.Tier
    var size: CGFloat = 150
    var waiting = false

    var body: some View {
        Group {
            if let picture = Self.picture(tier, waiting) { Image(uiImage: picture).resizable().interpolation(.high).scaledToFit() }
        }
        .frame(width: size, height: size * 318 / 384)
        .accessibilityHidden(true)
    }

    @MainActor private static var read: [String: UIImage] = [:]

    @MainActor private static func picture(_ tier: RewardChest.Tier, _ waiting: Bool) -> UIImage? {
        let name = "Chest-\(["common", "rare", "epic", "legendary"][tier.rawValue])\(waiting ? "-waiting" : "")"
        if let known = read[name] { return known }
        let picture = Bundle.main.url(forResource: name, withExtension: "heic", subdirectory: "AuraArt").flatMap { UIImage(contentsOfFile: $0.path) }
        read[name] = picture
        return picture
    }
}
#endif
