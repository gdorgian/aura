#if os(iOS)
import SwiftUI
import CoreLocation
import StrandAnalytics
import WhoopStore

// MARK: - Model

/// Everything the elevation card shows, worked out once from a session's route points.
struct NoopElevation {
    let samples: [ElevationProfile.Sample]
    /// Distance along the route for each point with a position, so a profile distance finds its place on the map.
    let track: [(distanceM: Double, coordinate: CLLocationCoordinate2D)]
    /// Measured climb: the barometer's count, or Strava's own figure. Nil when only GPS height exists.
    let gainM: Double?
    let lossM: Double?
    let highestM: Double
    let lowestM: Double
    let hills: [ElevationProfile.Hill]
    let steepest: Double?
    /// Grade-adjusted pace for runs, seconds per kilometre.
    let flatPace: Double?

    /// Nil when the route carries too few heights to draw an honest profile.
    static func make(points: [WorkoutRoutePoint], row: WorkoutRow) -> NoopElevation? {
        guard points.count >= 2 else { return nil }
        // Barometric heights are relative to the start; anchor them to sea level with the typical offset
        // to the absolute readings, so the axis reads real metres and keeps the barometer's smoothness.
        let paired = points.compactMap { p -> Double? in
            guard let b = p.baroM, let a = p.altM else { return nil }
            return a - b
        }.sorted()
        let anchor = paired.isEmpty ? nil : paired[paired.count / 2]
        let hasBaro = points.contains { $0.baroM != nil }

        var distance = 0.0
        var profile: [ElevationProfile.Point] = []
        var track: [(Double, CLLocationCoordinate2D)] = []
        for (i, p) in points.enumerated() {
            if i > 0 {
                distance += RouteMath.haversineMeters(RouteMath.LatLng(points[i - 1].lat, points[i - 1].lon),
                                                      RouteMath.LatLng(p.lat, p.lon))
            }
            track.append((distance, CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)))
            let height = hasBaro ? p.baroM.map { $0 + (anchor ?? 0) } : p.altM
            if let height { profile.append(.init(distanceM: distance, heightM: height)) }
        }
        let raw = ElevationProfile.samples(profile)
        guard !raw.isEmpty else { return nil }
        // Drawn line only: a light five-sample average takes the GPS-altitude shiver out of the curve. Grade,
        // climbs and every number are worked out from the unsmoothed profile.
        let samples = raw.indices.map { i -> ElevationProfile.Sample in
            let window = raw[max(0, i - 2)...min(raw.count - 1, i + 2)]
            return ElevationProfile.Sample(distanceM: raw[i].distanceM,
                                           heightM: window.map(\.heightM).reduce(0, +) / Double(window.count),
                                           grade: raw[i].grade)
        }

        var gain: Double?, loss: Double?
        if hasBaro {
            let c = ElevationProfile.climb(barometric: points.compactMap(\.baroM))
            gain = c.gainM
            loss = c.lossM
        } else if row.source == WorkoutSource.stravaSource, let note = row.notes,
                  let range = note.range(of: #"\d+ m climbed"#, options: .regularExpression) {
            gain = Double(note[range].split(separator: " ").first ?? "")
        }
        let heights = raw.map(\.heightM)
        let running = BestEfforts.Family.of(sport: row.sport) == .run
            || row.sport.lowercased().contains("walk") || row.sport.lowercased().contains("hik")
        return NoopElevation(
            samples: samples, track: track, gainM: gain, lossM: loss,
            highestM: heights.max() ?? 0, lowestM: heights.min() ?? 0,
            hills: ElevationProfile.hills(raw), steepest: ElevationProfile.steepest(raw),
            flatPace: running ? ElevationProfile.gradeAdjustedPace(raw, seconds: row.durationS ?? Double(row.endTs - row.startTs)) : nil)
    }

    /// Where on the map a profile distance falls.
    func coordinate(at distanceM: Double) -> CLLocationCoordinate2D? {
        guard let first = track.first else { return nil }
        guard let i = track.firstIndex(where: { $0.distanceM >= distanceM }) else { return track.last?.coordinate }
        guard i > 0 else { return first.coordinate }
        let a = track[i - 1], b = track[i]
        let t = b.distanceM > a.distanceM ? (distanceM - a.distanceM) / (b.distanceM - a.distanceM) : 0
        return CLLocationCoordinate2D(latitude: a.coordinate.latitude + t * (b.coordinate.latitude - a.coordinate.latitude),
                                      longitude: a.coordinate.longitude + t * (b.coordinate.longitude - a.coordinate.longitude))
    }

    /// The stretch of route a climb covers, for highlighting it on the map.
    func coordinates(from start: Double, to end: Double) -> [CLLocationCoordinate2D] {
        var out = coordinate(at: start).map { [$0] } ?? []
        out += track.filter { $0.distanceM > start && $0.distanceM < end }.map(\.coordinate)
        if let last = coordinate(at: end) { out.append(last) }
        return out
    }
}

// MARK: - Grade colour

/// One meaning for colour across the profile, its readout and the climbs: flat is the session's cardio blue,
/// a working climb (3–8 %) warms, a steep one (over 8 %) is amber.
enum NoopGradeTone {
    static func color(_ grade: Double) -> Color {
        grade >= 0.08 ? NoopHTMLColor.amber : grade >= 0.03 ? NoopHTMLColor.warm : NoopHTMLColor.blueLight
    }

    static func percent(_ grade: Double) -> String {
        let p = Int((grade * 100).rounded())
        return p == 0 ? "0 %" : "\(p > 0 ? "+" : "")\(p) %"
    }
}

// MARK: - Card

/// The session screen's elevation card: what was climbed, the profile coloured by grade with the climbs
/// marked, a press-and-drag scrub that moves a marker along the route map, and the climbs listed.
struct NoopElevationCard: View {
    let elevation: NoopElevation
    /// The profile distance under the finger, shared with the route map's marker.
    @Binding var scrubM: Double?
    /// The climb picked from the list, shared with the route map's highlight.
    @Binding var selectedHill: Int?

    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    @AppStorage(UnitPrefs.distanceSystemKey) private var distanceSystemRaw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    private var imperial: Bool {
        UnitPrefs.resolveDistance(system: UnitSystem(rawValue: unitSystemRaw) ?? .metric, override: distanceSystemRaw) == .imperial
    }

    var body: some View {
        NoopSessionCard {
            VStack(alignment: .leading, spacing: 16) {
                NoopSessionCardTitle(symbol: "mountain.2.fill", title: "Elevation")
                figures
                NoopElevationProfileView(elevation: elevation, scrubM: $scrubM, selectedHill: selectedHill,
                                         imperial: imperial, drawn: drawn)
                    .frame(height: 176)
                if let line = insight {
                    Text(line.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !elevation.hills.isEmpty { hillList }
            }
        }
        .onAppear {
            if reduceMotion { drawn = true } else { withAnimation(NoopMotion.driftLong.delay(0.1)) { drawn = true } }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Figures

    private var figures: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let gain = elevation.gainM {
                figure("Climbed", height(gain), symbol: "arrow.up.right")
            }
            if let loss = elevation.lossM {
                figure("Descended", height(loss), symbol: "arrow.down.right")
            }
            figure("Highest", height(elevation.highestM), symbol: nil)
            if elevation.gainM == nil {
                figure("Lowest", height(elevation.lowestM), symbol: nil)
            }
        }
    }

    private func figure(_ label: String, _ value: (String, String), symbol: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(NoopQuietInk())
                }
                Text(value.0)
                    .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                Text(value.1)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.1 == "m" ? "\(label) \(value.0) metres" : "\(label) \(value.0) feet")
    }

    private func height(_ m: Double) -> (String, String) {
        imperial ? ("\(Int((m * 3.28084).rounded()))", "ft") : ("\(Int(m.rounded()))", "m")
    }

    /// The conclusion, not more numbers: how steep it got, and what a run was worth on the flat.
    private var insight: String? {
        var parts: [String] = []
        if let steep = elevation.steepest, steep >= 0.03,
           let at = elevation.samples.max(by: { $0.grade < $1.grade }) {
            parts.append(String(localized: "Steepest \(Int((steep * 100).rounded())) % at \(distance(at.distanceM))"))
        }
        if let pace = elevation.flatPace, (elevation.gainM ?? 0) >= 10 {
            let perUnit = imperial ? pace * 1.609344 : pace
            parts.append(imperial ? String(localized: "worth \(NoopEffortText.clock(perUnit)) /mi on the flat") : String(localized: "worth \(NoopEffortText.clock(perUnit)) /km on the flat"))
        }
        guard !parts.isEmpty else { return nil }
        let line = parts.joined(separator: ", ")
        return line.noopCapitalizedFirst + "."
    }

    private func distance(_ m: Double) -> String {
        imperial ? String(format: "%.1f mi".noopLocalized, locale: AppLanguage.activeLocale, m / 1609.344) : String(format: "%.1f km".noopLocalized, locale: AppLanguage.activeLocale, m / 1000)
    }

    // MARK: Climbs

    private var hillList: some View {
        VStack(spacing: 0) {
            ForEach(Array(elevation.hills.enumerated()), id: \.offset) { i, hill in
                let on = selectedHill == i
                Button {
                    withAnimation(NoopMotion.swap) { selectedHill = on ? nil : i }
                } label: {
                    HStack(spacing: 12) {
                        Text(hill.category.map { $0 == .hc ? "HC" : "Cat \($0.rawValue)" } ?? "Climb")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(on ? NoopHTMLColor.warmInk : NoopGradeTone.color(hill.grade))
                            .frame(width: 62, height: 26)
                            .background(NoopGradeTone.color(hill.grade).opacity(on ? 1 : 0.14), in: Capsule())
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(distance(hill.lengthM)) at \(Int((hill.grade * 100).rounded())) %")
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(hill.startM < 50 ? "From the start" : "From \(distance(hill.startM))")
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopQuietInk())
                        }
                        Spacer()
                        Text("+" + height(hill.riseM).0 + " " + height(hill.riseM).1)
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                            .monospacedDigit()
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .sensoryFeedback(.selection, trigger: on)
                .accessibilityAddTraits(on ? .isSelected : [])
                if i < elevation.hills.count - 1 { Divider().overlay(NoopHTMLColor.border) }
            }
        }
        .padding(.top, -4)
    }
}

// MARK: - Profile

/// The profile itself, drawn by hand so the line can change colour with the grade: a soft fill below,
/// three height lines, distance along the bottom, the climbs as faint bands, and the scrub on top.
struct NoopElevationProfileView: View {
    let elevation: NoopElevation
    @Binding var scrubM: Double?
    let selectedHill: Int?
    let imperial: Bool
    let drawn: Bool

    @State private var lastTick = -1

    private static let axisWidth: CGFloat = 38
    private static let axisHeight: CGFloat = 18
    /// A flat session still gets this much vertical room, so a few metres of wobble never look like a hill.
    private static let minimumSpanM = 24.0

    private var total: Double { elevation.samples.last?.distanceM ?? 1 }

    /// The height axis: a padded, rounded range and three gridlines on round numbers.
    private var axis: (low: Double, high: Double, ticks: [Double]) {
        let lo = elevation.lowestM, hi = elevation.highestM
        let span = max(Self.minimumSpanM, hi - lo)
        let mid = (lo + hi) / 2
        let rawLow = mid - span * 0.62, rawHigh = mid + span * 0.62
        let step = Self.niceStep((rawHigh - rawLow) / 2)
        let low = (rawLow / step).rounded(.down) * step
        let high = max(low + step * 2, (rawHigh / step).rounded(.up) * step)
        return (low, high, stride(from: low, through: high + 0.001, by: (high - low) / 2).map { $0 })
    }

    private static func niceStep(_ raw: Double) -> Double {
        let magnitude = pow(10, floor(log10(max(raw, 1))))
        for m in [1.0, 2, 2.5, 5, 10] where raw <= m * magnitude { return m * magnitude }
        return 10 * magnitude
    }

    var body: some View {
        let axis = self.axis
        GeometryReader { geo in
            let plot = CGRect(x: 0, y: 6, width: geo.size.width - Self.axisWidth,
                              height: geo.size.height - Self.axisHeight - 6)
            let point: (ElevationProfile.Sample) -> CGPoint = { s in
                CGPoint(x: plot.minX + plot.width * s.distanceM / total,
                        y: plot.maxY - plot.height * (s.heightM - axis.low) / (axis.high - axis.low))
            }
            ZStack(alignment: .topLeading) {
                grid(axis, plot: plot)
                bands(plot: plot)
                fill(plot: plot, point: point)
                    .opacity(drawn ? 1 : 0)
                line(point: point)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: drawn ? geo.size.width : 0)
                    }
                distanceLabels(plot: plot)
                if let m = scrubM { scrub(at: m, plot: plot, point: point) }
            }
            .contentShape(Rectangle())
            .gesture(scrubGesture(plot: plot))
        }
        .sensoryFeedback(.selection, trigger: lastTick) { _, new in new >= 0 && MainActor.assumeIsolated { NoopHaptics.tickDue() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary.noopLocalized)
        .accessibilityAdjustableAction { direction in
            let step = total / 10
            let current = scrubM ?? 0
            scrubM = min(total, max(0, direction == .increment ? current + step : current - step))
        }
    }

    // MARK: Layers

    private func grid(_ axis: (low: Double, high: Double, ticks: [Double]), plot: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(axis.ticks, id: \.self) { t in
                let y = plot.maxY - plot.height * (t - axis.low) / (axis.high - axis.low)
                Path { p in
                    p.move(to: CGPoint(x: plot.minX, y: y))
                    p.addLine(to: CGPoint(x: plot.maxX, y: y))
                }
                .stroke(Color.white.opacity(0.06), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                Text(imperial ? String(localized: "\(Int((t * 3.28084).rounded())) ft") : String(localized: "\(Int(t.rounded())) m"))
                    .font(NoopHTMLFont.sans(NoopType.eyebrow))
                    .foregroundStyle(NoopQuietInk())
                    .monospacedDigit()
                    .position(x: plot.maxX + Self.axisWidth / 2 + 2, y: y)
            }
        }
    }

    /// Each climb as a faint band, brighter when picked from the list.
    private func bands(plot: CGRect) -> some View {
        ForEach(Array(elevation.hills.enumerated()), id: \.offset) { i, hill in
            let x0 = plot.minX + plot.width * hill.startM / total
            let x1 = plot.minX + plot.width * hill.endM / total
            Rectangle()
                .fill(NoopGradeTone.color(hill.grade).opacity(selectedHill == i ? 0.16 : 0.06))
                .frame(width: max(2, x1 - x0), height: plot.height)
                .position(x: (x0 + x1) / 2, y: plot.midY)
                .animation(NoopMotion.swap, value: selectedHill)
        }
    }

    private func fill(plot: CGRect, point: (ElevationProfile.Sample) -> CGPoint) -> some View {
        Path { p in
            guard let first = elevation.samples.first, let last = elevation.samples.last else { return }
            p.move(to: CGPoint(x: point(first).x, y: plot.maxY))
            for s in elevation.samples { p.addLine(to: point(s)) }
            p.addLine(to: CGPoint(x: point(last).x, y: plot.maxY))
            p.closeSubpath()
        }
        .fill(LinearGradient(colors: [NoopHTMLColor.blueLight.opacity(0.22), NoopHTMLColor.blueLight.opacity(0.0)],
                             startPoint: .top, endPoint: .bottom))
    }

    /// The line in runs of one grade colour, each run overlapping the next by a point so no seam shows.
    private func line(point: @escaping (ElevationProfile.Sample) -> CGPoint) -> some View {
        let runs = Self.runs(elevation.samples)
        return ZStack {
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                Path { p in
                    guard let first = run.samples.first else { return }
                    p.move(to: point(first))
                    for s in run.samples.dropFirst() { p.addLine(to: point(s)) }
                }
                .stroke(run.color, style: StrokeStyle(lineWidth: 2.25, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private static func runs(_ samples: [ElevationProfile.Sample]) -> [(color: Color, samples: [ElevationProfile.Sample])] {
        // A grade hovering on a threshold would flicker between two colours; a colour must hold for four
        // samples before the line takes it, so each colour change marks a real change in the ground.
        var tones = samples.map { NoopGradeTone.color($0.grade) }
        var i = 0
        while i < tones.count {
            var j = i
            while j < tones.count, tones[j] == tones[i] { j += 1 }
            if j - i < 4, i > 0 { for k in i..<j { tones[k] = tones[i - 1] } }
            i = j
        }
        var out: [(Color, [ElevationProfile.Sample])] = []
        for (i, s) in samples.enumerated() {
            let c = tones[i]
            if let last = out.last, last.0 == c {
                out[out.count - 1].1.append(s)
            } else {
                out.append((c, (i > 0 ? [samples[i - 1]] : []) + [s]))
            }
        }
        return out
    }

    private func distanceLabels(plot: CGRect) -> some View {
        let marks = [0, total / 2, total]
        return ForEach(Array(marks.enumerated()), id: \.offset) { i, m in
            Text(imperial ? String(format: m == 0 ? "0" : "%.1f mi", locale: AppLanguage.activeLocale, m / 1609.344)
                          : String(format: m == 0 ? "0" : "%.1f km", locale: AppLanguage.activeLocale, m / 1000))
                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                .foregroundStyle(NoopQuietInk())
                .monospacedDigit()
                .fixedSize()
                .frame(width: 60, alignment: i == 0 ? .leading : i == 1 ? .center : .trailing)
                .position(x: i == 0 ? plot.minX + 30 : i == 1 ? plot.midX : plot.maxX - 30, y: plot.maxY + Self.axisHeight / 2 + 4)
        }
    }

    // MARK: Scrub

    private func scrub(at m: Double, plot: CGRect, point: (ElevationProfile.Sample) -> CGPoint) -> some View {
        let s = sample(at: m)
        let p = point(s)
        let tone = NoopGradeTone.color(s.grade)
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: p.x, y: plot.minY))
                path.addLine(to: CGPoint(x: p.x, y: plot.maxY))
            }
            .stroke(NoopHTMLColor.ink.opacity(0.35), lineWidth: 1)
            Circle()
                .fill(tone)
                .frame(width: 11, height: 11)
                .overlay(Circle().strokeBorder(NoopThemeFill(), lineWidth: 2.5))
                .position(p)
            readout(s, tone: tone)
                .fixedSize()
                .position(x: min(max(p.x, 70), plot.maxX - 70), y: plot.minY + 12)
        }
        .transition(.opacity)
    }

    private func readout(_ s: ElevationProfile.Sample, tone: Color) -> some View {
        HStack(spacing: 6) {
            Text(imperial ? String(format: "%.2f mi".noopLocalized, locale: AppLanguage.activeLocale, s.distanceM / 1609.344) : String(format: "%.2f km".noopLocalized, locale: AppLanguage.activeLocale, s.distanceM / 1000))
            Text("·").foregroundStyle(NoopQuietInk())
            Text(imperial ? String(localized: "\(Int((s.heightM * 3.28084).rounded())) ft") : String(localized: "\(Int(s.heightM.rounded())) m"))
            Text("·").foregroundStyle(NoopQuietInk())
            Text(NoopGradeTone.percent(s.grade)).foregroundStyle(tone)
        }
        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
        .foregroundStyle(NoopHTMLColor.ink)
        .monospacedDigit()
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
        .background(NoopHTMLColor.canvas.opacity(0.92), in: Capsule())
        .overlay(Capsule().strokeBorder(NoopHTMLColor.borderStrong, lineWidth: 0.5))
    }

    /// Press briefly, then drag: a plain swipe still scrolls the sheet.
    private func scrubGesture(plot: CGRect) -> some Gesture {
        LongPressGesture(minimumDuration: 0.12)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard case .second(true, let drag) = value else { return }
                let x = drag?.location.x ?? 0
                let m = min(total, max(0, Double((x - plot.minX) / plot.width) * total))
                scrubM = m
                // A tick each half kilometre (or half mile) crossed: the finger feels the distance pass.
                let tick = Int(m / (imperial ? 804.672 : 500))
                if tick != lastTick { lastTick = tick }
            }
            .onEnded { _ in
                withAnimation(NoopMotion.swap) { scrubM = nil }
                lastTick = -1
            }
    }

    private func sample(at m: Double) -> ElevationProfile.Sample {
        let samples = elevation.samples
        let i = min(samples.count - 1, max(0, Int((m / total * Double(samples.count - 1)).rounded())))
        return samples[i]
    }

    private var accessibilitySummary: String {
        var line = String(localized: "Elevation profile. Highest \(Int(elevation.highestM.rounded())) metres, lowest \(Int(elevation.lowestM.rounded())) metres")
        if let s = scrubM {
            let sample = sample(at: s)
            line = String(format: "%.1f kilometres, %d metres, grade %@".noopLocalized, locale: AppLanguage.activeLocale, sample.distanceM / 1000,
                          Int(sample.heightM.rounded()), NoopGradeTone.percent(sample.grade))
        }
        return line
    }
}
#endif
