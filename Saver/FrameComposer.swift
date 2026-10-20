import AppKit
import Metal
import PercolationCore

/// Turns a running simulation into frames: owns the sim, the per-frame
/// scene, the readout and the mapping from screen points to field units.
/// Shared by the screensaver view and the preview app's offscreen modes,
/// so a snapshot is exactly what the saver draws.
final class FrameComposer {
    let renderer: Renderer
    let sim: PercolationSim
    private(set) var theme = Themes.dark
    private var scene = Scene()
    private var readout: Readout?
    private var sinceReadout = Double.infinity
    private var viewSize = CGSize.zero
    private var backingScale: CGFloat = 2
    private var displayScale = 1.0     // 1.0 ≈ the blog hero's ~1M pt²
    private var lengthScale = 1.0      // screen points per field unit

    var primitiveCount: Int { scene.prims.count }

    init(renderer: Renderer, seed: UInt64 = .random(in: .min ... .max)) {
        self.renderer = renderer
        self.sim = PercolationSim(seed: seed)
    }

    /// Re-read settings, fit the field to the view and start a new graph.
    func configure(settings: Settings, viewSize: CGSize, backingScale: CGFloat, isPreview: Bool) {
        self.viewSize = viewSize
        self.backingScale = backingScale
        theme = settings.theme
        // Big displays scale up to keep the blog's visual density; the
        // System Settings thumbnail scales down so it shows a miniature
        // field instead of a dense tangle.
        let raw = (viewSize.width * viewSize.height / 1_000_000).squareRoot()
        displayScale = isPreview ? max(0.35, min(1.0, raw)) : max(1.0, min(2.2, raw))
        lengthScale = displayScale * settings.zoom
        sim.config = settings.simConfig()
        sim.reset(width: viewSize.width / lengthScale, height: viewSize.height / lengthScale)
        readout = settings.showReadout && !isPreview
            ? Readout(device: renderer.device, scale: backingScale * readoutScale)
            : nil
        sinceReadout = .infinity
    }

    func advance(realDt: Double) {
        sim.advance(realDt: realDt)
        sinceReadout += realDt
    }

    func forceReadoutRefresh() { sinceReadout = .infinity }

    /// Encode a frame; the caller commits `commandBuffer`.
    func encode(into target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        SceneBuilder.build(sim, theme: theme, edgeWidth: 1 / lengthScale, into: &scene)
        var overlay: Renderer.Overlay?
        if let readout {
            if sinceReadout >= 0.25 {          // the blog refreshes its readout at 4 Hz
                readout.update(sim: sim, theme: theme)
                sinceReadout = 0
            }
            overlay = Renderer.Overlay(texture: readout.texture, rect: readoutRect())
        }
        renderer.encode(scene: scene, background: theme.background,
                        field: SIMD2(Float(sim.width), Float(sim.height)),
                        pxPerUnit: Float(Double(target.width) / sim.width),
                        overlay: overlay, target: target, commandBuffer: commandBuffer)
    }

    /// The readout grows a little with the display but stays UI-sized.
    private var readoutScale: CGFloat { CGFloat(min(1.5, max(1.0, displayScale))) }

    /// Bottom-right, as on the blog (right-6 bottom-7), drifting a few
    /// points over minutes so its hairlines never sit on the same pixels.
    private func readoutRect() -> SIMD4<Float> {
        let s = readoutScale
        let w = Readout.size.width * s, h = Readout.size.height * s
        let t = sim.clock
        let ox = 5 * sin(t / 97), oy = 4 * sin(t / 131 + 1)
        func snap(_ v: CGFloat) -> CGFloat { (v * backingScale).rounded() / backingScale }
        let x = snap(viewSize.width - 24 * s - w + ox)
        let y = snap(viewSize.height - 28 * s - h + oy)
        let L = CGFloat(lengthScale)
        return SIMD4(Float(x / L), Float(y / L), Float(w / L), Float(h / L))
    }
}
