import ScreenSaver
import PercolationCore

@objc(PercolationView)
public final class PercolationView: ScreenSaverView {
    private var sim: PercolationSim
    private var theme: Theme
    private var lastFrame: CFTimeInterval = 0

    public override init?(frame: NSRect, isPreview: Bool) {
        let settings = Settings.load()
        sim = PercolationSim(config: settings.simConfig())
        theme = settings.theme
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1.0 / 60.0
    }

    public required init?(coder: NSCoder) {
        let settings = Settings.load()
        sim = PercolationSim(config: settings.simConfig())
        theme = settings.theme
        super.init(coder: coder)
        animationTimeInterval = 1.0 / 60.0
    }

    private var sheetController: ConfigSheetController?   // retains target of buttons

    public override var hasConfigureSheet: Bool { true }

    public override var configureSheet: NSWindow? {
        let controller = ConfigSheetController()
        sheetController = controller
        return controller.window
    }

    public override func startAnimation() {
        super.startAnimation()
        reloadSettings()
        lastFrame = 0
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        edgeLayer = nil   // CGLayer rasterises at creation-time resolution
    }

    /// Re-read defaults (the Options sheet may have changed them) and reseed.
    private func reloadSettings() {
        let settings = Settings.load()
        theme = settings.theme
        edgeLayer = nil   // theme/settings change shouldn't blit stale edges
        var config = settings.simConfig()
        // ~1M pt² (the blog hero's scale) ⇒ 1.0. Big displays scale up to
        // keep density constant; the System Settings thumbnail scales down
        // so it shows a miniature field instead of a dense tangle.
        let area = bounds.width * bounds.height
        let raw = (area / 1_000_000).squareRoot()
        config.displayScale = isPreview ? max(0.35, min(1.0, raw))
                                        : max(1.0, min(2.2, raw))
        sim.config = config
        sim.reset(width: bounds.width, height: bounds.height)
    }

    public override func animateOneFrame() {
        let t = CACurrentMediaTime()
        let dtMs = lastFrame == 0 ? 16.7 : (t - lastFrame) * 1000
        lastFrame = t
        if sim.width != bounds.width || sim.height != bounds.height {
            reloadSettings()   // resize recomputes displayScale too
        }
        sim.advance(realDtMs: dtMs)
        setNeedsDisplay(bounds)
    }

    public override func draw(_ rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(cgColor(theme.background))
        ctx.fill(bounds)
        drawCachedEdges(ctx)
        drawNodes(ctx)
        drawMessages(ctx)
    }

    private var edgeLayer: CGLayer?
    private var edgeLayerFramesLeft = 0
    private static let edgeRefreshInterval = 3

    /// The mesh drifts ~0.25 px/frame, so re-stroking thousands of hairlines
    /// every frame is wasted work: refresh a cached layer every few frames
    /// and blit it in between (review benchmark: stroking dominates 5K frames).
    private func drawCachedEdges(_ ctx: CGContext) {
        let size = bounds.size
        if edgeLayer == nil || edgeLayer!.size != size {
            edgeLayer = CGLayer(ctx, size: size, auxiliaryInfo: nil)
            edgeLayerFramesLeft = 0
        }
        guard let layer = edgeLayer else {
            drawEdges(ctx)   // CGLayer unavailable — degrade to direct stroking
            return
        }
        if edgeLayerFramesLeft <= 0, let layerCtx = layer.context {
            layerCtx.clear(CGRect(origin: .zero, size: size))
            drawEdges(layerCtx)
            edgeLayerFramesLeft = Self.edgeRefreshInterval
        }
        edgeLayerFramesLeft -= 1
        ctx.draw(layer, at: .zero)
    }

    /// Hairline mesh. Alpha is quantised into 5 buckets so the whole mesh
    /// strokes in ~5 draw calls instead of thousands (same trick as the blog).
    private func drawEdges(_ ctx: CGContext) {
        let buckets = 5
        let paths = (0..<buckets).map { _ in CGMutablePath() }
        let linkDist = sim.config.scaledLinkDist
        let maxD2 = linkDist * linkDist
        let nodes = sim.nodes
        for i in nodes.indices {
            let a = nodes[i]
            for j in (i + 1)..<nodes.count {
                let b = nodes[j]
                let dx = a.x - b.x, dy = a.y - b.y
                let d2 = dx * dx + dy * dy
                if d2 > maxD2 { continue }
                let t = 1 - d2.squareRoot() / linkDist
                let bi = min(buckets - 1, Int(t * Double(buckets)))
                paths[bi].move(to: CGPoint(x: a.x, y: a.y))
                paths[bi].addLine(to: CGPoint(x: b.x, y: b.y))
            }
        }
        ctx.setLineWidth(0.75)  // deliberately unscaled: the mesh stays hairline at any display size
        for bi in 0..<buckets {
            ctx.setStrokeColor(cgColor(theme.edge, alpha: 0.16 * (Double(bi) + 0.5) / Double(buckets)))
            ctx.addPath(paths[bi])
            ctx.strokePath()
        }
    }

    private func drawNodes(_ ctx: CGContext) {
        let cfg = sim.config
        let s = cfg.displayScale
        let now = sim.now
        ctx.setLineWidth(1 * s)
        for n in sim.nodes {
            let p = CGPoint(x: n.x, y: n.y)
            switch n.state {
            case .active:
                // Brighter, larger, with an expanding pulse ring.
                let pa = min(1, (now - n.stateT) / cfg.activeMs)
                ctx.setFillColor(cgColor(theme.energy, alpha: 0.95))
                ctx.fillEllipse(in: circleRect(p, n.r * 1.5))
                ctx.setStrokeColor(cgColor(theme.energy, alpha: 0.5 * (1 - pa)))
                ctx.strokeEllipse(in: circleRect(p, n.r + pa * 16 * s))
            case .refractory:
                // Dimmed dot + recovery arc refilling from the top.
                let pr = min(1, (now - n.stateT) / n.refrMs)
                ctx.setFillColor(cgColor(theme.node, alpha: 0.25))
                ctx.fillEllipse(in: circleRect(p, n.r))
                ctx.setStrokeColor(cgColor(theme.node, alpha: 0.55))
                strokeArc(ctx, center: p, radius: n.r + 2.5 * s, progress: pr)
            case .resting:
                ctx.setFillColor(cgColor(theme.node, alpha: 0.65))
                ctx.fillEllipse(in: circleRect(p, n.r))
                // Primed: partial charge arc shows pot/K progress to firing.
                if n.pot > 0 {
                    ctx.setStrokeColor(cgColor(theme.energy, alpha: 0.6))
                    strokeArc(ctx, center: p, radius: n.r + 2.5 * s,
                              progress: Double(n.pot) / Double(cfg.k))
                }
            }
        }
    }

    /// Small bright particles with a soft halo.
    private func drawMessages(_ ctx: CGContext) {
        let now = sim.now
        let s = sim.config.displayScale
        for m in sim.msgs {
            let prog = m.progress(at: now)
            let p = CGPoint(x: m.a.x + (m.b.x - m.a.x) * prog,
                            y: m.a.y + (m.b.y - m.a.y) * prog)
            ctx.setFillColor(cgColor(theme.energy, alpha: 0.16))
            ctx.fillEllipse(in: circleRect(p, 5 * s))
            ctx.setFillColor(cgColor(theme.energy, alpha: 0.9))
            ctx.fillEllipse(in: circleRect(p, 1.7 * s))
        }
    }

    private func circleRect(_ c: CGPoint, _ r: Double) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    /// Arc from 12 o'clock, sweeping clockwise by `progress` of a full turn.
    private func strokeArc(_ ctx: CGContext, center: CGPoint, radius: Double, progress: Double) {
        let prog = min(progress, 0.9999)   // full circle: start==end draws nothing
        guard prog > 0 else { return }
        ctx.beginPath()
        ctx.addArc(center: center, radius: radius,
                   startAngle: .pi / 2,
                   endAngle: .pi / 2 - 2 * .pi * prog,
                   clockwise: true)
        ctx.strokePath()
    }

    func cgColor(_ c: RGBA, alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a * alpha)
    }
}
