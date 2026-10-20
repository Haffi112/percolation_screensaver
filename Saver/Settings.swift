import Foundation
import ScreenSaver
import PercolationCore

/// User settings persisted via ScreenSaverDefaults (works both inside
/// legacyScreenSaver and in the preview app).
struct Settings {
    static let moduleName = "is.haffi.Percolation"
    /// Screen area per node at the blog's own density (11000 px² / 1.8).
    static let blogAreaPerNode = 11000.0 / 1.8

    var themeID: String
    var pixelsPerNode: Double          // visual density: screen pt² per node
    var waveMeanSeconds: Double
    var speed: Double
    var recoverySeconds: Double
    var threshold: Int
    var inhibition: Bool
    var randomDelays: Bool
    var showReadout: Bool

    static var defaults: ScreenSaverDefaults {
        ScreenSaverDefaults(forModuleWithName: moduleName)
            ?? ScreenSaverDefaults(forModuleWithName: "PercolationFallback")!
    }

    static func load() -> Settings {
        let d = defaults
        d.register(defaults: [
            "themeID": "dark",
            "pixelsPerNode": blogAreaPerNode,
            "waveMeanSeconds": 3.5,
            "speed": 1.0,
            "recoverySeconds": 3.1,
            "threshold": 2,
            "inhibition": true,
            "messageSpeedMode": "constant",
            "showReadout": true,
        ])
        return Settings(
            themeID: d.string(forKey: "themeID") ?? "dark",
            pixelsPerNode: d.double(forKey: "pixelsPerNode"),
            waveMeanSeconds: d.double(forKey: "waveMeanSeconds"),
            speed: d.double(forKey: "speed"),
            recoverySeconds: d.double(forKey: "recoverySeconds"),
            threshold: min(3, max(1, d.integer(forKey: "threshold"))),
            inhibition: d.bool(forKey: "inhibition"),
            // Kept under the 1.x key so an existing "Random" choice carries over.
            randomDelays: d.string(forKey: "messageSpeedMode") == "random",
            showReadout: d.bool(forKey: "showReadout"))
    }

    func save() {
        let d = Settings.defaults
        d.set(themeID, forKey: "themeID")
        d.set(pixelsPerNode, forKey: "pixelsPerNode")
        d.set(waveMeanSeconds, forKey: "waveMeanSeconds")
        d.set(speed, forKey: "speed")
        d.set(recoverySeconds, forKey: "recoverySeconds")
        d.set(threshold, forKey: "threshold")
        d.set(inhibition, forKey: "inhibition")
        d.set(randomDelays ? "random" : "constant", forKey: "messageSpeedMode")
        d.set(showReadout, forKey: "showReadout")
        d.synchronize()
    }

    var theme: Theme { Themes.byID(themeID) }

    /// Density is a zoom, not a change to the graph: the field is scaled
    /// so that node spacing and edge radius shrink together and the mean
    /// degree, which decides whether cascades percolate, stays the blog's.
    var zoom: Double { (pixelsPerNode / Self.blogAreaPerNode).squareRoot() }

    func simConfig() -> SimConfig {
        var c = SimConfig()
        c.threshold = threshold
        c.inhibition = inhibition
        c.randomDelays = randomDelays
        c.waveMeanSeconds = waveMeanSeconds
        c.speed = speed
        c.refractory = recoverySeconds
        return c
    }
}
