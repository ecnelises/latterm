import AppKit

@MainActor
protocol InstantReplayControlsDelegate: AnyObject {
    var recording: DVR? { get }
    var playbackTimestamp: Int64? { get }
    func seek(to fraction: Double)
    func step(_ direction: Int32)
    func export(from start: Int64, to end: Int64)
    func replayControlsDidClose()
}

@MainActor
final class InstantReplayControlsController: NSWindowController, NSWindowDelegate {
    private enum ExportState {
        case idle
        case choosingStart
        case choosingEnd(start: Int64)
    }

    private let content: ReplayControlsView
    private weak var playback: InstantReplayControlsDelegate?
    private weak var displayedRecording: DVR?
    private var exportState: ExportState = .idle

    init(playback: InstantReplayControlsDelegate) {
        self.playback = playback
        let frame = NSRect(x: 0, y: 0, width: 602, height: 43)
        content = ReplayControlsView(frame: frame)
        let panel = ReplayPanel(contentRect: frame, styleMask: [.titled, .closable, .resizable, .utilityWindow],
                                backing: .buffered, defer: false)
        super.init(window: panel)
        panel.title = NSLocalizedString("Instant Replay Control", comment: "Window title")
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = true
        panel.titlebarAppearsTransparent = true
        panel.alphaValue = ReplayControlsView.idleAlpha
        panel.contentMinSize = NSSize(width: 270, height: frame.height)
        panel.contentMaxSize = NSSize(width: .greatestFiniteMagnitude, height: frame.height)
        panel.contentView = content
        panel.delegate = self
        content.slider.target = self
        content.slider.action = #selector(sliderMoved)
        content.exportButton.target = self
        content.exportButton.action = #selector(advanceExport)
        content.cancelButton.target = self
        content.cancelButton.action = #selector(cancelExport)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        playback?.replayControlsDidClose()
    }

    override func keyDown(with event: NSEvent) {
        switch event.characters?.utf16.first {
        case UInt16(NSLeftArrowFunctionKey): playback?.step(-1)
        case UInt16(NSRightArrowFunctionKey): playback?.step(1)
        case 27: close()
        default: return
        }
        refresh()
    }

    @objc private func sliderMoved() {
        playback?.seek(to: content.slider.doubleValue)
        refresh()
    }

    @objc private func advanceExport() {
        guard let playback else { return }
        switch exportState {
        case .idle:
            exportState = .choosingStart
            playback.seek(to: 0)
        case .choosingStart:
            guard let timestamp = playback.playbackTimestamp else { return }
            exportState = .choosingEnd(start: timestamp)
            playback.seek(to: 1)
        case .choosingEnd(let start):
            guard let end = playback.playbackTimestamp, end >= start else {
                RLog("Beep: end is before start")
                NSSound.beep()
                return
            }
            playback.export(from: start, to: end)
            exportState = .idle
        }
        refresh()
    }

    @objc private func cancelExport() {
        exportState = .idle
        refresh()
    }

    func refresh() {
        let recording = playback?.recording
        if recording !== displayedRecording {
            displayedRecording = recording
            exportState = .idle
            content.events.updateFrames(in: recording)
        }
        let first = recording?.firstTimeStamp ?? 0
        let last = recording?.lastTimeStamp ?? 0
        let timestamp = playback?.playbackTimestamp
        let progress = timestamp.map { Self.fraction($0, first: first, last: last) } ?? 1
        content.slider.doubleValue = progress
        content.earliest.stringValue = recording == nil ? "" : Self.clockTime(first)
        content.current.stringValue = timestamp.map(Self.clockTime) ?? NSLocalizedString("Live View", comment: "Replay time")
        content.events.selection = nil
        content.exportButton.isEnabled = recording != nil
        switch exportState {
        case .idle:
            content.exportButton.title = NSLocalizedString("Export…", comment: "Export recording")
            content.cancelButton.isHidden = true
        case .choosingStart:
            content.exportButton.title = NSLocalizedString("Set Start", comment: "Select the start of a recording")
            content.cancelButton.isHidden = false
        case .choosingEnd(let start):
            content.exportButton.title = NSLocalizedString("Set End", comment: "Select the end of a recording")
            content.cancelButton.isHidden = false
            let startFraction = Self.fraction(start, first: first, last: last)
            if startFraction < progress {
                content.events.selection = startFraction...progress
            }
        }
        content.needsLayout = true
    }

    fileprivate static func fraction(_ timestamp: Int64, first: Int64, last: Int64) -> Double {
        guard last > first else { return 0 }
        return min(1, max(0, Double(timestamp - first) / Double(last - first)))
    }

    private static func clockTime(_ timestamp: Int64) -> String {
        let date = Date(timeIntervalSince1970: Double(timestamp) / 1_000_000)
        return DateFormatter.localizedString(from: date, dateStyle: Calendar.current.isDateInToday(date) ? .none : .short,
                                             timeStyle: .medium)
    }
}

private final class ReplayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

private final class ReplayControlsView: NSVisualEffectView {
    static let idleAlpha: CGFloat = 0.9
    let slider = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    let events = ReplayEventsView()
    let earliest = NSTextField(labelWithString: "")
    let current = NSTextField(labelWithString: "")
    private let latest = NSTextField(labelWithString: NSLocalizedString("Now", comment: "End of replay timeline"))
    let exportButton = NSButton(title: "", target: nil, action: nil)
    let cancelButton = NSButton(title: NSLocalizedString("Cancel", comment: "Cancel exporting a recording"),
                                target: nil, action: nil)
    private var hover: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .underWindowBackground
        blendingMode = .behindWindow
        slider.controlSize = .mini
        slider.isContinuous = true
        slider.numberOfTickMarks = 2
        slider.tickMarkPosition = .above
        slider.setAccessibilityLabel(NSLocalizedString("Replay position", comment: "Recording slider"))
        for label in [earliest, current, latest] {
            label.font = .systemFont(ofSize: NSFont.systemFontSize(for: .mini))
            label.lineBreakMode = .byClipping
        }
        for button in [exportButton, cancelButton] {
            button.controlSize = .mini
            button.bezelStyle = .rounded
        }
        cancelButton.keyEquivalent = "\u{1b}"
        for view in [events, slider, earliest, latest, current, exportButton, cancelButton] {
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let margin: CGFloat = 12
        let spacing: CGFloat = 6
        let buttonWidth = max(exportButton.fittingSize.width, cancelButton.fittingSize.width, 58)
        let buttonX = bounds.maxX - margin - buttonWidth
        let topY = bounds.midY + 1
        exportButton.frame = NSRect(x: buttonX, y: topY, width: buttonWidth, height: 18)
        cancelButton.frame = exportButton.frame.offsetBy(dx: 0, dy: -18)
        earliest.sizeToFit()
        latest.sizeToFit()
        latest.setFrameOrigin(NSPoint(x: buttonX - spacing - latest.frame.width, y: topY + 1))
        let sliderEnd = latest.frame.minX - spacing
        let earliestWidth = min(earliest.frame.width, max(0, sliderEnd - margin - spacing - 60))
        earliest.frame = NSRect(x: margin, y: topY + 1, width: earliestWidth, height: earliest.frame.height)
        let sliderX = earliest.frame.maxX + spacing
        slider.frame = NSRect(x: sliderX, y: topY, width: max(0, sliderEnd - sliderX), height: 16)
        events.frame = NSRect(x: sliderX + 5, y: slider.frame.maxY - 4,
                              width: max(0, slider.frame.width - 10), height: 4)
        current.sizeToFit()
        let width = min(current.frame.width, slider.frame.width)
        let x = sliderX + slider.doubleValue * slider.frame.width - width / 2
        current.frame = NSRect(x: min(max(sliderX, x), slider.frame.maxX - width),
                               y: topY - 15, width: width, height: current.frame.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hover { removeTrackingArea(hover) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hover = area
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.arrow.set()
        window?.animator().alphaValue = 1
    }

    override func mouseExited(with event: NSEvent) {
        window?.animator().alphaValue = Self.idleAlpha
    }
}

private final class ReplayEventsView: NSView {
    private var fractions: [Double] = []
    var selection: ClosedRange<Double>? { didSet { needsDisplay = true } }

    func updateFrames(in recording: DVR?) {
        fractions.removeAll(keepingCapacity: true)
        if let recording {
            let first = recording.firstTimeStamp
            let last = recording.lastTimeStamp
            var timestamp = first
            while timestamp > 0, timestamp <= last {
                fractions.append(InstantReplayControlsController.fraction(timestamp, first: first, last: last))
                timestamp = recording.firstTimestamp(after: timestamp)
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let width = max(0, bounds.width - 1)
        if let selection {
            let x = (selection.lowerBound * width).rounded()
            NSColor.systemRed.withAlphaComponent(0.5).setFill()
            NSRect(x: x, y: 0, width: (selection.upperBound * width).rounded() - x, height: bounds.height).fill()
        }
        NSColor.labelColor.withAlphaComponent(0.5).setFill()
        var previousX: CGFloat = -1
        for fraction in fractions {
            let x = (fraction * width).rounded()
            guard x != previousX, x >= dirtyRect.minX, x <= dirtyRect.maxX else { continue }
            previousX = x
            NSRect(x: x, y: 0, width: 1, height: bounds.height).fill()
        }
    }
}
