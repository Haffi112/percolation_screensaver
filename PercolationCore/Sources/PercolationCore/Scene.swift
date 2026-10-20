import Foundation

public enum PrimitiveKind: UInt32, Sendable {
    case line = 0       // a → b, round caps, width w
    case disc           // centre a, radius r
    case ring           // centre a, radius r, stroke w
    case arc            // ring from angle b.x sweeping b.y (canvas angles, y down), round caps
    case square         // centre a, half side r
    case squareOutline  // centre a, half side r, stroke w
    case glow           // centre a, radius r, the blog's radial-gradient sprite
}

/// One GPU instance. Layout mirrors `Prim` in the Metal shader (48 bytes).
public struct Primitive: Sendable {
    public var a: SIMD2<Float>
    public var b: SIMD2<Float>
    public var color: SIMD4<Float>      // straight sRGB + alpha
    public var r: Float
    public var w: Float
    public var kind: UInt32
    public var pad: UInt32 = 0
}

/// Primitives in paint order, split into layers that alternate between
/// normal and additive blending, the way the blog flips
/// globalCompositeOperation between 'source-over' and 'lighter'.
public struct Scene: Sendable {
    public struct Layer: Sendable {
        public let range: Range<Int>
        public let additive: Bool
    }
    public internal(set) var prims: [Primitive] = []
    public internal(set) var layers: [Layer] = []

    public init() {}

    mutating func clear() {
        prims.removeAll(keepingCapacity: true)
        layers.removeAll(keepingCapacity: true)
    }

    mutating func layer(additive: Bool, _ body: (inout Scene) -> Void) {
        let start = prims.count
        body(&self)
        if prims.count > start { layers.append(Layer(range: start..<prims.count, additive: additive)) }
    }
}

/// Translates simulation state into primitives, following the blog's
/// draw() call for call. Sizes are the blog's px, i.e. field units.
public enum SceneBuilder {
    /// Ink alphas per surface (blog ALPHA): hairlines need far more alpha
    /// on paper than on near-black to read at all.
    struct Alphas {
        let edge, node, refracDot, refracArc, inh, trail: Float
    }
    static let dark = Alphas(edge: 0.05, node: 0.24, refracDot: 0.11, refracArc: 0.18, inh: 0.7, trail: 0.75)
    static let light = Alphas(edge: 0.16, node: 0.42, refracDot: 0.24, refracArc: 0.38, inh: 0.8, trail: 0.62)

    /// The blog strokes trails and fuses in batches keyed by an alpha
    /// quantised to sixths; the steps are part of the look.
    static func quantised(_ alpha: Float) -> Float {
        max(1, min(6, (alpha * 6).rounded(.up))) / 6
    }

    /// `edgeWidth` is in field units; the view passes 1 pt so the mesh
    /// stays a hairline at any display scale.
    public static func build(_ sim: PercolationSim, theme: Theme, edgeWidth: Double,
                             into scene: inout Scene) {
        scene.clear()
        let A = theme.isDark ? dark : light
        let glowAdditive = theme.isDark   // 'lighter' blooms on dark; washes out on paper
        let W = sim.width, H = sim.height
        let ink = theme.ink, accent = theme.accent, inhib = theme.inhib
        let gens = theme.genColors
        func gen(_ g: Int) -> RGBA { gens[min(gens.count - 1, max(0, g))] }
        let tau = 2 * Double.pi
        let top = -Double.pi / 2

        func col(_ c: RGBA, _ alpha: Float) -> SIMD4<Float> {
            SIMD4(Float(c.r), Float(c.g), Float(c.b), Float(c.a) * alpha)
        }
        func p2(_ x: Double, _ y: Double) -> SIMD2<Float> { SIMD2(Float(x), Float(y)) }

        // Segment a → a + d; when the end runs off a side, the same segment
        // again shifted by one period, so it reappears across the seam.
        func seg(_ s: inout Scene, _ ax: Double, _ ay: Double, _ ddx: Double, _ ddy: Double,
                 _ c: SIMD4<Float>, _ w: Double) {
            let ex = ax + ddx, ey = ay + ddy
            s.prims.append(Primitive(a: p2(ax, ay), b: p2(ex, ey), color: c, r: 0, w: Float(w),
                                     kind: PrimitiveKind.line.rawValue))
            let sx = ex < 0 ? W : ex > W ? -W : 0
            let sy = ey < 0 ? H : ey > H ? -H : 0
            if sx != 0 || sy != 0 {
                s.prims.append(Primitive(a: p2(ax + sx, ay + sy), b: p2(ex + sx, ey + sy), color: c,
                                         r: 0, w: Float(w), kind: PrimitiveKind.line.rawValue))
            }
        }
        func edgeSeg(_ s: inout Scene, _ i: Int, _ j: Int, _ c: SIMD4<Float>, _ w: Double) {
            let a = sim.nodes[i], b = sim.nodes[j]
            seg(&s, a.x, a.y, sim.dx(a.x, b.x), sim.dy(a.y, b.y), c, w)
        }
        // A radial effect once per wrapped image that can reach the field.
        func radial(_ x: Double, _ y: Double, _ r: Double, _ paint: (Double, Double) -> Void) {
            for ox in -1...1 {
                for oy in -1...1 {
                    let px = x + Double(ox) * W, py = y + Double(oy) * H
                    if px + r < 0 || px - r > W || py + r < 0 || py - r > H { continue }
                    paint(px, py)
                }
            }
        }
        func ring(_ s: inout Scene, _ x: Double, _ y: Double, _ r: Double, _ w: Double, _ c: SIMD4<Float>) {
            s.prims.append(Primitive(a: p2(x, y), b: .zero, color: c, r: Float(r), w: Float(w),
                                     kind: PrimitiveKind.ring.rawValue))
        }
        func shape(_ s: inout Scene, _ kind: PrimitiveKind, _ x: Double, _ y: Double, _ r: Double,
                   _ c: SIMD4<Float>, w: Double = 0) {
            s.prims.append(Primitive(a: p2(x, y), b: .zero, color: c, r: Float(r), w: Float(w),
                                     kind: kind.rawValue))
        }
        func arc(_ s: inout Scene, _ x: Double, _ y: Double, _ r: Double, sweep: Double,
                 _ w: Double, _ c: SIMD4<Float>) {
            guard abs(sweep) > 1e-3 else { return }
            s.prims.append(Primitive(a: p2(x, y), b: p2(top, sweep), color: c, r: Float(r), w: Float(w),
                                     kind: PrimitiveKind.arc.rawValue))
        }

        // Edges: one faint ink layer, so the mesh reads as texture.
        scene.layer(additive: false) { s in
            let c = col(ink, A.edge)
            for e in sim.edges { edgeSeg(&s, e.a, e.b, c, edgeWidth) }
        }

        scene.layer(additive: glowAdditive) { s in
            // Trails left by landed spikes: the cascade's branching tree.
            let life = sim.config.trailLife
            for tr in sim.trails {
                let k = Float(1 - tr.t / life)
                let c = tr.inh ? inhib : gen(tr.gen)
                edgeSeg(&s, tr.a, tr.b, col(c, quantised(A.trail * k * k)), tr.inh ? 1.1 : 1.6)
            }
            // Fuses: the stretch of edge a spike in flight has covered.
            for m in sim.spikes {
                let a = sim.nodes[m.a], b = sim.nodes[m.b]
                let c = m.inh ? inhib : gen(m.gen)
                seg(&s, a.x, a.y, sim.dx(a.x, b.x) * m.p, sim.dy(a.y, b.y) * m.p,
                    col(c, quantised(0.55)), 1.4)
            }

            // Percolation shock: one ring sweeping the whole field.
            let diag = hypot(W, H)
            for sh in sim.shocks {
                let k = sh.t / 1.6
                let r = 20 + (1 - pow(1 - k, 2)) * diag * 0.7
                let c = col(accent, Float(0.32 * (1 - k)))
                radial(sh.x, sh.y, r) { x, y in ring(&s, x, y, r, 2.2 * (1 - k) + 0.4, c) }
            }

            // Expanding rings at each firing site; seeds get a second ring.
            for p in sim.pulses {
                let k = p.t / 0.9
                let e = 1 - pow(1 - k, 3)
                let r1 = 4 + e * (p.big ? 40 : 26)
                let r2 = 4 + e * 62
                let outer = p.big && k < 0.55
                let base = p.inh ? inhib : gen(p.gen)
                let w = (p.big ? 1.8 : 1.3) * (1 - k * 0.6)
                radial(p.x, p.y, outer ? r2 : r1) { x, y in
                    ring(&s, x, y, r1, w, col(base, Float((p.big ? 0.4 : 0.28) * (1 - k))))
                    if outer { ring(&s, x, y, r2, w, col(base, Float(0.22 * (1 - k / 0.55)))) }
                }
            }

            // Spark particles: a few are drawn as motion streaks.
            for sp in sim.sparks {
                let k = sp.t / sp.life
                let base = sp.inh ? inhib : gen(sp.gen)
                if sp.ring {
                    ring(&s, sp.x, sp.y, 3 + k * 7, 1.2, col(base, Float(0.5 * (1 - k))))
                    continue
                }
                let c = col(base, Float(0.85 * (1 - k * k)))
                if sp.streak {
                    let len = 3 + sp.r * 2
                    let m = max(hypot(sp.vx, sp.vy), 1e-9)
                    s.prims.append(Primitive(a: p2(sp.x, sp.y),
                                             b: p2(sp.x - sp.vx / m * len, sp.y - sp.vy / m * len),
                                             color: c, r: 0, w: 0.9, kind: PrimitiveKind.line.rawValue))
                } else {
                    shape(&s, .disc, sp.x, sp.y, sp.r * (1 - k * 0.55), c)
                }
            }

            // Firing glow (the blog stamps a pre-rendered gradient sprite).
            for i in sim.nodes.indices where sim.nodes[i].state == .firing {
                let nd = sim.nodes[i]
                let k = 1 - nd.t / sim.config.fireDuration
                shape(&s, .glow, nd.x, nd.y, 16 + 10 * k,
                      col(sim.isInh(i) ? inhib : accent, Float(0.25 + 0.5 * k)))
            }
        }

        // Nodes: firing core, refractory dot + recovery arc, resting dot or
        // inhibitory square with a charge arc toward the threshold.
        scene.layer(additive: false) { s in
            let r = Double(sim.config.threshold)
            for i in sim.nodes.indices {
                let nd = sim.nodes[i]
                let inh = sim.isInh(i)
                switch nd.state {
                case .firing:
                    let c = col(inh ? inhib : gen(nd.gen), 1)
                    if inh { shape(&s, .square, nd.x, nd.y, 3.6, c) } else { shape(&s, .disc, nd.x, nd.y, 4.2, c) }
                case .refractory:
                    let k = min(1, nd.t / sim.config.refractory)
                    let base = inh ? inhib : ink
                    if inh {
                        shape(&s, .square, nd.x, nd.y, 2.6, col(base, A.refracDot))
                    } else {
                        shape(&s, .disc, nd.x, nd.y, 3, col(base, A.refracDot))
                    }
                    arc(&s, nd.x, nd.y, 6.5, sweep: k * tau, 1.3, col(base, A.refracArc))
                case .resting:
                    if inh {
                        shape(&s, .squareOutline, nd.x, nd.y, 2.6, col(inhib, A.inh), w: 1.2)
                    } else {
                        shape(&s, .disc, nd.x, nd.y, 2.7, col(ink, A.node))
                    }
                    // Accent clockwise while excitation leads; slate
                    // anticlockwise once inhibition has it below zero.
                    if nd.charge != 0 {
                        let pos = nd.charge > 0
                        let k = min(1, abs(nd.charge) / r)
                        arc(&s, nd.x, nd.y, 6, sweep: (pos ? k : -k) * tau, 1.5,
                            col(pos ? accent : inhib, pos ? 0.6 : 0.7))
                    }
                }
            }
        }

        // Spike heads in transit.
        scene.layer(additive: glowAdditive) { s in
            for m in sim.spikes {
                let a = sim.nodes[m.a], b = sim.nodes[m.b]
                let x = sim.wrapX(a.x + sim.dx(a.x, b.x) * m.p)
                let y = sim.wrapY(a.y + sim.dy(a.y, b.y) * m.p)
                let base = m.inh ? inhib : gen(m.gen)
                shape(&s, .disc, x, y, m.inh ? 1.6 : 2, col(base, 0.9))
                shape(&s, .disc, x, y, 5, col(base, 0.22))
            }
        }
    }
}
