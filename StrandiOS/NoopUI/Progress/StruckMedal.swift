import MetalKit
import simd

// Must match MedalUniforms in MedalStudio.metal.
private struct MedalUniforms: Sendable {
    var rotation = matrix_identity_float3x3
    let tint, enamel, bright: SIMD3<Float>
    let flags: SIMD3<Int32>
    var light = SIMD2<Float>()
    var lift: Float = 0
    var thick: Float = 1
}

struct MedalGPU: Sendable {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let body, wall, cap: MTLRenderPipelineState
    let depth: MTLDepthStencilState

    init?(samples: Int) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        func pipeline(_ vertex: String, _ fragment: String, blends: Bool = false) -> MTLRenderPipelineState? {
            let pipeline = MTLRenderPipelineDescriptor()
            pipeline.vertexFunction = library.makeFunction(name: vertex)
            pipeline.fragmentFunction = library.makeFunction(name: fragment)
            pipeline.colorAttachments[0].pixelFormat = .bgra8Unorm
            if blends {
                pipeline.colorAttachments[0].isBlendingEnabled = true
                pipeline.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                pipeline.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            pipeline.depthAttachmentPixelFormat = .depth32Float
            pipeline.rasterSampleCount = samples
            return try? device.makeRenderPipelineState(descriptor: pipeline)
        }
        let depth = MTLDepthStencilDescriptor()
        depth.isDepthWriteEnabled = true
        depth.depthCompareFunction = .less
        guard let body = pipeline("medalCaseVertex", "medalStudioFragment"),
              let wall = pipeline("medalWallVertex", "medalStudioFragment"),
              let cap = pipeline("medalCapVertex", "medalStudioFragment", blends: true),
              let test = device.makeDepthStencilState(descriptor: depth) else { return nil }
        self.device = device
        self.queue = queue
        self.body = body
        self.wall = wall
        self.cap = cap
        self.depth = test
    }
}

/// The pictures a medal is drawn into before its edges are smoothed. They live only while the GPU draws, so they take no memory.
final class MedalTargets {
    private var color, depth: MTLTexture?

    /// A pass that ends in `texture`.
    func pass(into texture: MTLTexture, on gpu: MedalGPU) -> MTLRenderPassDescriptor? {
        if color?.width != texture.width || color?.height != texture.height {
            func make(_ format: MTLPixelFormat) -> MTLTexture? {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: texture.width, height: texture.height, mipmapped: false)
                d.textureType = .type2DMultisample
                d.sampleCount = NoopChipPress.samples
                d.usage = .renderTarget
                #if targetEnvironment(simulator)
                d.storageMode = .private
                #else
                d.storageMode = .memoryless
                #endif
                return gpu.device.makeTexture(descriptor: d)
            }
            color = make(.bgra8Unorm)
            depth = make(.depth32Float)
        }
        guard let color, let depth else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].resolveTexture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        return pass
    }
}

/// A medal's metal and enamel on the GPU: its case, and the reliefs of its two sides.
struct StruckMedal: @unchecked Sendable {
    let gpu: MedalGPU
    private let points, edges: MTLBuffer
    private let count: Int
    private let field: Range<Int>
    private let walls: (points: MTLBuffer, edges: MTLBuffer, count: Int)?
    private let textures: [MTLTexture]
    private let levels: [MedalRelief.Level]
    private var uniforms: MedalUniforms

    /// `back`: nil for a still, which never shows it, and for a medal that takes the back of `other`.
    /// `small`: a still of a few hundred pixels.
    init?(_ item: AuraMedalArt.Item, front: CGImage, back: CGImage?, of other: StruckMedal? = nil, small: Bool = false, on gpu: MedalGPU) {
        guard let body = MedalBody(rawValue: item.mesh) else { return nil }
        let shape = body.build()
        func buffer<T>(_ values: [T]) -> MTLBuffer? {
            values.withUnsafeBytes { gpu.device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
        }
        guard let points = buffer(shape.vertices), let edges = buffer(shape.edges),
              let face = MedalRelief(front, side: small ? MedalRelief.half : MedalRelief.full) else { return nil }
        self.gpu = gpu
        self.points = points
        self.edges = edges
        count = shape.edges.count
        field = shape.field
        let held = face.corners.map { body.holds($0.x, $0.y) }
        let around = stride(from: 0, to: face.edges.count, by: 3).filter { held[Int(face.edges[$0])] }.flatMap { face.edges[$0..<$0 + 3] }
        if !around.isEmpty, let p = buffer(face.corners), let e = buffer(around) {
            walls = (p, e, around.count)
        } else { walls = nil }
        levels = face.levels
        guard let front = Self.textures(face, on: gpu) else { return nil }
        var reverse = other.map { Array($0.textures.suffix(front.count)) } ?? front
        if let back {
            guard let relief = MedalRelief(back, engraved: true), let made = Self.textures(relief, on: gpu) else { return nil }
            reverse = made
        }
        textures = front + reverse
        let crystal = item.mesh == "crystal"
        uniforms = MedalUniforms(tint: Self.rgb(item.tint), enamel: Self.rgb(item.tone), bright: Self.rgb(item.light),
                                 flags: SIMD3(crystal ? 1 : 0, crystal || item.tier == 5 ? 1 : 0, item.kind == "chip" ? 1 : 0), thick: body.thick)
    }

    private static func rgb(_ hex: String) -> SIMD3<Float> {
        let value = UInt32(hex.drop(while: { $0 == "#" }), radix: 16) ?? 0
        return SIMD3(Float(value >> 16), Float((value >> 8) & 255), Float(value & 255)) / 255
    }

    private static func textures(_ relief: MedalRelief, on gpu: MedalGPU) -> [MTLTexture]? {
        let side = relief.side
        guard let buffer = gpu.queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return nil }
        func texture<T>(_ values: [T], _ format: MTLPixelFormat) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: side, height: side, mipmapped: true)
            guard let texture = gpu.device.makeTexture(descriptor: d) else { return nil }
            values.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: $0.count / side)
            }
            blit.generateMipmaps(for: texture)
            return texture
        }
        let made = [texture(relief.surface, .rgba8Unorm), texture(relief.slopes, .rg16Snorm), texture(relief.shade, .rg8Unorm)].compactMap { $0 }
        blit.endEncoding()
        buffer.commit()
        return made.count == 3 ? made : nil
    }

    func draw(_ attitude: simd_quatd, light: SIMD2<Float> = .zero, with encoder: MTLRenderCommandEncoder) {
        let rotation = simd_float3x3(simd_quatf(vector: simd_float4(attitude.vector)))
        var uniforms = self.uniforms
        uniforms.rotation = rotation
        uniforms.light = light
        func set() {
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<MedalUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<MedalUniforms>.stride, index: 1)
        }
        encoder.setDepthStencilState(gpu.depth)
        encoder.setFragmentTextures(textures, range: 0..<textures.count)
        encoder.setRenderPipelineState(gpu.body)
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(points, offset: 0, index: 0)
        set()
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: edges, indexBufferOffset: 0)
        // The raised shapes face the front only.
        guard let walls, rotation.columns.2.z > -0.2 else { return }
        encoder.setRenderPipelineState(gpu.wall)
        encoder.setFrontFacing(.counterClockwise)
        encoder.setCullMode(.back)
        encoder.setVertexBuffer(walls.points, offset: 0, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: walls.count, indexType: .uint32, indexBuffer: walls.edges, indexBufferOffset: 0)
        encoder.setRenderPipelineState(gpu.cap)
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(points, offset: 0, index: 0)
        for level in levels {
            uniforms.lift = level.height
            set()
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: field.count, indexType: .uint32, indexBuffer: edges, indexBufferOffset: field.lowerBound * 4)
        }
    }
}
