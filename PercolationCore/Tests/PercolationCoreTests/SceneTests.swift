import Testing
@testable import PercolationCore

@Test func primitiveLayoutMatchesTheShader() {
    #expect(MemoryLayout<Primitive>.stride == 48)
    #expect(MemoryLayout<Primitive>.offset(of: \.color) == 16)
    #expect(MemoryLayout<Primitive>.offset(of: \.kind) == 40)
}

@Test func edgeAcrossASeamIsDrawnOnBothSides() {
    let sim = makeSim()
    place(sim, [(5, 500), (1995, 500)])
    var scene = Scene()
    SceneBuilder.build(sim, theme: Themes.dark, edgeWidth: 1, into: &scene)
    let edgeLayer = scene.layers[0]
    #expect(!edgeLayer.additive)
    let lines = scene.prims[edgeLayer.range]
    #expect(lines.count == 2)
    #expect(lines.map(\.a.x).sorted() == [5, 2005])   // runs off the left, reappears at the right
}

@Test func darkThemeAlternatesNormalAndAdditiveLayers() {
    let sim = makeSim()
    place(sim, [(500, 500), (520, 500), (500, 520), (520, 520)])
    sim.seedAt(0)
    sim.advance(realDt: 0.02)
    var scene = Scene()
    SceneBuilder.build(sim, theme: Themes.dark, edgeWidth: 1, into: &scene)
    #expect(scene.layers.map(\.additive) == [false, true, false, true])
    SceneBuilder.build(sim, theme: Themes.light, edgeWidth: 1, into: &scene)
    #expect(scene.layers.allSatisfy { !$0.additive })  // paper stays source-over
}

@Test func trailAlphaIsQuantisedToSixths() {
    #expect(SceneBuilder.quantised(0.55) == Float(4) / 6)
    #expect(SceneBuilder.quantised(0.01) == Float(1) / 6)
    #expect(SceneBuilder.quantised(0.75) == Float(5) / 6)
}

@Test func chargeArcRunsBackwardsBelowZero() {
    let sim = makeSim()
    place(sim, [(500, 500)])
    sim.nodes[0].charge = -0.5
    var scene = Scene()
    SceneBuilder.build(sim, theme: Themes.dark, edgeWidth: 1, into: &scene)
    let arcs = scene.prims.filter { $0.kind == PrimitiveKind.arc.rawValue }
    #expect(arcs.count == 1)
    #expect(arcs[0].b.y < 0)                         // anticlockwise sweep
    #expect(abs(arcs[0].b.y + Float.pi / 2) < 1e-5)  // −0.5 / r = 2 → a quarter turn
}
