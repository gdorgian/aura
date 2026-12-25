#if os(iOS)
import SwiftUI
import StrandDesign

// NoopWeatherSky — Today's top as the sky outside, seen through frosted glass: nine kinds of weather through
// seven lights, with an optional landscape under it, all drawn in code (our own, never another app's paintings). Everything sits
// soft and muted, and washes into the page a third of the way down, so the rings and cards read on the page.
// Clouds drift, rain falls, snow sinks and storms flash whenever the sky is on screen: Today in front, the
// app open, and the page not scrolled past the sky. Scrolled away, behind another page or
// in the background it holds still and costs nothing. Reduce Motion and Low Power Mode keep it still.

/// How deep Today's sky reaches: where the card stack ends. Kept out of the page's own state, so a new depth
/// redraws the sky and the top edge only, not the page. A new depth redraws the sky's pictures, so it is taken
/// once the stack has stood still for a moment, not at every step of a card arriving or leaving (11 Dec 2026:
/// each step cost the phone about a quarter of a second).
@MainActor @Observable final class NoopSkyDepth {
    private(set) var value: CGFloat = 400
    @ObservationIgnored private var measured = false
    @ObservationIgnored private var settling: Task<Void, Never>?

    func follow(_ depth: CGFloat) {
        settling?.cancel()
        guard measured else {
            measured = true
            value = depth
            return
        }
        guard abs(depth - value) > 4 else { return }
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.value = depth
        }
    }
}

struct NoopWeatherSky: View {
    let now: DaySky.Now
    let light: DaySky.Light
    let land: DaySky.Land
    /// A background the wearer won and uses: it stands in the landscape's place. Empty for none.
    var painting = ""
    /// Where the page's first card starts, in points from the top of the page's content: the sky reaches down
    /// to it and fades there, whatever the wearer's header is.
    var depth: CGFloat = 400
    /// How far below the screen's top the page's content begins.
    var pageTop: CGFloat = 58

    /// The sky is drawn from this far above the page's content, so pulling down never shows its edge.
    static let above: CGFloat = 160
    /// The height to draw the sky for a page whose first card starts at `depth`.
    static func height(depth: CGFloat) -> CGFloat { above + depth + 300 }

    /// The measured width. The height is the one the page gives the sky for `depth`, worked out here: read from
    /// the layout it arrived one pass after the depth, and the clouds were drawn twice for every new depth.
    @State private var width: CGFloat = 0
    private var size: CGSize { CGSize(width: width, height: Self.height(depth: depth)) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.noopWindow) private var noopWindow
    /// The sky is still on screen: not scrolled away under the page.
    @State private var inView = true
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// This reading's rainbow has had its few minutes.
    @State private var rainbowOver = true
    /// Whether anything moves: only while someone can see it.
    private var live: Bool { inView && !pageHidden && scenePhase == .active && !reduceMotion && !lowPower }
    /// The sky stays still while the page scrolls: a split window's orb side stays in view.
    private var holds: Bool { noopWindow.splits }

    private var condition: DaySky.Condition { now.condition }
    private var nightLike: Bool { light == .night || light == .blue }
    /// The real sun now: its height and bearing in degrees.
    private var sun: (altitude: Double, azimuth: Double) { now.sun() }

    /// 0...1: how much the hour around sunset (or before sunrise) sets clouds off as bands, fullest from 2 to 6
    /// degrees below the horizon, gone by 2 degrees up and 9 down.
    private var duskBands: Double {
        let a = sun.altitude
        return min(1, max(0, min((a + 9) / 3, (2 - a) / 4)))
    }

    /// The real moon now.
    private var moonNow: DaySky.Moon { now.moon() }

    /// What the window faces, and how many degrees right of centre that sits: the sun by day, a risen moon by
    /// night, otherwise the side of the sky the bright stars cross (south, or north below the equator).
    private var facingSource: (azimuth: Double, lead: Double) {
        // A rainbow stands opposite the sun: the window turns its back to the sun to see it.
        // It turns for the whole reading, not only while the bow shows, so the sky never swings round mid-view.
        if rainbowWeather { return ((sun.azimuth + 180).truncatingRemainder(dividingBy: 360), 0) }
        if sun.altitude > -8 { return (sun.azimuth, 20) }
        // An aurora hangs over the magnetic pole's side of the sky.
        if auroraStrength > 0 { return (DaySky.magneticLatitude(lat: place.lat, lon: place.lon) >= 0 ? 0 : 180, 0) }
        if moonNow.altitude > 0 { return (moonNow.azimuth, 20) }
        return ((now.lat ?? 38) < 0 ? 0 : 180, 0)
    }

    /// The window onto the real sky: overhead at the top of the screen, the horizon where the first card
    /// starts, true to shape in the middle at the same degrees-per-point both ways, the sides squeezed so
    /// east to west all fits.
    private var window: NoopSkyWindow {
        let h = max(size.height, 1), w = max(size.width, 1)
        let zenithY = Self.above - pageTop + 14
        let horizonY = Self.above + depth * 0.95
        let perDegree = max(0.5, (horizonY - zenithY) / 90)
        let spread = max(30, Double(w / perDegree) / 2).rounded()
        let source = facingSource
        return NoopSkyWindow(facing: (source.azimuth - source.lead).rounded(), spread: spread,
                             zenith: Double(zenithY / h), horizon: Double(horizonY / h))
    }

    /// The moon when it is up and in view, with how clearly it shows through the cloud.
    private var shownMoon: (moon: DaySky.Moon, point: CGPoint, clear: Double)? {
        let m = moonNow
        let p = window.point(altitude: m.altitude, azimuth: m.azimuth)
        guard m.altitude > -0.5, m.illumination > 0.02, (0.04...0.96).contains(p.x) else { return nil }
        let c = now.layers
        let clear = 1 - 0.75 * min(1, max(c.low, c.mid) * max(c.low, c.mid) + (condition == .fog ? 0.6 : 0))
        guard clear > 0.2 else { return nil }
        return (m, p, clear)
    }

    /// What the cloud pictures are drawn from. The sun is rounded to a degree so they redraw as it moves, not
    /// every second. After dark a risen moon lights them instead, silver, as bright as its phase.
    private var look: NoopSkyLook {
        let s = sun
        let alt = s.altitude.rounded(), az = s.azimuth.rounded()
        var l = NoopSkyLook.sunLight(altitude: alt)
        let win = window
        var source = win.point(altitude: alt, azimuth: az)
        let m = moonNow
        if alt < -6, m.altitude > 0 {
            let fullness = (m.illumination * 20).rounded() / 20
            l.color = Self.mix(0x8E9CBC, 0xDCE2EE, fullness)
            l.lit = 0.2 + 0.6 * fullness * min(1, (m.altitude.rounded() + 5) / 20)
            source = win.point(altitude: m.altitude.rounded(), azimuth: m.azimuth.rounded())
        }
        // Rain clouds are dark: little light gets through a rain deck, its shade turns deep
        // slate and its lit edges grey, more the harder it rains.
        // A snowy day's light is flat and bright: pale clouds, little shading, grey-white edges.
        if condition == .snow {
            let day = 1 - darkness
            l.lit *= 1 - 0.45 * day
            l.shade = Self.mix(l.shade, 0xAEB6C2, 0.55 * day)
            l.color = Self.mix(l.color, 0xEEF1F6, 0.5 * day)
        }
        let w = (wetness * 20).rounded() / 20
        if w > 0 {
            l.lit *= 1 - 0.75 * w
            l.shade = Self.mix(l.shade, 0x1C2129, w)
            l.color = Self.mix(l.color, 0x7A838F, 0.7 * w)
        }
        return NoopSkyLook(clouds: now.layers, sun: source, zenith: win.zenith, horizon: win.horizon,
                           sunColor: l.color, shadeColor: l.shade, lit: l.lit, darkness: dark,
                           windKmh: now.windKmh ?? 8, drift: sin((now.windFrom ?? 270) * .pi / 180),
                           variant: (now.at.timeIntervalSince1970 / 1800).rounded().truncatingRemainder(dividingBy: 97) * 3.7)
    }

    var body: some View {
        ZStack {
            // Still layers draw once; only the middle one moves, and only while `live`.
            ZStack {
                let win = window
                LinearGradient(stops: [.init(color: palette[0], location: win.zenith),
                                       .init(color: palette[1], location: (win.zenith + win.horizon) / 2),
                                       .init(color: palette[2], location: win.horizon)], startPoint: .top, endPoint: .bottom)
                if belt > 0 { twilightBelt }
                if now.hot && !nightLike { heat }
                if light == .blue { blueBand }
                sunGlow
                if rays > 0 { sunRays }
                if darkness > 0 { milkyWay; stars }
                if auroraStrength > 0 { aurora }
                if shownMoon != nil { moon }
                if land != .none, painting.isEmpty { landscape }
            }
            .drawingGroup()

            // Quiet on purpose: there for whoever looks, never pulling the eye from the page.
            // Meteors burn high above the weather: behind the clouds.
            // What falls or flies is drawn off the main thread (`NoopInk`), so Today is not redrawn on every frame
            // (5 Dec 2026: rain on Today cost the page 3x the clear sky's CPU at rest).
            if live, let shower = meteorShower {
                NoopInk(drawing: meteors(shower)).frame(width: size.width, height: size.height)
            }

            // A rainbow stands in the rain, under the quiet cloud that veils it a little. It shows for a few
            // minutes after the reading, then fades, as a real one does when the shower passes.
            if rainbowWeather && !rainbowOver { rainbow.transition(.opacity) }

            if size.width > 1, !DaySky.testOff.contains("clouds") {
                NoopOwnGraph { NoopSkyClouds(look: look, live: live) }
                    .frame(width: size.width, height: size.height)
                    // A rain deck stands out from the sky; a fair-weather cloud stays a veil.
                    // Overcast, the ceiling hides the sky outright.
                    // Around sunset the clouds stand out as dark bands against the glow.
                    .opacity(max(0.55 + 0.3 * wetness, 0.55 + 0.45 * NoopSkyClouds.overcast(now.layers), 0.55 + 0.3 * duskBands))
            }

            // A halo is in the high cloud itself.
            if haloAround != nil { halo }

            // The land stands before the clouds, its far shore a little above the first card.
            if !painting.isEmpty, size.width > 1 {
                let tall = size.width / NoopSkyPainting.aspect
                NoopSkyPainting(scene: painting, light: NoopLandLight(sunAltitude: sun.altitude, condition: condition,
                                                                      overcast: NoopSkyClouds.overcast(now.layers)), width: size.width)
                    .position(x: size.width / 2, y: Self.above + depth - 35 + tall * (0.5 - NoopSkyPainting.shore))
            }

            // Fog holds still: a mist drawn once (11 Dec 2026: three drifting bars read as stripes over the night).
            if condition == .fog, !DaySky.testOff.contains("weather") { mist }

            if [.drizzle, .rain, .downpour, .storm, .snow].contains(condition), !DaySky.testOff.contains("weather") {
                NoopInk(drawing: Falling(now: now, wet: wetness), perSecond: 20, live: live)
                    .frame(width: size.width, height: size.height)
                if condition == .storm && live {
                    // Drawn by the page: it wakes some twenty times a minute.
                    NoopOwnGraph { Flash() }.frame(width: size.width, height: size.height)
                }
            }

            // Drops on the glass in rain, frost from its edges on a freezing day.
            if size.width > 1 {
                if [.drizzle, .rain, .downpour, .storm].contains(condition), !DaySky.testOff.contains("drops") {
                    NoopInk(drawing: NoopGlassDrops(now: now), perSecond: 20, live: live)
                        .frame(width: size.width, height: size.height)
                }
                let frost = NoopGlassFrost.amount(tempC: now.tempC)
                if frost > 0 {
                    // Its top at the screen's top: the sky starts above it.
                    NoopGlassFrost(amount: frost)
                        // By day white frost on a pale sky washes out the header: lighter, so the words still read.
                        .opacity(nightLike ? 1 : 0.65)
                        .frame(width: size.width, height: max(0, size.height - (Self.above - pageTop)))
                        .frame(width: size.width, height: size.height, alignment: .bottom)
                }
            }

            // On a pale sky a faint shade behind the header, so its white words still read.
            if paleTop > 0 {
                LinearGradient(stops: [.init(color: .black.opacity(0.26 * paleTop), location: 0),
                                       .init(color: .black.opacity(0.18 * paleTop), location: window.horizon * 0.55),
                                       .init(color: .clear, location: window.horizon)],
                               startPoint: .top, endPoint: .bottom)
            }

            // The glass itself: a faint haze and a fine grain.
            ZStack {
                Color.white.opacity(nightLike ? 0.015 : 0.035)
                grain
            }
            .drawingGroup()
        }
        .modifier(SkyFinish(fade: skyFade))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Above the sky, its top colour: pulling Today down to sync showed the bare page there.
        .background(alignment: .top) {
            ZStack {
                (palette.first ?? .clear).saturation(0.85)
                Color.white.opacity(nightLike ? 0.015 : 0.035)
            }
            .frame(height: 800)
            .offset(y: -799)
        }
        // One wait for the bow's end, per reading; it ends there, so nothing keeps running.
        .task(id: rainbowWeather ? now.at : nil) {
            let left = now.at.addingTimeInterval(DaySky.rainbowSpan).timeIntervalSinceNow
            noopWithAnimation(.easeIn(duration: 2)) { rainbowOver = left <= 0 }
            guard rainbowWeather, left > 0 else { return }
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return }
            noopWithAnimation(.easeOut(duration: 3)) { rainbowOver = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        // On screen while the page has not covered most of the sky; read as a yes or no, so scrolling only
        // tells the sky when that changes.
        .onGeometryChange(for: Bool.self) { [pageTop, depth, holds] proxy in
            holds || (pageTop - Self.above) - proxy.frame(in: .global).minY < depth * 0.9
        } action: { inView = $0 }
        // On scroll the sky drifts up at half the page's speed and thins as the page covers it, into the glow
        // behind it that already wears its colour; pulled down, it stays put so no band opens above it. Read
        // from the sky's own place on screen, so scrolling never redraws Today.
        // On a split window it holds still: the orb's side stays in view while the cards scroll, and a sky
        // drifting up and thinning behind it read as a band moving and the blue dimming (Duo, 17 Dec 2026).
        .visualEffect { [pageTop, depth, holds] content, proxy in
            let rest = pageTop - Self.above
            let scrolled = rest - proxy.frame(in: .global).minY
            return content
                .offset(y: scrolled < 0 || holds ? scrolled : scrolled * 0.5)
                .opacity(scrolled <= 0 || holds ? 1 : max(0, 1 - Double(scrolled / max(200, depth * 1.1))))
        }
        .accessibilityHidden(true)
    }

    /// The fade into the page, by the page's own depth.
    private var skyFade: [Gradient.Stop] {
        let h = max(size.height, 1)
        func at(_ y: CGFloat) -> CGFloat { min(1, max(0, (Self.above + y) / h)) }
        // A background stays whole down to the first card and thins behind it.
        if !painting.isEmpty {
            return [.init(color: .black, location: 0), .init(color: .black, location: at(depth * 0.9)),
                    .init(color: .black.opacity(0.75), location: at(depth + 20)),
                    .init(color: .black.opacity(0.22), location: at(depth + 130)),
                    .init(color: .clear, location: at(depth + 280))]
        }
        // A long, eased fall-off that runs on past the first card, so the sky thins into the page instead of
        // ending under it.
        return [.init(color: .black, location: 0), .init(color: .black, location: at(depth * 0.45)),
                .init(color: .black.opacity(0.82), location: at(depth * 0.72)),
                .init(color: .black.opacity(0.5), location: at(depth * 0.98)),
                .init(color: .black.opacity(0.22), location: at(depth + 110)),
                .init(color: .black.opacity(0.07), location: at(depth + 200)),
                .init(color: .clear, location: at(depth + 280))]
    }

    // MARK: Palette

    /// The sky's middle colour, muted as the sky is: the shell's glow behind Today takes it while the sky is
    /// on, so scrolling past the sky shows the same weather, not the page's usual blue.
    static func glow(_ now: DaySky.Now) -> Color {
        NoopWeatherSky(now: now, light: now.light(), land: .none).palette[1]
    }

    /// Top, middle and horizon of a clear sky, from the sun's real height: night, blue hour, the low gold
    /// (rose at dawn), the soft mid-height light, and the high blue of the middle of the day.
    private var clearSky: [UInt32] {
        let a = sun.altitude
        let low = sun.azimuth < 180 ? Self.lightSky(.dawn) : Self.lightSky(.golden)
        let mid = sun.azimuth < 180 ? Self.lightSky(.morning) : Self.lightSky(.evening)
        // Before sunrise the glow is cooler: pink-gold over a lavender top, where dusk is orange under slate.
        let dawnSide = sun.azimuth < 180
        let twilight7: [UInt32] = dawnSide ? [0x1E2450, 0x564C78, 0x946C84] : [0x172248, 0x5A4A6A, 0xA06A58]
        let twilight35: [UInt32] = dawnSide ? [0x2C3264, 0x946A88, 0xD8967C] : [0x252A52, 0xB0705A, 0xD88A4E]
        // After sunset the sun's side keeps its glow (from a photo with the sun 4° down: an orange
        // horizon under a peach band and a slate top): orange until about 4° down, mauve by 7°, blue hour from 10°.
        let stops: [(Double, [UInt32])] = [(-18, Self.lightSky(.night)), (-10, Self.lightSky(.blue)),
                                           (-7, twilight7), (-3.5, twilight35),
                                           (1, low), (12, mid), (35, Self.lightSky(.noon))]
        guard a > stops[0].0 else { return stops[0].1 }
        for (lo, hi) in zip(stops, stops.dropFirst()) where a <= hi.0 {
            let f = (a - lo.0) / (hi.0 - lo.0)
            return (0..<3).map { Self.mix(lo.1[$0], hi.1[$0], f) }
        }
        return stops[stops.count - 1].1
    }

    static func lightSky(_ light: DaySky.Light) -> [UInt32] {
        switch light {
        case .dawn: [0x2B3A63, 0x76688A, 0xC98A6C]
        case .morning: [0x2E4A6E, 0x5D6F86, 0x8A7466]
        case .noon: [0x24548F, 0x41709F, 0x5F86A8]
        case .evening: [0x22264A, 0x4D3C5C, 0x86574A]
        case .golden: [0x262650, 0x75475C, 0xC27548]
        case .blue: [0x101C44, 0x1E3063, 0x34477A]
        case .night: [0x070A18, 0x0E1430, 0x182241]
        }
    }

    /// The same sky under full cloud.
    private var greySky: [UInt32] {
        switch light {
        case .night, .blue: [0x0D1019, 0x161B28, 0x202634]
        case .dawn, .evening, .golden: [0x2B2C3C, 0x46424F, 0x655652]
        default: [0x3E4E63, 0x5A6A7E, 0x76848F]
        }
    }

    /// How much cloud greys the sky, and how much rain darkens it.
    private var cover: Double {
        switch condition {
        case .clear: 0
        case .partly: 0.3
        case .cloudy, .snow: 0.78
        case .drizzle: 0.82
        case .fog: 0.85
        case .rain: 0.9
        case .downpour, .storm: 1
        }
    }

    /// How dark the rain clouds are, 0...1: by the kind of weather, nudged by the rain measured now.
    private var wetness: Double {
        let base: Double
        switch condition {
        case .drizzle: base = 0.3
        case .rain: base = 0.55
        case .downpour: base = 0.75
        case .storm: base = 0.9
        default: return 0
        }
        guard let perHour = now.rainPerHour, perHour > 0 else { return base }
        return min(1, max(0.2, base + 0.3 * (pow(min(1, perHour / 8), 0.6) - 0.5)))
    }

    private var dark: Double {
        let base: Double
        switch condition {
        case .drizzle: base = 0.1
        case .rain: base = 0.2
        case .downpour: base = 0.35
        case .storm: base = 0.5
        default: return 0
        }
        // Heavy rain is near charcoal even at noon: from 2 mm an hour the sky darkens
        // further, a quarter more by 8 mm.
        guard condition != .drizzle, let perHour = now.rainPerHour, perHour > 2 else { return base }
        return min(0.8, base + 0.25 * min(1, (perHour - 2) / 6))
    }

    private var palette: [Color] { paletteHex.map { Color(hex: $0) } }

    private var paletteHex: [UInt32] {
        var p = basePalette
        // Around sunrise and sunset the warm horizon cools away from the sun; `twilightBelt` puts the warmth
        // back under the sun.
        let b = belt
        if b > 0 { p[2] = Self.mix(p[2], p[1], 0.5 * b) }
        return p
    }

    /// Top, middle and horizon before the twilight belt is taken out of the horizon.
    private var basePalette: [UInt32] {
        let moonlit = moonlight
        return (0..<3).map { i in
            var c = Self.mix(clearSky[i], greySky[i], cover)
            // A bright moon high in a clear night turns the black a deep blue: the day's sky, very dim.
            if moonlit > 0 { c = Self.mix(c, [0x16264E, 0x1E3260, 0x2A3E6C][i], 0.3 * moonlit) }
            if dark > 0 { c = Self.mix(c, 0x0A0C0B, dark) }
            if !nightLike && condition == .fog { c = Self.mix(c, 0x8A9096, 0.35) }
            if !nightLike && condition == .snow { c = Self.mix(c, 0x9AA6B6, 0.3) }
            return c
        }
    }

    /// 0...1: how much the low sun gathers the horizon's warm colour under itself, fullest from about 4° below
    /// the horizon to 3° above it, gone by 9° either way; cloud spreads the light evenly again.
    private var belt: Double {
        let a = sun.altitude
        return min(1, max(0, min((a + 9) / 5, (9 - a) / 6))) * (1 - cover)
    }

    /// 0...1: how pale the sky behind the header is. A snowy or misty day's light cloud washes white words out;
    /// a pale clear sky too.
    private var paleTop: Double {
        if !nightLike && (condition == .snow || condition == .fog) { return 1 }
        let c = paletteHex[0]
        let lum = (0.299 * Double((c >> 16) & 0xFF) + 0.587 * Double((c >> 8) & 0xFF) + 0.114 * Double(c & 0xFF)) / 255
        return min(1, max(0, (lum - 0.38) / 0.2))
    }

    /// The horizon colour, which the land takes its tones from.
    private var horizon: UInt32 {
        var c = Self.mix(clearSky[2], greySky[2], cover)
        if dark > 0 { c = Self.mix(c, 0x0A0C0B, dark) }
        return c
    }

    static func mix(_ a: UInt32, _ b: UInt32, _ f: Double) -> UInt32 {
        func ch(_ v: UInt32, _ s: UInt32) -> Double { Double((v >> s) & 0xFF) }
        func m(_ s: UInt32) -> UInt32 { UInt32((ch(a, s) + (ch(b, s) - ch(a, s)) * f).rounded()) << s }
        return m(16) | m(8) | m(0)
    }

    // MARK: Light

    /// Where the sun stands in the picture, from its real height and bearing.
    private var sunAt: (x: CGFloat, y: CGFloat) {
        let p = window.point(altitude: sun.altitude, azimuth: sun.azimuth)
        return (p.x, p.y)
    }

    /// The sun as a glow through the glass, never a disc; brighter on a clear day, wider when it is low.
    @ViewBuilder private var sunGlow: some View {
        if sun.altitude > -1 && [.clear, .partly, .cloudy].contains(condition) {
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let strength = condition == .clear ? 1 : condition == .partly ? 0.75 : 0.35
                let low = light == .dawn || light == .golden
                let radius = w * (low ? 0.55 : 0.42)
                RadialGradient(stops: [.init(color: Color.white.opacity(0.5 * strength), location: 0),
                                       .init(color: sunTint.opacity(0.42 * strength), location: 0.25),
                                       .init(color: sunTint.opacity(0), location: 1)],
                               center: .center, startRadius: 0, endRadius: radius)
                    .frame(width: radius * 2, height: radius * 2)
                    .position(x: w * sunAt.x, y: h * sunAt.y)
            }
        }
    }

    private var sunTint: Color {
        switch light {
        case .dawn: Color(hex: 0xFFB08F)
        case .morning: Color(hex: 0xFFC98A)
        case .evening: Color(hex: 0xFF9466)
        case .golden: Color(hex: 0xFF8A4C)
        default: Color(hex: 0xCFE8FF)
        }
    }

    /// Blue hour: the last light along the horizon after the sun has gone.
    /// Rays of light: a low sun breaking through broken cloud, its beams fanning out from behind it. 0 when
    /// the sun is high, under the horizon, out of view, or the sky is clear or closed.
    private var rays: Double {
        let alt = sun.altitude
        guard (-1...12).contains(alt), ![.fog, .downpour, .storm, .snow].contains(condition) else { return 0 }
        let p = window.point(altitude: alt, azimuth: sun.azimuth)
        guard (0.05...0.95).contains(p.x) else { return 0 }
        let c = now.layers, broken = max(c.low, c.mid)
        guard (0.3...0.88).contains(broken), NoopSkyClouds.overcast(c) < 0.5 else { return 0 }
        let low = alt < 4 ? (alt + 1) / 5 : 1 - (alt - 4) / 8
        return max(0, low) * (1 - abs(broken - 0.6) / 0.35)
    }

    private var sunRays: some View {
        let p = window.point(altitude: sun.altitude, azimuth: sun.azimuth)
        let tint = Color(hex: NoopSkyLook.sunLight(altitude: sun.altitude.rounded()).color)
        let strength = rays
        return Canvas { context, size in
            let o = CGPoint(x: p.x * size.width, y: p.y * size.height)
            let reach = size.height * 1.1
            var soft = context
            soft.addFilter(.blur(radius: 6))
            for k in 0..<9 {
                let fk = Self.unit(Double(k) * 3.7 + 1.3)
                // Up and out from the low sun, over the sky above it.
                let angle = (200 + 140 * Double(k) / 8 + (fk - 0.5) * 9) * .pi / 180
                let spread = (1.4 + 2.6 * fk) * .pi / 180
                var wedge = Path()
                wedge.move(to: o)
                wedge.addLine(to: CGPoint(x: o.x + cos(angle - spread) * reach, y: o.y + sin(angle - spread) * reach))
                wedge.addLine(to: CGPoint(x: o.x + cos(angle + spread) * reach, y: o.y + sin(angle + spread) * reach))
                wedge.closeSubpath()
                soft.fill(wedge, with: .radialGradient(Gradient(colors: [tint.opacity((0.09 + 0.08 * fk) * strength), .clear]),
                                                       center: o, startRadius: 0, endRadius: reach))
            }
        }
        .allowsHitTesting(false)
    }

    private var blueBand: some View {
        let y = window.horizon
        return LinearGradient(stops: [.init(color: .clear, location: y - 0.22), .init(color: Color(hex: 0x8A6A9A).opacity(0.35), location: y - 0.05),
                                      .init(color: .clear, location: y + 0.08)], startPoint: .top, endPoint: .bottom)
    }

    /// The twilight belt: around sunrise and sunset the orange along the horizon is brightest under the sun
    /// and fades to the cooler sky away from it, as photographs of a clear dusk show. A flat ellipse on the
    /// horizon centred under the sun, in the horizon's own warm colour.
    private var twilightBelt: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let win = window, b = belt
            let x = win.point(altitude: 0, azimuth: sun.azimuth).x
            let warm = Color(hex: Self.mix(basePalette[2], NoopSkyLook.sunLight(altitude: sun.altitude.rounded()).color, 0.12))
            let rx = w * 0.9, ry = CGFloat(win.horizon - win.zenith) * h * 0.45
            EllipticalGradient(stops: [.init(color: warm.opacity(0.95 * b), location: 0),
                                       .init(color: warm.opacity(0.6 * b), location: 0.4),
                                       .init(color: warm.opacity(0), location: 1)])
                .frame(width: rx * 2, height: ry * 2)
                .position(x: w * x, y: h * win.horizon)
        }
    }

    /// A hot day: warm haze rising off the horizon.
    private var heat: some View {
        let y = window.horizon
        return LinearGradient(stops: [.init(color: .clear, location: y - 0.3), .init(color: Color(hex: 0xFF9A5A).opacity(0.14), location: y - 0.04),
                                      .init(color: .clear, location: y + 0.12)], startPoint: .top, endPoint: .bottom)
    }

    /// The real moon in its real phase, lit from the sun's side, small and in focus: the one sharp thing in
    /// the sky, as the moon is through a window. By day it shows pale; behind cloud it dims.
    private var moon: some View {
        GeometryReader { geo in
            if let shown = shownMoon {
                let w = geo.size.width, h = geo.size.height
                let m = shown.moon
                let at = CGPoint(x: w * shown.point.x, y: h * shown.point.y)
                // The sun through the same window, so the lit side faces where the sun really is.
                let sp = window.point(altitude: sun.altitude, azimuth: sun.azimuth)
                let toSun = CGPoint(x: w * sp.x - at.x, y: h * sp.y - at.y)
                let day = min(1, max(0, (sun.altitude + 2) / 6))
                Rectangle().fill(.black)
                    .frame(width: 120, height: 120)
                    .colorEffect(ShaderLibrary.noopSkyMoon(
                        .float2(CGSize(width: 120, height: 120)), .float(12),
                        .float2(toSun), .float(Float(m.elongation * .pi / 180)),
                        .float(Float(shown.clear)), .float(Float(day)), .color(Color(hex: 0xEDE9DE))))
                    // In the earth's shadow the moon and its glow dim.
                    .opacity(shown.clear * (day > 0.5 ? 0.8 : 1) * (1 - 0.5 * pow(DaySky.eclipseShadow(at: Date()), 2)))
                    .position(at)
                // A lunar eclipse on its real nights: the earth's shadow crosses the disc and turns it copper.
                let shadow = DaySky.eclipseShadow(at: Date())
                if shadow > 0.01, day < 0.5 {
                    let r: CGFloat = 12, big: CGFloat = 31
                    let d = (big + r) - 2 * r * CGFloat(shadow)
                    Circle().fill(Color(hex: 0x8A3A1C).opacity(0.55 + 0.25 * shadow))
                        .frame(width: r * 2, height: r * 2)
                        .mask(Circle().frame(width: big * 2, height: big * 2).offset(x: -d, y: d * 0.25))
                        .blendMode(.multiply)
                        .opacity(shown.clear)
                        .position(at)
                }
            }
        }
    }

    // MARK: Stars

    /// How dark the sky is for stars: none until the sun is 4° down, all of them by 14°.
    private var darkness: Double { min(1, max(0, (-sun.altitude - 4) / 10)) }

    /// How much of the starlight gets through the cloud.
    private var starClear: Double {
        let c = now.layers
        // Fog hides most of them, as it dims the moon.
        return (1 - 0.92 * max(c.low, c.mid)) * (1 - 0.4 * c.high) * (condition == .fog ? 0.4 : 1)
    }

    /// The full moon's light, 0 when the moon is down or new.
    private var moonBright: Double { moonNow.altitude > 0 ? moonNow.illumination : 0 }

    /// 0...1: how much moonlight fills the night sky: the moon's phase, how high it stands (full from 20° up),
    /// how dark the night is and how little cloud is in the way.
    private var moonlight: Double {
        let m = moonNow
        guard darkness > 0, m.altitude > 0 else { return 0 }
        return m.illumination * min(1, m.altitude / 20) * darkness * (1 - cover)
    }

    private var place: (lat: Double, lon: Double) { (now.lat ?? 37.98, now.lon ?? 23.73) }

    private struct SkyStar {
        let point: CGPoint
        let radius: CGFloat
        let alpha: Double
        let color: UInt32
        let bright: Bool
    }

    /// The real stars up now, as bright as the sky lets them be: a city sky shows down to about magnitude
    /// 4.5, twilight and a bright moon far fewer, and cloud hides them. Low stars dim in the haze.
    private var skyStars: [SkyStar] {
        let dark = darkness, clear = starClear
        guard dark > 0, clear > 0.05 else { return [] }
        let limit = 4.5 - 1.6 * moonBright - 2.6 * (1 - dark)
        let date = Date(), at = place, win = window
        // The moon's glare hides the faint stars round it: within about 5° and back to full by 25°.
        let moon = moonNow, glare = moonBright
        let rad = Double.pi / 180
        return DaySkyStars.all.compactMap { s in
            guard s.mag < limit + 0.5 else { return nil }
            let h = DaySky.horizontal(ra: s.ra, dec: s.dec, at: date, lat: at.lat, lon: at.lon)
            guard h.altitude > 1 else { return nil }
            let p = win.point(altitude: h.altitude, azimuth: h.azimuth)
            guard (-0.02...1.02).contains(p.x) else { return nil }
            let fade = min(1, limit - s.mag + 0.5)
            let haze = 0.35 + 0.65 * min(1, h.altitude / 15)
            var alpha = min(1, max(0.12, 0.95 - 0.13 * s.mag)) * fade * clear * dark * haze
            if glare > 0 {
                let cosD = sin(h.altitude * rad) * sin(moon.altitude * rad)
                    + cos(h.altitude * rad) * cos(moon.altitude * rad) * cos((h.azimuth - moon.azimuth) * rad)
                let d = acos(max(-1, min(1, cosD))) / rad
                let x = min(1, max(0, (d - 5) / 20))
                // The brightest stars hold out nearer the moon.
                alpha *= 1 - glare * (1 - x * x * (3 - 2 * x)) * min(1, max(0.3, (s.mag + 1) / 3))
                guard alpha > 0.01 else { return nil }
            }
            let color: UInt32 = s.bv < 0 ? 0xC4D6FF : s.bv < 0.4 ? 0xF0F3FF : s.bv < 0.9 ? 0xFFF2DC : s.bv < 1.3 ? 0xFFDDB0 : 0xFFC690
            return SkyStar(point: p, radius: CGFloat(max(0.45, 1.6 - 0.28 * s.mag)), alpha: alpha, color: color,
                           bright: s.mag < 1.3)
        }
    }

    /// The real stars, each in its place and colour; the brightest with a little glow.
    private var stars: some View {
        let all = skyStars
        return Canvas { context, size in
            for s in all {
                let c = CGPoint(x: s.point.x * size.width, y: s.point.y * size.height)
                if s.bright {
                    let g = s.radius * 4
                    context.fill(Path(ellipseIn: CGRect(x: c.x - g, y: c.y - g, width: g * 2, height: g * 2)),
                                 with: .radialGradient(Gradient(colors: [Color(hex: s.color).opacity(s.alpha * 0.25), .clear]),
                                                       center: c, startRadius: 0, endRadius: g))
                }
                context.fill(Path(ellipseIn: CGRect(x: c.x - s.radius, y: c.y - s.radius, width: s.radius * 2, height: s.radius * 2)),
                             with: .color(Color(hex: s.color).opacity(s.alpha)))
            }
        }
    }

    /// The Milky Way: a faint band along the galaxy's plane, brightest toward its centre in Sagittarius. Only
    /// on a dark night without a bright moon or much cloud, and faint even then, as over a city.
    @ViewBuilder private var milkyWay: some View {
        let clear = starClear
        if darkness > 0.85, moonBright < 0.3, clear > 0.6 {
            let date = Date(), at = place, win = window
            let strength = (darkness - 0.85) / 0.15 * clear * (1 - moonBright / 0.3)
            let points: [(CGPoint, Double)] = stride(from: 0.0, to: 360, by: 2).flatMap { l -> [(CGPoint, Double)] in
                let core = pow((1 + cos(l * .pi / 180)) / 2, 2)
                return [-4.0, 0, 4.0].compactMap { b in
                    let e = DaySky.equatorial(galacticL: l, b: b)
                    let h = DaySky.horizontal(ra: e.ra, dec: e.dec, at: date, lat: at.lat, lon: at.lon)
                    guard h.altitude > 0 else { return nil }
                    let haze = min(1, h.altitude / 25)
                    return (win.point(altitude: h.altitude, azimuth: h.azimuth), (0.4 + 0.6 * core) * (b == 0 ? 1 : 0.6) * haze)
                }
            }
            Canvas { context, size in
                context.addFilter(.blur(radius: 9))
                for (p, w) in points {
                    let c = CGPoint(x: p.x * size.width, y: p.y * size.height)
                    let r: CGFloat = 9 + 7 * w
                    context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                 with: .color(Color(hex: 0xC9D2EE).opacity(0.05 * w * strength)))
                }
            }
        }
    }

    /// A meteor shower peaking tonight, when its radiant is up and the sky is dark and clear enough to see one.
    private var meteorShower: DaySky.Shower? {
        guard darkness > 0.7, starClear > 0.4, let s = DaySky.shower(on: Date()) else { return nil }
        let h = DaySky.horizontal(ra: s.ra, dec: s.dec, at: Date(), lat: place.lat, lon: place.lon)
        return h.altitude > 0 ? s : nil
    }

    /// Meteors while the sky is live: a short bright streak now and then, each flying straight away from the
    /// shower's radiant, more often the stronger the shower.
    private func meteors(_ shower: DaySky.Shower) -> Meteors {
        let h = DaySky.horizontal(ra: shower.ra, dec: shower.dec, at: Date(), lat: place.lat, lon: place.lon)
        return Meteors(radiant: window.point(altitude: h.altitude, azimuth: h.azimuth), zenith: window.zenith, horizon: window.horizon,
                       every: max(5, 900 / shower.rate), fade: starClear * (1 - 0.5 * moonBright))
    }

    private struct Meteors: NoopInkDrawing {
        /// 0...1 of the picture, as overhead and the horizon.
        let radiant: CGPoint
        let zenith, horizon: Double
        /// Seconds from one to the next.
        let every: Double
        let fade: Double

        func draw(_ pen: inout NoopInkPen, size: CGSize, time t: Double, reveal: Double) {
            let k = floor(t / every)
            let age = t - k * every
            guard age < 0.7 else { return }
            func rnd(_ i: Double) -> Double { let x = sin(k * 12.9898 + i * 78.233) * 43_758.5453; return x - floor(x) }
            // Where it starts: somewhere in the open sky, then away from the radiant.
            let start = CGPoint(x: (0.1 + 0.8 * rnd(1)) * size.width,
                                y: (zenith + (horizon - zenith) * (0.1 + 0.5 * rnd(2))) * size.height)
            let r = CGPoint(x: radiant.x * size.width, y: radiant.y * size.height)
            var dir = CGPoint(x: start.x - r.x, y: start.y - r.y)
            let len = max(1, hypot(dir.x, dir.y))
            dir = CGPoint(x: dir.x / len, y: dir.y / len)
            let travel = CGFloat(age / 0.7) * (60 + 50 * rnd(3))
            let head = CGPoint(x: start.x + dir.x * travel, y: start.y + dir.y * travel)
            let tail = CGPoint(x: head.x - dir.x * min(travel, 34), y: head.y - dir.y * min(travel, 34))
            pen.streak(from: tail, to: head, width: 1.2, NoopInkPen.white(0), NoopInkPen.white(sin(age / 0.7 * .pi) * 0.85 * fade), round: false)
        }
    }

    // MARK: Rare moments

    /// Weather a rainbow can stand in: a shower with the sun behind the wearer and the sky open toward it
    /// (`DaySky.rainbowWeather`).
    private var rainbowWeather: Bool {
        DaySky.rainbowWeather(condition: condition, sunAltitude: sun.altitude, clouds: now.layers, tempC: now.tempC,
                              precipMm: now.precipMm, showersMm: now.showersMm)
    }

    /// What a 22° halo rings, when thin high cloud (cirrostratus) veils it and no thicker cloud is below
    /// (`DaySky.haloWeather`): the sun by day, a moon at least 70% lit by night. `sun` says which, for the sun dogs.
    private var haloAround: (altitude: Double, azimuth: Double, strength: Double, sun: Bool)? {
        guard DaySky.haloWeather(condition: condition, clouds: now.layers) || Self.forcedHalo else { return nil }
        if sun.altitude > 3 { return (sun.altitude, sun.azimuth, 1, true) }
        let m = moonNow
        if sun.altitude < -6, m.altitude > 3, m.illumination >= DaySky.haloMoonLit {
            return (m.altitude, m.azimuth, m.illumination * 0.8, false)
        }
        return nil
    }

    /// How strongly an aurora shows, 0...1: none unless the night is dark, the sky open, and the Kp index puts
    /// this place inside the aurora's reach.
    private var auroraStrength: Double {
        guard darkness > 0.5, starClear > 0.3, let kp = DaySky.kp else { return 0 }
        let reach = DaySky.auroraReach(kp: kp, lat: place.lat, lon: place.lon)
        return min(1, max(0, (reach + 1) / 10))
    }

    /// Points per degree of sky in the picture.
    private var perDegree: CGFloat { CGFloat(window.horizon - window.zenith) * size.height / 90 }

    /// The rainbow as a photograph catches it: one large leg rising from the horizon on the right and arching
    /// over, fading out before the top. It stands round the point opposite the sun, below the horizon as the
    /// sun is above it; the bow is framed off-centre so its leg, not its middle, fills the sky.
    private var rainbow: some View {
        let win = window
        let anti = win.point(altitude: -sun.altitude, azimuth: (sun.azimuth + 180).truncatingRemainder(dividingBy: 360))
        let radius = max(42 * perDegree, size.width * 0.8)
        let center = CGPoint(x: size.width * 0.12, y: anti.y * size.height)
        return Rectangle().fill(.black)
            .colorEffect(ShaderLibrary.noopSkyRainbow(.float2(center), .float(Float(radius)), .float(1),
                                                      .float(Float(win.horizon * size.height)), .float(1)))
            .allowsHitTesting(false)
    }

    /// `--noop-halo`, Debug only: the halo in any weather, for pictures. A full moon needs `--noop-sky clear-night-fullmoon`.
    #if DEBUG
    private static let forcedHalo = CommandLine.arguments.contains("--noop-halo")
    #else
    private static let forcedHalo = false
    #endif

    /// The 22° halo through ice-crystal cloud, as the eye sees it: a thin, faint, true circle round the sun or moon,
    /// a slight red inner edge running out to a whiter outside that fades away, the sky a touch darker inside the
    /// ring, the whole ring thinning out toward the horizon. Round a low sun, and only the sun, the two sun dogs sit
    /// on it either side, red toward the sun with a white tail pointing away. Drawn in the picture's own space, so
    /// the window's squeezed sides cannot flatten it. Half as strong as before (a real halo
    /// is easy to miss).
    private var halo: some View {
        let h = haloAround ?? (0, 0, 0, false)
        let d = perDegree
        let at = window.point(altitude: h.altitude, azimuth: h.azimuth)
        let horizonY = window.horizon * size.height
        // Sun dogs stand at the source's height, a little more than 22° out as it climbs.
        let dogsOut = h.sun && h.altitude < 45 ? 1 / cos(h.altitude * .pi / 180) : 0
        return Canvas { context, size in
            let c = CGPoint(x: at.x * size.width, y: at.y * size.height)
            let r = 22 * d
            func circle(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2))
            }
            // Full above, gone at the horizon: the ice veil thins toward the ground and the ring with it.
            var ring = context
            ring.clipToLayer { layer in
                let top = c.y - r * 1.2
                layer.fill(Path(CGRect(x: 0, y: top, width: size.width, height: max(1, horizonY - top))),
                           with: .linearGradient(Gradient(stops: [.init(color: .white, location: 0),
                                                                  .init(color: .white, location: 0.55),
                                                                  .init(color: .clear, location: 1)]),
                                                 startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: horizonY)))
            }
            // The sky inside the ring is a touch darker: the crystals send no light there.
            var inside = ring
            inside.addFilter(.blur(radius: d * 1.2))
            inside.fill(circle(r - d * 0.4), with: .color(.black.opacity(0.05 * h.strength)))
            var soft = ring
            soft.addFilter(.blur(radius: d * 0.9))
            soft.stroke(circle(r + d * 0.9), with: .color(Color(hex: 0xEEF2FF).opacity(0.08 * h.strength)), lineWidth: d * 1.4)
            var crisp = ring
            crisp.addFilter(.blur(radius: d * 0.3))
            crisp.stroke(circle(r + d * 0.3), with: .color(Color(hex: 0xFFE7B8).opacity(0.06 * h.strength)), lineWidth: d * 0.4)
            crisp.stroke(circle(r), with: .color(Color(hex: 0xFF8466).opacity(0.08 * h.strength)), lineWidth: d * 0.3)
            guard dogsOut > 0 else { return }
            for side in [-1.0, 1.0] {
                let dog = CGPoint(x: c.x + CGFloat(side * dogsOut) * r, y: c.y)
                guard (-0.05 * size.width...1.05 * size.width).contains(dog.x), dog.y < horizonY else { continue }
                var glow = context
                glow.addFilter(.blur(radius: d * 0.6))
                // The white tail, away from the source.
                let tail = CGRect(x: side > 0 ? dog.x : dog.x - d * 9, y: dog.y - d * 0.5, width: d * 9, height: d)
                glow.fill(Path(roundedRect: tail, cornerRadius: d * 0.5),
                          with: .linearGradient(Gradient(colors: side > 0 ? [.white.opacity(0.1 * h.strength), .clear]
                                                                          : [.clear, .white.opacity(0.1 * h.strength)]),
                                                startPoint: CGPoint(x: tail.minX, y: dog.y), endPoint: CGPoint(x: tail.maxX, y: dog.y)))
                // The bright spot, red on its inner side, gold, then white.
                for (k, col) in [(0.0, Color(hex: 0xFF6A4A)), (0.6, Color(hex: 0xFFD27A)), (1.2, Color.white)] {
                    let x = dog.x + CGFloat(side * k) * d * 0.6
                    glow.fill(Path(ellipseIn: CGRect(x: x - d * 0.9, y: dog.y - d * 1.3, width: d * 1.8, height: d * 2.6)),
                              with: .color(col.opacity(0.14 * h.strength)))
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// The aurora's curtains along the poleward horizon, drawn once by the shader.
    private var aurora: some View {
        let win = window
        return Rectangle().fill(.black)
            .colorEffect(ShaderLibrary.noopSkyAurora(.float2(size), .float(Float(win.horizon)), .float(Float(win.zenith)),
                                                     .float(Float(auroraStrength)),
                                                     .float(Float((now.at.timeIntervalSince1970 / 3600).rounded().truncatingRemainder(dividingBy: 50)))))
            .opacity(starClear)
    }

    // MARK: Land

    /// The land under the sky: far ridges paler and nearer ones darker, as air makes distance.
    private var landscape: some View {
        Canvas { context, size in
            let w = size.width, base = size.height * window.horizon
            let tone = { (f: Double) in Color(hex: Self.mix(horizon, 0x0A0C0B, f)) }
            func fill(_ path: Path, _ f: Double) {
                context.fill(path, with: .linearGradient(Gradient(colors: [tone(f), tone(min(1, f + 0.2))]),
                                                         startPoint: CGPoint(x: 0, y: base - 60), endPoint: CGPoint(x: 0, y: size.height)))
            }
            /// A ridge whose height at x is `height(x)` above `y`, filled to the bottom.
            func ridge(_ y: CGFloat, _ height: (CGFloat) -> CGFloat) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for x in stride(from: CGFloat(0), through: w, by: 4) { p.addLine(to: CGPoint(x: x, y: y - height(x))) }
                p.addLine(to: CGPoint(x: w, y: size.height))
                p.closeSubpath()
                return p
            }
            func wave(_ x: CGFloat, _ k: CGFloat, _ phase: CGFloat) -> CGFloat { sin(x / w * .pi * 2 * k + phase) }
            var seed: UInt64 = 0x6A09E667F3BCC909
            func next() -> CGFloat {
                seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
                return CGFloat(seed % 10_000) / 10_000
            }

            switch land {
            case .mountains:
                fill(ridge(base - 6) { x in 34 + 26 * (1 - abs(wave(x, 1.6, 0.4))) + 10 * wave(x, 5, 1) }, 0.3)
                fill(ridge(base + 12) { x in 22 + 30 * (1 - abs(wave(x, 1.1, 2))) + 6 * wave(x, 7, 2) }, 0.55)
                fill(ridge(base + 34) { x in 10 + 18 * (1 - abs(wave(x, 0.8, 4))) + 4 * wave(x, 9, 3) }, 0.8)
            case .hills:
                fill(ridge(base) { x in 18 + 12 * wave(x, 1.3, 0.8) + 5 * wave(x, 3, 2) }, 0.35)
                fill(ridge(base + 20) { x in 14 + 14 * wave(x, 0.9, 2.4) }, 0.6)
                fill(ridge(base + 40) { x in 8 + 10 * wave(x, 0.7, 4.1) }, 0.82)
            case .sea:
                // A low headland far off, the horizon, then water catching the light under the sun or moon.
                fill(ridge(base) { x in max(0, 16 * (1 - x / (w * 0.35))) + 3 * wave(x, 6, 1) * max(0, 1 - x / (w * 0.35)) }, 0.35)
                fill(Path(CGRect(x: 0, y: base, width: w, height: size.height - base)), 0.5)
                let glintX = nightLike ? w * (shownMoon?.point.x ?? 0.86) : w * sunAt.x
                let glint = nightLike ? Color(hex: 0xE9E6DC) : Color.white
                let bright = nightLike ? (shownMoon.map { 0.45 * $0.moon.illumination } ?? 0) : (condition == .clear ? 0.5 : condition == .partly ? 0.35 : 0.12)
                for row in 0..<22 {
                    let y = base + 3 + CGFloat(row) * 4.5
                    let spread = 10 + CGFloat(row) * 4
                    let len = 6 + next() * 14
                    let x = glintX + (next() - 0.5) * spread * 2
                    context.fill(Path(CGRect(x: x - len / 2, y: y, width: len, height: 1)),
                                 with: .color(glint.opacity(bright * (1 - Double(row) / 24))))
                    // Faint swell lines across the water.
                    context.fill(Path(CGRect(x: next() * w, y: y + 2, width: 20 + next() * 50, height: 0.6)),
                                 with: .color(.white.opacity(0.04)))
                }
            case .city:
                fill(ridge(base + 4) { x in 8 + 6 * wave(x, 1, 1) }, 0.35)
                for layer in 0..<2 {
                    var x: CGFloat = -10
                    let f = layer == 0 ? 0.45 : 0.78
                    let floor = base + (layer == 0 ? 6 : 26)
                    while x < w {
                        let bw = 14 + next() * 26
                        let bh = (layer == 0 ? 16 : 10) + next() * (layer == 0 ? 40 : 34)
                        fill(Path(CGRect(x: x, y: floor - bh, width: bw, height: size.height - floor + bh)), f)
                        if next() > 0.82 {
                            fill(Path(CGRect(x: x + bw / 2 - 0.75, y: floor - bh - 10, width: 1.5, height: 10)), f)
                        }
                        // Lit windows after dark and as it falls.
                        if layer == 1 && (nightLike || light == .golden) {
                            var wy = floor - bh + 4
                            while wy < floor + 20 {
                                var wx = x + 3
                                while wx < x + bw - 3 {
                                    if next() > 0.72 {
                                        context.fill(Path(CGRect(x: wx, y: wy, width: 1.6, height: 2)),
                                                     with: .color(Color(hex: 0xFFD59A).opacity(0.35 + Double(next()) * 0.3)))
                                    }
                                    wx += 4
                                }
                                wy += 5
                            }
                        }
                        x += bw + 1 + next() * 3
                    }
                }
            case .forest:
                fill(ridge(base - 2) { x in 20 + 12 * wave(x, 1.2, 1.5) }, 0.35)
                for layer in 0..<2 {
                    let f = layer == 0 ? 0.58 : 0.85
                    let floor = base + (layer == 0 ? 16 : 38)
                    var trees = Path()
                    var x: CGFloat = -8
                    while x < w + 8 {
                        let th = (layer == 0 ? 12 : 20) + next() * (layer == 0 ? 12 : 22)
                        let tw = th * (0.32 + next() * 0.1)
                        let ground = floor - 4 * wave(x, 1.5, CGFloat(layer))
                        trees.move(to: CGPoint(x: x - tw / 2, y: ground))
                        trees.addLine(to: CGPoint(x: x, y: ground - th))
                        trees.addLine(to: CGPoint(x: x + tw / 2, y: ground))
                        trees.closeSubpath()
                        x += tw * (0.45 + next() * 0.4)
                    }
                    trees.addRect(CGRect(x: 0, y: floor - 2, width: w, height: size.height - floor + 2))
                    fill(trees, f)
                }
            case .daily, .none:
                break
            }
        }
    }

    // MARK: Clouds and weather

    /// How thick the fog is, 0.45...1: from its visibility, 1 under about 200 m, 0.45 at the 2 km fog line;
    /// 0.7 when the reading has none.
    private var mistThickness: Double {
        guard let v = now.visibilityM else { return 0.7 }
        return min(1, max(0.45, 1 - 0.55 * (v - 200) / 1800))
    }

    /// Fog as mist: a still haze across the whole width, thickest at the horizon and thinning upward, with a
    /// denser bank twice the screen's width lying along the horizon, so no end or edge ever shows. Pale by
    /// day, a dim blue-grey at night; it climbs higher and thicker the shorter the visibility.
    private var mist: some View {
        let y = window.horizon, thick = mistThickness
        let tint = Color(hex: nightLike ? 0x6C7888 : 0xDDE2E7)
        let a = (nightLike ? 0.2 : 0.4) * thick
        // How high the haze climbs above the horizon, as a share of the sky's height.
        let reach = 0.2 + 0.25 * thick
        func at(_ v: Double) -> Double { min(1, max(0, v)) }
        return ZStack {
            LinearGradient(stops: [.init(color: tint.opacity(0), location: at(y - reach)),
                                   .init(color: tint.opacity(a * 0.45), location: at(y - reach * 0.45)),
                                   .init(color: tint.opacity(a), location: at(y)),
                                   .init(color: tint.opacity(a * 0.8), location: at(y + 0.12))],
                           startPoint: .top, endPoint: .bottom)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                EllipticalGradient(colors: [tint.opacity(a * 0.7), tint.opacity(0)])
                    .frame(width: w * 2, height: h * reach * 0.6)
                    .position(x: w / 2, y: h * (y - 0.03))
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }

    /// Drizzle, rain, a downpour or slow snow behind the glass.
    private struct Falling: NoopInkDrawing {
        let now: DaySky.Now
        /// How dark the rain clouds are (`wetness`).
        let wet: Double

        func draw(_ pen: inout NoopInkPen, size: CGSize, time t: Double, reveal: Double) {
            let condition = now.condition
            let depth = Double(size.height) * 0.6
            if condition == .snow {
                // Snow in three depths, as the rain: far flakes small and slow, near ones
                // larger, softer and swaying wider; how many from the snow measured now.
                let more = snowStrength(perHour: now.snowPerHour)
                let lean = now.windy ? 0.35 : 0.05
                for layer in SnowLayer.all {
                    for i in 0..<Int((Double(layer.count) * more).rounded()) {
                        let seed = i * 37 + layer.seed
                        let fx = Double((seed * 7919) % 1000) / 1000, fy = Double((seed * 104_729) % 1000) / 1000
                        let y = (fy * depth + t * layer.speed * (0.8 + fx * 0.4)).truncatingRemainder(dividingBy: depth)
                        let sway = sin(t * (0.5 + fy * 0.6) + Double(seed)) * layer.sway
                        let x = fx * Double(size.width) + sway - y * lean
                        let fade = min(1, y / 18) * (1 - y / depth)
                        let r = layer.radius * (0.75 + fy * 0.5)
                        if layer.soft {
                            pen.oval(x: x, y: y, width: r * 4, height: r * 4, NoopInkPen.white(layer.alpha * 0.22 * fade))
                        }
                        pen.oval(x: x, y: y, width: r * 2, height: r * 2, NoopInkPen.white(layer.alpha * fade))
                    }
                }
                return
            }
            // Rain as drops, not lines: a bright head with a tail fading up, in three depths,
            // so far drops are small, slow and dim and near ones larger, quicker and brighter. Straight down,
            // leaning only in wind.
            let heavy = condition == .downpour || condition == .storm
            let fine = condition == .drizzle
            let lean = now.windy ? 0.22 : 0
            let (more, faster) = rainStrength(perHour: now.rainPerHour, fine: fine, heavy: heavy)
            // Darker shafts of rain hang under a wet deck and drift slowly with it.
            if wet > 0.4 && !fine {
                let w = Double(size.width)
                for k in 0..<3 {
                    let fk = Double((k * 7919 + 13) % 1000) / 1000
                    let width = w * (0.14 + 0.12 * fk)
                    let travel = w * 1.4
                    let cx = (fk * travel + t * (now.windy ? 9 : 3)).truncatingRemainder(dividingBy: travel) - w * 0.2
                    for slice in 0..<6 {
                        let y0 = depth * (0.05 + 0.15 * Double(slice)), y1 = y0 + depth * 0.15
                        let alpha = (0.12 + 0.18 * (wet - 0.4) / 0.6) * (slice == 0 ? 0.5 : 1 - Double(slice - 1) * 0.18)
                        let x = cx - y0 * lean * 2
                        pen.shaft(CGRect(x: x - width / 2, y: y0, width: width, height: y1 - y0 + 1), NoopInkPen.black(alpha))
                    }
                }
            }
            for layer in RainLayer.all {
                let count = Int((Double(layer.count) * more).rounded())
                for i in 0..<count {
                    let seed = i * 31 + layer.seed
                    let fx = Double((seed * 7919) % 1000) / 1000, fy = Double((seed * 104_729) % 1000) / 1000
                    let speed = layer.speed * faster * (0.85 + fy * 0.3)
                    let y = (fy * depth + t * speed).truncatingRemainder(dividingBy: depth)
                    let fade = min(1, y / 24) * (1 - y / depth)
                    let x = fx * Double(size.width) - y * lean
                    let length = layer.length * (fine ? 0.6 : heavy ? 1.2 : 1) * (0.8 + fx * 0.4)
                    let head = CGPoint(x: x, y: y), tail = CGPoint(x: x + length * lean, y: y - length)
                    let alpha = layer.alpha * fade
                    pen.streak(from: tail, to: head, width: layer.width, NoopInkPen.white(0), NoopInkPen.white(alpha))
                    let r = layer.width * 0.75
                    pen.oval(x: x, y: y - r * 0.2, width: r * 2, height: r * 2.4, NoopInkPen.white(min(1, alpha * 1.5)))
                }
            }
        }
    }

    /// How many drops (times the layer's count) and how fast, from the rain measured now, as Apple Weather tells
    /// light from heavy rain: about 0.3 mm an hour draws half the drops, slower; 8 mm or more
    /// twice the drops, faster. Without a measurement, the weather's kind decides.
    nonisolated static func rainStrength(perHour: Double?, fine: Bool, heavy: Bool) -> (count: Double, speed: Double) {
        guard let perHour, perHour > 0 else { return fine ? (0.5, 0.7) : heavy ? (1.5, 1.25) : (1, 1) }
        let f = pow(min(1, perHour / 8), 0.6)
        return (0.45 + 1.55 * f, 0.75 + 0.55 * f)
    }

    /// How many flakes (times the layer's count) from the snow measured now: about half at 0.2 cm an hour,
    /// twice from 3 cm. Without a measurement, the usual count.
    nonisolated static func snowStrength(perHour: Double?) -> Double {
        guard let perHour, perHour > 0 else { return 1 }
        return 0.45 + 1.55 * pow(min(1, perHour / 3), 0.6)
    }

    /// One depth of snow: how many flakes, how fast they fall, how far they sway, how big and how bright.
    private struct SnowLayer {
        let count: Int, seed: Int, speed: Double, sway: Double, radius: Double, alpha: Double, soft: Bool
        static let all = [
            SnowLayer(count: 34, seed: 4, speed: 11, sway: 5, radius: 0.8, alpha: 0.45, soft: false),
            SnowLayer(count: 20, seed: 5, speed: 18, sway: 9, radius: 1.4, alpha: 0.6, soft: false),
            SnowLayer(count: 9, seed: 6, speed: 28, sway: 15, radius: 2.2, alpha: 0.72, soft: true),
        ]
    }

    /// One depth of rain: how many drops, how fast (points a second), how long, how wide and how bright.
    private struct RainLayer {
        let count: Int, seed: Int, speed: Double, length: Double, width: CGFloat, alpha: Double
        static let all = [
            RainLayer(count: 26, seed: 1, speed: 150, length: 7, width: 0.9, alpha: 0.22),
            RainLayer(count: 16, seed: 2, speed: 230, length: 11, width: 1.3, alpha: 0.34),
            RainLayer(count: 8, seed: 3, speed: 330, length: 17, width: 1.8, alpha: 0.5),
        ]
    }

    /// Lightning behind the clouds: a soft double flash every nine seconds, never a strobe.
    /// Lightning: in each six-second slot of a storm a soft double flash may come (about one slot in
    /// three), and some flashes carry a bolt, about one every 40 seconds, never at a set beat.
    /// How bright the lightning is at `t`: 1 in a flash, 0.6 in its echo, 0 between. The glass drops read it too,
    /// so they glint with the sky.
    nonisolated static func flashStrength(_ t: Double) -> Double {
        let slot = (t / 6).rounded(.down), phase = t - slot * 6
        guard unit(slot) < 0.38 else { return 0 }
        return phase < 0.12 ? 1 : phase > 0.2 && phase < 0.28 ? 0.6 : 0
    }

    /// The sky's light in a storm.
    private struct Flash: View {
        @Environment(\.noopPageHidden) private var pageHidden
        @ObservedObject private var cover = NoopSheetCoverState.shared

        var body: some View {
            if !pageHidden && !cover.covered {
                TimelineView(Strikes()) { timeline in
                    // Just past the change, so that rounding never lands before it.
                    let t = timeline.date.timeIntervalSinceReferenceDate + 0.004
                    let slot = (t / 6).rounded(.down), strength = flashStrength(t)
                    if strength > 0 {
                        ZStack {
                            LinearGradient(colors: [Color.white.opacity(0.16 * strength), .clear], startPoint: .top, endPoint: .center)
                            if unit(slot + 0.5) < 0.42 {
                                Canvas { context, size in bolt(in: &context, size: size, seed: slot, strength: strength) }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The moments `flashStrength` changes: on and off for a flash, on and off for its echo.
    struct Strikes: TimelineSchedule {
        func entries(from start: Date, mode: TimelineScheduleMode) -> some Sequence<Date> {
            let first = (start.timeIntervalSinceReferenceDate / 6).rounded(.down)
            return (0...).lazy.flatMap { step in
                let slot = first + Double(step)
                return (unit(slot) < 0.38 ? [0, 0.12, 0.2, 0.28] : [0]).map { Date(timeIntervalSinceReferenceDate: slot * 6 + $0) }
            }
        }
    }

    /// A number 0..<1 that is the same for the same input.
    nonisolated static func unit(_ x: Double) -> Double {
        let v = sin(x * 12.9898 + 78.233) * 43758.5453
        return v - v.rounded(.down)
    }

    /// One bolt from the cloud: a jagged channel down a third of the sky with a branch or two, a crisp core
    /// in a soft glow. Its shape comes from `seed`, so every strike is a new one.
    static func bolt(in context: inout GraphicsContext, size: CGSize, seed: Double, strength: Double) {
        func r(_ i: Double) -> Double { unit(seed * 7.31 + i * 1.913) }
        let w = Double(size.width), h = Double(size.height)
        var x = w * (0.18 + 0.64 * r(0)), y = 0.0
        let fall = h * (0.24 + 0.12 * r(1)), steps = 14, drift = (r(2) - 0.5) * 6
        var main = Path(), branches = Path()
        main.move(to: CGPoint(x: x, y: y))
        for i in 1...steps {
            x += (r(Double(i) + 3) - 0.5) * 22 + drift
            y = fall * Double(i) / Double(steps)
            main.addLine(to: CGPoint(x: x, y: y))
            if (i == 5 || i == 9), r(Double(i) + 40) < 0.6 {
                var bx = x, by = y
                let side = r(Double(i) + 60) < 0.5 ? -1.0 : 1.0
                branches.move(to: CGPoint(x: bx, y: by))
                for j in 1...5 {
                    bx += side * (6 + 10 * r(Double(i * 10 + j) + 80))
                    by += fall / Double(steps) * (0.6 + 0.5 * r(Double(i * 10 + j) + 90))
                    branches.addLine(to: CGPoint(x: bx, y: by))
                }
            }
        }
        let round = StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
        for (path, scale) in [(main, 1.0), (branches, 0.55)] {
            var glow = round; glow.lineWidth = 7 * scale
            var halo = round; halo.lineWidth = 2.6 * scale
            var core = round; core.lineWidth = 1.1 * scale
            context.stroke(path, with: .color(Color(hex: 0xC9D6FF).opacity(0.12 * strength)), style: glow)
            context.stroke(path, with: .color(.white.opacity(0.45 * strength)), style: halo)
            context.stroke(path, with: .color(.white.opacity(0.95 * strength)), style: core)
        }
    }

    /// The glass's grain: fixed specks, too fine to see one by one.
    private var grain: some View {
        Canvas { context, size in
            var seed: UInt64 = 0x2545F4914F6CDD1D
            func next() -> CGFloat {
                seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
                return CGFloat(seed % 10_000) / 10_000
            }
            for _ in 0..<2200 {
                let p = CGPoint(x: next() * size.width, y: next() * size.height)
                context.fill(Path(CGRect(x: p.x, y: p.y, width: 1, height: 1)),
                             with: .color(.white.opacity(0.012 + Double(next()) * 0.025)))
            }
        }
    }
}

/// Settings › Look and feel: an optional scene under the sky, off by default.
struct NoopSkyLandRow: View {
    @AppStorage(DaySky.landKey) private var raw = DaySky.Land.none.rawValue

    var body: some View {
        let current = DaySky.Land(rawValue: raw) ?? .none
        // A background won stands in the landscape's place; picking a landscape puts the free one back.
        let won = AuraRoomStore.shared.equipped
        Menu {
            Picker("Landscape", selection: Binding { won.isEmpty ? raw : "" } set: { raw = $0; AuraRoomStore.shared.equip("") }) {
                ForEach(DaySky.Land.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
        } label: {
            HStack(spacing: 13) {
                NoopSettingsTile(symbol: NoopSettingsGlyph.mountains.rawValue, tint: Color(hex: 0x7FB6E0))
                NoopSettingsTitleValue(title: "Landscape", value: won.isEmpty ? current.title : NoopLook.background(won).name)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopSettingsColor.secondary)
            }
            .padding(.vertical, NoopSettingsRow.verticalPadding)
            .frame(minHeight: NoopSettingsRow.minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopSettingsRowPressStyle())
    }
}
#endif


/// The sky's last step: a little colour taken out, and its fade into the page.
private struct SkyFinish: ViewModifier {
    let fade: [Gradient.Stop]

    func body(content: Content) -> some View {
        // Test switches: `finish` leaves both steps out, `sat` and `mask` one each.
        if DaySky.testOff.contains("finish") {
            content
        } else if DaySky.testOff.contains("sat") {
            content.mask(LinearGradient(stops: fade, startPoint: .top, endPoint: .bottom))
        } else if DaySky.testOff.contains("mask") {
            content.saturation(0.85)
        } else {
            content
                .saturation(0.85)
                // Into the page: whole down the header and the hero, fading out where the first card starts.
                .mask(LinearGradient(stops: fade, startPoint: .top, endPoint: .bottom))
        }
    }
}
