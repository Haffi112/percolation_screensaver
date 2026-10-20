/// Simulation parameters. The first block is user-configurable via the
/// screensaver's Options sheet; the second block are the blog hero's model
/// constants (PercolationField.astro), in its units: CSS px and seconds.
/// The simulation runs in those units on a virtual field; the view scales
/// the field to the screen, so the dynamics never depend on display size.
public struct SimConfig: Sendable {
    // User-configurable
    public var threshold: Int = 2                // r: net hits needed to fire
    public var inhibition: Bool = true           // inhibitory units take part
    public var randomDelays: Bool = false        // transit time ~ Exp(1/mean)
    public var ambientWaves: Bool = true         // seed cascades unattended
    public var waveMeanSeconds: Double = 3.5     // mean gap between ambient seeds
    public var speed: Double = 1.0               // global time multiplier
    public var refractory: Double = 3.1          // s, pause after firing

    // Blog constants
    public var fireDuration: Double = 0.34       // s in the firing state
    public var decay: Double = 2.6               // s partial charge lingers
    public var msgSpeed: Double = 150            // px/s spike speed
    public var inhibFraction: Double = 0.12      // share of inhibitory units
    public var inhibWeight: Double = 0.5         // weight of one inhibitory hit
    public var radius: Double = 132              // px, edge existence radius
    public var areaPerNode: Double = 11000 / 1.8 // px² per node (blog DENSITY)
    public var relink: Double = 0.55             // s between edge rebuilds
    public var fanout: Int = 8                   // spikes an excitatory unit sends
    public var fanoutInhib: Int = 4              // …and an inhibitory one
    public var trailLife: Double = 1.5           // s a landed spike's trail lingers
    public var percolationShare: Double = 0.5    // cascade share that percolates

    public init() {}
}
