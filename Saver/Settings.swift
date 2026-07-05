import Foundation
import ScreenSaver
import PercolationCore

/// User settings persisted via ScreenSaverDefaults (works both inside
/// legacyScreenSaver and in the preview app).
struct Settings {
    static let moduleName = "is.haffi.Percolation"

    var themeID: String
    var pixelsPerNode: Double
    var waveMeanSeconds: Double
    var speed: Double
    var refractoryMeanSeconds: Double
    var messageSpeedMode: MessageSpeedMode

    static var defaults: ScreenSaverDefaults {
        ScreenSaverDefaults(forModuleWithName: moduleName)
            ?? ScreenSaverDefaults(forModuleWithName: "PercolationFallback")!
    }

    static func load() -> Settings {
        let d = defaults
        d.register(defaults: [
            "themeID": "dark",
            "pixelsPerNode": 4500.0,
            "waveMeanSeconds": 3.5,
            "speed": 1.0,
            "refractoryMeanSeconds": 3.4,
            "messageSpeedMode": MessageSpeedMode.constant.rawValue,
        ])
        return Settings(
            themeID: d.string(forKey: "themeID") ?? "dark",
            pixelsPerNode: d.double(forKey: "pixelsPerNode"),
            waveMeanSeconds: d.double(forKey: "waveMeanSeconds"),
            speed: d.double(forKey: "speed"),
            refractoryMeanSeconds: d.double(forKey: "refractoryMeanSeconds"),
            messageSpeedMode: MessageSpeedMode(
                rawValue: d.string(forKey: "messageSpeedMode") ?? "") ?? .constant)
    }

    func save() {
        let d = Settings.defaults
        d.set(themeID, forKey: "themeID")
        d.set(pixelsPerNode, forKey: "pixelsPerNode")
        d.set(waveMeanSeconds, forKey: "waveMeanSeconds")
        d.set(speed, forKey: "speed")
        d.set(refractoryMeanSeconds, forKey: "refractoryMeanSeconds")
        d.set(messageSpeedMode.rawValue, forKey: "messageSpeedMode")
        d.synchronize()
    }

    var theme: Theme { Themes.byID(themeID) }

    func simConfig() -> SimConfig {
        var c = SimConfig()
        c.pixelsPerNode = pixelsPerNode
        c.waveMeanSeconds = waveMeanSeconds
        c.speed = speed
        c.refractoryMeanMs = refractoryMeanSeconds * 1000
        c.messageSpeedMode = messageSpeedMode
        return c
    }
}
