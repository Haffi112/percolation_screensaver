import Testing
import Foundation
@testable import PercolationCore

/// Ambient seeding off, so tests drive every ignition themselves.
func makeSim(seed: UInt64 = 42, _ configure: (inout SimConfig) -> Void = { _ in }) -> PercolationSim {
    var c = SimConfig()
    c.ambientWaves = false
    configure(&c)
    return PercolationSim(config: c, seed: seed)
}

/// Hand-placed, motionless nodes on a field big enough that nothing wraps
/// unless a test puts it near a seam.
func place(_ sim: PercolationSim, _ pts: [(Double, Double)], inh: Set<Int> = [],
           width: Double = 2000, height: Double = 2000) {
    sim.reset(width: width, height: height)
    sim.nodes = pts.enumerated().map { i, p in Node(x: p.0, y: p.1, inh: inh.contains(i)) }
    sim.link()
}

/// Advance in small fixed slices.
func run(_ sim: PercolationSim, seconds: Double, dt: Double = 0.01) {
    for _ in 0..<Int((seconds / dt).rounded()) { sim.advance(realDt: dt) }
}

@Test func splitMix64MatchesReferenceVectors() {
    var rng = SplitMix64(seed: 0)
    #expect(rng.next() == 0xE220_A839_7B1D_CDAF)
    #expect(rng.next() == 0x6E78_9E6A_A1B9_65F4)
}

@Test func nodeCountFollowsBlogDensity() {
    let sim = makeSim()
    sim.reset(width: 1100, height: 1000)          // 1.1M px² / (11000 / 1.8) = 180
    #expect(sim.nodes.count == 180)
    #expect(sim.nodes.allSatisfy { $0.x >= 0 && $0.x < 1100 && $0.y >= 0 && $0.y < 1000 })
    #expect(sim.nodes.allSatisfy { $0.state == .resting })
    let inhibitory = Double(sim.nodes.filter(\.inh).count) / 180
    #expect(inhibitory > 0.05 && inhibitory < 0.2)   // ~12%
    sim.reset(width: 100, height: 100)
    #expect(sim.nodes.count == 18)                // blog floor
    sim.reset(width: 20000, height: 20000)
    #expect(sim.nodes.count == 1500)              // safety cap
}

@Test func edgesUseMinimumImageAcrossSeams() {
    let sim = makeSim()
    place(sim, [(5, 500), (1995, 500), (200, 500)])
    #expect(sim.edges == [Edge(a: 0, b: 1)])      // 10 px apart across the seam
    #expect(sim.nodes[0].nb == [1] && sim.nodes[2].nb.isEmpty)
    #expect(abs(sim.dist(0, 1) - 10) < 1e-9)
}

@Test func nodesDriftAndWrapOnTheTorus() {
    let sim = makeSim()
    place(sim, [(1999, 10)])
    sim.nodes[0].vx = 100
    sim.nodes[0].vy = -100
    sim.advance(realDt: 0.05)
    #expect(abs(sim.nodes[0].x - 4) < 1e-9)       // 1999 + 5 wraps to 4
    #expect(abs(sim.nodes[0].y - 5) < 1e-9)
}

@Test func fireSendsToNearestRestingNeighbours() {
    let sim = makeSim()
    let ring = (1...10).map { k in (500 + Double(k) * 10, 500.0) }   // 10…100 px away
    place(sim, [(500, 500), (500, 505)] + ring)
    sim.nodes[1].state = .refractory              // nearest of all, but not resting

    #expect(sim.fire(0))
    #expect(sim.nodes[0].state == .firing)
    #expect(sim.spikes.count == 8)                // excitatory fanout
    #expect(Set(sim.spikes.map(\.b)) == Set(2...9))
    #expect(sim.spikes.allSatisfy { $0.a == 0 && $0.gen == 0 && !$0.inh })
    // Deterministic transit: distance / 150 px/s, floored at 0.12 s.
    #expect(abs(sim.spikes.first { $0.b == 2 }!.dur - 0.12) < 1e-9)
    #expect(abs(sim.spikes.first { $0.b == 7 }!.dur - 60.0 / 150) < 1e-9)
    #expect(!sim.fire(0))                         // already firing
}

@Test func inhibitoryUnitsSendFewerInhibitorySpikes() {
    let ring = (1...10).map { k in (500 + Double(k) * 10, 500.0) }
    let sim = makeSim()
    place(sim, [(500, 500)] + ring, inh: [0])
    sim.fire(0)
    #expect(sim.spikes.count == 4)
    #expect(sim.spikes.allSatisfy { $0.inh })

    let off = makeSim { $0.inhibition = false }    // inhibition off: an ordinary unit
    place(off, [(500, 500)] + ring, inh: [0])
    off.fire(0)
    #expect(off.spikes.count == 8 && off.spikes.allSatisfy { !$0.inh })
}

@Test func thresholdTwoNeedsTwoHitsThenCascades() {
    let sim = makeSim()
    // T at the centre, two sources 60 px away (0.4 s transit).
    place(sim, [(500, 500), (560, 500), (500, 560)])
    sim.fire(1)
    sim.fire(2)
    run(sim, seconds: 0.3)
    #expect(sim.nodes[0].state == .resting && sim.nodes[0].charge == 0)
    run(sim, seconds: 0.15)
    #expect(sim.nodes[0].state == .firing)
    #expect(sim.nodes[0].gen == 1)                // one generation past the seeds
    #expect(sim.trails.count >= 2)                // landed spikes leave trails
}

@Test func inhibitoryHitSubtractsHalf() {
    let sim = makeSim()
    // The inhibitory unit is closer, so its hit lands first (0.2 s).
    place(sim, [(500, 500), (560, 500), (500, 560), (470, 500)], inh: [3])
    sim.fire(3)
    sim.fire(1)
    sim.fire(2)
    run(sim, seconds: 0.25)
    #expect(sim.nodes[0].charge == -0.5)
    run(sim, seconds: 0.2)
    #expect(sim.nodes[0].charge == 1.5)           // 2 − 0.5 < r = 2
    #expect(sim.nodes[0].state == .resting)
}

@Test func partialChargeDecays() {
    let sim = makeSim()
    place(sim, [(500, 500), (560, 500)])
    sim.fire(1)
    run(sim, seconds: 0.45)
    #expect(sim.nodes[0].charge == 1)
    run(sim, seconds: 2.5)                        // 2.55 s since the hit
    #expect(sim.nodes[0].charge == 1)
    run(sim, seconds: 0.1)                        // past the 2.6 s window
    #expect(sim.nodes[0].charge == 0)
}

@Test func stateMachineFiringRefractoryResting() {
    let sim = makeSim()
    place(sim, [(500, 500)])
    sim.fire(0)
    run(sim, seconds: 0.3)
    #expect(sim.nodes[0].state == .firing)
    run(sim, seconds: 0.1)                        // past FIRE (0.34 s)
    #expect(sim.nodes[0].state == .refractory)
    run(sim, seconds: 3.0)
    #expect(sim.nodes[0].state == .refractory)
    run(sim, seconds: 0.2)                        // past REFRAC (3.1 s)
    #expect(sim.nodes[0].state == .resting)
}

@Test func randomDelaysAreClampedExponential() {
    let sim = makeSim { $0.randomDelays = true }
    var ratios: [Double] = []
    for _ in 0..<300 {
        place(sim, [(500, 500), (600, 500)], width: 800, height: 800)
        sim.fire(0)
        ratios.append(sim.spikes[0].dur / (100.0 / 150))
    }
    #expect(ratios.allSatisfy { $0 * (100.0 / 150) >= 0.05 && $0 * (100.0 / 150) <= 2.4 })
    #expect(Set(ratios.map { ($0 * 1000).rounded() }).count > 150)   // actually random
    let mean = ratios.reduce(0, +) / Double(ratios.count)
    #expect(mean > 0.8 && mean < 1.2)            // Exp(1/mean): mean ratio ≈ 1
}

@Test func seedAtFiresRUnitsInOneCascade() {
    for r in 1...3 {
        let sim = makeSim { $0.threshold = r }
        // Seed with three excitatory neighbours and one inhibitory one.
        place(sim, [(500, 500), (520, 500), (500, 520), (480, 500), (500, 480)], inh: [1])
        let cid = sim.seedAt(0)
        let firing = sim.nodes.indices.filter { sim.nodes[$0].state == .firing }
        #expect(firing.count == r)
        #expect(!firing.contains(1))              // inhibitory neighbours are never co-seeds
        #expect(firing.allSatisfy { sim.nodes[$0].cid == cid })
        #expect(sim.openCascades == 1)
        #expect(sim.pulses.filter { $0.big }.count == r)   // seeds get the big pulse
    }
}

@Test func randomSeedNeedsThreeNeighbours() {
    let sim = makeSim()
    place(sim, [(500, 500), (520, 500), (500, 520)])   // each has two neighbours
    sim.randomSeed()
    #expect(sim.nodes.allSatisfy { $0.state == .resting })
    place(sim, [(500, 500), (520, 500), (500, 520), (520, 520)])
    sim.randomSeed()
    #expect(sim.nodes.contains { $0.state == .firing })
}

@Test func reachingHalfTheGraphPercolates() {
    let sim = makeSim()
    place(sim, (0..<10).map { k in (100 + Double(k) * 150, 500.0) })   // isolated nodes
    let cid = sim.seedAt(0)
    for i in 1...3 { sim.fire(i, gen: 1, cid: cid) }
    #expect(sim.shocks.isEmpty && sim.percolations == 0)
    sim.fire(4, gen: 1, cid: cid)                 // 5 of 10
    #expect(sim.shocks.count == 1 && sim.percolations == 1)
    #expect(sim.shocks[0].x == 100)               // ring starts at the seed
    sim.fire(5, gen: 1, cid: cid)
    #expect(sim.shocks.count == 1)                // once per cascade
}

@Test func quietCascadesCloseAndRecordTheirShare() {
    let sim = makeSim()
    place(sim, (0..<10).map { k in (100 + Double(k) * 150, 500.0) })
    let cid = sim.seedAt(0)
    for i in 1...3 { sim.fire(i, gen: 1, cid: cid) }
    sim.fire(9)                                   // a lone fizzle in its own cascade
    run(sim, seconds: 1.5)
    #expect(sim.openCascades == 0)
    #expect(sim.lastShare == 0.4)                 // 4 of 10; the fizzle isn't recorded
    #expect(sim.bestShare == 0.4)
}

@Test func speedMultiplierAndDtCap() {
    let sim = makeSim { $0.speed = 2.0 }
    place(sim, [(500, 500)])
    sim.advance(realDt: 0.01)
    #expect(abs(sim.clock - 0.02) < 1e-12)
    sim.advance(realDt: 0.5)                      // capped at 50 ms real → 0.1 s sim
    #expect(abs(sim.clock - 0.12) < 1e-12)
}

@Test func ambientWavesSeedShortlyAfterStart() {
    let sim = makeSim { $0.ambientWaves = true }
    sim.reset(width: 1100, height: 1000)
    run(sim, seconds: 0.6)
    #expect(sim.nodes.allSatisfy { $0.state == .resting })
    run(sim, seconds: 0.2)                        // first seed at 0.7 s
    #expect(sim.nodes.contains { $0.state == .firing })
    #expect(sim.ambient >= 0.65 * 3.5 - 0.2 && sim.ambient <= 1.35 * 3.5)
}

@Test func readoutHistorySamplesTheActiveShare() {
    let sim = makeSim()
    place(sim, (0..<4).map { k in (100 + Double(k) * 300, 500.0) })
    sim.fire(0)
    run(sim, seconds: 0.11)
    let latest = sim.history[(sim.historyHead + PercolationSim.historyLength - 1) % PercolationSim.historyLength]
    #expect(latest == 0.25)
}

/// The blog keeps the model near a sharp threshold on purpose: at r = 2
/// with inhibition, about half of all cascades percolate. Fast-forward
/// isolated cascades on fresh graphs and check the port sits there too.
struct CascadeStats { let rate: Double; let medianShare: Double }

func cascadeStats(threshold: Int, trials: Int, width: Double = 1250, height: Double = 800) -> CascadeStats {
    var percolated = 0
    var shares: [Double] = []
    for trial in 0..<trials {
        let sim = makeSim(seed: UInt64(1000 + trial)) { $0.threshold = threshold }
        sim.reset(width: width, height: height)
        sim.randomSeed()
        var t = 0.0
        while (sim.openCascades > 0 || !sim.spikes.isEmpty) && t < 40 {
            sim.advance(realDt: 0.05)
            t += 0.05
        }
        if sim.percolations > 0 { percolated += 1 }
        shares.append(sim.lastShare ?? 0)
    }
    shares.sort()
    return CascadeStats(rate: Double(percolated) / Double(trials), medianShare: shares[shares.count / 2])
}

@Test func thresholdTwoSitsNearThePercolationThreshold() {
    let s2 = cascadeStats(threshold: 2, trials: 60)
    print("r=2: percolation rate \(s2.rate), median share \(s2.medianShare)")
    #expect(s2.rate > 0.2 && s2.rate < 0.8)
}

@Test func thresholdOrdersCascadeSize() {
    let s1 = cascadeStats(threshold: 1, trials: 20)
    let s3 = cascadeStats(threshold: 3, trials: 20)
    print("r=1: rate \(s1.rate); r=3: rate \(s3.rate), median share \(s3.medianShare)")
    #expect(s1.rate > 0.8)                        // r = 1 floods
    #expect(s3.rate < 0.2)                        // r = 3 mostly fizzles
}
