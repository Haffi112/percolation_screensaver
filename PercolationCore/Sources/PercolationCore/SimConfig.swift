/// Simulation parameters. The first block is user-configurable via the
/// screensaver's Options sheet; the second block are the blog's constants
/// (GraphField.astro), kept fixed.
public struct SimConfig: Sendable {
    // User-configurable
    public var pixelsPerNode: Double = 4500      // screen area per node (px²)
    public var waveMeanSeconds: Double = 3.5     // mean gap between ambient waves
    public var speed: Double = 1.0               // global time multiplier
    public var refractoryMeanMs: Double = 3400   // per-node jitter ±20% applied at seed
    public var messageSpeedMode: MessageSpeedMode = .constant

    // Blog constants
    public var linkDist: Double = 150            // px — edge visibility + message reach
    public var drift: Double = 0.24              // px/frame @60fps baseline drift
    public var msgSpeed: Double = 0.085          // px/ms message travel speed
    public var activeMs: Double = 600            // glow duration
    public var k: Int = 2                        // bootstrap percolation threshold
    public var potMs: Double = 2600              // collected potential lifetime
    public var fanout: Int = 4                   // messages per activation
    public var maxGen: Int = 6                   // cascade depth cap

    public init() {}
}

public enum MessageSpeedMode: String, CaseIterable, Sendable {
    case constant
    case random   // travel time × Exponential(1), clamped to [0.15, 4]
}
