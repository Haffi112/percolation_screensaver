/// Components are gamma-encoded sRGB in 0...1.
public struct RGBA: Equatable, Sendable {
    public let r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
}

public struct Theme: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let background: RGBA
    public let node: RGBA      // resting/refractory dots (blog --color-accent-primary)
    public let edge: RGBA      // hairline mesh (blog --color-ink-muted)
    public let energy: RGBA    // firing glow, charge arcs, particles (blog --color-accent-energy)
}

public enum Themes {
    // Blog dark: bg oklch(18.5% .016 305), primary oklch(76% .08 305),
    // ink-muted mix(90%/.012/85 ← 65% → bg), accent oklch(72% .13 35)
    public static let dark = Theme(
        id: "dark", name: "Dark (blog)",
        background: RGBA(0.0795, 0.0664, 0.0960),
        node:       RGBA(0.7401, 0.6455, 0.8566),
        edge:       RGBA(0.5920, 0.5506, 0.5391),
        energy:     RGBA(0.9170, 0.5205, 0.4212))

    // Blog light: bg oklch(97.5% .006 85), primary oklch(39% .1 304),
    // accent oklch(55% .15 30)
    public static let light = Theme(
        id: "light", name: "Light (blog)",
        background: RGBA(0.9747, 0.9666, 0.9501),
        node:       RGBA(0.3173, 0.2081, 0.4387),
        edge:       RGBA(0.4070, 0.3667, 0.3768),
        energy:     RGBA(0.7247, 0.2796, 0.2220))

    public static let midnight = Theme(
        id: "midnight", name: "Midnight",
        background: RGBA(0.039, 0.071, 0.125),   // deep navy
        node:       RGBA(0.624, 0.776, 0.910),   // ice blue
        edge:       RGBA(0.353, 0.447, 0.565),
        energy:     RGBA(0.941, 0.659, 0.251))   // amber

    public static let ember = Theme(
        id: "ember", name: "Ember",
        background: RGBA(0.078, 0.051, 0.039),   // near-black warm
        node:       RGBA(0.690, 0.439, 0.353),   // smoked copper
        edge:       RGBA(0.431, 0.333, 0.282),
        energy:     RGBA(1.000, 0.478, 0.200))   // bright ember

    public static let aurora = Theme(
        id: "aurora", name: "Aurora",
        background: RGBA(0.039, 0.090, 0.071),   // dark spruce
        node:       RGBA(0.561, 0.847, 0.753),   // pale teal
        edge:       RGBA(0.290, 0.447, 0.388),
        energy:     RGBA(0.910, 0.345, 0.659))   // magenta-pink

    public static let mono = Theme(
        id: "mono", name: "Mono",
        background: RGBA(0, 0, 0),
        node:       RGBA(0.690, 0.690, 0.690),
        edge:       RGBA(0.400, 0.400, 0.400),
        energy:     RGBA(1, 1, 1))

    public static let all: [Theme] = [dark, light, midnight, ember, aurora, mono]

    public static func byID(_ id: String) -> Theme {
        all.first { $0.id == id } ?? dark
    }
}
