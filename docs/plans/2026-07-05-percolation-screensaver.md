# Percolation Screensaver Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** A native macOS screensaver (`Percolation.saver`) replicating the bootstrap-percolation animation from the blog's `GraphField.astro`, with a configuration sheet (theme, density, wave frequency, speed, refractory period, message-speed mode).

**Architecture:** Pure-Swift simulation in a local SPM package `PercolationCore` (unit-tested with `swift test`), consumed by two XcodeGen-generated targets: the `.saver` bundle (ScreenSaverView + Core Graphics rendering) and a `PercolationPreview` dev app hosting the same view for visual iteration. Design doc: `docs/plans/2026-07-05-percolation-screensaver-design.md`. Reference JS source: `~/Dropbox/Personal/blog/src/components/GraphField.astro`.

**Tech Stack:** Swift 5.9+, ScreenSaver framework, Core Graphics, Swift Testing (`import Testing`), XcodeGen, Make.

**Repo layout when done:**

```
percolation_screensaver/
├── Makefile
├── project.yml                  # XcodeGen spec (xcodeproj is generated, gitignored)
├── Config/SaverInfo.plist
├── PercolationCore/             # SPM package: simulation + themes, no AppKit
│   ├── Package.swift
│   ├── Sources/PercolationCore/{RNG,SimConfig,Theme,Simulation}.swift
│   └── Tests/PercolationCoreTests/SimulationTests.swift
├── Saver/                       # shared by .saver bundle and preview app
│   ├── PercolationView.swift
│   ├── Settings.swift
│   └── ConfigSheet.swift
└── PreviewApp/main.swift
```

---

### Task 1: Tooling + PercolationCore package scaffold

**Files:**
- Create: `.gitignore`
- Create: `PercolationCore/Package.swift`
- Create: `PercolationCore/Sources/PercolationCore/RNG.swift`

**Step 1: Install xcodegen (not yet installed; brew is at /opt/homebrew/bin/brew)**

Run: `brew install xcodegen`
Expected: xcodegen installed; `xcodegen --version` prints a version.

**Step 2: Create `.gitignore`**

```gitignore
build/
Percolation.xcodeproj/
PercolationCore/.build/
.DS_Store
```

**Step 3: Create the package**

`PercolationCore/Package.swift`:

```swift
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PercolationCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PercolationCore", targets: ["PercolationCore"])
    ],
    targets: [
        .target(name: "PercolationCore"),
        .testTarget(name: "PercolationCoreTests", dependencies: ["PercolationCore"]),
    ]
)
```

`PercolationCore/Sources/PercolationCore/RNG.swift` — seedable RNG so tests are deterministic:

```swift
/// SplitMix64 — tiny seedable RNG so simulation tests are deterministic.
public struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
```

**Step 4: Verify the package builds**

Run: `cd PercolationCore && swift build && swift test; cd ..`
Expected: builds cleanly; test run reports zero tests (no test files yet). If `swift test` errors on an empty test target, that's fine — it gets its first file in Task 2.

**Step 5: Commit**

```bash
git add .gitignore PercolationCore
git commit -m "chore: scaffold PercolationCore package and tooling"
```

---

### Task 2: SimConfig + Themes

**Files:**
- Create: `PercolationCore/Sources/PercolationCore/SimConfig.swift`
- Create: `PercolationCore/Sources/PercolationCore/Theme.swift`
- Create: `PercolationCore/Tests/PercolationCoreTests/ThemeTests.swift`

**Step 1: Write failing tests**

`ThemeTests.swift`:

```swift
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
```

**Step 2: Run tests to verify they fail**

Run: `cd PercolationCore && swift test; cd ..`
Expected: FAIL — `Themes`/`SimConfig` not defined.

**Step 3: Implement**

`SimConfig.swift`:

```swift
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
```

`Theme.swift` — blog oklch tokens pre-converted to sRGB (via oklab matrices), plus four screensaver-only palettes:

```swift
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
```

**Step 4: Run tests to verify they pass**

Run: `cd PercolationCore && swift test; cd ..`
Expected: PASS (3 tests).

**Step 5: Commit**

```bash
git add PercolationCore
git commit -m "feat: sim config and six color themes"
```

---

### Task 3: Node, Message, and field seeding

**Files:**
- Create: `PercolationCore/Sources/PercolationCore/Simulation.swift`
- Create: `PercolationCore/Tests/PercolationCoreTests/SimulationTests.swift`

**Step 1: Write failing tests**

`SimulationTests.swift`:

```swift
import Testing
import Foundation
@testable import PercolationCore

func makeSim(_ configure: (inout SimConfig) -> Void = { _ in }) -> PercolationSim {
    var c = SimConfig()
    configure(&c)
    return PercolationSim(config: c, seed: 42)
}

func testNode(_ x: Double, _ y: Double, refrMs: Double = 3000) -> Node {
    Node(x: x, y: y, vx: 0, vy: 0, r: 1.5, refrMs: refrMs)
}

@Test func seedingScalesWithArea() {
    let sim = makeSim()
    sim.reset(width: 1000, height: 900)          // 900_000 / 4500 = 200
    #expect(sim.nodes.count == 200)
    #expect(sim.nodes.allSatisfy { $0.x >= 0 && $0.x <= 1000 && $0.y >= 0 && $0.y <= 900 })
    #expect(sim.nodes.allSatisfy { $0.state == .resting })
}

@Test func seedingClampsToBounds() {
    let sim = makeSim()
    sim.reset(width: 100, height: 100)           // tiny preview → floor of 40
    #expect(sim.nodes.count == 40)
    sim.reset(width: 6000, height: 3000)         // 5K+: 4000 raw → cap 800
    #expect(sim.nodes.count == 800)
}

@Test func refractoryJitterIsWithin20Percent() {
    let sim = makeSim { $0.refractoryMeanMs = 5000 }
    sim.reset(width: 1000, height: 900)
    #expect(sim.nodes.allSatisfy { $0.refrMs >= 4000 && $0.refrMs <= 6000 })
}
```

**Step 2: Run tests to verify they fail**

Run: `cd PercolationCore && swift test; cd ..`
Expected: FAIL — `PercolationSim`/`Node` not defined.

**Step 3: Implement**

`Simulation.swift` (this task adds the types, `reset`, `advance` shell; `fire`/`step` bodies come in Tasks 4–6 — include empty stubs so it compiles):

```swift
import Foundation

public enum NodeState: Equatable, Sendable {
    case resting, active, refractory
}

/// Reference type on purpose: messages hold their endpoints, mirroring the
/// blog's JS object graph.
public final class Node {
    public var x: Double, y: Double
    public var hx: Double, hy: Double   // home anchor for the weak spring
    public var vx: Double, vy: Double
    public let r: Double
    public var state: NodeState = .resting
    public var stateT: Double = 0       // sim-time of last state change
    public var pot: Int = 0             // messages collected toward K
    public var potT: Double = 0
    public var refrMs: Double

    init(x: Double, y: Double, vx: Double, vy: Double, r: Double, refrMs: Double) {
        self.x = x; self.y = y; self.hx = x; self.hy = y
        self.vx = vx; self.vy = vy
        self.r = r; self.refrMs = refrMs
    }
}

public final class Message {
    public let a: Node, b: Node
    public let start: Double
    public let dur: Double
    public let gen: Int
    init(a: Node, b: Node, start: Double, dur: Double, gen: Int) {
        self.a = a; self.b = b; self.start = start; self.dur = dur; self.gen = gen
    }
    public func progress(at now: Double) -> Double {
        dur > 0 ? min(1, (now - start) / dur) : 1
    }
}

public final class PercolationSim {
    public var config: SimConfig
    public internal(set) var nodes: [Node] = []
    public internal(set) var msgs: [Message] = []
    public private(set) var now: Double = 0       // sim-time, ms
    public private(set) var width: Double = 0
    public private(set) var height: Double = 0
    var rng: SplitMix64
    var nextAmbient: Double = 0                   // tests set this to .infinity

    public init(config: SimConfig = SimConfig(), seed: UInt64 = .random(in: .min ... .max)) {
        self.config = config
        self.rng = SplitMix64(seed: seed)
    }

    func rand(_ a: Double, _ b: Double) -> Double {
        a + Double.random(in: 0..<1, using: &rng) * (b - a)
    }

    public func reset(width: Double, height: Double) {
        self.width = width
        self.height = height
        let raw = Int(width * height / config.pixelsPerNode)
        let count = min(800, max(40, raw))
        nodes = (0..<count).map { _ in
            Node(x: rand(0, width), y: rand(0, height),
                 vx: rand(-config.drift, config.drift),
                 vy: rand(-config.drift, config.drift),
                 r: rand(1.1, 2.4),
                 refrMs: config.refractoryMeanMs * rand(0.8, 1.2))
        }
        msgs = []
        now = 0
        nextAmbient = 0
    }

    /// Advance by wall-clock milliseconds; `speed` scales sim time.
    /// dt capped at 50ms like the blog, so a paused/hidden frame doesn't jump.
    public func advance(realDtMs: Double) {
        let dt = min(50, realDtMs) * config.speed
        now += dt
        step(dt: dt)
    }

    public func fire(_ n: Node, from: Node? = nil, gen: Int = 0) {
        // Task 4
    }

    func step(dt: Double) {
        // Tasks 5–6
    }
}
```

**Step 4: Run tests to verify they pass**

Run: `cd PercolationCore && swift test; cd ..`
Expected: PASS (6 tests total).

**Step 5: Commit**

```bash
git add PercolationCore
git commit -m "feat: node/message types and density-scaled field seeding"
```

---

### Task 4: fire() — activation and message fanout

**Files:**
- Modify: `PercolationCore/Sources/PercolationCore/Simulation.swift` (replace `fire` stub)
- Modify: `PercolationCore/Tests/PercolationCoreTests/SimulationTests.swift`

**Step 1: Write failing tests**

Append to `SimulationTests.swift`:

```swift
@Test func fireActivatesAndTargetsNearestRestedNeighbours() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let hub = testNode(0, 0)
    let near = [testNode(10, 0), testNode(0, 20), testNode(-30, 0), testNode(0, -40)]
    let fifth = testNode(60, 60)         // 5th nearest — beyond fanout of 4
    let far = testNode(500, 0)           // beyond linkDist
    let busy = testNode(5, 5)            // nearest of all, but refractory
    busy.state = .refractory
    sim.nodes = [hub, fifth, far, busy] + near

    sim.fire(hub)

    #expect(hub.state == .active)
    #expect(hub.pot == 0)
    #expect(sim.msgs.count == 4)
    #expect(Set(sim.msgs.map { ObjectIdentifier($0.b) }) ==
            Set(near.map(ObjectIdentifier.init)))
    #expect(sim.msgs.allSatisfy { $0.gen == 1 && $0.a === hub })
    // constant mode: duration = distance / msgSpeed
    let m = sim.msgs.first { $0.b === near[0] }!
    #expect(abs(m.dur - 10 / sim.config.msgSpeed) < 0.001)
}

@Test func fireExcludesSenderAndRespectsMaxGen() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let a = testNode(0, 0), b = testNode(10, 0), c = testNode(20, 0)
    sim.nodes = [a, b, c]

    sim.fire(b, from: a, gen: 3)
    #expect(sim.msgs.count == 1)         // only c; a is excluded as sender
    #expect(sim.msgs[0].b === c)
    #expect(sim.msgs[0].gen == 4)

    sim.msgs = []
    sim.fire(c, gen: sim.config.maxGen)  // wave has run its course
    #expect(c.state == .active)
    #expect(sim.msgs.isEmpty)
}

@Test func randomModeDurationsAreClampedExponential() {
    let sim = makeSim { $0.messageSpeedMode = .random }
    sim.nextAmbient = .infinity
    var mults: [Double] = []
    for _ in 0..<200 {
        let a = testNode(0, 0), b = testNode(100, 0)
        sim.nodes = [a, b]
        sim.msgs = []
        sim.fire(a)
        let base = 100 / sim.config.msgSpeed
        mults.append(sim.msgs[0].dur / base)
    }
    #expect(mults.allSatisfy { $0 >= 0.15 && $0 <= 4.0 })
    #expect(Set(mults.map { ($0 * 1000).rounded() }).count > 100)  // actually random
}
```

**Step 2: Run tests to verify they fail**

Run: `cd PercolationCore && swift test; cd ..`
Expected: FAIL — fire() is a stub, msgs stays empty.

**Step 3: Implement fire()**

Replace the stub in `Simulation.swift`:

```swift
    /// Fire a node: glow, then send messages to its nearest RESTED
    /// neighbours (excluding whoever delivered the triggering message).
    public func fire(_ n: Node, from: Node? = nil, gen: Int = 0) {
        n.state = .active
        n.stateT = now
        n.pot = 0
        guard gen < config.maxGen else { return }  // wave has run its course

        let maxD2 = config.linkDist * config.linkDist
        var targets: [(node: Node, d2: Double)] = []
        for m in nodes where m !== n && m !== from && m.state == .resting {
            let dx = m.x - n.x, dy = m.y - n.y
            let d2 = dx * dx + dy * dy
            if d2 < maxD2 { targets.append((m, d2)) }
        }
        targets.sort { $0.d2 < $1.d2 }

        let maxMsgs = max(260, nodes.count * 2)    // cap scales with big displays
        for (m, d2) in targets.prefix(config.fanout) {
            guard msgs.count < maxMsgs else { break }
            let base = d2.squareRoot() / config.msgSpeed
            let mult: Double
            switch config.messageSpeedMode {
            case .constant:
                mult = 1
            case .random:
                // Exponential(1) via inverse CDF; clamped so messages are
                // never instantaneous and stragglers don't linger forever.
                mult = min(4.0, max(0.15, -log(1 - rand(0, 1))))
            }
            msgs.append(Message(a: n, b: m, start: now, dur: base * mult, gen: gen + 1))
        }
    }
```

**Step 4: Run tests to verify they pass**

Run: `cd PercolationCore && swift test; cd ..`
Expected: PASS (9 tests).

**Step 5: Commit**

```bash
git add PercolationCore
git commit -m "feat: node firing with rested-neighbour fanout and message speed modes"
```

---

### Task 5: step() — motion, state machine, delivery, potential decay

**Files:**
- Modify: `PercolationCore/Sources/PercolationCore/Simulation.swift` (replace `step` stub)
- Modify: `PercolationCore/Tests/PercolationCoreTests/SimulationTests.swift`

**Step 1: Write failing tests**

Append:

```swift
/// Advance sim in ≤50ms slices (advance() caps dt at 50).
func run(_ sim: PercolationSim, ms: Double) {
    var left = ms
    while left > 0 {
        sim.advance(realDtMs: min(50, left))
        left -= 50
    }
}

@Test func stateMachineActiveToRefractoryToResting() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let n = testNode(0, 0, refrMs: 1000)
    sim.nodes = [n]
    sim.fire(n)
    run(sim, ms: 700)                    // past ACTIVE_MS (600)
    #expect(n.state == .refractory)
    run(sim, ms: 1100)                   // past refrMs
    #expect(n.state == .resting)
}

@Test func kThresholdTwoMessagesRequiredThenCascades() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let target = testNode(0, 0)
    let s1 = testNode(100, 0), s2 = testNode(0, 100)
    // s1–s2 distance ≈141 < linkDist, so each sender also messages the other,
    // but both are non-resting (active) by then only if fired... fire both now:
    sim.nodes = [target, s1, s2]
    sim.fire(s1)                          // sends to target and s2? s2 still resting → yes
    sim.fire(s2)                          // now active, sends to target only (s1 not resting)
    // target receives 2 messages ~1176ms later (100px / 0.085 px/ms)
    run(sim, ms: 600)
    #expect(target.state == .resting && target.pot <= 1)   // first not yet / partially arrived
    run(sim, ms: 800)
    #expect(target.state == .active)      // K=2 reached → fired
}

@Test func singleMessagePotentialDecays() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    let target = testNode(0, 0)
    let s = testNode(100, 0)
    sim.nodes = [target, s]
    sim.fire(s)
    run(sim, ms: 1400)                    // message arrived (~1176ms)
    #expect(target.pot == 1)
    #expect(target.state == .resting)     // one message < K
    run(sim, ms: 2800)                    // past POT_MS (2600)
    #expect(target.pot == 0)              // charge leaked away
}

@Test func speedMultiplierScalesSimTime() {
    let sim = makeSim { $0.speed = 2.0 }
    sim.nextAmbient = .infinity
    sim.nodes = [testNode(0, 0)]
    sim.advance(realDtMs: 10)
    #expect(sim.now == 20)
    sim.advance(realDtMs: 100)            // capped at 50 real ms → 100 sim ms
    #expect(sim.now == 120)
}
```

**Step 2: Run tests to verify they fail**

Run: `cd PercolationCore && swift test; cd ..`
Expected: FAIL — step() is a stub; states never transition, messages never deliver.

**Step 3: Implement step() (delivery + motion; ambient seeding lands in Task 6)**

```swift
    func step(dt: Double) {
        let k = dt / 16.7   // normalise to the blog's 60fps baseline
        for n in nodes {
            // Weak spring toward home anchor + a whisper of noise, so the
            // field drifts forever without clumping.
            n.vx += (n.hx - n.x) * 0.00035 * k + rand(-0.02, 0.02) * k
            n.vy += (n.hy - n.y) * 0.00035 * k + rand(-0.02, 0.02) * k

            // State clock: active → refractory → rest; collected potential
            // leaks away if the second message never arrives.
            if n.state == .active, now - n.stateT > config.activeMs {
                n.state = .refractory
                n.stateT = now
            } else if n.state == .refractory, now - n.stateT > n.refrMs {
                n.state = .resting
            }
            if n.pot > 0, now - n.potT > config.potMs { n.pot = 0 }

            n.vx = max(-0.5, min(0.5, n.vx * 0.995))
            n.vy = max(-0.5, min(0.5, n.vy * 0.995))
            n.x += n.vx * k
            n.y += n.vy * k
        }

        // Two-phase delivery, same as the blog: collect arrivals first,
        // deliver AFTER msgs is reassigned, so cascade messages spawned by
        // fire() land in the new array instead of being discarded.
        var arrivals: [Message] = []
        let dropD2 = (config.linkDist * 1.35) * (config.linkDist * 1.35)
        msgs = msgs.filter { p in
            if now - p.start >= p.dur {
                arrivals.append(p)
                return false
            }
            // Drop messages whose endpoints drifted apart (edge vanished).
            let dx = p.a.x - p.b.x, dy = p.a.y - p.b.y
            return dx * dx + dy * dy < dropD2
        }
        for p in arrivals {
            guard p.b.state == .resting else { continue }
            p.b.pot += 1
            p.b.potT = now
            if p.b.pot >= config.k { fire(p.b, from: p.a, gen: p.gen) }
        }

        // Ambient wave seeding — Task 6.
        if now >= nextAmbient {
            seedWave()
            let mean = config.waveMeanSeconds * 1000
            nextAmbient = now + rand(0.65 * mean, 1.35 * mean)
        }
    }

    public func seedWave() {
        // Task 6
    }
```

**Step 4: Run tests to verify they pass**

Run: `cd PercolationCore && swift test; cd ..`
Expected: PASS (13 tests).

**Step 5: Commit**

```bash
git add PercolationCore
git commit -m "feat: simulation step — motion, K-threshold delivery, state machine"
```

---

### Task 6: Ambient wave seeding

**Files:**
- Modify: `PercolationCore/Sources/PercolationCore/Simulation.swift` (replace `seedWave` stub)
- Modify: `PercolationCore/Tests/PercolationCoreTests/SimulationTests.swift`

**Step 1: Write failing tests**

```swift
@Test func seedWaveFiresTwoAdjacentNodesAtFullDepth() {
    let sim = makeSim()
    sim.nextAmbient = .infinity
    // A cluster: whichever seed is picked, its nearest rested neighbour is in range.
    sim.nodes = [testNode(0, 0), testNode(30, 0), testNode(0, 30), testNode(30, 30)]
    sim.seedWave()
    #expect(sim.nodes.filter { $0.state == .active }.count == 2)
    // Full cascade depth: seeds fire at gen 0, so their messages carry gen 1.
    #expect(sim.msgs.allSatisfy { $0.gen == 1 })
    #expect(!sim.msgs.isEmpty)
}

@Test func ambientSeedingHappensDuringAdvance() {
    let sim = makeSim()                   // nextAmbient starts at 0
    sim.reset(width: 1000, height: 900)
    sim.advance(realDtMs: 16.7)           // first step seeds immediately
    #expect(sim.nodes.contains { $0.state == .active })
    #expect(sim.nextAmbient > sim.now)    // rescheduled within 0.65–1.35 × mean
    let mean = sim.config.waveMeanSeconds * 1000
    #expect(sim.nextAmbient - sim.now <= 1.35 * mean + 1)
}
```

**Step 2: Run tests to verify they fail**

Run: `cd PercolationCore && swift test; cd ..`
Expected: FAIL — seedWave() is a stub.

**Step 3: Implement**

```swift
    /// Ambient activity, promoted from the blog for unattended display:
    /// fire a random rested node plus its nearest rested neighbour at FULL
    /// cascade depth (the blog throttles ambient waves to ~3 hops; with no
    /// pointer to trigger big cascades, ambient waves are the show).
    /// Two adjacent seeds give shared neighbours a chance to reach K=2.
    public func seedWave() {
        let rested = nodes.filter { $0.state == .resting }
        guard let seed = rested.randomElement(using: &rng) else { return }
        fire(seed)
        var best: Node?
        var bestD2 = config.linkDist * config.linkDist
        for m in rested where m !== seed {
            let dx = m.x - seed.x, dy = m.y - seed.y
            let d2 = dx * dx + dy * dy
            if d2 < bestD2 { best = m; bestD2 = d2 }
        }
        if let best { fire(best) }
    }
```

**Step 4: Run tests to verify they pass**

Run: `cd PercolationCore && swift test; cd ..`
Expected: PASS (15 tests).

**Step 5: Commit**

```bash
git add PercolationCore
git commit -m "feat: ambient wave seeding at full cascade depth"
```

---

### Task 7: Xcode project, Settings, and a minimal .saver that builds

**Files:**
- Create: `project.yml`
- Create: `Config/SaverInfo.plist`
- Create: `Saver/Settings.swift`
- Create: `Saver/PercolationView.swift` (background fill only; full rendering in Task 8)
- Create: `Makefile`

**Step 1: Create `project.yml`**

```yaml
name: Percolation
options:
  bundleIdPrefix: is.haffi
  deploymentTarget:
    macOS: "13.0"
  createIntermediateGroups: true
settings:
  base:
    SWIFT_VERSION: "5.9"
    CODE_SIGN_IDENTITY: "-"
    CODE_SIGN_STYLE: Manual
packages:
  PercolationCore:
    path: PercolationCore
targets:
  Percolation:
    type: bundle
    platform: macOS
    sources: [Saver]
    dependencies:
      - package: PercolationCore
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: is.haffi.Percolation
        PRODUCT_NAME: Percolation
        WRAPPER_EXTENSION: saver
        INFOPLIST_FILE: Config/SaverInfo.plist
  PercolationPreview:
    type: application
    platform: macOS
    sources: [Saver, PreviewApp]
    dependencies:
      - package: PercolationCore
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: is.haffi.PercolationPreview
        GENERATE_INFOPLIST_FILE: YES
schemes:
  Percolation:
    build:
      targets:
        Percolation: all
  PercolationPreview:
    build:
      targets:
        PercolationPreview: all
```

(PreviewApp dir doesn't exist until Task 8 — create it now with an empty `main.swift` placeholder, filled in Task 8. XcodeGen errors on missing source dirs.)

`PreviewApp/main.swift` placeholder:

```swift
// Filled in Task 8.
import AppKit
```

Wait — an app target with only `import AppKit` builds but does nothing when run; that's fine for this task (we only need the .saver to build).

**Step 2: Create `Config/SaverInfo.plist`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>$(EXECUTABLE_NAME)</string>
    <key>CFBundleIdentifier</key>
    <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$(PRODUCT_NAME)</string>
    <key>CFBundlePackageType</key>
    <string>BNDL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>NSPrincipalClass</key>
    <string>PercolationView</string>
</dict>
</plist>
```

The `@objc(PercolationView)` attribute in Step 4 strips the Swift module prefix, so `NSPrincipalClass` is the bare name — this is the classic Swift-screensaver gotcha.

**Step 3: Create `Saver/Settings.swift`**

```swift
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
        ScreenSaverDefaults(forModuleWithName: moduleName)!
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
```

**Step 4: Create minimal `Saver/PercolationView.swift`**

```swift
import ScreenSaver
import PercolationCore

@objc(PercolationView)
public final class PercolationView: ScreenSaverView {
    private var sim: PercolationSim
    private var theme: Theme
    private var lastFrame: CFTimeInterval = 0

    public override init?(frame: NSRect, isPreview: Bool) {
        let settings = Settings.load()
        sim = PercolationSim(config: settings.simConfig())
        theme = settings.theme
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1.0 / 60.0
    }

    public required init?(coder: NSCoder) {
        let settings = Settings.load()
        sim = PercolationSim(config: settings.simConfig())
        theme = settings.theme
        super.init(coder: coder)
        animationTimeInterval = 1.0 / 60.0
    }

    public override func startAnimation() {
        super.startAnimation()
        reloadSettings()
        lastFrame = 0
    }

    /// Re-read defaults (the Options sheet may have changed them) and reseed.
    private func reloadSettings() {
        let settings = Settings.load()
        theme = settings.theme
        sim.config = settings.simConfig()
        sim.reset(width: bounds.width, height: bounds.height)
    }

    public override func animateOneFrame() {
        let t = CACurrentMediaTime()
        let dtMs = lastFrame == 0 ? 16.7 : (t - lastFrame) * 1000
        lastFrame = t
        if sim.width != bounds.width || sim.height != bounds.height {
            sim.reset(width: bounds.width, height: bounds.height)
        }
        sim.advance(realDtMs: dtMs)
        setNeedsDisplay(bounds)
    }

    public override func draw(_ rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(cgColor(theme.background))
        ctx.fill(bounds)
        // Task 8: edges, nodes, messages.
    }

    func cgColor(_ c: RGBA, alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: c.a * alpha)
    }
}
```

**Step 5: Create `Makefile`**

```make
DERIVED := build
SAVER   := $(DERIVED)/Build/Products/Release/Percolation.saver
DEST    := $(HOME)/Library/Screen Savers

.PHONY: gen build test preview install clean

gen:
	xcodegen generate

build: gen
	xcodebuild -project Percolation.xcodeproj -scheme Percolation \
	  -configuration Release -derivedDataPath $(DERIVED) build

test:
	cd PercolationCore && swift test

preview: gen
	xcodebuild -project Percolation.xcodeproj -scheme PercolationPreview \
	  -configuration Debug -derivedDataPath $(DERIVED) build
	open "$(DERIVED)/Build/Products/Debug/PercolationPreview.app"

install: build
	rm -rf "$(DEST)/Percolation.saver"
	mkdir -p "$(DEST)"
	cp -R "$(SAVER)" "$(DEST)/"
	@echo "Installed. System Settings → Screen Saver → Percolation."

clean:
	rm -rf $(DERIVED) Percolation.xcodeproj
```

**Step 6: Build and verify the bundle**

Run: `make build`
Expected: BUILD SUCCEEDED.

Run: `ls build/Build/Products/Release/Percolation.saver/Contents/MacOS/ && plutil -p build/Build/Products/Release/Percolation.saver/Contents/Info.plist | grep -i principal`
Expected: `Percolation` executable exists; `NSPrincipalClass => PercolationView`.

If xcodebuild fails on code signing, retry with `CODE_SIGNING_ALLOWED=NO` appended, or keep ad-hoc (`CODE_SIGN_IDENTITY=-`); ad-hoc is required for the saver to load locally on Sonoma+.

**Step 7: Commit**

```bash
git add project.yml Config Saver PreviewApp Makefile
git commit -m "feat: buildable .saver bundle with settings persistence"
```

---

### Task 8: Full rendering port + PreviewApp

**Files:**
- Modify: `Saver/PercolationView.swift`
- Modify: `PreviewApp/main.swift`

**Step 1: Port the canvas rendering (from GraphField.astro `draw()`)**

Replace `draw(_:)` in `PercolationView.swift` and add helpers:

```swift
    public override func draw(_ rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(cgColor(theme.background))
        ctx.fill(bounds)
        drawEdges(ctx)
        drawNodes(ctx)
        drawMessages(ctx)
    }

    /// Hairline mesh. Alpha is quantised into 5 buckets so the whole mesh
    /// strokes in ~5 draw calls instead of thousands (same trick as the blog).
    private func drawEdges(_ ctx: CGContext) {
        let buckets = 5
        let paths = (0..<buckets).map { _ in CGMutablePath() }
        let linkDist = sim.config.linkDist
        let maxD2 = linkDist * linkDist
        let nodes = sim.nodes
        for i in nodes.indices {
            let a = nodes[i]
            for j in (i + 1)..<nodes.count {
                let b = nodes[j]
                let dx = a.x - b.x, dy = a.y - b.y
                let d2 = dx * dx + dy * dy
                if d2 > maxD2 { continue }
                let t = 1 - d2.squareRoot() / linkDist
                let bi = min(buckets - 1, Int(t * Double(buckets)))
                paths[bi].move(to: CGPoint(x: a.x, y: a.y))
                paths[bi].addLine(to: CGPoint(x: b.x, y: b.y))
            }
        }
        ctx.setLineWidth(0.75)
        for bi in 0..<buckets {
            ctx.setStrokeColor(cgColor(theme.edge, alpha: 0.16 * (Double(bi) + 0.5) / Double(buckets)))
            ctx.addPath(paths[bi])
            ctx.strokePath()
        }
    }

    private func drawNodes(_ ctx: CGContext) {
        let cfg = sim.config
        let now = sim.now
        ctx.setLineWidth(1)
        for n in sim.nodes {
            let p = CGPoint(x: n.x, y: n.y)
            switch n.state {
            case .active:
                // Brighter, larger, with an expanding pulse ring.
                let pa = min(1, (now - n.stateT) / cfg.activeMs)
                ctx.setFillColor(cgColor(theme.energy, alpha: 0.95))
                ctx.fillEllipse(in: circleRect(p, n.r * 1.5))
                ctx.setStrokeColor(cgColor(theme.energy, alpha: 0.5 * (1 - pa)))
                ctx.strokeEllipse(in: circleRect(p, n.r + pa * 16))
            case .refractory:
                // Dimmed dot + recovery arc refilling from the top.
                let pr = min(1, (now - n.stateT) / n.refrMs)
                ctx.setFillColor(cgColor(theme.node, alpha: 0.25))
                ctx.fillEllipse(in: circleRect(p, n.r))
                ctx.setStrokeColor(cgColor(theme.node, alpha: 0.55))
                strokeArc(ctx, center: p, radius: n.r + 2.5, progress: pr)
            case .resting:
                ctx.setFillColor(cgColor(theme.node, alpha: 0.65))
                ctx.fillEllipse(in: circleRect(p, n.r))
                // Primed: partial charge arc shows pot/K progress to firing.
                if n.pot > 0 {
                    ctx.setStrokeColor(cgColor(theme.energy, alpha: 0.6))
                    strokeArc(ctx, center: p, radius: n.r + 2.5,
                              progress: Double(n.pot) / Double(cfg.k))
                }
            }
        }
    }

    /// Small bright particles with a soft halo.
    private func drawMessages(_ ctx: CGContext) {
        let now = sim.now
        for m in sim.msgs {
            let prog = m.progress(at: now)
            let p = CGPoint(x: m.a.x + (m.b.x - m.a.x) * prog,
                            y: m.a.y + (m.b.y - m.a.y) * prog)
            ctx.setFillColor(cgColor(theme.energy, alpha: 0.16))
            ctx.fillEllipse(in: circleRect(p, 5))
            ctx.setFillColor(cgColor(theme.energy, alpha: 0.9))
            ctx.fillEllipse(in: circleRect(p, 1.7))
        }
    }

    private func circleRect(_ c: CGPoint, _ r: Double) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    /// Arc from 12 o'clock, sweeping clockwise by `progress` of a full turn.
    private func strokeArc(_ ctx: CGContext, center: CGPoint, radius: Double, progress: Double) {
        let prog = min(progress, 0.9999)   // full circle: start==end draws nothing
        guard prog > 0 else { return }
        ctx.beginPath()
        ctx.addArc(center: center, radius: radius,
                   startAngle: .pi / 2,
                   endAngle: .pi / 2 - 2 * .pi * prog,
                   clockwise: true)
        ctx.strokePath()
    }
```

Note: the view is not flipped (y-up), so the sim's y-axis is mirrored vs the blog — irrelevant, the field is statistically symmetric. If the recovery arc visually refills the "wrong" way in Step 3, flip the `clockwise` flag and negate the endAngle offset; it's cosmetic.

**Step 2: Fill in `PreviewApp/main.swift`**

```swift
import AppKit

// Dev harness: hosts the exact ScreenSaverView in a window. We drive
// animateOneFrame with our own timer because ScreenSaverView's internal
// timer is only reliable under legacyScreenSaver, not in a host app.
let app = NSApplication.shared
app.setActivationPolicy(.regular)

let rect = NSRect(x: 0, y: 0, width: 1280, height: 800)
let window = NSWindow(contentRect: rect,
                      styleMask: [.titled, .closable, .resizable],
                      backing: .buffered, defer: false)
window.title = "Percolation Preview"

let view = PercolationView(frame: rect, isPreview: false)!
view.autoresizingMask = [.width, .height]
window.contentView = view
window.center()
window.makeKeyAndOrderFront(nil)
view.startAnimation()

let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
    view.animateOneFrame()
}
RunLoop.main.add(timer, forMode: .common)

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let delegate = AppDelegate()
app.delegate = delegate
app.activate(ignoringOtherApps: true)
app.run()
```

**Step 3: Build and visually verify**

Run: `make preview`
Expected: window opens showing — against the dark plum background — a drifting mesh of lavender dots with faint edges; every few seconds an orange wave ripples outward: firing dots glow with expanding rings, particles crawl along edges, hit dots show partial orange charge arcs then fire, spent dots dim with a slowly refilling lavender recovery arc.

Checklist (compare against the blog hero at `~/Dropbox/Personal/blog` if unsure):
- [ ] waves propagate several hops then die out (never screen-wide seizures)
- [ ] recovery arcs refill over ~3s
- [ ] no clumping after a minute of drift
- [ ] window resize reseeds the field at the new size
- [ ] CPU of PercolationPreview reasonable (< ~25% of one core at 1280×800; check Activity Monitor)

**Step 4: Commit**

```bash
git add Saver PreviewApp
git commit -m "feat: full canvas rendering port and preview app"
```

---

### Task 9: Configuration sheet

**Files:**
- Create: `Saver/ConfigSheet.swift`
- Modify: `Saver/PercolationView.swift` (wire up `configureSheet`)

**Step 1: Create `Saver/ConfigSheet.swift`**

```swift
import AppKit
import PercolationCore

/// Programmatic Options sheet. Slider mappings:
///   density:  0 (sparse, 9000 px²/node) … 1 (dense, 2200 px²/node)
///   waves:    0 (calm, mean 10s) … 1 (lively, mean 2s)
final class ConfigSheetController: NSObject {
    let window: NSPanel

    private let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let densitySlider = NSSlider(value: 0.5, minValue: 0, maxValue: 1,
                                         target: nil, action: nil)
    private let waveSlider = NSSlider(value: 0.8, minValue: 0, maxValue: 1,
                                      target: nil, action: nil)
    private let speedSlider = NSSlider(value: 1, minValue: 0.25, maxValue: 2,
                                       target: nil, action: nil)
    private let refractorySlider = NSSlider(value: 3.4, minValue: 1, maxValue: 10,
                                            target: nil, action: nil)
    private let modePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    override init() {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
                         styleMask: [.titled], backing: .buffered, defer: true)
        super.init()

        themePopup.addItems(withTitles: Themes.all.map(\.name))
        modePopup.addItems(withTitles: ["Constant", "Random (exponential)"])

        let grid = NSGridView(views: [
            [label("Theme"), themePopup],
            [label("Density (sparse → dense)"), densitySlider],
            [label("Waves (calm → lively)"), waveSlider],
            [label("Speed (0.25× → 2×)"), speedSlider],
            [label("Recovery time (1–10 s)"), refractorySlider],
            [label("Message speed"), modePopup],
        ])
        grid.rowSpacing = 12
        grid.column(at: 0).xPlacement = .trailing

        let ok = NSButton(title: "OK", target: self, action: #selector(okPressed))
        ok.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPressed))
        let buttons = NSStackView(views: [cancel, ok])

        let stack = NSStackView(views: [grid, buttons])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)

        for slider in [densitySlider, waveSlider, speedSlider, refractorySlider] {
            slider.widthAnchor.constraint(equalToConstant: 240).isActive = true
        }
        window.contentView = stack
        stack.layoutSubtreeIfNeeded()
        window.setContentSize(stack.fittingSize)

        load()
    }

    private func label(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }

    private func load() {
        let s = Settings.load()
        themePopup.selectItem(at: Themes.all.firstIndex { $0.id == s.themeID } ?? 0)
        densitySlider.doubleValue = (9000 - s.pixelsPerNode) / (9000 - 2200)
        waveSlider.doubleValue = (10 - s.waveMeanSeconds) / 8
        speedSlider.doubleValue = s.speed
        refractorySlider.doubleValue = s.refractoryMeanSeconds
        modePopup.selectItem(at: s.messageSpeedMode == .constant ? 0 : 1)
    }

    @objc private func okPressed() {
        var s = Settings.load()
        s.themeID = Themes.all[max(0, themePopup.indexOfSelectedItem)].id
        s.pixelsPerNode = 9000 - densitySlider.doubleValue * (9000 - 2200)
        s.waveMeanSeconds = 10 - waveSlider.doubleValue * 8
        s.speed = speedSlider.doubleValue
        s.refractoryMeanSeconds = refractorySlider.doubleValue
        s.messageSpeedMode = modePopup.indexOfSelectedItem == 1 ? .random : .constant
        s.save()
        dismiss()
    }

    @objc private func cancelPressed() { dismiss() }

    private func dismiss() {
        if let parent = window.sheetParent {
            parent.endSheet(window)
        } else {
            window.orderOut(nil)
        }
    }
}
```

**Step 2: Wire into `PercolationView`**

Add to `PercolationView.swift`:

```swift
    private var sheetController: ConfigSheetController?   // retains target of buttons

    public override var hasConfigureSheet: Bool { true }

    public override var configureSheet: NSWindow? {
        let controller = ConfigSheetController()
        sheetController = controller
        return controller.window
    }
```

**Step 3: Build**

Run: `make build`
Expected: BUILD SUCCEEDED.

**Step 4: Sanity-check the sheet in the preview app**

The preview app reads settings at `startAnimation()`. Quick check without System Settings:

Run: `defaults -currentHost write is.haffi.Percolation themeID ember && make preview`
Expected: preview opens with the Ember palette (near-black warm bg, copper dots, bright orange sparks).

Then reset: `defaults -currentHost write is.haffi.Percolation themeID dark`

Note: ScreenSaverDefaults writes per-host prefs under the module name; if the
`defaults -currentHost` probe doesn't change the theme, check
`~/Library/Preferences/ByHost/is.haffi.Percolation.*.plist` for the actual domain
and adjust the probe (not the code).

**Step 5: Commit**

```bash
git add Saver
git commit -m "feat: configuration sheet with theme, density, waves, speed, recovery, message-speed"
```

---

### Task 10: Install, end-to-end verification, README

**Files:**
- Create: `README.md`

**Step 1: Install**

Run: `make install`
Expected: `Percolation.saver` copied to `~/Library/Screen Savers/`.

**Step 2: End-to-end verification (requires user at the machine)**

1. `open "x-apple.systempreferences:com.apple.ScreenSaver-Settings.extension"` (or System Settings → Screen Saver)
2. Percolation appears under "Other"; selecting it shows a live thumbnail preview.
3. "Options…" opens the config sheet; change theme to Midnight, OK.
4. Preview (or hot-corner trigger) runs full-screen with the Midnight palette.
5. If macOS says the saver can't be opened (signing/quarantine): run
   `xattr -dr com.apple.quarantine ~/Library/Screen\ Savers/Percolation.saver` and
   `codesign --force --deep -s - ~/Library/Screen\ Savers/Percolation.saver`, then
   **quit and reopen System Settings** (legacyScreenSaver caches loaded bundles;
   `killall legacyScreenSaver` also forces a reload after reinstalling).

**Step 3: Write README.md**

Short: what it is (one paragraph + pointer to design doc), `make test`, `make preview`, `make install`, config options table, note that changing settings requires reopening the saver (settings are read at `startAnimation`).

**Step 4: Final full run**

Run: `make test && make build`
Expected: all 15 tests pass, build succeeds.

**Step 5: Commit**

```bash
git add README.md
git commit -m "docs: README with build/install instructions"
```

---

## Known risks / fallbacks

- **xcodebuild -scheme fails ("scheme not found")**: run `xcodegen generate` again; schemes are declared in project.yml. Fallback: `xcodebuild -target Percolation SYMROOT=$PWD/build` (products then at `build/Release/`; update Makefile paths).
- **Saver doesn't appear in System Settings**: check `NSPrincipalClass` is exactly `PercolationView` and the class has `@objc(PercolationView)`; confirm arch with `lipo -info` (must include arm64); re-sign ad-hoc.
- **Blank saver under legacyScreenSaver**: usually a crash in init — check Console.app for `legacyScreenSaver`. The view must not force-unwrap anything display-dependent in `init`.
- **Recovery arc sweeps the wrong direction** (CG y-up vs canvas y-down): flip `clockwise:` and the endAngle sign in `strokeArc`. Cosmetic only.
