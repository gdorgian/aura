#if os(iOS)
import SwiftUI

/// One picture tile of the exercise library's filter rows: a picture of a muscle group or a piece of gear over its
/// name. A chosen tile takes the accent as a border and a check. Equatable on what it draws, so a tile
/// stays still while the list under the rows changes.
struct NoopFilterTile: View, Equatable {
    enum Picture: Equatable {
        /// A picture in the asset catalog: `FitnessMuscle…` or `FitnessGear…`.
        case art(String)
        case symbol(String)
    }

    /// The gear with a picture. Raw values are the equipment ids (`TrainingEquipmentCatalog`).
    enum Gear: String, CaseIterable {
        case barbell, dumbbell, kettlebell, machine, cable, bodyweight, band, bench

        var picture: Picture { .art("FitnessGear" + rawValue.capitalized) }
    }

    let title: String
    let picture: Picture
    let lit: Bool
    /// More than one: the tile fills its grid cell and its title may wrap, for longer names (the scale picker).
    var lines = 1
    let action: () -> Void

    /// The action is the same toggle for the same tile, so only what is drawn decides a redraw.
    static func == (a: Self, b: Self) -> Bool {
        a.title == b.title && a.picture == b.picture && a.lit == b.lit && a.lines == b.lines
    }

    private var fills: Bool { lines > 1 }

    private var ink: Color { lit ? NoopHTMLColor.volt : NoopHTMLColor.inkSoft }

    var body: some View {
        Button(action: action) {
            VStack(spacing: NoopSpace.xs) {
                art
                    .frame(width: fills ? nil : 60, height: 60)
                    .frame(maxWidth: fills ? .infinity : nil)
                    .modifier(NoopStackSurface(radius: NoopRadius.control, inset: 0))
                    .noopTileChosen(lit, radius: NoopRadius.control)
                Text(title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(lit ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
                    .lineLimit(lines).minimumScaleFactor(0.75)
                    .frame(maxWidth: fills ? .infinity : nil, alignment: .top)
            }
            .frame(width: fills ? nil : 64)
            .frame(maxWidth: fills ? .infinity : nil, alignment: .top)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    @ViewBuilder private var art: some View {
        switch picture {
        case .art(let name):
            Image(name).resizable().interpolation(.high).scaledToFit().frame(width: 50, height: 50)
                .accessibilityHidden(true)
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 20, weight: .semibold)).foregroundStyle(ink)
                .accessibilityHidden(true)
        }
    }
}

/// A row of filter tiles that scrolls sideways out past the sheet's side margins, its first tile on the margin.
struct NoopFilterTileRow<Tiles: View>: View {
    let label: LocalizedStringKey
    @ViewBuilder var tiles: Tiles

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: NoopSpace.cardGap) { tiles }
        }
        .contentMargins(.horizontal, NoopSpace.gutter, for: .scrollContent)
        .padding(.horizontal, -NoopSpace.gutter)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
    }
}

extension View {
    /// A chosen tile: the accent as a border and a small check at the top trailing corner.
    func noopTileChosen(_ lit: Bool, radius: CGFloat) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(lit ? NoopHTMLColor.volt : .clear, lineWidth: 1.5))
            .overlay(alignment: .topTrailing) {
                if lit {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(NoopHTMLColor.voltInk, NoopHTMLColor.volt)
                        .padding(NoopSpace.xxs)
                        .accessibilityHidden(true)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
    }
}

/// A piece of gear's name from its id (`TrainingEquipmentCatalog`), in the app's language. Each name has a key
/// of its own: the catalog's bare "Box", "Plate" and "Band" are box breathing, a dinner plate and a heart-rate band.
enum NoopGearName {
    static func of(_ id: String) -> String {
        switch id {
        case "barbell": String(localized: "gear.barbell", defaultValue: "Barbell", comment: "Gym equipment")
        case "ez-bar": String(localized: "gear.ez-bar", defaultValue: "EZ bar", comment: "Gym equipment: the short curl bar with angled grips")
        case "trap-bar": String(localized: "gear.trap-bar", defaultValue: "Trap bar", comment: "Gym equipment: the hexagonal deadlift bar")
        case "smith-machine": String(localized: "gear.smith-machine", defaultValue: "Smith machine", comment: "Gym equipment")
        case "dumbbell": String(localized: "gear.dumbbell", defaultValue: "Dumbbell", comment: "Gym equipment")
        case "kettlebell": String(localized: "gear.kettlebell", defaultValue: "Kettlebell", comment: "Gym equipment")
        case "cable": String(localized: "gear.cable", defaultValue: "Cable", comment: "Gym equipment: the cable machine with a pulley")
        case "machine": String(localized: "gear.machine", defaultValue: "Machine", comment: "Gym equipment: a weight machine")
        case "band": String(localized: "gear.band", defaultValue: "Band", comment: "Gym equipment: a resistance band, not a wristband")
        case "bench": String(localized: "gear.bench", defaultValue: "Bench", comment: "Gym equipment: a weight bench")
        case "pull-up-bar": String(localized: "gear.pull-up-bar", defaultValue: "Pull-up bar", comment: "Gym equipment")
        case "dip-bar": String(localized: "gear.dip-bar", defaultValue: "Dip bar", comment: "Gym equipment: parallel bars for dips")
        case "squat-rack": String(localized: "gear.squat-rack", defaultValue: "Squat rack", comment: "Gym equipment")
        case "weight-belt": String(localized: "gear.weight-belt", defaultValue: "Weight belt", comment: "Gym equipment: a lifting belt")
        case "box": String(localized: "gear.box", defaultValue: "Box", comment: "Gym equipment: a plyo box to jump or step on, not box breathing")
        case "medicine-ball": String(localized: "gear.medicine-ball", defaultValue: "Medicine ball", comment: "Gym equipment")
        case "sled": String(localized: "gear.sled", defaultValue: "Sled", comment: "Gym equipment: a weighted sled to push or pull")
        case "rings": String(localized: "gear.rings", defaultValue: "Rings", comment: "Gym equipment: gymnastic rings, not activity rings")
        case "bodyweight": String(localized: "gear.bodyweight", defaultValue: "Bodyweight", comment: "Gym equipment: no equipment, the body's own weight")
        case "stability-ball": String(localized: "gear.stability-ball", defaultValue: "Stability ball", comment: "Gym equipment: a large inflatable exercise ball")
        case "bosu-ball": String(localized: "gear.bosu-ball", defaultValue: "BOSU ball", comment: "Gym equipment: a half ball for balance work")
        case "foam-roller": String(localized: "gear.foam-roller", defaultValue: "Foam roller", comment: "Gym equipment")
        case "ab-wheel": String(localized: "gear.ab-wheel", defaultValue: "Ab wheel", comment: "Gym equipment")
        case "rope": String(localized: "gear.rope", defaultValue: "Rope", comment: "Gym equipment: a climbing or battle rope")
        case "tire": String(localized: "gear.tire", defaultValue: "Tire", comment: "Gym equipment: a large tyre to flip or hit")
        case "hammer": String(localized: "gear.hammer", defaultValue: "Hammer", comment: "Gym equipment: a sledgehammer swung at a tyre")
        case "suspension-trainer": String(localized: "gear.suspension-trainer", defaultValue: "Suspension trainer", comment: "Gym equipment: suspension straps")
        case "sandbag": String(localized: "gear.sandbag", defaultValue: "Sandbag", comment: "Gym equipment")
        case "plate": String(localized: "gear.plate", defaultValue: "Plate", comment: "Gym equipment: a weight plate, not a dinner plate")
        case "jump-rope": String(localized: "gear.jump-rope", defaultValue: "Jump rope", comment: "Gym equipment: a skipping rope")
        case "massage-ball": String(localized: "gear.massage-ball", defaultValue: "Massage ball", comment: "Gym equipment")
        case "macebell": String(localized: "gear.macebell", defaultValue: "Macebell", comment: "Gym equipment: a long bar with a weighted ball at one end")
        case "hangboard": String(localized: "gear.hangboard", defaultValue: "Hangboard", comment: "Gym equipment: a board with small edges for finger training in climbing")
        case "climbing-wall": String(localized: "gear.climbing-wall", defaultValue: "Climbing wall", comment: "Gym equipment: a climbing or bouldering wall, campus board included")
        default: id.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }
}
#endif
