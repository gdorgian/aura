import SwiftUI
import StrandDesign

// MARK: Smart scale

extension NoopAct5Screens {
    /// Devices › Smart scale: the switch on top; once it is on, the chosen scale's card with its key or set-up, and
    /// Change scale
    /// for the picker.
    var scaleScreen: some View {
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: NoopSpace.cardGap) {
                act5BackHeader("Devices") { navigation.back(or: .settingsDevices) }
                    .padding(.bottom, NoopSpace.xs)
                // A split window (the iPhone Duo open): Settings' pages before the fold, this page after it.
                settingsSidebar()
            } content: {
                dividedCard {
                    settingsSwitchLine("Smart scale",
                                       detail: "Adds Measure now to Fitness › Body, to weigh in and read your body composition directly from the scale.",
                                       symbol: NoopSettingsGlyph.scale.rawValue, tint: NoopHTMLColor.aqua) {
                        NoopA5TintToggle(isOn: smartScaleOn, tint: NoopSettingsColor.on, label: "Smart scale") { smartScaleOn.toggle() }
                    }
                }
                if smartScaleOn {
                    NoopLabeledSection(title: "Your scale", topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
                        NoopHTMLCard(padding: NoopSpace.cardPadding) { NoopScaleToggle() }
                    }
                    NoopScaleScanSection()
                } else {
                    Text("Turn it on to choose your scale. Aura reads it over Bluetooth, on this phone only.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopSettingsColor.note)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }
            }
        }
    }
}
