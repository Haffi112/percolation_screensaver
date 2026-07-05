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
}
