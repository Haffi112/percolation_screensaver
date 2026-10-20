# Percolation Screensaver

![Ten seconds of the saver in the Dark theme: ambient seeds ignite cascades that sweep the drifting graph; twice a cascade reaches half the graph and percolates, sending a shock ring across the field](docs/media/percolation.gif)

*Ten seconds of the Dark theme at r = 2, rendered by the saver itself. Ambient seeds ignite cascades; at 4.7 s and again at 9.8 s one reaches half the graph and percolates.*

A native macOS screensaver running the live percolation instrument from the hero of the owner's blog: bootstrap percolation with inhibition on a drifting random geometric graph. Nodes drift on a torus and the edge set rewires twice a second; a resting unit fires once excitatory minus inhibitory hits reach the threshold r; about one unit in eight is inhibitory (a slate square) and cancels half a hit, which carves fronts into fingers and islands. Spikes leave fading trails tinted by cascade depth, firing units burst into sparks, and a cascade that reaches half the graph percolates and sends a shock ring across the field. At r = 2 roughly half of all cascades percolate, which is what makes each one worth watching. A corner readout plots the share of recently fired units and keeps the last and best cascade.

It is a port of `src/components/PercolationField.astro` from the blog, minus the pointer, sound and panel. See `docs/plans/2026-07-05-percolation-screensaver-design.md` for the original design.

## Requirements

- macOS 13+ with Metal (any Mac from the last decade)
- Xcode (the shaders compile at runtime, so the optional Metal toolchain download is not needed)
- XcodeGen (`brew install xcodegen`)

## Usage

| Target | What it does |
|---|---|
| `make test` | Run the simulation unit tests, including a fast-forwarded check that r = 2 sits near the percolation threshold |
| `make preview` | Build and open the dev app (frame-pacing stats: `/usr/bin/log stream --predicate 'subsystem == "is.haffi.Percolation"'`) |
| `make install` | Build Release, copy to `~/Library/Screen Savers`, reload legacyScreenSaver |
| `make clean` | Remove build output and the generated Xcode project |

After `make install`: System Settings → Screen Saver → Percolation (under "Other"). The Options… button opens the configuration sheet.

The preview app also renders offscreen through the same code path as the saver, without opening a window:

```sh
APP=build/Build/Products/Release/PercolationPreview.app/Contents/MacOS/PercolationPreview
$APP --snapshot out.png --at 3,8 --size 1600x1000 --theme ember --delays   # out-3.0.png, out-8.0.png
$APP --bench 1800 --size 2560x1440                                          # CPU/GPU ms per frame
```

The GIF above is a `--record` run (the sim steps at 60 Hz between frames), encoded with a 96-colour palette; a 3% fuzz lets unchanged-looking pixels stay transparent between frames, which halves the file:

```sh
$APP --record frames --fps 15 --from 0.3 --to 10.3 --size 960x600 --scale 1 --theme dark --seed 7
ffmpeg -framerate 15 -i frames/frame-%04d.png \
  -vf "split[a][b];[a]palettegen=max_colors=96:stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle" \
  -loop 0 raw.gif
magick raw.gif -fuzz 3% -layers OptimizeTransparency docs/media/percolation.gif
```

## Configuration

| Option | Values |
|---|---|
| Theme | 6 palettes: Dark and Light (the blog's tokens), Midnight, Ember, Aurora, Mono |
| Density | sparse → dense. A zoom: node spacing and edge radius scale together, so the mean degree, and with it the percolation behaviour, stays the blog's |
| Waves | calm → lively: mean gap between ambient seeds |
| Speed | 0.25× – 2× |
| Recovery time | 1 – 10 s refractory pause (blog: 3.1 s) |
| Threshold | r = 1 floods, r = 2 sits near the threshold, r = 3 mostly fizzles |
| Inhibition | on: slate squares subtract half a hit; off: every unit is excitatory |
| Random delays | transit times drawn from an exponential, giving first-passage-percolation-style ragged fronts |
| Readout | the corner instrument; it drifts a few points over minutes so it never sits on the same pixels |

Settings are read when the saver starts, so changes apply the next time it runs. If macOS shows a stale version after reinstalling, run `killall legacyScreenSaver` (`make install` already does this) and reopen System Settings.

## How it is built

- `PercolationCore/` — pure-Swift simulation and scene builder (simulation state → GPU primitives, following the blog's `draw()` call for call, torus seams included), unit-tested
- `Saver/` — `ScreenSaverView` on a `CAMetalLayer`, the Metal renderer (one instanced draw per blend layer; analytic anti-aliased lines, discs, rings, arcs and glows), the readout and the configuration sheet
- `PreviewApp/` — dev harness with offscreen snapshot and benchmark modes
- `project.yml` — XcodeGen project definition

Blending happens on gamma-encoded sRGB values, as in a browser canvas, so the blog's alphas and its additive 'lighter' blooms on dark themes carry over unchanged.

## A note on macOS 14+

Since Sonoma, `legacyScreenSaver` often never calls `stopAnimation()` when the screensaver is dismissed, and the host process stays alive. A saver that relies on that call keeps animating, invisibly, until logout. This one listens for the `com.apple.screensaver.willstop` distributed notification and exits the host process, the same workaround the Aerial saver uses; macOS starts a fresh host next time.

## Acknowledgments

Developed with assistance from Claude Code.
