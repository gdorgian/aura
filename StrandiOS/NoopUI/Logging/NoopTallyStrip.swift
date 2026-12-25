import SwiftUI
import WhoopStore

/// Tally in the + sheet: the three moves you do between everything, each with today's count and one button
/// that logs your usual set. A hold offers other amounts and Edit: the tiles wiggle with a swap badge, and a
/// tap opens "Your three". Typing "30 push-ups" works too (`Tally.parse`); this is the one-tap way.
struct NoopTallyStrip: View {
    /// Today's day-log rows, for the counts.
    let todayRows: [LogEntryRow]
    /// Edit mode; the + sheet ends it on any tap elsewhere.
    @Binding var editing: Bool
    let log: (LogItem, LogInput.Parsed) -> Void

    @AppStorage(NoopTallyPrefs.keysKey) private var keysRaw = Tally.defaultKeys.joined(separator: ",")
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var choosing = false

    private var shown: [Tally.Exercise] { NoopTallyPrefs.exercises(keysRaw) }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, e in
                tile(e)
                    // A home-screen wiggle, neighbours out of step, so edit mode reads at a glance.
                    .noopEndless(editing && !reduceMotion, settle: .easeInOut(duration: 0.14)) { t in
                        // From half a swing in, so it starts from upright.
                        let angle = t > 0 ? 2.8 * NoopSwing.at(t + 0.07, up: 0.14) - 1.4 : 0
                        return NoopPose(degrees: i.isMultiple(of: 2) ? angle : -angle)
                    }
            }
        }
        .onDisappear { editing = false }
        .sheet(isPresented: $choosing) { NoopTallyPicker { choosing = false }.noopSheet() }
    }

    private func today(_ e: Tally.Exercise) -> Int {
        Int(todayRows.filter { $0.item == e.itemID }.compactMap(\.amount).reduce(0, +).rounded())
    }

    private func tile(_ e: Tally.Exercise) -> some View {
        let hue = Color(hex: UInt32(e.hue))
        let count = today(e)
        let usual = NoopTallyPrefs.usual(e)
        return Button { add(e, usual) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    NoopLogTile(symbol: e.symbol, tint: hue, side: 26, picture: LogCatalog.item(id: e.itemID)?.picture)
                    Text(e.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(1).minimumScaleFactor(0.7)
                }
                Text(e.seconds ? Tally.holdText(count) : "\(count)")
                    .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).monospacedDigit()
                    .foregroundStyle(count > 0 ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(NoopQuietInk()))
                    .contentTransition(.numericText(value: Double(count)))
                    .animation(reduceMotion ? nil : NoopMotion.snap, value: count)
                Text(e.seconds ? "+\(Tally.holdText(usual))" : "+\(usual)")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .bold)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.canvas)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(hue, in: Capsule())
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .fill(NoopThemeFade([hue.opacity(0.14)], from: .top, to: .bottom)))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(hue.opacity(0.22), lineWidth: 0.5))
            .overlay(alignment: .topTrailing) {
                if editing {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(NoopHTMLColor.canvas)
                        .frame(width: 22, height: 22).background(NoopHTMLColor.ink, in: Circle())
                        .offset(x: 6, y: -6)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(NoopMotion.snap, value: editing)
        }
        .buttonStyle(NoopHTMLPressStyle())
        // In edit mode a layer over the tile takes every tap, so it opens the picker and never logs: the + sheet's
        // tap-elsewhere gesture ends edit mode in the same tap, before the tile's own action would read it.
        .overlay {
            if editing {
                Color.clear.contentShape(Rectangle()).onTapGesture { choose() }
                    .accessibilityElement().accessibilityLabel(Text("\(e.name.noopLocalized), choose your three"))
                    .accessibilityAddTraits(.isButton)
            }
        }
        .contextMenu {
            Section(e.name.noopLocalized) {
                ForEach(NoopTallyPrefs.choices(e), id: \.self) { n in
                    Button(e.seconds ? "+\(Tally.holdText(n))" : "+\(n)") { add(e, n) }
                }
            }
            Button("Edit", systemImage: "pencil") {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                editing = true
            }
        }
        .accessibilityLabel(Text("\(e.name.noopLocalized), \(count) today"))
        .accessibilityHint(Text("Logs \(Tally.amountText(usual, of: e))"))
    }

    /// The + sheet's field keeps the keyboard up, which would cover the picker's grid and its Done button.
    private func choose() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        editing = false
        choosing = true
    }

    private func add(_ e: Tally.Exercise, _ amount: Int) {
        guard let item = LogCatalog.item(id: e.itemID) else { return }
        log(item, LogInput.Parsed(amount: Double(amount), unit: e.unit))
    }
}

/// Which moves the Tally strip shows and the set size each one remembers.
enum NoopTallyPrefs {
    static let keysKey = "noop.tally.keys"

    static func exercises(_ raw: String) -> [Tally.Exercise] {
        let keys = raw.split(separator: ",").map(String.init)
        let picked = keys.compactMap { k in Tally.exercises.first { $0.key == k } }
        return picked.isEmpty ? Tally.defaultKeys.compactMap { k in Tally.exercises.first { $0.key == k } } : picked
    }

    /// A tap in the picker: a picked move comes out, another goes in while fewer than three are picked.
    static func toggle(_ picked: [String], _ key: String) -> [String] {
        if picked.contains(key) { return picked.filter { $0 != key } }
        return picked.count < 3 ? picked + [key] : picked
    }

    /// The set this move was last logged at, which its button repeats.
    static func usual(_ e: Tally.Exercise) -> Int {
        let v = UserDefaults.standard.integer(forKey: "noop.tally.usual.\(e.key)")
        return v > 0 ? v : e.defaultAmount
    }

    static func remember(_ amount: Int, for e: Tally.Exercise) {
        UserDefaults.standard.set(amount, forKey: "noop.tally.usual.\(e.key)")
    }

    /// The amounts a hold on the tile offers.
    static func choices(_ e: Tally.Exercise) -> [Int] {
        e.seconds ? [15, 30, 45, 60, 90, 120] : [5, 10, 15, 20, 25, 30, 50]
    }
}
