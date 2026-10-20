import AppKit
import Metal
import PercolationCore

/// The blog's instrument readout (the corner box under the hero): title and
/// threshold, a sparkline of the recently-fired share, the live firing
/// count, the last and best cascade, and a line announcing percolation.
/// Drawn with CoreGraphics into a small bitmap a few times a second and
/// handed to the renderer as a texture. Metrics are the blog's CSS in pt.
final class Readout {
    private static let row: CGFloat = 16.5                 // 11px × line-height 1.5
    private static let oneLineHeight: CGFloat = 172        // panel height with a one-line message
    /// w-[15.5rem], tall enough for a message that wraps onto two lines;
    /// the panel is drawn at the bottom and grows upward, like the blog's.
    static let size = CGSize(width: 248, height: oneLineHeight + row)
    private static let padTop: CGFloat = 12, padSide: CGFloat = 14
    private static let sparkHeight: CGFloat = 36           // h-9
    private static let percolationMessageSeconds = 4.0

    let texture: MTLTexture
    private let ctx: CGContext
    private let scale: CGFloat
    private let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    /// `scale` is bitmap pixels per readout point.
    init?(device: MTLDevice, scale: CGFloat) {
        let w = Int((Self.size.width * scale).rounded()), h = Int((Self.size.height * scale).rounded())
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h,
                                                            mipmapped: false)
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: desc),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                      | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        self.texture = texture
        self.ctx = ctx
        self.scale = scale
        // Top-left origin, so layout reads like the CSS.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: scale, y: -scale)
    }

    func update(sim: PercolationSim, theme: Theme) {
        let W = Self.size.width, H = Self.size.height
        let left = Self.padSide, right = W - Self.padSide
        var message: [String] = []
        if let p = sim.lastPercolation, sim.clock - p.at < Self.percolationMessageSeconds {
            message = wrap("percolated: half the graph in \(String(format: "%.1f", p.seconds)) s",
                           width: right - left)
        }
        let panelH = Self.oneLineHeight + Self.row * CGFloat(min(2, max(1, message.count)) - 1)
        let top = H - panelH
        ctx.saveGState()
        ctx.clear(CGRect(x: 0, y: 0, width: W, height: H))

        // Panel: bg at 80% (the blog adds a backdrop blur) and a 12% hairline.
        ctx.setFillColor(cg(theme.background, 0.8))
        ctx.fill(CGRect(x: 0, y: top, width: W, height: panelH))
        ctx.setStrokeColor(cg(theme.ink, 0.12))
        ctx.setLineWidth(1)
        ctx.stroke(CGRect(x: 0.5, y: top + 0.5, width: W - 1, height: panelH - 1))

        let ns = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        var y = top + Self.padTop
        text("bootstrap percolation", x: left, y: y, color: theme.inkFaint)
        text("r = \(sim.config.threshold)", x: right, y: y, color: theme.ink, alignRight: true)

        y += Self.row + 8
        sparkline(sim, theme, CGRect(x: left, y: y, width: right - left, height: Self.sparkHeight))

        y += Self.sparkHeight + 8
        let rows: [(String, String)] = [
            ("firing", "\(sim.firingCount) of \(sim.nodes.count)"),
            ("last cascade", pct(sim.lastShare)),
            ("best", sim.bestShare > 0 ? pct(sim.bestShare) : "–"),
        ]
        for (label, value) in rows {
            text(label, x: left, y: y, color: theme.inkFaint)
            text(value, x: right, y: y, color: theme.ink, alignRight: true)
            y += Self.row + 2
        }

        y += 6
        for line in message.prefix(2) {
            text(line, x: left, y: y, color: theme.accent)
            y += Self.row
        }
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()

        if let data = ctx.data {
            texture.replace(region: MTLRegionMake2D(0, 0, texture.width, texture.height),
                            mipmapLevel: 0, withBytes: data, bytesPerRow: ctx.bytesPerRow)
        }
    }

    /// Share of nodes fired recently, oldest sample on the left, with a
    /// dashed reference at half the graph: above it, a cascade percolated.
    private func sparkline(_ sim: PercolationSim, _ theme: Theme, _ r: CGRect) {
        let half = r.minY + r.height * CGFloat(1 - sim.config.percolationShare) + 0.5
        ctx.setStrokeColor(cg(theme.ink, 0.35))
        ctx.setLineWidth(1)
        ctx.setLineDash(phase: 0, lengths: [2, 3])
        ctx.strokeLineSegments(between: [CGPoint(x: r.minX, y: half), CGPoint(x: r.maxX, y: half)])
        ctx.setLineDash(phase: 0, lengths: [])

        let n = PercolationSim.historyLength
        let path = CGMutablePath()
        for k in 0..<n {
            let v = CGFloat(sim.history[(sim.historyHead + k) % n])
            let p = CGPoint(x: r.minX + CGFloat(k) / CGFloat(n - 1) * r.width,
                            y: r.maxY - 1 - v * (r.height - 2))
            k == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        ctx.setStrokeColor(cg(theme.accent, 1))
        ctx.setLineWidth(1.25)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.closeSubpath()
        ctx.setFillColor(cg(theme.accent, 0.12))
        ctx.addPath(path)
        ctx.fillPath()
    }

    private func text(_ s: String, x: CGFloat, y: CGFloat, color: RGBA, alignRight: Bool = false) {
        let str = NSAttributedString(string: s, attributes: [
            .font: font,
            .foregroundColor: NSColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: color.a),
        ])
        let size = str.size()
        str.draw(at: CGPoint(x: alignRight ? x - size.width : x, y: y + (Self.row - size.height) / 2))
    }

    /// Greedy word wrap, as the blog's <p> wraps inside the fixed-width panel.
    private func wrap(_ s: String, width: CGFloat) -> [String] {
        func fits(_ t: String) -> Bool { NSAttributedString(string: t, attributes: [.font: font]).size().width <= width }
        var lines: [String] = [], current = ""
        for word in s.split(separator: " ") {
            let candidate = current.isEmpty ? String(word) : current + " " + word
            if current.isEmpty || fits(candidate) {
                current = candidate
            } else {
                lines.append(current)
                current = String(word)
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    private func pct(_ v: Double?) -> String {
        v.map { "\(Int(($0 * 100).rounded()))%" } ?? "–"
    }

    private func cg(_ c: RGBA, _ alpha: Double) -> CGColor {
        CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a * alpha)
    }
}
