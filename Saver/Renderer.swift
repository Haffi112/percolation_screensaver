import Metal
import PercolationCore

/// Draws a `Scene` with one instanced call per layer. Every primitive is a
/// quad whose fragment shader computes analytic coverage (lines, discs,
/// rings, arcs, squares, the glow gradient), so the CPU only fills a buffer.
///
/// Blending happens on gamma-encoded sRGB values, as a browser canvas
/// does: the target is bgra8Unorm (not _srgb) and the layer's colour space
/// is sRGB, so the blog's alphas and 'lighter' blooms carry over unchanged.
final class Renderer {
    static let pixelFormat: MTLPixelFormat = .bgra8Unorm

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let normal: MTLRenderPipelineState
    private let additive: MTLRenderPipelineState
    private let textured: MTLRenderPipelineState
    private let sampler: MTLSamplerState

    /// Triple-buffered instance storage; the semaphore keeps the CPU from
    /// overwriting a buffer the GPU is still reading.
    private var buffers: [MTLBuffer?] = [nil, nil, nil]
    private var slot = 0
    private let inFlight = DispatchSemaphore(value: 3)

    /// A textured quad on top of the scene (the readout).
    struct Overlay {
        let texture: MTLTexture
        let rect: SIMD4<Float>   // x, y, width, height in field units
    }

    private struct Uniforms {
        var field: SIMD2<Float>
        var pxPerUnit: Float
        var pad: Float = 0
    }

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue(),
              let library = Self.library(for: device) else { return nil }
        func pipeline(_ vertex: String, _ fragment: String, additive: Bool) -> MTLRenderPipelineState? {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: vertex)
            desc.fragmentFunction = library.makeFunction(name: fragment)
            let ca = desc.colorAttachments[0]!
            ca.pixelFormat = Self.pixelFormat
            ca.isBlendingEnabled = true
            // Shaders emit premultiplied colour: source-over is (1, 1 − αs),
            // the canvas 'lighter' operator is (1, 1).
            ca.sourceRGBBlendFactor = .one
            ca.sourceAlphaBlendFactor = .one
            ca.destinationRGBBlendFactor = additive ? .one : .oneMinusSourceAlpha
            ca.destinationAlphaBlendFactor = additive ? .one : .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: desc)
        }
        let samplerDesc = MTLSamplerDescriptor()
        samplerDesc.minFilter = .linear
        samplerDesc.magFilter = .linear
        guard let normal = pipeline("prim_vertex", "prim_fragment", additive: false),
              let additive = pipeline("prim_vertex", "prim_fragment", additive: true),
              let textured = pipeline("tex_vertex", "tex_fragment", additive: false),
              let sampler = device.makeSamplerState(descriptor: samplerDesc)
        else { return nil }
        self.device = device
        self.queue = queue
        self.normal = normal
        self.additive = additive
        self.textured = textured
        self.sampler = sampler
    }

    func makeCommandBuffer() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    /// Encode one frame into `target`. `pxPerUnit` is target pixels per
    /// field unit; it sets the anti-aliasing width.
    func encode(scene: Scene, background: RGBA, field: SIMD2<Float>, pxPerUnit: Float,
                overlay: Overlay?, target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        inFlight.wait()
        commandBuffer.addCompletedHandler { [inFlight] _ in inFlight.signal() }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: background.r, green: background.g,
                                                            blue: background.b, alpha: 1)
        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        var uniforms = Uniforms(field: field, pxPerUnit: pxPerUnit)

        let stride = MemoryLayout<Primitive>.stride
        if !scene.prims.isEmpty, let buffer = instanceBuffer(bytes: scene.prims.count * stride) {
            scene.prims.withUnsafeBytes { buffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            enc.setVertexBuffer(buffer, offset: 0, index: 0)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            for layer in scene.layers {
                enc.setRenderPipelineState(layer.additive ? additive : normal)
                enc.setVertexBufferOffset(layer.range.lowerBound * stride, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                                   instanceCount: layer.range.count)
            }
        }

        if let overlay {
            var rect = overlay.rect
            enc.setRenderPipelineState(textured)
            enc.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            enc.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            enc.setFragmentTexture(overlay.texture, index: 0)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        enc.endEncoding()
    }

    private func instanceBuffer(bytes: Int) -> MTLBuffer? {
        slot = (slot + 1) % buffers.count
        if let b = buffers[slot], b.length >= bytes { return b }
        let capacity = max(64 * 1024, Int(1) << (Int.bitWidth - (bytes - 1).leadingZeroBitCount))
        buffers[slot] = device.makeBuffer(length: capacity, options: .storageModeShared)
        return buffers[slot]
    }

    // MARK: Shaders

    /// Compiled once per device from source: the offline Metal compiler is
    /// an optional download in recent Xcode, the runtime compiler is not.
    private static var libraries: [UInt64: MTLLibrary] = [:]
    private static let lock = NSLock()

    private static func library(for device: MTLDevice) -> MTLLibrary? {
        lock.lock(); defer { lock.unlock() }
        if let lib = libraries[device.registryID] { return lib }
        guard let lib = try? device.makeLibrary(source: shaderSource, options: nil) else { return nil }
        libraries[device.registryID] = lib
        return lib
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    // Mirrors PercolationCore.Primitive (48 bytes).
    struct Prim {
        float2 a;
        float2 b;
        float4 color;
        float r;
        float w;
        uint kind;
        uint pad;
    };

    struct Uniforms {
        float2 field;
        float pxPerUnit;
        float pad;
    };

    struct VOut {
        float4 pos [[position]];
        float2 p;
        float2 a [[flat]];
        float2 b [[flat]];
        float4 color [[flat]];
        float r [[flat]];
        float w [[flat]];
        uint kind [[flat]];
    };

    constant float2 corners[6] = { {0, 0}, {1, 0}, {0, 1}, {1, 0}, {1, 1}, {0, 1} };

    static float4 toClip(float2 p, float2 field) {
        return float4(p.x / field.x * 2 - 1, 1 - p.y / field.y * 2, 0, 1);
    }

    vertex VOut prim_vertex(uint vid [[vertex_id]], uint iid [[instance_id]],
                            const device Prim *prims [[buffer(0)]],
                            constant Uniforms &u [[buffer(1)]]) {
        Prim q = prims[iid];
        float aa = 1.5 / u.pxPerUnit;
        float2 c = corners[vid];
        float2 p;
        if (q.kind == 0) {
            // Oriented box around the segment, padded for caps and AA.
            float2 d = q.b - q.a;
            float len = length(d);
            float2 t = len > 1e-5 ? d / len : float2(1, 0);
            float2 n = float2(-t.y, t.x);
            float hw = max(q.w, 1.0 / u.pxPerUnit) * 0.5 + aa;
            p = mix(q.a - t * hw, q.b + t * hw, c.x) + n * hw * (c.y * 2 - 1);
        } else {
            float ext = q.r + q.w * 0.5 + aa;
            p = q.a + (c * 2 - 1) * ext;
        }
        VOut o;
        o.pos = toClip(p, u.field);
        o.p = p;
        o.a = q.a;
        o.b = q.b;
        o.color = q.color;
        o.r = q.r;
        o.w = q.w;
        o.kind = q.kind;
        return o;
    }

    // Coverage of a stroke of width w at distance d from its centre line.
    // Strokes under a pixel are drawn one pixel wide at reduced alpha, the
    // way a browser canvas renders hairlines.
    static float strokeCov(float d, float w, float px) {
        float wpx = w * px;
        float fade = min(wpx, 1.0);
        wpx = max(wpx, 1.0);
        return clamp(0.5 + wpx * 0.5 - d * px, 0.0, 1.0) * fade;
    }

    // Coverage of a fill, given the signed distance to its edge.
    static float fillCov(float sd, float px) {
        return clamp(0.5 - sd * px, 0.0, 1.0);
    }

    fragment float4 prim_fragment(VOut in [[stage_in]], constant Uniforms &u [[buffer(1)]]) {
        float px = u.pxPerUnit;
        float2 q = in.p - in.a;
        float cov = 0;
        switch (in.kind) {
        case 0: {   // line, round caps
            float2 ba = in.b - in.a;
            float h = clamp(dot(q, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
            cov = strokeCov(length(q - ba * h), in.w, px);
            break;
        }
        case 1:     // disc
            cov = fillCov(length(q) - in.r, px);
            break;
        case 2:     // ring
            cov = strokeCov(abs(length(q) - in.r), in.w, px);
            break;
        case 3: {   // arc from angle b.x sweeping b.y (y down: positive = clockwise), round caps
            float start = in.b.x, sweep = in.b.y;
            float rel = sweep >= 0 ? atan2(q.y, q.x) - start : start - atan2(q.y, q.x);
            rel -= 2 * M_PI_F * floor(rel / (2 * M_PI_F));
            float body = rel <= abs(sweep) ? strokeCov(abs(length(q) - in.r), in.w, px) : 0.0;
            float2 e0 = float2(cos(start), sin(start)) * in.r;
            float2 e1 = float2(cos(start + sweep), sin(start + sweep)) * in.r;
            float caps = max(strokeCov(length(q - e0), in.w, px), strokeCov(length(q - e1), in.w, px));
            cov = max(body, caps);
            break;
        }
        case 4:     // square
            cov = fillCov(max(abs(q.x), abs(q.y)) - in.r, px);
            break;
        case 5:     // square outline (mitred, like strokeRect)
            cov = strokeCov(abs(max(abs(q.x), abs(q.y)) - in.r), in.w, px);
            break;
        case 6: {   // glow: the blog sprite's stops, 0.9 → 0.35 at 35% → 0
            float t = length(q) / max(in.r, 1e-5);
            cov = t < 0.35 ? mix(0.9, 0.35, t / 0.35) : mix(0.35, 0.0, saturate((t - 0.35) / 0.65));
            break;
        }
        }
        float alpha = in.color.a * cov;
        return float4(in.color.rgb * alpha, alpha);
    }

    struct TexOut {
        float4 pos [[position]];
        float2 uv;
    };

    vertex TexOut tex_vertex(uint vid [[vertex_id]],
                             constant float4 &rect [[buffer(0)]],
                             constant Uniforms &u [[buffer(1)]]) {
        float2 c = corners[vid];
        TexOut o;
        o.pos = toClip(rect.xy + c * rect.zw, u.field);
        o.uv = c;
        return o;
    }

    fragment float4 tex_fragment(TexOut in [[stage_in]],
                                 texture2d<float> tex [[texture(0)]],
                                 sampler s [[sampler(0)]]) {
        return tex.sample(s, in.uv);   // premultiplied already
    }
    """
}
