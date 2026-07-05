# Percolation Screensaver — Design

**Date:** 2026-07-05
**Status:** Approved

## Goal

A native macOS screensaver that replicates the bootstrap-percolation "knowledge
graph" animation from the hero section of the author's blog
(`~/Dropbox/Personal/blog/src/components/GraphField.astro`), adapted for
unattended full-screen display, with a configuration sheet.

## Architecture

An Xcode project producing `Percolation.saver` (Swift), with two targets:

- **Percolation** — the `.saver` bundle. `PercolationView: ScreenSaverView`
  drives the animation at 60fps via `animateOneFrame`. macOS instantiates one
  view per display, so multi-monitor support is automatic.
- **PercolationPreview** — a small dev app hosting the same view class in a
  window, for fast iteration without reinstalling the screensaver.

Simulation logic lives in pure Swift types (`PercolationSim`, `Node`,
`Message`) with no AppKit dependency, so it is unit-testable. Rendering is
Core Graphics, a direct port of the blog's canvas code (alpha-bucketed edge
paths, glow pulse rings, refractory refill arcs, particle halos).

Install: build (ad-hoc signed at build time) → copy to `~/Library/Screen Savers/`.

## Simulation (ported from GraphField.astro)

Same mechanics and constants as the blog:

- Density-scaled node count (~1 node / 4500 px²), each node tethered to a home
  anchor by a weak spring, plus drift noise; velocity capped and damped.
- Edges drawn between nodes within 150px (link distance scales with display
  size; node cap raised for 5K displays).
- Firing: 600ms orange glow + expanding pulse ring, then messages to the 4
  nearest *rested* neighbours (excluding the sender).
- Bootstrap percolation threshold **K = 2** (fixed): arriving messages
  accumulate potential (drawn as a partial charge arc); potential leaks after
  ~2.6s if the second message never arrives.
- Refractory period after firing (default 2.6–4.2s, drawn as a clockwise
  refill arc).
- Cascade depth capped at 6 hops; global message cap; messages dropped if
  their endpoints drift out of range.

### Departures from the blog

- **No pointer interaction** (mouse movement exits a screensaver). Instead,
  ambient waves are promoted: two adjacent seeds every few seconds at *full*
  cascade depth (the blog throttles ambient waves to ~3 hops).
- **Display scaling**: node cap and link distance scale with screen area so
  large displays don't look sparse.

## Configuration sheet

Persisted via `ScreenSaverDefaults`, exposed through the standard "Options…"
sheet in System Settings:

| Control | Range / values | Default |
|---|---|---|
| Theme | see palette list below | Dark |
| Node density | Sparse ↔ Dense slider | 1/4500 px² |
| Wave frequency | Calm (~10s) ↔ Lively (~2s) | every 2–5s |
| Animation speed | 0.25× ↔ 2× global multiplier | 1× |
| Refractory period | 1s ↔ 10s mean (±20% per-node jitter) | 3.4s mean (~2.7–4.1s) |
| Message speed | Constant / Random | Constant |

**Random message speed:** travel time = (distance ÷ base speed) × a draw from
Exponential(1), clamped to [0.15, 4.0]. Ragged first-passage-percolation
wavefronts instead of clean rings.

## Color themes

Blog palettes (oklch tokens baked to sRGB) plus additional screensaver-only
themes:

1. **Dark** (default) — bg `oklch(18.5% .016 305)` dark plum; nodes lavender
   `oklch(76% .08 305)`; energy warm orange `oklch(72% .13 35)`.
2. **Light** — warm off-white bg; deep purple nodes `oklch(39% .1 304)`;
   burnt-orange energy `oklch(55% .15 30)`.
3. **Midnight** — deep navy bg; ice-cyan nodes; amber energy.
4. **Ember** — near-black warm bg; smoked copper nodes; bright ember-orange
   energy.
5. **Aurora** — dark spruce-green bg; pale teal nodes; magenta-pink energy.
6. **Mono** — pure black bg; gray nodes; white energy.

Each theme defines: background, node color, edge (ink) color, energy color.

## Testing & verification

- Unit tests (Swift Testing) for the sim: K-threshold firing, state machine
  transitions (rest → active → refractory → rest), cascade depth capping,
  potential decay, exponential-delay clamping, ambient seeding.
- Visual verification via the PercolationPreview app, then by installing the
  `.saver` and checking the System Settings preview and full-screen run.
