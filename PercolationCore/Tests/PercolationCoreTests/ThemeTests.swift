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

@Test func configDefaultsMatchBlog() {
    let c = SimConfig()
    #expect(c.pixelsPerNode == 4500)
    #expect(c.k == 2)
    #expect(c.fanout == 4)
    #expect(c.maxGen == 6)
    #expect(c.linkDist == 150)
}
