import AppKit

// Dev harness: hosts the exact ScreenSaverView in a window. On macOS 14+
// the view drives itself with a vsync display link; older systems fall back
// to a plain timer here.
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

// On macOS 14+ the view drives itself with a display link (see
// PercolationView.startAnimation); pacing stats go to unified logging:
//   log stream --predicate 'subsystem == "is.haffi.Percolation"'
if #available(macOS 14.0, *) {} else {
    let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
        view.animateOneFrame()
    }
    RunLoop.main.add(timer, forMode: .common)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let delegate = AppDelegate()
app.delegate = delegate
app.activate(ignoringOtherApps: true)
app.run()
