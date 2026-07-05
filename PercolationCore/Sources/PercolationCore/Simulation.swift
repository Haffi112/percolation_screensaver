import Foundation

public enum NodeState: Equatable, Sendable {
    case resting, active, refractory
}

/// Reference type on purpose: messages hold their endpoints, mirroring the
/// blog's JS object graph.
public final class Node {
    public var x: Double, y: Double
    public var hx: Double, hy: Double   // home anchor for the weak spring
    public var vx: Double, vy: Double
    public let r: Double
    public var state: NodeState = .resting
    public var stateT: Double = 0       // sim-time of last state change
    public var pot: Int = 0             // messages collected toward K
    public var potT: Double = 0
    public var refrMs: Double

    init(x: Double, y: Double, vx: Double, vy: Double, r: Double, refrMs: Double) {
        self.x = x; self.y = y; self.hx = x; self.hy = y
        self.vx = vx; self.vy = vy
        self.r = r; self.refrMs = refrMs
    }
}

public final class Message {
    public let a: Node, b: Node
    public let start: Double
    public let dur: Double
    public let gen: Int
    init(a: Node, b: Node, start: Double, dur: Double, gen: Int) {
        self.a = a; self.b = b; self.start = start; self.dur = dur; self.gen = gen
    }
    public func progress(at now: Double) -> Double {
        dur > 0 ? min(1, (now - start) / dur) : 1
    }
}

public final class PercolationSim {
    public var config: SimConfig
    public internal(set) var nodes: [Node] = []
    public internal(set) var msgs: [Message] = []
    public private(set) var now: Double = 0       // sim-time, ms
    public private(set) var width: Double = 0
    public private(set) var height: Double = 0
    var rng: SplitMix64
    var nextAmbient: Double = 0                   // tests set this to .infinity

    public init(config: SimConfig = SimConfig(), seed: UInt64 = .random(in: .min ... .max)) {
        self.config = config
        self.rng = SplitMix64(seed: seed)
    }

    func rand(_ a: Double, _ b: Double) -> Double {
        a + Double.random(in: 0..<1, using: &rng) * (b - a)
    }

    public func reset(width: Double, height: Double) {
        self.width = width
        self.height = height
        let raw = Int(width * height / (config.pixelsPerNode * config.displayScale * config.displayScale))
        let count = min(800, max(40, raw))
        nodes = (0..<count).map { _ in
            Node(x: rand(0, width), y: rand(0, height),
                 vx: rand(-config.drift, config.drift),
                 vy: rand(-config.drift, config.drift),
                 r: rand(1.1, 2.4) * config.displayScale,
                 refrMs: config.refractoryMeanMs * rand(0.8, 1.2))
        }
        msgs = []
        now = 0
        nextAmbient = 0
    }

    /// Advance by wall-clock milliseconds; `speed` scales sim time.
    /// dt capped at 50ms like the blog, so a paused/hidden frame doesn't jump.
    public func advance(realDtMs: Double) {
        let dt = min(50, realDtMs) * config.speed
        now += dt
        step(dt: dt)
    }

    /// Fire a node: glow, then send messages to its nearest RESTED
    /// neighbours (excluding whoever delivered the triggering message).
    public func fire(_ n: Node, from: Node? = nil, gen: Int = 0) {
        n.state = .active
        n.stateT = now
        n.pot = 0
        guard gen < config.maxGen else { return }  // wave has run its course

        let maxD2 = config.scaledLinkDist * config.scaledLinkDist
        var targets: [(node: Node, d2: Double)] = []
        for m in nodes where m !== n && m !== from && m.state == .resting {
            let dx = m.x - n.x, dy = m.y - n.y
            let d2 = dx * dx + dy * dy
            if d2 < maxD2 { targets.append((m, d2)) }
        }
        targets.sort { $0.d2 < $1.d2 }

        let maxMsgs = max(260, nodes.count * 2)    // cap scales with big displays
        for (m, d2) in targets.prefix(config.fanout) {
            guard msgs.count < maxMsgs else { break }
            let base = d2.squareRoot() / config.scaledMsgSpeed
            let mult: Double
            switch config.messageSpeedMode {
            case .constant:
                mult = 1
            case .random:
                // Exponential(1) via inverse CDF; clamped so messages are
                // never instantaneous and stragglers don't linger forever.
                mult = min(4.0, max(0.15, -log(1 - rand(0, 1))))
            }
            msgs.append(Message(a: n, b: m, start: now, dur: base * mult, gen: gen + 1))
        }
    }

    func step(dt: Double) {
        let k = dt / 16.7   // normalise to the blog's 60fps baseline
        for n in nodes {
            // Weak spring toward home anchor + a whisper of noise, so the
            // field drifts forever without clumping.
            n.vx += (n.hx - n.x) * 0.00035 * k + rand(-0.02, 0.02) * k
            n.vy += (n.hy - n.y) * 0.00035 * k + rand(-0.02, 0.02) * k

            // State clock: active → refractory → rest; collected potential
            // leaks away if the second message never arrives.
            if n.state == .active, now - n.stateT > config.activeMs {
                n.state = .refractory
                n.stateT = now
            } else if n.state == .refractory, now - n.stateT > n.refrMs {
                n.state = .resting
            }
            if n.pot > 0, now - n.potT > config.potMs { n.pot = 0 }

            n.vx = max(-0.5, min(0.5, n.vx * 0.995))
            n.vy = max(-0.5, min(0.5, n.vy * 0.995))
            n.x += n.vx * k
            n.y += n.vy * k
        }

        // Two-phase delivery, same as the blog: collect arrivals first,
        // deliver AFTER msgs is reassigned, so cascade messages spawned by
        // fire() land in the new array instead of being discarded.
        var arrivals: [Message] = []
        let dropD2 = (config.scaledLinkDist * 1.35) * (config.scaledLinkDist * 1.35)
        msgs = msgs.filter { p in
            if now - p.start >= p.dur {
                arrivals.append(p)
                return false
            }
            // Drop messages whose endpoints drifted apart (edge vanished).
            let dx = p.a.x - p.b.x, dy = p.a.y - p.b.y
            return dx * dx + dy * dy < dropD2
        }
        for p in arrivals {
            guard p.b.state == .resting else { continue }
            p.b.pot += 1
            p.b.potT = now
            if p.b.pot >= config.k { fire(p.b, from: p.a, gen: p.gen) }
        }

        // Ambient wave seeding.
        if now >= nextAmbient {
            seedWave()
            let mean = config.waveMeanSeconds * 1000
            nextAmbient = now + rand(0.65 * mean, 1.35 * mean)
        }
    }

    /// Ambient activity, promoted from the blog for unattended display:
    /// fire a random rested node plus its nearest rested neighbour at FULL
    /// cascade depth (the blog throttles ambient waves to ~3 hops; with no
    /// pointer to trigger big cascades, ambient waves are the show).
    /// Two adjacent seeds give shared neighbours a chance to reach K=2.
    public func seedWave() {
        let rested = nodes.filter { $0.state == .resting }
        guard let seed = rested.randomElement(using: &rng) else { return }
        fire(seed)
        var best: Node?
        var bestD2 = config.scaledLinkDist * config.scaledLinkDist
        for m in rested where m !== seed {
            let dx = m.x - seed.x, dy = m.y - seed.y
            let d2 = dx * dx + dy * dy
            if d2 < bestD2 { best = m; bestD2 = d2 }
        }
        if let best { fire(best) }
    }
}
