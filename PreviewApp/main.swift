import AppKit

// Dev harness: hosts the exact ScreenSaverView in a window, driven by a
// vsync-aligned display link (macOS 14+; plain timer fallback), with frame
// pacing stats on stdout so smoothness is measurable, not vibes.
final class FrameDriver: NSObject {
    private let view: PercolationView
    private var lastTick: CFTimeInterval = 0
    private var frameDts: [Double] = []
    private var workTimes: [Double] = []

    init(view: PercolationView) { self.view = view }

    @objc func tick(_ sender: Any?) {
        let start = CACurrentMediaTime()
        if lastTick > 0 { frameDts.append(start - lastTick) }
        lastTick = start
        view.animateOneFrame()
        view.displayIfNeeded()          // draw now, so workTimes includes rendering
        workTimes.append(CACurrentMediaTime() - start)
        if frameDts.count >= 300 { report() }
    }

    private func report() {
        func pctile(_ xs: [Double], _ p: Double) -> Double {
            let s = xs.sorted()
            return s[min(s.count - 1, Int(Double(s.count) * p))] * 1000
        }
        print(String(format: "frame dt p50 %5.1f ms  p95 %5.1f ms | work p50 %5.1f ms  p95 %5.1f ms",
                     pctile(frameDts, 0.5), pctile(frameDts, 0.95),
                     pctile(workTimes, 0.5), pctile(workTimes, 0.95)))
        frameDts.removeAll()
        workTimes.removeAll()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let rect = NSRect(x: 0, y: 0, width: 1280, height: 800)
let window = NSWindow(contentRect: rect,
                      styleMask: [.titled, .closable, .resizable],
                      backing: .buffered, defer: false)
window.title = "Percolation Preview"
window.isReleasedWhenClosed = false

let view = PercolationView(frame: rect, isPreview: false)!
view.autoresizingMask = [.width, .height]
window.contentView = view
window.center()
window.makeKeyAndOrderFront(nil)
view.startAnimation()

let driver = FrameDriver(view: view)
if #available(macOS 14.0, *) {
    let link = view.displayLink(target: driver, selector: #selector(FrameDriver.tick(_:)))
    link.add(to: .main, forMode: .common)
} else {
    let timer = Timer(timeInterval: 1.0 / 60.0, target: driver,
                      selector: #selector(FrameDriver.tick(_:)), userInfo: nil, repeats: true)
    RunLoop.main.add(timer, forMode: .common)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let delegate = AppDelegate()
app.delegate = delegate
app.activate(ignoringOtherApps: true)
app.run()
