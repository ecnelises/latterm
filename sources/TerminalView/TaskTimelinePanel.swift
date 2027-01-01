import AppKit
import Carbon

extension iTermApplicationDelegate {
    @MainActor @IBAction func showTaskTimeline(_ sender: Any?) {
        TaskTimelinePanel.shared.present()
    }
}

/// A modeless workspace window. Command output opens as a sheet here so
/// inspecting a background job does not change the terminal's layout.
@MainActor
final class TaskTimelinePanel: NSPanel, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate,
                               NSSearchFieldDelegate {
    static let shared = TaskTimelinePanel()
    private let canvas = Canvas()
    private let topRule = NSBox()
    private let bottomRule = NSBox()
    let scope = NSSegmentedControl(labels: TaskTimeline.Scope.allCases.map(\.title),
                                   trackingMode: .selectOne, target: nil, action: nil)
    let search = NSSearchField()
    private let scroll = NSScrollView()
    let table = NSTableView()
    private let empty = NSTextField(labelWithString: "")
    let summary = NSTextField(labelWithString: "")
    let detach = NSButton()
    let query = NSButton()
    var copy: (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    let reveal = NSButton()
    let inspect = NSButton()
    private var contents = [TaskTimeline.Row]()
    private(set) var rows = [TaskTimeline.Row]()
    private var pending: DispatchWorkItem?
    private var observing = false
    private var reloading = false
    var workspace: () -> [TaskSession] = { TaskSession.current() }

    private final class Canvas: NSView {
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.setFill()
            dirtyRect.fill()
        }

        override func layout() {
            super.layout()
            (window as? TaskTimelinePanel)?.layoutControls(in: bounds.size)
        }
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 780, height: 488),
                   styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        title = NSLocalizedString("Task Timeline", comment: "Workspace task history")
        isReleasedWhenClosed = false
        isRestorable = false
        hidesOnDeactivate = false
        delegate = self
        canvas.frame = contentView?.bounds ?? .zero
        contentView = canvas
        let controls: [NSView] = [scope, search, topRule, scroll, empty, bottomRule, summary, query, detach, reveal, inspect]
        controls.forEach { canvas.addSubview($0) }
        topRule.boxType = .separator
        bottomRule.boxType = .separator
        scope.selectedSegment = 0
        scope.target = self
        scope.action = #selector(changeScope)
        scope.setAccessibilityLabel(NSLocalizedString("Task filter", comment: "Accessibility"))
        search.placeholderString = NSLocalizedString("Filter tasks", comment: "")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        empty.font = .systemFont(ofSize: 14)
        summary.font = .systemFont(ofSize: 11)
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail

        let column = NSTableColumn(identifier: .init("task"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 54
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelection)
        table.setAccessibilityLabel(title)
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false

        configure(query, NSLocalizedString("Copy CLI Query", comment: ""), #selector(copyQuery))
        configure(detach, NSLocalizedString("Move to Background", comment: ""), #selector(moveToBackground))
        configure(reveal, NSLocalizedString("Show Session", comment: ""), #selector(showSession))
        configure(inspect, NSLocalizedString("View Output", comment: ""), #selector(viewOutput))
        inspect.toolTip = NSLocalizedString("View output (Return) or compare with the previous run (⌘D)", comment: "")
        let actionsWidth = actions.reduce(CGFloat.zero) { $0 + actionWidth($1) + 6 }
        contentMinSize = NSSize(width: max(642, actionsWidth + 180), height: 296)
        detach.toolTip = NSLocalizedString("Keep the session running without a visible pane while Latterm is open.",
                                         comment: "")
        canvas.needsLayout = true
    }

    private func configure(_ button: NSButton, _ title: String, _ action: Selector) {
        button.title = title
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
    }

    private var actions: [NSButton] { [inspect, reveal, detach, query] }

    private func actionWidth(_ button: NSButton) -> CGFloat {
        max(92, button.intrinsicContentSize.width + 8)
    }

    private func layoutControls(in size: NSSize) {
        let width = size.width
        let height = size.height
        let scopeWidth = max(300, scope.intrinsicContentSize.width)
        scope.frame = NSRect(x: 13, y: 11, width: scopeWidth, height: 28)
        let searchWidth = min(265, width - scopeWidth - 48)
        search.frame = NSRect(x: width - searchWidth - 16, y: 13, width: searchWidth, height: 24)
        topRule.frame = NSRect(x: 0, y: 49, width: width, height: 1)
        scroll.frame = NSRect(x: 0, y: 50, width: width, height: height - 104)
        empty.frame = NSRect(x: 20, y: scroll.frame.midY - 10, width: width - 40, height: 22)
        bottomRule.frame = NSRect(x: 0, y: height - 54, width: width, height: 1)
        var right = width - 8
        for button in actions {
            let buttonWidth = actionWidth(button)
            right -= buttonWidth + 6
            button.frame = NSRect(x: right, y: height - 43, width: buttonWidth, height: 32)
        }
        summary.frame = NSRect(x: 16, y: height - 35, width: max(0, right - 22), height: 18)
    }

    private var notifications: [Notification.Name] {
        [
            TaskEventJournal.didChange, .iTermSessionWillTerminate, .PTYSessionRevived, .iTermSessionDidChangeTab,
            .iTermTabDidChangePositionInWindow, .PTYSessionPresentationNameDidChange,
            .init("iTermNumberOfSessionsDidChange"), .iTermSessionBuriedStateChangeTab
        ]
    }

    func present() {
        if !observing {
            for name in notifications {
                NotificationCenter.default.addObserver(self, selector: #selector(scheduleRefresh), name: name, object: nil)
            }
            observing = true
            center()
        }
        refresh()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(table)
    }

    func windowWillClose(_ notification: Notification) {
        for name in notifications { NotificationCenter.default.removeObserver(self, name: name, object: nil) }
        observing = false
        pending?.cancel()
        pending = nil
        // Release even bounded local labels when this window is closed.
        contents.removeAll()
        rows.removeAll()
        table.reloadData()
        search.stringValue = ""
        scope.selectedSegment = 0
    }

    @objc private func scheduleRefresh(_ notification: Notification) {
        guard pending == nil, observing else { return }
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80), execute: work)
    }

    func refresh() {
        pending?.cancel()
        pending = nil
        let snapshot = TaskTimeline.rows(in: workspace(), journal: .shared)
        guard snapshot != contents || contents.isEmpty else { return }
        contents = snapshot
        applyFilter(keepingSelection: true)
    }

    @objc func changeScope() { applyFilter(keepingSelection: false) }

    func controlTextDidChange(_ notification: Notification) {
        applyFilter(keepingSelection: false)
    }

    var selection: TaskTimeline.Row? {
        rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil
    }

    private func applyFilter(keepingSelection: Bool) {
        let oldKey = keepingSelection ? selection?.key : nil
        let chooseFirst = !keepingSelection || rows.isEmpty
        let filter = TaskTimeline.Scope(rawValue: scope.selectedSegment) ?? .all
        let text = search.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        rows = contents.filter { $0.matches(filter, search: text) }
        reloading = true
        table.reloadData()
        let target = oldKey.flatMap { key in rows.firstIndex { $0.key == key } }
        if let target {
            table.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        } else if !rows.isEmpty && chooseFirst {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        } else {
            // A vanished selection must never redirect Return to a different task.
            table.deselectAll(nil)
        }
        reloading = false
        empty.isHidden = !rows.isEmpty
        empty.stringValue = contents.isEmpty ? NSLocalizedString("No open sessions", comment: "") :
            NSLocalizedString("No matching tasks", comment: "")
        updateActions()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("TaskTimelineCell")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? TaskTimelineCell ?? TaskTimelineCell()
        cell.identifier = id
        cell.display(rows[row])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !reloading { updateActions() }
    }

    private func updateActions() {
        let row = selection
        let command = row?.cliQuery
        query.isEnabled = command != nil
        query.toolTip = command
        detach.isEnabled = row?.canDetach == true
        reveal.isEnabled = row != nil
        reveal.title = row?.background == true ? NSLocalizedString("Bring Back", comment: "Restore a session") :
            NSLocalizedString("Show Session", comment: "")
        inspect.isEnabled = row?.hasOutput == true
        let hint: String
        if row?.state == .unavailable {
            hint = NSLocalizedString("Command history requires OSC 133.", comment: "")
        } else if row?.state == .completed && row?.hasOutput == false {
            hint = NSLocalizedString("Output is no longer available.", comment: "")
        } else {
            hint = String(format: NSLocalizedString("%ld shown", comment: "Timeline row count"), rows.count)
        }
        summary.stringValue = hint
        summary.toolTip = hint
        canvas.needsLayout = true
    }

    private func resolve(_ row: TaskTimeline.Row) -> TaskSession? {
        guard let current = workspace().first(where: { $0.id == row.key.sessionID }) else {
            refresh()
            return nil
        }
        return current
    }

    @objc func copyQuery() {
        guard let key = selection?.key else { return }
        refresh()
        guard let row = selection, row.key == key, let command = row.cliQuery else { return }
        copy(command)
        summary.stringValue = NSLocalizedString("CLI query copied", comment: "")
    }

    @objc func viewOutput() { openOutput(compare: false) }

    private func openOutput(compare: Bool) {
        guard let row = selection, row.hasOutput, let id = row.key.commandID, let pane = resolve(row) else { return }
        guard !pane.session.passwordInput, pane.session.showCommandOutput(commandID: id, in: self, compare: compare) else {
            refresh()
            summary.stringValue = NSLocalizedString("Output is no longer available.", comment: "")
            return
        }
    }

    @objc func moveToBackground() {
        guard let row = selection, row.canDetach, let pane = resolve(row),
              pane.location == .tab, !pane.session.passwordInput else { return }
        let moved = pane.session.moveToBackground()
        refresh()
        if !moved { summary.stringValue = NSLocalizedString("Could not move the session.", comment: "") }
    }

    @objc func showSession() {
        guard let row = selection, let pane = resolve(row) else { return }
        pane.session.reveal()
        if pane.session.delegate != nil {
            close()
        } else {
            summary.stringValue = NSLocalizedString("Could not show the session.", comment: "")
        }
    }

    @objc private func openSelection() {
        if selection?.hasOutput == true { viewOutput() } else { showSession() }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, attachedSheet == nil, (firstResponder as? NSTextView)?.hasMarkedText() != true,
           event.modifierFlags.intersection([.control, .command, .option]).isEmpty {
            if event.keyCode == kVK_Escape { cancelOperation(nil); return }
            if event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter { openSelection(); return }
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if attachedSheet == nil, event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command {
            switch event.charactersIgnoringModifiers {
            case "d" where selection?.hasOutput == true:
                if !event.isARepeat { openOutput(compare: true) }
                return true
            case "f":
                makeFirstResponder(search)
                search.selectText(nil)
                return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if !search.stringValue.isEmpty {
            search.stringValue = ""
            changeScope()
        } else {
            close()
        }
    }

    @objc func closeCurrentSession(_ sender: Any?) {
        if attachedSheet == nil { close() }
    }
}

@MainActor
private final class TaskTimelineCell: NSTableCellView {
    private let icon = NSImageView()
    private let heading = NSTextField(labelWithString: "")
    private let source = NSTextField(labelWithString: "")
    private let result = NSTextField(labelWithString: "")
    private let time = NSTextField(labelWithString: "")
    private var tint = NSColor.secondaryLabelColor

    init() {
        super.init(frame: .zero)
        [icon, heading, source, result, time].forEach { addSubview($0) }
        heading.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        source.font = .systemFont(ofSize: 11.5)
        result.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        time.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        result.alignment = .right
        time.alignment = .right
        for field in [heading, source, result, time] {
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
        }
    }

    required init?(coder: NSCoder) { nil }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    private func updateColors() {
        let selected = backgroundStyle == .emphasized
        icon.contentTintColor = selected ? .alternateSelectedControlTextColor : tint
        heading.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
        result.textColor = heading.textColor
        source.textColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
        time.textColor = source.textColor
    }

    func display(_ row: TaskTimeline.Row) {
        let symbol: SFSymbol
        switch row.state {
        case .running: (symbol, tint) = (.playCircleFill, .systemBlue)
        case .completed where row.failed: (symbol, tint) = (.xmarkCircleFill, .systemRed)
        case .completed where row.exitCode == 0: (symbol, tint) = (.checkmarkCircleFill, .systemGreen)
        case .completed: (symbol, tint) = (.stopCircleFill, .secondaryLabelColor)
        case .restricted: (symbol, tint) = (.lockFill, .secondaryLabelColor)
        default: (symbol, tint) = (.terminal, .secondaryLabelColor)
        }
        icon.image = NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: nil)
        heading.stringValue = row.title
        source.stringValue = row.source
        result.stringValue = row.label
        var details = [String]()
        if let date = row.date {
            let style: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(date) ? .omitted : .abbreviated
            details.append(date.formatted(date: style, time: .standard))
        }
        if let duration = row.duration {
            let elapsed = Duration.seconds(duration)
            details.append(elapsed.formatted(.units(allowed: [.hours, .minutes, .seconds, .milliseconds],
                                                    width: .abbreviated, maximumUnitCount: 2)))
        }
        time.stringValue = details.joined(separator: "  ·  ")
        setAccessibilityLabel([row.title, row.source, row.label, time.stringValue].joined(separator: ", "))
        updateColors()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let right = max(0, bounds.width - 12)
        let width = min(right * 0.45, max(135, time.intrinsicContentSize.width + 8))
        let titleWidth = max(0, right - width - 58)
        let y = (bounds.height - 38) / 2
        icon.frame = NSRect(x: 12, y: bounds.midY - 9, width: 18, height: 18)
        heading.frame = NSRect(x: 40, y: y + 18, width: titleWidth, height: 19)
        source.frame = NSRect(x: 40, y: y, width: titleWidth, height: 17)
        result.frame = NSRect(x: right - width, y: y + 18, width: width, height: 19)
        time.frame = NSRect(x: right - width, y: y, width: width, height: 17)
    }
}
