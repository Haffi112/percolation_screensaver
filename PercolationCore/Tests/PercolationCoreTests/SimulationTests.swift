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
