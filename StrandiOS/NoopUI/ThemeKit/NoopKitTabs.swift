import SwiftUI

// MARK: - A tab bar where the selected tab stands in its own light

/// A round light behind the icon and a short line at the bar's foot.
struct NoopKitTabLight: View {
    let color: Color

    var body: some View {
        RadialGradient(stops: [.init(color: color.opacity(0.42), location: 0), .init(color: color.opacity(0.25), location: 0.42),
                               .init(color: color.opacity(0.06), location: 0.76), .init(color: color.opacity(0), location: 1)],
                       center: .center, startRadius: 0, endRadius: 40)
            .frame(width: 80, height: 80).offset(y: -9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) { Capsule().fill(color).frame(width: 18, height: 2.5).offset(y: 2) }
            .allowsHitTesting(false)
    }
}
