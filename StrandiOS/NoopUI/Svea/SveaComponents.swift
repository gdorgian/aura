import Combine
import StrandDesign
import SwiftUI

// MARK: - Exact Act 7 surfaces and controls

/// A tap anywhere that is not a text field puts the keyboard away. Installed on the window, so buttons
/// and cards above the page still get their own tap.
struct NoopKeyboardDismissOnTap: UIViewRepresentable {
    final class Host: UIView, UIGestureRecognizerDelegate {
        private lazy var tap: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tap.cancelsTouchesInView = false
            tap.delegate = self
            return tap
        }()

        override func willMove(toWindow newWindow: UIWindow?) {
            window?.removeGestureRecognizer(tap)
            newWindow?.addGestureRecognizer(tap)
        }

        @objc private func tapped() { window?.endEditing(true) }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            !(touch.view is UITextInput)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeUIView(context: Context) -> Host {
        let host = Host()
        host.isUserInteractionEnabled = false
        return host
    }

    func updateUIView(_ view: Host, context: Context) {}
}

/// A place in a scroll screen to move to: `topClearance` points under a fixed header, or the bottom
/// of the visible area when nil. A new request is a new value, so the same place can be asked for twice.
struct NoopSveaScrollRequest: Equatable {
    let id: String
    let topClearance: CGFloat?
    /// False for the many small moves that follow text as it is written.
    var animated = true
    private let token = UUID()

    init(id: String, topClearance: CGFloat?, animated: Bool = true) {
        self.id = id
        self.topClearance = topClearance
        self.animated = animated
    }
}

struct NoopSveaScrollScreen<Content: View>: View {
    let bottomInset: CGFloat
    var scroll: NoopSveaScrollRequest? = nil
    /// Opens at the end and keeps short content at the bottom, as a chat does.
    var startsAtEnd = false
    /// The content is a `NoopSpreadStack`: where the window splits it spans both sides, not only the one after
    /// the fold.
    var spreads = false
    @ViewBuilder let content: Content
    @Environment(\.noopWindow) private var window

    var body: some View {
        GeometryReader { proxy in
            // On a wide window the chat keeps a reading width: after the fold where the window splits.
            let column = spreads ? window.spreadColumn(in: proxy) : window.readingColumn(in: proxy)
            let width = column.width
            ScrollViewReader { reader in
            ScrollView {
                content
                    .frame(width: width, alignment: .topLeading)
                    .padding(.bottom, bottomInset)
                    .id("noop-svea-top")
                    .coordinateSpace(.named(NoopPinnedPane.contentSpace))
            }
            .onChange(of: scroll) { _, request in
                guard let request, proxy.size.height > 0 else { return }
                // A marker one point high lands where `anchor` points in the visible area.
                let anchor = request.topClearance.map { UnitPoint(x: 0.5, y: $0 / proxy.size.height) }
                    ?? UnitPoint(x: 0.5, y: 1 - bottomInset / proxy.size.height)
                if request.animated {
                    withAnimation(NoopMotion.dock) { reader.scrollTo(request.id, anchor: anchor) }
                } else {
                    reader.scrollTo(request.id, anchor: anchor)
                }
            }
            .defaultScrollAnchor(startsAtEnd ? .bottom : nil)
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .frame(width: width)
            .background(Color.clear)
            .background(NoopKeyboardDismissOnTap())
            .offset(x: column.shift)
            .frame(width: proxy.size.width)
            }
        }
        .background(Color.clear)
    }
}

struct NoopSveaRouteHeader: View {
    let label: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            NoopBackButton(action: action)
            NoopBackTitle(label)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 56)
        .padding(.bottom, 6)
    }
}

struct NoopSveaRouteTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.noopLocalized)
            .font(NoopHTMLFont.outfit(25, weight: .light))
            .tracking(-0.75)
            .foregroundStyle(NoopHTMLColor.ink)
            .frame(minHeight: 30, alignment: .top)
    }
}

struct NoopSveaPlainCard<Content: View>: View {
    let radius: CGFloat
    let horizontalPadding: CGFloat
    let topPadding: CGFloat
    let bottomPadding: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, horizontalPadding + 1)
            .padding(.top, topPadding + 1)
            .padding(.bottom, bottomPadding + 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.white.opacity(0.06), lineWidth: 0.5))
    }
}

struct NoopSveaGradientCard<Content: View>: View {
    let tint: Color
    let startOpacity: Double
    let endOpacity: Double
    let angle: Double
    let borderOpacity: Double
    let radius: CGFloat
    let horizontalPadding: CGFloat
    let topPadding: CGFloat
    let bottomPadding: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, horizontalPadding + 1)
            .padding(.top, topPadding + 1)
            .padding(.bottom, bottomPadding + 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                NoopCSSLinearGradient(
                    colors: [tint.opacity(startOpacity), tint.opacity(endOpacity)],
                    degrees: angle
                )
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(tint.opacity(borderOpacity), lineWidth: 0.5))
    }
}

struct NoopSveaEyebrow: View {
    let text: String
    let size: CGFloat
    let tracking: CGFloat
    let color: Color

    init(_ text: String, size: CGFloat = 10, tracking: CGFloat? = nil, color: Color = NoopHTMLColor.faint) {
        self.text = text
        self.size = size
        self.tracking = tracking ?? size * 0.14
        self.color = color
    }

    var body: some View {
        Text(text.noopLocalized.noopCaps)
            .font(NoopHTMLFont.sans(size, weight: .semibold))
            .tracking(tracking)
            .foregroundStyle(color)
    }
}

struct NoopSveaRadioMark: View {
    let selected: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(selected ? NoopHTMLColor.night : .clear)
                .overlay(Circle().stroke(selected ? NoopHTMLColor.night : Color.white.opacity(0.22), lineWidth: 1.6))
            if selected {
                Circle().fill(Color(hex: 0xDDE3F6)).frame(width: 8, height: 8)
            }
        }
        .frame(width: 20.2, height: 20.2)
    }
}

struct NoopSveaToggle: View {
    let isOn: Bool
    let tint: Color
    let action: () -> Void

    var body: some View { NoopSwitch(isOn: isOn, action: action) }
}

struct NoopSveaFlowRow: View {
    let color: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Circle()
                .fill(color)
                .shadow(color: color, radius: 5)
                .frame(width: 9, height: 9)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.noopLocalized)
                    .font(NoopHTMLFont.sans(12.5, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(detail.noopLocalized)
                    .font(NoopHTMLFont.sans(11.5))
                    .foregroundStyle(Color(hex: 0xB7C3C9))
                    .noopSveaLineBox(fontSize: 11.5, ratio: 1.55)
                    // Minimums, not heights: the design's two-line text keeps its rhythm, and the
                    // longer Release copy grows the row instead of running into the next one.
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 35.625, alignment: .top)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 53.625, alignment: .top)
    }
}

enum NoopSveaGlyphName {
    case key, lock, memory, pause
}

struct NoopSveaGlyph: View {
    let name: NoopSveaGlyphName
    let size: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 24
            let path = glyphPath.applying(CGAffineTransform(scaleX: scale, y: scale))
            context.stroke(
                path,
                with: .color(color),
                style: StrokeStyle(lineWidth: 1.7 * scale, lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var glyphPath: Path {
        var path = Path()
        switch name {
        case .lock:
            path.addRect(CGRect(x: 6.5, y: 10.5, width: 11, height: 9))
            path.move(to: CGPoint(x: 8.8, y: 10.5))
            path.addLine(to: CGPoint(x: 8.8, y: 8))
            addCircularArc(
                &path,
                from: CGPoint(x: 8.8, y: 8),
                to: CGPoint(x: 15.2, y: 8),
                radius: 3.2,
                largeArc: false,
                sweep: true
            )
            path.addLine(to: CGPoint(x: 15.2, y: 10.5))
        case .pause:
            path.addEllipse(in: CGRect(x: 4.4, y: 4.4, width: 15.2, height: 15.2))
            path.move(to: CGPoint(x: 10.2, y: 9.4)); path.addLine(to: CGPoint(x: 10.2, y: 14.6))
            path.move(to: CGPoint(x: 13.8, y: 9.4)); path.addLine(to: CGPoint(x: 13.8, y: 14.6))
        case .memory:
            path.move(to: CGPoint(x: 12, y: 4.5))
            path.addCurve(to: CGPoint(x: 7.8, y: 8.7), control1: CGPoint(x: 9.7, y: 4.5), control2: CGPoint(x: 7.8, y: 6.4))
            path.addCurve(to: CGPoint(x: 8.7, y: 11.2), control1: CGPoint(x: 7.8, y: 9.7), control2: CGPoint(x: 8.1, y: 10.5))
            path.addCurve(to: CGPoint(x: 7.3, y: 14.3), control1: CGPoint(x: 7.8, y: 12), control2: CGPoint(x: 7.3, y: 13.1))
            path.addCurve(to: CGPoint(x: 12, y: 18.5), control1: CGPoint(x: 7.3, y: 17.1), control2: CGPoint(x: 9.5, y: 18.8))
            path.addCurve(to: CGPoint(x: 16.7, y: 14.3), control1: CGPoint(x: 14.5, y: 18.8), control2: CGPoint(x: 16.7, y: 17.1))
            path.addCurve(to: CGPoint(x: 15.3, y: 11.2), control1: CGPoint(x: 16.7, y: 13.1), control2: CGPoint(x: 16.2, y: 12))
            path.addCurve(to: CGPoint(x: 16.2, y: 8.7), control1: CGPoint(x: 15.9, y: 10.5), control2: CGPoint(x: 16.2, y: 9.7))
            path.addCurve(to: CGPoint(x: 12, y: 4.5), control1: CGPoint(x: 16.2, y: 6.4), control2: CGPoint(x: 14.3, y: 4.5))
            path.move(to: CGPoint(x: 12, y: 4.5)); path.addLine(to: CGPoint(x: 12, y: 18.5))
        case .key:
            path.move(to: CGPoint(x: 14.5, y: 4.5))
            addCircularArc(
                &path,
                from: CGPoint(x: 14.5, y: 4.5),
                to: CGPoint(x: 10.2, y: 12.1),
                radius: 5,
                largeArc: true,
                sweep: false
            )
            path.addLine(to: CGPoint(x: 4.5, y: 17.9))
            path.addLine(to: CGPoint(x: 4.5, y: 19.9))
            path.addLine(to: CGPoint(x: 6.5, y: 19.9))
            path.addLine(to: CGPoint(x: 7.5, y: 18.9))
            path.addLine(to: CGPoint(x: 9.5, y: 18.9))
            path.addLine(to: CGPoint(x: 9.5, y: 16.9))
            path.addLine(to: CGPoint(x: 11.5, y: 16.9))
            path.addLine(to: CGPoint(x: 11.5, y: 14.9))
            path.addLine(to: CGPoint(x: 12.7, y: 13.7))
            path.move(to: CGPoint(x: 15.5, y: 8.2)); path.addLine(to: CGPoint(x: 15.5, y: 8.3))
        }
        return path
    }

    private func addCircularArc(
        _ path: inout Path,
        from start: CGPoint,
        to end: CGPoint,
        radius requestedRadius: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        let halfDX = (start.x - end.x) / 2
        let halfDY = (start.y - end.y) / 2
        let chordFactor = sqrt(halfDX * halfDX + halfDY * halfDY) / requestedRadius
        let radius = requestedRadius * max(1, chordFactor)
        let numerator = max(0, radius * radius - halfDX * halfDX - halfDY * halfDY)
        let denominator = max(.leastNonzeroMagnitude, halfDX * halfDX + halfDY * halfDY)
        let sign: CGFloat = largeArc == sweep ? -1 : 1
        let coefficient = sign * sqrt(numerator / denominator)
        let center = CGPoint(
            x: (start.x + end.x) / 2 + coefficient * halfDY,
            y: (start.y + end.y) / 2 - coefficient * halfDX
        )

        let startAngle = atan2((start.y - center.y) / radius, (start.x - center.x) / radius)
        var delta = atan2(
            (start.x - center.x) * (end.y - center.y) - (start.y - center.y) * (end.x - center.x),
            (start.x - center.x) * (end.x - center.x) + (start.y - center.y) * (end.y - center.y)
        )
        if sweep, delta < 0 { delta += 2 * .pi }
        if !sweep, delta > 0 { delta -= 2 * .pi }

        let segmentCount = max(1, Int(ceil(abs(delta) / (.pi / 2))))
        let segmentDelta = delta / CGFloat(segmentCount)
        for index in 0..<segmentCount {
            let angle0 = startAngle + CGFloat(index) * segmentDelta
            let angle1 = angle0 + segmentDelta
            let alpha = 4 / 3 * tan(segmentDelta / 4)
            let point0 = CGPoint(x: center.x + radius * cos(angle0), y: center.y + radius * sin(angle0))
            let point1 = CGPoint(x: center.x + radius * cos(angle1), y: center.y + radius * sin(angle1))
            let control0 = CGPoint(x: point0.x - alpha * radius * sin(angle0), y: point0.y + alpha * radius * cos(angle0))
            let control1 = CGPoint(x: point1.x + alpha * radius * sin(angle1), y: point1.y - alpha * radius * cos(angle1))
            path.addCurve(to: point1, control1: control0, control2: control1)
        }
    }
}

struct NoopSveaChevron: View {
    let size: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, canvasSize in
            var path = Path()
            path.move(to: CGPoint(x: canvasSize.width * 0.16, y: 0))
            path.addLine(to: CGPoint(x: canvasSize.width, y: canvasSize.height * 0.5))
            path.addLine(to: CGPoint(x: canvasSize.width * 0.16, y: canvasSize.height))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
    }
}

struct NoopSveaSendArrow: View {
    var color = Color(hex: 0x0C1024)

    var body: some View {
        Canvas { context, size in
            var path = Path()
            path.move(to: CGPoint(x: size.width * 0.14, y: size.height * 0.66))
            path.addLine(to: CGPoint(x: size.width * 0.5, y: size.height * 0.30))
            path.addLine(to: CGPoint(x: size.width * 0.86, y: size.height * 0.66))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
    }
}

struct NoopSveaGrant: Identifiable {
    let id: String
    let title: String
    let detail: String
    let loss: String
}

struct NoopSveaPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .font(NoopHTMLFont.sans(14, weight: .semibold))
            .foregroundStyle(Color(hex: 0x0C1024))
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(NoopHTMLColor.night, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

struct NoopSveaSecondaryButtonStyle: ButtonStyle {
    let height: CGFloat
    let radius: CGFloat
    let fontSize: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .font(NoopHTMLFont.sans(fontSize, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.inkSoft)
            .frame(maxWidth: .infinity)
            .frame(height: height + 2)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.white.opacity(0.10), lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

struct NoopSveaTintButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .font(NoopHTMLFont.sans(12.5, weight: .semibold))
            .foregroundStyle(Color(hex: 0xC9D0EE))
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(NoopHTMLColor.night.opacity(0.14), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).stroke(NoopHTMLColor.night.opacity(0.34), lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

struct NoopSveaLineBoxModifier: ViewModifier {
    let fontSize: CGFloat
    let ratio: CGFloat

    func body(content: Content) -> some View {
        let native = fontSize * 1.22
        let target = fontSize * ratio
        let leading = max(0, target - native)
        content
            .lineSpacing(leading)
            .padding(.vertical, leading / 2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    func noopSveaLineBox(fontSize: CGFloat, ratio: CGFloat) -> some View {
        modifier(NoopSveaLineBoxModifier(fontSize: fontSize, ratio: ratio))
    }
}

extension AIProvider {
    var noopDisplayName: String {
        switch self {
        case .anthropic: return "Anthropic"
        case .openAI: return "OpenAI"
        case .gemini: return "Gemini"
        case .openRouter: return "OpenRouter"
        case .custom: return "Custom"
        case .appleOnDevice: return "On this iPhone"
        }
    }

    init?(noopDisplayName: String) {
        switch noopDisplayName {
        case "Anthropic": self = .anthropic
        case "OpenAI": self = .openAI
        case "Gemini": self = .gemini
        case "OpenRouter": self = .openRouter
        case "Custom": self = .custom
        case "On this iPhone": self = .appleOnDevice
        default: return nil
        }
    }
}

// MARK: - What a measure's screen shows, for Svea

extension CoachScreenContext {
    /// A measure's sheet or page, in the figures it shows: the latest reading, the usual range of the last
    /// 30 days, how the 7-day average moved over 30 days, and the 90-day average. Nil with no readings.
    static func measure(_ metric: NoopMetric, points: [NoopMetricPoint], unit: String? = nil,
                        now: Date = Date()) -> CoachScreenContext? {
        let sorted = points.sorted { $0.date < $1.date }
        guard let last = sorted.last else { return nil }
        let shownUnit = unit ?? metric.shownUnit
        func value(_ x: Double) -> String { metric.format(x) + (shownUnit.isEmpty ? "" : " " + shownUnit) }
        let cal = Calendar.current
        func since(_ days: Int) -> [Double] {
            let start = cal.date(byAdding: .day, value: -days, to: now) ?? now
            return sorted.filter { $0.date >= start }.map(\.value)
        }
        var lines = ["Latest: \(value(last.value)) on \(last.date.formatted(date: .abbreviated, time: .omitted))"]
        if let normal = NoopMetricNormal(since(30)) {
            lines.append("Usual range, last 30 days: \(value(normal.low)) to \(value(normal.high)), average \(value(normal.mean))")
        }
        if let move = NoopMetricTrend.all(sorted, spans: [30]).first, let delta = move.delta, let change = move.change {
            lines.append("7-day average over 30 days: \(delta < 0 ? "down" : "up") \(value(abs(delta))) (\(Int((abs(change) * 100).rounded()))%)")
        }
        let quarter = since(90)
        if !quarter.isEmpty {
            lines.append("90-day average: \(value(quarter.reduce(0, +) / Double(quarter.count))), \(quarter.count) readings")
        }
        if let better = metric.higherIsBetter { lines.append(better ? "Higher is better." : "Lower is better.") }
        return CoachScreenContext(label: metric.title, text: lines.joined(separator: "\n"))
    }
}

// MARK: - Svea's notes on the pages

/// The pages that carry a note from Svea, the measures each note is written from, and the grant it needs.
enum NoopSveaPage: String, CaseIterable {
    case sleep, recovery, stress, fitness, ages, nutrition, water

    var label: String {
        switch self {
        case .sleep: String(localized: "Sleep")
        case .recovery: String(localized: "Recovery")
        case .stress: String(localized: "Stress")
        case .fitness: String(localized: "Fitness")
        case .ages: String(localized: "Body age")
        case .nutrition: String(localized: "Nutrition")
        case .water: String(localized: "Water")
        }
    }

    var grant: SveaDataGrant {
        switch self {
        case .sleep: .sleep
        case .recovery, .stress: .vitals
        case .fitness: .effort
        case .ages: .ages
        // Food and drink sit under the Journal grant, where the food log already is.
        case .nutrition, .water: .journal
        }
    }

    /// What the page shows, for the model: each measure in its own figures; Fitness and Body age in the
    /// words Svea's own tools give them. Empty without the grant.
    @MainActor
    func figures(_ repo: Repository, coach: AICoachEngine) async -> String {
        guard SveaDataGrants.load().allows(grant) else { return "" }
        let metrics: [NoopMetric]
        switch self {
        case .sleep: metrics = [.asleep, .efficiency, .deep, .rem]
        case .recovery: metrics = [.recovery, .hrv, .restingHR, .respiration]
        // Stress readings are kept by the stress store, filled when Stress has been opened.
        case .stress: metrics = NoopMetric.stress
        // With nothing recorded there is nothing to write about, so the page stays without a note.
        case .fitness:
            let workouts = await coach.recentWorkoutsBlock(limit: 10, days: 30)
            guard !workouts.hasPrefix("Workout history: none") else { return "" }
            return workouts + "\n\n" + (await coach.zoneMinutesTool(days: 7))
        case .ages:
            let ages = await coach.sveaAgesBlock()
            return ages.hasPrefix("AGES: no ") ? "" : ages
        // Its targets are worked out on the Nutrition screen, which writes this note itself.
        case .nutrition:
            return ""
        case .water:
            let days = await repo.hydrationHistory(days: 7, sex: ProfileStore().sex)
            guard days.contains(where: \.logged) else { return "" }
            // Today to the nearest 250 ml, so each sip does not ask for a new note.
            let lines = days.map { d -> String in
                let isToday = Calendar.current.isDateInToday(d.date)
                let ml = isToday ? (d.totalMl / 250).rounded() * 250 : d.totalMl.rounded()
                return "\(isToday ? "today" : Repository.localDayKey(d.date)): \(Int(ml)) of \(d.needMl) ml\(d.hit ? " (goal hit)" : "")"
            }
            return "Water counted per day against that day's need (goal hit at 80%):\n" + lines.joined(separator: "\n")
        }
        return metrics.compactMap { metric -> String? in
            let points = metric.points?() ?? repo.days.compactMap { day in
                metric.value(day).flatMap { value in
                    NoopMetricSheet.dayDate(day.day).map { NoopMetricPoint(date: $0, value: value) }
                }
            }
            return CoachScreenContext.measure(metric, points: points).map { "\($0.label)\n\($0.text)" }
        }
        .joined(separator: "\n\n")
    }
}

/// Every chart in the app as one line of figures for Svea, by the grant that covers it: the same latest
/// value, usual range, averages and trend its sheet shows (`CoachScreenContext.measure`). Built after each
/// sync and sent with every question, so she knows every chart without calling a tool.
enum NoopSveaChartsDigest {
    @MainActor
    static func build(_ repo: Repository, now: Date = Date()) async -> [SveaDataGrant: [String]] {
        var out: [SveaDataGrant: [String]] = [:]
        var titles = Set<String>()
        let recent = now.addingTimeInterval(-90 * 86_400)
        func add(_ grant: SveaDataGrant, _ metric: NoopMetric, _ points: [NoopMetricPoint]) {
            // A chart with nothing in the last 90 days says nothing about them now.
            guard !titles.contains(metric.title), points.contains(where: { $0.date >= recent }),
                  let figures = CoachScreenContext.measure(metric, points: points, now: now) else { return }
            titles.insert(metric.title)
            out[grant, default: []].append(figures.label + ": " + figures.text.replacingOccurrences(of: "\n", with: "; "))
        }
        func daily(_ metric: NoopMetric) -> [NoopMetricPoint] {
            repo.days.compactMap { day in
                metric.value(day).flatMap { value in
                    NoopMetricSheet.dayDate(day.day).map { NoopMetricPoint(date: $0, value: value) }
                }
            }
        }
        for metric in NoopMetric.vitals { add(.vitals, metric, daily(metric)) }
        for metric in NoopMetric.sleep { add(.sleep, metric, daily(metric)) }
        for metric in NoopMetric.stress { add(.vitals, metric, metric.points?() ?? []) }
        let filled = await repo.nonEmptyMetricIDs(MetricCatalog.all)
        for descriptor in MetricCatalog.all where filled.contains(descriptor.id) {
            guard let grant = grant(for: descriptor) else { continue }
            let metric = NoopMetric(marker: descriptor)
            guard !titles.contains(metric.title) else { continue }
            let rows = await repo.exploreSeries(key: descriptor.key, source: descriptor.source, days: 120)
            add(grant, metric, rows.compactMap { row in
                NoopMetricSheet.dayDate(row.day).map {
                    NoopMetricPoint(date: $0, value: metric.series?.transform(row.value) ?? row.value)
                }
            })
        }
        return out
    }

    /// The grant a catalogue chart needs: body composition and VO₂ max under Body, food under Journal.
    /// A chart no grant covers stays out, as it does from the tools.
    static func grant(for descriptor: MetricDescriptor) -> SveaDataGrant? {
        if let grant = SveaDataGrantPolicy.grantForMetric(descriptor.key) { return grant }
        switch descriptor.category {
        case "Rest": return .sleep
        case "Effort": return .effort
        case "Charge": return .vitals
        // Food under the Journal grant, where the food log already is.
        case "Nutrition": return .journal
        default: return nil
        }
    }
}

/// Writes the pages' notes ahead: on launch and after every sync that changed the data.
struct NoopSveaPageNotesUpkeep: ViewModifier {
    let coach: AICoachEngine
    @Environment(Repository.self) private var repo

    func body(content: Content) -> some View {
        content.task(id: repo.refreshSeq) {
            // A sync lands in bursts; wait for it to settle before spending a call.
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            // What lines up with your numbers, worked out on the phone once a night lands (no AI call), so
            // no sheet or question waits for it.
            _ = await repo.personalInsights()
            if CoachBriefScheduler.coachMasterEnabled { coach.chartsDigest = await NoopSveaChartsDigest.build(repo) }
            // The same check `writePageNote` makes, before the figures are built for nothing.
            guard CoachBriefScheduler.coachMasterEnabled, coach.dataConsent, coach.isConfigured,
                  coach.proactiveLevel != .off else { return }
            for page in NoopSveaPage.allCases {
                await coach.writePageNote(page: page.rawValue, label: page.label, figures: await page.figures(repo, coach: coach), brief: true)
            }
        }
    }
}

// MARK: - Svea's note on a measure sheet

extension EnvironmentValues {
    /// The app's navigation, for a sheet that opens Svea's chat over itself (set once at the root).
    @Entry var noopNavigation: NoopNavigation? = nil
    /// True when Svea's chat is shown as a sheet over a page rather than as her own screen.
    @Entry var noopSveaInSheet = false
}

/// Svea's note on one measure sheet: written from the figures the sheet shows,
/// once a day or when they change, and kept under "sheet.<measure>" beside the page notes.
enum NoopSveaSheetNote {
    static func key(_ metric: NoopMetric) -> String { "sheet." + metric.id }

    /// The grant a sheet's figures need; nil keeps the note off (blood markers have their own sheet).
    static func grant(for metric: NoopMetric) -> SveaDataGrant? {
        if metric.id.hasPrefix("lab.") { return nil }
        if NoopMetric.sleep.contains(where: { $0.id == metric.id }) { return .sleep }
        if NoopMetric.vitals.contains(where: { $0.id == metric.id })
            || NoopMetric.stress.contains(where: { $0.id == metric.id }) { return .vitals }
        guard let series = metric.series else { return nil }
        if let grant = SveaDataGrantPolicy.grantForMetric(series.key) { return grant }
        // An estimated measure shares its base measure's grant (`vo2max_est` reads as `vo2max`).
        if series.key.hasSuffix("_est"), let grant = SveaDataGrantPolicy.grantForMetric(String(series.key.dropLast(4))) {
            return grant
        }
        return MetricCatalog.all.first { $0.key == series.key && $0.source == series.source }
            .flatMap(NoopSveaChartsDigest.grant(for:))
    }

    /// What the note is written from: the sheet's own figures. Empty without the grant.
    static func figures(_ metric: NoopMetric, points: [NoopMetricPoint], grants: SveaDataGrants = .load()) -> String {
        guard let grant = grant(for: metric), grants.allows(grant),
              let screen = CoachScreenContext.measure(metric, points: points) else { return "" }
        return "\(screen.label)\n\(screen.text)"
    }
}

/// Svea's orb, alive: the blob breathes through slow shape changes and its light drifts;
/// both quicken while she writes. Still under Reduce Motion.
struct NoopSveaLiveOrb: View {
    let diameter: CGFloat
    var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // She is on Today, in her pill and in her chat: her clock runs in a graph of its own, and stops
        // with its page and when it is scrolled away.
        NoopOwnGraph {
            NoopAnimatedTimeline(minimumInterval: 1.0 / 30.0, paused: reduceMotion) { context in
                let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate * (busy ? 2.4 : 1)
                // Each corner swells on its own slow wave, so the outline never repeats a simple pulse.
                let wave = { (speed: Double, phase: Double) -> CGFloat in CGFloat(sin(t * speed + phase)) * 0.045 }
                let light = UnitPoint(x: 0.44 + 0.06 * sin(t * 0.7), y: 0.38 + 0.05 * cos(t * 0.9))
                NoopA4BlobShape(radii: .init(tlx: 0.58 + wave(1.1, 0), tly: 0.49 + wave(0.9, 1.3),
                                             trx: 0.42 + wave(1.3, 2.1), try_: 0.55 + wave(1.0, 0.4),
                                             brx: 0.46 + wave(0.8, 3.0), bry: 0.45 + wave(1.2, 1.9),
                                             blx: 0.54 + wave(1.0, 2.6), bly: 0.51 + wave(0.7, 0.8)))
                    .fill(RadialGradient(stops: [.init(color: Color(hex: 0xDDE3F6), location: 0),
                                                 .init(color: NoopHTMLColor.night, location: 0.58),
                                                 .init(color: Color(hex: 0x4A56A8), location: 1)],
                                         center: light, startRadius: 0, endRadius: diameter * 0.75))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(1 + 0.03 * sin(t * 1.3))
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

/// Svea's edge on her popups and pill: a small soft halo in her colour hugging the shape,
/// and a thin light running round its border; one lap every 3.2 s, 1.4 s while she writes.
///
/// The light runs only while she is busy or has something new: while she writes, and
/// for two laps for `news`. Otherwise, and under Reduce Motion, it stands still as a faint even rim. A light that never stops kept the whole screen drawing 60 frames a
/// second, on Today even while her pill was scrolled out of sight.
struct NoopSveaEdge<S: InsettableShape>: ViewModifier {
    let shape: S
    let color: Color
    var busy = false
    /// Fades the edge out without changing the view, so a text field under it keeps its focus.
    var on = true
    /// Something new that has not had its two laps yet. The owner of the edge sets it; the edge clears it
    /// once the laps were on screen. Kept outside the edge so a pill that folds to its bubble does not
    /// count as new again.
    var news: Binding<Bool> = .constant(false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.noopOnSheet) private var onSheet
    @ObservedObject private var cover = NoopSheetCoverState.shared
    /// On screen, where the system can say so.
    @State private var seen = true

    private static var laps: Double { 2 * 3.2 }

    func body(content: Content) -> some View {
        // Rests under a full sheet, as the clocks do (see `NoopLayerMotion`), and out of sight.
        let shown = on && seen && !pageHidden && !(cover.covered && !onSheet)
        let lit = busy || news.wrappedValue
        content
            .background {
                shape.fill(color.opacity(0.32))
                    .blur(radius: 10)
                    .padding(-2)
                    .opacity(on ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .overlay {
                ZStack {
                    shape.strokeBorder(color.opacity(0.4), lineWidth: 1.2)
                        .opacity(reduceMotion || !lit ? 1 : 0)
                    if !reduceMotion {
                        // The light is one conic gradient turned by Core Animation, cut to the border. Drawn
                        // per frame as a gradient stroke it was painted by the CPU 60 times a second on every
                        // page (2 Dec 2026, phone: 2 to 10 % of a core at rest, 15 % while a page moved).
                        NoopTurningLight(color: color, lap: busy ? 1.4 : 3.2, turning: shown && lit)
                            .mask { shape.strokeBorder(lineWidth: 1.2) }
                            .opacity(lit ? 1 : 0)
                        // The same light, soft, so it glows just past the edge.
                        NoopTurningLight(color: color, lap: busy ? 1.4 : 3.2, turning: shown && lit)
                            .mask { shape.strokeBorder(lineWidth: 3) }
                            .blur(radius: 3)
                            .opacity(lit ? 0.6 : 0)
                    }
                }
                .opacity(on ? 1 : 0)
                .animation(NoopMotion.fade, value: on)
                .animation(NoopMotion.fade, value: lit)
                .allowsHitTesting(false)
            }
            // The two laps count only while the light can be seen.
            .task(id: [shown, busy, news.wrappedValue]) {
                guard news.wrappedValue, shown, !busy else { return }
                try? await Task.sleep(for: .seconds(Self.laps))
                if !Task.isCancelled { news.wrappedValue = false }
            }
            .modifier(NoopSveaEdgeSeen(seen: $seen))
    }
}

/// Whether the edge is on screen, where the OS can say so (iOS 18).
private struct NoopSveaEdgeSeen: ViewModifier {
    @Binding var seen: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollVisibilityChange(threshold: 0.5) { visible in
                if seen != visible { seen = visible }
            }
        } else {
            content
        }
    }
}

/// A conic light turning about the middle of its frame, one lap every `lap` seconds. The turn is a Core
/// Animation on the layer, so the render server moves it and the app does no work per frame. Every light
/// reads its angle from the same clock, so two of them laid over each other stay as one.
private struct NoopTurningLight: UIViewRepresentable {
    let color: Color
    let lap: Double
    let turning: Bool

    func makeUIView(context: Context) -> NoopTurningLightView { NoopTurningLightView() }

    func updateUIView(_ view: NoopTurningLightView, context: Context) {
        view.set(color: UIColor(color), lap: lap, turning: turning)
    }
}

final class NoopTurningLightView: UIView {
    private let disc = CAGradientLayer()
    private var lap = 3.2
    private var turning = false
    private var tint: UIColor?
    private static let turnKey = "turn"

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        disc.type = .conic
        disc.startPoint = CGPoint(x: 0.5, y: 0.5)
        disc.endPoint = CGPoint(x: 1, y: 0.5)
        disc.locations = [0, 0.7, 0.9, 0.97, 1]
        layer.addSublayer(disc)
        NotificationCenter.default.addObserver(self, selector: #selector(resume),
                                               name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func set(color: UIColor, lap: Double, turning: Bool) {
        if color != tint {
            tint = color
            let clear = color.withAlphaComponent(0).cgColor
            disc.colors = [clear, clear, color.cgColor, UIColor.white.cgColor, clear]
        }
        let lapChanged = lap != self.lap
        guard lapChanged || turning != self.turning else { return }
        // A change of pace carries on from the angle on screen.
        let from = lapChanged && self.turning ? disc.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double : nil
        self.lap = lap
        self.turning = turning
        turn(from: from)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A square that covers the frame at every angle.
        let side = hypot(bounds.width, bounds.height) + 16
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        disc.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { turn(from: nil) }
    }

    /// Core Animation drops running animations when the app leaves the screen.
    @objc private func resume() { turn(from: nil) }

    private func turn(from angle: Double?) {
        disc.removeAnimation(forKey: Self.turnKey)
        guard turning, window != nil, lap > 0 else { return }
        let start = angle ?? CACurrentMediaTime().truncatingRemainder(dividingBy: lap) / lap * 2 * .pi
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = start
        spin.toValue = start + 2 * .pi
        spin.duration = lap
        spin.repeatCount = .infinity
        spin.preferredFrameRateRange = .noopAmbient
        spin.isRemovedOnCompletion = false
        disc.add(spin, forKey: Self.turnKey)
    }
}

/// Svea's one look on every page and sheet: a pill with her sparkle (no
/// Biscuit on it), one short line and a chevron, inside her edge light. While the page scrolls it folds to
/// her sparkle in a glass bubble at the bottom right; tapping the bubble opens it again. Tapping the pill opens
/// her chat sheet.
struct NoopSveaFloat: View {
    let line: String
    /// When a note was written; nil for a line that is no note.
    var written: Date? = nil
    var busy = false
    var folded = false
    let action: () -> Void
    @State private var unfolded = false
    /// Her edge light runs two laps for something new: when she first shows, when she has finished
    /// writing, and when her line changes.
    @State private var news = true

    private var tint: Color { NoopHTMLColor.night }

    var body: some View {
        Group {
            if folded && !unfolded { bubble } else { pill }
        }
        .animation(NoopMotion.dock, value: folded && !unfolded)
        .onChange(of: folded) { _, now in if !now { unfolded = false } }
        .onChange(of: busy, initial: true) { old, now in
            if old, !now { news = true }
        }
        .onChange(of: line) { old, new in if old != new { news = true } }
    }

    private func sparkle(_ size: CGFloat) -> some View {
        Image(systemName: "sparkles")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(NoopHTMLColor.blueLight)
            .accessibilityHidden(true)
    }

    private var pill: some View {
        Button(action: action) {
            HStack(spacing: NoopSpace.xs) {
                sparkle(13)
                Text(line)
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1)
                if let written {
                    Text(verbatim: NoopStackTime.text(written))
                        .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit()
                        .foregroundStyle(NoopQuietInk())
                        .fixedSize()
                }
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
            }
            .padding(.horizontal, NoopSpace.m)
            .frame(minHeight: 40)
            // The popups' tinted glass, in Svea's colour.
            .noopPopupGlass(Capsule(), tint: tint)
            .contentShape(Capsule())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .modifier(NoopSveaEdge(shape: Capsule(), color: tint, busy: busy, news: $news))
        .frame(maxWidth: .infinity)
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
        .accessibilityLabel(Text(verbatim: written.map { "\(line), \(NoopStackTime.text($0))" } ?? line))
        .accessibilityHint(Text("Opens a chat with Svea"))
    }

    private var bubble: some View {
        sparkle(18)
        .frame(width: 44, height: 44)
        .padding(4)
        .background {
            Color.clear.noopPopupGlass(Circle(), tint: tint)
                .modifier(NoopSveaEdge(shape: Circle(), color: tint, busy: busy, news: $news))
        }
        .contentShape(Circle())
        .noopPressableCard { withAnimation(NoopMotion.dock) { unfolded = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Svea"))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Shows what the coach has to say here"))
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, NoopSpace.l)
        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomTrailing)))
    }
}

/// A measure sheet's Svea: her note's title when she has written one (asked for once a day, or when the
/// figures change), "Reading …" while she writes it, and the trend line when she cannot write one.
struct NoopSveaSheetFloat: View {
    /// Where the note is kept ("sheet.<measure>", "workout.<start>"), what the chat says it came from,
    /// and the word for "Reading your …" while she writes.
    let key: String
    let label: String
    let reading: String
    let figures: String
    let folded: Bool
    /// The trend line and its question, for a sheet where she writes no note.
    let fallback: (text: String, question: String)?
    let open: (SveaPageNote) -> Void
    let ask: (String) -> Void
    @Environment(AICoachEngine.self) private var coach
    private let store = SveaPageNotes.shared
    @State private var writing = false

    static func canWrite(_ coach: AICoachEngine) -> Bool {
        NoopAISwitches.companionOn && CoachBriefScheduler.coachMasterEnabled && coach.dataConsent && coach.isConfigured
            && coach.proactiveLevel != .off
    }

    private var writes: Bool { !figures.isEmpty && Self.canWrite(coach) }
    private var note: SveaPageNote? {
        store.notes[key].flatMap { $0.figures == figures ? $0 : nil }
    }

    var body: some View {
        // A zero-height anchor, so the note is asked for even while there is nothing to show yet.
        VStack(spacing: 0) {
            Color.clear.frame(height: 0)
            if writes, let note {
                NoopSveaFloat(line: note.title, written: note.writtenAt, folded: folded) { open(note) }
            } else if writes, writing {
                NoopSveaFloat(line: String(localized: "Reading your \(reading)…"), busy: true, folded: folded) {}
            } else if let fallback {
                NoopSveaFloat(line: fallback.text, folded: folded) { ask(fallback.question) }
            }
        }
        .animation(NoopMotion.dock, value: note?.writtenAt)
        .task(id: figures) {
            guard writes, note == nil else { return }
            writing = true
            await coach.writePageNote(page: key, label: label, figures: figures, brief: true)
            writing = false
        }
    }
}

/// A page's Svea (Sleep, Recovery, Fitness, Stress, Body age): her note's title in the pill, folding while
/// the page scrolls; tapping opens the note as a chat sheet. Nothing when she has no note.
struct NoopSveaPageFloat: View {
    let page: NoopSveaPage
    var navigation: NoopNavigation
    var folded = false
    @Environment(AICoachEngine.self) private var coach
    @Environment(Repository.self) private var repo
    /// The app's own navigation. A page shown in a sheet of its own (Body age) carries a private one
    /// that nothing presents from, so the chat opens here, over whatever the pill sits on.
    @Environment(\.noopNavigation) private var appNavigation
    private let store = SveaPageNotes.shared
    @AppStorage(NoopAISwitches.companionKey) private var companionOn = false
    @State private var chatOpen = false

    var body: some View {
        Group {
            // On Body age the plan comes first: how this week stands, or an offer to make one.
            // Speaks first off: no pill at all; she answers when asked.
            if !companionOn || coach.proactiveLevel == .off {
                EmptyView()
            } else if page == .ages, let pace = SveaAgesPlan.paceLine {
                NoopSveaFloat(line: pace, folded: folded) {
                    ask(String(localized: "How is my Get younger plan going this week, and what should I change?"))
                }
            } else if page == .ages, AgesTargets.shared.all.isEmpty, SveaAgesPlan.record?.currentInputs != nil {
                NoopSveaFloat(line: String(localized: "Make a plan with Svea"), folded: folded) {
                    ask(String(localized: "Suggest a Get younger plan for me from my data."))
                }
            } else if let note = store.notes[page.rawValue] {
                NoopSveaFloat(line: note.title, written: note.writtenAt, folded: folded) {
                    coach.openPageNote(note, label: page.label)
                    openChat()
                }
            }
        }
        .sheet(isPresented: $chatOpen) {
            NoopSveaCoach(navigation: appNavigation ?? navigation)
                .environment(\.noopSveaInSheet, true)
                .environment(repo)
                .presentationBackground { NoopSheetGround { NoopHTMLColor.canvas } }
                .presentationCornerRadius(32)
                .noopSheetPane()
        }
    }

    /// Her chat as a sheet from right here; her full page when she is off or has no model, so her setup shows.
    private func openChat() {
        guard coach.isConfigured else {
            (appNavigation ?? navigation).openSvea(configured: false)
            return
        }
        chatOpen = true
    }

    private func ask(_ question: String) {
        guard coach.isConfigured else { openChat(); return }
        coach.newConversation(origin: String(localized: "Your plan"))
        coach.startSend(question)
        openChat()
    }
}

/// Svea's room, behind her chat: the app's dark canvas with a faint wash of her colour behind the header, so
/// her orb sits in it. Calm, as iMessage's plain background (the glow, grain and page tint were
/// busy and distracting).
struct NoopSveaRoomBackground: View {
    let tint: Color
    var paintsCanvas = true

    var body: some View {
        ZStack(alignment: .top) {
            if paintsCanvas { NoopHTMLColor.canvas }
            LinearGradient(stops: [.init(color: tint.opacity(0.14), location: 0),
                                   .init(color: tint.opacity(0), location: 0.28)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
