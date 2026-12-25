#if os(iOS)
import PhotosUI
import StrandDesign
import SwiftUI

/// Your details, over You: photo, name, date of birth, sex, cycle tracking, height, weight and maximum heart rate.
/// Everything Aura knows about the wearer by their own word is here and nowhere else (it was the Profile sheet on
/// Settings until 25 Dec 2026). Nothing is lit until the wearer confirmed the four facts; a tap before that asks.
struct NoopYourDetailsSheet: View {
    var navigation: NoopNavigation
    @Environment(ProfileStore.self) private var profile
    @Environment(AppModel.self) private var model
    @AppStorage("noop.energy.profileConfirmed") private var confirmed = false
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(AppModel.cycleAwarenessKey) private var cycleOn = false
    @State private var photo: PhotosPickerItem?
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case confirm, cycle, birthday
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                who
                facts
                if profile.cycleAwarenessApplies { cycle }
                NoopSectionLabel("Body").padding(.horizontal, NoopSpace.xxs).padding(.top, NoopSpace.xs)
                NoopProfileCard { bodyRows }
                Text("Your name and photo stay on this iPhone.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopSettingsColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, NoopSpace.xxs)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xl).padding(.top, NoopSpace.xs)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .noopSheetHeader {
            NoopSheetHeader(title: "Your details") { navigation.profileSheetPresented = false }
        }
        .background(NoopCanvasFill())
        .sheet(item: $sheet) { which in
            switch which {
            case .confirm:
                NoopEnergyProfileConfirmation(profile: profile) {
                    confirmed = true
                    sheet = nil
                    Task { await WidgetSnapshot.publish(from: model) }
                }
                .noopSheet()
            case .cycle:
                NoopCycleSetupSheet(editing: cycleOn, started: { sheet = nil }, close: { sheet = nil }).noopSheet()
            case .birthday:
                NoopBirthdaySheet(date: profile.dateOfBirth) { profile.dateOfBirth = Calendar.current.startOfDay(for: $0) }.noopFloatingSheet(height: 380)
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) { profile.setAvatar(data) }
                photo = nil
            }
        }
    }

    // MARK: Who

    private var who: some View {
        NoopProfileCard {
            VStack(spacing: NoopSpace.m) {
                NoopProfilePhoto(item: $photo)
                Divider().overlay(NoopHTMLColor.border)
                HStack(spacing: NoopSpace.s) {
                    NoopRowTitle(text: "Name")
                    TextField("What Today greets you by", text: Bindable(profile).name)
                        .font(.body)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .accessibilityLabel("Name")
                }
                .frame(minHeight: NoopSettingsRow.minHeight)
            }
            .padding(.top, NoopSpace.m)
        }
    }

    // MARK: Date of birth and sex

    private var facts: some View {
        NoopProfileCard {
            Button { edit { sheet = .birthday } } label: {
                row("Date of birth", detail: "Your age is derived from this, so it advances on its own. Nothing else in the app asks for it.",
                    value: confirmed ? birthday : String(localized: "Add"))
            }
            .buttonStyle(NoopSettingsRowPressStyle())
            .accessibilityElement(children: .combine)
            Divider().overlay(NoopHTMLColor.border)
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                title("Sex", detail: "used in the calorie and VO₂max models")
                NoopTabs(options: [("Male", "male"), ("Female", "female"), ("Other", "nonbinary")],
                         selection: Binding(get: { confirmed ? profile.sex : "" },
                                            set: { value in edit { profile.sex = value } }))
            }
            .padding(.vertical, NoopSpace.s)
        }
    }

    /// "12 March 1997 · 29 years", in the wearer's own order of day and month.
    private var birthday: String {
        "\(profile.dateOfBirth.formatted(.dateTime.day().month(.wide).year())) · \(String(localized: "\(profile.age) years"))"
    }

    // MARK: Cycle

    /// Off until set up; turned off, every log is kept.
    private var cycle: some View {
        NoopProfileCard {
            HStack(spacing: NoopSpace.s) {
                title("Cycle tracking", detail: "Your period, symptoms and phase, with what your nights show about each phase. Everything stays on this phone.")
                Spacer(minLength: NoopSpace.xxs)
                NoopSwitch(isOn: cycleOn, label: "Cycle tracking") {
                    if cycleOn {
                        cycleOn = false
                        Task { await model.cycleTrackingChanged() }
                    } else {
                        sheet = .cycle
                    }
                }
            }
            .padding(.vertical, NoopSpace.s)
            if cycleOn {
                Divider().overlay(NoopHTMLColor.border)
                Button { sheet = .cycle } label: {
                    row("Your cycle", detail: "Natural or hormonal, the usual lengths and Apple Health")
                }
                .buttonStyle(NoopSettingsRowPressStyle())
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Body

    /// Height and maximum heart rate with the limits Body and Settings › Fitness use; weight is the newest weigh-in,
    /// so its row opens Body's log, where a new one is saved.
    @ViewBuilder private var bodyRows: some View {
        let units = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        let add = String(localized: "Add")
        stepper("Height", detail: "used for calories and BMI",
                value: confirmed ? NoopBodyFormat.height(profile.heightCm, units) : add,
                minus: { edit { profile.heightCm = NoopBodyFormat.steppedHeight(profile.heightCm, up: false, units) } },
                plus: { edit { profile.heightCm = NoopBodyFormat.steppedHeight(profile.heightCm, up: true, units) } })
        Divider().overlay(NoopHTMLColor.border)
        Button {
            navigation.profileSheetPresented = false
            navigation.bodyOpensMeasuring = true
            NoopSheetExit.then { navigation.push(.fitnessBody) }
        } label: {
            row("Weight", detail: "your newest weigh-in; a new one is logged on Body",
                value: confirmed ? NoopBodyFormat.label(NoopBodyFormat.display(profile.weightKg, .weight, units), .weight, units) : add)
        }
        .buttonStyle(NoopSettingsRowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens Body to log a weigh-in")
        Divider().overlay(NoopHTMLColor.border)
        stepper("Maximum heart rate", detail: profile.maxHeartRateSource(confirmed: confirmed),
                value: profile.maxHeartRateText(confirmed: confirmed, empty: add),
                minus: { profile.stepMaxHeartRate(up: false) }, plus: { profile.stepMaxHeartRate(up: true) })
    }

    // MARK: Parts

    /// Edits to the four confirmed facts go through the confirmation first, once.
    private func edit(_ change: () -> Void) {
        guard confirmed else { sheet = .confirm; return }
        change()
    }

    private func title(_ text: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            NoopRowTitle(text: text)
            if !detail.isEmpty {
                Text(detail.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A row that opens something. The value stands under the title where both do not fit on one line.
    private func row(_ text: String, detail: String, value: String? = nil) -> some View {
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: NoopSpace.xs) {
                        Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead)).lineLimit(1)
                        Spacer(minLength: NoopSpace.xs)
                        if let value { figure(value).lineLimit(1) }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        NoopRowTitle(text: text)
                        if let value { figure(value) }
                    }
                }
                Text(detail.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopSettingsColor.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            NoopChevron()
        }
        .foregroundStyle(.white)
        .frame(minHeight: 66)
        .padding(.vertical, NoopSpace.xs)
        .contentShape(Rectangle())
    }

    private func figure(_ value: String) -> Text {
        Text(verbatim: value).font(NoopHTMLFont.outfit(NoopType.subhead)).monospacedDigit().foregroundStyle(NoopSettingsColor.secondary)
    }

    private func stepper(_ text: String, detail: String, value: String,
                         minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            title(text, detail: detail)
            Spacer(minLength: NoopSpace.xxs)
            NoopStepperValue(title: text, value: value, minus: minus, plus: plus)
        }
        .frame(minHeight: 66)
        .padding(.vertical, NoopSpace.s)
    }
}

/// The date of birth on iOS's wheels, for an age from 13 to 100. Saved with Done; closed otherwise, nothing changes.
private struct NoopBirthdaySheet: View {
    let save: (Date) -> Void
    @State private var date: Date
    @Environment(\.dismiss) private var dismiss
    private let range: ClosedRange<Date>

    init(date: Date, save: @escaping (Date) -> Void) {
        self.save = save
        let range = ProfileStore.birthdays(on: Date())
        self.range = range
        _date = State(initialValue: min(max(date, range.lowerBound), range.upperBound))
    }

    var body: some View {
        VStack(spacing: NoopSpace.m) {
            NoopSheetHeader(title: "Date of birth") { dismiss() }
            DatePicker("Date of birth", selection: $date, in: range, displayedComponents: .date)
                .datePickerStyle(.wheel).labelsHidden()
                .frame(maxWidth: .infinity)
            NoopActionButton(title: "Done") { save(date); dismiss() }
        }
        .padding(NoopSpace.l)
    }
}

extension ProfileStore {
    /// The dates of birth that give an age from 13 to 100 on `today`.
    nonisolated static func birthdays(on today: Date, calendar: Calendar = .current) -> ClosedRange<Date> {
        let day = calendar.startOfDay(for: today)
        // The day after the 101st birthday back is still 100 years old.
        let oldest = calendar.date(byAdding: .year, value: -101, to: day).flatMap { calendar.date(byAdding: .day, value: 1, to: $0) } ?? day
        let youngest = calendar.date(byAdding: .year, value: -13, to: day) ?? day
        return min(oldest, youngest)...youngest
    }

    /// Settings › Fitness and Your details show and step the maximum heart rate with this one copy.
    func maxHeartRateText(confirmed: Bool, empty: String) -> String {
        hrMaxOverride > 0 || confirmed ? String(localized: "\(hrMax) bpm") : empty
    }

    /// Where a maximum the wearer set came from; empty while Aura works it out.
    var maxHeartRateNote: String {
        guard hrMaxOverride > 0 else { return "" }
        return hrMaxSource == "measured" ? String(localized: "held for 30 seconds, measured on you") : String(localized: "manual override")
    }

    /// Which maximum the zones and Effort use: the wearer's own, a held peak they accepted, the level held in
    /// workouts, or the age formula.
    func maxHeartRateSource(confirmed: Bool) -> String {
        let note = maxHeartRateNote
        guard note.isEmpty else { return note }
        guard confirmed else { return "" }
        return resolvedMaxHR.source == .measured ? String(localized: "from the pulse you held in workouts")
                                                 : String(localized: "estimated from your age")
    }

    func stepMaxHeartRate(up: Bool) { setManualMax(up ? min(230, hrMax + 1) : max(100, hrMax - 1)) }
}

/// A card of rows in Your details: the row card Settings sheets use (Your sleep need), not glass.
struct NoopProfileCard<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, NoopSpace.cardPadding)
            .frame(maxWidth: .infinity)
            .background(NoopHTMLColor.card(sky: !reduceTransparency))
            .clipShape(RoundedRectangle(cornerRadius: NoopSettingsRow.cardRadius, style: .continuous))
    }
}

/// The large photo with its camera badge, tapped to choose another, and Remove photo once there is one. The link
/// speaks in the section accent the sheet gets from its page.
private struct NoopProfilePhoto: View {
    @Binding var item: PhotosPickerItem?
    @Environment(ProfileStore.self) private var profile
    @Environment(\.noopAccent) private var accent

    var body: some View {
        VStack(spacing: NoopSpace.xs) {
            PhotosPicker(selection: $item, matching: .images) {
                VStack(spacing: NoopSpace.xs) {
                    NoopProfileAvatar(size: 112)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: NoopType.footnote, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(NoopSettingsColor.track, in: Circle())
                                .overlay(Circle().stroke(NoopHTMLColor.canvas.opacity(0.6), lineWidth: 2))
                                .accessibilityHidden(true)
                        }
                    Text(profile.hasAvatar ? "Change photo" : "Choose photo")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(accent.words)
                        .frame(minHeight: 32)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityElement(children: .combine)
            if profile.hasAvatar {
                NoopActionButton(title: "Remove photo", variant: .plain, size: .small, fullWidth: false) { profile.clearAvatar() }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
#endif
