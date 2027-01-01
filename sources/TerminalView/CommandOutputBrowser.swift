import AppKit
import Carbon
import UniformTypeIdentifiers

extension PTYSession {
    @MainActor @objc func showCommandOutputBrowser() {
        guard let parent = textview?.window else { return }
        _ = showCommandOutput(commandID: nil, in: parent)
    }

    @MainActor @objc(compareOutputForCommandID:)
    func compareOutput(forCommandID id: String) {
        guard let parent = textview?.window, showCommandOutput(commandID: id, in: parent, compare: true) else {
            NSSound.beep()
            return
        }
    }

    @MainActor
    func showCommandOutput(commandID: String?, in parent: NSWindow, compare: Bool = false) -> Bool {
        guard parent.attachedSheet == nil, swiftState.commandOutputBrowser == nil else { return false }
        let history = PTYSessionCommandOutput(session: self)
        let output: CommandOutputSnapshot?
        if let commandID {
            output = history.select(commandID: commandID)
        } else {
            output = history.latest()
        }
        guard let output else { return false }
        let browser = CommandOutputBrowser(snapshot: output, history: history)
        browser.openLocation = { [weak self] location, directory in
            self?.openCommandOutputLocation(location.path, line: location.line,
                                            column: location.column, directory: directory) ?? false
        }
        swiftState.commandOutputBrowser = browser
        NotificationCenter.default.addObserver(browser, selector: #selector(browser.sessionTerminated(_:)),
                                               name: .iTermSessionWillTerminate, object: self)
        browser.present(in: parent) { [weak self, weak browser] in
            guard let self, self.swiftState.commandOutputBrowser === browser else { return }
            self.swiftState.commandOutputBrowser = nil
        }
        if compare { browser.comparePreviousRun() }
        return true
    }
}

/// An immutable snapshot stays readable while the pane continues to scroll.
/// Changing commands replaces the snapshot. No output history is persisted.
@MainActor
final class CommandOutputBrowser: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    typealias Location = CommandOutputModel.Location
    let panel = CommandOutputPanel()
    private let history: PTYSessionCommandOutput?
    private var snapshot: CommandOutputSnapshot
    private var model: CommandOutputModel?
    // A comparison lives only in this sheet. Save the exact table state, not
    // a scrollback range that could disappear while a command is running.
    private struct OutputState {
        let model: CommandOutputModel
        let rows: [Int]
        let width: CGFloat
        let query: String
        let scope: Int
        let selection: IndexSet
        let origin: NSPoint
        let wasSearching: Bool
    }
    private var original: OutputState?
    private var matchesBeforeReveal: OutputState?
    private var matchIndex = 0
    private var baseline: [CommandOutputModel.Line]?
    private var comparing: Bool { original != nil }
    private var compareWhenReady = false
    private(set) var rows = [Int]()
    private(set) var lineWidth: CGFloat = 0
    private(set) var hints = [Int: String]()
    private var hintPrefix = ""
    private let worker = DispatchQueue(label: "com.latterm.output.index", qos: .userInitiated)
    private var indexWork: DispatchWorkItem?
    private var revision = 0
    private var filterWork: DispatchWorkItem?
    private var filterRevision = 0
    var openLocation: ((Location, String?) -> Bool)?
    private var image: CommandOutputImage?
    var imagePasteboard: NSPasteboard?
    var copy: (String) -> Void = { text in
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    init(snapshot: CommandOutputSnapshot, history: PTYSessionCommandOutput? = nil) {
        self.snapshot = snapshot
        self.history = history
        super.init()
        panel.connect(to: self)
        NotificationCenter.default.addObserver(self, selector: #selector(pinChanged(_:)),
                                               name: OutputPin.changed, object: nil)
        updatePinButton()
        NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged(_:)),
                                               name: NSView.boundsDidChangeNotification,
                                               object: panel.scroll.contentView)
        panel.scroll.contentView.postsBoundsChangedNotifications = true
        load(snapshot)
    }

    func present(in parent: NSWindow, completion: @escaping () -> Void) {
        parent.beginSheet(panel) { [weak self] _ in
            self?.panel.orderOut(nil)
            completion()
        }
        panel.makeFirstResponder(panel.filter)
    }

    @objc fileprivate func sessionTerminated(_ note: Notification) { dismiss() }

    @objc func dismiss() {
        indexWork?.cancel()
        indexWork = nil
        revision += 1
        filterRevision += 1
        filterWork?.cancel()
        if let child = panel.attachedSheet { panel.endSheet(child, returnCode: .cancel) }
        panel.sheetParent?.endSheet(panel)
    }

    private func load(_ output: CommandOutputSnapshot) {
        baseline = nil
        compareWhenReady = false
        snapshot = output
        updateHeading()
        panel.previous.isEnabled = history?.hasOlder == true
        panel.next.isEnabled = history?.hasNewer == true
        panel.failure.isEnabled = !output.isFallback && history != nil
        indexOutput(bytes: output.text.utf8.count) {
            CommandOutputModel(text: output.text, source: output.isFallback ? .scrollback : .command)
        }
    }

    private func indexOutput(bytes: Int, build: @escaping @Sendable () -> CommandOutputModel?) {
        indexWork?.cancel()
        indexWork = nil
        revision += 1
        model = nil
        lineWidth = 0
        applyFilter()
        let current = revision
        // A late index or diff must not replace a newer command or the
        // original rows after the user has already pressed Escape.
        let index: @Sendable () -> (CommandOutputModel, Int)? = {
            guard let model = build() else { return nil }
            let width = model.lines.reduce(0) { max($0, $1.text.utf8.count) }
            return (model, width)
        }
        if bytes < 4096 {
            install(index())
        } else {
            let item = DispatchWorkItem { [weak self] in
                let result = index()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.revision == current else { return }
                    self.indexWork = nil
                    self.install(result)
                }
            }
            indexWork = item
            worker.async(execute: item)
        }
    }

    private func install(_ result: (CommandOutputModel, Int)?) {
        guard let result else {
            leaveComparison()
            panel.summary.stringValue = NSLocalizedString("Too many lines to compare. Select smaller ranges.", comment: "")
            return
        }
        model = result.0
        lineWidth = (comparing ? 108 : 88) + CGFloat(result.1) * CommandOutputPanel.outputFont.maximumAdvancement.width
        panel.contentView?.needsLayout = true
        applyFilter()
    }

    private func updateHeading() {
        let fallback = NSLocalizedString("Scrollback · No command marks", comment: "")
        panel.heading.stringValue = snapshot.isFallback ? fallback : snapshot.command ?? panel.title
        panel.heading.toolTip = panel.heading.stringValue
        var fields = [String]()
        if let seconds = snapshot.duration, seconds.isFinite {
            fields.append(String(format: "%.2f s", seconds))
        }
        if let status = snapshot.exitCode {
            fields.append(String(format: NSLocalizedString("Exit %ld", comment: "Command status"), status))
        }
        panel.result.stringValue = fields.joined(separator: "  ·  ")
        panel.result.textColor = snapshot.exitCode.map { $0 == 0 ? .systemGreen : .systemRed } ?? .secondaryLabelColor
    }

    @objc func previousCommand() {
        if let output = history?.older() { load(output) } else { panel.previous.isEnabled = false }
    }

    @objc func nextCommand() {
        if let output = history?.newer() { load(output) } else { panel.next.isEnabled = false }
    }

    @objc func lastFailure() {
        guard let failure = history?.latestFailure() else {
            panel.summary.stringValue = NSLocalizedString("No failed command in retained output", comment: "")
            return
        }
        panel.filter.stringValue = ""
        panel.scope.selectedSegment = 0
        load(failure)
    }

    func controlTextDidChange(_ notification: Notification) {
        applyFilter()
    }

    private var addedOnly: Bool { comparing && panel.addedOnly.state == .on }

    @objc func applyFilter() {
        // Editing a filter or navigating to another capture starts a new search.
        // A nested diff has its own filters and must not discard this one.
        if !comparing { matchesBeforeReveal = nil }
        finishHints()
        panel.table.deselectAll(nil)
        let scope = CommandOutputModel.Scope(rawValue: panel.scope.selectedSegment) ?? .all
        filterWork?.cancel()
        filterWork = nil
        filterRevision += 1
        guard let model else { display([], loading: true); return }
        let query = panel.filter.stringValue
        let addedOnly = self.addedOnly
        if query.isEmpty || (!comparing && snapshot.text.utf8.count < 32_768) {
            display(model.filtered(scope: scope, query: query, addedOnly: addedOnly), loading: false)
            return
        }
        // Do not let Copy or Save act on rows from the previous query.
        display([], loading: true)
        let current = filterRevision
        let item = DispatchWorkItem { [weak self] in
            let matches = model.filtered(scope: scope, query: query, addedOnly: addedOnly)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.filterRevision == current else { return }
                self.filterWork = nil
                self.display(matches, loading: false)
            }
        }
        filterWork = item
        worker.async(execute: item)
    }

    private func display(_ matches: [Int], loading: Bool) {
        rows = matches
        panel.overview.update(model: model, rows: matches)
        let titles = [NSLocalizedString("All", comment: ""), NSLocalizedString("Errors", comment: ""),
                      NSLocalizedString("Warnings", comment: "")]
        let totals = (addedOnly ? model?.additions : model?.counts) ?? .init()
        let counts = [totals.total, totals.errors, totals.warnings]
        for (i, title) in titles.enumerated() {
            panel.scope.setLabel("\(title)  \(counts[i])", forSegment: i)
        }
        panel.table.reloadData()
        panel.table.scroll(.zero)
        panel.empty.isHidden = !rows.isEmpty
        if loading {
            panel.empty.stringValue = NSLocalizedString("Reading output…", comment: "")
        } else if comparing && model?.lines.isEmpty == true {
            panel.empty.stringValue = NSLocalizedString("No output changes", comment: "")
        } else if model?.lines.isEmpty == true {
            panel.empty.stringValue = NSLocalizedString("No output", comment: "Command output")
        } else {
            panel.empty.stringValue = NSLocalizedString("No matching lines", comment: "")
        }
        panel.save.isEnabled = !rows.isEmpty
        panel.context.isEnabled = !comparing && !rows.isEmpty
        panel.copyLines.isEnabled = !rows.isEmpty
        panel.pick.isEnabled = !snapshot.isRemote && rows.indices.contains { location(at: $0) != nil }
        panel.contentView?.needsLayout = true
        updateSummary()
        if !loading && compareWhenReady {
            compareWhenReady = false
            comparePreviousRun()
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !panel.overview.isHidden { panel.overview.needsDisplay = true }
        if !panel.isPreviewing { updateSummary() }
    }

    private func updateSummary() {
        let count = panel.table.numberOfSelectedRows
        let filtered = rows.count != model?.lines.count
        let returning = matchesBeforeReveal != nil
        let hideReveal = comparing || panel.isPreviewing || rows.isEmpty || (!returning && !filtered)
        let hideNavigation = hideReveal || (matchesBeforeReveal?.rows.count ?? 0) < 2
        if panel.reveal.isHidden != hideReveal || panel.previousMatch.isHidden != hideNavigation {
            panel.previousMatch.isHidden = hideNavigation
            panel.nextMatch.isHidden = hideNavigation
            panel.reveal.isHidden = hideReveal
            panel.contentView?.needsLayout = true
        }
        panel.reveal.isEnabled = returning || count == 1
        panel.reveal.title = returning ? NSLocalizedString("Back to Matches", comment: "") :
            NSLocalizedString("Show in Output", comment: "")
        panel.reveal.setAccessibilityLabel(panel.reveal.title)
        panel.reveal.toolTip = returning ? NSLocalizedString("Return to filtered results (Esc)", comment: "") :
            NSLocalizedString("Select a line and press Space to see it in the full output", comment: "")
        let title = count > 0 ? NSLocalizedString("Copy Selection", comment: "") :
            (filtered ? NSLocalizedString("Copy Matches", comment: "") : NSLocalizedString("Copy All", comment: ""))
        panel.inspect.isEnabled = allowsInspection && count > 0
        panel.pin.isEnabled = allowsInspection && (count > 0 || OutputPin.current != nil)
        panel.copyLines.title = title
        panel.copyLines.setAccessibilityLabel(title)
        var fields = [String(format: NSLocalizedString("%ld of %ld lines", comment: ""),
                             rows.count, model?.lines.count ?? 0)]
        if let saved = matchesBeforeReveal, !comparing {
            fields.insert(String(format: NSLocalizedString("Match %ld of %ld", comment: ""),
                                 matchIndex + 1, saved.rows.count), at: 0)
        }
        if count > 0 { fields.append(String(format: NSLocalizedString("%ld selected", comment: ""), count)) }
        if comparing, let model {
            fields.insert("+\(model.additions.total)   −\(model.lines.count - model.additions.total)", at: 0)
        } else if !comparing {
            updateCompareButton(selectionCount: count, fields: &fields)
        }
        if snapshot.truncated { fields.append(NSLocalizedString("Earlier output omitted", comment: "")) }
        if snapshot.isRemote {
            fields.append(NSLocalizedString("Remote output", comment: ""))
        } else if panel.pick.isEnabled {
            fields.append(NSLocalizedString("Double-click a file or press ⌘J", comment: ""))
        }
        panel.summary.stringValue = fields.joined(separator: "   ·   ")
    }

    private var canCompareRun: Bool {
        history != nil && !snapshot.isFallback && !snapshot.truncated && panel.previous.isEnabled
    }

    private func updateCompareButton(selectionCount count: Int, fields: inout [String]) {
        let title: String
        let help: String
        if let baseline {
            title = count == 0 ? NSLocalizedString("Clear Baseline", comment: "") : NSLocalizedString("Compare", comment: "")
            help = NSLocalizedString("Select the second set of lines and press ⌘D. Esc cancels.", comment: "")
            fields.insert(Self.selectionLabel(baseline) + "   ·   " + help, at: 0)
        } else if count > 0 {
            title = NSLocalizedString("Set Baseline", comment: "")
            help = NSLocalizedString("Use these lines as the first selection for comparison (⌘D)", comment: "")
        } else {
            title = NSLocalizedString("Compare", comment: "")
            if canCompareRun {
                help = NSLocalizedString("Compare with the previous run of this command (⌘D)", comment: "")
            } else {
                help = NSLocalizedString("Select lines to set a baseline (⌘D)", comment: "")
                fields.append(help)
            }
        }
        panel.compare.title = title
        panel.compare.setAccessibilityLabel(title)
        panel.compare.toolTip = help
        panel.compare.isEnabled = canCompareRun || count > 0 || baseline != nil
    }

    private static func selectionLabel(_ lines: [CommandOutputModel.Line]) -> String {
        if let first = lines.first?.number, let last = lines.last?.number, last - first + 1 == lines.count {
            return first == last ? String(format: NSLocalizedString("Line %ld", comment: ""), first)
                : String(format: NSLocalizedString("Lines %ld–%ld", comment: ""), first, last)
        }
        return String(format: NSLocalizedString("%ld selected", comment: ""), lines.count)
    }

    @objc func compareOutput() {
        if comparing { leaveComparison(); return }
        guard !panel.isPreviewing, panel.compare.isEnabled else { return }
        finishHints()
        if let model, panel.table.numberOfSelectedRows > 0 {
            let selection = included.map { model.lines[$0] }
            guard let baseline else {
                self.baseline = selection
                panel.table.deselectAll(nil)
                panel.makeFirstResponder(panel.table)
                updateSummary()
                return
            }
            let title = Self.selectionLabel(baseline) + "  →  " + Self.selectionLabel(selection)
            let source = model.source
            showChanges(in: model, title: title, result: "", bytes: snapshot.text.utf8.count) {
                CommandOutputModel.changes(from: baseline, to: selection, source: source)
            }
        } else if baseline != nil {
            baseline = nil
            updateSummary()
        } else {
            comparePreviousRun()
        }
    }

    fileprivate func comparePreviousRun() {
        // A command’s context menu or a fast ⌘D can arrive before indexing
        // or filtering finishes. Navigation cancels that request.
        guard let model, filterWork == nil else { compareWhenReady = true; return }
        guard !snapshot.truncated, let previous = history?.previousRun(of: snapshot), !previous.truncated else {
            panel.summary.stringValue = NSLocalizedString("No complete previous run found. Select lines to compare manually.", comment: "")
            return
        }
        let title = panel.heading.stringValue + "   ·   " + NSLocalizedString("Changes since previous run", comment: "")
        let before = previous.exitCode.map(String.init) ?? "—"
        let after = snapshot.exitCode.map(String.init) ?? "—"
        let status = String(format: NSLocalizedString("Exit %@ → %@", comment: "Previous and current exit codes"), before, after)
        let known = previous.exitCode != nil || snapshot.exitCode != nil
        let bytes = previous.text.utf8.count + snapshot.text.utf8.count
        showChanges(in: model, title: title, result: known ? status : "", bytes: bytes) {
            let old = CommandOutputModel(text: previous.text)
            return CommandOutputModel.changes(from: old.lines, to: model.lines, source: model.source)
        }
    }

    private func showChanges(in model: CommandOutputModel, title: String, result: String, bytes: Int,
                             build: @escaping @Sendable () -> CommandOutputModel?) {
        original = captureState(model)
        baseline = nil
        panel.show(.comparison)
        panel.heading.stringValue = title
        panel.heading.toolTip = title
        panel.result.stringValue = result
        panel.result.textColor = .labelColor
        panel.addedOnly.state = .off
        panel.filter.stringValue = ""
        panel.scope.selectedSegment = 0
        panel.makeFirstResponder(panel.table)
        indexOutput(bytes: bytes, build: build)
    }

    @objc func leaveComparison() {
        guard let original else { return }
        finishHints()
        indexWork?.cancel()
        indexWork = nil
        revision += 1
        filterWork?.cancel()
        filterWork = nil
        filterRevision += 1
        self.original = nil
        model = original.model
        lineWidth = original.width
        panel.show(.output)
        updateHeading()
        restoreState(original)
    }

    private func captureState(_ model: CommandOutputModel) -> OutputState {
        OutputState(model: model, rows: rows, width: lineWidth, query: panel.filter.stringValue,
                    scope: panel.scope.selectedSegment, selection: panel.table.selectedRowIndexes,
                    origin: panel.scroll.contentView.bounds.origin,
                    wasSearching: panel.filter.currentEditor() != nil)
    }

    @objc func toggleReveal() {
        guard !comparing, !panel.isPreviewing, let model, filterWork == nil else { return }
        finishHints()
        if let saved = matchesBeforeReveal {
            matchesBeforeReveal = nil
            restoreState(saved)
            if saved.selection.first != matchIndex {
                panel.table.selectRowIndexes(IndexSet(integer: matchIndex), byExtendingSelection: false)
                panel.table.scrollRowToVisible(matchIndex)
            }
            return
        }
        let table = panel.table
        guard table.numberOfSelectedRows == 1, rows.count < model.lines.count,
              rows.indices.contains(table.selectedRow) else { return }
        // Duplicate messages are common. Follow the source index, never a text search.
        matchIndex = table.selectedRow
        matchesBeforeReveal = captureState(model)
        panel.filter.stringValue = ""
        panel.scope.selectedSegment = 0
        table.deselectAll(nil)
        display(Array(model.lines.indices), loading: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        revealMatch(offset: 0)
    }

    @objc func previousMatch() { revealMatch(offset: -1) }
    @objc func nextMatch() { revealMatch(offset: 1) }

    private func revealMatch(offset: Int) {
        guard let saved = matchesBeforeReveal, !comparing, !panel.isPreviewing else { return }
        matchIndex = (matchIndex + offset + saved.rows.count) % saved.rows.count
        jumpToOutputRow(saved.rows[matchIndex])
    }

    func jumpToOutputRow(_ index: Int) {
        guard !panel.isPreviewing, rows.indices.contains(index) else { return }
        finishHints()
        let table = panel.table
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        updateSummary()
        let y = table.rect(ofRow: index).midY - table.visibleRect.height / 2
        table.scroll(NSPoint(x: 0, y: max(0, y)))
        panel.makeFirstResponder(table)
    }

    private func restoreState(_ original: OutputState) {
        panel.filter.stringValue = original.query
        panel.scope.selectedSegment = original.scope
        panel.table.deselectAll(nil)
        display(original.rows, loading: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.table.selectRowIndexes(original.selection, byExtendingSelection: false)
        panel.table.scroll(original.origin)
        panel.makeFirstResponder(original.wasSearching ? panel.filter : panel.table)
    }

    private var included: [Int] {
        let selection = panel.table.selectedRowIndexes
        if selection.isEmpty { return rows }
        return selection.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    private let actions = SelectionActions()
    var inspector: NSPopover? { actions.popover }

    private var allowsInspection: Bool { !comparing && !panel.isPreviewing && hints.isEmpty }

    func selectionMenu(for row: Int) -> NSMenu? {
        guard allowsInspection, rows.indices.contains(row) else { return nil }
        if !panel.table.isRowSelected(row) {
            panel.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        let menu = NSMenu()
        if let text = inspectionText() {
            let items = selectionActions(for: text, row: row)
            for item in items { menu.addItem(item) }
            if !items.isEmpty { menu.addItem(.separator()) }
        }
        if OutputPin.current == nil {
            menu.addItem(withTitle: NSLocalizedString("Pin Selection", comment: ""),
                         action: #selector(pinSelection), keyEquivalent: "").target = self
        } else {
            let item = NSMenuItem(title: panel.pin.title, action: nil, keyEquivalent: "")
            item.submenu = pinMenu()
            menu.addItem(item)
        }
        menu.addItem(withTitle: NSLocalizedString("Copy", comment: ""),
                     action: #selector(copyOutput), keyEquivalent: "c").target = self
        menu.addItem(withTitle: panel.context.title, action: #selector(previewContext), keyEquivalent: "").target = self
        return menu
    }

    private func selectionActions(for text: String, row: Int) -> [NSMenuItem] {
        let table = panel.table
        let anchor = table.rect(ofRow: row).intersection(table.visibleRect)
        return actions.items(for: text, in: table, anchor: anchor.isEmpty ? table.visibleRect : anchor,
                             target: self, action: #selector(copyValue(_:)))
    }

    @objc private func copyValue(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String else { return }
        copy(value)
        panel.summary.stringValue = NSLocalizedString("Output copied", comment: "")
    }

    @objc private func pinChanged(_ note: Notification) {
        updatePinButton()
    }

    private func updatePinButton() {
        let pinned = OutputPin.current != nil
        let symbol: SFSymbol = pinned ? .pinFill : .pin
        panel.pin.image = NSImage(systemSymbolName: symbol.rawValue, accessibilityDescription: nil)
        panel.pin.toolTip = pinned ? NSLocalizedString("Show, compare or clear pinned output", comment: "")
            : NSLocalizedString("Keep selected lines above other tabs until closed", comment: "")
        panel.pin.isEnabled = allowsInspection && (pinned || panel.table.numberOfSelectedRows > 0)
    }

    @objc func openPinMenu() {
        guard allowsInspection else { return }
        guard OutputPin.current != nil else { pinSelection(); return }
        pinMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: panel.pin.bounds.maxY), in: panel.pin)
    }

    func pinMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        guard let pin = OutputPin.current else { return menu }
        func add(_ title: String, _ action: Selector, enabled: Bool = true) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
        }
        let selected = panel.table.numberOfSelectedRows > 0
        menu.addItem(.sectionHeader(title: pin.title))
        add(NSLocalizedString("Show Pinned Output", comment: ""), #selector(showPin))
        add(NSLocalizedString("Copy Pinned Output", comment: ""), #selector(copyPin))
        add(NSLocalizedString("Compare Selection with Pin", comment: ""), #selector(comparePin),
            enabled: selected && baseline == nil)
        menu.addItem(.separator())
        add(NSLocalizedString("Replace Pin with Selection", comment: ""), #selector(pinSelection), enabled: selected)
        add(NSLocalizedString("Clear Pin", comment: ""), #selector(clearPin))
        return menu
    }

    @objc private func showPin() {
        guard let pin = OutputPin.current else { return }
        pin.place(near: panel)
        pin.orderFront(nil)
    }

    @objc private func copyPin() {
        guard let pin = OutputPin.current else { return }
        copy(pin.text)
        panel.summary.stringValue = NSLocalizedString("Output copied", comment: "")
    }

    @objc private func clearPin() { OutputPin.current?.close() }

    @objc func pinSelection() {
        guard let lines = selectedExcerpt() else { showSelectionLimit(); return }
        OutputPin.show(lines, label: Self.selectionLabel(lines), near: panel)
    }

    @objc func comparePin() {
        guard let pin = OutputPin.current, let model, baseline == nil else { return }
        guard let selected = selectedExcerpt() else { showSelectionLimit(); return }
        let pinned = pin.lines
        let source = model.source
        let title = pin.title + "  →  " + Self.selectionLabel(selected)
        let bytes = pinned.reduce(0) { $0 + $1.text.utf8.count } + selected.reduce(0) { $0 + $1.text.utf8.count }
        showChanges(in: model, title: title, result: "", bytes: bytes) {
            CommandOutputModel.changes(from: pinned, to: selected, source: source)
        }
    }

    private func showSelectionLimit() {
        panel.summary.stringValue = NSLocalizedString("Select consecutive lines (up to 512 lines, 32 KiB)", comment: "Command output")
    }

    // Bound work before copying lines. Adjacent matches can hide intervening source rows.
    private func selectedExcerpt() -> [CommandOutputModel.Line]? {
        let table = panel.table
        let count = table.numberOfSelectedRows
        guard allowsInspection, let model, (1...512).contains(count) else { return nil }
        let selection = table.selectedRowIndexes
        guard let first = selection.first, let last = selection.last,
              last - first + 1 == count, rows.indices.contains(last),
              rows[last] - rows[first] + 1 == count else { return nil }
        let lines = model.lines[rows[first]...rows[last]]
        var remaining = 32768 - (count - 1)
        for line in lines {
            remaining -= line.text.utf8.count
            guard remaining >= 0 else { return nil }
        }
        return Array(lines)
    }

    func inspectionText() -> String? {
        selectedExcerpt()?.map(\.text).joined(separator: "\n")
    }

    @objc func inspectSelection() {
        guard let text = inspectionText() else {
            showSelectionLimit()
            return
        }
        let table = panel.table
        let items = selectionActions(for: text, row: table.selectedRow)
        guard let first = items.first else {
            panel.summary.stringValue = NSLocalizedString("Select JSON, a URL with parameters, logs, a table or numbers", comment: "Command output")
            return
        }
        panel.makeFirstResponder(table)
        if items.count == 1, let action = first.action {
            NSApp.sendAction(action, to: first.target, from: first)
            return
        }
        let choices: NSMenu
        if items.count == 1, let submenu = first.submenu {
            first.submenu = nil
            choices = submenu
        } else {
            choices = NSMenu()
            for item in items { choices.addItem(item) }
        }
        let point = NSPoint(x: panel.inspect.bounds.minX, y: panel.inspect.bounds.maxY)
        choices.popUp(positioning: nil, at: point, in: panel.inspect)
    }

    var outputText: String {
        guard let model, !rows.isEmpty else { return "" }
        if !comparing && panel.table.numberOfSelectedRows == 0 && rows.count == model.lines.count { return snapshot.text }
        return included.map { model.lines[$0].copyText }.joined(separator: "\n")
    }

    @objc func copyOutput() {
        guard !rows.isEmpty else { return }
        copy(outputText)
        panel.summary.stringValue = NSLocalizedString("Output copied", comment: "")
    }

    @objc func saveOutput() {
        guard !rows.isEmpty, panel.attachedSheet == nil else { return }
        let output = outputText
        let destination = NSSavePanel()
        destination.nameFieldStringValue = comparing ? "changes.txt" : "output.txt"
        destination.allowedContentTypes = [.plainText]
        destination.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .OK, let url = destination.url else { return }
            do {
                try output.write(to: url, atomically: true, encoding: .utf8)
                self.panel.summary.stringValue = NSLocalizedString("Output saved", comment: "")
            } catch {
                self.panel.presentError(error)
            }
        }
    }

    @objc func previewContext() {
        guard !comparing, !rows.isEmpty else { return }
        finishHints()
        panel.nearby.state = .off
        panel.nearby.isEnabled = included.count != model?.lines.count
        panel.includeCommand.state = .off
        panel.includeCommand.isEnabled = snapshot.command != nil
        panel.show(.preview)
        updatePreview()
        if !panel.preview.isHidden { panel.makeFirstResponder(panel.previewText) }
    }

    @objc func updatePreview() {
        guard let model else { return }
        let command = panel.includeCommand.state == .on ? snapshot.command : nil
        let indices = panel.nearby.state == .on ? model.includingContext(2, around: included) : included
        panel.heading.stringValue = NSLocalizedString("Review Context", comment: "Command output")
        panel.heading.toolTip = nil
        let png = panel.format.selectedSegment == 2
        panel.preview.isHidden = png
        panel.copyPreview.title = png ? NSLocalizedString("Copy Image", comment: "") :
            NSLocalizedString("Copy Context", comment: "")
        panel.copyPreview.setAccessibilityLabel(panel.copyPreview.title)
        image = png ? CommandOutputImage(model: model, indices: indices, command: command,
                                         exitCode: snapshot.exitCode, truncated: snapshot.truncated) : nil
        panel.imagePreview.image = image?.preview
        panel.imageScroll.isHidden = image == nil
        if image != nil {
            panel.contentView?.needsLayout = true
            panel.contentView?.layoutSubtreeIfNeeded()
            panel.imagePreview.scroll(.zero)
        }
        panel.copyPreview.isEnabled = !png || image != nil
        panel.empty.isHidden = panel.copyPreview.isEnabled
        if png {
            panel.previewText.string = ""
            panel.empty.stringValue = NSLocalizedString("Cannot render this selection. Try fewer or shorter lines.", comment: "")
            panel.summary.stringValue = NSLocalizedString("Check for sensitive text. Only the preview is copied as PNG (up to 40 lines).", comment: "")
            panel.makeFirstResponder(panel.format)
            return
        }
        let json = panel.format.selectedSegment == 1
        let text = json
            ? model.jsonExcerpt(indices: indices, command: command, exitCode: snapshot.exitCode, truncated: snapshot.truncated)
            : model.excerpt(indices: indices, command: command, exitCode: snapshot.exitCode, truncated: snapshot.truncated)
        panel.previewText.string = text
        panel.previewText.scrollRangeToVisible(NSRange(location: 0, length: 0))
        panel.summary.stringValue = NSLocalizedString("Check for sensitive text. Only this preview goes to the clipboard (16 KiB max).", comment: "")
    }

    @objc func copyContext() {
        guard panel.isPreviewing, panel.copyPreview.isEnabled else { return }
        if let image {
            let board = imagePasteboard ?? .general
            board.clearContents()
            guard board.setData(image.png, forType: .png) else {
                panel.summary.stringValue = NSLocalizedString("Could not copy image.", comment: "")
                return
            }
        } else {
            copy(panel.previewText.string)
        }
        leavePreview()
        panel.summary.stringValue = NSLocalizedString("Context copied", comment: "")
    }

    @objc func leavePreview() {
        image = nil
        panel.show(.output)
        updateHeading()
        updateSummary()
        panel.makeFirstResponder(panel.table)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let model, rows.indices.contains(row) else { return nil }
        let cell = tableView.makeView(withIdentifier: OutputLineCell.id, owner: nil) as? OutputLineCell
            ?? OutputLineCell()
        cell.display(model.lines[rows[row]], hint: hints[row], canOpen: location(at: row) != nil)
        return cell
    }

    private func location(at row: Int) -> Location? {
        guard !snapshot.isRemote, rows.indices.contains(row), let line = model?.lines[rows[row]],
              line.change != .removed, let location = line.location,
              snapshot.directory != nil || location.path.hasPrefix("/") || location.path.hasPrefix("~/") else { return nil }
        return location
    }

    @objc func openClickedRow() { open(row: panel.table.clickedRow) }

    private func open(row: Int) {
        guard let location = location(at: row) else { return }
        if openLocation?(location, snapshot.directory) != true {
            panel.summary.stringValue = NSLocalizedString("Could not open this file in an editor.", comment: "")
        }
    }

    @objc func toggleHints() {
        if !hints.isEmpty { finishHints(); return }
        guard panel.pick.isEnabled else { return }
        panel.makeFirstResponder(panel.table)
        let table = panel.table
        table.scroll(NSPoint(x: 0, y: table.visibleRect.minY))
        let visible = NSIntersectionRange(table.rows(in: table.visibleRect), NSRange(location: 0, length: rows.count))
        let targets = (visible.location..<NSMaxRange(visible)).filter { location(at: $0) != nil }
        guard !targets.isEmpty else {
            panel.summary.stringValue = NSLocalizedString("No file locations in view", comment: "")
            return
        }
        let keys = Array("asdfghjklqwertyuiopzxcvbnm")
        for (index, row) in targets.enumerated() {
            var number = index
            var key = ""
            var capacity = keys.count
            repeat {
                key = String(keys[number % keys.count]) + key
                number /= keys.count
                capacity *= keys.count
            } while capacity / keys.count < targets.count
            hints[row] = key
        }
        panel.inspect.isEnabled = false
        panel.pin.isEnabled = false
        panel.summary.stringValue = NSLocalizedString("Type a file label to open it. Press Esc to cancel.", comment: "")
        table.reloadData()
    }

    @objc private func viewportChanged(_ note: Notification) {
        if !panel.overview.isHidden { panel.overview.needsDisplay = true }
        if !hints.isEmpty { finishHints() }
    }

    private func finishHints() {
        guard !hints.isEmpty else { return }
        hints.removeAll()
        hintPrefix = ""
        panel.table.reloadData()
        updateSummary()
    }

    func cancel() {
        if !hints.isEmpty {
            finishHints()
        } else if panel.isPreviewing {
            leavePreview()
        } else if comparing {
            leaveComparison()
        } else if matchesBeforeReveal != nil {
            toggleReveal()
        } else if baseline != nil {
            baseline = nil
            updateSummary()
        } else {
            dismiss()
        }
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .option, panel.firstResponder === panel.table, !panel.isPreviewing,
           event.keyCode == kVK_UpArrow || event.keyCode == kVK_DownArrow {
            let marks = panel.overview.diagnostics
            guard let first = marks.first, let last = marks.last else { return false }
            let table = panel.table
            let visible = table.rows(in: table.visibleRect)
            let selected = table.selectedRow
            let anchored = selected >= 0 && NSLocationInRange(selected, visible)
            if event.keyCode == kVK_DownArrow {
                let row = anchored ? marks.integerGreaterThan(selected)
                                   : marks.integerGreaterThanOrEqualTo(visible.location)
                jumpToOutputRow(row ?? first)
            } else {
                let row = marks.integerLessThan(anchored ? selected : NSMaxRange(visible))
                jumpToOutputRow(row ?? last)
            }
            return true
        }
        guard flags.isEmpty, (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        if event.keyCode == kVK_Escape { cancel(); return true }
        guard !panel.isPreviewing else { return false }
        if !hints.isEmpty {
            let prefix = hintPrefix + (event.charactersIgnoringModifiers?.lowercased() ?? "")
            let matches = hints.filter { $0.value.hasPrefix(prefix) }
            guard !matches.isEmpty else { finishHints(); return true }
            if let match = matches.first(where: { $0.value == prefix }) {
                finishHints()
                open(row: match.key)
            } else {
                hintPrefix = prefix
                hints = matches
                panel.table.reloadData()
            }
            return true
        }
        if event.keyCode == kVK_Space, panel.firstResponder === panel.table,
           !panel.reveal.isHidden, panel.reveal.isEnabled {
            if !event.isARepeat { toggleReveal() }
            return true
        }
        if event.keyCode == kVK_Return || event.keyCode == kVK_ANSI_KeypadEnter {
            if panel.firstResponder === panel.table, panel.table.numberOfSelectedRows == 1 {
                open(row: panel.table.selectedRow)
            } else if !rows.isEmpty {
                panel.makeFirstResponder(panel.table)
                panel.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
            return true
        }
        return false
    }

    func handleShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if key == "g", !panel.nextMatch.isHidden, panel.firstResponder === panel.table,
           flags == .command || flags == [.command, .shift] {
            revealMatch(offset: flags.contains(.shift) ? -1 : 1)
            return true
        }
        guard flags == .command else { return false }
        if key == "w" { dismiss(); return true }
        if key == "c", panel.isPreviewing, panel.format.selectedSegment == 2 {
            copyContext()
            return true
        }
        guard !panel.isPreviewing else { return false }
        switch key {
        case "d": compareOutput()
        case "[" where !comparing && panel.previous.isEnabled: previousCommand()
        case "]" where !comparing && panel.next.isEnabled: nextCommand()
        case "i" where panel.firstResponder === panel.table && allowsInspection:
            if !event.isARepeat { inspectSelection() }
        case "j": toggleHints()
        case "f": panel.makeFirstResponder(panel.filter)
        case "s": saveOutput()
        case "c" where panel.firstResponder === panel.table: copyOutput()
        default: return false
        }
        return true
    }
}

final class OutputLineCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("CommandOutputLine")
    private static let additionInk = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .systemGreen : NSColor(srgbRed: 0.07, green: 0.46, blue: 0.20, alpha: 1)
    }
    private static let warningInk = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .systemOrange : NSColor(srgbRed: 0.62, green: 0.32, blue: 0.03, alpha: 1)
    }
    private static let errorInk = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .systemRed : NSColor(srgbRed: 0.78, green: 0.12, blue: 0.15, alpha: 1)
    }
    private let number = NSTextField(labelWithString: "")
    private let sign = NSTextField(labelWithString: "")
    private let body = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        number.alignment = .right
        sign.font = .monospacedSystemFont(ofSize: 14, weight: .bold)
        sign.alignment = .center
        body.font = CommandOutputPanel.outputFont
        body.lineBreakMode = .byClipping
        addSubview(number)
        addSubview(sign)
        addSubview(body)
    }

    required init?(coder: NSCoder) { it_fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let width: CGFloat = number.drawsBackground ? 30 : 54
        number.frame = NSRect(x: 56 - width, y: 2, width: width, height: 17)
        sign.frame = NSRect(x: 60, y: 1, width: 20, height: 20)
        let left: CGFloat = sign.isHidden ? 68 : 86
        body.frame = NSRect(x: left, y: 1, width: max(0, bounds.width - left - 4), height: 19)
    }

    override func draw(_ dirtyRect: NSRect) {
        if !sign.isHidden && backgroundStyle != .emphasized {
            sign.textColor?.withAlphaComponent(0.105).setFill()
            dirtyRect.fill()
        }
        super.draw(dirtyRect)
    }

    func display(_ line: CommandOutputModel.Line, hint: String?, canOpen: Bool) {
        sign.isHidden = line.change == nil
        if let change = line.change {
            let added = change == .added
            sign.stringValue = added ? "+" : "−"
            sign.textColor = added ? Self.additionInk : Self.errorInk
            sign.setAccessibilityLabel(added ? NSLocalizedString("Added line", comment: "") :
                                        NSLocalizedString("Removed line", comment: ""))
        }
        needsDisplay = true
        number.stringValue = hint?.uppercased() ?? String(line.number)
        number.textColor = hint != nil ? .white : canOpen ? .linkColor : .secondaryLabelColor
        number.alignment = hint != nil ? .center : .right
        number.drawsBackground = hint != nil
        number.backgroundColor = .systemIndigo
        needsLayout = true
        number.font = hint == nil ? .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            : .monospacedSystemFont(ofSize: 13, weight: .bold)
        body.stringValue = line.text
        // Red and green encode removal and addition here, not severity.
        switch line.change == nil ? line.severity : .all {
        case .errors: body.textColor = Self.errorInk
        case .warnings: body.textColor = Self.warningInk
        case .all: body.textColor = .labelColor
        }
        toolTip = canOpen ? line.location?.path : nil
    }
}
