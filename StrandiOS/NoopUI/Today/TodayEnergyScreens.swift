import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

/// The one Energy sheet: both Today cards, Energy and Calories, open it. The Energy level now
/// first, then the day's calories, then what moved the level with each session's calories beside its Energy.
/// The populated HTML person is never used here: every calorie figure is derived from today's EnergyEngine
/// summary, and the hourly chart is withheld until hour-level evidence is available rather than distributing one
/// daily total into invented columns.
struct NoopVerifiedEnergyScreen: View {
    var navigation: NoopNavigation
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    /// The day's Energy level (`NoopDayRecord.energyLevel`) and its sessions with their calories.
    var level: EnergyLevel.Day?
    /// What last night means for today (`NoopDayRecord.ahead`); nil for a past day.
    var ahead: DayAhead?
    var sessions: [NoopDayRecord.Session] = []
    /// False for a past day: "How do you feel now?" belongs to today only.
    var canLog = true
    /// A past day Today shows: its calories are that day's stored burn, so they never sit under another day's Energy.
    var pastDay: NoopDayRecord?
    @Environment(AppModel.self) private var model
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    /// Drawn in a sheet (13 Nov 2026): the sheet's own header closes it, so the back bar goes.
    @Environment(\.noopPageInSheet) private var inSheet
    // ProfileStore supplies plausible defaults (age 30, male, 75 kg, 178 cm). They are not the
    // wearer's data. Require an explicit review before using any of them for Energy.
    @AppStorage("noop.energy.profileConfirmed") private var profileConfirmed = false
    @State private var showingProfileConfirmation = false

    private var summary: DailyEnergySummary {
        let now = Date()
        let person = UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm,
                                 age: Double(profile.age), sex: profile.sex,
                                 stepTicksPerStep: profile.stepTicksPerStep)
        // The present cycle, as Today's card reads it, so the two state the same figure after midnight.
        return NoopCycleDay.energy(days: repo.days, key: NoopCycleDay.today(repo, now: now), profile: person, now: now,
                                    sources: repo.energySources)
    }

    /// The HTML's designed reading for today (or the past day shown), or nil (unconfirmed profile, nothing defensible).
    private var reading: NoopEnergyReading? {
        if let pastDay {
            return NoopEnergyReading.make(pastDay.energy, confirmed: profileConfirmed, past: true,
                                          since: pastDay.energy.flatMap { NoopCycleDay.date($0.day) })
        }
        return NoopEnergyReading.make(summary, confirmed: profileConfirmed,
                                      since: NoopCycleDay.date(NoopCycleDay.today(repo)))
    }

    /// A past day with no stored burn shows no Calories section.
    private var showsCalories: Bool { pastDay == nil || reading != nil }

    private var energyFigure: some View {
        HStack(alignment: .lastTextBaseline, spacing: 9) {
            Text(reading?.hero ?? "\u{2014}")
                .noopCardFont(.outfit200(50)).tracking(-2)
                .foregroundStyle(NoopOutlineInk(NoopHTMLColor.ink)).monospacedDigit()
                .fixedSize()
                .noopGlowFigure(reading?.hero ?? "\u{2014}", pitch: 5)
            if reading != nil {
                Text("kcal").noopCardFont(.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize()
            }
        }
    }

    @ViewBuilder private var energyChip: some View {
        if let chip = reading?.chip {
            NoopEnergyChip(label: chip, calibrating: reading?.chipCalibrating ?? false)
                .fixedSize()
        }
    }

    var body: some View {
        NoopScreen(bottomInset: inSheet ? 32 : 116, topInset: 58, columns: true) {
            // A split window (the iPhone Duo open): the figure with its split, heading and coverage before the fold,
            // what it read and why after it. With no profile yet, the profile form itself after the fold and why
            // before it: the figure alone left that side empty (Duo review, 17 Dec 2026).
            NoopSplitSwitch { splitPage } single: { onePage }
            .noopThemeCards(theme, .energy, neon: .energy).environment(\.noopOutlineFigures, true)
            .noopGlowPage(theme, .energy)
        }
        // The profile form after the fold on a split window: its number pads have no return key.
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showingProfileConfirmation) {
            NoopEnergyProfileConfirmation(profile: profile, didConfirm: confirmed)
                .noopSheet()
        }
    }

    /// Each side is boxed, so the page is small on the stack while it is put together.
    private var splitPage: AnyView {
        AnyView(NoopSpreadStack(spacing: 16) {
            backBar
            NoopEnergyLevelNow(day: level, ahead: ahead, canLog: canLog)
            if showsCalories {
                NoopSectionLabel("Calories")
                figureBlock
                if profileConfirmed {
                    if let reading { NoopEnergyReadingLines(reading: reading) }
                } else {
                    spendOnly
                    wornNote
                }
            }
        } content: {
            if showsCalories {
                if profileConfirmed {
                    if let reading, !reading.rows.isEmpty { readCard(reading.rows) }
                    spendOnly
                    wornNote
                } else {
                    NoopEnergyProfileConfirmation(profile: profile, inline: true, didConfirm: confirmed)
                }
            }
            NoopEnergyLevelMoves(day: level, sessions: sessions)
        })
    }

    private var onePage: AnyView {
        AnyView(VStack(alignment: .leading, spacing: 16) {
            backBar
            NoopEnergyLevelNow(day: level, ahead: ahead, canLog: canLog)
            if showsCalories {
                NoopSectionLabel("Calories")
                figureBlock
                // Nothing can be shown until the example profile is replaced by the wearer's own;
                // this is the one control that does it (the same sheet Your record opens).
                if !profileConfirmed { confirmButton }
                if let reading, !reading.rows.isEmpty { readCard(reading.rows) }
                spendOnly
                wornNote
            }
            NoopEnergyLevelMoves(day: level, sessions: sessions)
        })
    }

    private func confirmed() {
        profileConfirmed = true
        showingProfileConfirmation = false
        Task { await WidgetSnapshot.publish(from: model) }
    }

    @ViewBuilder private var backBar: some View {
        if !inSheet {
            // 18 pt under the bar, 16 of them from the stack.
            Act2BackBar(label: "Energy") { navigation.back(or: .today) }
                .padding(.bottom, 2)
        }
    }

    private var figureBlock: some View {
        VStack(alignment: .leading, spacing: 7) {
            // "about 1,780" with its chip is wider than a phone; the figure must never
            // truncate, so the chip drops under it when the row cannot hold both.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 9) {
                    energyFigure
                    Spacer(minLength: 0)
                    energyChip
                }
                .frame(height: 50, alignment: .bottom)
                VStack(alignment: .leading, spacing: 8) {
                    energyChip
                    energyFigure.frame(height: 50, alignment: .bottom)
                }
            }
            if let lead = reading?.lead {
                Text(lead.noopLocalized).noopCardFont(.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(4.5).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var confirmButton: some View {
        Button { showingProfileConfirmation = true } label: {
            Text("Confirm your body profile")
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(maxWidth: .infinity).frame(minHeight: 52)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    private var spendOnly: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Spend only").noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            Text("Aura estimates what the day cost because that changes a training decision. It will never set a number for you to eat against \u{2014} there is no target here, no deficit, and nothing remaining.")
                .noopCardFont(.sans(NoopType.caption)).foregroundStyle(Color(hex: 0xB7C3C9))
                .lineSpacing(4.5).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardGround(NoopHTMLColor.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
            .strokeBorder(NoopHTMLColor.blue.opacity(0.18), lineWidth: 0.5))
    }

    private var wornNote: some View {
        Text("Your resting rate counts for every hour. Movement comes only from the hours you wore your device.")
            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopNeonInk(NoopHTMLColor.copy.opacity(0.82), neon: NoopHTMLColor.inkSoft))
            .lineSpacing(4.5).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private func readCard(_ rows: [(k: String, v: String, note: String)]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NoopSectionLabel("What it read").padding(.top, 13).padding(.bottom, 6)
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(rows[index].k).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                        if !rows[index].note.isEmpty {
                            Text(rows[index].note).noopCardFont(.sans(NoopType.eyebrow))
                                .foregroundStyle(NoopNeonInk(NoopHTMLColor.copy.opacity(0.82), neon: NoopHTMLColor.inkSoft))
                                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    Text(rows[index].v).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink).monospacedDigit().fixedSize()
                }
                .padding(.vertical, 12)
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(Color.white.opacity(0.055)).frame(height: 0.5) }
                }
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }
}

/// A separate confirmation prevents the upstream ProfileStore's example defaults from becoming
/// an apparently measured energy result merely because the user opened the page.
struct NoopEnergyProfileConfirmation: View {
    var profile: ProfileStore
    /// The form alone, in a page (the Energy page's side after the fold on a split window), not a sheet.
    var inline = false
    let didConfirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var birthDay = ""
    @State private var birthMonth = ""
    @State private var birthYear = ""
    @State private var sex = ""
    @State private var weight = ""
    @State private var height = ""
    @State private var heightInches = ""
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue

    private var units: UnitSystem { UnitSystem(rawValue: unitSystemRaw) ?? .metric }
    /// Typed in the wearer's unit; checked and saved in kg and cm.
    private var parsedWeight: Double? { Self.weightKg(weight, units) }
    private var parsedHeight: Double? { Self.heightCm(height, inches: heightInches, units) }

    /// A typed weight (kg or lb) in kilograms.
    static func weightKg(_ text: String, _ units: UnitSystem) -> Double? {
        LiftFormat.number(text).map { LiftFormat.kilograms(fromDisplay: $0, system: units) }
    }

    /// A typed height in centimetres: centimetres, or feet plus inches (inches may be left empty).
    static func heightCm(_ text: String, inches: String, _ units: UnitSystem) -> Double? {
        guard let first = LiftFormat.number(text) else { return nil }
        guard units == .imperial else { return first }
        let extra = inches.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : LiftFormat.number(inches)
        return extra.map { UnitFormatter.feetInchesToCm(feet: first, inches: $0) }
    }
    private var parsedDateOfBirth: Date? {
        guard let day = Int(birthDay), let month = Int(birthMonth), let year = Int(birthYear),
              birthYear.count == 4, (1...31).contains(day), (1...12).contains(month) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.dateComponents([.year, .month, .day], from: date)
                == DateComponents(year: year, month: month, day: day),
              (13...100).contains(ProfileStore.years(from: date, to: Date())) else { return nil }
        return date
    }
    private var canConfirm: Bool {
        parsedDateOfBirth != nil && ["male", "female", "nonbinary"].contains(sex)
            && parsedWeight.map { (30...250).contains($0) && $0.isFinite } == true
            && parsedHeight.map { (120...230).contains($0) && $0.isFinite } == true
    }

    var body: some View {
        if inline {
            form
        } else {
            ScrollView {
                form.padding(.horizontal, 20).padding(.top, 9).padding(.bottom, 30)
            }
            .noopSheetHeader {
                NoopSheetHeader(title: "Your body profile", closeLabel: "Cancel") { dismiss() }
            }
            // The number pads have no return key; dragging the form down is the way out.
            .scrollDismissesKeyboard(.interactively)
            .background(NoopCanvasFill())
            .preferredColorScheme(.dark)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text("Enter your own values. The starting values in Aura are examples and will not be used for Energy until you save this form.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 16) {
                Text("Date of birth")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                HStack(spacing: 10) {
                    TextField("Day", text: $birthDay)
                    TextField("Month", text: $birthMonth)
                    TextField("Year", text: $birthYear)
                }
                .keyboardType(.numberPad)
                .textFieldStyle(.plain)
                .padding(11)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                // A menu picker outside a Form draws no label; without one "Choose" said nothing.
                HStack {
                    Text("Sex used for the estimate")
                        .foregroundStyle(sex.isEmpty ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    Spacer(minLength: 8)
                    Picker("Sex used for the estimate", selection: $sex) {
                        Text("Choose").tag("")
                        Text("Female").tag("female")
                        Text("Male").tag("male")
                        Text("Other").tag("nonbinary")
                    }
                    .labelsHidden()
                }
                .padding(.leading, 11)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                TextField(units == .imperial ? LocalizedStringKey("Weight in lb") : "Weight in kg", text: $weight)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.plain)
                    .overlay(alignment: .trailing) {
                        // Once filled, the placeholder is gone; the unit keeps the field named.
                        if !weight.isEmpty { Text(UnitFormatter.massUnit(units)).foregroundStyle(NoopHTMLColor.copy) }
                    }
                    .padding(11)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                if units == .imperial {
                    // Imperial height is feet and inches, the way it is said.
                    HStack(spacing: 10) {
                        TextField("Height, feet", text: $height)
                            .overlay(alignment: .trailing) {
                                if !height.isEmpty { Text("ft").foregroundStyle(NoopHTMLColor.copy) }
                            }
                        TextField("Inches", text: $heightInches)
                            .overlay(alignment: .trailing) {
                                if !heightInches.isEmpty { Text("in").foregroundStyle(NoopHTMLColor.copy) }
                            }
                    }
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.plain)
                    .padding(11)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    TextField("Height in cm", text: $height)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.plain)
                        .overlay(alignment: .trailing) {
                            // Once filled, the placeholder is gone; the unit keeps the field named.
                            if !height.isEmpty { Text("cm").foregroundStyle(NoopHTMLColor.copy) }
                        }
                        .padding(11)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .font(NoopHTMLFont.sans(NoopType.subhead))
            .tint(NoopHTMLColor.blue)
            .padding(18)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))

            Text("Energy is an estimate, not a diagnosis or a food target. You can change your profile later in Settings.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                guard canConfirm, let parsedDateOfBirth, let parsedWeight, let parsedHeight else { return }
                profile.dateOfBirth = parsedDateOfBirth
                profile.sex = sex
                profile.weightKg = parsedWeight
                profile.heightCm = parsedHeight
                didConfirm()
            } label: {
                Text("Save profile and show Energy")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(minHeight: 52)
            }
            .buttonStyle(NoopPlainHitStyle())
            .foregroundStyle(canConfirm ? AnyShapeStyle(NoopActionFill(NoopAccent(fill: NoopHTMLColor.blue), ink: true)) : AnyShapeStyle(NoopHTMLColor.copy))
            .background(canConfirm ? AnyShapeStyle(NoopActionFill(.blue)) : AnyShapeStyle(NoopThemeFill()),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .disabled(!canConfirm)
        }
    }
}
