#if os(iOS)
import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Sober: colours, words and the sheets the page opens (22 Dec 2026)

extension DetoxLog.Target {
    var tint: Color {
        switch self {
        case .kind(.alcohol): NoopIntakeTone.alcohol
        case .kind(.smoking): Color(hex: 0xA9B8C9)
        case .kind(.drugs): Color(hex: 0xC6A2FF)
        case .kind(.sugar): Color(hex: 0xF5A3C7)
        case .kind(.caffeine): NoopIntakeTone.caffeine
        case .item, .own: SoberPack.of(self).tint
        }
    }
}

extension DetoxLog.Target {
    /// The switch for what a counter may count beside its own habit (`optionalItem`).
    var alsoCounts: String? {
        switch optionalItem {
        case "vape"?: "Vaping counts too"
        case "cannabis"?: "Cannabis counts too"
        default: nil
        }
    }
}

enum NoopSoberText {
    /// "5 h 12 min" under a day, then "12 days".
    static func free(seconds: Int) -> String {
        let days = seconds / SoberMath.day
        if days >= 1 { return days == 1 ? String(localized: "1 day") : String(localized: "\(days) days") }
        return seconds < 60 ? NoopDurationText.short(minutes: 0) : time(minutes: seconds / 60)
    }

    /// The dial's words: the largest part of the time free, its unit, and the part under it. Before the start it counts to it.
    static func dial(seconds: Int, dial: SoberMath.Dial, waits: Int?) -> (figure: String, unit: String, rest: String) {
        if let waits {
            let (figure, unit) = largest(waits)
            return (figure, unit, String(localized: "until you start"))
        }
        if dial.years > 0 {
            return (String(dial.years), unit(of: String(localized: "\(dial.years) years"), dial.years),
                    dial.done == 1 ? String(localized: "1 day") : String(localized: "\(dial.done) days"))
        }
        let (figure, unit) = largest(seconds)
        let rest = (seconds >= SoberMath.day ? seconds % SoberMath.day : seconds >= 3_600 ? seconds % 3_600 : 0) / 60
        return (figure, unit, rest == 0 ? "" : time(minutes: rest))
    }

    private static func largest(_ seconds: Int) -> (String, String) {
        let days = seconds / SoberMath.day, hours = seconds / 3_600
        if days >= 1 { return (String(days), unit(of: free(seconds: seconds), days)) }
        if hours >= 1 { return (String(hours), unit(of: Self.hours(hours), hours)) }
        let minutes = seconds / 60
        return (String(minutes), unit(of: minutes == 1 ? String(localized: "1 minute") : String(localized: "\(minutes) minutes"), minutes))
    }

    private static func hours(_ n: Int) -> String { n == 1 ? String(localized: "1 hour") : String(localized: "\(n) hours") }

    /// "days" out of "23 days", so the unit takes the form its language gives that number.
    private static func unit(of text: String, _ n: Int) -> String {
        text.replacingOccurrences(of: String(n), with: "").trimmingCharacters(in: .whitespaces)
    }

    /// "23 days, 6 hours", spoken.
    static func long(seconds: Int) -> String {
        guard seconds >= SoberMath.day else { let (n, unit) = largest(seconds); return n + " " + unit }
        let left = seconds % SoberMath.day / 3_600
        return left == 0 ? free(seconds: seconds) : free(seconds: seconds) + ", " + hours(left)
    }

    /// A milestone's name is its chip's: "7 days", "180 days", "2 years".
    static func milestone(_ days: Int) -> String { NoopChipText.name(SoberChip(days: days)) }

    /// "6h 12m", and whole hours with no empty part: "9h", "0h".
    static func time(minutes: Int) -> String {
        guard minutes % 60 == 0 else { return NoopDurationText.short(minutes: minutes) }
        return String(localized: "\(minutes / 60)h").replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// The sign of a currency, "€", for beside a number being typed.
    static func symbol(_ currency: String?) -> String {
        let format = NumberFormatter()
        format.numberStyle = .currency
        format.currencyCode = currency ?? Locale.current.currency?.identifier ?? "USD"
        return format.currencySymbol
    }

    /// The quit date: "3 Mar 2025".
    static func since(_ t: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(t)).formatted(.dateTime.day().month(.abbreviated).year())
    }

    static func money(_ value: Double, currency: String?) -> String {
        value.formatted(.currency(code: currency ?? Locale.current.currency?.identifier ?? "USD").precision(.fractionLength(0)))
    }

    /// What it saved so far, in money and time; nil until the wearer says what it cost.
    static func saved(_ d: DetoxLog.State, now: Int) -> String? {
        let seconds = d.seconds(now: now)
        var parts: [String] = []
        if let perDay = d.setup.moneyPerDay {
            parts.append(String(localized: "\(money(SoberMath.saved(perDay: perDay, seconds: seconds), currency: d.setup.currency)) saved"))
        }
        if let minutes = d.setup.minutesPerDay {
            parts.append(String(localized: "\(time(minutes: Int(SoberMath.saved(perDay: minutes, seconds: seconds)))) back"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

extension View {
    /// A card over the Sober page's sky: clear glass, as the rest of Aura.
    func noopSoberCard() -> some View {
        padding(NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(NoopStackSurface())
    }
}

/// What changed in the wearer's nights since the quit, against the 30 days before.
struct NoopSoberBodyCard: View {
    let counter: DetoxLog.State
    let comparison: DetoxLog.Comparison

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Your body since you quit")
            if comparison.ready { ready } else { waiting }
        }
        .noopSoberCard()
    }

    /// The most useful thing the nights say, in one line.
    static func headline(_ counter: DetoxLog.State, _ comparison: DetoxLog.Comparison) -> String {
        let visible = comparison.visible
        guard !visible.isEmpty else {
            return String(localized: "No clear change yet. Your nights look much as they did before.")
        }
        let list = visible.prefix(2).map(NoopDetoxText.phrase).formatted(.list(type: .and))
        return String(localized: "Since you quit: \(list).")
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text(Self.headline(counter, comparison))
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            NoopChangeRows(changes: comparison.changes)
            Text(String(localized: "\(comparison.duringNights) nights since, against \(comparison.beforeNights) in the 30 days before. Other things in your life change too, so read this as linked, not caused."))
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var waiting: some View {
        let have = min(comparison.duringNights, DetoxLog.minNights)
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text(comparison.beforeNights < DetoxLog.minNights
                 ? String(localized: "Aura compares with your nights in the month before you quit, and needs a week of them. It has fewer for this quit date.")
                 : String(localized: "Your nights tell after a week. \(have) of \(DetoxLog.minNights) nights so far."))
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            if comparison.beforeNights >= DetoxLog.minNights {
                HStack(spacing: NoopSpace.xs) {
                    ForEach(0..<DetoxLog.minNights, id: \.self) { i in
                        Circle().fill(i < have ? counter.target.tint : counter.target.tint.opacity(0.15))
                            .frame(width: 14, height: 14)
                    }
                }
                .accessibilityHidden(true)
            }
            Text("Then resting heart rate, HRV, sleep and Charge show here, before and since.".noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The wearer's own cost of the habit, a day: money in the phone's currency and minutes. Both optional.
struct NoopSoberCostFields: View {
    @Binding var money: String
    @Binding var minutes: String
    /// What the money is saved in; nil is the phone's own.
    let currency: String?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionLabel("What it cost you a day")
            HStack(spacing: NoopSpace.xs) {
                field($money, "Money a day", unit: NoopSoberText.symbol(currency), keyboard: .decimalPad)
                field($minutes, "Minutes a day", unit: String(localized: "min"), keyboard: .numberPad)
            }
            Text("Optional. Aura counts what you save and the time you get back.".noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(tint)
    }

    private func field(_ text: Binding<String>, _ title: String, unit: String, keyboard: UIKeyboardType) -> some View {
        NoopSoberAmountField(text: text, title: title, unit: unit, keyboard: keyboard)
            .font(NoopHTMLFont.sans(NoopType.body))
            .foregroundStyle(NoopHTMLColor.ink)
            .padding(.horizontal, NoopSpace.s)
            .frame(minHeight: 48)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
    }

    /// A typed amount in the phone's way of writing numbers, or nil.
    static func number(_ text: String) -> Double? {
        let typed = text.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return nil }
        return (try? Double(typed, format: .number)) ?? Double(typed.replacingOccurrences(of: ",", with: "."))
    }

    static func text(_ value: Double?) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(0...2))) } ?? ""
    }

    static func setup(money: String, minutes: String) -> DetoxLog.Setup {
        DetoxLog.Setup(moneyPerDay: number(money), currency: Locale.current.currency?.identifier, minutesPerDay: number(minutes))
    }
}

/// A number being typed with its unit after it, which stays when the field is filled. `title` is what VoiceOver says it is.
struct NoopSoberAmountField: View {
    @Binding var text: String
    let title: String
    let unit: String
    var keyboard = UIKeyboardType.decimalPad

    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            TextField("", text: $text, prompt: Text(verbatim: "0").foregroundStyle(NoopQuietInk()))
                .keyboardType(keyboard)
                .monospacedDigit()
                .accessibilityLabel(Text(verbatim: title.noopLocalized + ", " + unit))
            Text(verbatim: unit)
                .foregroundStyle(NoopHTMLColor.copy)
                .lineLimit(1).fixedSize()
                .accessibilityHidden(true)
        }
    }
}

/// Change a running counter's quit time and cost.
struct NoopSoberEditSheet: View {
    let counter: DetoxLog.State
    let save: (DetoxLog.Setup, Date) -> Void
    /// The one door to ending the counter.
    let end: () -> Void
    @State private var quit: Date
    @State private var money: String
    @State private var minutes: String
    @State private var both: Bool

    init(counter: DetoxLog.State, save: @escaping (DetoxLog.Setup, Date) -> Void, end: @escaping () -> Void) {
        self.counter = counter
        self.save = save
        self.end = end
        _quit = State(initialValue: Date(timeIntervalSince1970: TimeInterval(counter.started)))
        _money = State(initialValue: NoopSoberCostFields.text(counter.setup.moneyPerDay))
        _minutes = State(initialValue: NoopSoberCostFields.text(counter.setup.minutesPerDay))
        _both = State(initialValue: counter.setup.only == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text(counter.target.title.noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            DatePicker("Quit", selection: $quit, displayedComponents: [.date, .hourAndMinute])
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                .tint(counter.target.tint)
            NoopSoberCostFields(money: $money, minutes: $minutes, currency: counter.setup.currency, tint: counter.target.tint)
            if let also = counter.target.alsoCounts { NoopToggleRow(title: also, isOn: $both) }
            Spacer(minLength: 0)
            NoopActionButton(title: "Save") {
                var setup = NoopSoberCostFields.setup(money: money, minutes: minutes)
                if setup.moneyPerDay != nil, counter.setup.currency != nil { setup.currency = counter.setup.currency }
                // Turned off here, it stops counting from now on; what already counted stays.
                setup.only = both ? nil : counter.setup.only ?? Int(Date().timeIntervalSince1970)
                save(setup, quit)
            }
            .environment(\.noopAccent, NoopAccent(fill: counter.target.tint, ink: NoopHTMLColor.canvas))
            Button {
                NoopHaptics.play(.tick)
                end()
            } label: {
                Text("End this counter")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .frame(maxWidth: .infinity)
                    .noopHitTarget()
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
        .padding(NoopSpace.l)
    }
}

enum NoopDetoxText {
    static func day(_ t: Int) -> String {
        Date(timeIntervalSince1970: TimeInterval(t)).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    static func value(_ m: DetoxLog.Metric, _ v: Double) -> String {
        switch m {
        case .hrv: "\(Int(v.rounded())) ms"
        case .restingHR: "\(Int(v.rounded())) bpm"
        case .sleep: NoopDurationText.short(minutes: Int(v.rounded()))
        case .recovery: "\(Int(v.rounded())) %"
        }
    }

    static func delta(_ c: DetoxLog.Change) -> String {
        let sign = c.delta >= 0 ? "+" : "−"
        let a = abs(c.delta)
        switch c.metric {
        case .hrv: return "\(sign)\(Int((a / max(c.before, 1) * 100).rounded())) %"
        case .restingHR: return "\(sign)\(Int(a.rounded())) bpm"
        case .sleep: return "\(sign)\(NoopDurationText.short(minutes: Int(a.rounded())))"
        case .recovery: return "\(sign)\(Int(a.rounded()))"
        }
    }

    /// "HRV 16 % higher", "resting heart rate 3 bpm lower".
    static func phrase(_ c: DetoxLog.Change) -> String {
        let up = c.delta > 0
        let a = abs(c.delta)
        switch c.metric {
        case .hrv: return up ? String(localized: "HRV \(Int((a / max(c.before, 1) * 100).rounded())) % higher")
                             : String(localized: "HRV \(Int((a / max(c.before, 1) * 100).rounded())) % lower")
        case .restingHR: return up ? String(localized: "resting heart rate \(Int(a.rounded())) bpm higher")
                                   : String(localized: "resting heart rate \(Int(a.rounded())) bpm lower")
        case .sleep: return up ? String(localized: "\(NoopSoberText.time(minutes: Int(a.rounded()))) more sleep")
                               : String(localized: "\(NoopSoberText.time(minutes: Int(a.rounded()))) less sleep")
        case .recovery: return up ? String(localized: "recovery \(Int(a.rounded())) points higher")
                                  : String(localized: "recovery \(Int(a.rounded())) points lower")
        }
    }

    static let better = NoopHTMLColor.green
    static let worse = Color(hex: 0xF2A65A)
}

/// The detox's icon on its colour.
struct NoopDetoxDisc: View {
    let target: DetoxLog.Target
    var size: CGFloat = 34
    var body: some View {
        Image(systemName: target.symbol)
            .font(.system(size: size * 0.44, weight: .bold))
            .foregroundStyle(.black.opacity(0.7))
            .frame(width: size, height: size)
            .background(target.tint, in: Circle())
    }
}

/// A change in a small pill: green when it is better, amber when worse.
struct NoopDetoxDeltaChip: View {
    let change: DetoxLog.Change
    var body: some View {
        let tint = change.better == true ? NoopDetoxText.better : change.better == false ? NoopDetoxText.worse : NoopHTMLColor.muted
        HStack(spacing: 3) {
            Image(systemName: change.metric.symbol).font(.system(size: 10, weight: .bold))
            Text(NoopDetoxText.delta(change)).monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, NoopSpace.xs)
        .padding(.vertical, 4)
        .background(tint.opacity(0.14), in: Capsule())
    }
}

/// Before → now for each night measure, the change chip where it is past the wobble. Shared by the detox sheet and
/// fasting history.
struct NoopChangeRows: View {
    let changes: [DetoxLog.Change]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(changes.enumerated()), id: \.element.id) { i, c in
                if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                HStack(spacing: NoopSpace.xs) {
                    Image(systemName: c.metric.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.noopCardFaint)
                        .frame(width: 20)
                    Text(c.metric.title.noopLocalized)
                        .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    HStack(spacing: 4) {
                        Text(NoopDetoxText.value(c.metric, c.before)).foregroundStyle(.noopCardFaint)
                        Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.noopCardFaint)
                        Text(NoopDetoxText.value(c.metric, c.during)).foregroundStyle(NoopHTMLColor.ink)
                    }
                    .noopCardFont(.sans(NoopType.caption, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    if c.visible { NoopDetoxDeltaChip(change: c) }
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

#endif
