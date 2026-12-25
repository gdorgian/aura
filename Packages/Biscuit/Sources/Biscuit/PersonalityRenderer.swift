import CoreGraphics
import Accelerate
import Foundation

/// Draws Aura vector components and their animated transforms.
/// Coordinates are artboard points, with positive Y pointing down.
/// Accelerated three-box Gaussian blur approximates Rive's feather shading; vector geometry,
/// paint order, colors, clipping, and animated transforms remain native paths.
enum PersonalityRenderer {
    // NSCache performs its own synchronization; cached CGImages are immutable.
    private final class BlurCache: @unchecked Sendable {
        let images = NSCache<NSString, CGImage>()
        init() {
            images.totalCostLimit = 48 * 1024 * 1024
            images.countLimit = 96
        }
    }
    private static let blurCache = BlurCache()
    static func emptyBlurCache() { blurCache.images.removeAllObjects() }

    /// Paint order of the shapes, worked out once per asset: `drawOrder` is fixed art data, never
    /// animated, so sorting it again every frame would only cost time.
    private final class OrderCache: @unchecked Sendable {
        private let lock = NSLock()
        private var order: [Int] = []
        private var count = -1
        func order(for objects: [VectorObject]) -> [Int] {
            lock.lock(); defer { lock.unlock() }
            if count != objects.count {
                // Explicit order lets appended artwork keep stable object indices. Shapes without
                // drawOrder keep Rive's order, walked from the last imported shape.
                order = objects.indices.filter { objects[$0].type == "Shape" }.sorted {
                    let left = objects[$0].values["drawOrder"] ?? Double($0)
                    let right = objects[$1].values["drawOrder"] ?? Double($1)
                    return left == right ? $0 > $1 : left > right
                }
                count = objects.count
            }
            return order
        }
    }
    private static let orderCache = OrderCache()

    /// The art's tree, worked out once per asset like the paint order: which part sits in which, the
    /// paths each shape owns and the clips each shape falls under. Only the parts' values animate, never
    /// the tree, so walking it again every frame (942 parts) was most of Biscuit's drawing cost.
    final class Structure: @unchecked Sendable {
        let children: [Int: [Int]]
        let ancestors: [[Int]]
        let paths: [Int: [Int]]
        /// Each shape's clips, in component order, with the shapes that make up each clip.
        let clips: [Int: [(clip: Int, sources: [Int])]]

        init(objects: [VectorObject]) {
            let parent = objects.indices.map { Int(objects[$0].values["parentId"] ?? 0) }
            var children: [Int: [Int]] = [:]
            for index in objects.indices where index > 0 { children[parent[index], default: []].append(index) }
            let ancestors: [[Int]] = objects.indices.map { index in
                var result: [Int] = []
                var current = index
                while current > 0, objects.indices.contains(current), result.count < objects.count {
                    if result.contains(current) { break }
                    result.append(current)
                    current = parent[current]
                }
                return result
            }
            func descends(_ index: Int, from ancestor: Int) -> Bool {
                ancestor == 0 || ancestors[index].contains(ancestor)
            }
            let pathTypes: Set<String> = ["PointsPath", "Ellipse", "Rectangle", "Star"]
            var paths: [Int: [Int]] = [:]
            for index in objects.indices where pathTypes.contains(objects[index].type) {
                if let owner = ancestors[index].dropFirst().first(where: { objects[$0].type == "Shape" }) {
                    paths[owner, default: []].append(index)
                }
            }
            let shapes = objects.indices.filter { objects[$0].type == "Shape" }
            let clipIndices = objects.indices.filter { objects[$0].type == "ClippingShape" }
            var clips: [Int: [(clip: Int, sources: [Int])]] = [:]
            for clip in clipIndices {
                let source = Int(objects[clip].values["sourceId"] ?? -1)
                let sources = shapes.filter { descends($0, from: source) }
                for shape in shapes where descends(shape, from: parent[clip]) {
                    clips[shape, default: []].append((clip, sources))
                }
            }
            self.children = children
            self.ancestors = ancestors
            self.paths = paths
            self.clips = clips
        }
    }

    private final class StructureCache: @unchecked Sendable {
        private let lock = NSLock()
        /// By part count: an outfit adds parts, and two Biscuits dressed differently must not take
        /// turns rebuilding each other's tree.
        private var structures: [Int: Structure] = [:]
        func structure(for objects: [VectorObject]) -> Structure {
            lock.lock(); defer { lock.unlock() }
            if let structure = structures[objects.count] { return structure }
            let structure = Structure(objects: objects)
            structures[objects.count] = structure
            return structure
        }
    }
    private static let structureCache = StructureCache()

    static func draw(objects: [VectorObject], in context: CGContext) {
        Scene(objects: objects, structure: structureCache.structure(for: objects)).draw(in: context)
    }

    /// A shape's outline as it stands this frame, and how far it is turned, in artboard space.
    static func outline(of shape: Int, objects: [VectorObject]) -> (path: CGPath, turn: CGFloat) {
        let scene = Scene(objects: objects, structure: structureCache.structure(for: objects))
        var matrix = scene.world(shape)
        let path = scene.shapePath(shape, rule: 0)
        return (path.copy(using: &matrix) ?? path, atan2(matrix.b, matrix.a))
    }

    private struct Vertex {
        var point: CGPoint
        var incoming: CGPoint
        var outgoing: CGPoint
        var curved: Bool
    }

    private final class Scene {
        let objects: [VectorObject]
        let structure: Structure
        var children: [Int: [Int]] { structure.children }
        var transforms: [Int: CGAffineTransform] = [0: .identity]
        var opacities: [Int: CGFloat] = [0: 1]
        var pathCache: [Int: CGPath] = [:]

        init(objects: [VectorObject], structure: Structure) {
            self.objects = objects
            self.structure = structure
        }

        func value(_ index: Int, _ name: String, _ fallback: Double = 0) -> Double {
            guard objects.indices.contains(index) else { return fallback }
            return objects[index].values[name] ?? fallback
        }

        func parent(_ index: Int) -> Int { Int(value(index, "parentId")) }

        func ancestors(_ index: Int) -> [Int] {
            structure.ancestors.indices.contains(index) ? structure.ancestors[index] : []
        }

        func localTransform(_ index: Int) -> CGAffineTransform {
            let angle = value(index, "rotation")
            let sx = value(index, "scaleX", 1), sy = value(index, "scaleY", 1)
            return CGAffineTransform(
                a: cos(angle) * sx, b: sin(angle) * sx,
                c: -sin(angle) * sy, d: cos(angle) * sy,
                tx: value(index, "x"), ty: value(index, "y")
            )
        }

        func world(_ index: Int) -> CGAffineTransform {
            if let cached = transforms[index] { return cached }
            var matrix = CGAffineTransform.identity
            // Assemble root to leaf so parent rotations/scales also affect translation.
            for node in ancestors(index).reversed() {
                matrix = localTransform(node).concatenating(matrix)
            }
            transforms[index] = matrix
            return matrix
        }

        func relativeTransform(_ index: Int, to shape: Int) -> CGAffineTransform {
            // Assemble only the subtree. Cancelling two world matrices would add
            // floating-point noise as a character floats, invalidating blur caches.
            var matrix = CGAffineTransform.identity
            for node in ancestors(index).prefix(while: { $0 != shape }).reversed() {
                matrix = localTransform(node).concatenating(matrix)
            }
            return matrix
        }

        func opacity(_ index: Int) -> CGFloat {
            if let cached = opacities[index] { return cached }
            let alpha = ancestors(index).reduce(1.0) { $0 * value($1, "opacity", 1) }
            let result = CGFloat(min(1, max(0, alpha)))
            opacities[index] = result
            return result
        }

        func draw(in context: CGContext) {
            for shape in PersonalityRenderer.orderCache.order(for: objects) {
                guard Int(value(shape, "drawableFlags")) & 1 == 0,
                      opacity(shape) > 0 else { continue }
                let matrix = world(shape)
                guard abs(matrix.a * matrix.d - matrix.b * matrix.c) > 1e-10 else { continue }
                context.saveGState()
                for (clip, sources) in structure.clips[shape, default: []] {
                    guard value(clip, "isVisible", 1) != 0 else { continue }
                    let clipPath = CGMutablePath()
                    for candidate in sources {
                        clipPath.addPath(shapePath(candidate, rule: Int(value(clip, "fillRule"))), transform: world(candidate))
                    }
                    context.addPath(clipPath)
                    context.clip(using: Int(value(clip, "fillRule")) == 1 ? .evenOdd : .winding)
                }
                context.concatenate(world(shape))
                context.setAlpha(opacity(shape))
                // Paints register in component order (unlike drawables).
                for paint in children[shape, default: []] where ["Fill", "Stroke"].contains(objects[paint].type) {
                    guard value(paint, "isVisible", 1) != 0 else { continue }
                    let path = shapePath(shape, rule: Int(value(paint, "fillRule")))
                    drawPaint(paint, path: path, shape: shape, in: context)
                }
                context.restoreGState()
            }
        }

        func shapePath(_ shape: Int, rule: Int) -> CGPath {
            let key = shape * 3 + rule
            if let cached = pathCache[key] { return cached }
            let combined = CGMutablePath()
            var positive: CGPath?
            var holes: [CGPath] = []
            for index in structure.paths[shape, default: []] where Int(value(index, "pathFlags")) & 1 == 0 {
                let geometry = path(index)
                let matrix = relativeTransform(index, to: shape)
                let transformed = CGMutablePath()
                transformed.addPath(geometry, transform: matrix)
                if rule == 2 {
                    if value(index, "isHole") != 0 {
                        holes.append(transformed)
                    } else {
                        positive = positive.map { $0.union(transformed) } ?? transformed
                    }
                } else {
                    combined.addPath(transformed)
                }
            }
            // Rive's clockwise rule fills only positive winding. Explicit subtraction
            // avoids painting the part of a wave-shaped hole outside the body.
            let result: CGPath
            if rule == 2 {
                result = holes.reduce(positive ?? CGMutablePath() as CGPath) { $0.subtracting($1) }
            } else {
                result = combined
            }
            pathCache[key] = result
            return result
        }

        func vertex(_ index: Int) -> Vertex {
            let point = CGPoint(x: value(index, "x"), y: value(index, "y"))
            func handle(_ angle: Double, _ distance: Double) -> CGPoint {
                CGPoint(x: point.x + cos(angle) * distance, y: point.y + sin(angle) * distance)
            }
            switch objects[index].type {
            case "CubicDetachedVertex":
                return Vertex(point: point,
                              incoming: handle(value(index, "inRotation"), value(index, "inDistance")),
                              outgoing: handle(value(index, "outRotation"), value(index, "outDistance")), curved: true)
            case "CubicMirroredVertex":
                let rotation = value(index, "rotation"), distance = value(index, "distance")
                return Vertex(point: point, incoming: handle(rotation, -distance), outgoing: handle(rotation, distance), curved: true)
            case "CubicAsymmetricVertex":
                let rotation = value(index, "rotation")
                return Vertex(point: point, incoming: handle(rotation, -value(index, "inDistance")),
                              outgoing: handle(rotation, value(index, "outDistance")), curved: true)
            default:
                return Vertex(point: point, incoming: point, outgoing: point, curved: false)
            }
        }

        func path(_ index: Int) -> CGPath {
            let path = CGMutablePath()
            let width = value(index, "width"), height = value(index, "height")
            let rect = CGRect(x: -value(index, "originX", 0.5) * width,
                              y: -value(index, "originY", 0.5) * height,
                              width: width, height: height)
            switch objects[index].type {
            case "Ellipse":
                path.addEllipse(in: rect)
            case "Rectangle":
                let radius = value(index, "cornerRadiusTL")
                path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
            case "Star":
                let count = max(2, Int(value(index, "points", 5))) * 2
                for i in 0..<count {
                    let radius = i.isMultiple(of: 2) ? 1 : value(index, "innerRadius", 0.5)
                    let angle = -.pi / 2 + Double(i) * 2 * .pi / Double(count)
                    let point = CGPoint(x: rect.midX + cos(angle) * width / 2 * radius,
                                        y: rect.midY + sin(angle) * height / 2 * radius)
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.closeSubpath()
            default:
                let vertices = children[index, default: []].filter { objects[$0].type.hasSuffix("Vertex") }.map(vertex)
                guard let first = vertices.first else { return path }
                path.move(to: first.point)
                let closed = value(index, "isClosed") != 0
                let limit = closed ? vertices.count + 1 : vertices.count
                for i in 1..<limit {
                    let previous = vertices[i - 1], next = vertices[i % vertices.count]
                    if previous.curved || next.curved {
                        path.addCurve(to: next.point, control1: previous.outgoing, control2: next.incoming)
                    } else {
                        path.addLine(to: next.point)
                    }
                }
                if closed { path.closeSubpath() }
            }
            return path
        }

        func color(_ value: Double, opacity: Double = 1) -> CGColor {
            let bits = UInt32(clamping: Int64(value.rounded()))
            return CGColor(red: CGFloat((bits >> 16) & 255) / 255,
                           green: CGFloat((bits >> 8) & 255) / 255,
                           blue: CGFloat(bits & 255) / 255,
                           alpha: CGFloat(min(1, max(0, Double((bits >> 24) & 255) / 255 * opacity))))
        }

        func drawPaint(_ paint: Int, path original: CGPath, shape: Int, in context: CGContext) {
            guard !original.isEmpty else { return }
            context.saveGState()
            defer { context.restoreGState() }
            let feather = children[paint, default: []].first { objects[$0].type == "Feather" }
            var path = original
            var blur: Double = 0
            var isInner = false
            if let feather {
                blur = max(0, value(feather, "strength", 12))
                isInner = value(feather, "inner") != 0 && objects[paint].type == "Fill"
                var offset = CGPoint(x: value(feather, "offsetX"), y: value(feather, "offsetY"))
                if value(feather, "spaceValue") == 0 {
                    let inverse = world(shape).inverted()
                    offset = CGPoint(x: inverse.a * offset.x + inverse.c * offset.y,
                                     y: inverse.b * offset.x + inverse.d * offset.y)
                }
                if isInner {
                    context.addPath(original)
                    context.clip()
                    let inversePath = CGPath(rect: original.boundingBoxOfPath.insetBy(dx: -blur * 2 - 4, dy: -blur * 2 - 4), transform: nil)
                    var shift = CGAffineTransform(translationX: offset.x, y: offset.y)
                    if let shifted = original.copy(using: &shift) {
                        path = inversePath.subtracting(shifted)
                    }
                } else {
                    context.translateBy(x: offset.x, y: offset.y)
                }
            }
            let blendValue = value(paint, "blendModeValue", 127)
            let blend = blendValue == 127 ? value(shape, "blendModeValue", 3) : blendValue
            context.setBlendMode(blendMode(Int(blend)))
            if blur > 0.01 {
                drawBlurred(paint, path: path, blur: blur, in: context)
            } else {
                paintPath(paint, path: path, in: context)
            }
        }

        func blendMode(_ value: Int) -> CGBlendMode {
            switch value {
            case 14: return .screen
            case 15: return .overlay
            case 16: return .darken
            case 17: return .lighten
            case 24: return .multiply
            default: return .normal
            }
        }

        func paintPath(_ paint: Int, path: CGPath, in context: CGContext) {
            guard let source = children[paint, default: []].first(where: {
                ["SolidColor", "LinearGradient", "RadialGradient"].contains(objects[$0].type)
            }) else { return }
            context.saveGState()
            defer { context.restoreGState() }
            context.addPath(path)
            let stroke = objects[paint].type == "Stroke"
            let rule: CGPathFillRule = Int(value(paint, "fillRule")) == 1 ? .evenOdd : .winding
            if stroke {
                var thickness = value(paint, "thickness", 1)
                if value(paint, "transformAffectsStroke", 1) == 0 {
                    let shape = parent(paint), matrix = world(shape)
                    let scale = sqrt(abs(matrix.a * matrix.d - matrix.b * matrix.c))
                    if scale > 0.0001 { thickness /= scale }
                }
                context.setLineWidth(thickness)
                context.setLineCap(CGLineCap(rawValue: Int32(value(paint, "cap"))) ?? .butt)
                // Rive stroke joins: miter=0, round=1, clipped corner=2.
                context.setLineJoin(CGLineJoin(rawValue: Int32(value(paint, "join"))) ?? .miter)
            }
            if objects[source].type == "SolidColor" {
                let fill = color(value(source, "colorValue", 4_285_822_068))
                if stroke {
                    context.setStrokeColor(fill)
                    context.strokePath()
                } else {
                    context.setFillColor(fill)
                    context.drawPath(using: rule == .evenOdd ? .eoFill : .fill)
                }
                return
            }
            if stroke { context.replacePathWithStrokedPath() }
            context.clip(using: rule)
            let stops = children[source, default: []].filter { objects[$0].type == "GradientStop" }.sorted {
                value($0, "position") < value($1, "position")
            }
            let colors = stops.map { color(value($0, "colorValue", 4_294_967_295), opacity: value(source, "opacity", 1)) }
            let locations = stops.map { CGFloat(min(1, max(0, value($0, "position")))) }
            guard !colors.isEmpty, let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations) else { return }
            let start = CGPoint(x: value(source, "startX"), y: value(source, "startY"))
            let end = CGPoint(x: value(source, "endX"), y: value(source, "endY"))
            let options: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            if objects[source].type == "RadialGradient" {
                context.drawRadialGradient(gradient, startCenter: start, startRadius: 0,
                                           endCenter: start, endRadius: hypot(end.x - start.x, end.y - start.y), options: options)
            } else {
                context.drawLinearGradient(gradient, start: start, end: end, options: options)
            }
        }

        func drawBlurred(_ paint: Int, path: CGPath, blur: Double, in destination: CGContext) {
            let padding = blur * 2 + value(paint, "thickness", 1) + 4
            let bounds = path.boundingBoxOfPath.insetBy(dx: -padding, dy: -padding).integral
            guard bounds.width > 0, bounds.height > 0, bounds.width.isFinite, bounds.height.isFinite else { return }
            let deviceScale = max(hypot(destination.ctm.a, destination.ctm.b), hypot(destination.ctm.c, destination.ctm.d))
            let scale = min(2, max(0.15, min(deviceScale, 1600 / max(bounds.width, bounds.height))))
            let width = max(1, Int(ceil(bounds.width * scale)))
            let height = max(1, Int(ceil(bounds.height * scale)))
            let cacheKey = blurKey(paint, path: path, blur: blur, scale: scale, width: width, height: height)
            if let cached = PersonalityRenderer.blurCache.images.object(forKey: cacheKey) {
                destination.draw(cached, in: bounds)
                return
            }
            guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            bitmap.scaleBy(x: scale, y: scale)
            bitmap.translateBy(x: -bounds.minX, y: -bounds.minY)
            paintPath(paint, path: path, in: bitmap)
            guard let blurred = blurredImage(bitmap, sigma: blur * scale * 0.5) else { return }
            PersonalityRenderer.blurCache.images.setObject(blurred, forKey: cacheKey, cost: blurred.bytesPerRow * blurred.height)
            destination.draw(blurred, in: bounds)
        }

        func blurredImage(_ bitmap: CGContext, sigma: Double) -> CGImage? {
            guard let data = bitmap.data else { return nil }
            let byteCount = bitmap.bytesPerRow * bitmap.height
            let temporary = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: 64)
            defer { temporary.deallocate() }
            var source = vImage_Buffer(data: data, height: vImagePixelCount(bitmap.height),
                                       width: vImagePixelCount(bitmap.width), rowBytes: bitmap.bytesPerRow)
            var destination = vImage_Buffer(data: temporary, height: source.height,
                                            width: source.width, rowBytes: source.rowBytes)
            // Three box filters approximate a Gaussian without requiring a GPU or
            // Core Image filter availability in command-line tests and previews.
            let ideal = sqrt(4 * sigma * sigma + 1)
            var lower = max(1, Int(floor(ideal)))
            if lower.isMultiple(of: 2) { lower -= 1 }
            let upper = lower + 2
            let numerator = 12 * sigma * sigma - 3 * Double(lower * lower) - 12 * Double(lower) - 9
            let lowerCount = Int((numerator / Double(-4 * lower - 4)).rounded())
            for pass in 0..<3 {
                let kernel = UInt32(pass < lowerCount ? lower : upper)
                // Each channel is convolved independently, so RGBA bitmap order is
                // compatible with this ARGB-named routine, including premultiplied alpha.
                let status = vImageBoxConvolve_ARGB8888(&source, &destination, nil, 0, 0,
                                                       kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend))
                guard status == kvImageNoError else { return nil }
                swap(&source, &destination)
            }
            if source.data != data { memcpy(data, source.data, byteCount) }
            return bitmap.makeImage()
        }

        func blurKey(_ paint: Int, path: CGPath, blur: Double, scale: Double, width: Int, height: Int) -> NSString {
            var hash = Hasher()
            hash.combine(blur)
            hash.combine(scale)
            hash.combine(width)
            hash.combine(height)
            // World alpha and rigid transforms are applied when the cached image
            // is composited, allowing float/look/color-independent poses to reuse it.
            path.applyWithBlock { pointer in
                let element = pointer.pointee
                hash.combine(element.type.rawValue)
                let count: Int
                switch element.type {
                case .moveToPoint, .addLineToPoint: count = 1
                case .addQuadCurveToPoint: count = 2
                case .addCurveToPoint: count = 3
                case .closeSubpath: count = 0
                @unknown default: count = 0
                }
                for index in 0..<count {
                    // To a quarter point: a breath moves these by less each frame, and on a shape this
                    // soft that cannot be seen, so the blur need not be run again.
                    hash.combine((element.points[index].x * 4).rounded())
                    hash.combine((element.points[index].y * 4).rounded())
                }
            }
            func combineObject(_ index: Int) {
                hash.combine(objects[index].type)
                for key in objects[index].values.keys.sorted() {
                    hash.combine(key)
                    hash.combine(objects[index].values[key])
                }
            }
            combineObject(paint)
            for source in children[paint, default: []] where ["SolidColor", "LinearGradient", "RadialGradient"].contains(objects[source].type) {
                combineObject(source)
                for stop in children[source, default: []] where objects[stop].type == "GradientStop" {
                    combineObject(stop)
                }
            }
            if objects[paint].type == "Stroke", value(paint, "transformAffectsStroke", 1) == 0 {
                let matrix = world(parent(paint))
                hash.combine(sqrt(abs(matrix.a * matrix.d - matrix.b * matrix.c)))
            }
            return String(hash.finalize()) as NSString
        }
    }
}
