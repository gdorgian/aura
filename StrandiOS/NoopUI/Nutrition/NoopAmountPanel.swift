import SwiftUI
import WhoopStore

// MARK: - Choosing an amount (14 Nov 2026)
//
// Tap an amount and type it in whatever unit fits: the food's own servings ("1 medium"), grams, ounces, and for
// drinks millilitres and cups. A number pad with a fraction key ("1/2"), unit chips, Done.

/// One unit the amount can be typed in, as how many of the food's reference serving one of it is.
struct NoopAmountUnit: Identifiable, Equatable {
    var label: String
    var perUnit: Double
    /// One of the food's own servings ("1 medium"): the count is how many of it, not a weight.
    var isServing = false
    var id: String { label }

    /// The name shown on a chip and beside the value: "1 medium" reads "medium"; a long label from a database
    /// ("0.5 piece bagel 1 serving") reads "serving", with its weight when known.
    var short: String {
        guard isServing else { return label }
        var t = label.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("1 ") { t.removeFirst(2) }
        if t.count <= 12, !t.contains(where: \.isNumber) { return t }
        return String(localized: "serving")
    }

    /// The units a food can be typed in. `servings[0]` is the reference its nutrients describe; mass units only when
    /// its weight is known, volume units only for a drink (a serving measured in ml, where 1 ml is taken as 1 g).
    static func units(for servings: [FoodServing]) -> [NoopAmountUnit] {
        var out: [NoopAmountUnit] = []
        let ref = servings.first?.grams
        for (i, s) in servings.enumerated() {
            let per: Double? = i == 0 ? 1 : (ref.flatMap { r in s.grams.map { $0 / r } })
            guard let per, !s.label.isEmpty else { continue }
            // "100 g" / "100 ml" read better as the plain unit below.
            if s.label.range(of: #"^\d+(\.\d+)? ?(g|ml)$"#, options: .regularExpression) != nil { continue }
            out.append(NoopAmountUnit(label: s.label, perUnit: per, isServing: true))
        }
        if let ref, ref > 0 {
            let drink = servings.contains { $0.label.lowercased().contains("ml") }
            if drink {
                out += [("ml", 1), ("L", 1000), ("cup", 240), ("tbsp", 14.787), ("tsp", 4.929), ("fl oz", 29.574)]
                    .map { NoopAmountUnit(label: $0.0, perUnit: $0.1 / ref) }
            } else {
                out += [("g", 1), ("oz", 28.3495), ("lb", 453.592)].map { NoopAmountUnit(label: $0.0, perUnit: $0.1 / ref) }
            }
        }
        if out.isEmpty { out = [NoopAmountUnit(label: String(localized: "serving"), perUnit: 1, isServing: true)] }
        return out
    }

    /// "1/2", "1 1/2", "1,5", "150" → the number; nil when it is not one.
    static func parse(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty else { return nil }
        let parts = t.split(separator: " ").map(String.init)
        var total = 0.0
        for p in parts {
            if p.contains("/") {
                let f = p.split(separator: "/").map(String.init)
                guard f.count == 2, let a = Double(f[0]), let b = Double(f[1]), b != 0 else { return nil }
                total += a / b
            } else {
                guard let v = Double(p) else { return nil }
                total += v
            }
        }
        return total
    }

    static func text(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }
}

/// The panel: the value in its unit, the units as chips, a number pad. Hands back the amount in reference servings
/// and the unit it was typed in.
struct NoopAmountPanel: View {
    let title: String
    let units: [NoopAmountUnit]
    /// In reference servings.
    let start: Double
    var startUnit: NoopAmountUnit? = nil
    /// A second way back, as the recipe's weight has ("Use the ingredients' weight").
    var reset: (label: String, action: () -> Void)? = nil
    var onDone: (Double, NoopAmountUnit) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var unit: NoopAmountUnit
    @State private var text: String
    /// Typing starts fresh: the first key replaces the value shown.
    @State private var fresh = true

    init(title: String, units: [NoopAmountUnit], start: Double, startUnit: NoopAmountUnit? = nil,
         reset: (label: String, action: () -> Void)? = nil, onDone: @escaping (Double, NoopAmountUnit) -> Void) {
        self.title = title
        self.units = units
        self.start = start
        self.startUnit = startUnit
        self.reset = reset
        self.onDone = onDone
        let u = startUnit.flatMap { s in units.first { $0.label == s.label } } ?? units.first
            ?? NoopAmountUnit(label: "serving", perUnit: 1, isServing: true)
        _unit = State(initialValue: u)
        _text = State(initialValue: NoopAmountUnit.text(start / max(u.perUnit, 0.000001)))
    }

    private var value: Double? { NoopAmountUnit.parse(text) }

    var body: some View {
        VStack(spacing: NoopSpace.s) {
            // The value and its unit, with close beside it: no title bar, the panel is only as tall as its keys.
            HStack(alignment: .center) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(text.isEmpty ? "0" : text)
                        .font(NoopHTMLFont.outfit(36, weight: .medium)).tracking(-0.6).monospacedDigit()
                        .foregroundStyle(text.isEmpty ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                    Text(unit.short).font(NoopHTMLFont.sans(NoopType.body)).foregroundStyle(NoopHTMLColor.copy)
                        .lineLimit(1)
                }
                .animation(NoopMotion.quick, value: text)
                .accessibilityElement(children: .combine)
                Spacer(minLength: NoopSpace.s)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(NoopHTMLColor.copy)
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.08), in: Circle())
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Cancel")
            }

            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(units) { u in
                        NoopChip(title: u.short, isOn: u == unit) { switchUnit(to: u) }
                            .fixedSize()
                    }
                }
                .padding(.horizontal, NoopSpace.l)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -NoopSpace.l)

            keypad

            if let reset {
                Button {
                    reset.action()
                    dismiss()
                } label: {
                    Label(reset.label, systemImage: "arrow.counterclockwise")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.m)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: unit)
        .accessibilityLabel(title)
    }

    /// Fits the value row, the chips and the keypad, with nothing spare.
    static let height: CGFloat = 352

    private var keypad: some View {
        let keys: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [".", "0", "/"]]
        return HStack(alignment: .top, spacing: 6) {
            VStack(spacing: 6) {
                ForEach(keys, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(row, id: \.self) { k in key(k) }
                    }
                }
            }
            VStack(spacing: 6) {
                Button { press("⌫") } label: {
                    Image(systemName: "delete.left").font(.system(size: 17, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Delete")
                Button {
                    guard let value, value > 0 else { return }
                    onDone(value * unit.perUnit, unit)
                    NoopHaptics.play(.save)
                    dismiss()
                } label: {
                    Text("Done").font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.aquaInk)
                        .frame(maxWidth: .infinity, minHeight: 46 * 3 + 6 * 2)
                        .background((value ?? 0) > 0 ? NoopHTMLColor.aqua : NoopHTMLColor.aqua.opacity(0.35),
                                    in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .disabled((value ?? 0) <= 0)
            }
            .frame(width: 84)
        }
    }

    private func key(_ k: String) -> some View {
        Button { press(k) } label: {
            Text(k).font(NoopHTMLFont.outfit(NoopType.body, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private func press(_ k: String) {
        NoopHaptics.play(.tick)
        if k == "⌫" {
            fresh = false
            if !text.isEmpty { text.removeLast() }
            return
        }
        if fresh { text = ""; fresh = false }
        if k == ".", text.split(separator: " ").last?.contains(".") == true { return }
        if k == "/", text.contains("/") || text.isEmpty { return }
        guard text.count < 9 else { return }
        text += k
    }

    /// The same amount, said in the new unit.
    private func switchUnit(to u: NoopAmountUnit) {
        guard u != unit else { return }
        if let v = value { text = NoopAmountUnit.text(v * unit.perUnit / max(u.perUnit, 0.000001)) }
        unit = u
        fresh = true
    }
}
