import SwiftUI
import UIKit
import StrandDesign

/// A drawing that never stops moving, hosted in a view graph of its own.
///
/// A clock inside a page marks that page changed on every tick: SwiftUI walks the page's graph, lays its
/// scroll view out again and updates its layers 30 times a second, for a drawing a few hundred points
/// wide. Measured on a phone on 2 Dec 2026: the main thread was 54 % busy with Today at rest. Here the
/// clock belongs to a small graph that holds the drawing alone, so a tick redraws the drawing and the
/// page is not touched.
///
/// Use it for a drawing whose own cost is small next to its page's: the moving rings, Svea's orb. The
/// Trends orb gains nothing from it (its cost is its own blurred layers, and its embers drift past any
/// frame a host would clip them to).
///
/// Give it a fixed frame. It stops with its page (`noopPageHidden`) and when it is scrolled out of view.
/// A share card is drawn by `ImageRenderer`, which cannot draw a hosted view: there the drawing is built
/// in place, and it holds still anyway (`noopDrawFinished`).
struct NoopOwnGraph<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @Environment(\.noopDrawFinished) private var drawFinished
    @Environment(\.noopReturning) private var returning
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.noopOnSheet) private var onSheet
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var onScreen = true

    var body: some View {
        if drawFinished {
            content()
        } else {
            NoopOwnGraphHost(root: NoopOwnGraphRoot(content: content(), returning: returning,
                                                    hidden: pageHidden || !onScreen, onSheet: onSheet,
                                                    locale: locale, typeSize: typeSize))
                .modifier(NoopSlotVisibility(onScreen: $onScreen))
        }
    }
}

/// The hosted drawing with the page's values handed in: an environment does not cross into another graph.
private struct NoopOwnGraphRoot<Content: View>: View {
    let content: Content
    let returning: Bool
    let hidden: Bool
    let onSheet: Bool
    let locale: Locale
    let typeSize: DynamicTypeSize

    var body: some View {
        content
            .environment(\.noopReturning, returning)
            .environment(\.noopPageHidden, hidden)
            .environment(\.noopOnSheet, onSheet)
            .environment(\.locale, locale)
            .environment(\.dynamicTypeSize, typeSize)
    }
}

private struct NoopOwnGraphHost<Root: View>: UIViewControllerRepresentable {
    let root: Root

    func makeUIViewController(context: Context) -> UIHostingController<Root> {
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        // Taps belong to the page: the drawing is often a button's label.
        host.view.isUserInteractionEnabled = false
        host.safeAreaRegions = []
        return host
    }

    func updateUIViewController(_ host: UIHostingController<Root>, context: Context) {
        host.rootView = root
    }
}
