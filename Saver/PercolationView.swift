import ScreenSaver
import Metal
import QuartzCore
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
    private let composer: FrameComposer?    // nil only if Metal is unavailable
    private var configuredSize = CGSize.zero
    private var lastFrame: CFTimeInterval = 0

    /// CADisplayLink, stored as AnyObject because the class is macOS 14+.
    private var displayLinkDriver: AnyObject?
    private var frameDts: [Double] = []
    private var frameWork: [Double] = []
    private static let frameLogger = Logger(subsystem: "is.haffi.Percolation", category: "frame")

    private var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

    public override init?(frame: NSRect, isPreview: Bool) {
        composer = Renderer().map { FrameComposer(renderer: $0) }
        super.init(frame: frame, isPreview: isPreview)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        composer = Renderer().map { FrameComposer(renderer: $0) }
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        animationTimeInterval = 1.0 / 60.0
        wantsLayer = true
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenSaverWillStop(_:)),
            name: Notification.Name("com.apple.screensaver.willstop"), object: nil)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    private var sheetController: ConfigSheetController?   // retains target of buttons

    public override var hasConfigureSheet: Bool { true }

    public override var configureSheet: NSWindow? {
        let controller = ConfigSheetController()
        sheetController = controller
        return controller.window
    }

    // MARK: Layer

    public override func makeBackingLayer() -> CALayer {
        guard let composer else { return super.makeBackingLayer() }
        let layer = CAMetalLayer()
        layer.device = composer.renderer.device
        layer.pixelFormat = Renderer.pixelFormat
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)   // blend in sRGB, like the canvas
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.maximumDrawableCount = 3
        return layer
    }

    /// Frames are presented from the display link, never through draw(_:).
    public override var wantsUpdateLayer: Bool { composer != nil }
    public override func updateLayer() {}

    public override var isOpaque: Bool { true }

    public override func draw(_ rect: NSRect) {
        NSColor.black.setFill()   // only reached without Metal
        bounds.fill()
    }

    public override func layout() {
        super.layout()
        updateDrawableSize()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private func updateDrawableSize() {
        guard let metalLayer else { return }
        metalLayer.contentsScale = backingScale
        metalLayer.drawableSize = CGSize(width: bounds.width * backingScale,
                                         height: bounds.height * backingScale)
    }

    // MARK: Lifecycle

    public override func startAnimation() {
        super.startAnimation()
        reconfigure()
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

    /// Since macOS 14, legacyScreenSaver neither calls stopAnimation() nor
    /// releases the view when the screensaver is dismissed, and the host
    /// process stays alive: the display link would keep rendering an
    /// invisible field at full speed until logout. The system does post
    /// this notification, and exiting is the established workaround (the
    /// Aerial saver does the same); macOS starts a fresh host next time.
    /// The System Settings thumbnail is left alone.
    @objc private func screenSaverWillStop(_ note: Notification) {
        guard !isPreview else { return }
        invalidateDisplayLink()
        if #available(macOS 14.0, *) { exit(0) }
    }

    private func invalidateDisplayLink() {
        if #available(macOS 14.0, *) {
            (displayLinkDriver as? CADisplayLink)?.invalidate()
        }
        displayLinkDriver = nil
    }

    /// Re-read defaults (the Options sheet may have changed them) and reseed.
    private func reconfigure() {
        guard let composer, bounds.width > 0, bounds.height > 0 else { return }
        updateDrawableSize()
        composer.configure(settings: Settings.load(), viewSize: bounds.size,
                           backingScale: backingScale, isPreview: isPreview)
        configuredSize = bounds.size
    }

    // MARK: Frames

    public override func animateOneFrame() {
        guard displayLinkDriver == nil else { return }   // display link drives frames
        stepFrame()
    }

    fileprivate func stepFrame() {
        guard let composer, let metalLayer, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        let start = CACurrentMediaTime()
        let dt = lastFrame == 0 ? 1.0 / 60 : start - lastFrame
        lastFrame = start
        if bounds.size != configuredSize { reconfigure() }   // resize: new field, same density
        composer.advance(realDt: dt)
        guard let drawable = metalLayer.nextDrawable(),
              let commandBuffer = composer.renderer.makeCommandBuffer() else { return }
        composer.encode(into: drawable.texture, commandBuffer: commandBuffer)
        commandBuffer.present(drawable)
        commandBuffer.commit()
        recordFrame(dtMs: dt * 1000, workMs: (CACurrentMediaTime() - start) * 1000)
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
        let prims = composer?.primitiveCount ?? 0
        Self.frameLogger.log("frame dt p50 \(dt50, format: .fixed(precision: 1))ms p95 \(dt95, format: .fixed(precision: 1))ms | work p50 \(w50, format: .fixed(precision: 2))ms p95 \(w95, format: .fixed(precision: 2))ms | \(prims) prims")
        frameDts.removeAll()
        frameWork.removeAll()
    }
}
