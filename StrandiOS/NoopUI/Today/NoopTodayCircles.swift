#if os(iOS)
import SwiftUI
import StrandDesign
import StrandAnalytics

// MARK: - What Today's three circles show
//
// Every header with three circles has three places, named after the scores that stand there by default. The wearer
// gives each place another reading by holding it. A reading is never shown twice: choosing one that is on another
// place swaps the two.

/// A reading a circle can show, and the page a tap on it opens.
enum NoopCircle: String, CaseIterable, Identifiable {
    case sleep, recovery, strain, energy, food, stress
    var id: String { rawValue }

    /// The name under a circle; a key of the catalog.
    var title: String {
        switch self {
        case .sleep: "Sleep"
        case .recovery: "Recovery"
        case .strain: "Strain"
        case .energy: "Energy"
        case .food: "Food"
        case .stress: "Stress"
        }
    }
    /// Its name where there is room to say which reading of food it is.
    var name: String { (self == .food ? "Food score" : title).noopLocalized }

    var symbol: String {
        switch self {
        case .sleep: "moon.fill"
        case .recovery: "heart.fill"
        case .strain: "bolt.fill"
        case .energy: "battery.75percent"
        case .food: "fork.knife"
        case .stress: "gauge.with.dots.needle.50percent"
        }
    }
}

struct NoopTodayCircles: RawRepresentable, Equatable {
    static let key = "noop.today.circles"
    static let standard = NoopTodayCircles(recovery: .recovery, strain: .strain, sleep: .sleep)

    private var places: [NoopRingMetric: NoopCircle]

    private init(recovery: NoopCircle, strain: NoopCircle, sleep: NoopCircle) {
        places = [.recovery: recovery, .strain: strain, .sleep: sleep]
    }

    /// "recovery,strain,sleep", in the order of the places. Anything else, or a reading twice, is the default.
    init(rawValue: String) {
        let read = rawValue.split(separator: ",").compactMap { NoopCircle(rawValue: String($0)) }
        self = read.count == 3 && Set(read).count == 3 ? NoopTodayCircles(recovery: read[0], strain: read[1], sleep: read[2]) : .standard
    }

    var rawValue: String { NoopRingMetric.allCases.map { self[$0].rawValue }.joined(separator: ",") }

    subscript(place: NoopRingMetric) -> NoopCircle {
        get { places[place] ?? .recovery }
        set { places[place] = newValue }
    }

    func place(of circle: NoopCircle) -> NoopRingMetric? { NoopRingMetric.allCases.first { self[$0] == circle } }

    /// `circle` on `place`; the reading that was there goes where `circle` came from.
    func choosing(_ circle: NoopCircle, at place: NoopRingMetric) -> NoopTodayCircles {
        var made = self
        if let from = self.place(of: circle) { made[from] = self[place] }
        made[place] = circle
        return made
    }

    /// What is drawn: while food is turned off its place shows the first score that is not on the page, and a header
    /// built around Recovery keeps it in its own place. The choice itself is kept.
    func shown(foodOn: Bool, recoveryFixed: Bool = false) -> NoopTodayCircles {
        var made = self
        if !foodOn, let place = made.place(of: .food), let free = [NoopCircle.recovery, .strain, .sleep].first(where: { made.place(of: $0) == nil }) {
            made[place] = free
        }
        return recoveryFixed ? made.choosing(.recovery, at: .recovery) : made
    }

    /// Today's headers that have three circles; every theme's own is named so too.
    static func has(_ section: String) -> Bool { section.hasPrefix("rings") }
    /// Glance's sphere and Glow's dial draw Recovery and nothing else.
    static func recoveryFixed(_ section: String) -> Bool { section == "rings-glance" || section == "rings-glow" }
}

// MARK: The three readings that are not scores

extension NoopRingValues {
    /// Their figure as the wearer reads it; nil when not measured.
    func text(_ circle: NoopCircle) -> String? {
        switch circle {
        case .recovery: recovery.map { "\(Int($0.rounded()))" }
        case .strain: strain.map(noopStrainText)
        case .sleep: sleepMinutes.map { NoopRestRecord.duration($0) }
        case .energy: energy.map(NoopEnergyLevel.shown)
        case .food: food?.score.map { "\($0)" }
        case .stress: stress.map { String(format: "%.1f", locale: AppLanguage.activeLocale, NoopStressPalette.shown($0)) }
        }
    }

    /// 0…1 of its circle, as far as the draw-in has come.
    func fill(_ circle: NoopCircle) -> Double {
        let full: Double = switch circle {
        case .recovery: recoveryFill
        case .strain: strainFill
        case .sleep: sleepFill
        case .energy: (energy ?? 0) / 100 * drawn
        case .food: Double(food?.score ?? 0) / 100 * drawn
        case .stress: (stress ?? 0) / 3 * drawn
        }
        return min(1, max(0, full))
    }

    /// Energy's, food's and stress's own colour, the same in every theme; nil when not measured.
    func tint(_ circle: NoopCircle) -> Color? {
        switch circle {
        case .energy: energy.map(NoopEnergyLevel.color)
        case .food:
            switch food?.band {
            case .low: NoopHTMLColor.red
            case .fair: NoopHTMLColor.warm
            case .optimal: NoopHTMLColor.green
            case nil: nil
            }
        case .stress: stress.map(NoopStressPalette.color)
        case .recovery, .strain, .sleep: nil
        }
    }

    /// The same from pale to deep, for circles that shade along their length.
    func shades(_ circle: NoopCircle) -> (pale: Color, deep: Color) {
        let tint = tint(circle) ?? NoopHTMLColor.copy
        return (NoopRingDial.mix(tint, .white, 0.4), NoopRingDial.mix(tint, .black, 0.3))
    }

    /// Stress says Low, Medium or High, as on its card.
    func word(_ circle: NoopCircle) -> String? {
        circle == .stress ? stress.map { NoopStressPalette.name($0).noopLocalized } : nil
    }

    /// What VoiceOver reads after its name.
    func spoken(_ circle: NoopCircle) -> String {
        text(circle).map { [$0, word(circle)].compactMap { $0 }.joined(separator: ", ") } ?? String(localized: "no reading yet")
    }
}

// MARK: Choosing

/// Asks Today to start editing, from the last line of a circle's menu.
@MainActor
@Observable
final class NoopCirclesDoor {
    var asks = 0
}

private struct NoopCirclesDoorKey: EnvironmentKey {
    static let defaultValue: NoopCirclesDoor? = nil
}

extension EnvironmentValues {
    /// Set on Today only: a header drawn on a share card or in a preview has no menu.
    var noopCirclesDoor: NoopCirclesDoor? {
        get { self[NoopCirclesDoorKey.self] }
        set { self[NoopCirclesDoorKey.self] = newValue }
    }
}

extension View {
    /// Holding this circle chooses what it shows. Nil: a drawing of all three, whose menu has a line for each.
    func noopCircleMenu(_ place: NoopRingMetric?, recoveryFixed: Bool = false) -> some View {
        modifier(NoopCircleMenu(place: place, recoveryFixed: recoveryFixed))
    }
}

private struct NoopCircleMenu: ViewModifier {
    let place: NoopRingMetric?
    let recoveryFixed: Bool
    @Environment(\.noopCirclesDoor) private var door
    @AppStorage(NoopTodayCircles.key) private var circles = NoopTodayCircles.standard
    @AppStorage(NoopFood.key) private var foodOn = true

    func body(content: Content) -> some View {
        if let door {
            content
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .contextMenu {
                    if let place {
                        NoopCirclePicker(place: place, recoveryFixed: recoveryFixed)
                    } else {
                        NoopCirclePlaces(recoveryFixed: recoveryFixed)
                    }
                    Divider()
                    Button { door.asks += 1 } label: { Label("Edit page", systemImage: "square.grid.2x2") }
                }
                .accessibilityActions {
                    let shown = circles.shown(foodOn: foodOn, recoveryFixed: recoveryFixed)
                    ForEach(place.map { [$0] } ?? NoopCirclePlaces.places(recoveryFixed), id: \.self) { place in
                        ForEach(NoopCirclePicker.choices(foodOn: foodOn, recoveryFixed: recoveryFixed).filter { $0 != shown[place] }) { circle in
                            Button(String(localized: "Show \(circle.name) instead of \(shown[place].name)")) {
                                circles = circles.choosing(circle, at: place)
                            }
                        }
                    }
                }
        } else {
            content
        }
    }
}

/// The readings for one circle, the one it shows marked.
private struct NoopCirclePicker: View {
    let place: NoopRingMetric
    let recoveryFixed: Bool
    @AppStorage(NoopTodayCircles.key) private var circles = NoopTodayCircles.standard
    @AppStorage(NoopFood.key) private var foodOn = true

    static func choices(foodOn: Bool, recoveryFixed: Bool) -> [NoopCircle] {
        NoopCircle.allCases.filter { ($0 != .food || foodOn) && ($0 != .recovery || !recoveryFixed) }
    }

    var body: some View {
        Picker("This circle shows", selection: Binding(
            get: { circles.shown(foodOn: foodOn, recoveryFixed: recoveryFixed)[place] },
            set: { circle in
                NoopHaptics.play(.tick)
                noopWithAnimation(NoopMotion.swap) { circles = circles.choosing(circle, at: place) }
            })) {
            ForEach(Self.choices(foodOn: foodOn, recoveryFixed: recoveryFixed)) { circle in
                Label { Text(verbatim: circle.name) } icon: { Image(systemName: circle.symbol) }.tag(circle)
            }
        }
        .pickerStyle(.inline)
    }
}

/// A line for each circle, named by what it shows now.
struct NoopCirclePlaces: View {
    let recoveryFixed: Bool
    @AppStorage(NoopTodayCircles.key) private var circles = NoopTodayCircles.standard
    @AppStorage(NoopFood.key) private var foodOn = true

    static func places(_ recoveryFixed: Bool) -> [NoopRingMetric] { recoveryFixed ? [.strain, .sleep] : NoopRingMetric.allCases }

    var body: some View {
        let shown = circles.shown(foodOn: foodOn, recoveryFixed: recoveryFixed)
        ForEach(Self.places(recoveryFixed), id: \.self) { place in
            Menu {
                NoopCirclePicker(place: place, recoveryFixed: recoveryFixed)
            } label: {
                Label { Text(verbatim: shown[place].name) } icon: { Image(systemName: shown[place].symbol) }
            }
        }
    }
}
#endif
