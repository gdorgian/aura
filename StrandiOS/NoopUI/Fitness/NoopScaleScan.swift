#if os(iOS)
import SwiftUI
import ScaleProtocol
import StrandDesign
import WhoopStore

/// Settings › Devices › Smart scale, under the scale's card: a body scan of the same day corrects what this scale says
/// about body fat. Nothing for a scale that gives weight only.
struct NoopScaleScanSection: View {
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @AppStorage(NoopScaleSettings.modelKey) private var model = NoopScaleSettings.s400
    @AppStorage(NoopScaleSettings.formulaKey) private var formula = NoopScaleSettings.xiaomi
    @State private var scan = NoopScaleData.scan
    @State private var entering = false

    var body: some View {
        if ScaleCatalog.entry(id: model)?.composition ?? true {
            NoopLabeledSection(title: "Body scan", topGap: NoopSpace.sectionGap - NoopSpace.cardGap) {
                NoopHTMLCard(padding: NoopSpace.cardPadding) {
                    VStack(alignment: .leading, spacing: NoopSpace.m) {
                        Text(status)
                            .font(NoopHTMLFont.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                        NoopActionButton(title: scan == nil ? "Calibrate with a scan" : "Enter another scan",
                                         variant: .secondary, size: .medium) { entering = true }
                        if scan != nil {
                            NoopActionButton(title: "Remove the scan", variant: .destructive, size: .small) {
                                Task { await use(nil) }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .sheet(isPresented: $entering) {
                NoopScaleScanSheet(scale: model) { found in Task { await use(found) } }.noopSheet()
            }
        }
    }

    private var status: String {
        guard let scan else {
            return String(localized: "Had a body composition scan, such as a DEXA? Weigh in on this scale the same day, and Aura corrects all its body fat readings by the difference.")
        }
        guard let offset = scan.offsets[NoopScaleData.scanKey(scale: model, formula: formula)] else {
            return String(localized: "Your scan was compared with another scale or formula, so these readings are not corrected. Enter the scan again to use it here.")
        }
        let day = Repository.dayKeyDate(scan.day)?.formatted(date: .abbreviated, time: .omitted) ?? scan.day
        return String(localized: "Your scan of \(day) read \(NoopScaleScanSheet.percent(scan.scanFatPercent)) body fat. Points added to every reading of this scale: \(NoopScaleScanSheet.signed(offset)).")
            + "\n" + String(localized: "Score, body age, visceral fat and metabolism stay as the scale gives them.")
    }

    /// The stored weigh-ins keep what the scale measured; only the series Trends draws are worked out again.
    private func use(_ next: ScanCalibration?) async {
        NoopScaleData.scan = next
        scan = next
        let person = NoopScaleData.Person(age: profile.age, male: profile.sex.lowercased().hasPrefix("m"), heightCm: profile.heightCm)
        await NoopScaleData.recalculate(repo: repo, person: person, formula: formula)
    }
}

/// The scan's date and body fat, set against that day's weigh-in.
private struct NoopScaleScanSheet: View {
    let scale: String
    let onSave: (ScanCalibration) -> Void

    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var typed = ""
    /// What the scale read on `date`, by formula. Nil while it is looked up.
    @State private var scaleFat: [String: Double]?
    @State private var refused = false

    private var day: String { Repository.localDayKey(date) }
    private var fat: Double? {
        Double(typed.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                DatePicker("Scan date", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .font(NoopHTMLFont.sans(NoopType.subhead))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .frame(minHeight: 44)
                TextField("Body fat in the scan, in percent", text: $typed)
                    .keyboardType(.decimalPad)
                    .font(NoopHTMLFont.sans(NoopType.subhead))
                    .padding(NoopSpace.s)
                    .frame(minHeight: 44)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                    .onChange(of: typed) { refused = false }
                if let found {
                    Text(found)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopPageInk(refused ? NoopHTMLColor.red : NoopHTMLColor.copy))
                        .fixedSize(horizontal: false, vertical: true)
                }
                NoopActionButton(title: "Save", enabled: fat != nil && scaleFat?.isEmpty == false) { save() }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.xs)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollIndicators(.hidden)
        .noopSheetHeader { NoopSheetHeader(title: "Calibrate with a scan") { dismiss() } }
        .background(NoopCanvasFill())
        .task(id: day) { await look() }
    }

    private var found: String? {
        guard let scaleFat else { return nil }
        if refused { return String(localized: "That is too far from what your scale read. Check the number and the date.") }
        let formula = UserDefaults.standard.string(forKey: NoopScaleSettings.formulaKey)
        guard let read = scaleFat[NoopScaleData.scanKey(scale: scale, formula: formula)] else {
            return String(localized: "This scale has no body fat reading from that day. The scan and the weigh-in need to be on the same day.")
        }
        return String(localized: "Your scale read \(Self.percent(read)) body fat that day.")
    }

    private func look() async {
        refused = false
        scaleFat = nil
        guard let store = await repo.storeHandle() else { return }
        let rows = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
        let person = NoopScaleData.Person(age: profile.age, male: profile.sex.lowercased().hasPrefix("m"), heightCm: profile.heightCm)
        let read = NoopScaleData.scaleFat(on: day, scale: scale, rows: rows, person: person)
        guard !Task.isCancelled else { return }
        scaleFat = read
    }

    private func save() {
        guard let fat, let scaleFat else { return }
        guard let scan = ScanCalibration(day: day, scanFatPercent: fat, scaleFat: scaleFat) else {
            refused = true
            return
        }
        onSave(scan)
        dismiss()
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", locale: AppLanguage.activeLocale, value)
    }

    static func signed(_ value: Double) -> String {
        (value < 0 ? "−" : "+") + String(format: "%.1f", locale: AppLanguage.activeLocale, abs(value))
    }
}
#endif
