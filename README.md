# Percolation Screensaver

A native macOS screensaver running a bootstrap-percolation "knowledge graph" animation: drifting nodes joined by a hairline mesh, message particles traveling between them, a K=2 activation threshold, refractory recovery arcs, and ambient waves that keep the cascade alive. It is a port of the animated hero on the owner's blog. See `docs/plans/2026-07-05-percolation-screensaver-design.md` for the design.

## Requirements

- macOS 13+
- Xcode
- XcodeGen (`brew install xcodegen`)

## Usage

| Target | What it does |
|---|---|
| `make test` | Run the simulation unit tests |
| `make preview` | Build and open the dev app (frame-pacing stats: `log stream --predicate 'subsystem == "is.haffi.Percolation"'`) |
| `make install` | Build Release, copy to `~/Library/Screen Savers`, reload legacyScreenSaver |
| `make clean` | Remove build output and the generated Xcode project |

After `make install`: System Settings → Screen Saver → Percolation (under "Other"). The Options… button opens the configuration sheet.

## Configuration

| Option | Values |
|---|---|
| Theme | 6 palettes: Dark and Light (from the blog), Midnight, Ember, Aurora, Mono |
| Density | sparse → dense |
| Waves | calm → lively |
| Speed | 0.25× – 2× |
| Recovery time | 1 – 10 s |
| Message speed | Constant, or Random — exponential travel times give first-passage-percolation-style ragged wavefronts |

Settings are read when the saver starts, so changes apply the next time it runs. If macOS shows a stale version after reinstalling, run `killall legacyScreenSaver` (`make install` already does this) and reopen System Settings.

## Project layout

- `PercolationCore/` — pure-Swift simulation, unit-tested
- `Saver/` — ScreenSaverView, rendering, and the configuration sheet
- `PreviewApp/` — dev harness
- `project.yml` — XcodeGen project definition

## Acknowledgments

Developed with assistance from Claude Code.
