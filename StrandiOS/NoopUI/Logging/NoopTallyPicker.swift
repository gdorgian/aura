import SwiftUI

/// "Your three": every Tally move as a picture tile, the three you count ringed and numbered. Tap a picked one
/// to take it out, tap another to put it in. One choice drives the + strip, the Fitness tiles and the widgets.
struct NoopTallyPicker: View {
    let close: () -> Void

    @AppStorage(NoopTallyPrefs.keysKey) private var keysRaw = Tally.defaultKeys.joined(separator: ",")
    /// Read before the first frame, so the sheet never opens empty and fills in (with a haptic) on appear.
    @State private var picked: [String]

    init(close: @escaping () -> Void) {
        self.close = close
        let raw = UserDefaults.standard.string(forKey: NoopTallyPrefs.keysKey) ?? Tally.defaultKeys.joined(separator: ",")
        _picked = State(initialValue: NoopTallyPrefs.exercises(raw).map(\.key))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                Text("Pick the three moves you do most. They show in +, on Fitness and in widgets.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(Tally.exercises) { e in tile(e) }
                }
                NoopActionButton(title: picked.count == 3 ? "Done" : String(localized: "Pick \(3 - picked.count) more"),
                                 enabled: picked.count == 3) {
                    keysRaw = picked.joined(separator: ",")
                    TallyLoggingHook.republish()
                    close()
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Your three", close: close) }
        .sensoryFeedback(.selection, trigger: picked)
    }

    private func tile(_ e: Tally.Exercise) -> some View {
        let hue = Color(hex: UInt32(e.hue))
        let slot = picked.firstIndex(of: e.key)
        let full = slot == nil && picked.count == 3
        return Button { withAnimation(NoopMotion.snap) { picked = NoopTallyPrefs.toggle(picked, e.key) } } label: {
            VStack(spacing: 8) {
                NoopLogTile(symbol: e.symbol, tint: hue, side: 56, picture: LogCatalog.item(id: e.itemID)?.picture)
                Text(e.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(slot == nil ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .fill(slot == nil ? AnyShapeStyle(NoopThemeFill()) : AnyShapeStyle(hue.opacity(0.16))))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .strokeBorder(slot == nil ? NoopHTMLColor.border : hue, lineWidth: slot == nil ? 0.5 : 2))
            .overlay(alignment: .topTrailing) {
                if let slot {
                    Text("\(slot + 1)").font(NoopHTMLFont.sans(NoopType.caption, weight: .bold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.canvas)
                        .frame(width: 22, height: 22).background(hue, in: Circle())
                        .padding(6)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .opacity(full ? 0.5 : 1)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(full)
        .accessibilityLabel(Text(e.name.noopLocalized))
        .accessibilityAddTraits(slot == nil ? [] : .isSelected)
    }
}
