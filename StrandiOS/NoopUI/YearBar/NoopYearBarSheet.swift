#if os(iOS)
import SwiftUI

/// The January sheet: the best of last year, one bar, and a hold that locks it. The same page sets the first number of a
/// year begun without one, and moves the bar at a check-in.
struct NoopYearBarSheet: View {
    enum Purpose: Hashable, Identifiable {
        case january, number, move(String)
        var id: Self { self }
    }
    enum Step: Equatable { case opening, best, choose, more, direction, locked }

    let purpose: Purpose
    /// As it was when the sheet opened, so nothing changes under the finger.
    let read: NoopYearBarRead
    let close: () -> Void
    private let store = NoopYearBarStore.shared

    @State private var step: Step
    @State private var goal: YearBarGoal
    @State private var pick: Int
    /// Where the finger holds the bar, from the top; nil at rest.
    @State private var dragged: CGFloat?
    @State private var dragStart: CGFloat = 0
    /// A finger is on the bar. Let go of or taken away by the system, it resets.
    @GestureState private var dragging = false
    @State private var holding = false
    /// The months lit by the hold.
    @State private var months = 0
    /// How warm the sky is, and how far the sun is up.
    @State private var lit = 0.0
    @State private var sun = 0.0
    @State private var risen = false
    /// The months of the best page are up; only ever set, so they rise once.
    @State private var columnsUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(purpose: Purpose, read: NoopYearBarRead, start: Step? = nil, close: @escaping () -> Void) {
        self.purpose = purpose
        self.read = read
        self.close = close
        let offers = Self.offers(purpose, read)
        let first = offers.first { $0.goal == read.suggested } ?? offers.first
        _step = State(initialValue: start ?? (purpose == .january ? .opening : .choose))
        _goal = State(initialValue: first?.goal ?? .fullNights)
        _pick = State(initialValue: first.map(Self.middle) ?? 0)
        if start == .locked { _lit = State(initialValue: 1); _sun = State(initialValue: 1) }
    }

    private static func offers(_ purpose: Purpose, _ read: NoopYearBarRead) -> [NoopYearBarRead.Offer] {
        switch purpose {
        case .january: read.offers
        case .number: [read.standing?.number].compactMap { $0 }
        case .move: [read.standing?.checkIn?.move].compactMap { $0 }
        }
    }

    private static func middle(_ offer: NoopYearBarRead.Offer) -> Int {
        offer.heights.firstIndex { $0.kind == .you || $0.kind == .hold } ?? 0
    }

    private var offers: [NoopYearBarRead.Offer] { Self.offers(purpose, read) }
    private var offer: NoopYearBarRead.Offer? { offers.first { $0.goal == goal } }
    private var weekly: Bool { purpose == .january && read.tier == .week }
    private var moving: Bool { if case .move = purpose { true } else { false } }
    private var year: Int { read.today.year }

    var body: some View {
        GeometryReader { geo in
            let size = CGSize(width: geo.size.width, height: geo.size.height + geo.safeAreaInsets.bottom)
            let y = horizon(size)
            ZStack(alignment: .top) {
                // Under the finger the sky, the line and the number move as one, with no spring of their own.
                NoopDawnSky(size: size, horizon: y, lit: lit)
                    .noopAnimation(step == .locked ? NoopMotion.float : NoopMotion.glide, value: step)
                NoopYearSunrise(up: sun, horizon: y).opacity(sun > 0 ? 1 : 0)
                line.offset(y: y - 18)
                    .noopAnimation(step == .locked ? NoopMotion.float : NoopMotion.glide, value: step)
                page(size, horizon: y)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                if step == .choose || step == .locked, let offer { number(offer, size: size, horizon: y) }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
        }
        .ignoresSafeArea(edges: .bottom)
        .foregroundStyle(NoopHTMLColor.ink)
        .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk))
        // A hold or a drag on the bar is not a pull on the sheet.
        .interactiveDismissDisabled(holding || dragged != nil)
        .onChange(of: dragging) { _, on in if !on { noopWithAnimation(NoopMotion.finger) { dragged = nil } } }
    }

    // MARK: Where things stand

    private func horizon(_ size: CGSize) -> CGFloat {
        switch step {
        case .opening: return size.height * 0.526
        case .best: return size.height * 0.474
        case .more: return size.height * 0.866
        case .direction: return size.height * 0.369
        case .locked: return size.height * 0.506
        case .choose:
            if let dragged { return dragged }
            guard let offer, offer.heights.indices.contains(pick) else { return size.height * 0.506 }
            return slot(offer.heights[pick], size)
        }
    }

    /// Each height has its own place, whichever the bar rests on.
    private func slot(_ height: YearBarHeight, _ size: CGSize) -> CGFloat {
        switch height.kind {
        case .harder: size.height * 0.336
        case .you, .hold: size.height * 0.506
        case .easier: size.height * 0.609
        }
    }

    /// Where last year's line starts: closer under the lowest height on a short sheet, so the words keep their room.
    private func belowTop(_ size: CGSize) -> CGFloat { min(size.height * 0.69, max(size.height * 0.609 + NoopSpace.l, size.height - 277)) }

    /// The big number, smaller where the lines stand closer.
    private func numberSize(_ size: CGSize) -> CGFloat { min(NoopType.display, size.height * 0.103 - 8) }

    // MARK: The bar

    private var line: some View {
        ZStack {
            // No number yet, no whole line.
            Group { if step == .direction { NoopYearDash(color: NoopYearBarColor.light, width: 3, dash: [10, 8]) } else { NoopYearLine() } }
                .opacity(holding ? 0 : 1)
                .animation(NoopMotion.fade, value: holding)
            NoopYearLine(share: holding ? 1 : 0, tip: true)
                // Runs through the twelve months as long as the hold lasts. Kept under Reduce Motion: it is the hold's clock.
                .animation(holding ? .linear(duration: NoopYearBarHold.seconds) : NoopMotion.fade, value: holding)
                .opacity(holding ? 1 : 0)
        }
    }

    private func number(_ offer: NoopYearBarRead.Offer, size: CGSize, horizon y: CGFloat) -> some View {
        let locked = step == .locked
        let points = numberSize(size)
        let value = shownValue(offer, size)
        return Group {
            if let value, !offer.heights.isEmpty {
                Text(verbatim: weekly ? NoopYearBarText.plain(value) : NoopYearBarText.value(offer.goal, value))
                    .font(NoopHTMLFont.outfit200(points))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value))
                    .noopAnimation(NoopMotion.quick, value: value)
                    .lineLimit(1).minimumScaleFactor(0.4)
                    .scaleEffect(locked ? 1.3 : 1)
                    .frame(maxWidth: locked ? .infinity : min(size.width, 520) * 0.52, alignment: locked ? .center : .leading)
                    .frame(maxWidth: 520 - 2 * NoopSpace.gutter, alignment: .leading)
                    .padding(.horizontal, NoopSpace.gutter)
                    .offset(y: locked ? size.height * 0.15 : y - 13 - points)
                    // Reduce Motion: it changes place in a fade.
                    .id(reduceMotion && locked)
                    .transition(.opacity)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// What the bar stands for where it is: between two heights, the number between them.
    private func shownValue(_ offer: NoopYearBarRead.Offer, _ size: CGSize) -> Double? {
        guard offer.heights.indices.contains(pick) else { return nil }
        guard let y = dragged else { return offer.heights[pick].value }
        // Highest line first.
        let marks = offer.heights.map { (y: slot($0, size), value: $0.value) }.sorted { $0.y < $1.y }
        guard let high = marks.last(where: { $0.y <= y }), let low = marks.first(where: { $0.y >= y }), low.y > high.y else {
            return offer.heights[pick].value
        }
        let v = high.value + (low.value - high.value) * Double((y - high.y) / (low.y - high.y))
        return weekly ? v.rounded() : offer.goal == .distance ? (v / 5000).rounded() * 5000 : YearBarMath.toFive(v)
    }

    private func drag(_ offer: NoopYearBarRead.Offer, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($dragging) { _, on, _ in on = true }
            .onChanged { g in
                let ys = offer.heights.map { slot($0, size) }
                guard !holding, let top = ys.min(), let bottom = ys.max(), offer.heights.indices.contains(pick) else { return }
                if dragged == nil { dragStart = ys[pick] }
                let y = min(bottom, max(top, dragStart + g.translation.height))
                dragged = y
                let near = ys.indices.min { abs(ys[$0] - y) < abs(ys[$1] - y) } ?? pick
                if near != pick {
                    pick = near
                    click(near, of: ys.count)
                }
            }
    }

    /// Firmer the higher the bar.
    private func click(_ i: Int, of count: Int) {
        NoopHaptics.detent(strength: count > 1 ? 0.3 + 0.7 * Float(i) / Float(count - 1) : 0.6)
    }

    // MARK: Pages

    @ViewBuilder
    private func page(_ size: CGSize, horizon y: CGFloat) -> some View {
        let bottom = max(NoopSpace.l, NoopWindow.bottomInset + 6)
        ZStack(alignment: .top) {
            switch step {
            case .opening: opening(size, y, bottom)
            case .best: best(size, y, bottom)
            case .choose: choose(size, y, bottom)
            case .more: more(bottom)
            case .direction: directions(size, y, bottom)
            case .locked: lockedPage(size, y, bottom)
            }
        }
        .frame(height: size.height, alignment: .top)
        .transition(.opacity)
        .id(step)
    }

    /// The step changes in a fade, also under Reduce Motion; the horizon glides on its own.
    private func go(_ next: Step) { withAnimation(NoopMotion.swap) { step = next } }

    private func header(_ title: String) -> some View {
        NoopSheetHeader(title: title, close: close) { EmptyView() }
            .padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.l)
    }

    private func action(_ title: String, _ bottom: CGFloat, _ run: @escaping () -> Void) -> some View {
        NoopActionButton(title: title, action: run)
            .padding(.horizontal, NoopSpace.gutter).padding(.bottom, bottom)
    }

    // MARK: 1. The opening

    private func opening(_ size: CGSize, _ y: CGFloat, _ bottom: CGFloat) -> some View {
        ZStack(alignment: .top) {
            NoopYearArt(year: NoopYearBarText.year(year), width: min(size.width, 520) - 2 * NoopSpace.gutter, horizon: y, up: risen)
            HStack { NoopCloseButton(action: close); Spacer() }
                .noopSheetShoulder()
                .padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.l)
            VStack(spacing: NoopSpace.s) {
                Spacer(minLength: 0)
                Text("A new year, all yours.")
                    .font(NoopHTMLFont.outfit(NoopType.title2)).padding(.horizontal, NoopSpace.gutter).accessibilityAddTraits(.isHeader)
                Text("Pick one thing to hold on to. It takes a minute.")
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .padding(.horizontal, NoopSpace.gutter).padding(.bottom, NoopSpace.xxl)
                action(read.tier == .year && read.bests != nil ? String(localized: "Start with your best of \(NoopYearBarText.year(year - 1))")
                                                               : String(localized: "Set your bar"), bottom) {
                    go(read.tier == .direction ? .direction : read.bests != nil ? .best : .choose)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.top, y)
        }
        .frame(height: size.height, alignment: .top)
        // Up once, or already up and faded in.
        .onAppear { withAnimation(reduceMotion ? NoopMotion.fadeSlow : NoopMotion.float) { risen = true } }
    }

    // MARK: 2. Your best

    @ViewBuilder
    private func best(_ size: CGSize, _ y: CGFloat, _ bottom: CGFloat) -> some View {
        if let bests = read.bests, let month = bests.past.bestMonth {
            let count = bests.past.months[month]
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    header(String(localized: "Your best of \(NoopYearBarText.year(year - 1))"))
                    VStack(spacing: NoopSpace.xs) {
                        Text("\(NoopYearBarText.month(month).noopCapitalizedFirst) showed what you can do.")
                            .font(NoopHTMLFont.outfit(NoopType.title2)).minimumScaleFactor(0.7)
                            .accessibilityAddTraits(.isHeader)
                        Text(bests.goal.countsDays && bests.goal != .sessions
                             ? String(localized: "\(NoopYearBarText.amount(bests.goal, bests.limit, count)) out of \(YearBarDay.days(in: month + 1, of: year - 1))")
                             : NoopYearBarText.amount(bests.goal, bests.limit, count))
                            .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.m)
                    Spacer(minLength: NoopSpace.xxl)
                    NoopYearColumns(months: bests.past.months, highlight: month, label: NoopYearBarText.value(bests.goal, count),
                                    height: min(144, size.height * 0.16), top: count, up: columnsUp)
                        .padding(.horizontal, NoopSpace.gutter)
                }
                .frame(height: y)
                NoopYearMonths(gone: 12, only: month).padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.s)
                ScrollView {
                    VStack(spacing: NoopSpace.m) {
                        VStack(spacing: 0) {
                            if let night = bests.longestNight {
                                bestRow("bed.double.fill", String(localized: "Longest night"), NoopYearBarText.date(night.day),
                                        NoopDurationText.short(minutes: Int(night.value.rounded()), padMinutes: true))
                            }
                            if let steps = bests.mostSteps {
                                bestRow("figure.walk", String(localized: "Most steps in a day"), NoopYearBarText.date(steps.day), NoopYearBarText.plain(steps.value))
                            }
                            if let session = bests.longestSession {
                                bestRow("timer", String(localized: "Longest session"), "\(NoopYearBarText.date(session.day)), \(session.sport.noopLocalized)",
                                        NoopDurationText.short(minutes: Int(session.value.rounded()), padMinutes: true))
                            }
                        }
                        .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, NoopSpace.xxs)
                        .modifier(NoopStackSurface())
                        Text("All of this is already yours.")
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    .padding(.horizontal, NoopSpace.gutter).padding(.vertical, NoopSpace.m)
                }
                .scrollBounceBehavior(.basedOnSize)
                action(String(localized: "Set your bar"), bottom) { go(.choose) }
            }
            .task {
                try? await Task.sleep(for: .seconds(0.2))
                guard !Task.isCancelled else { return }
                columnsUp = true
                try? await Task.sleep(for: .seconds(reduceMotion ? 0 : NoopYearColumns.lastAfter))
                guard !Task.isCancelled else { return }
                NoopHaptics.play(.tick)
            }
        }
    }

    private func bestRow(_ symbol: String, _ title: String, _ detail: String, _ value: String) -> some View {
        HStack(spacing: NoopSpace.s) {
            NoopYearDisc(symbol: symbol)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                Text(detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: value).font(NoopHTMLFont.outfit(NoopType.title3)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    // MARK: 3. The bar

    @ViewBuilder
    private func choose(_ size: CGSize, _ y: CGFloat, _ bottom: CGFloat) -> some View {
        if let offer {
            let quiet = holding ? 0.0 : 1.0
            ZStack(alignment: .top) {
                // The whole stage takes the drag, so the bar is easy to catch.
                Color.clear.contentShape(Rectangle())
                    .frame(height: size.height * 0.42)
                    .offset(y: size.height * 0.25)
                    .gesture(drag(offer, size))
                    .accessibilityHidden(true)
                VStack(spacing: NoopSpace.m) {
                    header(moving ? String(localized: "Move your bar") : String(localized: "Set your bar"))
                    Text(title).font(NoopHTMLFont.outfit(NoopType.title3)).multilineTextAlignment(.center)
                        .lineLimit(2).minimumScaleFactor(0.7)
                        .padding(.horizontal, NoopSpace.gutter)
                        .accessibilityAddTraits(.isHeader)
                    if offers.count > 1 { chips(offer) }
                }
                .opacity(quiet)
                ForEach(offer.heights.indices, id: \.self) { i in
                    heightRow(offer, i, size: size).offset(y: slot(offer.heights[i], size) - 44).opacity(quiet)
                }
                caption(offer, size: size, y: y)
                below(offer, size, bottom).padding(.top, belowTop(size)).opacity(quiet)
                if holding { holdWords(size, y, bottom).transition(.opacity) }
                NoopYearBarHold(holding: Binding(get: { holding }, set: hold), month: { m in months = m }, done: lock)
                    .padding(.horizontal, NoopSpace.gutter).padding(.bottom, bottom)
                    .frame(height: size.height, alignment: .bottom)
            }
            .animation(NoopMotion.fade, value: holding)
        }
    }

    private var title: String {
        if case .number = purpose { return String(localized: "Your number is here.") }
        if moving { return String(localized: "What you have stays, whichever you choose.") }
        if weekly { return String(localized: "\(read.daysIn) days in. A good start.") }
        return String(localized: "What will you hold on to this year?")
    }

    private func hold(_ down: Bool) {
        holding = down
        if !down { months = 0 }
        guard !reduceMotion else { return }
        withAnimation(down ? .linear(duration: NoopYearBarHold.seconds) : NoopMotion.fade) { lit = down ? 0.11 : 0 }
    }

    private func chips(_ offer: NoopYearBarRead.Offer) -> some View {
        // The three of the first page, and the one picked from the list when it is another.
        let usual: [YearBarGoal] = [.fullNights, .sessions, .easyDays]
        let first = (usual + (usual.contains(goal) ? [] : [goal])).compactMap { g in offers.first { $0.goal == g } }
        return HStack(spacing: NoopSpace.xs) {
            ScrollView(.horizontal) {
                HStack(spacing: NoopSpace.xs) {
                    ForEach(first) { o in
                        chip(o.goal == goal, action: { choose(o.goal) }) {
                            Image(systemName: NoopYearBarText.symbol(o.goal)).font(.system(size: 14, weight: .semibold))
                            Text(verbatim: NoopYearBarText.chip(o.goal, o.limit)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        }
                    }
                }
                .padding(.leading, NoopSpace.gutter)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // Beside the row, not in it: in a longer language it would start off the screen.
            if offers.count > first.count {
                chip(false, action: { go(.more) }) { Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).frame(minHeight: 18) }
                    .accessibilityLabel("More goals")
            }
        }
        .padding(.trailing, NoopSpace.gutter)
    }

    private func chip<Label: View>(_ on: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            HStack(spacing: 6, content: label)
                .foregroundStyle(on ? NoopYearBarColor.gold : NoopHTMLColor.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(on ? NoopHTMLColor.warm.opacity(0.28) : Color.white.opacity(0.13), in: Capsule())
                .overlay { Capsule().strokeBorder(on ? NoopHTMLColor.warm.opacity(0.75) : .clear, lineWidth: 1) }
                .noopHitTarget()
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func choose(_ next: YearBarGoal) {
        guard let o = offers.first(where: { $0.goal == next }) else { return }
        NoopHaptics.play(.tick)
        noopWithAnimation(NoopMotion.glide) {
            goal = next
            pick = Self.middle(o)
        }
    }

    /// One height's line and words. The one the bar rests on keeps its place for VoiceOver and draws nothing.
    private func heightRow(_ offer: NoopYearBarRead.Offer, _ i: Int, size: CGSize) -> some View {
        let height = offer.heights[i], on = i == pick
        return Button {
            guard !on else { return }
            noopWithAnimation(NoopMotion.glide) { pick = i }
            click(i, of: offer.heights.count)
        } label: {
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                if !on {
                    HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                        Text(verbatim: NoopYearBarText.kind(height, moving: moving)).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        if let step = weekly ? nil : NoopYearBarText.step(height) {
                            Text(verbatim: step).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                                .minimumScaleFactor(0.75)
                        }
                        Spacer(minLength: NoopSpace.xs)
                        Text(verbatim: weekly ? NoopYearBarText.plain(height.value) : NoopYearBarText.value(offer.goal, height.value))
                            .font(NoopHTMLFont.outfit(NoopType.title3)).monospacedDigit().layoutPriority(1)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, NoopSpace.gutter)
                    Rectangle().fill(LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.5), .white.opacity(0.12)], startPoint: .leading, endPoint: .trailing))
                        .frame(height: 1)
                }
            }
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .highPriorityGesture(drag(offer, size))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: NoopYearBarText.spoken(offer, height, weekly: weekly, moving: moving)))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilitySortPriority(Double(i))
    }

    /// Beside the number: which height it is and what it counts.
    private func caption(_ offer: NoopYearBarRead.Offer, size: CGSize, y: CGFloat) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Spacer(minLength: 0)
            if offer.heights.indices.contains(pick), !holding {
                Text(verbatim: NoopYearBarText.kind(offer.heights[pick], moving: moving))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopYearBarColor.gold)
            }
            Text(verbatim: weekly ? NoopYearBarText.aWeek(offer.goal, offer.limit) : NoopYearBarText.inYear(offer.goal, offer.limit, year))
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .lineLimit(2).minimumScaleFactor(0.75)
        }
        .multilineTextAlignment(.trailing)
        .frame(width: min(size.width, 520) * 0.40, height: 74, alignment: .bottomTrailing)
        .padding(.trailing, NoopSpace.gutter)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .offset(y: y - 74 - 16)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// Last year as a dashed line, and what this height asks.
    private func below(_ offer: NoopYearBarRead.Offer, _ size: CGSize, _ bottom: CGFloat) -> some View {
        VStack(spacing: NoopSpace.s) {
            if let past = offer.past {
                VStack(spacing: 6) {
                    NoopYearDash()
                    HStack {
                        Text(past.isPace ? String(localized: "Your pace in \(NoopYearBarText.year(past.year))")
                                         : String(localized: "Your \(NoopYearBarText.year(past.year))"))
                        Spacer()
                        Text(verbatim: NoopYearBarText.value(offer.goal, past.total)).monospacedDigit()
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .padding(.horizontal, NoopSpace.gutter)
                    .accessibilityElement(children: .combine)
                }
            }
            // At large sizes the words scroll in what room there is, instead of pushing the button away.
            ViewThatFits(in: .vertical) {
                words(offer)
                ScrollView { words(offer) }.scrollBounceBehavior(.basedOnSize)
            }
            .padding(.horizontal, NoopSpace.gutter)
        }
        .padding(.bottom, bottom + 56 + NoopSpace.m)
        .frame(height: size.height - belowTop(size), alignment: .top)
    }

    private func words(_ offer: NoopYearBarRead.Offer) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if weekly {
                let known = offer.week.compactMap { $0 }
                // The strap off all week: nothing to say of it.
                if !known.isEmpty {
                    HStack(alignment: .center) {
                        Text("You already did \(known.filter { $0 }.count) of \(known.count).")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        NoopYearWeek(days: offer.week, today: read.today)
                    }
                }
                Text("On \(NoopYearBarText.date(read.numberDay)), your days so far turn this into a number for the whole year.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
            } else if offer.heights.indices.contains(pick) {
                let height = offer.heights[pick]
                if purpose == .january {
                    Text(verbatim: NoopYearBarText.asks(offer, height)).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                } else if let week = NoopYearBarText.perWeek(offer.goal, fromHere(height.value)) {
                    Text(verbatim: week).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                }
                Text(verbatim: [purpose == .january ? NoopYearBarText.monthly(offer, height) : nil, NoopYearBarText.rule(offer.goal, offer.limit)]
                    .compactMap { $0 }.joined(separator: " "))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoopSpace.cardPadding)
        .modifier(NoopStackSurface())
        .accessibilityElement(children: .combine)
    }

    /// What a bar asks of the weeks left.
    private func fromHere(_ bar: Double) -> Double {
        let left = YearBarDay.days(inYear: year) - read.today.ofYear + 1
        return YearBarMath.weekly(bar: bar, count: read.standing?.count ?? 0, daysLeft: left)
    }

    // MARK: 4. The hold

    private func holdWords(_ size: CGSize, _ y: CGFloat, _ bottom: CGFloat) -> some View {
        ZStack(alignment: .top) {
            NoopYearMonths(gone: months, now: min(11, months)).padding(.horizontal, NoopSpace.gutter).offset(y: y + 20)
            VStack(spacing: 6) {
                Text("Keep holding").font(NoopHTMLFont.outfit(NoopType.title3))
                Text("Let go and nothing is set.").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, NoopSpace.gutter)
            .padding(.bottom, bottom + 56 + NoopSpace.xxl)
            .frame(maxWidth: .infinity)
            .frame(height: size.height, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }

    private func lock() {
        guard let offer else { return }
        let height = offer.heights.indices.contains(pick) ? offer.heights[pick] : nil
        switch purpose {
        case .january: store.lock(offer, height: height, weekly: weekly)
        case .number: if let height { store.setNumber(height.value) }
        case .move(let key): store.checkedIn(key, bar: height?.value)
        }
        // Reduce Motion: the sun is up in a fade.
        withAnimation(reduceMotion ? NoopMotion.swap : NoopMotion.float) {
            step = .locked
            lit = 1
            sun = 1
        }
    }

    // MARK: 5. Locked

    private func lockedPage(_ size: CGSize, _ y: CGFloat, _ bottom: CGFloat) -> some View {
        ZStack(alignment: .top) {
            if let offer {
                VStack(spacing: NoopSpace.xs) {
                    if offer.heights.isEmpty {
                        Text(verbatim: NoopYearBarText.direction(offer.goal)).font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                    } else {
                        Color.clear.frame(height: numberSize(size) * 1.35)
                        Text(verbatim: weekly ? NoopYearBarText.aWeek(offer.goal, offer.limit) : NoopYearBarText.inYear(offer.goal, offer.limit, year))
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.top, size.height * 0.15)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: lockedSpoken(offer)))
                VStack(spacing: NoopSpace.s) {
                    Spacer(minLength: 0)
                    HStack(spacing: NoopSpace.s) {
                        Image(systemName: "lock.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(NoopYearBarColor.gold).accessibilityHidden(true)
                        Text("Locked in.").font(NoopHTMLFont.outfit(NoopType.title2)).accessibilityAddTraits(.isHeader)
                    }
                    Text(offer.heights.isEmpty || weekly ? String(localized: "Your number arrives on \(NoopYearBarText.date(read.numberDay)).")
                         : offer.goal == .fullNights ? String(localized: "Every full night adds one. A short night takes nothing away.")
                         : String(localized: "Each one is added. Nothing is ever taken away."))
                        .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 320)
                    Spacer(minLength: 0)
                    action(purpose == .january ? String(localized: "Start the year") : String(localized: "Carry on"), bottom, close)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, y + 70)
                .frame(height: size.height)
            }
        }
        .onAppear { UIAccessibility.post(notification: .screenChanged, argument: nil) }
    }

    private func lockedSpoken(_ offer: NoopYearBarRead.Offer) -> String {
        guard offer.heights.indices.contains(pick) else { return NoopYearBarText.direction(offer.goal) }
        let v = offer.heights[pick].value
        return weekly ? "\(NoopYearBarText.plain(v)) \(NoopYearBarText.aWeek(offer.goal, offer.limit))" : NoopYearBarText.amount(offer.goal, offer.limit, v)
    }

    // MARK: 3b. Something else

    private func more(_ bottom: CGFloat) -> some View {
        VStack(spacing: 0) {
            ZStack {
                HStack { NoopBackButton { go(.choose) }; Spacer() }
                Text("Something else").font(NoopHTMLFont.sheetTitle).tracking(-0.4).accessibilityAddTraits(.isHeader)
                    .lineLimit(2).minimumScaleFactor(0.8).padding(.horizontal, NoopCloseButton.side + NoopSpace.xs)
            }
            .frame(minHeight: NoopCloseButton.side)
            .noopSheetShoulder()
            .padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.l)
            ScrollView {
                VStack(spacing: NoopSpace.m) {
                    if read.tier == .year {
                        Text("Each number comes from your own year.")
                            .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    VStack(spacing: 0) {
                        ForEach(offers) { o in
                            moreRow(o)
                            if o.goal != offers.last?.goal { Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 48) }
                        }
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .modifier(NoopStackSurface())
                    Text("Tap one and it becomes your bar.").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, NoopSpace.gutter).padding(.top, NoopSpace.m).padding(.bottom, bottom)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func moreRow(_ o: NoopYearBarRead.Offer) -> some View {
        let best = o.goal == read.suggested
        return Button {
            choose(o.goal)
            go(.choose)
        } label: {
            HStack(spacing: NoopSpace.s) {
                NoopYearDisc(symbol: NoopYearBarText.symbol(o.goal))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: NoopYearBarText.name(o.goal, o.limit)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    if let past = o.past {
                        let had = String(localized: "\(NoopYearBarText.value(o.goal, past.total)) in \(NoopYearBarText.year(past.year))")
                        Text(verbatim: best ? "\(had) · \(String(localized: "For you"))" : had)
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    } else if best {
                        Text("For you").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let height = o.suggested {
                    Text(verbatim: NoopYearBarText.value(o.goal, height.value))
                        .font(NoopHTMLFont.outfit(NoopType.title3)).monospacedDigit()
                        .foregroundStyle(best ? NoopYearBarColor.gold : NoopHTMLColor.ink).lineLimit(1)
                }
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(o.goal == goal ? .isSelected : [])
    }

    // MARK: 9. A direction

    private func directions(_ size: CGSize, _ y: CGFloat, _ bottom: CGFloat) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                VStack(spacing: NoopSpace.s) {
                    NoopSheetHeader(title: String(localized: "Set your bar"), close: close) { EmptyView() }
                        .padding(.top, NoopSpace.l)
                    Text("Your first year with Aura.").font(NoopHTMLFont.outfit(NoopType.title2)).accessibilityAddTraits(.isHeader)
                        .minimumScaleFactor(0.7)
                    Text("Choose what you want more of. The number can wait.")
                        .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.inkSoft).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .frame(height: y)
                Text("Your number arrives on \(NoopYearBarText.date(read.numberDay))")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopYearBarColor.light)
                    .padding(.top, NoopSpace.m)
                ScrollView {
                    VStack(spacing: NoopSpace.m) {
                        VStack(spacing: 0) {
                            ForEach(offers) { o in
                                directionRow(o)
                                if o.goal != offers.last?.goal { Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.leading, 48) }
                            }
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .modifier(NoopStackSurface())
                        Text("Live your days. Aura reads them, and you set the bar from there.")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    .padding(.top, NoopSpace.l).padding(.bottom, NoopSpace.s)
                }
                .scrollBounceBehavior(.basedOnSize)
                .padding(.bottom, bottom + 56 + NoopSpace.s)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, NoopSpace.gutter)
            .opacity(holding ? 0 : 1)
            if holding { holdWords(size, y, bottom).transition(.opacity) }
            NoopYearBarHold(holding: Binding(get: { holding }, set: hold), month: { m in months = m }, done: lock)
                .padding(.horizontal, NoopSpace.gutter).padding(.bottom, bottom)
                .frame(height: size.height, alignment: .bottom)
        }
        .animation(NoopMotion.fade, value: holding)
    }

    private func directionRow(_ o: NoopYearBarRead.Offer) -> some View {
        let on = o.goal == goal
        return Button {
            NoopHaptics.play(.tick)
            goal = o.goal
        } label: {
            HStack(spacing: NoopSpace.s) {
                NoopYearDisc(symbol: NoopYearBarText.symbol(o.goal))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: NoopYearBarText.chip(o.goal, o.limit)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    Text(verbatim: NoopYearBarText.direction(o.goal)).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                NoopYearCheck(on: on)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Parts

/// The year as a rising sun: cut by the horizon, its light in the water below. Drawn as art, outside the type scale.
private struct NoopYearArt: View {
    let year: String
    let width: CGFloat
    let horizon: CGFloat
    let up: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Outfit's figures are about 2.1 times as wide as the type size for four of them, and 0.7 of it tall.
        let size = width / 2.12
        let below = up || reduceMotion ? size * 0.10 : size * 0.10 + 40
        ZStack(alignment: .top) {
            figures(size).offset(y: horizon - size * 0.985 + below)
                .frame(height: horizon, alignment: .top).clipped()
            // Its reflection: the same figures upside down, thinning away.
            figures(size)
                .scaleEffect(y: -1)
                .offset(y: -size * 0.275 - below)
                .frame(height: size * 0.5, alignment: .top).clipped()
                .mask(LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom))
                .offset(y: horizon + 3)
        }
        .frame(maxWidth: .infinity)
        .opacity(up ? 1 : reduceMotion ? 0 : 0.4)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func figures(_ size: CGFloat) -> some View {
        Text(verbatim: year).font(NoopHTMLFont.outfit200(size)).lineLimit(1).fixedSize()
            .foregroundStyle(LinearGradient(colors: [Color(hex: 0xFFF7E8), NoopYearBarColor.light, NoopYearBarColor.gold, NoopHTMLColor.warm],
                                            startPoint: .top, endPoint: .bottom))
    }
}

/// The sun coming over the bar as it locks.
private struct NoopYearSunrise: View {
    let up: Double
    let horizon: CGFloat

    var body: some View {
        NoopYearSun(radius: 70, up: up).offset(y: horizon - 70)
            .accessibilityHidden(true).allowsHitTesting(false)
    }
}

/// A gold symbol in a dark warm disc.
struct NoopYearDisc: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(NoopYearBarColor.gold)
            .frame(width: 36, height: 36)
            .background(NoopHTMLColor.warm.opacity(0.2), in: Circle())
            .accessibilityHidden(true)
    }
}

struct NoopYearCheck: View {
    let on: Bool

    var body: some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 22)).foregroundStyle(on ? NoopHTMLColor.warm : .white.opacity(0.35))
            .contentTransition(.symbolEffect(.replace))
            .accessibilityHidden(true)
    }
}

struct NoopYearDash: View {
    var color = Color.white.opacity(0.5)
    var width: CGFloat = 1
    var dash: [CGFloat] = [5, 5]

    var body: some View {
        GeometryReader { geo in
            Path { p in p.move(to: CGPoint(x: 0, y: width / 2)); p.addLine(to: CGPoint(x: geo.size.width, y: width / 2)) }
                .stroke(color, style: StrokeStyle(lineWidth: width, dash: dash))
        }
        .frame(height: width)
        .accessibilityHidden(true)
    }
}

/// The last seven days: done, not, or not measured.
private struct NoopYearWeek: View {
    let days: [Bool?]
    let today: YearBarDay

    var body: some View {
        HStack(spacing: 5) {
            ForEach(days.indices, id: \.self) { i in
                VStack(spacing: 4) {
                    Circle().fill(days[i] == true ? NoopYearBarColor.gold : .white.opacity(days[i] == nil ? 0.06 : 0.18)).frame(width: 12, height: 12)
                    Text(verbatim: NoopYearBarText.weekdayLetter(today.adding(i - days.count).weekday))
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
            }
        }
        .fixedSize()
        .accessibilityHidden(true)
    }
}
#endif
