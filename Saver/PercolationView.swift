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

    public override func startAnimation() {
        super.startAnimation()
        reloadSettings()
        lastFrame = 0
    }

    /// Re-read defaults (the Options sheet may have changed them) and reseed.
    private func reloadSettings() {
        let settings = Settings.load()
        theme = settings.theme
        sim.config = settings.simConfig()
        sim.reset(width: bounds.width, height: bounds.height)
    }

    public override func animateOneFrame() {
        let t = CACurrentMediaTime()
        let dtMs = lastFrame == 0 ? 16.7 : (t - lastFrame) * 1000
        lastFrame = t
        if sim.width != bounds.width || sim.height != bounds.height {
            sim.reset(width: bounds.width, height: bounds.height)
        }
        sim.advance(realDtMs: dtMs)
        setNeedsDisplay(bounds)
    }

    public override func draw(_ rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(cgColor(theme.background))
        ctx.fill(bounds)
        // Task 8: edges, nodes, messages.
    }

    func cgColor(_ c: RGBA, alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a * alpha)
    }
}
