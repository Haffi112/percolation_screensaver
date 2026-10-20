import AppKit
import PercolationCore

/// Programmatic Options sheet. Slider mappings:
///   density:  0 (sparse, 9000 pt²/node) … 1 (dense, 2200 pt²/node)
///   waves:    0 (calm, mean 10s) … 1 (lively, mean 2s)
/// The model switches mirror the blog's panel (threshold, inhibition,
/// random delays).
final class ConfigSheetController: NSObject {
    let window: NSPanel

    private let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let densitySlider = NSSlider(value: 0.5, minValue: 0, maxValue: 1,
                                         target: nil, action: nil)
    private let waveSlider = NSSlider(value: 0.8, minValue: 0, maxValue: 1,
                                      target: nil, action: nil)
    private let speedSlider = NSSlider(value: 1, minValue: 0.25, maxValue: 2,
                                       target: nil, action: nil)
    private let recoverySlider = NSSlider(value: 3.1, minValue: 1, maxValue: 10,
                                          target: nil, action: nil)
    private let thresholdControl = NSSegmentedControl(labels: ["r = 1", "r = 2", "r = 3"],
                                                      trackingMode: .selectOne,
                                                      target: nil, action: nil)
    private let inhibitionBox = NSButton(checkboxWithTitle: "Inhibition (slate squares cancel half a hit)",
                                         target: nil, action: nil)
    private let delaysBox = NSButton(checkboxWithTitle: "Random delays (exponential transit times)",
                                     target: nil, action: nil)
    private let readoutBox = NSButton(checkboxWithTitle: "Show the readout",
                                      target: nil, action: nil)

    override init() {
        window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
                         styleMask: [.titled], backing: .buffered, defer: true)
        // Hosts (System Settings, third-party apps) may close() the sheet;
        // without this the panel would be over-released on a second Options click.
        window.isReleasedWhenClosed = false
        super.init()

        themePopup.addItems(withTitles: Themes.all.map(\.name))
        let model = NSStackView(views: [inhibitionBox, delaysBox])
        model.orientation = .vertical
        model.alignment = .leading
        model.spacing = 6

        let grid = NSGridView(views: [
            [label("Theme"), themePopup],
            [label("Density (sparse → dense)"), densitySlider],
            [label("Waves (calm → lively)"), waveSlider],
            [label("Speed (0.25× → 2×)"), speedSlider],
            [label("Recovery time (1–10 s)"), recoverySlider],
            [label("Threshold"), thresholdControl],
            [label("Model"), model],
            [label("Readout"), readoutBox],
        ])
        grid.rowSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: 6).rowAlignment = .firstBaseline

        let ok = NSButton(title: "OK", target: self, action: #selector(okPressed))
        ok.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPressed))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [cancel, ok])

        let stack = NSStackView(views: [grid, buttons])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)

        for slider in [densitySlider, waveSlider, speedSlider, recoverySlider] {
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
        recoverySlider.doubleValue = s.recoverySeconds
        thresholdControl.selectedSegment = s.threshold - 1
        inhibitionBox.state = s.inhibition ? .on : .off
        delaysBox.state = s.randomDelays ? .on : .off
        readoutBox.state = s.showReadout ? .on : .off
    }

    @objc private func okPressed() {
        var s = Settings.load()
        s.themeID = Themes.all[max(0, themePopup.indexOfSelectedItem)].id
        s.pixelsPerNode = 9000 - densitySlider.doubleValue * (9000 - 2200)
        s.waveMeanSeconds = 10 - waveSlider.doubleValue * 8
        s.speed = speedSlider.doubleValue
        s.recoverySeconds = recoverySlider.doubleValue
        s.threshold = max(0, thresholdControl.selectedSegment) + 1
        s.inhibition = inhibitionBox.state == .on
        s.randomDelays = delaysBox.state == .on
        s.showReadout = readoutBox.state == .on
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
