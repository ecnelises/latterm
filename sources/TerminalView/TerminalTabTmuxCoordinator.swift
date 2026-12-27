import AppKit

/// Owns a tab's tmux integration state and orchestrates layout parsing,
/// resize suppression, split drags, title monitoring, and pane zoom sizing.
@MainActor
@objc final class TerminalTabTmuxCoordinator: NSObject {
    @objc var controller: TmuxController?
    @objc var parseTree: NSMutableDictionary?
    @objc var visibleParseTree: NSMutableDictionary?
    @objc private(set) var originatedResizeCount = 0
    @objc var isOriginatedResizeInProgress: Bool { originatedResizeCount > 0 }
    @objc private(set) var isDraggingSplit = false
    private var titleMonitor: iTermTmuxOptionMonitor?

    @objc var isTmuxTab: Bool { controller != nil }

    // MARK: - Pure helpers

    @objc(windowSizeForAffinity:controller:)
    static func windowSize(forAffinity affinity: String?, controller: TmuxController) -> NSSize {
        if let affinity,
           let siblings = controller.savedAffinities(forWindow: affinity) as? Set<String> {
            let size = controller.size(ofSmallestWindowAmong: siblings)
            if size.width != CGFloat.infinity && size.height != CGFloat.infinity {
                return size
            }
        }
        guard let profile = controller.sharedProfile else {
            return NSSize(width: 80, height: 25)
        }
        let columns = min(iTermMaxInitialSessionSize,
                          Int(iTermProfilePreferences.int(forKey: KEY_COLUMNS, inProfile: profile)))
        let rows = min(iTermMaxInitialSessionSize,
                       Int(iTermProfilePreferences.int(forKey: KEY_ROWS, inProfile: profile)))
        return NSSize(width: columns != 0 ? columns : 80,
                      height: rows != 0 ? rows : 25)
    }

    @objc(showPaneTitlesForMultiplePanes:)
    static func showPaneTitles(multiplePanes: Bool) -> Bool {
        iTermPreferences.bool(forKey: kPreferenceKeyShowPaneTitles) &&
            (multiplePanes || iTermPreferences.bool(forKey: kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane))
    }

    @objc(adjustedTmuxSizeForContentSize:paneBorderStatus:)
    static func adjustedTmuxSize(contentSize: NSSize,
                                 paneBorderStatus: iTermTmuxPaneBorderStatus) -> NSSize {
        // pane-border-status reserves one row inside the window that tmux omits from
        // the layout it reports to control clients (issue 12925).
        if contentSize.height > 0 && paneBorderStatus != .off {
            return NSSize(width: contentSize.width, height: contentSize.height + 1)
        }
        return contentSize
    }

    @objc(maximizedPaneGridSizeForParseTree:visibleParseTree:paneBorderStatus:)
    static func maximizedPaneGridSize(parseTree: NSDictionary?,
                                      visibleParseTree: NSDictionary?,
                                      paneBorderStatus: iTermTmuxPaneBorderStatus) -> VT100GridSize {
        let window = visibleParseTree ?? parseTree
        func readInt(_ key: String) -> Int32 {
            if let number = window?[key] as? NSNumber {
                return number.int32Value
            }
            if let text = window?[key] as? String, let value = Int32(text) {
                return value
            }
            return 0
        }
        let width = readInt(kLayoutDictWidthKey)
        var height = readInt(kLayoutDictHeightKey)
        // A zoomed pane fills the window and loses the pane-border-status row (issue 12925).
        if height > 1 && paneBorderStatus != .off {
            height -= 1
        }
        return VT100GridSize(width: width, height: height)
    }

    @objc(requiresLayoutAdjustmentForRootSize:flexibleSize:cellSize:disableWindowResizing:)
    static func requiresLayoutAdjustment(rootSize: NSSize,
                                         flexibleSize: NSSize,
                                         cellSize: NSSize,
                                         disableWindowResizing: Bool) -> Bool {
        if disableWindowResizing {
            let dx = rootSize.width - flexibleSize.width
            let dy = rootSize.height - flexibleSize.height
            return dx > 0 || abs(dx) >= cellSize.width || dy > 0 || abs(dy) >= cellSize.height
        }
        return rootSize.width > flexibleSize.width || rootSize.height > flexibleSize.height
    }

    @objc(juniorSessionToActivateInSessions:)
    static func juniorSessionToActivate(in sessions: [PTYSession]) -> PTYSession? {
        guard sessions.contains(where: { $0.sessionIsSeniorToTmuxSplitPane }) else {
            return nil
        }
        let junior = sessions.first(where: { !$0.sessionIsSeniorToTmuxSplitPane })
        for session in sessions {
            session.sessionIsSeniorToTmuxSplitPane = false
        }
        return junior
    }

    @objc(sessionGridSizeForProfile:openWindowsMode:useTmuxProfile:frameSize:firstSession:scrollbarVisible:)
    static func sessionGridSize(profile: [AnyHashable: Any],
                                openWindowsMode: iTermOpenTmuxWindowsMode,
                                useTmuxProfile: Bool,
                                frameSize: NSSize,
                                firstSession: PTYSession?,
                                scrollbarVisible: Bool) -> VT100GridSize {
        if useTmuxProfile && openWindowsMode != .openTmuxWindowsAsNativeTabsInExistingWindow {
            return VT100GridSize(width: iTermProfilePreferences.int(forKey: KEY_COLUMNS, inProfile: profile),
                                 height: iTermProfilePreferences.int(forKey: KEY_ROWS, inProfile: profile))
        }
        let scrollView = firstSession?.view?.scrollview
        let verticalScrollerClass: AnyClass? = scrollbarVisible ? scrollView?.verticalScroller?.classForCoder : nil
        let borderType = scrollView?.borderType ?? .noBorder
        let scrollerStyle = scrollView?.scrollerStyle ?? NSScroller.preferredScrollerStyle
        let rightExtra = PTYSession.desiredRightExtra(forProfile: profile, session: firstSession)
        let contentSize = PTYScrollView.contentSize(forFrameSize: frameSize,
                                                    horizontalScrollerClass: nil,
                                                    verticalScrollerClass: verticalScrollerClass,
                                                    borderType: borderType,
                                                    controlSize: .regular,
                                                    scrollerStyle: scrollerStyle,
                                                    rightExtra: rightExtra)
        let cellSize = PTYTab.cellSize(forBookmark: profile)
        guard cellSize.width > 0 && cellSize.height > 0 else {
            return VT100GridSize(width: 0, height: 0)
        }
        let width = (contentSize.width - CGFloat(iTermPreferences.sideMargins()) * 2) / cellSize.width
        let height = (contentSize.height - CGFloat(iTermPreferences.topBottomMargins()) * 2) / cellSize.height
        return VT100GridSize(width: Int32(width), height: Int32(height))
    }

    @objc(layoutForTree:inTerminal:profile:controller:zoomed:filling:)
    static func layout(forTree tree: NSMutableDictionary?,
                       in terminal: WindowControllerInterface?,
                       profile: [AnyHashable: Any],
                       controller: TmuxController?,
                       zoomed: Bool,
                       filling target: NSSize) -> TmuxPaneLayout? {
        guard let tree else { return nil }
        let cell = PTYTab.cellSize(forBookmark: profile)
        let rightExtra = PTYSession.desiredRightExtra(forProfile: profile, session: nil)
        let childCount = (tree[kLayoutDictChildrenKey] as? [Any])?.count ?? 0
        let titles = showPaneTitles(multiplePanes: zoomed || childCount > 1)
        let divider = PTYSplitView.dividerThickness(withDefault: 1)
        let hasScrollbar = terminal?.scrollbarShouldBeVisible() ?? false
        let scrollerStyle = terminal?.scrollerStyle() ?? NSScroller.preferredScrollerStyle
        return TmuxPaneLayout(tree: tree,
                              cellSize: cell,
                              dividerThickness: divider,
                              filling: target) { pane, grid in
            let toolbar = (controller?.session(forWindowPane: pane)?.view?.toolbarReservedHeight ?? 0) > 0
            return TerminalSplitLayout.sessionFrameSize(cellSize: cell,
                                                        dimensions: grid,
                                                        showTitles: titles,
                                                        bottomStatusBarHeight: 0,
                                                        showToolbar: toolbar,
                                                        rightExtra: rightExtra,
                                                        hasScrollbar: hasScrollbar,
                                                        scrollerStyle: scrollerStyle)
        }
    }

    @objc(arrangementForLayout:profile:activePane:controller:window:)
    static func arrangement(for layout: TmuxPaneLayout,
                            profile: [AnyHashable: Any],
                            activePane: Int32,
                            controller: TmuxController,
                            window: Int32) -> [AnyHashable: Any] {
        layout.arrangement(activePane: activePane) { leaf in
            PTYSession.arrangement(fromTmuxParsedLayout: leaf as? [AnyHashable: Any] ?? [:],
                                   bookmark: profile,
                                   tmuxController: controller,
                                   window: window) as NSDictionary
        }
    }

    // MARK: - Instance lifecycle & orchestration

    @objc(adoptStateFrom:forTab:)
    func adoptState(from other: TerminalTabTmuxCoordinator, for tab: PTYTab) {
        controller = other.controller
        parseTree = other.parseTree
        visibleParseTree = other.visibleParseTree
        controller?.changeWindow(tab.tmuxWindow(), tabTo: tab)
        updateTitleMonitor(for: tab)
    }

    @objc(performResizeInTab:root:flexibleView:replacingTree:changes:)
    func performResize(in tab: PTYTab,
                       root: NSSplitView?,
                       flexibleView: NSView?,
                       replacingTree replacing: Bool,
                       changes: () -> Void) {
        let variable = controller?.variableWindowSize ?? false
        let notifyWindow = !replacing || !variable
        let parent = tab.realParentWindow()
        originatedResizeCount += 1
        defer { originatedResizeCount -= 1 }
        if notifyWindow {
            parent?.beginTmuxOriginatedResize()
        }
        changes()
        parent?.tmuxTabLayoutDidChange(replacing, tab: replacing ? tab : nil, variableWindowSize: variable)
        if notifyWindow {
            parent?.endTmuxOriginatedResize()
        }
        root?.needsDisplay = true
        flexibleView?.needsDisplay = true
    }

    @objc func beginSplitDrag() {
        guard isTmuxTab else { return }
        isDraggingSplit = true
        controller?.gateway?.pauseTokenExecution()
    }

    @objc(endSplitDragInSplitView:divider:pixelsMoved:tab:)
    func endSplitDrag(splitView: PTYSplitView,
                      divider: TerminalSplitDivider?,
                      pixelsMoved: NSSize,
                      tab: PTYTab) {
        guard isTmuxTab else { return }
        isDraggingSplit = false
        controller?.gateway?.unpauseTokenExecution()
        // The leading subtree owns the resize, including when it shows a filtered session.
        if let divider,
           let leading = divider.leadingPane,
           let leadingSession = tab.session(for: leading) {
            let pane = PTYTab.tmuxLayoutPane(for: leadingSession)
            if pane >= 0, let controller {
                let cell = PTYTab.cellSize(forBookmark: controller.profile(forWindow: tab.tmuxWindow()))
                let amount = divider.cellDelta(movement: pixelsMoved, cellSize: cell)
                if amount != 0 {
                    controller.windowPane(pane, resizedBy: amount, horizontally: splitView.isVertical)
                }
            }
        }
        tab.updateUseMetal()
    }

    @objc(updateTitleMonitorForTab:)
    func updateTitleMonitor(for tab: PTYTab) {
        guard isTmuxTab, let controller else { return }
        if controller.shouldSetTitles {
            guard titleMonitor == nil else { return }
            installTitleMonitor(for: tab, controller: controller)
        } else {
            invalidateTitleMonitor()
        }
    }

    private func installTitleMonitor(for tab: PTYTab, controller: TmuxController) {
        let window = tab.tmuxWindow()
        guard window >= 0, let gateway = controller.gateway else { return }
        let scope = tab.sessionTabScope()
        titleMonitor = iTermTmuxOptionMonitor(gateway: gateway,
                                              scope: scope,
                                              fallbackVariableName: iTermVariableKeySessionWindowName,
                                              format: "#{T:set-titles-string}",
                                              target: "@\(window)",
                                              variableName: iTermVariableKeyTabTmuxWindowTitle) { [weak tab] _ in
            tab?.activeSession?.tmuxWindowTitleDidChange()
        }
        titleMonitor?.updateOnce()
        if (tab.titleOverride ?? "").isEmpty {
            let prefix = iTermAdvancedSettingsModel.tmuxTitlePrefix() ?? ""
            scope.setValue("\(prefix)\\(\(iTermVariableKeyTabTmuxWindowTitle)?)",
                           forVariableNamed: iTermVariableKeyTabTitleOverrideFormat)
        }
    }

    @objc func refreshTitleMonitor() {
        titleMonitor?.updateOnce()
    }

    @objc func invalidateTitleMonitor() {
        titleMonitor?.invalidate()
        titleMonitor = nil
    }

    @objc(resizeMaximizedPaneInTab:)
    func resizeMaximizedPane(in tab: PTYTab) {
        guard isTmuxTab, let controller, let active = tab.activeSession else { return }
        let borderStatus = controller.paneBorderStatus(forWindow: tab.tmuxWindow())
        let gridSize = Self.maximizedPaneGridSize(parseTree: parseTree,
                                                  visibleParseTree: visibleParseTree,
                                                  paneBorderStatus: borderStatus)
        _ = tab.resizeSession(active, to: gridSize)
        tab.fitSubviewsToRoot()
        guard let sessionView = active.view else { return }
        resizeMaximizedSessionView(sessionView, to: gridSize, in: tab)
    }

    private func resizeMaximizedSessionView(_ sessionView: SessionView, to gridSize: VT100GridSize, in tab: PTYTab) {
        guard let controller else { return }
        let profile = controller.profile(forWindow: tab.tmuxWindow()) ?? [:]
        let terminal = tab.realParentWindow()
        let showTitles = iTermPreferences.bool(forKey: kPreferenceKeyShowPaneTitles)
        let size = TerminalSplitLayout.sessionFrameSize(cellSize: PTYTab.cellSize(forBookmark: profile),
                                                        dimensions: NSSize(width: Int(gridSize.width), height: Int(gridSize.height)),
                                                        showTitles: showTitles,
                                                        bottomStatusBarHeight: 0,
                                                        showToolbar: sessionView.toolbarReservedHeight > 0,
                                                        rightExtra: sessionView.desiredRightExtra,
                                                        hasScrollbar: terminal?.scrollbarShouldBeVisible() ?? false,
                                                        scrollerStyle: terminal?.scrollerStyle() ?? NSScroller.preferredScrollerStyle)
        sessionView.frame = NSRect(origin: sessionView.frame.origin, size: size)
    }

    @objc(maximizeAfterApplyingLayoutInTab:root:flexibleView:)
    func maximizeAfterApplyingLayout(in tab: PTYTab, root: () -> NSSplitView?, flexibleView: NSView?) {
        tab.maximize()
        guard tab.isMaximized else { return }
        performResize(in: tab, root: root(), flexibleView: flexibleView, replacingTree: false) {
            guard let pane = tab.activeSession?.view else { return }
            let frame = NSRect(origin: .zero, size: pane.frame.size)
            root()?.frame = frame
            pane.frame = frame
            pane.updateTitleFrame()
        }
        tab.fitSubviewsToRoot()
    }

    @objc(reloadLayoutInTab:root:flexibleView:)
    func reloadLayout(in tab: PTYTab, root: () -> NSSplitView?, flexibleView: NSView?) {
        guard let controller,
              let layout = Self.layout(forTree: parseTree,
                                       in: tab.realParentWindow(),
                                       profile: controller.profile(forWindow: tab.tmuxWindow()) ?? [:],
                                       controller: controller,
                                       zoomed: false,
                                       filling: .zero) else { return }
        let restoreZoom = tab.isMaximized
        if restoreZoom {
            tab.unmaximize()
        }
        if let rootView = root(), let plan = layout.resizePlan(for: rootView, tab: tab) {
            performResize(in: tab, root: rootView, flexibleView: flexibleView, replacingTree: false) {
                plan.apply()
            }
        }
        if restoreZoom {
            maximizeAfterApplyingLayout(in: tab, root: root, flexibleView: flexibleView)
        }
        root()?.window?.makeFirstResponder(tab.activeSession?.mainResponder)
    }

    @objc(replaceViewHierarchyWithLayout:profile:controller:inTab:flexibleView:)
    func replaceViewHierarchy(with layout: TmuxPaneLayout,
                              profile: [AnyHashable: Any],
                              controller newController: TmuxController,
                              in tab: PTYTab,
                              flexibleView: NSView?) -> Bool {
        // Replacing a zoomed tree would terminate its parked panes (issue 12992).
        it_assert(!tab.isMaximized, "Replacing tmux layout while maximized")
        let nearestNeighbor = TerminalPaneNavigation.replacement(for: tab.activeSession?.view)
        let activePane = PTYTab.tmuxLayoutPane(for: tab.activeSession)
        let arrangement = Self.arrangement(for: layout,
                                           profile: profile,
                                           activePane: activePane,
                                           controller: newController,
                                           window: tab.tmuxWindow())
        var idMap = [NSNumber: SessionView]()
        for session in tab.sessions() ?? [] {
            let pane = PTYTab.tmuxLayoutPane(for: session)
            if pane >= 0, let view = session.view {
                idMap[NSNumber(value: pane)] = view
            }
        }
        let parent = tab.realParentWindow()
        guard let plan = PTYTabRestoration(arrangement: arrangement, viewMap: idMap, sessionMap: nil) else {
            return false
        }
        let objectType: iTermObjectType = (parent?.numberOfTabs() ?? 0) > 0 ? .tabObject : .windowObject
        guard plan.restore(in: tab, named: nil, objectType: objectType, partialAttachments: nil, options: nil) else {
            return false
        }
        if let active = plan.activeSession {
            tab.activeSession = active
        }
        // Remaining sessions still parented to the old root are the ones removed by tmux.
        let sessionsToTerminate = tab.sessions() ?? []
        tab.setRoot(plan.root)
        for session in sessionsToTerminate {
            session.terminate()
        }
        if plan.activeSession == nil, let sessions = tab.sessions(), !sessions.isEmpty {
            let fallback = nearestNeighbor.flatMap { tab.session(for: $0) } ?? sessions.first
            tab.activeSession = fallback
        }
        let sessions = tab.sessions() ?? []
        let showTitles = Self.showPaneTitles(multiplePanes: sessions.count > 1)
        let hasScrollbar = parent?.scrollbarShouldBeVisible() ?? false
        let scrollerStyle = parent?.scrollerStyle() ?? NSScroller.preferredScrollerStyle
        for session in sessions {
            let key = NSNumber(value: PTYTab.tmuxLayoutPane(for: session))
            if idMap[key] == nil, let controller {
                controller.register(session, withPane: session.tmuxPane, inWindow: tab.tmuxWindow())
                session.tmuxController = controller
                session.setScrollBarVisible(hasScrollbar, style: scrollerStyle)
            }
            session.view?.setShowTitle(showTitles, adjustScrollView: false)
            session.view?.setShowBottomStatusBar(false, adjustScrollView: false)
        }
        tab.fitSubviewsToRoot()
        tab.numberOfSessionsDidChange()
        performResize(in: tab, root: tab.rootView as? NSSplitView, flexibleView: flexibleView, replacingTree: true) {}
        parent?.setDimmingForSessions()
        return true
    }

    @objc(applyLayout:visibleLayout:controller:zoomed:inTab:root:flexibleView:)
    func applyLayout(_ newParseTree: NSMutableDictionary,
                     visibleLayout newVisibleParseTree: NSMutableDictionary?,
                     controller newController: TmuxController,
                     zoomed: NSNumber?,
                     in tab: PTYTab,
                     root: () -> NSSplitView?,
                     flexibleView: NSView?) {
        DLog("setTmuxLayout:tmuxController:\(newController) zoomed:\(String(describing: zoomed))")
        var shouldZoom = zoomed?.boolValue ?? tab.isMaximized
        let profile = newController.profile(forWindow: tab.tmuxWindow()) ?? [:]
        let filling = newController.variableWindowSize ? tab.rootViewSize() : .zero
        guard let layout = Self.layout(forTree: newParseTree,
                                       in: tab.realParentWindow(),
                                       profile: profile,
                                       controller: newController,
                                       zoomed: shouldZoom,
                                       filling: filling) else {
            DLog("Ignoring invalid tmux layout for window \(tab.tmuxWindow())")
            return
        }
        if tab.isMaximized {
            tab.unmaximize()
        }
        let parent = tab.realParentWindow()
        if let rootView = root(), let plan = layout.resizePlan(for: rootView, tab: tab) {
            performResize(in: tab, root: rootView, flexibleView: flexibleView, replacingTree: false) {
                plan.apply()
            }
            tab.fitSubviewsToRoot()
        } else {
            if parent?.inInstantReplay() == true {
                parent?.showHideInstantReplay()
            }
            guard replaceViewHierarchy(with: layout,
                                       profile: profile,
                                       controller: newController,
                                       in: tab,
                                       flexibleView: flexibleView) else {
                return
            }
            shouldZoom = false
        }
        tab.updateFlexibleViewColors()
        root()?.window?.makeFirstResponder(tab.activeSession?.mainResponder)
        parseTree = newParseTree
        visibleParseTree = newVisibleParseTree
        if let junior = Self.juniorSessionToActivate(in: tab.sessions() ?? []) {
            tab.activeSession = junior
        }
        if shouldZoom {
            maximizeAfterApplyingLayout(in: tab, root: root, flexibleView: flexibleView)
        }
        parent?.tabDidChangeTmuxLayout(tab)
    }

    @objc(openTabWithLayout:visibleLayout:inTerminal:tmuxWindow:controller:openInBackground:configureTrees:)
    static func openTab(withLayout parseTree: NSMutableDictionary,
                        visibleLayout visibleParseTree: NSMutableDictionary?,
                        in terminal: NSWindowController & iTermWindowController,
                        tmuxWindow: Int32,
                        controller: TmuxController,
                        openInBackground: Bool,
                        configureTrees: (PTYTab, NSMutableDictionary, NSMutableDictionary?) -> Void) -> PTYTab? {
        let profile = controller.profile(forWindow: tmuxWindow) ?? [:]
        guard let layout = layout(forTree: parseTree,
                                  in: terminal,
                                  profile: profile,
                                  controller: controller,
                                  zoomed: false,
                                  filling: .zero) else {
            return nil
        }
        let rootSize = layout.size
        RLog("openTabWithTmuxLayout: rootSize=\(NSStringFromSize(rootSize)) window frame before=\(NSStringFromRect(terminal.window?.frame ?? .zero))")
        terminal.lazyFitWindow(toTabSize: rootSize, cellSize: layout.cellSize)
        let arrangement = self.arrangement(for: layout,
                                           profile: profile,
                                           activePane: 0,
                                           controller: controller,
                                           window: tmuxWindow)
        guard let tab = PTYTab.restored(arrangement: arrangement,
                                        name: nil,
                                        terminal: terminal,
                                        flexible: true,
                                        viewMap: nil,
                                        sessionMap: nil,
                                        tmuxController: controller,
                                        partialAttachments: nil,
                                        reservedTabGUIDs: [],
                                        options: nil) else {
            return nil
        }
        let childCount = (parseTree[kLayoutDictChildrenKey] as? [Any])?.count ?? 0
        if showPaneTitles(multiplePanes: childCount > 1) {
            for session in tab.sessions() ?? [] {
                session.view?.setShowTitle(true, adjustScrollView: false)
            }
        }
        let hasScrollbar = terminal.scrollbarShouldBeVisible()
        let style = terminal.scrollerStyle()
        for session in tab.sessions() ?? [] {
            session.setScrollBarVisible(hasScrollbar, style: style)
        }
        tab.setTmuxWindow(tmuxWindow)
        configureTrees(tab, parseTree, visibleParseTree)

        if let index = parseTree[kLayoutDictTabIndex] as? NSNumber {
            terminal.insert(tab, at: index.int32Value, openInBackground: openInBackground)
        } else if (parseTree[kLayoutDictTabOpenedManually] as? NSNumber)?.boolValue == true ||
                    (parseTree[kLayoutDictAllInitialWindowsAdded] as? NSNumber)?.boolValue == true {
            terminal.addTab(atAutomaticallyDeterminedLocation: tab, openInBackground: openInBackground)
        } else {
            terminal.append(tab, openInBackground: openInBackground)
        }
        tab.didAdd(to: terminal, arrangement: arrangement)
        tab.updateTmuxTitleMonitor()
        return tab
    }
}
