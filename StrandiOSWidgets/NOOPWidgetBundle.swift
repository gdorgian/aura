import WidgetKit
import SwiftUI
import StrandDesign

// MARK: - Aura widget additions

private enum AuraWidgetInk {
    static let surface = Color(hex: "#0F1312")
    static let primary = Color(hex: "#EDF1EF")
    static let secondary = Color(hex: "#C6CEC9")
    static let quiet = Color(hex: "#7F8A85")
    static let kicker = Color(hex: "#6C7570")
    static let aura = Color(hex: "#17A2E6")
    static let auraLight = Color(hex: "#8FD3F5")
}

private extension Font {
    static func noopOutfit(_ size: CGFloat, face: String = NoopSpecType.Face.outfitLight) -> Font {
        .custom(face, fixedSize: size)
    }

    static func noopSans(_ size: CGFloat, face: String = NoopSpecType.Face.sansRegular) -> Font {
        .custom(face, fixedSize: size)
    }
}

private struct EnergyWidgetView: View {
    let entry: NOOPEntry

    private var energy: NoopWidgetEnergySnapshot? {
        guard let energy = entry.snapshot.energy, energy.profileConfirmed == true else { return nil }
        return energy
    }

    private func whole(_ value: Int) -> String {
        value.formatted(.number.grouping(.automatic))
    }

    private var sourceLabel: String {
        switch energy?.source {
        case "appleSplit", "strapWornTime": String(localized: "measured")
        case "mixed": String(localized: "mixed")
        case "stepsEstimate": String(localized: "modelled")
        default: String(localized: "cold start")
        }
    }

    private var coverageLine: String {
        guard let coverage = energy?.coverage else { return String(localized: "coverage not available yet") }
        if coverage >= 0.8 { return String(localized: "saw most of the day") }
        if coverage >= 0.4 { return String(localized: "saw part of the day") }
        return String(localized: "saw only a little of the day")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("What today has cost")
                    .font(.noopSans(9.5, face: NoopSpecType.Face.sansSemiBold))
                    .tracking(1.33)
                    .textCase(String.noopHasCaps ? .uppercase : nil)
                    .foregroundStyle(AuraWidgetInk.kicker)
                Spacer(minLength: 8)
                Text(sourceLabel)
                    .font(.noopSans(9, face: NoopSpecType.Face.sansSemiBold))
                    .tracking(0.99)
                    .textCase(String.noopHasCaps ? .uppercase : nil)
                    .foregroundStyle(energy?.totalBurnedSoFar == nil
                                     ? AuraWidgetInk.secondary : AuraWidgetInk.auraLight)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                (energy?.totalBurnedSoFar == nil
                                 ? AuraWidgetInk.secondary : AuraWidgetInk.auraLight).opacity(0.42),
                                lineWidth: 0.5
                            )
                    )
            }

            if let total = energy?.totalBurnedSoFar {
                measuredBody(total)
            } else if let basal = energy?.estimatedBMR24h {
                coldStartBody(basal)
            } else {
                unavailableBody
            }
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func measuredBody(_ total: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(whole(total))
                .font(.noopOutfit(32))
                .tracking(-1.12)
                .monospacedDigit()
                .foregroundStyle(AuraWidgetInk.primary)
            Text("kcal so far")
                .font(.noopSans(11))
                .foregroundStyle(AuraWidgetInk.quiet)
        }
        .padding(.top, 7)

        if let basal = energy?.basalBurnedSoFar,
           let active = energy?.activeBurnedSoFar,
           basal + active > 0 {
            GeometryReader { proxy in
                let gap: CGFloat = 3
                let usable = max(0, proxy.size.width - gap)
                let basalWidth = usable * CGFloat(basal) / CGFloat(basal + active)
                HStack(spacing: gap) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(AuraWidgetInk.aura)
                        .frame(width: basalWidth)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(AuraWidgetInk.auraLight)
                }
            }
            .frame(height: 5)
            .padding(.top, 10)

            HStack(spacing: 14) {
                energySplitLabel(String(localized: "basal"), value: basal)
                energySplitLabel("active", value: active)
            }
            .padding(.top, 6)
        }

        Spacer(minLength: 6)

        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let low = energy?.projectedLow, let high = energy?.projectedHigh {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("heading for ")
                    Text("\(whole(low)) – \(whole(high))")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                }
            } else {
                Text("no defensible forecast yet")
            }
            Spacer(minLength: 8)
            Text(coverageLine)
                .font(.noopSans(10.5))
                .foregroundStyle(AuraWidgetInk.quiet)
        }
        .font(.noopSans(11.5))
        .foregroundStyle(AuraWidgetInk.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.78)
    }

    private func energySplitLabel(_ label: String, value: Int) -> some View {
        HStack(spacing: 4) {
            Text(label).foregroundStyle(AuraWidgetInk.quiet)
            Text(whole(value))
                .font(.noopSans(10.5, face: NoopSpecType.Face.sansSemiBold))
                .foregroundStyle(AuraWidgetInk.secondary)
        }
        .font(.noopSans(10.5))
    }

    @ViewBuilder
    private func coldStartBody(_ basal: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("about")
                .font(.noopSans(13))
                .foregroundStyle(AuraWidgetInk.quiet)
            Text(whole(basal))
                .font(.noopOutfit(32))
                .tracking(-1.12)
                .monospacedDigit()
                .foregroundStyle(AuraWidgetInk.secondary)
            Text("kcal, all day")
                .font(.noopSans(11))
                .foregroundStyle(AuraWidgetInk.quiet)
        }
        .padding(.top, 7)

        RoundedRectangle(cornerRadius: 2)
            .stroke(Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
            .frame(height: 5)
            .padding(.top, 10)
        Text("no measured spend yet · nothing to split")
            .font(.noopSans(10.5))
            .foregroundStyle(AuraWidgetInk.quiet)
            .padding(.top, 6)
        Spacer(minLength: 6)
        Text("A model of your basal day, stated as a model. The projection is absent because there is nothing yet to project from.")
            .font(.noopSans(11))
            .foregroundStyle(AuraWidgetInk.quiet)
            .lineLimit(2)
    }

    private var unavailableBody: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("—")
                .font(.noopOutfit(32))
                .foregroundStyle(AuraWidgetInk.quiet)
            Text("Add your body details before Aura can model a basal day. No spend or projection is shown in their place.")
                .font(.noopSans(11))
                .foregroundStyle(AuraWidgetInk.quiet)
                .lineLimit(3)
        }
        .padding(.top, 7)
    }
}

private struct EnergyWidget: Widget {
    static let kind = NoopWidgetFamilyRegistry.family(.energy).configurationKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: NOOPProvider()) { entry in
            EnergyWidgetView(entry: entry).widgetURL(WidgetLink.energy.url).noopStorageGate()
                .containerBackground(AuraWidgetInk.surface, for: .widget)
        }
        .configurationDisplayName(NoopWidgetFamilyRegistry.family(.energy).title)
        .description("What today has cost and the defensible range it is heading toward.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

/// The widget extension entry point. Bundles the glanceable widget, the three-ring widget, the
/// live-HR Live Activity, the K10 Coach brief widget (stored morning brief on Lock Screen / Home
/// Screen), the heart-rate trace widget (#1957), the stress curve widget (#2040), and the Lift Log
/// session Live Activity.
///
/// `NOOPRingsWidget` arrived complete with the Today redesign and was never registered here, so it
/// has never been installable despite shipping in the binary. It leads on Charge at systemSmall,
/// which the glanceable widget's lock-screen accessory also does; that overlap is deliberate and
/// belongs to the widget gallery's copy, not to this list.
@main
struct NOOPWidgetBundle: WidgetBundle {
    init() {
        // Widgets are a separate process; registering in the app does not make the package fonts
        // available here. Without this every gallery preview silently falls back to San Francisco.
        NoopSpecType.registerFonts()
        // Follow the language chosen in Aura (from this process's next launch).
        NoopSharedLanguage.adopt()

        #if DEBUG
        let registeredFamilyKinds = Set([
            NOOPWidget.kind,
            HeartRateWidget.kind,
            StressWidget.kind,
            NoopWidgetFamilyRegistry.family(.liftSession).configurationKind,
            EnergyWidget.kind,
            NOOPRingsWidget.kind,
            AlarmWidget.kind,
            SoberWidget.kind,
            SoberMomentWidget.kind,
        ] + NOOPLockScoresBundle.kinds)
        precondition(
            registeredFamilyKinds.union(WidgetPanels.kinds) == Set(NoopWidgetFamilyRegistry.families.map(\.configurationKind)),
            "Widget bundle and NoopWidgetFamilyRegistry have drifted"
        )
        #endif
    }

    var body: some Widget {
        // The gallery follows this order: Aura's own widgets first, the older ones behind.
        // WidgetKit's bundle builder takes ten entries; the rest ride in a nested bundle.
        NOOPPanelsBundle().body
        NOOPSoberBundle().body
        NOOPWidget()
        NOOPLockScoresBundle().body
        HeartRateWidget()
        NOOPLiveActivity()
        StressWidget()
        LiftLiveActivity()
        StreakLiveActivity()
        WaterLiveActivity()
        EnergyWidget()
        AlarmWidget()
        NOOPControlsBundle().body
    }
}

/// Sober outside Aura.
struct NOOPSoberBundle: WidgetBundle {
    var body: some Widget {
        SoberWidget()
        SoberMomentWidget()
        SoberUrgeLiveActivity()
    }
}

/// The Control Center buttons, on the versions that have them.
struct NOOPControlsBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 18.0, *) {
            SyncStrapControl()
            LiveHeartRateControl()
            AlarmControl()
            AddFoodControl()
            LogWaterControl()
            LogTallyControl()
            FastControl()
            TakeAMomentControl()
        }
    }
}

/// The sync Live Activity and the seven panel widgets that read `WidgetPanels`.
struct NOOPPanelsBundle: WidgetBundle {
    var body: some Widget {
        SleepWidget()
        StepsWidget()
        VitalsWidget()
        WeightWidget()
        WorkoutsWidget()
        TrainWidget()
        ConsistencyWidget()
        GoalWidget()
        FoodWidget()
        WaterWidget()
        StacksWidget()
        TallyWidget()
        MoodWidget()
        KeepersFireWidget()
        ChestRoadWidget()
        NOOPRingsWidget()
        SyncLiveActivity()
        FastLiveActivity()
        JetLagLiveActivity()
        BedtimeLiveActivity()
    }
}
