import Testing
@testable import PercolationCore

@Test func sixThemesWithUniqueIDs() {
    #expect(Themes.all.count == 6)
    #expect(Set(Themes.all.map(\.id)).count == 6)
}

@Test func lookupByIDFallsBackToDark() {
    #expect(Themes.byID("ember").id == "ember")
    #expect(Themes.byID("nonsense").id == "dark")
}

@Test func onlyTheLightThemeIsPaper() {
    #expect(Themes.all.filter { !$0.isDark }.map(\.id) == ["light"])
}

@Test func generationsRunFromAccentTowardWarm() {
    let t = Themes.dark
    let g = t.genColors
    #expect(g.count == 6)
    #expect(g[0] == t.accent)
    #expect(abs(g[5].r - (t.accent.r + (t.warm.r - t.accent.r) * 0.85)) < 1e-12)
}

@Test func configDefaultsMatchBlog() {
    let c = SimConfig()
    #expect(c.threshold == 2 && c.inhibition && !c.randomDelays)
    #expect(c.fireDuration == 0.34 && c.refractory == 3.1 && c.decay == 2.6)
    #expect(c.radius == 132 && c.msgSpeed == 150)
    #expect(c.fanout == 8 && c.fanoutInhib == 4)
    #expect(c.inhibFraction == 0.12 && c.inhibWeight == 0.5)
}
