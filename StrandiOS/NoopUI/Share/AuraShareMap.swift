#if os(iOS)
import SwiftUI
import MapKit

/// The Map backdrop: a still, dark picture of the session's streets with its route drawn on, made by
/// Apple's map snapshotter on the phone. A live map cannot be drawn into an exported image, so the card
/// carries this picture instead, and its own route shape steps aside for it.
enum AuraShareMap {
    /// Where on the card the route goes, as shares of its width and height: the room each layout keeps.
    struct Slot {
        var x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat
        static func of(_ t: AuraShareTemplate) -> Slot {
            switch t {
            case .route: Slot(x: 0.5, y: 0.42, width: 0.64, height: 0.33)
            case .session: Slot(x: 0.5, y: 0.53, width: 0.64, height: 0.26)
            // Figures stacked down the left: the route takes the right.
            case .stack: Slot(x: 0.74, y: 0.5, width: 0.36, height: 0.42)
            default: Slot(x: 0.5, y: 0.5, width: 0.5, height: 0.3)
            }
        }
    }

    /// The route already has the wearer's privacy cut applied by the caller.
    static func image(route: [RouteMath.LatLng], size: CGSize, tint: Color, slot: Slot) async -> UIImage? {
        let coords = route.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        guard coords.count >= 2 else { return nil }
        let options = MKMapSnapshotter.Options()
        options.size = size
        options.scale = 3
        options.mapType = .mutedStandard
        options.pointOfInterestFilter = .excludingAll
        options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        options.mapRect = framed(coords, in: size, slot: slot)
        guard let snap = try? await MKMapSnapshotter(options: options).start() else { return nil }
        let line = UIColor(tint)
        return UIGraphicsImageRenderer(size: size, format: format()).image { ctx in
            snap.image.draw(at: .zero)
            // A light wash, so the card's text reads over street names.
            UIColor.black.withAlphaComponent(0.22).setFill()
            ctx.fill(CGRect(origin: .zero, size: size), blendMode: .normal)   // plain fill() copies, blacking the map out
            let path = UIBezierPath()
            for (i, c) in coords.enumerated() {
                let p = snap.point(for: c)
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            let g = ctx.cgContext
            g.saveGState()
            g.setShadow(offset: .zero, blur: 10, color: line.withAlphaComponent(0.7).cgColor)
            line.setStroke()
            path.lineWidth = 5
            path.stroke()
            g.restoreGState()
        }
    }

    /// The map area that puts the route inside the slot, the card's shape kept.
    private static func framed(_ coords: [CLLocationCoordinate2D], in size: CGSize, slot: Slot) -> MKMapRect {
        let r = MKPolyline(coordinates: coords, count: coords.count).boundingMapRect
        let aspect = Double(size.width / size.height)
        let w = max(r.size.width / Double(slot.width), r.size.height / Double(slot.height) * aspect, 900)
        let h = w / aspect
        return MKMapRect(x: r.midX - w * Double(slot.x), y: r.midY - h * Double(slot.y), width: w, height: h)
    }

    private static func format() -> UIGraphicsImageRendererFormat {
        let f = UIGraphicsImageRendererFormat.default()
        f.scale = 3
        f.opaque = true
        return f
    }
}

/// Lets a layout leave out its own route shape when the backdrop already draws the route on a map.
private struct AuraShareRouteOnMapKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var auraShareRouteOnMap: Bool {
        get { self[AuraShareRouteOnMapKey.self] }
        set { self[AuraShareRouteOnMapKey.self] = newValue }
    }
}
#endif
