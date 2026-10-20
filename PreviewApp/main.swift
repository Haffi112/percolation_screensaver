import AppKit
import Metal
import ImageIO
import UniformTypeIdentifiers
import PercolationCore

// Dev harness. With no arguments it hosts the exact ScreenSaverView in a
// window. Two offscreen modes render through the same FrameComposer the
// saver uses, without a window:
//
//   PercolationPreview --snapshot out.png [--at 3,8] [--size 1600x1000] [--scale 2]
//                      [--theme dark] [--r 2] [--seed 7] [--delays] [--no-inhibition]
//   PercolationPreview --bench 600 [same options]
//   PercolationPreview --record dir [--fps 20] [--from 0] [--to 10] [same options]
//
// --snapshot writes one PNG per --at time (seconds; out-3.0.png, …); --bench
// prints per-frame CPU (sim + scene + encode) and GPU time percentiles;
// --record writes dir/frame-0000.png… for the interval, the sim still
// stepping at 60 Hz between frames (the README GIF is made this way).
let app = NSApplication.shared
let args = CommandLine.arguments

func option(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

struct Offscreen {
    let composer: FrameComposer
    let target: MTLTexture
    static let dt = 1.0 / 60

    init() {
        let dims = (option("--size") ?? "1600x1000").split(separator: "x").compactMap { Double($0) }
        let size = CGSize(width: dims.first ?? 1600, height: dims.last ?? 1000)
        let scale = CGFloat(Double(option("--scale") ?? "2") ?? 2)
        var settings = Settings.load()
        if let theme = option("--theme") { settings.themeID = theme }
        if let r = option("--r").flatMap(Int.init) { settings.threshold = r }
        if args.contains("--delays") { settings.randomDelays = true }
        if args.contains("--no-inhibition") { settings.inhibition = false }
        if args.contains("--no-readout") { settings.showReadout = false }
        guard let renderer = Renderer() else { fatalError("Metal is unavailable") }
        composer = FrameComposer(renderer: renderer, seed: UInt64(option("--seed") ?? "7") ?? 7)
        composer.configure(settings: settings, viewSize: size, backingScale: scale, isPreview: false)

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Renderer.pixelFormat, width: Int(size.width * scale), height: Int(size.height * scale),
            mipmapped: false)
        desc.usage = .renderTarget
        desc.storageMode = renderer.device.hasUnifiedMemory ? .shared : .managed
        target = renderer.device.makeTexture(descriptor: desc)!
    }

    /// Encode, commit and wait; returns GPU milliseconds.
    @discardableResult
    func render() -> Double {
        let cb = composer.renderer.makeCommandBuffer()!
        composer.encode(into: target, commandBuffer: cb)
        if target.storageMode == .managed, let blit = cb.makeBlitCommandEncoder() {
            blit.synchronize(resource: target)
            blit.endEncoding()
        }
        cb.commit()
        cb.waitUntilCompleted()
        return (cb.gpuEndTime - cb.gpuStartTime) * 1000
    }

    func snapshot(to path: String) {
        let times = (option("--at") ?? "6").split(separator: ",").compactMap { Double($0) }.sorted()
        var t = 0.0
        for at in times {
            while t < at { composer.advance(realDt: Self.dt); t += Self.dt }
            composer.forceReadoutRefresh()
            render()
            let out = times.count == 1 ? path
                : path.replacingOccurrences(of: ".png", with: String(format: "-%.1f.png", at))
            writePNG(to: out)
            print("\(out)  t=\(String(format: "%.1f", at))s  nodes \(composer.sim.nodes.count)  " +
                  "edges \(composer.sim.edges.count)  spikes \(composer.sim.spikes.count)  " +
                  "prims \(composer.primitiveCount)  percolations \(composer.sim.percolations)")
        }
    }

    func record(to dir: String) {
        let fps = Double(option("--fps") ?? "20") ?? 20
        let from = Double(option("--from") ?? "0") ?? 0
        let to = Double(option("--to") ?? "10") ?? 10
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        var t = 0.0
        while t < from { composer.advance(realDt: Self.dt); t += Self.dt }
        composer.forceReadoutRefresh()
        let substeps = max(1, Int((60 / fps).rounded()))
        var percolations = composer.sim.percolations
        for frame in 0..<Int(((to - from) * fps).rounded()) {
            render()
            writePNG(to: String(format: "%@/frame-%04d.png", dir, frame))
            for _ in 0..<substeps { composer.advance(realDt: Self.dt); t += Self.dt }
            if composer.sim.percolations > percolations {
                percolations = composer.sim.percolations
                print(String(format: "percolated at %.1f s (frame %d)", t, frame))
            }
        }
        print("wrote \(Int(((to - from) * fps).rounded())) frames to \(dir)")
    }

    func bench(frames: Int) {
        for _ in 0..<Int(5 / Self.dt) { composer.advance(realDt: Self.dt) }   // let cascades start
        var cpu: [Double] = [], gpu: [Double] = [], prims: [Int] = []
        for _ in 0..<frames {
            let t0 = CACurrentMediaTime()
            composer.advance(realDt: Self.dt)
            let cb = composer.renderer.makeCommandBuffer()!
            composer.encode(into: target, commandBuffer: cb)
            cb.commit()
            cpu.append((CACurrentMediaTime() - t0) * 1000)
            cb.waitUntilCompleted()
            gpu.append((cb.gpuEndTime - cb.gpuStartTime) * 1000)
            prims.append(composer.primitiveCount)
        }
        func pct(_ xs: [Double], _ p: Double) -> String {
            String(format: "%.2f", xs.sorted()[min(xs.count - 1, Int(Double(xs.count) * p))])
        }
        print("frames \(frames) at \(target.width)x\(target.height) px | prims median \(prims.sorted()[prims.count / 2]) max \(prims.max() ?? 0)")
        print("cpu ms  p50 \(pct(cpu, 0.5))  p95 \(pct(cpu, 0.95))  max \(pct(cpu, 1))")
        print("gpu ms  p50 \(pct(gpu, 0.5))  p95 \(pct(gpu, 0.95))  max \(pct(gpu, 1))")
        print("percolations \(composer.sim.percolations)")
    }

    private func writePNG(to path: String) {
        let w = target.width, h = target.height, bpr = w * 4
        var bytes = [UInt8](repeating: 0, count: bpr * h)
        target.getBytes(&bytes, bytesPerRow: bpr, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bpr,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue
                                                           | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                         UTType.png.identifier as CFString, 1, nil)
        else { fatalError("could not write \(path)") }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}

if let out = option("--snapshot") {
    Offscreen().snapshot(to: out)
    exit(0)
}
if let n = option("--bench") {
    Offscreen().bench(frames: Int(n) ?? 600)
    exit(0)
}
if let dir = option("--record") {
    Offscreen().record(to: dir)
    exit(0)
}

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
