import Foundation
import Metal
import simd

/// Draws the chest into a texture, at any lid angle and in any rarity's enamel. The app and `Tools/aura-chest` share it.
/// Made off the main thread, then used only on it.
final class NoopChestPainter: @unchecked Sendable {
    /// Must match ChestLook in AuraChestShader.metal.
    struct Look {
        var enamel: SIMD4<Float>
        var glow = SIMD4<Float>(1.0, 0.74, 0.44, 0)
        var lid: Float = 0
        var clasp: Float = 0
        var turn: Float = -0.30
        var nod: Float = 0.42
        var time: Float = 0
        var leant = SIMD2<Float>(0, 1)
        var fine: Float = 1
        /// 1 for a small still, whose shadow ends sooner.
        var still: Float = 0

        /// `rarity` 0 common ... 3 legendary: deep blue, teal, violet, and black with gold in it.
        init(rarity: Int, lid: Double = 0, light: Double = 0, time: Double = 0) {
            enamel = [SIMD4(0.010, 0.050, 0.27, 0), SIMD4(0.003, 0.17, 0.18, 0), SIMD4(0.13, 0.026, 0.28, 0), SIMD4(0.012, 0.012, 0.016, 1)][min(max(rarity, 0), 3)]
            glow.w = Float(light)
            self.lid = Float(lid)
            self.time = Float(time)
            leant = SIMD2(sin(self.lid), cos(self.lid))
            // The clasp lets go before the lid follows.
            let t = min(1, max(0, Float(lid) / 0.24))
            clasp = 0.46 * t * t * (3 - 2 * t)
        }
    }

    static let samples = 4
    static let format = MTLPixelFormat.bgra8Unorm

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let box, floor, air, dust: MTLRenderPipelineState
    private let solid, seeThrough: MTLDepthStencilState
    private let vertices, indices: MTLBuffer
    private let count: Int
    /// The unsmoothed picture and its depths, kept while the size stays.
    private var fine: MTLTexture?, depth: MTLTexture?

    init?(library: MTLLibrary, queue: MTLCommandQueue) {
        device = queue.device
        self.queue = queue
        let device = device
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let made = MTLRenderPipelineDescriptor()
            made.vertexFunction = library.makeFunction(name: vertex)
            made.fragmentFunction = library.makeFunction(name: fragment)
            made.rasterSampleCount = Self.samples
            made.depthAttachmentPixelFormat = .depth32Float
            let c = made.colorAttachments[0]!
            c.pixelFormat = Self.format
            c.isBlendingEnabled = fragment != "auraChestFragment"
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: made)
        }
        func depths(writes: Bool) -> MTLDepthStencilState? {
            let made = MTLDepthStencilDescriptor()
            made.depthCompareFunction = .lessEqual
            made.isDepthWriteEnabled = writes
            return device.makeDepthStencilState(descriptor: made)
        }
        let model = NoopChestModel()
        guard let box = pipeline("auraChestVertex", "auraChestFragment"), let floor = pipeline("auraChestFloorVertex", "auraChestFloor"),
              let air = pipeline("auraChestAirVertex", "auraChestAir"), let dust = pipeline("auraChestDustVertex", "auraChestDust"),
              let solid = depths(writes: true), let seeThrough = depths(writes: false),
              let vertices = device.makeBuffer(bytes: model.vertices, length: model.vertices.count * MemoryLayout<NoopChestModel.Vertex>.stride),
              let indices = device.makeBuffer(bytes: model.indices, length: model.indices.count * 4) else { return nil }
        (self.box, self.floor, self.air, self.dust, self.solid, self.seeThrough) = (box, floor, air, dust, solid, seeThrough)
        (self.vertices, self.indices, count) = (vertices, indices, model.indices.count)
    }

    func draw(_ look: Look, into target: MTLTexture, buffer: MTLCommandBuffer) {
        if fine?.width != target.width || fine?.height != target.height {
            func scrap(_ format: MTLPixelFormat) -> MTLTexture? {
                let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: target.width, height: target.height, mipmapped: false)
                wanted.textureType = .type2DMultisample
                wanted.sampleCount = Self.samples
                wanted.usage = .renderTarget
                wanted.storageMode = .memoryless
                return device.makeTexture(descriptor: wanted)
            }
            fine = scrap(Self.format)
            depth = scrap(.depth32Float)
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = fine
        pass.colorAttachments[0].resolveTexture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        pass.colorAttachments[0].storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard fine != nil, depth != nil, let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var look = look
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&look, length: MemoryLayout<Look>.stride, index: 1)
        encoder.setFragmentBytes(&look, length: MemoryLayout<Look>.stride, index: 1)
        // The box first, so nothing hidden behind it is lit.
        encoder.setRenderPipelineState(box)
        encoder.setDepthStencilState(solid)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: indices, indexBufferOffset: 0)
        encoder.setDepthStencilState(seeThrough)
        encoder.setRenderPipelineState(floor)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        if look.glow.w > 0 {
            encoder.setRenderPipelineState(air)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 14)
            encoder.setRenderPipelineState(dust)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 26)
        }
        encoder.endEncoding()
    }
}
