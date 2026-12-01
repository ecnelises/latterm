//
//  GlobalSearchWindowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 8/22/20.
//

import Cocoa

/// Window controller for searching across all open terminal sessions.
@objc(iTermGlobalSearchWindowController)
class GlobalSearchWindowController: NSWindowController,
                                    iTermFocusReportingSearchFieldDelegate,
                                    NSOutlineViewDelegate,
                                    NSOutlineViewDataSource,
                                    NSWindowDelegate {
    private var engine: GlobalSearchEngine?
    private var resultsBySessionGUID: [String: [GlobalSearchResultProtocol]]?
    private let queryField = iTermFocusReportingSearchField(frame: .zero)
    private let modePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let resultsOutline = GlobalSearchOutlineView(frame: .zero)
    private var ignoreClick = false
    private var animationTimer: Timer?
    private let screenState = NSMutableDictionary()

    @objc convenience init() {
        let panel = iTermFocusablePanel(contentRect: NSRect(x: 196, y: 240, width: 741, height: 567),
                                        styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                        backing: .buffered, defer: false)
        self.init(window: panel)
        configure(panel)
    }

    deinit {
        animationTimer?.invalidate()
        restoreAlternateScreens(announce: true)
    }

    private func configure(_ panel: NSPanel) {
        guard let content = panel.contentView else { return }
        panel.title = NSLocalizedString("Find Globally", comment: "Window title")
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.autorecalculatesKeyViewLoop = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.delegate = self
        panel.level = .floating

        let label = NSTextField(labelWithString: NSLocalizedString("Find", comment: "Global search"))
        label.frame = NSRect(x: 20, y: 529, width: 32, height: 17)
        label.autoresizingMask = [.minYMargin]
        content.addSubview(label)

        modePicker.frame = NSRect(x: 56, y: 525, width: 213, height: 25)
        modePicker.autoresizingMask = [.minYMargin]
        func addMode(_ title: String, _ mode: iTermFindMode) {
            modePicker.addItem(withTitle: title)
            modePicker.lastItem?.tag = Int(mode.rawValue)
        }
        addMode(NSLocalizedString("Substring — Automatic", comment: "Global search match mode"), .smartCaseSensitivity)
        modePicker.menu?.addItem(.separator())
        addMode(NSLocalizedString("Substring — Case Sensitive", comment: "Global search match mode"), .caseSensitiveSubstring)
        addMode(NSLocalizedString("Substring — Case Insensitive", comment: "Global search match mode"), .caseInsensitiveSubstring)
        modePicker.menu?.addItem(.separator())
        addMode(NSLocalizedString("Regex — Case Sensitive", comment: "Global search match mode"), .caseSensitiveRegex)
        addMode(NSLocalizedString("Regex — Case Insensitive", comment: "Global search match mode"), .caseInsensitiveRegex)
        modePicker.selectItem(withTag: Int(iTermUserDefaults.globalSearchMode))
        modePicker.target = self
        modePicker.action = #selector(modeDidChange(_:))
        modePicker.setAccessibilityLabel(NSLocalizedString("Match mode", comment: "Global search"))
        content.addSubview(modePicker)

        queryField.frame = NSRect(x: 277, y: 528, width: 444, height: 22)
        queryField.cell = iTermMinimalSearchFieldCell(textCell: "")
        queryField.isEditable = true
        queryField.isSelectable = true
        queryField.usesSingleLineMode = true
        queryField.focusRingType = .none
        queryField.wantsLayer = true
        queryField.isAutomaticTextCompletionEnabled = false
        queryField.autoresizingMask = [.width, .minYMargin]
        queryField.delegate = self
        queryField.target = self
        queryField.action = #selector(search(_:))
        queryField.setAccessibilityLabel(label.stringValue)
        content.addSubview(queryField)

        let scroll = NSScrollView(frame: NSRect(x: 20, y: 20, width: 701, height: 497))
        scroll.autoresizingMask = [.width, .height]
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.usesPredominantAxisScrolling = false
        resultsOutline.frame = NSRect(origin: .zero, size: scroll.contentSize)
        resultsOutline.autoresizingMask = [.width, .height]
        resultsOutline.indentationPerLevel = 16
        resultsOutline.intercellSpacing = NSSize(width: 2, height: 3)
        resultsOutline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("GlobalSearchResults"))
        column.title = ""
        column.minWidth = 16
        column.maxWidth = 4096
        column.width = scroll.contentSize.width
        resultsOutline.addTableColumn(column)
        resultsOutline.outlineTableColumn = column
        resultsOutline.dataSource = self
        resultsOutline.delegate = self
        resultsOutline.target = self
        resultsOutline.action = #selector(didClick(_:))
        scroll.documentView = resultsOutline
        content.addSubview(scroll)
        panel.initialFirstResponder = queryField
    }

    func windowWillClose(_ notification: Notification) {
        restoreAlternateScreens(announce: true)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        window?.makeFirstResponder(queryField)
    }

    /// Brings the global search panel to the front and focuses its search field.
    @objc func activate() {
        window?.makeKeyAndOrderFront(nil)
        queryField.window?.makeFirstResponder(queryField)
    }

    @IBAction func closeCurrentSession(_ sender: Any?) {
        close()
    }

    @objc func closeWindow(_ sender: Any?) {
        close()
    }

    @objc func autoHidesHotKeyWindow() -> Bool {
        return false
    }

    @IBAction func modeDidChange(_ sender: Any?) {
        search(nil)
        iTermUserDefaults.globalSearchMode = UInt(modePicker.selectedTag())
    }

    private var mode: iTermFindMode {
        return iTermFindMode(rawValue: UInt(max(0, modePicker.selectedTag()))) ?? .smartCaseSensitivity
    }

    @IBAction func search(_ sender: Any?) {
        engine?.stop()
        resultsBySessionGUID = [:]
        setFraction(0)
        resultsOutline.reloadData()
        guard !queryField.stringValue.isEmpty else {
            return
        }
        engine = GlobalSearchEngine(
            query: queryField.stringValue,
            sessions: sessions,
            mode: mode) { [weak self] session, results, progress in
                self?.addResults(results ?? [], for: session, progress: progress)
        }
    }

    @objc func didClick(_ sender: Any?) {
        guard !ignoreClick else { return }
        revealSelection()
    }

    // MARK: - iTermFocusReportingSearchFieldDelegate

    func focusReportingSearchFieldWillBecomeFirstResponder(_ sender: iTermFocusReportingSearchField) {
    }

    func focusReportingSearchFieldNumber(ofResults sender: iTermFocusReportingSearchField) -> Int {
        guard let resultsBySessionGUID else { return 0 }
        return resultsBySessionGUID.values.reduce(0) { $0 + $1.count }
    }

    func focusReportingSearchFieldCurrentIndex(_ sender: iTermFocusReportingSearchField) -> Int {
        let row = resultsOutline.selectedRow
        guard row >= 0,
              let item = resultsOutline.item(atRow: row),
              let result = item as? GlobalSearchResultProtocol,
              let targetGUID = result.session?.guid,
              let resultsBySessionGUID else {
            return 0
        }
        var offset = 0
        for guid in sortedNonEmptyResultSessionGUIDs {
            let items = resultsBySessionGUID[guid] ?? []
            if guid != targetGUID {
                offset += items.count
            } else if let subindex = items.firstIndex(where: { ($0 as AnyObject) === (result as AnyObject) }) {
                return offset + subindex + 1
            } else {
                return 0
            }
        }
        return 0
    }

    // MARK: - NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView,
                     viewFor tableColumn: NSTableColumn?,
                     item: Any) -> NSView? {
        if let guid = item as? String {
            return makeSessionCellView(in: outlineView, guid: guid)
        }
        if let foldGroup = item as? GlobalSearchFoldGroup {
            return makeFoldGroupCellView(in: outlineView, foldGroup: foldGroup)
        }
        guard let result = item as? GlobalSearchResultProtocol else {
            it_fatalError("Bad global search outline item \(item)")
        }
        return makeResultCellView(in: outlineView, result: result)
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        ignoreClick = true
        DispatchQueue.main.async { [weak self] in
            self?.ignoreClick = false
        }
        revealSelection()
    }

    // MARK: - NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil {
            return nonEmptyResults.count
        }
        if let guid = item as? String {
            return resultsBySessionGUID?[guid]?.count ?? 0
        }
        if let group = item as? GlobalSearchFoldGroup {
            return group.results.count
        }
        return 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return sortedNonEmptyResultSessionGUIDs[index] as NSString
        }
        if let guid = item as? String {
            let items = resultsBySessionGUID?[guid]
            it_assert(items != nil && index >= 0 && index < (items?.count ?? 0))
            return items![index]
        }
        if let group = item as? GlobalSearchFoldGroup {
            return group.results[index]
        }
        it_fatalError("Unexpected outline parent \(String(describing: item))")
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        return item is String || item is GlobalSearchFoldGroup
    }

    // MARK: - Private

    private var sessions: [PTYSession] {
        let terminals = iTermController.sharedInstance().terminals() ?? []
        return terminals.flatMap { terminal -> [PTYSession] in
            let tabs = terminal.tabs() ?? []
            return tabs.flatMap { $0.sessions() ?? [] }
        }
    }

    private var nonEmptyResults: [String: [GlobalSearchResultProtocol]] {
        return (resultsBySessionGUID ?? [:]).filter { !$0.value.isEmpty }
    }

    private var sortedNonEmptyResultSessionGUIDs: [String] {
        return nonEmptyResults.keys.sorted { $0.compare($1) == .orderedAscending }
    }

    private func setFraction(_ progress: Double) {
        guard let cell = queryField.cell as? iTermSearchFieldCell else { return }
        if round(progress * 100) != round(Double(cell.fraction) * 100) {
            queryField.needsDisplay = true
        }
        cell.fraction = CGFloat(progress)
        if cell.needsAnimation && animationTimer == nil {
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                self?.redrawSearchField()
            }
            timer.tolerance = 1.0 / 600.0
            animationTimer = timer
        }
    }

    private func redrawSearchField() {
        guard let cell = queryField.cell as? iTermSearchFieldCell else { return }
        cell.willAnimate()
        if !cell.needsAnimation {
            animationTimer?.invalidate()
            animationTimer = nil
        }
        queryField.needsDisplay = true
    }

    private func addResults(_ results: [GlobalSearchResultProtocol],
                            for session: PTYSession?,
                            progress: Double) {
        guard let session else {
            // Finished searching.
            setFraction(1)
            return
        }
        setFraction(progress)
        guard !results.isEmpty else { return }

        if resultsBySessionGUID == nil {
            resultsBySessionGUID = [:]
        }
        let guid = session.guid
        let existing = resultsBySessionGUID?[guid]
        let isNew = (existing == nil)
        let startIndex = existing?.count ?? 0
        var updated = existing ?? []
        updated.append(contentsOf: results)

        resultsOutline.beginUpdates()
        resultsBySessionGUID?[guid] = updated
        let indexes = IndexSet(integersIn: startIndex..<(startIndex + results.count))
        var expand = false
        let parentItem = guid as NSString
        if isNew, let sessionIndex = sortedNonEmptyResultSessionGUIDs.firstIndex(of: guid) {
            resultsOutline.insertItems(at: IndexSet(integer: sessionIndex),
                                     inParent: nil,
                                     withAnimation: [])
            expand = true
        }
        resultsOutline.insertItems(at: indexes, inParent: parentItem, withAnimation: [])
        if expand {
            resultsOutline.expandItem(parentItem, expandChildren: true)
        }
        resultsOutline.endUpdates()
        queryField.needsDisplay = true
    }

    private func revealSelection() {
        queryField.needsDisplay = true
        let row = resultsOutline.selectedRow
        guard row >= 0, let item = resultsOutline.item(atRow: row) else {
            restoreAlternateScreens(announce: true)
            return
        }
        if let guid = item as? String {
            let session = iTermController.sharedInstance().anySession(withGUID: guid)
            restoreAlternateScreens(announce: true)
            session?.reveal()
            return
        }
        guard let result = item as? GlobalSearchResultProtocol else {
            restoreAlternateScreens(announce: true)
            return
        }
        // Toggle expansion for fold groups instead of revealing/unfolding them.
        if item is GlobalSearchFoldGroup {
            if resultsOutline.isItemExpanded(item) {
                resultsOutline.collapseItem(item)
            } else {
                resultsOutline.expandItem(item)
            }
            return
        }
        result.session?.reveal()
        result.reveal(withState: screenState) { [weak self] hull in
            if hull.width > 0 && hull.height > 0 {
                self?.movePanelAway(from: hull)
            }
        }
    }

    private func movePanelAway(from hull: NSRect) {
        guard let panel = window else { return }
        let windowRect = panel.frame
        guard windowRect.intersects(hull) else { return }

        let candidates = [
            NSRect(x: hull.minX - windowRect.width, y: windowRect.minY, width: windowRect.width, height: windowRect.height),
            NSRect(x: hull.maxX, y: windowRect.minY, width: windowRect.width, height: windowRect.height),
            NSRect(x: windowRect.minX, y: hull.maxY, width: windowRect.width, height: windowRect.height),
            NSRect(x: windowRect.minX, y: hull.minY - windowRect.height, width: windowRect.width, height: windowRect.height)
        ]
        let screenFrame = panel.screen?.visibleFrame ?? .zero
        let totalArea = windowRect.width * windowRect.height
        var bestAreaOffScreen = CGFloat.infinity
        var bestDistance = CGFloat.infinity
        var bestRect: NSRect?

        for candidate in candidates {
            let onScreenRect = candidate.intersection(screenFrame)
            let onScreenArea = onScreenRect.isNull ? 0 : onScreenRect.width * onScreenRect.height
            let areaOffScreen = totalArea - onScreenArea
            let dx = windowRect.origin.x - candidate.origin.x
            let dy = windowRect.origin.y - candidate.origin.y
            let distance = hypot(dx, dy)
            if areaOffScreen < bestAreaOffScreen || (areaOffScreen == bestAreaOffScreen && distance < bestDistance) {
                bestAreaOffScreen = areaOffScreen
                bestDistance = distance
                bestRect = candidate
            }
        }
        if let bestRect {
            panel.setFrame(bestRect, display: true, animate: true)
        }
    }

    private func restoreAlternateScreens(announce: Bool) {
        GlobalSearchResult.restoreAlternateScreens(withAnnouncement: announce, state: screenState)
    }

    private func makeSessionCellView(in outlineView: NSOutlineView, guid: String) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("GlobalSearchSessionIdentifier")
        let view: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            view = reused
        } else {
            view = NSTableCellView()
            let textField = NSTextField.it_textFieldForTableView(withIdentifier: identifier.rawValue)
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            view.textField = textField
            view.addSubview(textField)
            view.addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-0-[textField]-0-|",
                                                               options: [],
                                                               metrics: nil,
                                                               views: ["textField": textField]))
            view.addConstraint(NSLayoutConstraint(item: textField,
                                                  attribute: .centerY,
                                                  relatedBy: .equal,
                                                  toItem: view,
                                                  attribute: .centerY,
                                                  multiplier: 1,
                                                  constant: 0))
            textField.frame = view.bounds
            textField.autoresizingMask = [.width, .height]
        }
        let sessionName = iTermController.sharedInstance().session(withGUID: guid)?.name.removingHTMLFromTabTitleIfNeeded()
        view.textField?.stringValue = sessionName ?? "Session"
        return view
    }

    private func makeFoldGroupCellView(in outlineView: NSOutlineView, foldGroup: GlobalSearchFoldGroup) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("GlobalSearchFoldGroupIdentifier")
        let view: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            view = reused
        } else {
            view = NSTableCellView()
            let image = NSImage(systemSymbolName: SFSymbol.rectangleCompressVertical.rawValue,
                                accessibilityDescription: "Folded region")
            let imageView = NSImageView(image: image ?? NSImage())
            imageView.translatesAutoresizingMaskIntoConstraints = false
            imageView.contentTintColor = .secondaryLabelColor
            imageView.setContentHuggingPriority(.required, for: .horizontal)
            view.imageView = imageView
            view.addSubview(imageView)

            let textField = NSTextField.it_textFieldForTableView(withIdentifier: identifier.rawValue)
            textField.translatesAutoresizingMaskIntoConstraints = false
            textField.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
            view.textField = textField
            view.addSubview(textField)

            let views: [String: Any] = ["icon": imageView, "textField": textField]
            view.addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-0-[icon]-4-[textField]-0-|",
                                                               options: [],
                                                               metrics: nil,
                                                               views: views))
            view.addConstraint(NSLayoutConstraint(item: imageView,
                                                  attribute: .centerY,
                                                  relatedBy: .equal,
                                                  toItem: view,
                                                  attribute: .centerY,
                                                  multiplier: 1,
                                                  constant: 0))
            view.addConstraint(NSLayoutConstraint(item: textField,
                                                  attribute: .centerY,
                                                  relatedBy: .equal,
                                                  toItem: view,
                                                  attribute: .centerY,
                                                  multiplier: 1,
                                                  constant: 0))
        }
        view.textField?.attributedStringValue = foldGroup.snippet
        return view
    }

    private func makeResultCellView(in outlineView: NSOutlineView, result: GlobalSearchResultProtocol) -> NSView {
        let identifier = NSUserInterfaceItemIdentifier("GlobalSearchResultIdentifier")
        let view: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            view = reused
        } else {
            view = NSTableCellView()
            let textField = NSTextField.it_textFieldForTableView(withIdentifier: identifier.rawValue)
            textField.translatesAutoresizingMaskIntoConstraints = false
            view.textField = textField
            view.addSubview(textField)
            view.addConstraints(NSLayoutConstraint.constraints(withVisualFormat: "H:|-0-[textField]-0-|",
                                                               options: [],
                                                               metrics: nil,
                                                               views: ["textField": textField]))
            view.addConstraint(NSLayoutConstraint(item: textField,
                                                  attribute: .bottom,
                                                  relatedBy: .equal,
                                                  toItem: view,
                                                  attribute: .bottom,
                                                  multiplier: 1,
                                                  constant: 0))
            textField.frame = view.bounds
            textField.autoresizingMask = [.width, .height]
        }
        view.textField?.attributedStringValue = result.snippet
        return view
    }
}
