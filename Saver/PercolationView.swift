import ScreenSaver
import PercolationCore
import os

/// CADisplayLink retains its target; this proxy breaks the view→link→view cycle.
private final class DisplayLinkProxy: NSObject {
    weak var view: PercolationView?
    init(view: PercolationView) { self.view = view }
    @objc func tick(_ sender: Any?) { view?.stepFrame() }
}

@objc(PercolationView)
public final class PercolationView: ScreenSaverView {
    private var sim: PercolationSim
    private var theme: Theme
    private var lastFrame: CFTimeInterval = 0

    /// CADisplayLink, stored as AnyObject because the class is macOS 14+.
    private var displayLinkDriver: AnyObject?
    private var frameDts: [Double] = []
    private var frameWork: [Double] = []
    private static let frameLogger = Logger(subsystem: "is.haffi.Percolation", category: "frame")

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
        // The host's NSTimer isn't vsync-aligned and reads as judder; on
        // macOS 14+ drive frames from a display link instead and let
        // animateOneFrame become a no-op.
        if #available(macOS 14.0, *), displayLinkDriver == nil {
            let proxy = DisplayLinkProxy(view: self)
            let link = displayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
            // ProMotion displays default to 120Hz, which halves the frame
            // budget and causes rate ramps; the sim targets a steady 60.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            displayLinkDriver = link
        }
    }

    public override func stopAnimation() {
        invalidateDisplayLink()
        super.stopAnimation()
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { invalidateDisplayLink() }
    }

    private func invalidateDisplayLink() {
        if #available(macOS 14.0, *) {
            (displayLinkDriver as? CADisplayLink)?.invalidate()
        }
        displayLinkDriver = nil
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        invalidateEdgeImage()   // bitmap rasterises at creation-time resolution
    }

    /// Re-read defaults (the Options sheet may have changed them) and reseed.
    private func reloadSettings() {
        let settings = Settings.load()
        theme = settings.theme
        invalidateEdgeImage()   // theme/settings change shouldn't blit stale edges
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
        guard displayLinkDriver == nil else { return }   // display link drives frames
        stepFrame()
    }

    fileprivate func stepFrame() {
        let start = CACurrentMediaTime()
        let dtMs = lastFrame == 0 ? 16.7 : (start - lastFrame) * 1000
        lastFrame = start
        if sim.width != bounds.width || sim.height != bounds.height {
            reloadSettings()   // resize recomputes displayScale too
        }
        sim.advance(realDtMs: dtMs)
        setNeedsDisplay(bounds)
        displayIfNeeded()   // draw now so the work figure includes rendering
        recordFrame(dtMs: dtMs, workMs: (CACurrentMediaTime() - start) * 1000)
    }

    /// Pacing stats every ~10s to unified logging:
    ///   log stream --predicate 'subsystem == "is.haffi.Percolation"'
    private func recordFrame(dtMs: Double, workMs: Double) {
        frameDts.append(dtMs)
        frameWork.append(workMs)
        guard frameDts.count >= 600 else { return }
        func pct(_ xs: [Double], _ p: Double) -> Double {
            let s = xs.sorted()
            return s[min(s.count - 1, Int(Double(s.count) * p))]
        }
        let dt50 = pct(frameDts, 0.5), dt95 = pct(frameDts, 0.95)
        let w50 = pct(frameWork, 0.5), w95 = pct(frameWork, 0.95)
        Self.frameLogger.log("frame dt p50 \(dt50, format: .fixed(precision: 1))ms p95 \(dt95, format: .fixed(precision: 1))ms | work p50 \(w50, format: .fixed(precision: 1))ms p95 \(w95, format: .fixed(precision: 1))ms")
        frameDts.removeAll()
        frameWork.removeAll()
    }

    public override var isOpaque: Bool { true }

    public override func draw(_ rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(cgColor(theme.background))
        ctx.fill(bounds)
        if let edgeImage {
            ctx.draw(edgeImage, in: bounds)
        }
        refreshEdgeImageIfStale()
        drawNodes(ctx)
        drawMessages(ctx)
    }

    private var edgeImage: CGImage?
    private var edgeImageAge = 0            // frames since last kicked-off render
    private var edgeRenderInFlight = false
    private var edgeGeneration = 0          // bumped to invalidate in-flight results
    private static let edgeRenderQueue = DispatchQueue(label: "is.haffi.Percolation.edges", qos: .userInteractive)

    private func invalidateEdgeImage() {
        edgeGeneration += 1
        edgeImage = nil
        edgeRenderInFlight = false
        edgeImageAge = 3   // render again ASAP
    }

    /// Re-renders the hairline mesh on a background queue every few frames.
    /// The mesh drifts ~0.25 px/frame, so slight staleness is invisible, and
    /// moving the stroke off the main thread removes the periodic frame spike.
    private func refreshEdgeImageIfStale() {
        edgeImageAge += 1
        guard edgeImageAge >= 3, !edgeRenderInFlight, bounds.width > 0, bounds.height > 0 else { return }
        edgeRenderInFlight = true
        edgeImageAge = 0

        let generation = edgeGeneration
        let size = bounds.size
        let scale = window?.backingScaleFactor ?? 2
        let positions = sim.nodes.map { CGPoint(x: $0.x, y: $0.y) }
        let linkDist = sim.config.scaledLinkDist
        let edgeColor = theme.edge

        Self.edgeRenderQueue.async { [weak self] in
            let image = Self.renderEdgeImage(positions: positions, linkDist: linkDist,
                                             color: edgeColor, size: size, scale: scale)
            DispatchQueue.main.async {
                guard let self, self.edgeGeneration == generation else { return }
                self.edgeImage = image
                self.edgeRenderInFlight = false
            }
        }
    }

    /// Hairline mesh into an offscreen bitmap. Alpha is quantised into 5
    /// buckets so the whole mesh strokes in ~5 draw calls instead of
    /// thousands (same trick as the blog).
    private static func renderEdgeImage(positions: [CGPoint], linkDist: Double,
                                        color: RGBA, size: CGSize, scale: CGFloat) -> CGImage? {
        let w = Int(size.width * scale), h = Int(size.height * scale)
        guard w > 0, h > 0,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let buckets = 5
        let paths = (0..<buckets).map { _ in CGMutablePath() }
        let maxD2 = linkDist * linkDist
        for i in positions.indices {
            let a = positions[i]
            for j in (i + 1)..<positions.count {
                let b = positions[j]
                let dx = a.x - b.x, dy = a.y - b.y
                let d2 = dx * dx + dy * dy
                if d2 > maxD2 { continue }
                let t = 1 - d2.squareRoot() / linkDist
                let bi = min(buckets - 1, Int(t * Double(buckets)))
                paths[bi].move(to: a)
                paths[bi].addLine(to: b)
            }
        }
        ctx.setLineWidth(0.75)  // deliberately unscaled: the mesh stays hairline at any display size
        for bi in 0..<buckets {
            ctx.setStrokeColor(CGColor(srgbRed: color.r, green: color.g, blue: color.b,
                                       alpha: color.a * 0.16 * (Double(bi) + 0.5) / Double(buckets)))
            ctx.addPath(paths[bi])
            ctx.strokePath()
        }
        return ctx.makeImage()
    }

    /// One path per (color, alpha) group so hundreds of nodes cost a handful
    /// of CG draw calls instead of hundreds (per-node fills/strokes were the
    /// reason frame time degraded as wave activity rose).
    private func drawNodes(_ ctx: CGContext) {
        let cfg = sim.config
        let s = cfg.displayScale
        let now = sim.now
        let restingDots = CGMutablePath()
        let refractoryDots = CGMutablePath()
        let activeDots = CGMutablePath()
        let recoveryArcs = CGMutablePath()
        let chargeArcs = CGMutablePath()
        // Pulse-ring alpha fades per node; quantise into 5 buckets like the
        // edge mesh so the rings still batch into a few strokes.
        let buckets = 5
        let pulseRings = (0..<buckets).map { _ in CGMutablePath() }

        for n in sim.nodes {
            let p = CGPoint(x: n.x, y: n.y)
            switch n.state {
            case .active:
                // Brighter, larger, with an expanding pulse ring.
                let pa = min(1, (now - n.stateT) / cfg.activeMs)
                activeDots.addEllipse(in: circleRect(p, n.r * 1.5))
                let fade = 1 - pa   // ring alpha is 0.5 * fade
                if fade > 0 {
                    let bi = min(buckets - 1, Int(fade * Double(buckets)))
                    pulseRings[bi].addEllipse(in: circleRect(p, n.r + pa * 16 * s))
                }
            case .refractory:
                // Dimmed dot + recovery arc refilling from the top.
                let pr = min(1, (now - n.stateT) / n.refrMs)
                refractoryDots.addEllipse(in: circleRect(p, n.r))
                addArc(to: recoveryArcs, center: p, radius: n.r + 2.5 * s, progress: pr)
            case .resting:
                restingDots.addEllipse(in: circleRect(p, n.r))
                // Primed: partial charge arc shows pot/K progress to firing.
                if n.pot > 0 {
                    addArc(to: chargeArcs, center: p, radius: n.r + 2.5 * s,
                           progress: Double(n.pot) / Double(cfg.k))
                }
            }
        }

        fill(ctx, restingDots, cgColor(theme.node, alpha: 0.65))
        fill(ctx, refractoryDots, cgColor(theme.node, alpha: 0.25))
        fill(ctx, activeDots, cgColor(theme.energy, alpha: 0.95))
        ctx.setLineWidth(1 * s)
        stroke(ctx, recoveryArcs, cgColor(theme.node, alpha: 0.55))
        stroke(ctx, chargeArcs, cgColor(theme.energy, alpha: 0.6))
        for bi in 0..<buckets {
            stroke(ctx, pulseRings[bi],
                   cgColor(theme.energy, alpha: 0.5 * (Double(bi) + 0.5) / Double(buckets)))
        }
    }

    /// Small bright particles with a soft halo, batched into two fills.
    private func drawMessages(_ ctx: CGContext) {
        let now = sim.now
        let s = sim.config.displayScale
        let halos = CGMutablePath()
        let cores = CGMutablePath()
        for m in sim.msgs {
            let prog = m.progress(at: now)
            let p = CGPoint(x: m.a.x + (m.b.x - m.a.x) * prog,
                            y: m.a.y + (m.b.y - m.a.y) * prog)
            halos.addEllipse(in: circleRect(p, 5 * s))
            cores.addEllipse(in: circleRect(p, 1.7 * s))
        }
        fill(ctx, halos, cgColor(theme.energy, alpha: 0.16))
        fill(ctx, cores, cgColor(theme.energy, alpha: 0.9))
    }

    private func fill(_ ctx: CGContext, _ path: CGPath, _ color: CGColor) {
        guard !path.isEmpty else { return }
        ctx.setFillColor(color)
        ctx.addPath(path)
        ctx.fillPath()
    }

    private func stroke(_ ctx: CGContext, _ path: CGPath, _ color: CGColor) {
        guard !path.isEmpty else { return }
        ctx.setStrokeColor(color)
        ctx.addPath(path)
        ctx.strokePath()
    }

    private func circleRect(_ c: CGPoint, _ r: Double) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    /// Arc from 12 o'clock, sweeping clockwise by `progress` of a full turn,
    /// appended as its own subpath (move first so nothing joins subpaths).
    private func addArc(to path: CGMutablePath, center: CGPoint, radius: Double, progress: Double) {
        let prog = min(progress, 0.9999)   // full circle: start==end draws nothing
        guard prog > 0 else { return }
        path.move(to: CGPoint(x: center.x, y: center.y + radius))
        path.addArc(center: center, radius: radius,
                    startAngle: .pi / 2,
                    endAngle: .pi / 2 - 2 * .pi * prog,
                    clockwise: true)
    }

    func cgColor(_ c: RGBA, alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a * alpha)
    }
}
