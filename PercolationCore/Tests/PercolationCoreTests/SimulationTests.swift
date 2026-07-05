import Testing
import Foundation
@testable import PercolationCore

func makeSim(_ configure: (inout SimConfig) -> Void = { _ in }) -> PercolationSim {
    var c = SimConfig()
    configure(&c)
    return PercolationSim(config: c, seed: 42)
}

func testNode(_ x: Double, _ y: Double, refrMs: Double = 3000) -> Node {
    Node(x: x, y: y, vx: 0, vy: 0, r: 1.5, refrMs: refrMs)
}

@Test func splitMix64MatchesReferenceVectors() {
    var rng = SplitMix64(seed: 0)
    #expect(rng.next() == 0xE220_A839_7B1D_CDAF)
    #expect(rng.next() == 0x6E78_9E6A_A1B9_65F4)
}

@Test func seedingScalesWithArea() {
    let sim = makeSim()
    sim.reset(width: 1000, height: 900)          // 900_000 / 4500 = 200
    #expect(sim.nodes.count == 200)
    #expect(sim.nodes.allSatisfy { $0.x >= 0 && $0.x <= 1000 && $0.y >= 0 && $0.y <= 900 })
    #expect(sim.nodes.allSatisfy { $0.state == .resting })
}

@Test func seedingClampsToBounds() {
    let sim = makeSim()
    sim.reset(width: 100, height: 100)           // tiny preview → floor of 40
    #expect(sim.nodes.count == 40)
    sim.reset(width: 6000, height: 3000)         // 5K+: 4000 raw → cap 800
    #expect(sim.nodes.count == 800)
}

@Test func refractoryJitterIsWithin20Percent() {
    let sim = makeSim { $0.refractoryMeanMs = 5000 }
    sim.reset(width: 1000, height: 900)
    #expect(sim.nodes.allSatisfy { $0.refrMs >= 4000 && $0.refrMs <= 6000 })
}

@Test func fireActivatesAndTargetsNearestRestedNeighbours() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let hub = testNode(0, 0)
    let near = [testNode(10, 0), testNode(0, 20), testNode(-30, 0), testNode(0, -40)]
    let fifth = testNode(60, 60)         // 5th nearest — beyond fanout of 4
    let far = testNode(500, 0)           // beyond linkDist
    let busy = testNode(5, 5)            // nearest of all, but refractory
    busy.state = .refractory
    sim.nodes = [hub, fifth, far, busy] + near

    sim.fire(hub)

    #expect(hub.state == .active)
    #expect(hub.pot == 0)
    #expect(sim.msgs.count == 4)
    #expect(Set(sim.msgs.map { ObjectIdentifier($0.b) }) ==
            Set(near.map(ObjectIdentifier.init)))
    #expect(sim.msgs.allSatisfy { $0.gen == 1 && $0.a === hub })
    // constant mode: duration = distance / msgSpeed
    let m = sim.msgs.first { $0.b === near[0] }!
    #expect(abs(m.dur - 10 / sim.config.msgSpeed) < 0.001)
}

@Test func fireExcludesSenderAndRespectsMaxGen() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let a = testNode(0, 0), b = testNode(10, 0), c = testNode(20, 0)
    sim.nodes = [a, b, c]

    sim.fire(b, from: a, gen: 3)
    #expect(sim.msgs.count == 1)         // only c; a is excluded as sender
    #expect(sim.msgs[0].b === c)
    #expect(sim.msgs[0].gen == 4)

    sim.msgs = []
    sim.fire(c, gen: sim.config.maxGen)  // wave has run its course
    #expect(c.state == .active)
    #expect(sim.msgs.isEmpty)
}

@Test func randomModeDurationsAreClampedExponential() {
    let sim = makeSim { $0.messageSpeedMode = .random }
    sim.nextAmbient = .infinity
    var mults: [Double] = []
    for _ in 0..<200 {
        let a = testNode(0, 0), b = testNode(100, 0)
        sim.nodes = [a, b]
        sim.msgs = []
        sim.fire(a)
        let base = 100 / sim.config.msgSpeed
        mults.append(sim.msgs[0].dur / base)
    }
    #expect(mults.allSatisfy { $0 >= 0.15 && $0 <= 4.0 })
    #expect(Set(mults.map { ($0 * 1000).rounded() }).count > 100)  // actually random
    #expect(mults.reduce(0, +) / Double(mults.count) < 1.3)  // exponential, not uniform
}

@Test func fireRespectsGlobalMessageCap() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let hub = testNode(0, 0)
    let neighbour = testNode(10, 0)
    sim.nodes = [hub, neighbour]
    let dummyA = testNode(1000, 1000), dummyB = testNode(1001, 1000)
    sim.msgs = (0..<260).map { _ in
        Message(a: dummyA, b: dummyB, start: 0, dur: 1, gen: 1)
    }
    sim.fire(hub)
    #expect(sim.msgs.count == 260)   // cap reached — nothing appended
}

/// Advance sim in ≤50ms slices (advance() caps dt at 50).
func run(_ sim: PercolationSim, ms: Double) {
    var left = ms
    while left > 0 {
        sim.advance(realDtMs: min(50, left))
        left -= 50
    }
}

@Test func stateMachineActiveToRefractoryToResting() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let n = testNode(0, 0, refrMs: 1000)
    sim.nodes = [n]
    sim.fire(n)
    run(sim, ms: 700)                    // past ACTIVE_MS (600)
    #expect(n.state == .refractory)
    run(sim, ms: 1100)                   // past refrMs
    #expect(n.state == .resting)
}

@Test func kThresholdTwoMessagesRequiredThenCascades() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let target = testNode(0, 0)
    let s1 = testNode(100, 0), s2 = testNode(0, 100)
    sim.nodes = [target, s1, s2]
    sim.fire(s1)                          // sends to target and s2 (both resting)
    sim.fire(s2)                          // now active, sends to target only
    // target receives 2 messages ~1176ms later (100px / 0.085 px/ms)
    run(sim, ms: 600)
    #expect(target.state == .resting && target.pot <= 1)
    run(sim, ms: 800)
    #expect(target.state == .active)      // K=2 reached → fired
}

@Test func singleMessagePotentialDecays() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let target = testNode(0, 0)
    let s = testNode(100, 0)
    sim.nodes = [target, s]
    sim.fire(s)
    run(sim, ms: 1400)                    // message arrived (~1176ms)
    #expect(target.pot == 1)
    #expect(target.state == .resting)     // one message < K
    run(sim, ms: 2800)                    // past POT_MS (2600)
    #expect(target.pot == 0)              // charge leaked away
}

@Test func speedMultiplierScalesSimTime() {
    let sim = makeSim { $0.speed = 2.0 }
    sim.nextAmbient = .infinity
    sim.nodes = [testNode(0, 0)]
    sim.advance(realDtMs: 10)
    #expect(sim.now == 20)
    sim.advance(realDtMs: 100)            // capped at 50 real ms → 100 sim ms
    #expect(sim.now == 120)
}

@Test func seedWaveFiresTwoAdjacentNodesAtFullDepth() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    // A cluster: whichever seed is picked, its nearest rested neighbour is in range.
    sim.nodes = [testNode(0, 0), testNode(30, 0), testNode(0, 30), testNode(30, 30)]
    sim.seedWave()
    #expect(sim.nodes.filter { $0.state == .active }.count == 2)
    // Full cascade depth: seeds fire at gen 0, so their messages carry gen 1.
    #expect(sim.msgs.allSatisfy { $0.gen == 1 })
    #expect(!sim.msgs.isEmpty)
}

@Test func displayScaleKeepsVisualDensityConstant() {
    let sim = makeSim { $0.displayScale = 2.0 }
    sim.reset(width: 2000, height: 1800)          // 4× the area of 1000×900...
    #expect(sim.nodes.count == 200)               // ...but same count as scale-1 1000×900
    #expect(sim.nodes.allSatisfy { $0.r >= 2.2 && $0.r <= 4.8 })
    #expect(sim.config.scaledLinkDist == 300)

    // Messages reach the scaled link distance.
    sim.nextAmbient = .infinity
    let a = testNode(0, 0), b = testNode(250, 0)  // beyond 150, within 300
    sim.nodes = [a, b]
    sim.fire(a)
    #expect(sim.msgs.count == 1)
}

@Test func messageDurationIsInvariantUnderDisplayScale() {
    let sim1 = makeSim()
    sim1.nextAmbient = .infinity
    let a1 = testNode(0, 0), b1 = testNode(100, 0)
    sim1.nodes = [a1, b1]
    sim1.fire(a1)

    let sim2 = makeSim { $0.displayScale = 2.0 }
    sim2.nextAmbient = .infinity
    let a2 = testNode(0, 0), b2 = testNode(200, 0)   // same relative position at 2× scale
    sim2.nodes = [a2, b2]
    sim2.fire(a2)

    #expect(!sim1.msgs.isEmpty && !sim2.msgs.isEmpty)
    guard let m1 = sim1.msgs.first, let m2 = sim2.msgs.first else { return }
    #expect(abs(m1.dur - m2.dur) < 0.001)
}

@Test func ambientSeedingHappensDuringAdvance() {
    let sim = makeSim()                   // nextAmbient starts at 0
    sim.reset(width: 1000, height: 900)
    sim.advance(realDtMs: 16.7)           // first step seeds immediately
    #expect(sim.nodes.contains { $0.state == .active })
    #expect(sim.nextAmbient > sim.now)    // rescheduled within 0.65–1.35 × mean
    let mean = sim.config.waveMeanSeconds * 1000
    #expect(sim.nextAmbient - sim.now <= 1.35 * mean + 1)
}
