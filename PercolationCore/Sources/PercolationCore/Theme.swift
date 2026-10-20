import Foundation

/// Components are gamma-encoded sRGB in 0...1.
public struct RGBA: Equatable, Sendable {
    public let r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    /// Straight-line mix in sRGB: `t` = 0 gives self, 1 gives `other`.
    public func mixed(with other: RGBA, _ t: Double) -> RGBA {
        RGBA(r + (other.r - r) * t, g + (other.g - g) * t,
             b + (other.b - b) * t, a + (other.a - a) * t)
    }

    /// WCAG relative luminance, as the blog computes it.
    public var luminance: Double {
        func f(_ c: Double) -> Double {
            c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
    }
}

/// The blog's token roles, one colour each.
public struct Theme: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let background: RGBA
    public let ink: RGBA      // nodes, mesh, readout text (blog --color-ink)
    public let accent: RGBA   // seeds, charge arcs, glow (blog --color-accent-energy)
    public let warm: RGBA     // later generations warm toward it (blog --color-warning)
    public let inhib: RGBA    // inhibitory units and spikes (blog --color-info)

    /// The blog switches alpha tables and blend mode on this.
    public var isDark: Bool { background.luminance < 0.25 }

    /// Cascade depth → colour: the seed is the accent, later generations
    /// warm toward `warm`, stopping 85% of the way (blog GEN_STEPS = 6).
    public static let genSteps = 6
    public var genColors: [RGBA] {
        (0..<Self.genSteps).map { k in
            accent.mixed(with: warm, Double(k) / Double(Self.genSteps - 1) * 0.85)
        }
    }

    /// Readout label colour (blog --color-ink-faint: 60% ink over the bg).
    public var inkFaint: RGBA { background.mixed(with: ink, 0.6) }
}

public enum Themes {
    // Blog tokens (global.css), oklch → sRGB.
    // Dark: bg oklch(17.5% .006 80), ink oklch(91% .008 88),
    // accent oklch(74% .14 45), warning oklch(80% .11 80), info oklch(72% .09 225)
    public static let dark = Theme(
        id: "dark", name: "Dark (blog)",
        background: RGBA(0.0701, 0.0636, 0.0532),
        ink:        RGBA(0.8915, 0.8824, 0.8603),
        accent:     RGBA(0.9507, 0.5482, 0.3603),
        warm:       RGBA(0.8899, 0.7130, 0.4054),
        inhib:      RGBA(0.3791, 0.6928, 0.8121))

    // Light: bg oklch(97.03% .007 88.6), ink oklch(21.89% .0065 78.2),
    // accent oklch(54% .1342 44.9), warning oklch(65% .12 70),
    // info oklch(53.49% .0743 222.8)
    public static let light = Theme(
        id: "light", name: "Light (blog)",
        background: RGBA(0.9687, 0.9608, 0.9411),
        ink:        RGBA(0.1098, 0.1020, 0.0902),
        accent:     RGBA(0.6744, 0.3143, 0.1279),
        warm:       RGBA(0.7425, 0.5049, 0.1894),
        inhib:      RGBA(0.2089, 0.4654, 0.5511))

    public static let midnight = Theme(
        id: "midnight", name: "Midnight",
        background: RGBA(0.039, 0.071, 0.125),   // deep navy
        ink:        RGBA(0.624, 0.776, 0.910),   // ice blue
        accent:     RGBA(0.941, 0.659, 0.251),   // amber
        warm:       RGBA(1.000, 0.878, 0.588),   // pale gold
        inhib:      RGBA(0.659, 0.600, 0.910))   // lavender

    public static let ember = Theme(
        id: "ember", name: "Ember",
        background: RGBA(0.078, 0.051, 0.039),   // near-black warm
        ink:        RGBA(0.690, 0.439, 0.353),   // smoked copper
        accent:     RGBA(1.000, 0.478, 0.200),   // bright ember
        warm:       RGBA(1.000, 0.800, 0.400),   // flame yellow
        inhib:      RGBA(0.420, 0.620, 0.700))   // cool slate

    public static let aurora = Theme(
        id: "aurora", name: "Aurora",
        background: RGBA(0.039, 0.090, 0.071),   // dark spruce
        ink:        RGBA(0.561, 0.847, 0.753),   // pale teal
        accent:     RGBA(0.910, 0.345, 0.659),   // magenta-pink
        warm:       RGBA(0.710, 0.560, 1.000),   // violet
        inhib:      RGBA(0.400, 0.620, 0.950))   // sky blue

    public static let mono = Theme(
        id: "mono", name: "Mono",
        background: RGBA(0, 0, 0),
        ink:        RGBA(0.690, 0.690, 0.690),
        accent:     RGBA(1, 1, 1),
        warm:       RGBA(0.780, 0.780, 0.780),
        inhib:      RGBA(0.500, 0.500, 0.500))

    public static let all: [Theme] = [dark, light, midnight, ember, aurora, mono]

    public static func byID(_ id: String) -> Theme {
        all.first { $0.id == id } ?? dark
    }
}
