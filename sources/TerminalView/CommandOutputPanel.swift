import AppKit

/// Keyboard events in the output sheet must stay out of the terminal's responder chain.
@MainActor
final class CommandOutputPanel: NSPanel {
    weak var browser: CommandOutputBrowser?
    private let canvas = Canvas()
    let previous = NSButton()
    let next = NSButton()
    let failure = NSButton()
    let heading = NSTextField(labelWithString: "")
    let result = NSTextField(labelWithString: "")
    let filter = NSSearchField()
    let scope = NSSegmentedControl(labels: ["", "", ""], trackingMode: .selectOne, target: nil, action: nil)
    let scroll = NSScrollView()
    let table = NSTableView()
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("output"))
    let empty = NSTextField(labelWithString: "")
    let summary = NSTextField(labelWithString: "")
    let pick = NSButton()
    let copyLines = NSButton()
    let save = NSButton()
    let context = NSButton()
    let closeButton = NSButton()
    let preview = NSTextView.scrollableTextView()
    var previewText: NSTextView { preview.documentView as! NSTextView }
    let format = NSSegmentedControl(labels: [NSLocalizedString("Text", comment: ""), "JSON"],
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
        let controls: [NSView] = [previous, next, failure, heading, result, filter, scope, scroll, empty, summary,
                                  pick, copyLines, save, context, closeButton, preview, format, includeCommand, nearby,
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
        showPreview(false)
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

    func showPreview(_ visible: Bool) {
        let outputControls: [NSView] = [previous, next, failure, result, filter, scope, scroll,
                                        pick, copyLines, save, context, closeButton]
        let previewControls: [NSView] = [preview, format, includeCommand, nearby, back, copyPreview]
        outputControls.forEach { $0.isHidden = visible }
        previewControls.forEach { $0.isHidden = !visible }
        empty.isHidden = true
        canvas.needsLayout = true
    }

    private func layoutControls(in size: NSSize) {
        let width = size.width
        previous.frame = NSRect(x: 12, y: 10, width: 36, height: 30)
        next.frame = NSRect(x: 52, y: 10, width: 36, height: 30)
        failure.frame = NSRect(x: 93, y: 10, width: 112, height: 30)
        heading.frame = preview.isHidden
            ? NSRect(x: 216, y: 16, width: width - 404, height: 20)
            : NSRect(x: 20, y: 16, width: width - 40, height: 20)
        result.frame = NSRect(x: width - 182, y: 16, width: 162, height: 20)
        let segmentWidth = max(300, scope.fittingSize.width + 6)
        filter.frame = NSRect(x: 18, y: 48, width: width - 48 - segmentWidth, height: 26)
        scope.frame = NSRect(x: width - 18 - segmentWidth, y: 46, width: segmentWidth, height: 30)
        format.frame = NSRect(x: 16, y: 46, width: 155, height: 30)
        includeCommand.frame = NSRect(x: 186, y: 49, width: 158, height: 24)
        nearby.frame = NSRect(x: 352, y: 49, width: width - 370, height: 24)
        scroll.frame = NSRect(x: 16, y: 85, width: width - 32, height: size.height - 162)
        preview.frame = scroll.frame
        column.width = max(scroll.contentSize.width, browser?.lineWidth ?? 0)
        empty.frame = NSRect(x: 28, y: scroll.frame.midY - 10, width: width - 56, height: 20)
        summary.frame = NSRect(x: 20, y: size.height - 72, width: width - 40, height: 17)
        let y = size.height - 45
        pick.frame = NSRect(x: 11, y: y, width: 108, height: 32)
        copyLines.frame = NSRect(x: 125, y: y, width: 130, height: 32)
        save.frame = NSRect(x: 261, y: y, width: 82, height: 32)
        context.frame = NSRect(x: width - 255, y: y, width: 144, height: 32)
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
