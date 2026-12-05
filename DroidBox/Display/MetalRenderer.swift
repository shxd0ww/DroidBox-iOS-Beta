import MetalKit

/// Draws the shared QEMU framebuffer (BGRA8) aspect-fit into an MTKView. Draws only when told a new frame exists.
final class MetalRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var texture: MTLTexture?
    private var lastGeneration: UInt64 = .max
    private(set) var guestSize = CGSize.zero

    init?(view: MTKView) {
        guard let dev = MTLCreateSystemDefaultDevice(), let q = dev.makeCommandQueue(), let lib = dev.makeDefaultLibrary() else { return nil }
        device = dev; queue = q
        view.device = dev
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: "db_vertex")
        d.fragmentFunction = lib.makeFunction(name: "db_fragment")
        d.colorAttachments[0].pixelFormat = view.colorPixelFormat
        guard let p = try? dev.makeRenderPipelineState(descriptor: d) else { return nil }
        pipeline = p
        super.init()
        view.delegate = self
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { view.setNeedsDisplay() }

    func draw(in view: MTKView) {
        var info = db_fb_info(); var px: UnsafePointer<UInt8>?
        if db_fb_lock(&info, &px) == 0, let px = px {
            let w = Int(info.width), h = Int(info.height)
            if texture == nil || texture!.width != w || texture!.height != h {
                let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
                td.usage = .shaderRead; td.storageMode = .shared
                texture = device.makeTexture(descriptor: td); lastGeneration = .max
                guestSize = CGSize(width: w, height: h)
            }
            if info.generation != lastGeneration {
                texture?.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: px, bytesPerRow: Int(info.stride))
                lastGeneration = info.generation
            }
        }
        db_fb_unlock()

        guard let tex = texture, let drawable = view.currentDrawable, let pass = view.currentRenderPassDescriptor,
              let cmd = queue.makeCommandBuffer(), let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        let vw = view.drawableSize.width, vh = view.drawableSize.height
        let fit = min(vw / CGFloat(tex.width), vh / CGFloat(tex.height))
        var scale = SIMD2<Float>(Float(CGFloat(tex.width) * fit / vw), Float(CGFloat(tex.height) * fit / vh))
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.size, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
        cmd.present(drawable); cmd.commit()
    }

    /// Where the guest picture sits inside `bounds` (points), for mapping touches.
    func fitRect(in bounds: CGRect) -> CGRect {
        guard guestSize.width > 0, guestSize.height > 0 else { return bounds }
        let s = min(bounds.width / guestSize.width, bounds.height / guestSize.height)
        let w = guestSize.width * s, h = guestSize.height * s
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
}
