import AppKit

/// Keyboard events in the output sheet must stay out of the terminal's responder chain.
@MainActor
final class CommandOutputPanel: NSPanel {
    weak var browser: CommandOutputBrowser?
    private let canvas = Canvas()
    let previous = NSButton()
    let next = NSButton()
    let failure = NSButton()
    let compare = NSButton()
    let backToOutput = NSButton()
    let addedOnly = NSButton(checkboxWithTitle: NSLocalizedString("Added lines only", comment: ""),
                             target: nil, action: nil)
    let heading = NSTextField(labelWithString: "")
    let result = NSTextField(labelWithString: "")
    let filter = NSSearchField()
    let scope = NSSegmentedControl(labels: ["", "", ""], trackingMode: .selectOne, target: nil, action: nil)
    let scroll = NSScrollView()
    let table = NSTableView()
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("output"))
    let empty = NSTextField(labelWithString: "")
    let reveal = NSButton()
    let previousMatch = NSButton()
    let nextMatch = NSButton()
    let summary = NSTextField(labelWithString: "")
    let pick = NSButton()
    let copyLines = NSButton()
    let save = NSButton()
    let context = NSButton()
    let closeButton = NSButton()
    let preview = NSTextView.scrollableTextView()
    private final class ImageDocument: NSImageView {
        override var isFlipped: Bool { true }
    }
    let imagePreview: NSImageView = ImageDocument()
    let imageScroll = NSScrollView()
    var isPreviewing: Bool { !format.isHidden }
    var previewText: NSTextView { preview.documentView as! NSTextView }
    let format = NSSegmentedControl(labels: [NSLocalizedString("Text", comment: ""), "JSON", "PNG"],
                                    trackingMode: .selectOne, target: nil, action: nil)
    let includeCommand = NSButton(checkboxWithTitle: NSLocalizedString("Include command", comment: "Output preview"),
                                  target: nil, action: nil)
    let nearby = NSButton(checkboxWithTitle: NSLocalizedString("Include 2 lines before and after", comment: ""),
                          target: nil, action: nil)
    let back = NSButton()
    let copyPreview = NSButton()
    static let outputFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

    private final class Canvas: NSView {
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.setFill()
            dirtyRect.fill()
        }

        override func layout() {
            super.layout()
            (window as? CommandOutputPanel)?.layoutControls(in: bounds.size)
        }
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 840, height: 510),
                   styleMask: [.titled, .docModalWindow, .resizable],
                   backing: .buffered, defer: false)
        title = NSLocalizedString("Command Output", comment: "Command history sheet")
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isRestorable = false
        contentMinSize = NSSize(width: 640, height: 300)
        canvas.frame = contentView?.bounds ?? .zero
        contentView = canvas
        let controls: [NSView] = [previous, next, failure, compare, backToOutput, addedOnly,
                                  heading, result, filter, scope, scroll, empty, summary, reveal, previousMatch, nextMatch,
                                  pick, copyLines, save, context, closeButton, preview, imageScroll, format, includeCommand, nearby,
                                  back, copyPreview]
        controls.forEach { canvas.addSubview($0) }
        heading.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        heading.lineBreakMode = .byTruncatingMiddle
        result.alignment = .right
        result.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        summary.font = .systemFont(ofSize: 11)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        filter.placeholderString = NSLocalizedString("Filter output…", comment: "")
        filter.setAccessibilityLabel(filter.placeholderString)
        filter.sendsSearchStringImmediately = true
        scope.selectedSegment = 0
        format.selectedSegment = 0
        scope.setAccessibilityLabel(NSLocalizedString("Filter by severity", comment: ""))
        format.setAccessibilityLabel(NSLocalizedString("Context format", comment: ""))
        table.headerView = nil
        table.rowHeight = 22
        table.intercellSpacing = .zero
        table.style = .plain
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        column.maxWidth = 10_000_000
        column.resizingMask = []
        table.addTableColumn(column)
        table.setAccessibilityLabel(title)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        imageScroll.drawsBackground = false
        imageScroll.hasVerticalScroller = true
        imageScroll.hasHorizontalScroller = true
        imageScroll.autohidesScrollers = true
        imageScroll.documentView = imagePreview
        imagePreview.imageScaling = .scaleNone
        imagePreview.setAccessibilityLabel(NSLocalizedString("Command Output", comment: ""))
        previewText.isRichText = false
        previewText.isEditable = false
        previewText.isAutomaticLinkDetectionEnabled = false
        previewText.isAutomaticDataDetectionEnabled = false
        previewText.allowsUndo = false
        previewText.font = Self.outputFont
        previewText.textContainerInset = NSSize(width: 10, height: 10)
        for box in [scroll, preview] {
            box.borderType = .bezelBorder
        }
        show(.output)
        initialFirstResponder = filter
    }

    func connect(to browser: CommandOutputBrowser) {
        self.browser = browser
        func button(_ control: NSButton, _ title: String, _ selector: Selector, tooltip: String? = nil) {
            control.title = title
            control.bezelStyle = .rounded
            control.target = browser
            control.action = selector
            control.toolTip = tooltip
            control.setAccessibilityLabel(title)
        }
        button(previous, NSLocalizedString("Previous command", comment: ""), #selector(browser.previousCommand))
        button(next, NSLocalizedString("Next command", comment: ""), #selector(browser.nextCommand))
        for (control, symbol, shortcut) in [(previous, SFSymbol.chevronLeft, "⌘["), (next, .chevronRight, "⌘]")] {
            control.image = NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: control.title)
            control.imagePosition = .imageOnly
            control.toolTip = control.title + "  " + shortcut
        }
        button(failure, NSLocalizedString("Last Failure", comment: ""), #selector(browser.lastFailure),
               tooltip: NSLocalizedString("Show the last command with a nonzero exit code", comment: ""))
        button(previousMatch, NSLocalizedString("Previous match (⇧⌘G)", comment: ""), #selector(browser.previousMatch))
        button(nextMatch, NSLocalizedString("Next match (⌘G)", comment: ""), #selector(browser.nextMatch))
        for (control, symbol) in [(previousMatch, SFSymbol.chevronLeft), (nextMatch, .chevronRight)] {
            control.controlSize = .small
            control.toolTip = control.title
            control.image = NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: control.title)
            control.imagePosition = .imageOnly
        }
        reveal.controlSize = .small
        button(reveal, NSLocalizedString("Show in Output", comment: ""), #selector(browser.toggleReveal))
        button(compare, NSLocalizedString("Compare", comment: ""), #selector(browser.compareOutput))
        button(backToOutput, NSLocalizedString("Back", comment: ""), #selector(browser.leaveComparison),
               tooltip: NSLocalizedString("Back to output (Esc)", comment: ""))
        addedOnly.target = browser
        addedOnly.action = #selector(browser.applyFilter)
        button(pick, NSLocalizedString("Pick File", comment: "Keyboard picker"), #selector(browser.toggleHints),
               tooltip: NSLocalizedString("Choose a visible file by letter (⌘J)", comment: ""))
        button(copyLines, NSLocalizedString("Copy", comment: ""), #selector(browser.copyOutput))
        button(save, NSLocalizedString("Save…", comment: ""), #selector(browser.saveOutput))
        button(context, NSLocalizedString("Copy Context…", comment: ""), #selector(browser.previewContext),
               tooltip: NSLocalizedString("Review selected or filtered lines before copying", comment: ""))
        button(closeButton, NSLocalizedString("Done", comment: ""), #selector(browser.dismiss))
        button(back, NSLocalizedString("Back", comment: ""), #selector(browser.leavePreview))
        button(copyPreview, NSLocalizedString("Copy Context", comment: ""), #selector(browser.copyContext))
        for control in [scope, format, includeCommand, nearby] as [NSControl] {
            control.target = browser
            control.action = control === scope ? #selector(browser.applyFilter) : #selector(browser.updatePreview)
        }
        filter.delegate = browser
        table.delegate = browser
        table.dataSource = browser
        table.target = browser
        table.doubleAction = #selector(browser.openClickedRow)
    }

    enum Mode { case output, comparison, preview }

    func show(_ mode: Mode) {
        let outputControls: [NSView] = [previous, next, failure, compare, context]
        let tableControls: [NSView] = [result, filter, scope, scroll, pick, copyLines, save, closeButton]
        let previewControls: [NSView] = [preview, format, includeCommand, nearby, back, copyPreview]
        outputControls.forEach { $0.isHidden = mode != .output }
        tableControls.forEach { $0.isHidden = mode == .preview }
        previewControls.forEach { $0.isHidden = mode != .preview }
        imageScroll.isHidden = true
        imagePreview.image = nil
        previousMatch.isHidden = true
        nextMatch.isHidden = true
        reveal.isHidden = true
        backToOutput.isHidden = mode != .comparison
        addedOnly.isHidden = mode != .comparison
        empty.isHidden = true
        canvas.needsLayout = true
    }

    private func layoutControls(in size: NSSize) {
        let width = size.width
        previous.frame = NSRect(x: 12, y: 10, width: 36, height: 30)
        next.frame = NSRect(x: 52, y: 10, width: 36, height: 30)
        failure.frame = NSRect(x: 93, y: 10, width: 112, height: 30)
        compare.frame = NSRect(x: width - 136, y: 10, width: 124, height: 30)
        backToOutput.frame = NSRect(x: 12, y: 10, width: 86, height: 30)
        let left = isPreviewing ? 20.0 : (backToOutput.isHidden ? 216.0 : 106.0)
        let right = compare.isHidden ? width - 20 : compare.frame.minX - 8
        let resultWidth = result.isHidden || result.stringValue.isEmpty ? 0 : min(195, result.fittingSize.width + 6)
        result.frame = NSRect(x: right - resultWidth, y: 16, width: resultWidth, height: 20)
        heading.frame = NSRect(x: left, y: 16, width: result.frame.minX - left - 8, height: 20)
        let segmentWidth = max(300, scope.fittingSize.width + 6)
        filter.frame = NSRect(x: 18, y: 48, width: width - 48 - segmentWidth, height: 26)
        scope.frame = NSRect(x: width - 18 - segmentWidth, y: 46, width: segmentWidth, height: 30)
        format.frame = NSRect(x: 16, y: 46, width: 190, height: 30)
        includeCommand.frame = NSRect(x: 216, y: 49, width: 150, height: 24)
        nearby.frame = NSRect(x: 374, y: 49, width: width - 390, height: 24)
        scroll.frame = NSRect(x: 16, y: 85, width: width - 32, height: size.height - 162)
        preview.frame = scroll.frame
        imageScroll.frame = scroll.frame
        if let image = imagePreview.image {
            // Preserve legible text even for tall images in a small sheet.
            imagePreview.setFrameSize(NSSize(width: max(image.size.width, imageScroll.contentSize.width),
                                             height: max(image.size.height, imageScroll.contentSize.height)))
        }
        column.width = max(scroll.contentSize.width, browser?.lineWidth ?? 0)
        empty.frame = NSRect(x: 28, y: scroll.frame.midY - 10, width: width - 56, height: 20)
        reveal.frame = NSRect(x: width - 178, y: size.height - 75, width: 164, height: 26)
        previousMatch.frame = NSRect(x: width - 255, y: reveal.frame.minY, width: 36, height: 26)
        nextMatch.frame = NSRect(x: width - 217, y: reveal.frame.minY, width: 36, height: 26)
        let firstButton = previousMatch.isHidden ? reveal : previousMatch
        let summaryEnd = reveal.isHidden ? width - 20 : firstButton.frame.minX - 6
        summary.frame = NSRect(x: 20, y: size.height - 72, width: summaryEnd - 20, height: 17)
        let y = size.height - 45
        pick.frame = NSRect(x: 11, y: y, width: 108, height: 32)
        copyLines.frame = NSRect(x: 125, y: y, width: 130, height: 32)
        save.frame = NSRect(x: 261, y: y, width: 82, height: 32)
        context.frame = NSRect(x: width - 255, y: y, width: 144, height: 32)
        addedOnly.frame = NSRect(x: width - 272, y: y + 4, width: 161, height: 24)
        closeButton.frame = NSRect(x: width - 104, y: y, width: 93, height: 32)
        back.frame = NSRect(x: 11, y: y, width: 94, height: 32)
        copyPreview.frame = NSRect(x: width - 156, y: y, width: 145, height: 32)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil, browser?.handleKey(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, browser?.handleShortcut(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        browser?.cancel()
    }

    @objc func closeCurrentSession(_ sender: Any?) {
        browser?.dismiss()
    }
}
