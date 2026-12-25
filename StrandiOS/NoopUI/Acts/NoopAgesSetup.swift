#if os(iOS)
import SwiftUI
import StrandAnalytics

// MARK: - Your ages · first-time setup (27 Nov 2026)
//
// Shown the first time Your ages opens, and again from the Smoking row. It explains what body age reads,
// confirms birthday and sex, asks smoking and alcohol (the two habits Aura cannot measure), shows the
// smoking answers back as a dated timeline, then reveals the number. Answers stay on the phone.

/// The answers, kept as one value so the review screen and the engine read the same thing.
struct AgesSetupAnswers: Codable, Equatable {
    enum Product: String, Codable, CaseIterable { case cigarettes, vape, both }
    enum VapeFrequency: String, Codable, CaseIterable { case daily, weekly, monthly, yearly }

    var smokedEver: Bool?
    /// Nil while not asked; for a past smoker, what they used.
    var product: Product?
    var quit = false
    var cigarettesPerDay = 10
    var vapeFrequency: VapeFrequency = .daily
    var years = 5
    var quitYear: Int = Calendar.current.component(.year, from: Date()) - 1
    var drinksPerWeek: Double = 3

    static let storageKey = "noop.ages.setup"
    static let doneKey = "noop.ages.setupDone"
    /// The drinks a week to use when no drink is logged.
    static let drinksKey = "noop.ages.drinksPerWeek"

    static func load() -> AgesSetupAnswers {
        UserDefaults.standard.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
    }

    /// The engine's answer: never, quit by age band (Jha 2013 needs the age you quit), now, or vape only.
    func smoking(birth: Date) -> VitalityEngine.Smoking? {
        guard let smokedEver else { return nil }
        guard smokedEver, let product else { return .never }
        if product == .vape { return .vapeOnly }
        guard quit else { return .current }
        let quitAge = quitYear - Calendar.current.component(.year, from: birth)
        return quitAge < 35 ? .quitBefore35 : quitAge < 45 ? .quit35to44 : quitAge < 55 ? .quit45to54 : .quit55Plus
    }

    /// Saves the answers and hands the engine its two inputs.
    func save(birth: Date) {
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.storageKey) }
        d.set(smoking(birth: birth)?.rawValue ?? "", forKey: NoopAgesRecord.smokingKey)
        d.set(drinksPerWeek, forKey: Self.drinksKey)
        d.set(true, forKey: Self.doneKey)
    }
}

struct AgesSetupFlow: View {
    /// This week's body age, read live, so the reveal shows the number the answers just produced.
    let bodyAge: () -> Double?
    /// Exact years (`NoopAgesRecord.exactChronoAge`).
    let chronoAge: Double
    let close: () -> Void

    @Environment(ProfileStore.self) private var profile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var answers = AgesSetupAnswers.load()
    @State private var path: [Step] = [.welcome]
    @State private var revealed: CGFloat = 0

    enum Step: Hashable {
        case welcome, about, profile, smokedEver, product, amount, howLong, quitWhen, review, alcohol, calculating, reveal, done
    }

    private var step: Step { path.last ?? .welcome }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                NoopCloseButton { close() }
                Spacer()
                if path.count > 1, ![.calculating, .reveal, .done].contains(step) {
                    progress
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)

            ScrollView {
                content
                    .padding(.horizontal, NoopSpace.l)
                    .padding(.top, NoopSpace.xl)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(step)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 24)),
                                            removal: .opacity.combined(with: .offset(x: -24))))
            }
            .scrollIndicators(.hidden)

            footer
                .padding(.horizontal, NoopSpace.l)
                .padding(.bottom, NoopSpace.m)
        }
        .background(NoopCanvasFill())
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.35), value: path)
    }

    /// A thin bar of the questions answered so far.
    private var progress: some View {
        let order: [Step] = [.about, .profile, .smokedEver, .product, .amount, .howLong, .quitWhen, .review, .alcohol]
        let at = Double((order.firstIndex(of: step) ?? 0) + 1) / Double(order.count)
        return Capsule().fill(NoopHTMLColor.border).frame(width: 120, height: 4)
            .overlay(alignment: .leading) { Capsule().fill(NoopHTMLColor.green).frame(width: 120 * at, height: 4) }
            .accessibilityHidden(true)
    }

    // MARK: Screens

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            if chronoAge > 0 && chronoAge < 18 {
                heading("Only for 18 and over", "Body age compares you with adults, so it opens when you turn 18.")
            } else {
                VStack(alignment: .leading, spacing: NoopSpace.l) {
                    NoopAuraOrb(shapeScore: 0.3, colorScore: 0.55, paused: false, drift: 0.55)
                        .frame(width: 180, height: 180)
                        .frame(maxWidth: .infinity)
                    heading("Your body age", "How old your body looks from the way you sleep, move and live, against people your age. It updates every Monday from the week before.")
                }
            }
        case .about:
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                heading("What it reads", nil)
                aboutRow("waveform.path.ecg", NoopHTMLColor.aqua, "From your device", "Sleep, resting heart rate, HRV, steps and cardio fitness, every day.")
                aboutRow("figure.run", NoopHTMLColor.amber, "From what you log", "Workouts, meals and drinks. The more you log, the more it reads.")
                aboutRow("drop.fill", NoopLabTint.current, "From your blood", "Nine markers from a lab test. It counts most when the test is recent.")
                aboutRow("checkmark.seal.fill", NoopHTMLColor.green, "How sure it is", "Trends shows how many measures it read and how old your blood test is.")
            }
        case .profile:
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                heading("Is this you?", "Every measure is judged against people of your age and sex.")
                NoopHTMLCard(radius: 22, padding: 16) {
                    VStack(spacing: NoopSpace.m) {
                        DatePicker(String(localized: "Birthday"), selection: Binding(get: { profile.dateOfBirth }, set: { profile.dateOfBirth = Calendar.current.startOfDay(for: $0) }),
                                   in: ProfileStore.dateOfBirthRange, displayedComponents: .date)
                            .font(NoopHTMLFont.sans(16, weight: .medium))
                            .tint(NoopHTMLColor.green)
                        Divider().overlay(NoopHTMLColor.border)
                        Picker(String(localized: "Sex"), selection: Binding(get: { profile.sex }, set: { profile.sex = $0 })) {
                            Text("Male").tag("male")
                            Text("Female").tag("female")
                            Text("Other").tag("nonbinary")
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
        case .smokedEver:
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                heading("Have you ever smoked or vaped?", "A rough answer is fine. You can change it later.")
                option("Yes", "Now or in the past.", "smoke.fill", answers.smokedEver == true) { answers.smokedEver = true }
                option("No", "Never smoked or vaped.", "nosign", answers.smokedEver == false) { answers.smokedEver = false; answers.product = nil }
            }
        case .product:
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                heading(answers.quit ? "What did you use?" : "Do you smoke now?", nil)
                if !answers.quit {
                    option("Cigarettes", "Cigarettes or other tobacco.", "smoke.fill", answers.product == .cigarettes && !answers.quit) { answers.product = .cigarettes }
                    option("Vape", "E-cigarettes or vapes.", "cloud.fill", answers.product == .vape && !answers.quit) { answers.product = .vape }
                    option("Both", "Cigarettes and vapes.", "square.stack.fill", answers.product == .both && !answers.quit) { answers.product = .both }
                    option("I quit", "You used to, and stopped.", "checkmark.circle.fill", false) {
                        answers.quit = true; answers.product = nil
                    }
                } else {
                    option("Cigarettes", "Cigarettes or other tobacco.", "smoke.fill", answers.product == .cigarettes) { answers.product = .cigarettes }
                    option("Vape", "E-cigarettes or vapes.", "cloud.fill", answers.product == .vape) { answers.product = .vape }
                    option("Both", "Cigarettes and vapes.", "square.stack.fill", answers.product == .both) { answers.product = .both }
                    Button(String(localized: "I still smoke")) { answers.quit = false; answers.product = nil }
                        .font(NoopHTMLFont.sans(14, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        case .amount:
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                if answers.product != .vape {
                    heading(answers.quit ? "How many cigarettes a day did you smoke?" : "How many cigarettes a day?", "On a usual day.")
                    counter(value: $answers.cigarettesPerDay, range: 1...60, unit: String(localized: "a day"))
                }
                if answers.product != .cigarettes {
                    heading(answers.quit ? "How often did you vape?" : "How often do you vape?", nil)
                    ForEach(AgesSetupAnswers.VapeFrequency.allCases, id: \.self) { f in
                        option(Self.words(f), nil, nil, answers.vapeFrequency == f) { answers.vapeFrequency = f }
                    }
                }
            }
        case .howLong:
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                heading(answers.quit ? "For how many years?" : "For how many years so far?", nil)
                counter(value: $answers.years, range: 1...70, unit: String(localized: answers.years == 1 ? "year" : "years"))
            }
        case .quitWhen:
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                heading("When did you quit?", "The age you quit decides how much of the harm is undone.")
                Picker(String(localized: "Year"), selection: $answers.quitYear) {
                    ForEach((1950...Calendar.current.component(.year, from: Date())).reversed(), id: \.self) { y in
                        Text(String(y)).tag(y)
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 180)
            }
        case .review:
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                heading("Does this look right?", "You can change it later from Smoking on Your ages.")
                timeline
            }
        case .alcohol:
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                heading("How many drinks a week, on average?", "A drink is a small glass of wine, a beer or a shot. Logged drinks replace this once you log them.")
                counter(value: Binding(get: { Int(answers.drinksPerWeek) }, set: { answers.drinksPerWeek = Double($0) }),
                        range: 0...60, unit: String(localized: "a week"))
            }
        case .calculating:
            VStack(spacing: NoopSpace.l) {
                ProgressView().controlSize(.large).tint(NoopHTMLColor.green)
                Text("Working out your body age…").font(NoopHTMLFont.sans(17, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 120)
            .task {
                try? await Task.sleep(for: .milliseconds(1400))
                path.append(.reveal)
            }
        case .reveal:
            reveal
        case .done:
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                heading("All set", "Open each group to see what moves your body age, and what would bring it down.")
            }
        }
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        switch step {
        case .calculating, .reveal:
            EmptyView()
        default:
            HStack(spacing: NoopSpace.s) {
                if path.count > 1 && step != .done {
                    Button { withAnimation { _ = path.popLast() } } label: {
                        Image(systemName: "arrow.left").font(.system(size: 17, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            .frame(width: 56, height: 52)
                            .modifier(NoopHeaderGlass(shape: Capsule()))
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel(Text("Back"))
                }
                NoopActionButton(title: nextTitle, enabled: canGoOn) { next() }
            }
        }
    }

    private var nextTitle: String {
        switch step {
        case .welcome: chronoAge > 0 && chronoAge < 18 ? String(localized: "Close") : String(localized: "Start")
        case .review: String(localized: "Looks right")
        case .alcohol: String(localized: "Work it out")
        case .done: String(localized: "Done")
        default: String(localized: "Next")
        }
    }

    private var canGoOn: Bool {
        switch step {
        case .smokedEver: answers.smokedEver != nil
        case .product: answers.product != nil
        default: true
        }
    }

    private func next() {
        NoopHaptics.play(.tick)
        switch step {
        case .welcome: chronoAge > 0 && chronoAge < 18 ? close() : path.append(.about)
        case .about: path.append(.profile)
        case .profile:
            UserDefaults.standard.set(true, forKey: "noop.energy.profileConfirmed")
            path.append(.smokedEver)
        case .smokedEver: path.append(answers.smokedEver == true ? .product : .alcohol)
        case .product: path.append(.amount)
        case .amount: path.append(.howLong)
        case .howLong: path.append(answers.quit ? .quitWhen : .review)
        case .quitWhen: path.append(.review)
        case .review: path.append(.alcohol)
        case .alcohol:
            answers.save(birth: profile.dateOfBirth)
            path.append(.calculating)
        case .calculating, .reveal: break
        case .done: close()
        }
    }

    // MARK: Pieces

    private func heading(_ title: String, _ subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text(title.noopLocalized).font(NoopHTMLFont.outfit(30, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle.noopLocalized).font(NoopHTMLFont.sans(15)).foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func aboutRow(_ symbol: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 44, height: 44).background(tint.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(16, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(detail.noopLocalized).font(NoopHTMLFont.sans(14)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func option(_ title: String, _ detail: String?, _ symbol: String?, _ selected: Bool, _ pick: @escaping () -> Void) -> some View {
        Button {
            NoopHaptics.play(.tick)
            withAnimation(.smooth(duration: 0.2)) { pick() }
        } label: {
            HStack(spacing: 14) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(selected ? NoopHTMLColor.green : NoopHTMLColor.copy).frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.noopLocalized).font(NoopHTMLFont.sans(16, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    if let detail {
                        Text(detail.noopLocalized).font(NoopHTMLFont.sans(14)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20)).foregroundStyle(selected ? NoopHTMLColor.green : NoopHTMLColor.border)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(selected ? NoopHTMLColor.green.opacity(0.6) : NoopHTMLColor.border, lineWidth: selected ? 1 : 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func counter(value: Binding<Int>, range: ClosedRange<Int>, unit: String) -> some View {
        HStack(spacing: NoopSpace.l) {
            stepButton("minus", enabled: value.wrappedValue > range.lowerBound) { value.wrappedValue -= 1 }
            VStack(spacing: 2) {
                Text("\(value.wrappedValue)").font(NoopHTMLFont.outfit(56, weight: .light)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink).contentTransition(.numericText(value: Double(value.wrappedValue)))
                Text(unit).font(NoopHTMLFont.sans(14)).foregroundStyle(NoopHTMLColor.copy)
            }
            .frame(minWidth: 120)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(value.wrappedValue) \(unit)"))
            .accessibilityAdjustableAction { dir in
                if dir == .increment, value.wrappedValue < range.upperBound { value.wrappedValue += 1 }
                if dir == .decrement, value.wrappedValue > range.lowerBound { value.wrappedValue -= 1 }
            }
            stepButton("plus", enabled: value.wrappedValue < range.upperBound) { value.wrappedValue += 1 }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, NoopSpace.l)
        .animation(.smooth(duration: 0.2), value: value.wrappedValue)
    }

    private func stepButton(_ symbol: String, enabled: Bool, _ act: @escaping () -> Void) -> some View {
        Button {
            NoopHaptics.play(.tick)
            act()
        } label: {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                .foregroundStyle(enabled ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(NoopQuietInk()))
                .frame(width: 56, height: 56).background(Color.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(!enabled)
    }

    static func words(_ f: AgesSetupAnswers.VapeFrequency) -> String {
        switch f {
        case .daily: String(localized: "Every day")
        case .weekly: String(localized: "A few times a week")
        case .monthly: String(localized: "A few times a month")
        case .yearly: String(localized: "A few times a year")
        }
    }

    /// The smoking answers as dated entries, newest first.
    private var timeline: some View {
        let thisYear = Calendar.current.component(.year, from: Date())
        let endYear = answers.quit ? answers.quitYear : thisYear
        let startYear = endYear - answers.years
        let what: String = {
            switch answers.product {
            case .cigarettes: String(localized: "Cigarettes")
            case .vape: String(localized: "Vape")
            case .both: String(localized: "Cigarettes and vape")
            case nil: ""
            }
        }()
        let detail: String = {
            var parts: [String] = []
            if answers.product != .vape { parts.append(String(localized: "\(answers.cigarettesPerDay) a day")) }
            if answers.product != .cigarettes { parts.append(Self.words(answers.vapeFrequency)) }
            return parts.joined(separator: " · ")
        }()
        var entries: [(year: Int, title: String, detail: String?, symbol: String, tint: Color)] = []
        if answers.quit { entries.append((answers.quitYear, String(localized: "Stopped"), nil, "nosign", NoopHTMLColor.green)) }
        entries.append((startYear, what, detail, answers.product == .vape ? "cloud.fill" : "smoke.fill", NoopHTMLColor.amber))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.offset) { i, e in
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 0) {
                        Image(systemName: e.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(e.tint)
                            .frame(width: 40, height: 40).background(e.tint.opacity(0.18), in: Circle())
                        if i < entries.count - 1 { Rectangle().fill(NoopHTMLColor.border).frame(width: 1.5).frame(maxHeight: .infinity) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(i == 0 && !answers.quit ? String(localized: "Since \(String(e.year))") : String(e.year))
                            .font(NoopHTMLFont.sans(13, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                        Text(e.title).font(NoopHTMLFont.sans(17, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        if let d = e.detail, !d.isEmpty {
                            Text(d).font(NoopHTMLFont.sans(14)).foregroundStyle(NoopHTMLColor.copy)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.bottom, NoopSpace.s)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Reveal

    /// The number under a blur; dragging the handle across clears it.
    private var reveal: some View {
        let age = bodyAge()
        return VStack(spacing: NoopSpace.xl) {
            heading(revealed >= 1 ? "Your body age" : "Drag to reveal", nil)
                .frame(maxWidth: .infinity)
            ZStack {
                NoopAuraOrb(shapeScore: 0.3, colorScore: NoopAuraOrbModel.colorScore(yearsDifference: age.map { $0 - chronoAge }),
                            paused: false, drift: 0.55)
                    .frame(width: 260, height: 260)
                VStack(spacing: 4) {
                    Text(age.map(AgesFormat.plain) ?? "\u{2014}")
                        .font(NoopHTMLFont.outfit(64, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                    Text("BODY AGE").font(NoopHTMLFont.sans(12, weight: .semibold)).noopCapsTracking(2).foregroundStyle(.white.opacity(0.8))
                    if let age, chronoAge > 0 {
                        let d = age - chronoAge
                        Text(abs(d) < 0.05 ? String(localized: "right on your age")
                             : String(localized: "\(AgesFormat.plain(abs(d))) years \(d < 0 ? String(localized: "younger") : String(localized: "older"))"))
                            .font(NoopHTMLFont.sans(15, weight: .semibold))
                            .foregroundStyle(d <= 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
                    }
                }
                .blur(radius: 22 * (1 - revealed))
                .opacity(0.25 + 0.75 * revealed)
            }
            if age == nil && revealed >= 1 {
                Text("Body age needs a few more recorded nights. Your answers are saved.")
                    .font(NoopHTMLFont.sans(14)).foregroundStyle(NoopHTMLColor.copy).multilineTextAlignment(.center)
            }
            if revealed < 1 {
                slider
            } else {
                NoopActionButton(title: "Continue") { path.append(.done) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var slider: some View {
        GeometryReader { geo in
            let w = geo.size.width - 60
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Text("Drag to reveal").font(NoopHTMLFont.sans(15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(NoopHTMLColor.copy)
                    .frame(maxWidth: .infinity)
                    .opacity(1 - revealed)
                Circle().fill(NoopHTMLColor.green).frame(width: 52, height: 52)
                    .overlay(Image(systemName: "chevron.right.2").font(.system(size: 16, weight: .bold)).foregroundStyle(.black))
                    .padding(4)
                    .offset(x: w * revealed)
                    .gesture(DragGesture()
                        .onChanged { g in revealed = min(max(g.translation.width / w, 0), 1) }
                        .onEnded { _ in
                            if revealed > 0.85 {
                                NoopHaptics.play(.milestone)
                                withAnimation(.spring(duration: 0.4, bounce: 0.15)) { revealed = 1 }
                            } else {
                                withAnimation(.spring(duration: 0.35, bounce: 0)) { revealed = 0 }
                            }
                        })
            }
        }
        .frame(height: 60)
        .accessibilityElement()
        .accessibilityLabel(Text("Reveal your body age"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { withAnimation { revealed = 1 } }
    }
}
#endif
