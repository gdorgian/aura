#if os(iOS)
import SwiftUI
import Combine
import QuartzCore
import StrandDesign

/// A slow endless motion that costs the app nothing while it plays. Each layer is drawn once to an image
/// and moved by Core Animation, which runs in the system's render server, so the app itself sleeps. The
/// same motion as a 30 fps `TimelineView` held Today at 16% of a core with nothing happening (30 Oct 2026).
/// Use it for anything that only scales, fades or turns; what changes shape still needs a timeline.
struct NoopAmbientLayer {
    struct Motion {
        let keyPath: String
        let values: [Double]
        var keyTimes: [Double]? = nil
        var timing: [CAMediaTimingFunction]? = nil
        let duration: Double
        /// Held when motion is off (Reduce Motion, Low Power, a hot phone).
        let still: Double
    }

    let side: CGFloat
    /// How far past its drawn size the layer grows, so the image stays sharp at the largest scale.
    var sharpness: CGFloat = 1
    /// A Core Animation blend filter, e.g. "overlayBlendMode".
    var blend: String? = nil
    var motions: [Motion] = []
    let content: AnyView

    init<V: View>(side: CGFloat, sharpness: CGFloat = 1, blend: String? = nil, motions: [Motion] = [], @ViewBuilder content: () -> V) {
        self.side = side
        self.sharpness = sharpness
        self.blend = blend
        self.motions = motions
        self.content = AnyView(content())
    }
}

/// Plays `layers` bottom to top, centred. `started` keeps the motion on the same beat as anything else
/// timed from it, however often the system drops and the view re-adds the animations.
struct NoopAmbientLayers: UIViewRepresentable {
    /// For a motion on the wall clock rather than from when its view appeared.
    static let clockStart = Date(timeIntervalSinceReferenceDate: 0)

    let layers: [NoopAmbientLayer]
    let started: Date
    let still: Bool
    @Environment(\.displayScale) private var displayScale

    func makeUIView(context: Context) -> NoopAmbientLayerView {
        let view = NoopAmbientLayerView()
        view.build(layers, scale: displayScale)
        return view
    }

    func updateUIView(_ view: NoopAmbientLayerView, context: Context) {
        view.started = started
        view.still = still
    }
}

final class NoopAmbientLayerView: UIView {
    var started = Date()
    var still = false { didSet { if still != oldValue { play() } } }
    private var entries: [(layer: CALayer, side: CGFloat, motions: [NoopAmbientLayer.Motion])] = []
    private var observer: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        // The system drops layer animations when the app leaves the foreground.
        observer = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.play() }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    @MainActor
    func build(_ layers: [NoopAmbientLayer], scale: CGFloat) {
        entries = layers.map { spec in
            let renderer = ImageRenderer(content: spec.content.frame(width: spec.side, height: spec.side))
            renderer.scale = scale * spec.sharpness
            let layer = CALayer()
            layer.contents = renderer.cgImage
            layer.contentsGravity = .resizeAspect
            layer.contentsScale = scale * spec.sharpness
            if let blend = spec.blend { layer.compositingFilter = blend }
            self.layer.addSublayer(layer)
            return (layer, spec.side, spec.motions)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for entry in entries {
            entry.layer.bounds = CGRect(x: 0, y: 0, width: entry.side, height: entry.side)
            entry.layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { play() }
    }

    private func play() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let now = CACurrentMediaTime()
        let elapsed = max(0, Date().timeIntervalSince(started))
        for entry in entries {
            entry.layer.removeAllAnimations()
            for motion in entry.motions {
                entry.layer.setValue(still ? motion.still : motion.values[0], forKeyPath: motion.keyPath)
                guard !still else { continue }
                let animation = CAKeyframeAnimation(keyPath: motion.keyPath)
                animation.values = motion.values
                animation.keyTimes = motion.keyTimes?.map { NSNumber(value: $0) }
                animation.timingFunctions = motion.timing
                animation.duration = motion.duration
                animation.repeatCount = .infinity
                animation.preferredFrameRateRange = .noopAmbient
                animation.isRemovedOnCompletion = false
                // Started in the past, so a re-added motion lands where it would have been.
                animation.beginTime = now - elapsed.truncatingRemainder(dividingBy: motion.duration)
                entry.layer.add(animation, forKey: motion.keyPath)
            }
        }
        CATransaction.commit()
    }
}

/// With `--noop-loops-log`, every five seconds: the layers Core Animation is moving by itself, and how often
/// the main thread woke. `NoopLoopLog` counts only `NoopAnimatedTimeline` clocks, and Today at rest drew
/// 59 frames a second with none of them ticking (8 Dec 2026).
@MainActor
enum NoopLayerLog {
    private static var timer: Timer?
    private static var turns = 0
    private static var since = Date()

    static func startIfAsked() {
        guard NoopLoopLog.on, timer == nil else { return }
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
            MainActor.assumeIsolated { turns += 1 }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in MainActor.assumeIsolated { report() } }
    }

    private static func report() {
        var found: [String: Int] = [:]
        func visit(_ layer: CALayer, owner: String) {
            let owner = (layer.delegate as? UIView).map { String(describing: type(of: $0)) } ?? owner
            for key in layer.animationKeys() ?? [] {
                guard let animation = layer.animation(forKey: key) else { continue }
                let path = (animation as? CAPropertyAnimation)?.keyPath ?? String(describing: type(of: animation))
                found["\(owner.prefix(70)) \(key) \(path) \(animation.duration) s repeat \(animation.repeatCount)", default: 0] += 1
            }
            layer.sublayers?.forEach { visit($0, owner: owner) }
        }
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] { visit(window.layer, owner: "window") }
        }
        for (line, count) in found.sorted(by: { $0.key < $1.key }) { fputs("NOOP-ANIM \(count)x \(line)\n", stderr) }
        let span = Date().timeIntervalSince(since)
        fputs("NOOP-ANIM --- \(found.count) kinds, main thread \(String(format: "%.0f", Double(turns) / span)) wakes/s\n", stderr)
        turns = 0
        since = Date()
    }
}
#endif

/// With `--noop-auto-scroll`, the page in front scrolls itself: four glides down, four back up, with the same
/// `PERF-PATH` marks the UI test prints, kept in `tmp/perf-marks.txt`. A recording then needs no UI test: the
/// test runner failed to start in 7 of 11 runs, and its accessibility snapshots were 7 points of the main
/// thread's busy time (8 Dec 2026).
/// `--noop-auto-tabs`, `--noop-auto-sheets` and `--noop-auto-trends` drive the UI test's other paths the same
/// way, through the app's own navigation and links rather than touches. Several flags run one after another,
/// in the order of the test's warm run, with one `end`.
@MainActor
enum NoopAutoScroll {
    /// `--noop-body-log`: the pages that carry the line `logsBodies ? Self._printChanges()` print why their body
    /// ran, and every write to the standard settings prints its key. Read from the Mac with
    /// `devicectl device process launch --console`. It showed a hidden tab redrawn four times per tab
    /// switch, and the settings writes that redrew every `@AppStorage` view (8 Dec 2026).
    nonisolated static let logsBodies = CommandLine.arguments.contains("--noop-body-log")
    /// `--noop-auto-overview-frames` slows Today's overview so its motion can be read picture by picture; 1 otherwise.
    nonisolated(unsafe) static var overviewSpeed = 1.0
    private static let marks = FileManager.default.temporaryDirectory.appendingPathComponent("perf-marks.txt")
    private static var glided = false

    static func startIfAsked() {
        if logsBodies { UserDefaults.noopLogWrites() }
        let arguments = CommandLine.arguments
        let paths = ["--noop-auto-scroll", "--noop-auto-tabs", "--noop-auto-sheets", "--noop-auto-trends", "--noop-auto-syncwork", "--noop-auto-bump", "--noop-auto-rest", "--noop-auto-shots", "--noop-auto-background", "--noop-auto-overview", "--noop-auto-overview-frames", "--noop-auto-sheet-motion", "--noop-auto-trends-early", "--noop-auto-picker", "--noop-auto-plus", "--noop-auto-guides", "--noop-auto-edit", "--noop-auto-fasting-sheet"]
            .filter { arguments.contains($0) }
        guard !paths.isEmpty else { return }
        try? FileManager.default.removeItem(at: marks)
        launchMarks = []
        note(String(format: "PERF-PATH %.3f process-start", processStart()))
        mark("app-init")
        if paths.contains("--noop-auto-trends-early") { Task { @MainActor in await trendsEarly() } }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            for path in paths {
                switch path {
                case "--noop-auto-scroll":
                    guard let scroll = pageScrollView() else { mark("no-scroll-view"); return }
                    mark("today-scroll")
                    await glide(scroll, [1, 1, 1, 1, -1, -1, -1, -1])
                case "--noop-auto-tabs":
                    await tabs()
                case "--noop-auto-sheets":
                    await sheets()
                case "--noop-auto-fasting-sheet":
                    await fastingSheet()
                case "--noop-auto-syncwork":
                    await syncWork()
                case "--noop-auto-bump":
                    await bumps()
                case "--noop-auto-rest":
                    await rests()
                case "--noop-auto-shots":
                    await shots()
                case "--noop-auto-background":
                    await background()
                case "--noop-auto-overview":
                    await overview()
                case "--noop-auto-overview-frames":
                    await overviewFrames()
                case "--noop-auto-sheet-motion":
                    await sheetMotion()
                case "--noop-auto-picker":
                    await pickerShot()
                case "--noop-auto-plus":
                    await plus()
                case "--noop-auto-guides":
                    await guides()
                case "--noop-auto-edit":
                    await pageEdit()
                default:
                    mark("trends")
                    NoopNavigation.app.select(tab: .trends)
                    try? await Task.sleep(for: .seconds(2))
                    guard let scroll = pageScrollView() else { mark("no-scroll-view"); return }
                    await glide(scroll, [1, 1, 1])
                }
            }
            mark("end")
            if glided { note(Glide.report()) }
        }
    }

    private static func glide(_ scroll: UIScrollView, _ ways: [CGFloat]) async {
        glided = true
        for way in ways {
            await Glide(scroll, by: way * 900, seconds: 1.2).run()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// The four tabs beside the centre button, twice round, in the order the UI test taps them.
    private static func tabs() async {
        mark("tabs")
        for _ in 0..<2 {
            for tab in [NoopTab.trends, .fitness, .nutrition, .today] {
                mark("sw-\(tab)")
                let t0 = CACurrentMediaTime()
                NoopNavigation.app.select(tab: tab)
                // The run loop's observers of this pass: the first, and the last (after SwiftUI's update).
                var first = 0.0
                let begin = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.min) { _, _ in
                    first = CACurrentMediaTime()
                }
                let done = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
                    let end = CACurrentMediaTime()
                    print("NOOP-SWITCH \(tab) \(Int((end - t0) * 1000)) ms, before observers \(Int((first - t0) * 1000)), observers \(Int((end - first) * 1000))")
                }
                CFRunLoopAddObserver(CFRunLoopGetMain(), begin, .commonModes)
                CFRunLoopAddObserver(CFRunLoopGetMain(), done, .commonModes)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// `--noop-auto-shots`: every tab, sheet and page in turn, each saved as a small picture in `tmp/shots`, so two
    /// builds can be compared page by page from the Mac (`tools/phone-shots.sh`). Pages that start something
    /// (a session, pairing, an import, a breathing run, Svea's setup) are left out.
    private static func shots() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shots")
        // Every step begun, by name. A page that crashes Aura ends the walk; started again with `--noop-shots-resume`
        // it leaves out what it had begun, the crashing page too, and goes on after it.
        let begunFile = FileManager.default.temporaryDirectory.appendingPathComponent("shots-begun.txt")
        let arguments = CommandLine.arguments
        if !arguments.contains("--noop-shots-resume") {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: begunFile)
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let before = Set(((try? String(contentsOf: begunFile, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
        func begins(_ name: String) -> Bool {
            guard !before.contains(name) else { return false }
            let old = (try? String(contentsOf: begunFile, encoding: .utf8)) ?? ""
            try? (old + name + "\n").write(to: begunFile, atomically: true, encoding: .utf8)
            return true
        }
        func save(_ name: String) {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            guard let window = scene?.windows.first(where: \.isKeyWindow) else { return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            try? image.jpegData(compressionQuality: 0.6)?.write(to: folder.appendingPathComponent(name + ".jpg"))
        }
        /// The scroll view of the page in front.
        func pageScroll() -> UIScrollView? {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            guard let window = scene?.windows.first(where: \.isKeyWindow) else { return nil }
            func shown(_ view: UIView) -> Bool {
                var v: UIView? = view
                while let x = v { if x.isHidden || x.alpha < 0.01 { return false }; v = x.superview }
                return view.convert(view.bounds, to: window).intersects(window.bounds)
            }
            func scrolls(in view: UIView) -> [UIScrollView] {
                view.subviews.flatMap { scrolls(in: $0) } + ((view as? UIScrollView).map { [$0] } ?? [])
            }
            let tall = scrolls(in: window).filter { shown($0) && $0.contentSize.height > $0.bounds.height + 1 }
            return tall.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height })
        }
        /// The rest of `scroll` below its first screen, one picture per step, so cards under the fold compare too.
        func saveScrolled(_ name: String, _ scroll: UIScrollView) async {
            // The first screen of every page only: a quick look for a page that crashes.
            if arguments.contains("--noop-shots-quick") { return }
            let top = scroll.contentOffset
            for n in 2...8 {
                let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
                guard scroll.contentOffset.y < end - 1 else { break }
                scroll.setContentOffset(CGPoint(x: top.x, y: min(scroll.contentOffset.y + scroll.bounds.height * 0.75, end)), animated: false)
                try? await Task.sleep(for: .seconds(0.8))
                save("\(name)-\(n)")
            }
            scroll.setContentOffset(top, animated: false)
        }
        /// The same for the page in front.
        func saveBelow(_ name: String) async {
            guard let scroll = pageScroll() else { return }
            await saveScrolled(name, scroll)
        }
        let navigation = NoopNavigation.app
        /// The sheet in front, if one is up.
        func presented() -> UIViewController? {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?
                .windows.first(where: \.isKeyWindow)?.rootViewController?.presentedViewController
        }
        /// No sheet stays up over the next page. `reset(to:)` closes only some of the navigation's sheets (not
        /// Profile, Zones or the lab picker), and none a page holds in its own state; one left up covers every
        /// picture after it (the Profile sheet sat over the pages after `settings-you`). So each sheet is asked to
        /// close as a swipe down does, and the walk waits until it has gone; one that will not (the Ages questions)
        /// is dismissed by UIKit, and its page is gone by the next picture.
        func closeSheets() async {
            guard presented() != nil else { return }
            if navigation.profileSheetPresented { navigation.profileSheetPresented = false }
            if navigation.zonesSheetPresented { navigation.zonesSheetPresented = false }
            if navigation.labPickerPresented { navigation.labPickerPresented = false }
            if navigation.heartSheetPresented { navigation.heartSheetPresented = false }
            if navigation.stressSheetPresented { navigation.stressSheetPresented = false }
            if navigation.energySheetPresented { navigation.energySheetPresented = false }
            if navigation.fastingSheetPresented { navigation.fastingSheetPresented = false }
            if navigation.soberUrge != nil { navigation.soberUrge = nil }
            if navigation.addSheetPresented { navigation.addSheetPresented = false }
            if navigation.sleepSheet != nil { navigation.sleepSheet = nil }
            if navigation.fitnessSheet != nil { navigation.fitnessSheet = nil }
            if navigation.metricSheet != nil { navigation.metricSheet = nil }
            NotificationCenter.default.post(name: shotSheet, object: nil)
            for _ in 0..<20 where presented() != nil { try? await Task.sleep(for: .milliseconds(100)) }
            guard let sheet = presented() else { return }
            sheet.presentingViewController?.dismiss(animated: false)
            try? await Task.sleep(for: .seconds(0.5))
        }
        /// One sheet over `route`'s page: opened by `open`, pictured with its own list below the fold, left up for
        /// the next `closeSheets()`. The page is opened only when it is not in front already. A sheet that did not
        /// come up (its row is not on the page) is not pictured and leaves a `SHOT-MISSING` line.
        func sheetShot(_ name: String, on route: NoopRoute, open: () -> Void) async {
            guard begins(name) else { return }
            await closeSheets()
            if navigation.route != route {
                navigation.reset(to: route)
                try? await Task.sleep(for: .seconds(1.8))
            }
            open()
            // As long as Today's sheets get: some load as they open (the doctor report, the release notes).
            try? await Task.sleep(for: .seconds(2.5))
            guard let sheet = presented()?.view else { note("SHOT-MISSING \(name)"); return }
            save(name)
            if let scroll = tallestScroll(in: sheet) { await saveScrolled(name, scroll) }
        }
        /// Asks the view that owns a sheet to open it (`shotSheets`).
        func ask(_ name: String) { NotificationCenter.default.post(name: shotSheet, object: name) }
        /// The sheets Settings, Fitness, Your data and Water open with one tap and no account. Left out: the
        /// Hevy, Strava and intervals.icu sheets (an account), Deleted sleep and What to log (their rows show only
        /// with deleted nights or that double-tap action), and Provider and key, a page that starts the AI setup.
        func sheetShots() async {
            await sheetShot("sheet-profile", on: .youPage) { navigation.profileSheetPresented = true }
            await sheetShot("sheet-coffee", on: .settings) { ask("coffee") }
            await sheetShot("sheet-sleep-need", on: .settingsSleep) { ask("sleepNeed") }
            await sheetShot("sheet-zones", on: .settingsFitness) { navigation.zonesSheetPresented = true }
            await sheetShot("sheet-route-privacy", on: .settingsFitness) { ask("routePrivacy") }
            await sheetShot("sheet-gym-kit", on: .settingsFitness) { ask("gymKit") }
            await sheetShot("sheet-voices", on: .settingsFitness) { ask("voicePicker") }
            // With the AI off its page holds only the switch (pictured as `settings-svea`), whose tap opens the agreement.
            if NoopAISwitches.companionOn {
                await sheetShot("sheet-talk", on: .settingsSvea) { ask("sveaTalk") }
            } else {
                await sheetShot("sheet-ai-agreement", on: .settingsSvea) { ask("aiAgreement") }
            }
            await sheetShot("sheet-doctor-report", on: .settingsData) { ask("doctorReport") }
            await sheetShot("sheet-sleep-report", on: .settingsData) { ask("sleepReport") }
            await sheetShot("sheet-release-notes", on: .settingsAbout) { ask("releaseNotes") }
            await sheetShot("sheet-guides", on: .settingsAbout) { ask("guides") }
            await sheetShot("sheet-terms", on: .settingsAbout) { ask("terms") }
            await sheetShot("sheet-thanks", on: .settingsAbout) { ask("thanks") }
            // Change scale shows only with the switch on; the walk never turns it on.
            await sheetShot("sheet-scale-picker", on: .settingsScale) { ask("scale-picker") }
            await sheetShot("sheet-routes-apps", on: .fitness) { ask("routes-apps") }
            // Missing when the wearer arranged the page and has not added the tests.
            await sheetShot("sheet-fitness-test", on: .fitness) { ask("fitness-test") }
            await sheetShot("sheet-trophy", on: .youTrophies) { ask("trophy") }
            // The steps only: the sheet's Choose and Open buttons are not pressed, so no file picker or web page opens.
            await sheetShot("import-step-whoop", on: .importHistory) { ask("import-step-whoop") }
            await sheetShot("import-step-mi", on: .importHistory) { ask("import-step-mi") }
            await sheetShot("import-catalog", on: .importHistory) { ask("import-catalog") }
            // The Your history card shows only once something was imported.
            await sheetShot("import-history", on: .importHistory) { ask("import-history") }
            await sheetShot("sheet-water-drinks", on: .hydration) { ask("water-drinks") }
            // On the page itself, no sheet: the tapped picker with its size buttons. The next picture's name closes it.
            await closeSheets()
            ask("water-sizes")
            try? await Task.sleep(for: .seconds(1.5))
            save("water-sizes")
            await sheetShot("sheet-water-goal", on: .hydration) { ask("water-goal") }
            await sheetShot("sheet-water-heat", on: .hydration) { ask("water-heat") }
            // The jet lag plan over a trip held in memory (left 30 hours ago): the stored trip is not touched.
            await sheetShot("sheet-jetlag", on: .today) { ask("jetlag") }
        }
        /// Sober in each of its states, over sample counters held in memory: nothing of the wearer's is read or written.
        /// The page as the wearer has it is among the routes.
        func soberShots() async {
            guard let repo = AppModel.shared?.repo else { return }
            await closeSheets()
            for state in NoopSoberDemo.pages where begins("sober-" + state) {
                NoopSoberDemo.hold(state)
                await SoberStore.shared.reload(repo)
                if navigation.route != .sober { navigation.reset(to: .sober) }
                try? await Task.sleep(for: .seconds(2.5))
                save("sober-" + state)
                await saveBelow("sober-" + state)
            }
            NoopSoberDemo.hold("day23")
            await SoberStore.shared.reload(repo)
            await sheetShot("sober-slip", on: .sober) { ask("sober-slip") }
            await sheetShot("sober-details", on: .sober) { ask("sober-details") }
            await sheetShot("sober-case-early", on: .sober) { ask("sober-case") }
            await closeSheets()
            NoopSoberDemo.hold("year8")
            await SoberStore.shared.reload(repo)
            for name in ["sober-case", "sober-chips-days", "sober-chips-years", "sober-chips-small"] + NoopSoberDemo.lifts {
                await sheetShot(name, on: .sober) { ask(name) }
            }
            for (state, shots) in NoopSoberDemo.sheets {
                await closeSheets()
                NoopSoberDemo.hold(state)
                await SoberStore.shared.reload(repo)
                for shot in shots { await sheetShot(shot.name, on: .sober) { ask(shot.sheet) } }
            }
            for state in NoopSoberDemo.urges.keys.sorted() where begins("sober-" + state) {
                await closeSheets()
                NoopSoberDemo.hold(state)
                await NoopSoberDemo.openUrge(navigation: navigation, repo: repo)
                try? await Task.sleep(for: .seconds(2))
                save("sober-" + state)
            }
            await closeSheets()
            // Outside its page with the lock on: Today's card over the sample, the Timeline over the wearer's own day.
            NoopSoberDemo.hold("locked")
            await SoberStore.shared.reload(repo)
            for (route, name) in [(NoopRoute.today, "sober-locked-today"), (.journal, "sober-locked-timeline")] where begins(name) {
                navigation.reset(to: route)
                try? await Task.sleep(for: .seconds(2.5))
                save(name)
                await saveBelow(name)
            }
            await NoopSoberDemo.end(repo: repo)
        }
        mark("shots")
        for tab in [NoopTab.today, .trends, .fitness, .nutrition] where begins("tab-\(tab)") {
            navigation.select(tab: tab)
            try? await Task.sleep(for: .seconds(2.5))
            save("tab-\(tab)")
            await saveBelow("tab-\(tab)")
        }
        navigation.select(tab: .today)
        try? await Task.sleep(for: .seconds(1))
        // A tap on the tab in front: Today, scrolled down, comes back to its top (the picture matches `tab-today`).
        if let scroll = pageScroll() {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: scroll.contentOffset.y + scroll.bounds.height), animated: false)
            try? await Task.sleep(for: .seconds(0.5))
            NotificationCenter.default.post(name: NoopNavigation.tabTappedAgain, object: nil)
            try? await Task.sleep(for: .seconds(1.5))
            save("tab-today-tapped-again")
        }
        for route in ["heart", "stress", "energy"] where begins("sheet-" + route) {
            open(route)
            try? await Task.sleep(for: .seconds(2.5))
            save("sheet-" + route)
            navigation.heartSheetPresented = false
            navigation.stressSheetPresented = false
            navigation.energySheetPresented = false
            try? await Task.sleep(for: .seconds(1))
        }
        // Fasting is a sheet (11 Dec 2026), pictured under the names its page had (`fasting`, `fasting-2`, ...) so a
        // comparison still finds them. Opened by its route, as the page was; the pictures below the first scroll the
        // sheet's own list, not the page under it.
        if begins("fasting") {
            navigation.reset(to: .fasting)
            try? await Task.sleep(for: .seconds(2.5))
            save("fasting")
            if let sheet = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first?
                .windows.first(where: \.isKeyWindow)?.rootViewController?.presentedViewController?.view,
               let scroll = tallestScroll(in: sheet) {
                await saveScrolled("fasting", scroll)
            }
            navigation.fastingSheetPresented = false
            try? await Task.sleep(for: .seconds(1))
        }
        // Settings › You opens You with Your details (`sheet-profile` below). Routes that only redirect to
        // another page (Settings › Today, Google Health, the old You, the retired training and signal pages) are
        // left out by `landing`: their pictures were copies of that page.
        let skipped: Set<NoopRoute> = [.today, .inbox, .heart, .stress, .energy, .fasting, .zones, .session, .pick, .ready, .live,
                                       .intervals, .pair, .reading, .imported, .rejected, .bplayer, .bsweep, .bfound,
                                       .setup, .consent, .coach, .picker, .review, .instrumentCapture, .liftLive,
                                       .liftEdit, .liftImport, .liftReview, .fitnessEdit, .fitnessRoutineEdit, .settingsYou]
        // Ages goes last, after the sheets: its first visit opens the setup questions over its page, and a cover
        // its page still holds could come back over the pictures after it. Closing the questions saves nothing.
        let ages: [NoopRoute] = [.ages, .driver, .method, .health]
        let routes = NoopRoute.allCases.filter { !skipped.contains($0) && !ages.contains($0) && NoopNavigation.landing($0) == $0 }
        func pictureRoutes(_ routes: [NoopRoute]) async {
            for route in routes where begins(route.rawValue) {
                await closeSheets()
                navigation.reset(to: route)
                try? await Task.sleep(for: .seconds(1.8))
                save(route.rawValue)
                await saveBelow(route.rawValue)
            }
        }
        await pictureRoutes(routes)
        await sheetShots()
        await soberShots()
        await pictureRoutes(ages)
        await closeSheets()
        navigation.reset(to: .labs)
        try? await Task.sleep(for: .seconds(1.8))
        save("after-ages-labs")
        await closeSheets()
        navigation.reset(to: .today)

    }

    /// `--noop-auto-rest`: each of the other tabs held still for four seconds, to measure what a page costs
    /// when nothing is touched (Today at rest is the wait before any path).
    private static func rests() async {
        for tab in [NoopTab.trends, .fitness, .nutrition] {
            NoopNavigation.app.select(tab: tab)
            try? await Task.sleep(for: .seconds(2))
            mark("rest-\(tab)")
            try? await Task.sleep(for: .seconds(4))
        }
    }

    /// `--noop-auto-background`: the memory Aura holds once another app is in front (the test script opens one),
    /// read at 2, 10 and 20 seconds, then again 3 seconds after Aura is back.
    private static func background() async {
        mark("front")
        for _ in 0..<120 where UIApplication.shared.applicationState != .background {
            try? await Task.sleep(for: .milliseconds(500))
        }
        let hold = UIApplication.shared.beginBackgroundTask()
        for (wait, name) in [(2, "background-2s"), (8, "background-10s"), (10, "background-20s")] {
            try? await Task.sleep(for: .seconds(wait))
            mark(name)
        }
        UIApplication.shared.endBackgroundTask(hold)
        for _ in 0..<120 where UIApplication.shared.applicationState != .active {
            try? await Task.sleep(for: .milliseconds(500))
        }
        try? await Task.sleep(for: .seconds(3))
        mark("front-again")
    }

    /// `--noop-auto-bump`: three "the data changed" notices with Today in front and the other tabs kept
    /// beneath, to measure what one costs when a sync brings something new.
    private static func bumps() async {
        guard let model = AppModel.shared else { mark("no-model"); return }
        for round in 1...3 {
            mark("bump\(round)")
            model.repo.bumpForMeasure()
            try? await Task.sleep(for: .seconds(4))
        }
    }

    /// `--noop-auto-syncwork`: the work that follows every strap sync (`AppModel.refreshAfterCompletedBackfillOnce`),
    /// three times, one mark per stage. A phone with a strap did it 397 times in a day (8 Dec 2026).
    private static func syncWork() async {
        guard let model = AppModel.shared else { mark("no-model"); return }
        for round in 1...3 {
            mark("sync\(round)-reload")
            await model.repo.refresh(days: 120)
            mark("sync\(round)-score")
            await model.intelligence.analyzeRecent()
            mark("sync\(round)-signals")
            await model.refreshV5Signals()
            mark("sync\(round)-widgets")
            await WidgetSnapshot.publish(from: model)
            mark("sync\(round)-health")
            await model.healthWriteBack?()
            mark("sync\(round)-rest")
            try? await Task.sleep(for: .seconds(3))
        }
    }

    /// Over Today, as the UI test runs them: over a quiet page the same sheets cost a tenth as much. Each sheet
    /// opens through the link the test opens, and closes as its swipe down does, by its presented flag.
    /// `--noop-auto-overview`: Today's card overview opened and closed five times, as the stack's arrow and the
    /// overview's X do.
    private static func overview() async {
        open("today")
        try? await Task.sleep(for: .seconds(2))
        let navigation = NoopNavigation.app
        for i in 1...5 {
            mark("overview\(i)-open")
            var watch = FrameWatch()
            navigation.push(.inbox)
            try? await Task.sleep(for: .seconds(1.5))
            note(watch.report("overview\(i)-open"))
            mark("overview\(i)-close")
            watch = FrameWatch()
            navigation.closeOverview()
            try? await Task.sleep(for: .seconds(1.5))
            note(watch.report("overview\(i)-close"))
        }
    }

    /// `--noop-auto-plus`: the tab bar's + over Today, opened and closed four times as its tap and the sheet's
    /// swipe down do (the first open is the cold one). One `PERF-FRAMES plusN-open` and `-close` line each.
    private static func plus() async {
        open("today")
        try? await Task.sleep(for: .seconds(2))
        let navigation = NoopNavigation.app
        for i in 1...4 {
            mark("plus\(i)-open")
            var watch = FrameWatch()
            navigation.plus()
            try? await Task.sleep(for: .seconds(2))
            note(watch.report("plus\(i)-open"))
            mark("plus\(i)-close")
            watch = FrameWatch()
            navigation.addSheetPresented = false
            try? await Task.sleep(for: .seconds(1.5))
            note(watch.report("plus\(i)-close"))
        }
    }

    /// `--noop-auto-guides`: each lesson's card in Today's stack (`lesson-<id>`), then what its Open leads to: the
    /// lit control (`guide-<id>`, or a `GUIDE-MISSING <id>` line when its control never reported) or the + sheet
    /// (`guide-<id>`). Then the Monday body-age card in Today's stack and in the overview (`ages-week-card`,
    /// `ages-week-card-overview`; the path implies `--noop-ages-week-card`), then Settings › About with the Guides row
    /// (`guides-row`). The Guides sheet has no route, so it is not pictured. The guides' saved state is put back.
    private static func guides() async {
        let folder = shotsFolder()
        let navigation = NoopNavigation.app
        let center = NoopGuideCenter.shared
        let store = UserDefaults(suiteName: UserDefaults.bookkeepingSuite)
        let keys = [NoopGuideCenter.seenKey] + NoopLessonCard.keys
        let before = keys.map { store?.object(forKey: $0) }
        NoopLessonCard.picturing = true
        open("today")
        try? await Task.sleep(for: .seconds(4))
        mark("guides")
        // Where the page scrolls to bring the stack into view: it sits under the orb, low on the screen.
        var stackOffset: CGFloat?
        center.open(.cards, navigation: navigation)
        try? await Task.sleep(for: .seconds(1.5))
        if let frame = center.frame, let scroll = pageScrollView(), frame.maxY > scroll.bounds.height - 140 {
            stackOffset = scroll.contentOffset.y + frame.maxY - scroll.bounds.height + 220
        }
        center.dismiss()
        try? await Task.sleep(for: .seconds(0.5))
        for lesson in NoopGuide.allCases {
            NoopLessonCard.pictured = lesson
            NotificationCenter.default.post(name: NoopLessonCard.changed, object: nil)
            try? await Task.sleep(for: .seconds(1.2))
            if let y = stackOffset, let scroll = pageScrollView() {
                scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
                try? await Task.sleep(for: .seconds(1))
            }
            saveWindow("lesson-\(lesson.rawValue)", in: folder)
            center.open(lesson, navigation: navigation)
            try? await Task.sleep(for: .seconds(2))
            if lesson.lights {
                if center.frame != nil {
                    saveWindow("guide-\(lesson.rawValue)", in: folder)
                } else {
                    note("GUIDE-MISSING \(lesson.rawValue)")
                }
                center.dismiss()
            } else {
                saveWindow("guide-\(lesson.rawValue)", in: folder)
                navigation.addSheetPresented = false
            }
            try? await Task.sleep(for: .seconds(0.8))
        }
        // No lesson card over the Monday card.
        NoopLessonCard.pictured = nil
        NotificationCenter.default.post(name: NoopLessonCard.changed, object: nil)
        try? await Task.sleep(for: .seconds(1))
        if let y = stackOffset, let scroll = pageScrollView() {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
            try? await Task.sleep(for: .seconds(1))
        }
        saveWindow("ages-week-card", in: folder)
        navigation.push(.inbox)
        try? await Task.sleep(for: .seconds(1.5))
        saveWindow("ages-week-card-overview", in: folder)
        navigation.closeOverview()
        try? await Task.sleep(for: .seconds(1))
        navigation.push(.settings)
        try? await Task.sleep(for: .seconds(1))
        navigation.push(.settingsAbout)
        try? await Task.sleep(for: .seconds(1.5))
        saveWindow("guides-row", in: folder)
        navigation.select(tab: .today)
        try? await Task.sleep(for: .seconds(1))
        for (key, value) in zip(keys, before) {
            if let value { store?.set(value, forKey: key) } else { store?.removeObject(forKey: key) }
        }
        NoopLessonCard.picturing = false
    }

    /// `--noop-auto-edit`: Today's page editor, step by step, as the wearer's touches do it. Posted with the step's
    /// name: `enter`, `drag`, `remove`, `add-sheet`, `add`, `save`, `restore`, `leave`. Heard only by Today's sections and its Add
    /// sheet, and only with this launch argument (`NoopAutoEditListener`).
    nonisolated static let pageEditStep = Notification.Name("noop.auto.pageEdit")
    nonisolated static let editsPage = CommandLine.arguments.contains("--noop-auto-edit")

    /// `--noop-auto-edit`: Today goes into edit mode, one section is carried two places down and dropped, one is
    /// removed, the Add sheet opens, rests three seconds, glides once down its list, adds a section, and the page
    /// leaves edit mode as Save does; the wearer's own order is then put back, and a second edit leaves as Cancel does. One `PERF-FRAMES edit-<step>`
    /// line and one picture (`tmp/shots/edit-<step>.jpg`) per step. A step that found nothing to act on prints
    /// `EDIT-MISSING <step>` (`NoopEditableSections.autoEdit`).
    private static func pageEdit() async {
        let folder = shotsFolder()
        let navigation = NoopNavigation.app
        // Today's overview holds a second copy of the page; only the page itself must answer.
        navigation.closeOverview()
        open("today")
        try? await Task.sleep(for: .seconds(2))
        if let scroll = pageScrollView() {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: -scroll.adjustedContentInset.top), animated: false)
        }
        try? await Task.sleep(for: .seconds(1))
        mark("edit")
        func step(_ step: String, wait: Double) async {
            let name = "edit-" + step
            mark(name)
            let watch = FrameWatch()
            NotificationCenter.default.post(name: pageEditStep, object: step)
            try? await Task.sleep(for: .seconds(wait))
            note(watch.report(name))
            saveWindow(name, in: folder)
        }
        await step("enter", wait: 1.5)
        await step("drag", wait: 2.5)
        await step("remove", wait: 1.5)
        await step("add-sheet", wait: 2.5)
        // The sheet at rest, nothing touched: run with `--noop-loops-log` or `--noop-body-log` to see what still draws.
        mark("edit-sheet-rest")
        let rest = FrameWatch()
        try? await Task.sleep(for: .seconds(3))
        note(rest.report("edit-sheet-rest"))
        mark("edit-sheet-glide")
        if let scroll = pageScrollView(frontmost: true) {
            let watch = FrameWatch()
            await Glide(scroll, by: 900, seconds: 1.2).run()
            try? await Task.sleep(for: .seconds(1))
            note(watch.report("edit-sheet-glide"))
            saveWindow("edit-sheet-glide", in: folder)
            // The whole list, as a thumb reads it: a flick, a stop long enough for the previews to build, down to the
            // end and back up. A line per stop, with where the list stands and how tall it is by then.
            for (way, sign) in [("down", 1.0), ("up", -1.0)] {
                for stop in 1...24 {
                    let y = scroll.contentOffset.y, end = scroll.contentSize.height - scroll.bounds.height
                    guard sign > 0 ? y < end - 4 : y > 4 else { break }
                    let name = "edit-sheet-\(way)-\(stop)"
                    mark(name)
                    let watch = FrameWatch()
                    await Glide(scroll, by: sign > 0 ? min(650, end - y) : -min(650, y), seconds: 0.45).run()
                    try? await Task.sleep(for: .milliseconds(650))
                    note(watch.report(name))
                    note("EDIT-SHEET \(name) at \(Int(scroll.contentOffset.y)) of \(Int(scroll.contentSize.height))")
                }
            }
            saveWindow("edit-sheet-top", in: folder)
        } else {
            note("EDIT-MISSING sheet-glide")
        }
        await step("add", wait: 2)
        await step("save", wait: 2)
        await step("restore", wait: 1.5)
        await step("enter", wait: 1.5)
        await step("leave", wait: 1.5)
    }

    /// Writes one line to the marks and the error stream, for a step's own finding.
    static func autoNote(_ line: String) { note(line) }

    /// Posted with a tile's name to open that tile's sheet on Today as a tap does, and with nothing to close it.
    nonisolated static let tileSheet = Notification.Name("noop.auto.tileSheet")

    /// `--noop-auto-shots`: a sheet a page holds in its own state, asked for by name (`sheet-...` in `shots()`), and
    /// nil to close them all. The views that own the sheets listen to `shotSheets`, which without the argument is
    /// empty, so their listeners cost nothing.
    nonisolated static let shotSheet = Notification.Name("noop.auto.shotSheet")
    static let shotSheets: AnyPublisher<String?, Never> = CommandLine.arguments.contains("--noop-auto-shots")
        ? NotificationCenter.default.publisher(for: shotSheet).map { $0.object as? String }.eraseToAnyPublisher()
        : Empty<String?, Never>().eraseToAnyPublisher()

    /// `--noop-auto-sheet-motion`: Today's Heart and Calories tile sheets, each opened twice. Where the sheet is
    /// on screen is read every 8 ms for 1.2 s from the ask and printed as `SHEET-MOTION <name> <ms> top height`,
    /// only when it moved: a sheet that shakes as it opens shows as a top or a height that goes back. Then one
    /// `PERF-FRAMES heart1-open` line per open.
    private static func sheetMotion() async {
        open("today")
        try? await Task.sleep(for: .seconds(4))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) else { return }
        for tile in ["heart", "calories"] {
            for pass in 1...2 {
                let start = CACurrentMediaTime()
                var lines: [String] = []
                var last = CGRect.null
                // Its frames too, for a floating sheet's first open against the next (the reads below add a little).
                let watch = FrameWatch()
                NotificationCenter.default.post(name: tileSheet, object: tile)
                while CACurrentMediaTime() - start < 1.2 {
                    if let layer = window.rootViewController?.presentedViewController?.view.layer.presentation(),
                       let root = window.layer.presentation() {
                        let frame = layer.convert(layer.bounds, to: root)
                        if last.isNull || abs(frame.minY - last.minY) > 0.2 || abs(frame.height - last.height) > 0.2 {
                            lines.append(String(format: "SHEET-MOTION %@%d %4.0f ms  top %6.1f  height %6.1f", tile, pass,
                                                (CACurrentMediaTime() - start) * 1000, frame.minY, frame.height))
                            last = frame
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(8))
                }
                lines.forEach(note)
                note(watch.report("\(tile)\(pass)-open"))
                NotificationCenter.default.post(name: tileSheet, object: nil)
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    /// `--noop-auto-trends-early`: Trends opened on the first frame of a cold launch, before its load has run, with a
    /// picture 1.5 s later and one after the load (`trends-early.jpg`, `trends-late.jpg` in `tmp/shots`). The two
    /// must match: the page draws its last values at once (`NoopTrendsSnapshot`).
    private static func trendsEarly() async {
        let folder = shotsFolder()
        while launchMarks?.contains("first-frame") == false { try? await Task.sleep(for: .milliseconds(20)) }
        open("trends")
        try? await Task.sleep(for: .milliseconds(1500))
        saveWindow("trends-early", in: folder)
        launchMark("trends-early-picture")
        try? await Task.sleep(for: .seconds(9))
        saveWindow("trends-late", in: folder)
    }

    /// Posted to open the exercise library ("library") or the custom exercise sheet ("custom") over Today, or
    /// to close it (nil) (`NoopVerifiedAppShell`).
    nonisolated static let exercisePicker = Notification.Name("noop.auto.exercisePicker")

    /// `--noop-auto-picker`: the exercise library opened over Today, pictured at rest and with its list
    /// scrolled, with the frames of five glides down its list, then the custom exercise sheet at rest and scrolled (`tmp/shots`). No page route reaches them
    /// without a routine or a live lift.
    private static func pickerShot() async {
        let folder = shotsFolder()
        for (sheet, name) in [("library", "exercise-picker"), ("custom", "exercise-custom")] {
            NotificationCenter.default.post(name: exercisePicker, object: sheet)
            try? await Task.sleep(for: .seconds(2))
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            try? await Task.sleep(for: .seconds(1))
            saveWindow(name, in: folder)
            pageScrollView(frontmost: true)?.setContentOffset(CGPoint(x: 0, y: 330), animated: false)
            try? await Task.sleep(for: .seconds(1))
            saveWindow(name + "-scrolled", in: folder)
            // The library's list is hundreds of rows under a fade: its frames go in the report.
            if sheet == "library", let scroll = pageScrollView(frontmost: true) { await glide(scroll, [1, 1, 1, -1, -1]) }
            NotificationCenter.default.post(name: exercisePicker, object: nil)
            try? await Task.sleep(for: .seconds(1))
        }
    }

    /// A fresh `tmp/shots` folder for one run's pictures.
    private static func shotsFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shots")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The key window as a small JPEG in `folder`.
    private static func saveWindow(_ name: String, in folder: URL) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? image.jpegData(compressionQuality: 0.7)?.write(to: folder.appendingPathComponent(name + ".jpg"))
    }

    /// `--noop-auto-overview-frames`: the overview opened and closed at a twentieth of its speed, eight pictures of
    /// each in `tmp/shots`, to read the motion on the Mac.
    private static func overviewFrames() async {
        let folder = shotsFolder()
        func save(_ name: String) { saveWindow(name, in: folder) }
        open("today")
        try? await Task.sleep(for: .seconds(4))
        overviewSpeed = 0.05
        let navigation = NoopNavigation.app
        save("a0")
        navigation.push(.inbox)
        for i in 1...8 {
            try? await Task.sleep(for: .seconds(0.7))
            save("a\(i)")
        }
        try? await Task.sleep(for: .seconds(1))
        save("b0")
        navigation.closeOverview()
        for i in 1...8 {
            try? await Task.sleep(for: .seconds(0.7))
            save("b\(i)")
        }
        overviewSpeed = 1
    }

    /// The time between frames while Aura animates by itself, read on the main thread from its creation to
    /// `report`: a late callback is a frame the main thread missed. Needs no recording (10 Dec 2026: the Mac had
    /// no disk left for Instruments to save one).
    @MainActor
    private final class FrameWatch: NSObject {
        private var gaps: [Double] = []
        private var last: CFTimeInterval = 0
        private var frame: Double = 0
        private var link: CADisplayLink?
        /// Made just before the trigger; the first callback after it comes once the main thread is free again.
        private let start = CACurrentMediaTime()
        private var first: Double?

        override init() {
            super.init()
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        @objc private func step(_ link: CADisplayLink) {
            if first == nil { first = (CACurrentMediaTime() - start) * 1000 }
            if last != 0 { gaps.append((link.timestamp - last) * 1000) }
            last = link.timestamp
            frame = (link.targetTimestamp - link.timestamp) * 1000
        }

        /// Ends the watch. `to-first-frame` is the time from the trigger to the first frame after it (the work the
        /// trigger itself does); `first-400ms` is the motion; the rest of the window is the page at rest after it.
        func report(_ name: String) -> String {
            link?.invalidate()
            link = nil
            var early: [Double] = [], sum = 0.0
            for gap in gaps where sum < 400 { early.append(gap); sum += gap }
            let late = gaps.filter { $0 > frame * 1.5 }
            return String(format: "PERF-FRAMES %@ frame %.1f ms  to-first-frame %.0f ms  first-400ms: frames %d worst %.0f ms  all: late %d  over-33ms %d  worst %.0f ms  stalled %.0f ms",
                          name, frame, first ?? 0, early.count, early.max() ?? 0, late.count, gaps.filter { $0 > 33.4 }.count,
                          gaps.max() ?? 0, late.reduce(0) { $0 + $1 - frame })
        }
    }

    private static func sheets() async {
        open("today")
        try? await Task.sleep(for: .seconds(2))
        let navigation = NoopNavigation.app
        // Each sheet's first open is the cold one; Heart and Stress open again warm.
        for (i, route) in ["heart", "stress", "energy", "heart", "stress"].enumerated() {
            let name = "sheet\(i + 1)-\(route)"
            mark(name)
            var watch = FrameWatch()
            open(route)
            try? await Task.sleep(for: .seconds(2))
            note(watch.report(name + "-open"))
            watch = FrameWatch()
            switch route {
            case "heart": navigation.heartSheetPresented = false
            case "stress": navigation.stressSheetPresented = false
            default: navigation.energySheetPresented = false
            }
            try? await Task.sleep(for: .seconds(1))
            note(watch.report(name + "-close"))
        }
    }

    /// `--noop-auto-fasting-sheet`: the Fasting sheet over Today, opened as Today's fasting card opens it and closed as
    /// its swipe down does, twice (the first open is the cold one), with the `PERF-FRAMES` lines `--noop-auto-sheets`
    /// prints: `sheet1-fasting-open`, `sheet1-fasting-close`, `sheet2-...`. Apart from `--noop-auto-sheets`, whose
    /// marks are a baseline. With `--noop-fasting-demo <state>` the sheet opens on that state.
    private static func fastingSheet() async {
        open("today")
        try? await Task.sleep(for: .seconds(2))
        let navigation = NoopNavigation.app
        for i in 1...2 {
            let name = "sheet\(i)-fasting"
            mark(name)
            var watch = FrameWatch()
            navigation.push(.fasting)
            try? await Task.sleep(for: .seconds(2))
            note(watch.report(name + "-open"))
            watch = FrameWatch()
            navigation.fastingSheetPresented = false
            try? await Task.sleep(for: .seconds(1))
            note(watch.report(name + "-close"))
        }
    }

    /// The tallest scroll view under `view` that has more to show than fits.
    private static func tallestScroll(in view: UIView) -> UIScrollView? {
        var best: UIScrollView?
        func walk(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.01 else { return }
            if let scroll = v as? UIScrollView, scroll.contentSize.height > scroll.bounds.height + 1,
               scroll.bounds.height > (best?.bounds.height ?? 0) {
                best = scroll
            }
            v.subviews.forEach(walk)
        }
        walk(view)
        return best
    }

    /// The `noop://open/<route>` link the UI test opens, handed to the shell as `onOpenURL` hands it.
    private static func open(_ route: String) {
        guard let url = URL(string: "noop://open/\(route)") else { return }
        NotificationPresenter.shared.deliver(url)
    }

    /// The launch's own marks, each written once, and only in a recording (a self-driving path was asked for).
    private static var launchMarks: Set<String>?

    static func launchMark(_ name: String) {
        guard launchMarks?.insert(name).inserted == true else { return }
        mark(name)
    }

    /// The first page is laid out (`shell-appear`), then on the display (`first-frame`).
    static func firstFrameMarks() {
        guard launchMarks != nil else { return }
        launchMark("shell-appear")
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { launchMark("first-frame") } }
    }

    private static func processStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        sysctl(&query, 4, &info, &size, nil, 0)
        let started = info.kp_proc.p_starttime
        return Double(started.tv_sec) + Double(started.tv_usec) / 1_000_000
    }

    private static func note(_ line: String) {
        fputs(line + "\n", stderr)
        let old = (try? String(contentsOf: marks, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: marks, atomically: true, encoding: .utf8)
    }

    /// The app's memory as iOS counts it against the limit.
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private static func mark(_ name: String) {
        let line = String(format: "PERF-PATH %.3f %@\n", Date().timeIntervalSince1970, name)
        fputs(line, stderr)
        fputs(String(format: "NOOP-MEM %.0f MB at %@\n", footprintMB(), name), stderr)
        // The process's CPU time so far: the difference between two marks is the work done between them.
        fputs(String(format: "NOOP-CPU %.2f s at %@\n", Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9, name), stderr)
        let old = (try? String(contentsOf: marks, encoding: .utf8)) ?? ""
        try? (old + line).write(to: marks, atomically: true, encoding: .utf8)
    }

    /// The tallest scroll view on screen: the page in front. Hidden tabs keep theirs, at no opacity.
    private static func pageScrollView(frontmost: Bool = false) -> UIScrollView? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        guard let window = scene?.windows.first(where: \.isKeyWindow) else { return nil }
        var best: UIScrollView?
        func walk(_ view: UIView) {
            guard !view.isHidden, view.alpha > 0.01 else { return }
            // Views are walked back to front, so the last one found is the sheet's when a sheet is open.
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height + 200,
               frontmost || scroll.bounds.height > (best?.bounds.height ?? 0) {
                best = scroll
            }
            view.subviews.forEach(walk)
        }
        walk(window)
        return best
    }

    /// One glide: the offset moves along an ease-out curve, a step per frame, as a flick does.
    @MainActor
    private final class Glide: NSObject {
        private let scroll: UIScrollView
        private let from: CGFloat
        private let to: CGFloat
        private let seconds: Double
        private var started: CFTimeInterval = 0
        private var last: CFTimeInterval = 0
        private var done: CheckedContinuation<Void, Never>?
        /// Time between frames over every glide, in ms, and the screen's frame time. Instruments records no
        /// frames for a page that scrolls itself (8 Dec 2026: 0 rows, twice), so the glide counts its own.
        private static var gaps: [Double] = []
        private static var frame: Double = 0

        static func report() -> String {
            let late = gaps.filter { $0 > frame * 1.5 }
            return String(format: "PERF-FRAMES frame %.1f ms  frames %d  late %d  over-33ms %d  over-100ms %d  worst %.0f ms  stalled %.0f ms",
                          frame, gaps.count, late.count, gaps.filter { $0 > 33.4 }.count, gaps.filter { $0 > 100 }.count,
                          gaps.max() ?? 0, late.reduce(0) { $0 + $1 - frame })
        }

        init(_ scroll: UIScrollView, by distance: CGFloat, seconds: Double) {
            self.scroll = scroll
            self.seconds = seconds
            from = scroll.contentOffset.y
            let last = max(0, scroll.contentSize.height - scroll.bounds.height)
            to = min(max(0, from + distance), last)
        }

        func run() async {
            await withCheckedContinuation { continuation in
                done = continuation
                let link = CADisplayLink(target: self, selector: #selector(step))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
                link.add(to: .main, forMode: .common)
            }
        }

        @objc private func step(_ link: CADisplayLink) {
            if started == 0 { started = link.timestamp }
            if last != 0 { Self.gaps.append((link.timestamp - last) * 1000) }
            last = link.timestamp
            Self.frame = (link.targetTimestamp - link.timestamp) * 1000
            let t = min(1, (link.timestamp - started) / seconds)
            let eased = 1 - pow(1 - t, 3)
            scroll.contentOffset.y = from + (to - from) * eased
            if t >= 1 {
                link.invalidate()
                done?.resume()
                done = nil
            }
        }
    }
}

/// `--noop-body-log`: prints every write to the standard settings, by key, and whether it changed the value.
extension UserDefaults {
    @objc dynamic func noopLogged_setObject(_ value: Any?, forKey key: String) {
        if self === UserDefaults.standard { print("DEFAULTS set \(key) same=\((object(forKey: key) as? NSObject) == (value as? NSObject))") }
        noopLogged_setObject(value, forKey: key)
    }
    @objc dynamic func noopLogged_removeObject(forKey key: String) {
        if self === UserDefaults.standard { print("DEFAULTS remove \(key) had=\(object(forKey: key) != nil)") }
        noopLogged_removeObject(forKey: key)
    }
    static func noopLogWrites() {
        let pairs: [(Selector, Selector)] = [
            (#selector(UserDefaults.set(_:forKey:) as (UserDefaults) -> (Any?, String) -> Void), #selector(noopLogged_setObject(_:forKey:))),
            (#selector(UserDefaults.removeObject(forKey:)), #selector(noopLogged_removeObject(forKey:)))]
        for (a, b) in pairs {
            if let m1 = class_getInstanceMethod(UserDefaults.self, a), let m2 = class_getInstanceMethod(UserDefaults.self, b) {
                method_exchangeImplementations(m1, m2)
            }
        }
    }
}
