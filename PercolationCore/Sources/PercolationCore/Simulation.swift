import Foundation

/// Bootstrap percolation with inhibition on a drifting random geometric
/// graph: a port of the blog hero (PercolationField.astro) minus the
/// pointer, audio and DOM. Units are the blog's (px, seconds); the field
/// is a torus of `width` × `height`.
///
///  - Nodes drift at constant velocity and the edge set is rebuilt every
///    `relink` s, so an edge exists while two nodes are within `radius`.
///  - A resting node fires once excitatory minus weighted inhibitory hits,
///    counted inside the `decay` window, reach the threshold r.
///  - About one node in eight is inhibitory; its spikes subtract
///    `inhibWeight` of a hit, which carves fronts into fingers and islands.
///  - Firing sends spikes to the nearest resting neighbours, then the node
///    rests for `refractory` s, so cascades sweep and stop.
///  - Every ignition opens a cascade; one that reaches `percolationShare`
///    of the graph percolates and sends a shock ring across the field.

public enum NodeState: Equatable, Sendable {
    case resting, firing, refractory
}

public struct Node: Sendable {
    public var x: Double, y: Double
    public var vx: Double, vy: Double
    public var inh: Bool                // born inhibitory; counts only while config.inhibition
    public var state: NodeState = .resting
    public var t: Double = 0            // s in the current state
    public var charge: Double = 0       // excitatory minus weighted inhibitory hits
    public var ct: Double = 0           // s since the last hit
    public var gen: Int = 0             // cascade depth it last fired at
    public var cid: Int = 0             // cascade that last fired it
    public var nb: [Int] = []           // neighbours as of the last link()

    public init(x: Double, y: Double, vx: Double = 0, vy: Double = 0, inh: Bool = false) {
        self.x = x; self.y = y; self.vx = vx; self.vy = vy; self.inh = inh
    }
}

public struct Edge: Equatable, Sendable {
    public let a: Int, b: Int
}

/// A spike in transit from node `a` to node `b`; `p` runs 0 → 1.
public struct Spike: Sendable {
    public let a: Int, b: Int
    public var p: Double
    public let dur: Double
    public let gen: Int
    public let cid: Int
    public let inh: Bool
}

/// Expanding ring at a firing site; seeds (`big`) get a second ring.
public struct Pulse: Sendable {
    public let x: Double, y: Double
    public var t: Double
    public let big: Bool, inh: Bool
    public let gen: Int
}

/// Burst particle; `ring` sparks mark where a spike landed.
public struct Spark: Sendable {
    public var x: Double, y: Double
    public var vx: Double, vy: Double
    public var t: Double
    public let life: Double, r: Double
    public let streak: Bool, ring: Bool, inh: Bool
    public let gen: Int
}

/// Fading trace a landed spike leaves on its edge.
public struct Trail: Sendable {
    public let a: Int, b: Int
    public var t: Double
    public let gen: Int
    public let inh: Bool
}

/// The ring a percolating cascade sends across the field.
public struct Shock: Sendable {
    public let x: Double, y: Double
    public var t: Double
}

struct Cascade {
    var n: Int
    let t0: Double
    var last: Double
    let x: Double, y: Double
    var perc: Bool
}

public final class PercolationSim {
    public var config: SimConfig
    public internal(set) var nodes: [Node] = []
    public internal(set) var edges: [Edge] = []
    public internal(set) var spikes: [Spike] = []
    public internal(set) var pulses: [Pulse] = []
    public internal(set) var sparks: [Spark] = []
    public internal(set) var trails: [Trail] = []
    public internal(set) var shocks: [Shock] = []
    public private(set) var width: Double = 0
    public private(set) var height: Double = 0
    public private(set) var clock: Double = 0       // sim-time, s
    var rng: SplitMix64
    var sinceLink: Double = 0
    var ambient: Double = 0.7                       // first seed shortly after start
    var sinceCheck: Double = 0
    var sinceSample: Double = 0
    var cascades: [Int: Cascade] = [:]
    var nextCid = 1

    // Readout state
    public static let historyLength = 200           // samples × 0.1 s
    public private(set) var history = [Double](repeating: 0, count: historyLength)
    public private(set) var historyHead = 0         // index of the oldest sample
    public private(set) var lastShare: Double?      // share reached by the last closed cascade
    public private(set) var bestShare: Double = 0
    public private(set) var percolations = 0
    /// Time-to-percolate of the latest percolation, and the clock when it happened.
    public private(set) var lastPercolation: (seconds: Double, at: Double)?

    public init(config: SimConfig = SimConfig(), seed: UInt64 = .random(in: .min ... .max)) {
        self.config = config
        self.rng = SplitMix64(seed: seed)
    }

    func rand(_ a: Double = 0, _ b: Double = 1) -> Double {
        a + Double.random(in: 0..<1, using: &rng) * (b - a)
    }

    // MARK: Toroidal space (minimum-image convention)

    func wrapD(_ d: Double, _ s: Double) -> Double { s > 0 ? d - s * (d / s).rounded() : d }
    func wrapP(_ v: Double, _ s: Double) -> Double {
        s > 0 ? (v.truncatingRemainder(dividingBy: s) + s).truncatingRemainder(dividingBy: s) : v
    }
    /// Shortest signed displacement from `a` to `b` across the seams.
    public func dx(_ ax: Double, _ bx: Double) -> Double { wrapD(bx - ax, width) }
    public func dy(_ ay: Double, _ by: Double) -> Double { wrapD(by - ay, height) }
    public func dist(_ i: Int, _ j: Int) -> Double {
        let a = nodes[i], b = nodes[j]
        return hypot(dx(a.x, b.x), dy(a.y, b.y))
    }
    public func wrapX(_ x: Double) -> Double { wrapP(x, width) }
    public func wrapY(_ y: Double) -> Double { wrapP(y, height) }

    public func isInh(_ i: Int) -> Bool { config.inhibition && nodes[i].inh }
    public var firingCount: Int { nodes.reduce(0) { $0 + ($1.state == .firing ? 1 : 0) } }
    public var openCascades: Int { cascades.count }

    // MARK: Graph construction

    public func reset(width: Double, height: Double) {
        self.width = width
        self.height = height
        let count = min(1500, max(18, Int((width * height / config.areaPerNode).rounded())))
        nodes = (0..<count).map { _ in
            Node(x: rand(0, width), y: rand(0, height),
                 vx: (rand() - 0.5) * 15, vy: (rand() - 0.5) * 15,
                 inh: rand() < config.inhibFraction)
        }
        spikes = []; pulses = []; sparks = []; trails = []; shocks = []
        cascades = [:]
        clock = 0; sinceLink = 0; sinceCheck = 0; sinceSample = 0; ambient = 0.7
        history = [Double](repeating: 0, count: Self.historyLength)
        historyHead = 0
        lastShare = nil; bestShare = 0; percolations = 0; lastPercolation = nil
        link()
    }

    /// Rebuild the edge set from current positions. O(n²), but n is a few
    /// hundred and this runs twice a second, not per frame.
    public func link() {
        edges.removeAll(keepingCapacity: true)
        for i in nodes.indices { nodes[i].nb.removeAll(keepingCapacity: true) }
        let xs = nodes.map(\.x), ys = nodes.map(\.y)
        let r2 = config.radius * config.radius
        for i in nodes.indices {
            for j in (i + 1)..<nodes.count {
                let ddx = wrapD(xs[j] - xs[i], width), ddy = wrapD(ys[j] - ys[i], height)
                if ddx * ddx + ddy * ddy >= r2 { continue }
                edges.append(Edge(a: i, b: j))
                nodes[i].nb.append(j)
                nodes[j].nb.append(i)
            }
        }
    }

    // MARK: Cascades

    func openCascade(x: Double, y: Double) -> Int {
        let cid = nextCid
        nextCid += 1
        cascades[cid] = Cascade(n: 0, t0: clock, last: clock, x: x, y: y, perc: false)
        return cid
    }

    func closeCascade(_ cid: Int) {
        guard let c = cascades.removeValue(forKey: cid), c.n >= 3 else { return }  // a lone fizzle is not a cascade
        let share = min(1, Double(c.n) / Double(nodes.count))
        lastShare = share
        bestShare = max(bestShare, share)
    }

    // MARK: Firing

    /// Fire resting node `i` in cascade `cid` (a new one if `cid` is not
    /// open): glow, burst, and spikes to its nearest resting neighbours.
    @discardableResult
    public func fire(_ i: Int, gen: Int = 0, cid: Int = 0) -> Bool {
        guard nodes.indices.contains(i), nodes[i].state == .resting else { return false }
        let cid = cascades[cid] != nil ? cid : openCascade(x: nodes[i].x, y: nodes[i].y)
        nodes[i].state = .firing
        nodes[i].t = 0
        nodes[i].charge = 0
        nodes[i].ct = 0
        nodes[i].gen = gen
        if nodes[i].cid != cid {
            nodes[i].cid = cid
            cascades[cid]!.n += 1
            if !cascades[cid]!.perc,
               Double(cascades[cid]!.n) >= Double(nodes.count) * config.percolationShare {
                percolate(cid)
            }
        }
        cascades[cid]!.last = clock

        let nd = nodes[i]
        let inh = isInh(i)
        pulses.append(Pulse(x: nd.x, y: nd.y, t: 0, big: gen == 0, inh: inh, gen: gen))

        let cnt = inh ? 5 : gen == 0 ? 16 : 8
        let a0 = rand() * 2 * .pi
        for k in 0..<cnt {
            let a = a0 + Double(k) / Double(cnt) * 2 * .pi + (rand() - 0.5) * 0.7
            let sp = 42 + rand() * 108 * (gen == 0 ? 1.25 : 1)
            sparks.append(Spark(x: nd.x, y: nd.y, vx: cos(a) * sp, vy: sin(a) * sp, t: 0,
                                life: 0.42 + rand() * 0.5, r: 0.7 + rand() * 1.5,
                                streak: rand() < 0.22, ring: false, inh: inh, gen: gen))
        }

        // Nearest resting neighbours first, so a front advances along the
        // short edges and reads as a wave.
        let targets = nd.nb
            .filter { nodes[$0].state == .resting }
            .map { (j: $0, d: dist(i, $0)) }
            .sorted { $0.d < $1.d }
            .prefix(inh ? config.fanoutInhib : config.fanout)
        for (j, d) in targets {
            let mean = max(0.12, d / config.msgSpeed)
            // Inverse-transform sample of Exp(1/mean) when random delays are on.
            let dur = config.randomDelays
                ? min(2.4, max(0.05, -mean * log(1 - rand())))
                : mean
            spikes.append(Spike(a: i, b: j, p: 0, dur: dur, gen: gen, cid: cid, inh: inh))
        }
        return true
    }

    func percolate(_ cid: Int) {
        guard let c = cascades[cid] else { return }
        cascades[cid]!.perc = true
        shocks.append(Shock(x: c.x, y: c.y, t: 0))
        lastPercolation = (max(0.1, clock - c.t0), clock)
        percolations += 1
    }

    /// Seed a cascade that has a fair chance: the node plus r − 1 of its
    /// resting excitatory neighbours, so shared neighbours can reach r.
    @discardableResult
    public func seedAt(_ i: Int, cid: Int = 0) -> Int {
        guard nodes.indices.contains(i), nodes[i].state == .resting else { return 0 }
        let cid = cascades[cid] != nil ? cid : openCascade(x: nodes[i].x, y: nodes[i].y)
        fire(i, gen: 0, cid: cid)
        var nb = nodes[i].nb.filter { nodes[$0].state == .resting && !isInh($0) }
        var k = 0
        while k < min(config.threshold - 1, nb.count) {   // re-checked as nb shrinks, as on the blog
            fire(nb.remove(at: Int(rand() * Double(nb.count))), gen: 0, cid: cid)
            k += 1
        }
        return cid
    }

    /// Ambient seed: a random resting excitatory node with at least three
    /// neighbours.
    public func randomSeed() {
        let cand = nodes.indices.filter {
            nodes[$0].state == .resting && !isInh($0) && nodes[$0].nb.count >= 3
        }
        guard !cand.isEmpty else { return }
        seedAt(cand[Int(rand() * Double(cand.count))])
    }

    // MARK: Integration

    /// Advance by wall-clock seconds; `speed` scales sim time. dt is capped
    /// at 50 ms like the blog, so a stalled frame doesn't jump.
    public func advance(realDt: Double) {
        step(dt: min(0.05, realDt) * config.speed)
    }

    func step(dt: Double) {
        clock += dt
        for i in nodes.indices { integrate(&nodes[i], dt) }

        // Deliveries. Walk backwards as the blog does; spikes spawned by
        // fire() land in `spikes` and start moving next frame.
        let inFlight = spikes
        spikes = []
        var kept: [Spike] = []
        kept.reserveCapacity(inFlight.count)
        for var m in inFlight.reversed() {
            m.p += dt / m.dur
            if m.p < 1 { kept.append(m); continue }
            trails.append(Trail(a: m.a, b: m.b, t: 0, gen: m.gen, inh: m.inh))
            guard nodes.indices.contains(m.b), nodes[m.b].state == .resting else { continue }
            let tgt = nodes[m.b]
            nodes[m.b].ct = 0
            if m.inh {
                nodes[m.b].charge -= config.inhibWeight
                sparks.append(Spark(x: tgt.x, y: tgt.y, vx: 0, vy: 0, t: 0, life: 0.4, r: 2.4,
                                    streak: false, ring: true, inh: true, gen: 0))
                continue
            }
            nodes[m.b].charge += 1
            sparks.append(Spark(x: tgt.x, y: tgt.y, vx: 0, vy: 0, t: 0, life: 0.3, r: 2.4,
                                streak: false, ring: true, inh: false, gen: m.gen))
            if nodes[m.b].charge >= Double(config.threshold) {
                fire(m.b, gen: m.gen + 1, cid: m.cid)
            }
        }
        spikes = kept.reversed() + spikes

        age(&pulses, life: 0.9, dt)
        age(&trails, life: config.trailLife, dt)
        age(&shocks, life: 1.6, dt)
        for k in sparks.indices {
            sparks[k].t += dt
            guard !sparks[k].ring else { continue }
            sparks[k].x = wrapP(sparks[k].x + sparks[k].vx * dt, width)
            sparks[k].y = wrapP(sparks[k].y + sparks[k].vy * dt, height)
            sparks[k].vx *= 1 - 2.6 * dt
            sparks[k].vy *= 1 - 2.6 * dt
            sparks[k].vy += 14 * dt     // a whisper of gravity so bursts settle
        }
        sparks.removeAll { $0.t > $0.life }

        sinceLink += dt
        if sinceLink > config.relink { sinceLink = 0; link() }

        ambient -= dt
        if config.ambientWaves, ambient <= 0 {
            let mean = config.waveMeanSeconds
            ambient = rand(0.65 * mean, 1.35 * mean)
            randomSeed()
        }

        // Close cascades that have gone quiet: nothing fired for a while
        // and no spike of theirs still in flight.
        sinceCheck += dt
        if sinceCheck > 0.4 {
            sinceCheck = 0
            let live = Set(spikes.map(\.cid))
            for (cid, c) in cascades where !live.contains(cid) && clock - c.last > config.fireDuration + 0.3 {
                closeCascade(cid)
            }
        }

        // Readout: share of nodes that fired recently (firing + refractory).
        sinceSample += dt
        if sinceSample >= 0.1 {
            sinceSample = 0
            let active = nodes.reduce(0) { $0 + ($1.state == .resting ? 0 : 1) }
            history[historyHead] = nodes.isEmpty ? 0 : Double(active) / Double(nodes.count)
            historyHead = (historyHead + 1) % Self.historyLength
        }
    }

    private func integrate(_ nd: inout Node, _ dt: Double) {
        nd.x = wrapP(nd.x + nd.vx * dt, width)
        nd.y = wrapP(nd.y + nd.vy * dt, height)
        nd.t += dt
        if nd.state == .firing, nd.t > config.fireDuration {
            nd.state = .refractory; nd.t = 0
        } else if nd.state == .refractory, nd.t > config.refractory {
            nd.state = .resting; nd.t = 0
        }
        if nd.state == .resting, nd.charge != 0 {
            nd.ct += dt
            if nd.ct > config.decay { nd.charge = 0; nd.ct = 0 }
        }
    }

    private func age<T: Aging>(_ arr: inout [T], life: Double, _ dt: Double) {
        for k in arr.indices { arr[k].t += dt }
        arr.removeAll { $0.t > life }
    }
}

protocol Aging { var t: Double { get set } }
extension Pulse: Aging {}
extension Trail: Aging {}
extension Shock: Aging {}
