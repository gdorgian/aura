#if os(iOS)
import Biscuit
import PhotosUI
import SwiftUI

// MARK: - The share studio
//
// The same sheet wherever Share is pressed. The pager leads with the cards that fit the moment (the
// subject's origin ranks them); "All styles" lays every card out by group. Underneath: the backdrop,
// the shape, and the ways out — Stories, Copy, Save, the system sheet, and a plain-text copy for an AI
// chat. Picking Photo opens the photo editor, where the card is dragged and pinched into place.

struct AuraShareSheet: View {
    let subject: AuraShareSubject
    @Environment(\.dismiss) private var dismiss
    @Environment(NoopLiveGlance.self) private var glance

    @State private var templates: [AuraShareTemplate] = []
    @State private var page: AuraShareTemplate?
    @AppStorage("aura.share.backdrop") private var backdropRaw = AuraShareBackdrop.clear.rawValue
    @AppStorage("aura.share.format") private var formatRaw = AuraShareFormat.story.rawValue
    @AppStorage("aura.share.mark") private var showMark = true
    /// The rings card's design; starts as the one on Today.
    @State private var ringStyle = NoopRingStyle.today
    /// The big ring's look; starts as the page the sheet was opened from is set up.
    @State private var look: NoopHeroFamily?
    @State private var photo: UIImage?
    /// The Map backdrop's pictures, one per card style and shape, each framing the route where that style
    /// keeps room for it.
    @State private var mapImages: [String: UIImage] = [:]
    @State private var overlayOffset: CGSize = .zero
    @State private var overlayScale: CGFloat = 1
    @State private var showsLive = false
    /// The empty state's companion, curious about the first day it will get to share.
    @State private var emptyBiscuit = BiscuitController(mood: .curious)
    /// The pulse frozen when the live chip was added, so the card does not change while it is shared.
    @State private var stampedBPM: Int?
    @State private var picking: PhotosPickerItem?
    @State private var choosingPhoto = false
    @State private var libraryOpen = false
    @State private var cameraOpen = false
    @State private var editorOpen = false
    /// The card you tap grows into the photo editor (11 Nov 2026).
    @Namespace private var zoom
    @State private var allOpen = false
    @State private var shareFile: URL?
    @State private var toast: String?
    @State private var exportTick = 0

    /// The photo itself is not kept between openings, so a remembered Photo choice reads as Clear until one is picked.
    private var backdrop: AuraShareBackdrop {
        // The recap is a finished picture of its own.
        if current == .recap { return .aura }
        let b = AuraShareBackdrop(rawValue: backdropRaw) ?? .clear
        if b == .photo && photo == nil { return .clear }
        if b == .map && !styled.sessionHasRoute { return .clear }
        return b
    }
    /// What the backdrop draws: the wearer's photo, or the map picture for the Map backdrop.
    private var backdropImage: UIImage? { image(for: current) }
    private func image(for t: AuraShareTemplate) -> UIImage? { backdrop == .map ? mapImages[mapKey(t)] : photo }
    private func mapKey(_ t: AuraShareTemplate) -> String { "\(t.rawValue)|\(formatRaw)" }
    private var format: AuraShareFormat { AuraShareFormat(rawValue: formatRaw) ?? .story }
    private var current: AuraShareTemplate { page ?? templates.first ?? .ringsRow }
    /// The subject in the look picked here, for every card drawn.
    private var styled: AuraShareSubject {
        var s = subject
        if let look { s.day?.look = look }
        return s
    }
    private var heroHasLooks: Bool {
        templates.contains(.hero) && [.recovery, .strain, .sleep].contains(AuraShareRanking.heroMetric(subject))
    }
    /// How many cards the pager calls "for this moment"; the rest are still in the pager after them.
    private static let recommended = 3

    var body: some View {
        VStack(spacing: 0) {
            NoopSheetHeader(title: "Share", subtitle: subject.moment, close: { dismiss() }) {
                if subject.recap == nil { NoopSheetAction(title: "All") { allOpen = true } }
            }
            .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.l)

            if templates.isEmpty {
                empty
            } else {
                pager
                controls
            }
        }
        .background(NoopCanvasFill())
        .overlay(alignment: .top) { toastView }
        .onAppear {
            templates = AuraShareRanking.rank(subject)
            if page == nil { page = templates.first }
            if look == nil { look = subject.day?.look }
            // A page in a look of its own starts the rings card in the same one.
            if look == .dials { ringStyle = .dials } else if look == .donut { ringStyle = .donuts }
        }
        .sensoryFeedback(.selection, trigger: page)
        .sensoryFeedback(.success, trigger: exportTick)
        .onChange(of: showsLive) { _, on in stampedBPM = on ? glance.heartRate : nil }
        .onChange(of: picking) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    usePhoto(image)
                }
                picking = nil
            }
        }
        .confirmationDialog("Put it on a photo", isPresented: $choosingPhoto, titleVisibility: .visible) {
            if AuraShareCamera.isAvailable { Button("Take Photo") { cameraOpen = true } }
            Button("Choose from Library") { libraryOpen = true }
            Button("Cancel", role: .cancel) {}
        }
        .photosPicker(isPresented: $libraryOpen, selection: $picking, matching: .images)
        .fullScreenCover(isPresented: $cameraOpen) {
            AuraShareCamera { image in
                cameraOpen = false
                if let image { usePhoto(image) }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $editorOpen) {
            // Read through the reader so the stamp keeps up with the strap; the sheet itself no longer
            // redraws for each new heart rate.
            NoopLiveBPMReader { _ in
                AuraSharePhotoEditor(template: current, subject: styled, photo: photo, showMark: showMark,
                                     liveBPM: glance.heartRate, ringStyle: ringStyle,
                                     offset: $overlayOffset, scale: $overlayScale, showsLive: $showsLive)
            }
            .zoomDestination(id: "card-\(current.rawValue)", namespace: zoom)
        }
        .sheet(isPresented: $allOpen) {
            AuraShareAllStyles(templates: templates, subject: styled, backdrop: backdrop, photo: backdropImage,
                               ringStyle: ringStyle, heroHasLooks: heroHasLooks) { t, style, chosenLook in
                if let style { ringStyle = style }
                if let chosenLook { look = chosenLook }
                noopWithAnimation(NoopMotion.pop) { page = t }
                allOpen = false
            }
            .noopSheet()
        }
    }

    // MARK: Pager

    private var pager: some View {
        GeometryReader { geo in
            let canvas = AuraShareCanvas.size(format)
            let k = min((geo.size.width - NoopSpace.xxl * 2) / canvas.width, (geo.size.height - 44) / canvas.height)
            VStack(spacing: NoopSpace.s) {
                TabView(selection: $page) {
                    ForEach(Array(templates.enumerated()), id: \.element) { i, t in
                        preview(t, scale: k, canvas: canvas)
                            .overlay(alignment: .topLeading) {
                                if i < Self.recommended {
                                    Text(i == 0 ? "BEST FIT" : "FOR THIS")
                                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2)
                                        .foregroundStyle(NoopHTMLColor.canvas)
                                        .padding(.horizontal, NoopSpace.xs).padding(.vertical, 3)
                                        .background(NoopHTMLColor.ink, in: Capsule())
                                        .padding(NoopSpace.xs)
                                        .opacity(i == 0 ? 1 : 0)
                                }
                            }
                            .tag(Optional(t))
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                if templates.count > 1 { dots }
            }
        }
        .padding(.top, NoopSpace.s)
    }

    private func preview(_ t: AuraShareTemplate, scale k: CGFloat, canvas: CGSize) -> some View {
        let radius = NoopRadius.panel
        return ZStack {
            if backdrop == .clear {
                AuraShareCheckerboard()
            }
            card(t)
                .scaleEffect(k, anchor: .center)
                .frame(width: canvas.width * k, height: canvas.height * k)
        }
        .frame(width: canvas.width * k, height: canvas.height * k)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
        .contentShape(Rectangle())
        .zoomSource(id: "card-\(t.rawValue)", namespace: zoom)
        .onTapGesture { if backdrop == .photo, photo != nil { editorOpen = true } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(t.name) card")
        .accessibilityAddTraits(backdrop == .photo && photo != nil ? .isButton : [])
        .accessibilityHint(backdrop == .photo && photo != nil ? "Opens the editor to place it on the photo" : "")
    }

    private func card(_ t: AuraShareTemplate) -> AuraShareCardView {
        AuraShareCardView(template: t, subject: styled, backdrop: backdrop, format: format, photo: image(for: t),
                          showMark: showMark, overlayOffset: backdrop == .photo ? overlayOffset : .zero,
                          overlayScale: backdrop == .photo ? overlayScale : 1,
                          liveBPM: backdrop == .photo && showsLive ? stampedBPM : nil, ringStyle: ringStyle)
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(templates) { t in
                Capsule()
                    .fill(t == current ? NoopHTMLColor.ink : Color.white.opacity(0.22))
                    .frame(width: t == current ? 16 : 6, height: 6)
            }
        }
        .noopAnimation(NoopMotion.quick, value: current)
        .frame(height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(current.name), card \((templates.firstIndex(of: current) ?? 0) + 1) of \(templates.count)")
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: NoopSpace.m) {
            if subject.recap == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: NoopSpace.xs) {
                        ForEach(AuraShareBackdrop.allCases.filter { $0 != .map || styled.sessionHasRoute }) { b in
                            NoopChip(title: b.name, systemImage: b.symbol, isOn: b == backdrop) { pick(b) }
                        }
                    }
                    .padding(.horizontal, NoopSpace.l)
                }
            }
            // Laid out on every page when the sheet has either choice, shown only on its own card, so paging
            // never resizes the preview; a sheet with neither (a workout) leaves no empty row.
            if templates.contains(.ringsRow) || heroHasLooks {
                ZStack {
                    choiceRow(on: current == .ringsRow) {
                        // First, so it is in view without scrolling the row.
                        weekChip
                        ForEach(NoopRingStyle.allCases) { s in
                            NoopChip(title: s.name, isOn: s == ringStyle) {
                                noopWithAnimation(NoopMotion.swap) { ringStyle = s }
                            }
                        }
                    }
                    choiceRow(on: current == .hero && heroHasLooks) {
                        ForEach(NoopHeroFamily.shareLooks) { f in
                            NoopChip(title: f.shareName, isOn: f == look) {
                                noopWithAnimation(NoopMotion.swap) { look = f }
                            }
                        }
                    }
                }
            }
            HStack(spacing: NoopSpace.s) {
                NoopTabs(options: AuraShareFormat.allCases.map { (label: $0.name, value: $0) },
                         selection: Binding(get: { format }, set: { formatRaw = $0.rawValue }))
                    .frame(maxWidth: 180)
                Spacer()
                if backdrop == .photo, photo != nil {
                    NoopActionButton(title: "Place", systemImage: "hand.draw", variant: .secondary, size: .small,
                                     fullWidth: false) { editorOpen = true }
                }
                NoopChip(title: "Aura mark", systemImage: "checkmark.seal", isOn: showMark) { showMark.toggle() }
            }
            .padding(.horizontal, NoopSpace.l)
            actions
        }
        .padding(.top, NoopSpace.m)
        .padding(.bottom, NoopSpace.l)
    }

    /// The week in review, always in the row so it can be found (5 Nov 2026): it opens the Week card, or,
    /// greyed while the week has too few scored days, says how many it has.
    @ViewBuilder private var weekChip: some View {
        if let week = subject.week {
            NoopChip(title: "Week", systemImage: "calendar", isOn: false) {
                if week.isReady {
                    noopWithAnimation(NoopMotion.pop) { page = .week }
                } else {
                    show(Self.weekNeeds(week))
                }
            }
            .opacity(week.isReady ? 1 : 0.45)
            .accessibilityHint(week.isReady ? "Opens the week in review card" : Self.weekNeeds(week))
            Rectangle().fill(NoopHTMLColor.border).frame(width: 1, height: 18).accessibilityHidden(true)
        }
    }

    static func weekNeeds(_ week: AuraShareWeek) -> String {
        String(localized: "Needs \(AuraShareWeek.minScoredDays) scored days, you have \(week.scoredDays).")
    }

    private func choiceRow<Chips: View>(on: Bool, @ViewBuilder chips: () -> Chips) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: NoopSpace.xs) { chips() }
                .padding(.horizontal, NoopSpace.l)
        }
        .opacity(on ? 1 : 0)
        .allowsHitTesting(on)
        .accessibilityHidden(!on)
        .noopAnimation(NoopMotion.fade, value: on)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            if AuraShareExport.canShareToStories {
                actionItem("Stories", "camera.circle") { stories() }
            }
            actionItem("Copy", "doc.on.doc") { copy() }
            actionItem("Save", "arrow.down.to.line") { save() }
            if let shareFile {
                ShareLink(item: shareFile, message: Text(AuraShareText.summary(subject))) {
                    actionLabel("Share", "square.and.arrow.up")
                }
                .buttonStyle(NoopHTMLPressStyle())
            } else {
                actionLabel("Share", "square.and.arrow.up").opacity(0.4)
            }
            actionItem("For AI", "text.quote") {
                AuraShareExport.copy(text: AuraShareText.summary(subject))
                done("Summary copied. Paste it into any AI chat.")
            }
        }
        .padding(.horizontal, NoopSpace.s)
        .task(id: exportKey) { refreshFile() }
        .task(id: backdrop == .map ? mapKey(current) : nil) {
            let t = current, key = mapKey(t)
            guard backdrop == .map, mapImages[key] == nil, let route = styled.session?.route else { return }
            mapImages[key] = await AuraShareMap.image(route: route, size: AuraShareCanvas.size(format),
                                                      tint: AuraShareCardView.tint(t, styled), slot: .of(t))
        }
    }

    private func actionItem(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { actionLabel(title, symbol) }.buttonStyle(NoopHTMLPressStyle())
    }

    private func actionLabel(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(width: 52, height: 52)
                .background(Color.white.opacity(0.08), in: Circle())
                .overlay(Circle().strokeBorder(NoopHTMLColor.border, lineWidth: 1))
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: Empty

    private var empty: some View {
        VStack(spacing: NoopSpace.m) {
            Spacer()
            if NoopAISwitches.biscuitOn {
                BiscuitView(controller: emptyBiscuit).frame(width: 96, height: 96).biscuitReactions(emptyBiscuit)
            }
            Text("Nothing to share yet").font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular))
                .foregroundStyle(NoopHTMLColor.ink)
            Text("Wear your device tonight. Your first recovery, strain and sleep will be ready to share in the morning.")
                .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .multilineTextAlignment(.center).padding(.horizontal, NoopSpace.xxl)
            Spacer()
        }
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            Text(toast.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .padding(.horizontal, NoopSpace.m).frame(height: 40)
                .noopPopupGlass(Capsule())
                .padding(.top, NoopSpace.s)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    // MARK: Actions

    private var exportKey: String { "\(ringStyle.name)|\(current.rawValue)|\(backdropRaw)|\(formatRaw)|\(showMark)|\(photo != nil)|\(mapImages[mapKey(current)] != nil)|\(overlayOffset)|\(overlayScale)|\(showsLive)" }

    private func pick(_ b: AuraShareBackdrop) {
        if b == .photo, photo == nil { choosingPhoto = true; return }
        noopWithAnimation(NoopMotion.swap) { backdropRaw = b.rawValue }
    }

    private func usePhoto(_ image: UIImage) {
        photo = image.auraNormalised(maxSide: 2400)
        overlayOffset = .zero
        overlayScale = 1
        backdropRaw = AuraShareBackdrop.photo.rawValue
        // The picker or camera is still sliding away: a full-screen cover presented during that dismissal
        // is laid out without the safe area (its hint lands under the clock), so it opens once it is gone.
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            editorOpen = true
        }
    }

    private func rendered() -> UIImage? { AuraShareExport.render(card(current)) }

    private func refreshFile() {
        guard let image = rendered() else { shareFile = nil; return }
        shareFile = AuraShareExport.file(image, named: current.name)
    }

    private func copy() {
        guard let image = rendered() else { return }
        AuraShareExport.copy(image)
        done(backdrop == .clear ? "Sticker copied. Paste it on a story." : "Copied")
    }

    private func save() {
        guard let image = rendered() else { return }
        Task {
            do {
                try await AuraShareExport.save(image)
                done("Saved to Photos")
            } catch {
                show("Allow Photos access in Settings to save")
            }
        }
    }

    private func stories() {
        // Instagram takes the card as a sticker over the photo, or over the card's own colours.
        let stickerBackdrop: AuraShareBackdrop = backdrop == .photo || backdrop == .map ? .clear : backdrop
        let stickerCard = AuraShareCardView(template: current, subject: styled, backdrop: stickerBackdrop,
                                            format: format, showMark: showMark, ringStyle: ringStyle)
        guard let image = AuraShareExport.render(stickerCard) else { return }
        let tint = AuraShareCardView.tint(current, styled)
        AuraShareExport.shareToStories(sticker: image, background: backdrop == .photo || backdrop == .map ? backdropImage : nil,
                                       top: tint.opacity(0.6), bottom: NoopHTMLColor.canvas)
    }

    private func done(_ message: String) {
        exportTick += 1
        show(message)
    }

    private func show(_ message: String) {
        noopWithAnimation(NoopMotion.pop) { toast = message }
        Task {
            try? await Task.sleep(for: .seconds(2))
            noopWithAnimation(NoopMotion.fadeOut) { if toast == message { toast = nil } }
        }
    }
}

/// The grey-and-white squares that mean "transparent", behind a clear sticker's preview only.
struct AuraShareCheckerboard: View {
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 10
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0x1B201E)))
            for y in stride(from: 0, to: size.height, by: s) {
                for x in stride(from: 0, to: size.width, by: s) where (Int(x / s) + Int(y / s)).isMultiple(of: 2) {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(Color(hex: 0x242A27)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - All styles

/// Every card at a glance, grouped (Today, Session, Sleep, Streak), two to a row.
struct AuraShareAllStyles: View {
    let templates: [AuraShareTemplate]
    let subject: AuraShareSubject
    let backdrop: AuraShareBackdrop
    let photo: UIImage?
    let ringStyle: NoopRingStyle
    let heroHasLooks: Bool
    /// The card picked, with the ring design or look picked with it.
    let choose: (AuraShareTemplate, NoopRingStyle?, NoopHeroFamily?) -> Void
    @Environment(\.dismiss) private var dismiss

    private var groups: [(String, [AuraShareTemplate])] {
        var seen: [String] = []
        for t in templates where !seen.contains(t.group) { seen.append(t.group) }
        return seen.map { g in (g, templates.filter { $0.group == g }) }
    }

    var body: some View {
        VStack(spacing: 0) {
            NoopSheetHeader(title: "All styles", close: { dismiss() })
                .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.l)
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.xl) {
                    ForEach(groups, id: \.0) { group, items in
                        VStack(alignment: .leading, spacing: NoopSpace.s) {
                            NoopSectionHeader(group)
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: NoopSpace.s),
                                                GridItem(.flexible(), spacing: NoopSpace.s)], spacing: NoopSpace.s) {
                                ForEach(items) { t in
                                    // The rings card once per ring design, so every design can be seen and picked.
                                    if t == .ringsRow {
                                        ForEach(NoopRingStyle.allCases) { style in thumb(t, style: style) }
                                    } else if t == .hero && heroHasLooks {
                                        ForEach(NoopHeroFamily.shareLooks) { f in thumb(t, look: f) }
                                    } else {
                                        thumb(t)
                                    }
                                }
                            }
                        }
                    }
                    // The week in review is listed even before it can be drawn, so it can be found.
                    if let week = subject.week, !week.isReady {
                        VStack(alignment: .leading, spacing: NoopSpace.s) {
                            NoopSectionHeader("Week")
                            Label(AuraShareSheet.weekNeeds(week), systemImage: "calendar")
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                                .foregroundStyle(NoopHTMLColor.faint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(NoopSpace.m)
                                .background(NoopHTMLColor.card.opacity(0.6), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                        }
                    }
                }
                .padding(NoopSpace.l)
            }
        }
        .background(NoopCanvasFill())
    }

    private func thumb(_ t: AuraShareTemplate, style: NoopRingStyle? = nil, look: NoopHeroFamily? = nil) -> some View {
        let name = style.map { "\(t.name) · \($0.name)" } ?? look.map { "\(t.name) · \($0.shareName)" } ?? t.name
        var drawn = subject
        if let look { drawn.day?.look = look }
        return Button { choose(t, style, look) } label: {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                GeometryReader { geo in
                    let canvas = AuraShareCanvas.size(.story)
                    let k = geo.size.width / canvas.width
                    ZStack {
                        if backdrop == .clear { AuraShareCheckerboard() }
                        AuraShareCardView(template: t, subject: drawn, backdrop: backdrop, photo: photo,
                                          ringStyle: style ?? ringStyle)
                            .scaleEffect(k)
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
                .aspectRatio(9 / 16, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                    .strokeBorder(NoopHTMLColor.border, lineWidth: 1))
                Text(name.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("\(name) card")
    }
}

extension UIImage {
    /// Upright and no larger than `maxSide`, so a 48 MP photo neither rotates on export nor holds
    /// hundreds of megabytes while the card is placed.
    func auraNormalised(maxSide: CGFloat) -> UIImage {
        let k = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
#endif
