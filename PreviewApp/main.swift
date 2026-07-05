import AppKit

// Dev harness: hosts the exact ScreenSaverView in a window. We drive
// animateOneFrame with our own timer because ScreenSaverView's internal
// timer is only reliable under legacyScreenSaver, not in a host app.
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

let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
    view.animateOneFrame()
}
RunLoop.main.add(timer, forMode: .common)

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let delegate = AppDelegate()
app.delegate = delegate
app.activate(ignoringOtherApps: true)
app.run()
