//
//  PseudoTerminal.swift
//  iTerm2
//
//  Created by George Nachman on 7/28/25.
//

import ColorPicker

@objc
extension PseudoTerminal {
    @objc(moveTabToDetachedWindow:)
    func moveTabToDetachedWindow(_ tab: PTYTab?) -> PseudoTerminal? {
        guard !layoutLocked else {
            RLog("Layout is locked, refusing to move tab to a new window")
            return nil
        }
        guard let tab, let tabs = tabs(), tabs.count > 1,
              let origin = window?.frame.origin else { return nil }
        it_assert(tabs.contains(tab), "Called on wrong window")
        let point = NSPoint(x: origin.x + 10, y: origin.y + 10)
        guard let item = tab.tabViewItem,
              let destination = terminalDraggedFromAnotherWindow(at: point) else { return nil }
        // PTYTab's reference to its item is weak between the two tab views.
        withExtendedLifetime(item) {
            tabView()?.removeTabViewItem(item)
            destination.insert(tab, at: 0)
            destination.fitWindowToTabs()
        }
        return destination as? PseudoTerminal
    }

    // Set the session's profile dictionary and initialize its screen and name. Sets the
    // window title to the session's name. If size is not nil then the session is initialized to fit
    // a view of that size; otherwise the size is derived from the existing window if there is already
    // an open tab, or its bookmark's preference if it's the first session in the window.
    @objc(setupSessionImpl:screenSize:withSize:)
    func setup(session: PTYSession,
               screenSize: NSSize,
               size: UnsafePointer<NSSize>?) {
        let sessionSize = windowSizeHelper.sessionSize(
            profile: session.justProfile,
            existingViewSize: currentSession()?.view?.scrollview.documentVisibleRect.size,
            desiredPointSize: size?.pointee,
            hasScrollbar: scrollbarShouldBeVisible(),
            scrollerStyle: scrollerStyle(),
            rightExtra: currentSession()?.desiredRightExtra() ?? 0.0,
            screenSize: screenSize)
        windowSizeHelper.updateDesiredSize(sessionSize.desiredSize)
        if session.setScreenSize(sessionSize.pointSize,
                                 parent: self) {
            DLog("setupSession - call safelySetSessionSize")
            safelySetSessionSize(session,
                                 rows: sessionSize.gridSize.height,
                                 columns: sessionSize.gridSize.width)

            DLog("setupSession - call setPreferencesFromAddressBookEntry")
            session.setPreferencesFromAddressBookEntry(session.justProfile)
            session.loadInitialColorTableAndResetCursorGuide()
            session.screen.resetTimestamps()
        }
    }
}

// MARK: - Tab Color Picker (ColorsMenuItemViewDelegate)

/// Holds mutable state for the tab color picker.
/// Stored as a property on PseudoTerminal (declared in PseudoTerminal.h).
@objc class TabColorPickerState: NSObject {
    var popover: CPKPopover?
    var debounceTimer: Timer?
    var pendingRecentColor: NSColor?

    func invalidate() {
        debounceTimer?.invalidate()
        debounceTimer = nil
        pendingRecentColor = nil
        if NSColorPanel.sharedColorPanelExists {
            let panel = NSColorPanel.shared
            if panel.accessoryView?.identifier == kTabColorAccessoryViewID {
                panel.accessoryView = nil
                panel.setTarget(nil)
                panel.setAction(nil)
            }
        }
    }
}

/// Identifier used to recognize our accessory view in NSColorPanel.
private let kTabColorAccessoryViewID = NSUserInterfaceItemIdentifier("iTermTabColorAccessory")

/// Mirrors the kCPKUseSystemColorPicker constant from CPKControlsView.h (not public).
/// Must use UserDefaults.standard rather than iTermUserDefaults: ColorPicker
/// reads and writes this key against standardUserDefaults and has no awareness
/// of -suite, so a custom suite would desynchronize the two sides.
private let kUseSystemColorPickerKey = "kCPKUseSystemColorPicker"

extension PseudoTerminal: ColorsMenuItemViewDelegate {

    private var pickerState: TabColorPickerState {
        if let state = tabColorPickerState {
            return state
        }
        let state = TabColorPickerState()
        tabColorPickerState = state
        return state
    }

    // MARK: - ColorsMenuItemViewDelegate

    public func colorsMenuItemViewDidRequestColorPicker(_ view: ColorsMenuItemView!) {
        if UserDefaults.standard.bool(forKey: kUseSystemColorPickerKey) {
            showSystemTabColorPicker()
        } else {
            showCustomTabColorPicker()
        }
    }

    // MARK: - Cleanup

    /// Called from ObjC dealloc to clean up color picker state.
    @objc func cleanUpTabColorPicker() {
        pickerState.invalidate()
    }

    // MARK: - Custom Picker (CPKPopover)

    private func showCustomTabColorPicker() {
        let tab = targetTab()
        let currentColor = tab?.activeSession?.tabColor ?? NSColor.gray
        guard let tabBar = tabBarControl() else { return }
        let anchorRect = rectOfTab(in: tabBar)

        let state = pickerState
        state.popover = CPKPopover.presentRelative(
            to: anchorRect,
            of: tabBar,
            preferredEdge: .maxY,
            initialColor: currentColor,
            colorSpace: NSColorSpace.it_default(),
            options: [],
            selectionDidChange: { [weak self] (color: NSColor?) in
                guard let self, let color else { return }
                self.applyTabColor(color)
                self.debounceRecentColorSave(color)
            },
            useSystemColorPicker: { [weak self] in
                guard let self else { return }
                self.pickerState.popover?.close()
                self.pickerState.popover = nil
                UserDefaults.standard.set(true, forKey: kUseSystemColorPickerKey)
                self.showSystemTabColorPicker()
            }
        )
    }

    // MARK: - System Picker (NSColorPanel)

    private func showSystemTabColorPicker() {
        let panel = NSColorPanel.shared
        panel.showsAlpha = false

        let tab = targetTab()
        if let currentColor = tab?.activeSession?.tabColor {
            panel.color = currentColor
        }

        panel.accessoryView = buildSystemPickerAccessoryView(panelWidth: panel.contentView?.bounds.width ?? 300)
        panel.setTarget(self)
        panel.setAction(#selector(tabColorPanelDidSelectColor(_:)))
        panel.orderFront(nil)
    }

    /// Builds the accessory view for NSColorPanel with a “Default Picker” button and recent color swatches.
    private func buildSystemPickerAccessoryView(panelWidth: CGFloat) -> NSView {
        let kBottomMargin: CGFloat = 8
        let kSectionSpacing: CGFloat = 12

        let container = NSView(frame: .zero)
        container.identifier = kTabColorAccessoryViewID

        var totalHeight: CGFloat = kBottomMargin

        // Recent tab colors row (placed at the bottom of the accessory view)
        let recentColors = iTermRecentTabColors.shared.recentColors
        if !recentColors.isEmpty {
            let swatchSize: CGFloat = 14
            let spacing: CGFloat = 2
            let hPadding: CGFloat = 12
            let vPadding: CGFloat = 6
            let labelHeight: CGFloat = 14

            // Swatches
            for (i, color) in recentColors.enumerated() {
                let x = hPadding + CGFloat(i) * (swatchSize + spacing)
                let swatch = NSButton(frame: NSMakeRect(x, totalHeight + vPadding, swatchSize, swatchSize))
                swatch.isBordered = false
                swatch.title = ""
                swatch.wantsLayer = true
                swatch.layer?.backgroundColor = color.cgColor
                swatch.layer?.cornerRadius = 3
                swatch.layer?.borderWidth = 1
                swatch.layer?.borderColor = NSColor.tertiaryLabelColor.cgColor
                swatch.tag = i
                swatch.target = self
                swatch.action = #selector(recentColorSwatchClicked(_:))
                container.addSubview(swatch)
            }

            // Label above swatches
            let label = NSTextField(labelWithString: "Recent Tab Colors")
            label.font = NSFont.systemFont(ofSize: 10, weight: .medium)
            label.textColor = .secondaryLabelColor
            label.sizeToFit()
            let labelY = totalHeight + vPadding + swatchSize + 4
            label.frame = NSMakeRect(hPadding, labelY, label.frame.width, labelHeight)
            container.addSubview(label)

            totalHeight = labelY + labelHeight + vPadding
        }

        // “Default Picker” button above the recent colors
        let cpkBundle = Bundle(for: CPKPopover.self)
        let image = cpkBundle.image(forResource: "ActiveEscapeHatch")
        let buttonY = totalHeight + kSectionSpacing
        let button = NSButton(frame: NSMakeRect(0, buttonY, 0, 0))
        button.isBordered = false
        button.image = image
        button.title = "Default Picker"
        button.imagePosition = .imageAbove
        button.target = self
        button.action = #selector(switchToCustomPicker(_:))
        button.sizeToFit()
        container.addSubview(button)

        totalHeight = NSMaxY(button.frame) + kBottomMargin

        container.frame = NSMakeRect(0, 0, max(panelWidth, 300), totalHeight)
        container.autoresizingMask = .width
        return container
    }

    @objc private func switchToCustomPicker(_ sender: Any?) {
        UserDefaults.standard.set(false, forKey: kUseSystemColorPickerKey)
        NSColorPanel.shared.close()
        NSColorPanel.shared.accessoryView = nil
        showCustomTabColorPicker()
    }

    @objc private func recentColorSwatchClicked(_ sender: NSButton) {
        let recentColors = iTermRecentTabColors.shared.recentColors
        guard sender.tag < recentColors.count else { return }

        let color = recentColors[sender.tag]
        applyTabColor(color)
        iTermRecentTabColors.shared.addColor(color)
        NSColorPanel.shared.orderOut(nil)
    }

    @objc private func tabColorPanelDidSelectColor(_ panel: NSColorPanel) {
        let color = panel.color
        applyTabColor(color)
        debounceRecentColorSave(color)
    }

    // MARK: - Shared Helpers

    private func targetTab() -> PTYTab? {
        return (tabViewItemForColorPicker?.identifier as? PTYTab) ?? currentTab()
    }

    private func applyTabColor(_ color: NSColor) {
        guard let tab = targetTab() else { return }
        for session in tab.sessions() {
            session.tabColor = color
        }
        updateTabColors()
    }

    private func debounceRecentColorSave(_ color: NSColor) {
        let state = pickerState
        state.debounceTimer?.invalidate()
        state.pendingRecentColor = color
        state.debounceTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            guard let self else { return }
            let st = self.pickerState
            if let pending = st.pendingRecentColor {
                iTermRecentTabColors.shared.addColor(pending)
                st.pendingRecentColor = nil
                // Refresh the accessory view if the system picker is open.
                if NSColorPanel.sharedColorPanelExists,
                   NSColorPanel.shared.accessoryView?.identifier == kTabColorAccessoryViewID {
                    NSColorPanel.shared.accessoryView = self.buildSystemPickerAccessoryView(
                        panelWidth: NSColorPanel.shared.contentView?.bounds.width ?? 300)
                }
            }
            st.debounceTimer = nil
        }
    }

    /// Finds the frame of the target tab’s cell in the tab bar for popover anchoring.
    private func rectOfTab(in tabBar: TerminalTabBarView) -> NSRect {
        let targetItem = tabViewItemForColorPicker ?? currentTab()?.tabViewItem
        let cells = tabBar.cells() as? [PSMTabBarCell] ?? []
        return cells.first { !$0.isInOverflowMenu && $0.representedObject as AnyObject? === targetItem }?.frame ?? tabBar.bounds
    }

    // MARK: - Pinned Tabs

    @objc func togglePinTab(_ sender: Any?) {
        var tab: PTYTab?
        if let menuItem = sender as? NSMenuItem,
           let tabViewItem = menuItem.representedObject as? NSTabViewItem {
            tab = tabViewItem.identifier as? PTYTab
        }
        if tab == nil {
            tab = currentTab()
        }
        guard let tab else {
            return
        }
        if tab.tmuxController() != nil {
            return
        }
        tab.isPinned = !tab.isPinned
    }

    // Delegate method call forwarded from main class.
    @objc(_tab:didChangePinnedState:) func tab(_ tab: PTYTab, didChangePinnedState pinned: Bool) {
        guard let tabViewItem = tab.tabViewItem else { return }
        tabBarControl()?.setIsPinned(pinned, for: tabViewItem)

        // Reorder the tab to maintain pinned-left / unpinned-right invariant.
        guard let allTabs = tabs() else { return }
        guard let currentIndex = allTabs.firstIndex(where: { $0 === tab }) else { return }

        // Find the boundary: last pinned tab (excluding the tab being toggled).
        var lastPinnedIndex = -1
        for (i, t) in allTabs.enumerated() where t.isPinned && t !== tab {
            lastPinnedIndex = i
        }
        let targetIndex = lastPinnedIndex + 1
        if currentIndex != targetIndex {
            moveTab(at: currentIndex, to: targetIndex)
        }
    }
}

extension PseudoTerminal {
    @objc(acceptsPaneDragFrom:)
    func acceptsPaneDrag(from source: Any?) -> Bool {
        guard !layoutLocked, let pane = MovePaneController.sharedInstance().session, !pane.locked,
              pane.delegate?.realParentWindow()?.layoutLocked == false, let view = pane.view else { return false }
        return source as? SessionView === view
    }

    @objc(tabItemForPaneDropFrom:inTabView:)
    func tabItemForPaneDrop(from dragSource: Any?, in tabs: NSTabView) -> NSTabViewItem? {
        let controller = MovePaneController.sharedInstance()
        guard acceptsPaneDrag(from: dragSource),
              let session = controller.session, let source = session.delegate as? PTYTab,
              let panes = source.sessions() else { return nil }

        if session.isTmuxClient && panes.count > 1 {
            controller.clearSession()
            session.tmuxController?.breakOutWindowPane(session.tmuxPane, toTabAside: terminalGuid)
            return nil
        }

        if panes.count == 1, source.realParentWindow() === self, let item = source.tabViewItem {
            // Reorder the existing tab without closing its window or losing its identity.
            controller.clearSession()
            tabs.removeTabViewItem(item)
            return item
        }

        let view = controller.removeAndClearSession()
        return withExtendedLifetime(view) {
            guard let tab = PTYTab(session: session, parentWindow: self) else { return nil }
            tab.activeSession = session
            tab.delegate = self
            let item = NSTabViewItem(identifier: tab)
            tab.tabViewItem = item
            tab.numberOfSessionsDidChange()
            saveTmuxWindowOrigins()
            return item
        }
    }

    // MARK: - Wave 19: Broadcast Command, Restart Confirmation & Session-Initiated Resize

    struct BroadcastCommandPromptSpec: Equatable {
        let action: String
        let heading: String
        let title: String
        let actions: [String]
        let identifier: String
    }

    static func broadcastCommandPromptSpec(
        command: TerminalWindowBroadcastCommand,
        broadcastCount: Int
    ) -> BroadcastCommandPromptSpec {
        let action: String
        switch command {
        case .clear:
            action = "Clear"
        case .reset:
            action = "Reset"
        }
        return BroadcastCommandPromptSpec(
            action: action,
            heading: "\(action) in All Broadcasted-to Sessions?",
            title: "\(action) all sessions to which input is broadcast? This will affect \(broadcastCount) sessions.",
            actions: ["\(action) All", "\(action) Current Session Only", "Cancel"],
            identifier: "NoSync\(action)AllBroadcast"
        )
    }

    static func resolvedBroadcastTargets(
        selection: iTermWarningSelection,
        broadcastSessions: [PTYSession],
        currentSession: PTYSession?
    ) -> [PTYSession] {
        switch selection {
        case .kiTermWarningSelection0:
            return broadcastSessions
        case .kiTermWarningSelection1:
            return currentSession.map { [$0] } ?? []
        default:
            return []
        }
    }

    @objc(sessionsToSendBroadcastCommand:)
    func sessionsToSendBroadcastCommand(_ command: TerminalWindowBroadcastCommand) -> [PTYSession] {
        let broadcast = broadcastSessions() ?? []
        if broadcast.count < 2 {
            return currentSession().map { [$0] } ?? []
        }
        let spec = Self.broadcastCommandPromptSpec(command: command, broadcastCount: broadcast.count)
        let selection = iTermWarning.show(
            withTitle: spec.title,
            actions: spec.actions,
            accessory: nil,
            identifier: spec.identifier,
            silenceable: .kiTermWarningTypePermanentlySilenceable,
            heading: spec.heading,
            window: window
        )
        return Self.resolvedBroadcastTargets(
            selection: selection,
            broadcastSessions: broadcast,
            currentSession: currentSession()
        )
    }

    @objc(restartSessionWithConfirmationImpl:)
    func restartSessionWithConfirmationImpl(_ session: PTYSession) {
        it_assert(session.isRestartable())
        withExtendedLifetime(self) {
            if session.exited {
                session.restart()
                return
            }
            let cancel = iTermWarningAction(label: "Cancel", block: nil)
            let ok = iTermWarningAction(label: "OK") { selection in
                if selection == .kiTermWarningSelection0 {
                    session.restart()
                }
            }
            let warning = iTermWarning()
            warning.heading = "Restart session?"
            warning.title = "Running jobs will be killed."
            warning.warningActions = [ok, cancel]
            warning.identifier = "NoSyncSuppressRestartSessionConfirmationAlert"
            warning.warningType = .kiTermWarningTypePermanentlySilenceable
            warning.window = window
            warning.runModal()
        }
    }

    @objc(sessionInitiatedResizeImpl:width:height:)
    func sessionInitiatedResizeImpl(_ session: PTYSession, width: Int32, height: Int32) -> Bool {
        RLog("sessionInitiatedResize: \(width)x\(height)")
        DLog("\(Thread.callStackSymbols)")
        var result = false
        session.resetMode()
        session.screen.performBlock(joinedThreads: { _, _, _ in
            if anyFullScreen() {
                result = false
                return
            }
            // Defer sending TIOCSWINSZ until things have settled. safelySetSessionSize may provide a
            // size that's too big for the display; only after fitWindowToTab is the final size known.
            let controllers = (allSessions() ?? []).compactMap { $0.shell.winSizeController }
            WinSizeController.batchDeferChanges(controllers) {
                let tab = tab(for: session)
                tab?.lockedSession = session
                safelySetSessionSize(session, rows: height, columns: width)
                fitWindow(to: tab)
                fitTabsToWindow()
                tab?.lockedSession = nil
            }
            result = true
        })
        return result
    }

    // MARK: - Wave 22: Window Close & Resize Delegates

    static func shouldPromptOnWindowClose(
        hasPromptOnCloseReason: Bool,
        confirmClosingMultipleTabs: Bool,
        numRunningSessions: Int
    ) -> Bool {
        hasPromptOnCloseReason || (confirmClosingMultipleTabs && numRunningSessions > 1)
    }

    static func shouldForceNonResizableTitleNoteOnLiveResize(
        windowTitleIsVisible: Bool,
        windowType: iTermWindowType
    ) -> Bool {
        guard windowTitleIsVisible else {
            return false
        }
        switch windowType {
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return true
        case .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_NORMAL:
            return false
        @unknown default:
            return false
        }
    }

    static func shouldShowWindowSizeOverlayOnLiveResize(
        windowTitleIsVisible: Bool,
        anyFullScreen: Bool
    ) -> Bool {
        !windowTitleIsVisible && !anyFullScreen
    }

    @objc(windowShouldCloseImpl:)
    func windowShouldCloseImpl(_ notification: Notification?) -> Bool {
        RLog("windowShouldClose \(self)")
        (iTermApplication.shared().delegate as? iTermApplicationDelegate)?.userDidInteractWithASession()
        let needPrompt = Self.shouldPromptOnWindowClose(
            hasPromptOnCloseReason: promptOnCloseReason.hasReason,
            confirmClosingMultipleTabs: iTermPreferences.bool(forKey: kPreferenceKeyConfirmClosingMultipleTabs),
            numRunningSessions: Int(numRunningSessions())
        )
        var shouldClose = needPrompt ? showCloseWindow() : true
        if shouldClose && !killOrHideTmuxWindow(for: nil) {
            shouldClose = false
        }
        RLog("Return \(shouldClose)")
        return shouldClose
    }

    @objc(windowDidResizeImpl:)
    func windowDidResizeImpl(_ notification: Notification?) {
        let size = window?.frame.size ?? .zero
        RLog("windowDidResize to: \(size.width)x\(size.height) self=\(self)")
        if let swipeIdentifier {
            NotificationCenter.default.post(
                name: NSNotification.Name(iTermSwipeHandlerCancelSwipe),
                object: swipeIdentifier
            )
        }
        lastResizeTimestamp = Date().timeIntervalSince1970
        if zoomingState {
            RLog("zooming so pretend nothing happened for better performance")
            return
        }
        windowDidResizeFlag = true
        SessionView.windowDidResize()
        if isTogglingFullScreen {
            RLog("windowDidResize returning because togglingFullScreen.")
            return
        }
        repositionWidgets()
        notifyTmuxOfWindowResize()
        saveTmuxWindowOrigins()
        for tab in tabs() ?? [] where tab.isTmuxTab {
            tab.updateFlexibleViewColors()
        }
        timeOfLastResize = Date.timeIntervalSinceReferenceDate
        setWindowTitle()
        fitTabsToWindow()
        NotificationCenter.default.post(
            name: NSNotification.Name("iTermWindowDidResize"),
            object: self,
            userInfo: nil
        )
        invalidateRestorableState()
        contentView?.toolbeltWidth = contentView?.toolbelt?.frame.size.width ?? 0
        contentView?.updateToolbeltProportionsIfNeeded()
        updateVariables()
        contentView?.windowDidResize()
    }

    @objc(windowWillStartLiveResizeImpl:)
    func windowWillStartLiveResizeImpl(_ notification: Notification?) {
        RLog("self=\(self)")
        clearForceFrame()
        liveResizeState = true
        excursionPrevented = false
        let titleVisible = windowTitleIsVisible()
        if Self.shouldForceNonResizableTitleNoteOnLiveResize(
            windowTitleIsVisible: titleVisible,
            windowType: windowType()
        ) {
            timeOfLastResize = Date.timeIntervalSinceReferenceDate
            resetTitleCoordinatorPreviousGridSize()
            setWindowTitle()
        }
        if Self.shouldShowWindowSizeOverlayOnLiveResize(
            windowTitleIsVisible: titleVisible,
            anyFullScreen: anyFullScreen()
        ) {
            contentView?.setShowsWindowSize(true)
        }
        updateUseMetalInAllTabs()
    }

    @objc(windowDidEndLiveResizeImpl:)
    func windowDidEndLiveResizeImpl(_ notification: Notification?) {
        RLog("self=\(self)")
        let screen = window?.screen
        contentView?.setShowsWindowSize(false)
        forceUpdateTitlebarSeparator()

        let currentFrame = window?.frame ?? .zero
        let frame = canonicalFrame(for: screen, windowFrame: currentFrame, preserveSize: true)
        let screenFrameForEdgeSpanningWindow = screenFrame(forEdgeSpanningWindows: screen)
        windowPercentage = windowSizeHelper.updatedPercentageAfterLiveResize(
            windowType: windowType(),
            currentPercentage: windowPercentage,
            frameSize: frame.size,
            edgeSpanningScreenSize: screenFrameForEdgeSpanningWindow.size,
            isMovingScreen: ptyWindow()?.it_isMovingScreen ?? false
        )
        if !NSEqualRects(frame, currentFrame) && frame.size.width > 0 && frame.size.height > 0 {
            window?.setFrame(frame, display: false)
        }
        liveResizeState = false
        let wasZooming = zoomingState
        RLog("set zooming=NO")
        zoomingState = false
        if wasZooming {
            windowDidResize(Notification(name: NSWindow.didResizeNotification, object: nil))
        }
        flushTmuxPostponedTabLayoutChangeIfNeeded()
        updateUseMetalInAllTabs()
    }
}

// MARK: - Wave 26 Lifecycle, Sizing & Refresh
extension PseudoTerminal {
    static func shouldAutoHideHotkeyWindowOnResignKey(openingSheet: Bool,
                                                       characterPanelOpen: Bool,
                                                       securityAgentActive: Bool) -> Bool {
        return !openingSheet && !characterPanelOpen && !securityAgentActive
    }

    static func shouldFitWindowOnScrollerStyleChange(screenMaxX: CGFloat, windowMaxX: CGFloat) -> Bool {
        return abs(screenMaxX - windowMaxX) > 0.5
    }

    static func shouldUseBugfixView(hasShortcutAccessory: Bool) -> Bool {
        return !hasShortcutAccessory
    }

    private struct WindowFrameInfo {
        let ok: Bool
        let frame: NSRect
        let mustResizeTabs: Bool
    }

    @MainActor
    @objc(windowWillCloseImpl:)
    func windowWillCloseImpl(_ notification: Notification?) {
        RLog("windowWillClose \(self)")
        closingFlag = true
        if let window {
            iTermWindowCornerRadiusDetector.windowDidClose(window)
        }
        notifyHotKeyWindowWillCloseIfEmpty()
        closeAllPopups()
        disableBlur()
        if fullScreen() && !isTogglingFullScreen {
            iTermPresentationController.sharedInstance().update()
        }
        if (iTermController.sharedInstance()?.terminals().count ?? 0) == 1 {
            closeInstantReplayIfVisible()
        }
        saveWindowPositionerState()

        for tab in tabs() ?? [] {
            restorePanes(beforeClosing: tab)
        }

        if !(allSessions() ?? []).isEmpty {
            for tab in tabs() ?? [] {
                for session in tab.sessions() {
                    if session.isTmuxClient {
                        session.terminate()
                    }
                }
            }
        }
        let remainingSessions = allSessions() ?? []
        if !remainingSessions.isEmpty {
            let restorableSession = iTermRestorableSession()
            restorableSession.sessions = remainingSessions
            restorableSession.terminalGuid = terminalGuid()
            restorableSession.arrangement = arrangement()
            restorableSession.group = .kiTermRestorableSessionGroupWindow
            restorableSession.windowTitle = windowGenericScope()?.value(forVariableName: iTermVariableKeyWindowTitleOverrideFormat) as? String
            storeWindowState(in: restorableSession)
            if restorableSession.arrangement != nil {
                iTermController.sharedInstance()?.pushCurrentRestorableSession(restorableSession)
            }
            for session in remainingSessions {
                session.terminate()
            }
            if restorableSession.arrangement != nil {
                iTermController.sharedInstance()?.commitAndPopCurrentRestorableSession()
            }
        }

        // Preserve autorelease-pool ownership across terminalWillClose:.
        notifyControllerWindowWillClose()

        NotificationCenter.default.post(name: .iTermWindowDidClose, object: nil)
        didFinishFullScreenTransitionFailed()
        willCloseFlag = true
    }

    @MainActor
    @objc(windowDidBecomeKeyImpl:)
    func windowDidBecomeKeyImpl(_ notification: Notification?) {
        RLog("windowDidBecomeKey:\(String(describing: notification)) window=\(String(describing: window))")
        DLog("\(Thread.callStackSymbols)")

        if NSApp.isActive {
            hasBeenKeySinceActivationFlag = true
        }
        QuickLookController.dismissSharedPanel()
        shortcutAccessoryViewController?.isMain = true
        notifyHotKeyControllerOnBecomeKey()
        iTermDockBadgeController.sharedInstance.resetBellCount()

        iTermController.sharedInstance()?.currentTerminal = self
        updateApplicationDelegateMenuItemsOnBecomeKey()
        if fullScreen() && shouldUpdatePresentationForFullscreenBecomeKey() {
            iTermPresentationController.sharedInstance().update()
        }

        let current = currentSession()
        current?.refresh()
        current?.textview?.requestDelegateRedraw()
        contentView?.needsDisplay = true
        iTermFindPasteboard.sharedInstance().updateObservers(nil, internallyGenerated: false)

        for session in allSessions() ?? [] {
            session.updateDisplayBecause("windowDidBecomeKey")
            session.view?.setBackgroundDimmed(false)
            session.setFocused(session === current)
            session.view?.needsDisplay = true
            session.useTransparencyDidChange()
        }
        if !(window?.firstResponder?.it_preferredFirstResponder() ?? false) {
            RLog("Window's first responder \(String(describing: window?.firstResponder)) is not preferred so schedule makeCurrentSessionFirstResponder")
            scheduleMakeCurrentSessionFirstResponderIfNoPreferred()
        }
        NotificationCenter.default.post(name: NSNotification.Name(kCurrentSessionDidChange), object: nil)
        SessionEditorCoordinator.follow(current)
        notifyTmuxOfTabChange()

        if iTermAdvancedSettingsModel.clearBellIconAggressively() {
            current?.bell = false
        }
        updateUseMetalInAllTabs()
        contentView?.updateDivisionViewAndWindowNumberLabel()
        current?.view?.findDriver?.owningViewDidBecomeFirstResponder()
        contentView?.updateTitleAndBorderViews()
        iTermSecureKeyboardEntryController.sharedInstance().update()
    }

    @MainActor
    @objc(makeCurrentSessionFirstResponderWithRetryImpl:)
    func makeCurrentSessionFirstResponderImpl(canRetry: Bool) {
        guard let current = currentSession() else {
            RLog("There is no current session to make the first responder")
            return
        }
        RLog("makeCurrentSessionFirstResponder. New first responder will be \(String(describing: current.textview)). The current first responder is \(String(describing: window?.firstResponder))")
        if let responderView = current.mainResponder, responderView.window !== window {
            guard canRetry else { return }
            DispatchQueue.main.async { [weak self] in
                self?.makeCurrentSessionFirstResponderImpl(canRetry: false)
            }
            return
        }
        window?.makeFirstResponder(current.mainResponder)
        NotificationCenter.default.post(name: NSNotification.Name(iTermSessionBecameKey), object: current)
    }

    @MainActor
    @objc(windowDidResignKeyImpl:)
    func windowDidResignKeyImpl(_ notification: Notification?) {
        RLog("PseudoTerminal windowDidResignKey")
        if let swipeID = swipeIdentifier {
            NotificationCenter.default.post(name: NSNotification.Name(iTermSwipeHandlerCancelSwipe), object: swipeID)
        }
        if isOpeningPopupWindow {
            RLog("Ignoring it because we're opening a popup window now")
            return
        }

        for session in allSessions() {
            if session.textview?.isFindingCursor == true {
                session.textview?.endFindCursor()
            }
            session.textview?.removeUnderline()
            session.useTransparencyDidChange()
            session.view?.needsDisplay = true
        }

        if isTogglingFullScreen {
            RLog("windowDidResignKey returning because togglingFullScreen.")
            return
        }

        let openingSheet = (ptyWindow()?.it_openingSheet ?? 0) != 0
        let charPanelOpen = iTermApplication.shared().it_characterPanelIsOpen
        let securityAgentActive = NSWorkspace.shared.it_securityAgentIsActive()
        if openingSheet {
            RLog("windowDidResignKey not auto-hiding hotkey window because a sheet is being opened.")
        }
        if charPanelOpen {
            RLog("windowDidResignKey not auto-hiding hotkey window because the character panel is open.")
        }
        RLog("Active app = \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "")")
        if securityAgentActive {
            RLog("windowDidResignKey not auto-hiding because SecurityAgent is open")
        }
        let newKeyWindow = NSApp.keyWindow ?? iTermApplication.shared().it_windowBecomingKey
        RLog("Window \(self) resiging key. New key window (or key-window-elect) is \(String(describing: newKeyWindow))")
        if Self.shouldAutoHideHotkeyWindowOnResignKey(
            openingSheet: openingSheet,
            characterPanelOpen: charPanelOpen,
            securityAgentActive: securityAgentActive
        ) {
            autoHideHotKeyWindowsExcludingSiblingsIfNotKeyWindow(newKeyWindow)
        }

        contentView?.tabBarControl.flashing = false
        contentView?.tabBarControl.cmdPressed = false

        if hasVisiblePopup {
            return
        }

        RLog("-[PseudoTerminal windowDidResignKey:\(String(describing: notification))]")

        if fullScreen() {
            contentView?.tabBarControl.flashing = false
            iTermPresentationController.sharedInstance().update()
        }
        let current = currentSession()
        current?.textview?.refresh()
        current?.textview?.requestDelegateRedraw()
        contentView?.needsDisplay = true

        for session in allSessions() ?? [] {
            session.view?.setBackgroundDimmed(true)
        }
        for session in allSessions() ?? [] {
            session.setFocused(false)
        }

        updateUseMetalInAllTabs()
        contentView?.updateDivisionViewAndWindowNumberLabel()
        contentView?.updateTitleAndBorderViews()
        iTermSecureKeyboardEntryController.sharedInstance().update()
    }

    @MainActor
    @objc(windowDidResignMainImpl:)
    func windowDidResignMainImpl(_ notification: Notification?) {
        shortcutAccessoryViewController?.isMain = false
        RLog("-[PseudoTerminal windowDidResignMain:\(String(describing: notification))]")
        if Self.shouldAutoHideHotkeyWindowOnResignKey(
            openingSheet: false,
            characterPanelOpen: iTermApplication.shared().it_characterPanelIsOpen,
            securityAgentActive: NSWorkspace.shared.it_securityAgentIsActive()
        ) {
            autoHideHotKeyWindowsExcludingSiblingsIfNotMainWindow(NSApp.mainWindow)
        }
        let current = currentSession()
        current?.textview?.refresh()
        current?.textview?.requestDelegateRedraw()
        contentView?.updateDivisionViewAndWindowNumberLabel()
    }

    @MainActor
    @objc(windowWillResizeImpl:toSize:)
    func windowWillResizeImpl(_ sender: NSWindow, to proposedFrameSize: NSSize) -> NSSize {
        RLog("windowWillResize: self=\(self), proposedFrameSize=\(NSStringFromSize(proposedFrameSize)) screen=\(window?.screen?.it_description() ?? "")")
        DLog("\(Thread.callStackSymbols)")
        if let swipeID = swipeIdentifier {
            NotificationCenter.default.post(name: NSNotification.Name(iTermSwipeHandlerCancelSwipe), object: swipeID)
        }
        let tab = currentTab()
        let session = tab?.activeSession
        var shouldRecordResizeTime: ObjCBool = false
        let acceptedSize = TerminalWindowSizeHelper.resolvedWindowWillResize(
            proposedFrameSize: proposedFrameSize,
            currentWindowSize: window?.frame.size ?? .zero,
            senderSize: sender.frame.size,
            isOwnWindow: sender === window,
            windowType: windowType(),
            togglingLionFullScreen: togglingLionFullScreen(),
            lionFullScreen: lionFullScreen(),
            hasScreen: window?.screen != nil,
            isMovingScreen: ptyWindow()?.it_isMovingScreen ?? false,
            resizingForTiling: ptyWindow()?.it_resizingForTiling ?? false,
            sizeLocked: isSizeLocked(),
            windowTypeSupportsSizeLock: windowTypeSupportsSizeLock(),
            hasCurrentTab: tab != nil,
            visibleFrameIgnoringHiddenDockSize: window?.screen?.visibleFrameIgnoringHiddenDock().size ?? .zero,
            shouldRecordResizeTime: &shouldRecordResizeTime,
            snapBlock: { [self] in
                let charSize = NSSize(
                    width: session?.textview?.charWidth ?? 0,
                    height: session?.textview?.lineHeight ?? 0
                )
                return TerminalWindowSizeHelper.snappedWindowSize(
                    proposedSize: proposedFrameSize,
                    currentWindowSize: window?.frame.size ?? .zero,
                    senderSize: sender.frame.size,
                    isOwnWindow: sender === window,
                    windowType: windowType(),
                    modifierFlags: iTermApplication.shared().it_modifierFlags,
                    accessibilityResizing: (ptyWindow()?.it_accessibilityResizing ?? 0) != 0,
                    charSize: charSize,
                    decorationSize: windowDecorationSize(),
                    internalDecorationSize: currentSession()?.view?.internalDecorationSize ?? .zero,
                    hasScrollbar: scrollbarShouldBeVisible(),
                    scrollerStyle: scrollerStyleValue,
                    rightExtra: currentSession()?.desiredRightExtra() ?? 0,
                    tabs: tabs() ?? [],
                    screenVisibleSize: window?.screen?.visibleFrame.size ?? .zero
                )
            }
        )
        if shouldRecordResizeTime.boolValue {
            timeOfLastResize = Date.timeIntervalSinceReferenceDate
        }
        RLog("Accepted size: \(acceptedSize.width)x\(acceptedSize.height)")
        return acceptedSize
    }

    @MainActor
    @objc(windowWillUseStandardFrameImpl:defaultFrame:)
    func windowWillUseStandardFrameImpl(_ sender: NSWindow, defaultFrame: NSRect) -> NSRect {
        RLog("windowWillUseStandardFrame. defaultFrame=\(NSStringFromRect(defaultFrame)) self=\(self)")
        RLog("Set zooming=YES")
        zoomingState = true
        updateUseMetalInAllTabs()
        if enteringLionFullscreen() {
            RLog("Currently toggling lion full screen so accept default frame")
            return defaultFrame
        }
        let inLionFullScreen = enteringLionFullscreen() || (ptyWindow()?.isTogglingLionFullScreen ?? false) || lionFullScreen()
        let shiftPressed = iTermApplication.shared().it_modifierFlags.contains(.shift)
        let proposedFrame = TerminalWindowSizeHelper.standardFrame(
            currentFrame: sender.frame,
            defaultFrame: defaultFrame,
            inLionFullScreen: inLionFullScreen,
            maximizeVerticallyPreference: iTermPreferences.bool(forKey: kPreferenceKeyMaximizeVerticallyOnly),
            isKeyDownEvent: NSApp.currentEvent?.type == .keyDown,
            shiftPressed: shiftPressed
        )
        RLog("Return frame \(NSStringFromRect(proposedFrame))")
        DispatchQueue.main.async { [weak self] in
            self?.resetZoomIfNotLiveResizing()
        }
        return proposedFrame
    }

    @MainActor
    @objc func scrollerStyleOrRightExtraDidChangeImpl() {
        RLog("scrollerStyleOrRightExtraDidChange")
        updateSessionScrollbars()
        if anyFullScreen() {
            fitTabsToWindow()
            return
        }
        let screenVisibleFrame = window?.screen?.visibleFrame ?? .zero
        let windowFrame = window?.frame ?? .zero
        RLog("screen visibleFrame is \(NSStringFromRect(screenVisibleFrame)), window frame is \(NSStringFromRect(windowFrame))")
        if Self.shouldFitWindowOnScrollerStyleChange(screenMaxX: screenVisibleFrame.maxX, windowMaxX: windowFrame.maxX) {
            RLog("Fit window to idealized tabs preserving height")
            fitWindow(toIdealizedTabsPreservingHeight: true)
        } else {
            RLog("Window's frame matches screen's visible frame so not adjusting window size due to scroller style change")
        }
        fitTabsToWindow()
        for controller in (uniqueTmuxControllers() as? [TmuxController]) ?? [] {
            controller.fitLayoutToWindows()
        }
    }

    @MainActor
    @objc(refreshTerminalImpl:)
    func refreshTerminalImpl(_ notification: Notification?) {
        RLog("refreshTerminal - calling fitWindowToTabs")
        if isSettingStyleMask {
            RLog("Prevent re-entrant style mask setting")
            DispatchQueue.main.async { [weak self] in
                self?.refreshTerminalImpl(nil)
            }
            return
        }
        updateWindowTypeIfNeeded()
        let tabSizeBeforeUpdatingTitleBarAccessories = sizeOfLargestTab(withExclusionRaw: 0)

        updateTabBarStyle()
        safelySetStyleMaskValue(computedStyleMask)
        updateProxyIconForRefresh()
        if let ptyWindow = ptyWindow() {
            update(forTransparency: ptyWindow)
        }
        updateWindowMenu()

        if fullScreen() && !lionFullScreen() {
            if window?.isKeyWindow == true {
                iTermPresentationController.sharedInstance().update()
            }
            window?.setFrame(traditionalFullScreenFrame(), display: true)
        }

        fitWindowToTabsImpl(
            excludingTmuxTabs: false,
            preservingHeight: false,
            sizeOfLargestTab: tabSizeBeforeUpdatingTitleBarAccessories
        )
        repositionWidgets()

        for tab in tabs() ?? [] {
            for session in tab.sessions() {
                tab.fitSession(toCurrentViewSize: session)
                session.textview?.updateScrollerForBackgroundColor()
                session.updateViewBackgroundImage()
            }
            tab.updateIcon()
        }

        var needResize = false
        if let tabView = contentView?.tabView {
            for i in 0..<tabView.numberOfTabViewItems {
                guard let tab = tabView.tabViewItem(at: i).identifier as? PTYTab else { continue }
                if tab.updatePaneTitles() {
                    needResize = true
                }
                tab.setObjectCount(Int32(i + 1))
                contentView?.tabBarControl.setIsProcessing(tab.isProcessing(), forTabWithIdentifier: tab)
                for session in tab.sessions() {
                    setDimmingFor(session)
                    session.view?.setBackgroundDimmed(!(window?.isKeyWindow ?? false))
                    session.view?.updateDim()
                    session.updateStatusBarStyle()
                }
            }
        }

        if needResize {
            RLog("refreshTerminal needs resize")
            let tmuxControllers = (uniqueTmuxControllers() as? [TmuxController]) ?? []
            for controller in tmuxControllers {
                controller.windowDidResize(self)
            }
            if !tmuxControllers.isEmpty {
                for tab in tabs() ?? [] {
                    tab.recompact()
                }
                fitWindowToTabs()
            }
        }
        contentView?.invalidateAutomaticTabBarBackingHiding()
        if let alpha = currentSession()?.textview?.transparencyAlpha {
            contentView?.setCurrentSessionAlpha(alpha)
        }
        contentView?.tabView.needsDisplay = true
    }

    @MainActor
    @objc func windowDecorationSizeImpl() -> NSSize {
        guard let contentView, let window else { return .zero }
        let tabBarShouldBeVisible = tabBarShouldBeVisible(withAdditionalTabs: Int32(tabViewItemsBeingAddedCount))
        let drawTitleInPlaceOfTabBar = rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar()
        let currentTabs = tabs() ?? []
        let usePreferredLeftWidth = (currentTabs.count == 1 && (currentTabs.first?.reportIdeal ?? false))
        let tabPosition = PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition)) ?? .topTab
        let decorationSize = TerminalWindowSizeHelper.windowDecorationContentSize(
            tabBarFlashing: contentView.tabBarControl.flashing,
            tabBarShouldBeVisible: tabBarShouldBeVisible,
            tabPosition: tabPosition,
            tabBarVisibleInAccessory: tabBarIsVisibleInTitleBarAccessory,
            tabBarHeight: contentView.tabBarControl.height,
            usePreferredLeftTabBarWidth: usePreferredLeftWidth,
            leftTabBarPreferredWidth: contentView.leftTabBarPreferredWidth,
            leftTabBarWidth: contentView.leftTabBarWidth,
            drawWindowTitleInPlaceOfTabBar: drawTitleInPlaceOfTabBar,
            titleBarTabBarHeight: drawTitleInPlaceOfTabBar ? heightOfTabBarInRootTerminalView() : 0,
            divisionViewVisible: divisionViewShouldBeVisible,
            statusBarOutsideTabView: shouldPlaceStatusBarOutsideTabview,
            statusBarHeight: iTermGetStatusBarHeight()
        )
        var result = window.frameRect(forContentRect: NSRect(origin: .zero, size: decorationSize)).size
        if shouldCompensateForDisappearingTabBarAccessory {
            result.height -= contentView.tabBarControl.frame.size.height
        }
        return result
    }

    @MainActor
    @objc(safelySetSessionSizeImpl:rows:columns:)
    func safelySetSessionSizeImpl(_ session: PTYSession?, rows: Int32, columns: Int32) {
        guard let session, !session.exited else { return }
        RLog("safelySetSessionSize \(columns)x\(rows)\n\(Thread.callStackSymbols)")
        let hasScrollbar = scrollbarShouldBeVisible()
        guard !anyFullScreen(), let contentView else { return }
        var currentSize = contentView.tabView.frame.size
        if contentView.tabView.numberOfTabViewItems == 0 {
            currentSize = .zero
        }
        let lineHeight = session.textview?.lineHeight ?? 0
        let clamped = TerminalWindowSizeHelper.clampedSessionGridSize(
            requestedRows: rows,
            requestedColumns: columns,
            currentRows: session.rows,
            lineHeight: lineHeight,
            maxFrameSize: maxFrameRect.size,
            decorationSize: windowDecorationSize(),
            currentTabSize: currentSize
        )
        RLog("safelySetSessionSize - set to \(clamped.width)x\(clamped.height)")
        session.setSize(clamped)
        session.view?.scrollview.hasVerticalScroller = hasScrollbar
        session.view?.scrollview.lineScroll = lineHeight
        session.view?.scrollview.pageScroll = 2 * lineHeight
        if let path = session.backgroundImagePath {
            session.backgroundImagePath = path
        }
    }

    @MainActor
    private func windowFrame(forTabSize tabSize: NSSize, preferredHeight: NSNumber?) -> WindowFrameInfo {
        RLog("fitWindowToTabSize:\(NSStringFromSize(tabSize)) preferredHeight:\(String(describing: preferredHeight))")
        if anyFullScreen() {
            RLog("Full screen - fit tabs to window instead.")
            fitTabsToWindow()
            return WindowFrameInfo(ok: false, frame: .zero, mustResizeTabs: false)
        }
        guard let window, let contentView else {
            return WindowFrameInfo(ok: false, frame: .zero, mustResizeTabs: false)
        }
        let proposal = TerminalWindowSizeHelper.proposedWindowFrame(
            tabSize: tabSize,
            decorationSize: windowDecorationSize(),
            preferredHeight: preferredHeight,
            currentFrame: window.frame,
            showToolbelt: contentView.shouldShowToolbelt,
            toolbeltWidth: contentView.toolbeltWidth,
            maxFrameSize: maxFrameRect.size
        )
        if !proposal.ok {
            XLog("* max frame size was not positive; aborting fitWindowToTabSize")
            return WindowFrameInfo(ok: false, frame: .zero, mustResizeTabs: false)
        }
        let frame = canonicalFrame(for: window.screen, windowFrame: proposal.frame, preserveSize: true)
        return WindowFrameInfo(ok: true, frame: frame, mustResizeTabs: proposal.mustResizeTabs)
    }

    @MainActor
    private func addBugfixView(savedMask: inout NSView.AutoresizingMask) -> NSView? {
        guard Self.shouldUseBugfixView(hasShortcutAccessory: shortcutAccessoryViewController != nil),
              let contentView,
              let windowContentView = window?.contentView else {
            return nil
        }
        // Keeps the window background gradient consistent during session-initiated resizes (issue 2096).
        let bugFixView = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        bugFixView.autoresizingMask = [.width, .height]
        windowContentView.addSubview(bugFixView)
        savedMask = contentView.tabView.autoresizingMask
        contentView.tabView.autoresizingMask = []
        return bugFixView
    }

    @MainActor
    @objc(fitWindowToTabsExcludingTmuxTabsImpl:preservingHeight:sizeOfLargestTab:)
    func fitWindowToTabsImpl(excludingTmuxTabs excludeTmux: Bool,
                             preservingHeight preserveHeight: Bool,
                             sizeOfLargestTab maxTabSize: NSSize) {
        RLog("fitWindowToTabsExcludingTmuxTabs:\(excludeTmux) preservingHeight:\(preserveHeight) sizeOfLargestTab:\(NSStringFromSize(maxTabSize))")
        DLog("\(Thread.callStackSymbols)")

        windowNeedsInitialSizeFlag = false
        if isTogglingFullScreen {
            RLog("Toggling full screen, abort")
            return
        }
        if maxTabSize == .zero {
            RLog("max tab size is zero, abort")
            return
        }
        RLog("fitWindowToTabs - calling fitWindowToTabSize")
        let preferredHeight = preserveHeight ? NSNumber(value: Double(window?.frame.size.height ?? 0)) : nil
        if !fitWindowImpl(toTabSize: maxTabSize, preferredHeight: preferredHeight) {
            repositionWidgets()
        }
    }

    @MainActor
    @objc(frameFittingWindowToTabSizeImpl:preferredHeight:)
    func frameFittingWindowImpl(toTabSize tabSize: NSSize, preferredHeight: NSNumber?) -> NSRect {
        let info = windowFrame(forTabSize: tabSize, preferredHeight: preferredHeight)
        guard info.ok else {
            return NSRect(x: CGFloat.nan, y: CGFloat.nan, width: CGFloat.nan, height: CGFloat.nan)
        }
        return info.frame
    }

    @MainActor
    @objc(fitWindowToTabSizeImpl:preferredHeight:)
    func fitWindowImpl(toTabSize tabSize: NSSize, preferredHeight: NSNumber?) -> Bool {
        let info = windowFrame(forTabSize: tabSize, preferredHeight: preferredHeight)
        guard info.ok, let window, let contentView else {
            return false
        }
        let frame = info.frame
        var savedMask: NSView.AutoresizingMask = []
        let bugFixView = addBugfixView(savedMask: &savedMask)
        let didResize = !NSEqualRects(window.frame, frame)
        RLog("Set window frame to \(NSStringFromRect(frame))")

        contentView.autoresizesSubviews = false
        windowDidResizeFlag = false
        RLog("Call self.window.setFrame:\(NSStringFromRect(frame))")
        window.setFrame(frame, display: true)
        contentView.autoresizesSubviews = true
        if windowDidResizeFlag {
            RLog("Using backstop - windowDidResize DID NOT RUN")
            repositionWidgets()
        }
        if let bugFixView {
            contentView.tabView.autoresizingMask = savedMask
            bugFixView.removeFromSuperview()
        }
        window.contentView?.autoresizesSubviews = true

        RLog("fitWindowToTabs - refresh textview")
        for session in currentTab()?.sessions() ?? [] {
            session.textview?.requestDelegateRedraw()
        }
        RLog("fitWindowToTabs - update tab bar")
        contentView.tabBarControl.updateFlashing()
        RLog("fitWindowToTabs - return.")

        if info.mustResizeTabs {
            fitTabsToWindow()
        }
        return didResize
    }

    @MainActor
    @objc(lazyFitWindowToTabSizeImpl:cellSize:)
    func lazyFitWindowImpl(toTabSize tabSize: NSSize, cellSize: NSSize) {
        let currentFrame = window?.frame ?? .zero
        RLog("lazyFitWindowToTabSize:\(NSStringFromSize(tabSize)) cellSize:\(NSStringFromSize(cellSize)) window frame:\(NSStringFromRect(currentFrame))")
        DLog("\(Thread.callStackSymbols)")
        let info = windowFrame(forTabSize: tabSize, preferredHeight: nil)
        guard info.ok else {
            RLog("lazyFitWindowToTabSize: frameInfo not ok, bailing")
            return
        }
        if TerminalWindowSizeHelper.shouldLazyFitWindow(from: currentFrame.size,
                                                          proposedSize: info.frame.size,
                                                          cellSize: cellSize) {
            _ = fitWindowImpl(toTabSize: tabSize, preferredHeight: nil)
        }
    }

    @MainActor
    @objc func lazyFitWindowToTabsImpl() {
        RLog("begin")
        DLog("\(Thread.callStackSymbols)")
        let cellSize = TerminalWindowSizeHelper.firstTmuxTabCellSize(in: tabs() ?? [])
        if cellSize == .zero {
            RLog("lazyFitWindowToTabs: no tmux tabs, falling back to fitWindowToTabs")
            fitWindowToTabs()
            return
        }
        let maxTabSize = sizeOfLargestTab(withExclusionRaw: 0)
        RLog("lazyFitWindowToTabs: cellSize=\(NSStringFromSize(cellSize)) maxTabSize=\(NSStringFromSize(maxTabSize))")
        if maxTabSize == .zero {
            RLog("lazyFitWindowToTabs: max tab size is zero, bailing")
            return
        }
        lazyFitWindowImpl(toTabSize: maxTabSize, cellSize: cellSize)
    }

    // MARK: - Wave 30 PseudoTerminal Implementations

    @MainActor
    @objc func tabWithUniqueIdImpl(_ uniqueId: Int32) -> PTYTab? {
        guard let tabView = contentView?.tabView else { return nil }
        for i in 0..<tabView.numberOfTabViewItems {
            if let tab = tabView.tabViewItem(at: i).identifier as? PTYTab,
               tab.uniqueId == uniqueId {
                return tab
            }
        }
        return nil
    }

    @MainActor
    @objc(indexOfTabImpl:)
    func indexOfTabImpl(_ tab: PTYTab?) -> Int {
        guard let tab, let items = contentView?.tabView.tabViewItems else {
            return NSNotFound
        }
        for (index, item) in items.enumerated() where item.identifier as AnyObject === tab {
            return index
        }
        return NSNotFound
    }

    @MainActor
    @objc(closeSessionImpl:soft:)
    func closeSessionImpl(_ session: PTYSession?, soft: Bool) {
        guard let session else { return }
        RLog("closeSession:\(session) soft:\(soft)")
        if !soft && session.isTmuxClient && (session.tmuxController?.isAttached == true) {
            session.tmuxController?.killWindowPane(session.tmuxPane)
        } else {
            let tab = tab(for: session)
            if (tab?.sessions()?.count ?? 0) == 1 {
                if let tab {
                    close(tab, soft: soft)
                }
            } else {
                session.terminate()
            }
        }
    }

    @MainActor
    @objc(confirmCloseForSessionsImpl:identifier:genericName:)
    func confirmCloseForSessionsImpl(_ sessions: [PTYSession],
                                     identifier: String,
                                     genericName: String) -> Bool {
        let message = TerminalWindowTabChromeCoordinator.closeConfirmationMessage(
            for: sessions,
            identifier: identifier
        )
        let alert = NSAlert()
        alert.messageText = "Close \(genericName)?"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        guard let window else { return false }
        return alert.runSheetModal(for: window) == .alertFirstButtonReturn
    }

    @MainActor
    @objc(confirmCloseTabImpl:suppressConfirmation:)
    func confirmCloseTabImpl(_ tab: PTYTab?, suppressConfirmation: Bool) -> Bool {
        guard let tab,
              let tabView = contentView?.tabView,
              tabView.indexOfTabViewItem(withIdentifier: tab) != NSNotFound else {
            return false
        }
        if let identifier = TerminalWindowTabChromeCoordinator.tabCloseConfirmationIdentifier(
            for: tab,
            suppressConfirmation: suppressConfirmation
        ) {
            return confirmCloseForSessionsImpl(
                tab.sessions() ?? [],
                identifier: identifier,
                genericName: "tab #\(tab.tabNumber())"
            )
        }
        return true
    }

    @MainActor
    @objc(closeTabImpl:soft:)
    func closeTabImpl(_ tab: PTYTab?, soft: Bool) {
        guard let tab else { return }
        if !soft && tabIsAttachedTmuxTab(withSessions: tab) {
            if numberOfTabs(with: tab.tmuxController()) == 1 {
                _ = killOrHideTmuxWindow(for: tab.tmuxController())
            } else {
                killOrHideTmuxTab(tab)
            }
            return
        }
        remove(tab)
    }

    @MainActor
    @objc(storeWindowStateInRestorableSessionImpl:)
    func storeWindowStateInRestorableSessionImpl(_ restorableSession: iTermRestorableSession) {
        restorableSession.windowType = lionFullScreen() ? .WINDOW_TYPE_LION_FULL_SCREEN : windowType()
        restorableSession.percentage = windowPercentage
        restorableSession.savedWindowType = savedWindowType()
        restorableSession.screen = screenNumberFromFirstProfileValue
        restorableSession.windowTitle = windowGenericScope().value(forVariableName: iTermVariableKeyWindowTitleOverrideFormat) as? String
    }

    @MainActor
    @objc(restorableSessionForTabImpl:)
    func restorableSessionForTabImpl(_ tab: PTYTab?) -> iTermRestorableSession? {
        RLog("Create restorable session for tab \(String(describing: tab))")
        guard let tab else { return nil }
        let restorableSession = iTermRestorableSession()
        restorableSession.sessions = tab.sessions()
        restorableSession.terminalGuid = terminalGuid
        restorableSession.tabUniqueId = tab.uniqueId
        let currentTabs = tabs() ?? []
        if let index = currentTabs.firstIndex(where: { $0 === tab }) {
            restorableSession.predecessors = currentTabs[..<index].map { NSNumber(value: $0.uniqueId) }
        } else {
            restorableSession.predecessors = []
        }
        restorableSession.arrangement = tab.arrangement()
        restorableSession.group = .kiTermRestorableSessionGroupTab
        restorableSession.windowTitle = windowGenericScope().value(forVariableName: iTermVariableKeyWindowTitleOverrideFormat) as? String
        storeWindowStateInRestorableSessionImpl(restorableSession)
        return restorableSession
    }

    @MainActor
    @objc func updateFullScreenTabBarImpl() {
        RLog("\(self)")
        if anyFullScreen() {
            updateTabBarControlIsTitlebarAccessory()
            updateSessionProgressBarVisibility()
            contentView?.tabBarControl?.updateFlashing()
            repositionWidgets()
            fitTabsToWindow()
        } else {
            RLog("Not full screen")
        }
    }

    @MainActor
    @objc(closeTabIfConfirmedImpl:)
    func closeTabIfConfirmedImpl(_ tab: PTYTab?) -> Bool {
        guard !layoutLockedFlag, let tab else {
            return false
        }
        let shouldClose = confirmCloseTabImpl(
            tab,
            suppressConfirmation: willShowTmuxWarning(whenClosing: tab)
        )
        if shouldClose {
            close(tab, soft: false)
            return true
        }
        return false
    }

    @MainActor
    @objc func closeCurrentSessionImpl() {
        let appDelegate = iTermApplication.shared().delegate as? iTermApplicationDelegate
        appDelegate?.userDidInteractWithASession()
        if window?.isKeyWindow == true {
            let tab = contentView?.tabView.selectedTabViewItem?.identifier as? PTYTab
            if let session = tab?.activeSession {
                if session.closeComposer() {
                    return
                }
                _ = closeSession(withConfirmation: session)
            }
        }
    }

    @MainActor
    @objc(tmuxFontDidChangeImpl:)
    func tmuxFontDidChangeImpl(_ notification: Notification) {
        RLog("tmuxFontDidChange")
        let session = notification.object as? PTYSession
        let controllers = (uniqueTmuxControllers() as? [TmuxController]) ?? []
        guard !controllers.isEmpty else { return }
        let needsFit = (tabs() ?? []).contains { tab in
            let containsSession = session.map { tab.sessions()?.contains($0) == true } ?? false
            return containsSession || !(tab.tmuxController()?.variableWindowSize ?? true)
        }
        if needsFit {
            fitWindow(toIdealizedTabsPreservingHeight: false)
        }
        controllers.first?.restoreWindowFrame(self)
    }

    @MainActor
    @objc(loadArrangementImpl:named:sessions:partialAttachments:largeContentProvider:)
    func loadArrangementImpl(_ arrangement: NSDictionary,
                             named arrangementName: String?,
                             sessions: [PTYSession]?,
                             partialAttachments: NSDictionary?,
                             largeContentProvider: iTermLargeContentProvider?) -> Bool {
        if closingFlag { return false }
        willLoadArrangement(inSizeHelper: arrangement as? [AnyHashable: Any])
        let geometry = WindowArrangementGeometry(arrangement: arrangement)
        let windowType = geometry.windowType
        var rect = geometry.frame(fallback: window?.frame.size ?? .zero)

        if windowType == .WINDOW_TYPE_LION_FULL_SCREEN {
            let screens = NSScreen.screens
            let anchoredScreenNumber = Int(anchoredScreenNumberValue)
            if anchoredScreenNumber >= 0 && anchoredScreenNumber < screens.count {
                rect = traditionalFullScreenFrame(for: screens[anchoredScreenNumber])
            }
            window?.setFrame(rect, display: true)
        }

        let savedRestoringWindow = restoringWindowFlag
        let suppressForHotkey = suppressMakeCurrentTerminalHotkey
        restoringWindowFlag = true
        if !isHotkeyWindowTypeNone {
            suppressMakeCurrentTerminalHotkey = true
        }
        let restoreTabsOK = restoreTabs(
            fromArrangement: arrangement as? [AnyHashable: Any],
            named: arrangementName,
            sessions: sessions,
            partialAttachments: partialAttachments as? [AnyHashable: Any],
            largeContentProvider: largeContentProvider
        )
        if !suppressForHotkey {
            suppressMakeCurrentTerminalHotkey = false
        }
        restoringWindowFlag = savedRestoringWindow
        guard restoreTabsOK else { return false }

        if let useTransparencyValue = arrangement[TERMINAL_ARRANGEMENT_USE_TRANSPARENCY] as? NSNumber {
            rawUseTransparency = useTransparencyValue.boolValue
        }
        sizeLockedFlag = (arrangement[TERMINAL_ARRANGEMENT_SIZE_LOCKED] as? NSNumber)?.boolValue ?? false
        layoutLockedFlag = (arrangement[TERMINAL_ARRANGEMENT_LAYOUT_LOCKED] as? NSNumber)?.boolValue ?? false
        windowGenericScope().setValue(
            arrangement[TERMINAL_ARRANGEMENT_TITLE_OVERRIDE],
            forVariableNamed: iTermVariableKeyWindowTitleOverrideFormat
        )

        contentView?.shouldShowToolbelt = (arrangement[TERMINAL_ARRANGEMENT_HAS_TOOLBELT] as? NSNumber)?.boolValue ?? false
        contentView?.constrainToolbeltWidth()
        if let proportions = arrangement[TERMINAL_ARRANGEMENT_TOOLBELT_PROPORTIONS] as? [AnyHashable: Any] {
            contentView?.setToolbeltProportions(proportions)
        }
        if let toolbeltState = arrangement[TERMINAL_ARRANGEMENT_TOOLBELT] as? [AnyHashable: Any] {
            contentView?.toolbelt?.restore(fromState: toolbeltState)
        }

        let hidingResizes = (arrangement[TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW] as? NSNumber)?.boolValue ?? false
        restoreToolbeltHidingResizesWindow(hidingResizes)

        let arrangementDict = arrangement as? [AnyHashable: Any]
        restoreArrangementFrame(rect, windowType: windowType, arrangement: arrangementDict)
        restoreArrangementTabSelection(arrangementDict)
        customizeCollectionBehaviorImpl(for: tabs()?.first?.sessions()?.first?.profile)
        restoreArrangementIdentityAndContents(arrangementDict)
        contentView?.updateToolbelt(for: window)
        updateTouchBarFunctionKeyLabels()
        return true
    }

    @MainActor
    @objc(tabsToEncodeExcludingTmuxImpl:)
    func tabsToEncodeImpl(excludingTmux excludeTmux: Bool) -> [PTYTab] {
        (tabs() ?? []).filter { tab in
            if (tab.sessions()?.count ?? 0) == 0 {
                return false
            }
            if excludeTmux && tab.isTmuxTab {
                return false
            }
            return true
        }
    }

    @MainActor
    @objc(populateArrangementWithTabsImpl:includingContents:encoder:)
    func populateArrangementImpl(withTabs tabs: [PTYTab],
                                 includingContents includeContents: Bool,
                                 encoder result: iTermEncoderAdapter) -> Bool {
        guard WindowArrangementEncoder.encode(
            tabs: tabs,
            selected: currentTab(),
            includingContents: includeContents,
            hideAfterOpening: hideAfterOpeningFlag,
            hotkey: isHotKeyWindow(),
            in: result
        ) else {
            return false
        }
        encodeWindowMetadataImpl(result)
        return true
    }

    @MainActor
    @objc(encodeWindowMetadataImpl:)
    func encodeWindowMetadataImpl(_ result: iTermEncoderAdapter) {
        let rect = window?.frame ?? .zero
        RLog("While creating arrangement for \(self) save frame of \(NSStringFromRect(rect))")
        DLog("\(Thread.callStackSymbols)")
        WindowArrangementGeometry.encode(
            frame: rect,
            oldFrame: oldWindowFrame,
            fullscreen: anyFullScreen(),
            windowType: lionFullScreen() ? .WINDOW_TYPE_LION_FULL_SCREEN : windowType(),
            savedWindowType: savedWindowType(),
            percentage: windowPercentage,
            in: result
        )
        result.setObject(terminalGuid, forKey: TERMINAL_GUID)
        result.setObject(rawUseTransparency, forKey: TERMINAL_ARRANGEMENT_USE_TRANSPARENCY)
        result.setObject(contentView?.shouldShowToolbelt ?? false, forKey: TERMINAL_ARRANGEMENT_HAS_TOOLBELT)
        result.setObject(contentView?.toolbelt?.proportions, forKey: TERMINAL_ARRANGEMENT_TOOLBELT_PROPORTIONS)
        result.setObject(contentView?.toolbelt?.restorableState, forKey: TERMINAL_ARRANGEMENT_TOOLBELT)
        result.setObject(
            windowGenericScope().value(forVariableName: iTermVariableKeyWindowTitleOverrideFormat),
            forKey: TERMINAL_ARRANGEMENT_TITLE_OVERRIDE
        )
        result.setObject(hidingToolbeltShouldResizeWindowValue(), forKey: TERMINAL_ARRANGEMENT_HIDING_TOOLBELT_SHOULD_RESIZE_WINDOW)
        setArrangementInitialProfileInEncoder(result)
        if isHotkeyWindowTypeNone {
            let screenIndex = window?.screen.flatMap { screen in
                NSScreen.screens.firstIndex { $0 === screen }
            } ?? NSNotFound
            result.setObject(screenIndex, forKey: TERMINAL_ARRANGEMENT_SCREEN_INDEX)
        } else {
            result.setObject(screenNumberFromFirstProfileValue, forKey: TERMINAL_ARRANGEMENT_SCREEN_INDEX)
        }
        populateSizeHelper(inArrangement: result)
        setArrangementProfileGUIDInEncoder(result)
        if !isWindowMaximizedValue {
            let width = currentScrollbarWidth
            result.setObject(width, forKey: TERMINAL_ARRANGEMENT_SCROLLER_WIDTH)
            RLog("Save scroller width of \(width)")
        }
    }

    @MainActor
    @objc func windowDidDeminiaturizeImpl() {
        RLog("windowDidDeminiaturize: \(self)")
        iTermDockBadgeController.sharedInstance.resetBellCount()
        if let tab = currentTab(), tab.blur() {
            enableBlur(Double(tab.blurRadius()))
        } else {
            disableBlur()
        }
        constrainFrameAfterDeminiaturizationIfNeeded()
        NotificationCenter.default.post(name: NSNotification.Name("iTermWindowDidDeminiaturize"), object: self)
    }

    @MainActor
    @objc func numRunningSessionsImpl() -> Int32 {
        var count: Int32 = 0
        for session in allSessions() ?? [] where !session.exited {
            count += 1
        }
        return count
    }

    @MainActor
    @objc(refreshContentLayoutImpl:)
    func refreshContentLayoutImpl(inNativeFullscreen native: Bool) {
        if native {
            updateTitlebarSeparatorStyle()
            updateTabBarControlIsTitlebarAccessory()
            if (titlebarAccessoryNanny?.viewControllers.count ?? 0) > 0 {
                titlebarAccessoryNanny?.forceReaddAll()
                updateTabBarControlIsTitlebarAccessory()
            }
        }
        contentView?.layoutSubviews()
        if native {
            contentView?.tabBarControl?.setNeedsUpdate(true)
            contentView?.tabBarControl?.needsDisplay = true
        }
        fitTabsToWindow()
        if native {
            updateTabColors()
        }
    }

    @MainActor
    @objc func updateSessionScrollbarsImpl() -> Bool {
        var changed = false
        let hasScrollbar = scrollbarShouldBeVisible()
        let style = scrollerStyleValue
        for session in allSessions() ?? [] {
            if session.setScrollBarVisible(hasScrollbar, style: style) {
                changed = true
            }
        }
        return changed
    }

    @MainActor
    @objc(tabViewWillInsertTabViewItemImpl:atIndex:)
    func tabViewWillInsertTabViewItemImpl(_ tabViewItem: NSTabViewItem, at index: Int32) {
        RLog("\(self): tabViewWillInsertTabViewItem:\(tabViewItem) atIndex:\(index)")
        guard let tab = tabViewItem.identifier as? PTYTab else { return }
        tab.parentWindow = self
        tab.delegate = self
        #if BETA
        sanityCheckTabGUIDsImpl()
        #endif
        if tab.isTmuxTab {
            tab.recompact()
            tab.notifyWindowChanged()
            RLog("Update client size")
            if !(tabs()?.isEmpty ?? true) {
                tab.tmuxController()?.setSize(tab.tmuxSize, window: tab.tmuxWindow())
            }
        }
        saveAffinitiesLater(for: tab)
    }

    @MainActor
    @objc func sanityCheckTabGUIDsImpl() {
        var guids = Set<String>()
        for term in iTermController.sharedInstance()?.terminals() ?? [] {
            for tab in term.tabs() ?? [] {
                let guid = tab.stringUniqueIdentifier()
                it_assert(!guids.contains(guid), "Duplicate tab guid found")
                guids.insert(guid)
            }
        }
    }

    @MainActor
    @objc(addTabAtAutomaticallyDeterminedLocationImpl:openInBackground:)
    func addTabAtAutomaticallyDeterminedLocationImpl(_ tab: PTYTab, openInBackground: Bool) {
        if iTermPreferences.bool(forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar) || currentTab() == nil {
            insert(tab, at: Int32(numberOfTabs()), openInBackground: openInBackground)
        } else {
            let currentIndex = indexOfTabImpl(currentTab())
            insert(tab, at: Int32(currentIndex + 1), openInBackground: openInBackground)
            if tab.isTmuxTab {
                tabsDidReorder()
            }
        }
    }

    @MainActor
    @objc func tabsImpl() -> [PTYTab] {
        guard let tabView = contentView?.tabView else { return [] }
        let count = tabView.numberOfTabViewItems
        var result: [PTYTab] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            if let tab = tabView.tabViewItem(at: i).identifier as? PTYTab {
                result.append(tab)
            }
        }
        return result
    }

    @MainActor
    @objc(setSplitSelectionModeImpl:excludingSession:move:)
    func setSplitSelectionModeImpl(_ mode: Bool, excludingSession session: PTYSession?, move: Bool) {
        closeInstantReplayWithoutTerminating()
        for candidate in allSessions() ?? [] {
            if mode {
                candidate.setSplitSelectionMode(candidate !== session ? .on : .cancel, move: move)
            } else {
                candidate.setSplitSelectionMode(.off, move: move)
            }
        }
    }

    @MainActor
    @objc(moveTabAtIndexImpl:toIndex:)
    func moveTabAtIndexImpl(_ selectedIndex: Int, to destinationIndex: Int) {
        if layoutLockedFlag {
            RLog("Layout is locked, refusing to move tab")
            return
        }
        let resolvedDestination = TerminalWindowTabChromeCoordinator.destinationIndexForMoveTab(
            selectedIndex: selectedIndex,
            requestedDestinationIndex: destinationIndex,
            tabs: tabsImpl()
        )
        guard resolvedDestination != NSNotFound else { return }
        contentView?.tabBarControl?.moveTab(at: selectedIndex, to: resolvedDestination)
        setNeedsUpdateTabObjectCounts(true)
        tabsDidReorder()
    }

    @MainActor
    @objc func moveTabRightImpl() {
        guard let tabView = contentView?.tabView,
              let selected = tabView.selectedTabViewItem else {
            return
        }
        let selectedIndex = tabView.indexOfTabViewItem(selected)
        let destinationIndex = TerminalWindowTabChromeCoordinator.moveTabRightDestinationIndex(
            selectedIndex: selectedIndex,
            tabs: tabsImpl()
        )
        if destinationIndex != NSNotFound {
            moveTabAtIndexImpl(selectedIndex, to: destinationIndex)
        }
    }

    @MainActor
    @objc(fitWindowToIdealizedTabsImpl:)
    func fitWindowToIdealizedTabsImpl(preservingHeight preserveHeight: Bool) {
        let currentTabs = tabsImpl()
        for tab in currentTabs {
            tab.setReportIdealSizeAsCurrent(true)
            if tab.isTmuxTab {
                tab.reloadTmuxLayout()
            }
        }
        fitWindowToTabs(excludingTmux: false, preservingHeight: preserveHeight)
        for tab in currentTabs {
            tab.setReportIdealSizeAsCurrent(false)
        }
    }

    @MainActor
    @objc(setDimmingForSessionImpl:)
    func setDimmingForSessionImpl(_ session: PTYSession?) {
        guard let session else { return }
        let canDim = iTermPreferences.bool(forKey: kPreferenceKeyDimInactiveSplitPanes)
        let isActive = (session === tab(for: session)?.activeSession)
        var broadcastsToSession = false
        var broadcastsToCurrent = false
        if canDim && !isActive, let currentGUID = currentSession()?.guid {
            broadcastsToSession = broadcastInput(to: session, fromSessionWithGUID: currentGUID)
            if broadcastsToSession, let current = currentSession() {
                broadcastsToCurrent = broadcastInput(to: current, fromSessionWithGUID: currentGUID)
            }
        }
        let dimmed = TerminalWindowAppearanceCoordinator.shouldDimSession(
            dimInactiveSplitPanes: canDim,
            isActiveSession: isActive,
            broadcastsToSession: broadcastsToSession,
            broadcastsToCurrentSession: broadcastsToCurrent
        )
        session.view?.setDimmed(dimmed)
        session.view?.needsDisplay = true
    }

    @MainActor
    @objc func updateTabBarStyleImpl() {
        RLog("begin")
        DLog("\(self)\n\(Thread.callStackSymbols)")
        updateTabBarControlStyleFromTheme()
        contentView?.tabBarControl?.setTabsHaveCloseButtons(
            iTermPreferences.bool(forKey: kPreferenceKeyTabsHaveCloseButton)
        )
        for tab in tabsImpl() {
            contentView?.tabBarControl?.setIsProcessing(tab.isProcessing(), forTabWithIdentifier: tab)
        }
        contentView?.tabBarControl?.updateActivityIndicators()
        contentView?.tabBarControl?.updateHeight(withDefault: desiredTabBarHeight)
        currentTab()?.recheckBlur()
        updateTabColors()
        updateToolbeltAppearance()
        updateTabBarControlIsTitlebarAccessory()
        tabBarControl()?.insets = tabBarInsets()
        addShortcutAccessorViewControllerToTitleBarIfNeeded()
    }

    @MainActor
    @objc func showCloseWindowImpl() -> Bool {
        let sessions = allSessionsImpl()
        let hasLockedSession = sessions.contains { $0.locked }
        return confirmCloseForSessionsImpl(
            sessions,
            identifier: hasLockedSession ? "This window (with locked sessions)" : "This window",
            genericName: "Window #\(windowDisplayNumber + 1)"
        )
    }

    @MainActor
    @objc(createDuplicateOfTabImpl:)
    func createDuplicateOfTabImpl(_ tab: PTYTab?) {
        let targetTab = tab ?? currentTab()
        RLog("Duplicate tab \(String(describing: targetTab))")
        guard let targetTab else { return }
        let destination = iTermController.sharedInstance()?.windowControllerForNewTab(
            withProfile: currentSession()?.profile,
            candidate: self,
            respectTabbingMode: false
        )
        if let destination {
            createDuplicateOfTab(inDestination: targetTab, destination: destination)
        }
    }

    @MainActor
    @objc(closeOtherTabsImpl:)
    func closeOtherTabsImpl(_ sender: Any?) {
        if layoutLockedFlag {
            RLog("Layout is locked, refusing to close other tabs")
            return
        }
        let item = (sender as? NSMenuItem)?.representedObject as? NSTabViewItem
        let tabToKeep = item?.identifier as? PTYTab
        let tabsToRemove = TerminalWindowTabContextMenuCoordinator.tabsToCloseForCloseOthers(
            in: tabsImpl(),
            keeping: tabToKeep
        )
        for tab in tabsToRemove {
            close(tab, soft: false)
        }
    }

    @MainActor
    @objc(closeTabsToTheRightImpl:)
    func closeTabsToTheRightImpl(_ sender: Any?) {
        if layoutLockedFlag {
            RLog("Layout is locked, refusing to close tabs to the right")
            return
        }
        let item = (sender as? NSMenuItem)?.representedObject as? NSTabViewItem
        let tabToKeep = item?.identifier as? PTYTab
        let tabsToRemove = TerminalWindowTabContextMenuCoordinator.tabsToCloseToRight(
            in: tabsImpl(),
            keeping: tabToKeep
        )
        for tab in tabsToRemove {
            close(tab, soft: false)
        }
    }

    @MainActor
    @objc(changeTabColorToMenuActionImpl:)
    func changeTabColorToMenuActionImpl(_ sender: Any?) {
        let menuItem = sender as? NSMenuItem
        let tabViewItem = menuItem?.representedObject as? NSTabViewItem
        let tab = (tabViewItem?.identifier as? PTYTab) ?? currentTab()
        let color = (menuItem?.view as? ColorsMenuItemView)?.color
        for session in tab?.sessions() ?? [] {
            session.tabColor = color
        }
        if let color {
            iTermRecentTabColors.shared.addColor(color)
        }
        updateTabColors()
    }

    @MainActor
    @objc func allSessionsImpl() -> [PTYSession] {
        guard let tabView = contentView?.tabView else { return [] }
        var result: [PTYSession] = []
        result.reserveCapacity(tabView.numberOfTabViewItems)
        for item in tabView.tabViewItems {
            if let tab = item.identifier as? PTYTab, let sessions = tab.sessions() {
                result.append(contentsOf: sessions)
            }
        }
        return result
    }

    @MainActor
    @objc(customizeCollectionBehaviorForProfileImpl:)
    func customizeCollectionBehaviorImpl(for profile: [AnyHashable: Any]?) {
        let space = (profile?[KEY_SPACE] as? NSNumber)?.int32Value ?? 0
        spaceSettingValue = space
        if space == Int32(iTermProfileSpaceSetting.joinsAllSpaces.rawValue) {
            window?.collectionBehavior = desiredWindowCollectionBehavior
        }
    }

    @MainActor
    @objc(addSessionImpl:inTabAtIndex:)
    func addSessionImpl(_ session: PTYSession, inTabAt tabIndex: NSNumber?) {
        guard let profile = session.profile,
              iTermSessionLauncher.profileIsWellFormed(profile) else {
            return
        }
        RLog("PseudoTerminal: -addSessionInNewTab: \(session)")
        tabViewItemsBeingAddedCountMutable += 1
        setupSession(session, with: nil)
        tabViewItemsBeingAddedCountMutable -= 1
        if sessionHasScreen(session) {
            let index = tabIndex?.uintValue ?? UInt(indexForNewTab())
            let tab = insert(session, at: Int32(index))
            if let tab,
               !tab.isTmuxTab,
               iTermProfilePreferences.bool(forKey: KEY_USE_CUSTOM_TAB_TITLE, inProfile: profile) {
                tab.titleOverride = iTermProfilePreferences.string(forKey: KEY_CUSTOM_TAB_TITLE, inProfile: profile)
            }
        }
        currentTab()?.numberOfSessionsDidChange()
    }
}

// MARK: - Wave 35 Migrations

extension PseudoTerminal {
    // MARK: Cluster 1 - Screen, Frame, Variables & Space

    @objc(screenNumberForPreferredScreenNumberImpl:windowType:defaultScreen:)
    static func screenNumberForPreferredScreenNumberImpl(
        _ screenNumber: Int32,
        windowType: iTermWindowType,
        defaultScreen: NSScreen?
    ) -> Int32 {
        return MainActor.assumeIsolated {
            let screens = NSScreen.screens
            let defaultIndex = defaultScreen.flatMap { candidate in
                screens.firstIndex { $0 === candidate }
            }
            let cursorIndex = screens.firstIndex(of: NSScreen.withCursor())
            let result = TerminalWindowScreenAndMoveCoordinator.preferredScreenNumber(
                screenNumber: screenNumber,
                windowType: windowType,
                defaultScreenIndex: defaultIndex,
                cursorScreenIndex: cursorIndex
            )
            if (windowType == .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN ||
                windowType == .WINDOW_TYPE_LION_FULL_SCREEN) &&
                screenNumber == -1 {
                if let defaultIndex {
                    RLog("Convert default screen to screen number: System chose screen \(defaultIndex)")
                } else {
                    RLog("Convert default screen to screen number: No screen matches the window's screen so using main screen")
                }
            }
            return result
        }
    }

    @MainActor
    @objc(anchorToScreenNumberImpl:)
    func anchorToScreenNumberImpl(_ screenNumber: Int32) -> NSScreen? {
        let screens = NSScreen.screens
        let resolution = TerminalWindowScreenAndMoveCoordinator.anchoredScreenResolution(
            screenNumber: screenNumber,
            screenCount: screens.count
        )
        let screen: NSScreen?
        if let index = resolution.screenIndex {
            RLog("Selecting screen number \(screenNumber)")
            screen = screens[index]
        } else if resolution.anchoredNumber == -1 {
            screen = window?.screen ?? NSScreen.main ?? screens.first
            RLog("Screen number \(screenNumber) is out of range [0,\(screens.count)] so using 0")
        } else {
            screen = nil
        }
        if resolution.screenIndex != nil || resolution.anchoredNumber == -1 {
            setAnchoredScreenNumberValue(resolution.anchoredNumber)
        }
        return screen
    }

    @objc func updateVariablesImpl() {
        guard let scope = windowGenericScope(), let rect = window?.frame else {
            return
        }
        scope.setValue(
            [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height],
            forVariableNamed: iTermVariableKeyWindowFrame
        )
        let style = TerminalWindowBorderAndChromeCoordinator.windowStyleVariable(
            windowType: windowType(),
            percentage: windowPercentageValue
        )
        scope.setValue(style, forVariableNamed: iTermVariableKeyWindowStyle)
    }

    @objc func maxFrameImpl() -> NSRect {
        return MainActor.assumeIsolated {
            TerminalWindowScreenAndMoveCoordinator.unionVisibleFrame(of: NSScreen.screens.map { $0.visibleFrame })
        }
    }

    @objc func applyForceFrameIfNeededImpl() -> Bool {
        guard let window else {
            return false
        }
        let forceFrame = forceFrameValue
        let shouldApply = TerminalWindowScreenAndMoveCoordinator.shouldApplyForceFrame(
            currentFrame: window.frame,
            forceFrame: forceFrame,
            timeSinceBoot: NSDate.it_timeSinceBoot(),
            forceFrameUntil: forceFrameUntilValue,
            screenConfigMatches: forceFrameMatchesCurrentScreenConfiguration
        )
        if shouldApply {
            RLog("Setting frame due to force-frame to \(NSStringFromRect(forceFrame))")
            window.setFrame(forceFrame, display: true, animate: false)
            return true
        }
        return false
    }

    @objc func chaseAnchoredScreenIfNeededImpl() {
        guard iTermAdvancedSettingsModel.chaseAnchoredScreen(),
              let window else {
            return
        }
        MainActor.assumeIsolated {
            let screens = NSScreen.screens
            let anchored = anchoredScreenNumberValue
            let currentIndex = window.screen.flatMap { screens.firstIndex(of: $0) }
            let isAnchored = windowPositionerIsAnchoredToScreen()
            guard TerminalWindowScreenAndMoveCoordinator.shouldChaseAnchoredScreen(
                chaseEnabled: true,
                isAnchored: isAnchored,
                anchoredScreenNumber: anchored,
                currentScreenIndex: currentIndex,
                screenCount: screens.count
            ) else {
                return
            }
            DispatchQueue.main.async { [weak self] in
                let screens = NSScreen.screens
                guard anchored >= 0 && Int(anchored) < screens.count else {
                    return
                }
                self?.ptyWindow()?.it_move(to: screens[Int(anchored)])
            }
        }
    }

    @objc(setFrameSizeImpl:)
    func setFrameSizeImpl(_ newSize: NSSize) {
        guard let window else {
            return
        }
        let size = windowWillResize(window, to: newSize)
        let frame = window.frame
        window.setFrame(
            NSRect(x: frame.origin.x, y: frame.origin.y, width: size.width, height: size.height),
            display: true
        )
    }

    @objc func activeSpaceDidChangeImpl() {
        let isUIElement = (NSApp as? iTermApplication)?.isUIElement ?? false
        let isAppActive = NSApp.isActive
        let isLionFS = lionFullScreen()
        let onActiveSpace = window?.isOnActiveSpace ?? false
        RLog("Active space did change. active=\(isAppActive) self.window.isOnActiveSpace=\(onActiveSpace)")
        if TerminalWindowBorderAndChromeCoordinator.shouldActivateAppOnActiveSpaceChange(
            isUIElement: isUIElement,
            isAppActive: isAppActive,
            isLionFullScreen: isLionFS,
            isOnActiveSpace: onActiveSpace
        ) {
            RLog("Activating app because lion full screen window is on active space. \(self)")
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    // MARK: Cluster 2 - Session Confirmation, Restorable Session, Broadcast, URL Finder & Metal Capture

    @objc(restorableSessionForSessionImpl:)
    func restorableSessionForSessionImpl(_ session: PTYSession) -> iTermRestorableSession? {
        if session.isTmuxClient {
            return nil
        }
        let tab = tab(for: session)
        if (tab?.sessions().count ?? 0) > 1 {
            return session.restorableSession
        }
        if numberOfTabs() > 1 {
            return restorableSessionForTabImpl(tab)
        }
        let restorableSession = iTermRestorableSession()
        restorableSession.sessions = allSessions()
        restorableSession.terminalGuid = terminalGuid
        restorableSession.arrangement = arrangement()
        restorableSession.group = .kiTermRestorableSessionGroupWindow
        restorableSession.windowTitle = windowGenericScope()?.value(forVariableName: iTermVariableKeyWindowTitleOverrideFormat) as? String
        storeWindowState(in: restorableSession)
        RLog("Create restorable session with terminal guid \(String(describing: restorableSession.terminalGuid))")
        return restorableSession
    }

    @objc(closeSessionWithConfirmationImpl:)
    func closeSessionWithConfirmationImpl(_ session: PTYSession) -> Bool {
        if layoutLockedFlag {
            RLog("Layout is locked, refusing to close session")
            return false
        }
        guard let tab = tab(for: session) else {
            return false
        }
        if tab.sessions().count == 1 {
            return closeTabIfConfirmed(tab)
        }
        let okToClose: Bool
        if TerminalWindowTabChromeCoordinator.shouldCloseSessionWithoutPrompt(
            exited: session.exited,
            hasPromptOnCloseReason: session.promptOnCloseReason.hasReason
        ) {
            okToClose = true
        } else {
            let identifier = TerminalWindowTabChromeCoordinator.sessionCloseIdentifier(locked: session.locked)
            let name = session.name.removingHTMLFromTabTitleIfNeeded()
            okToClose = confirmClose(for: [session], identifier: identifier, genericName: "session \"\(name)\"")
        }
        if okToClose {
            closeSessionWithoutConfirmation(session)
            return true
        }
        return false
    }

    @objc func checkFirstResponderImpl() -> PTYTextView? {
        var responder = window?.firstResponder
        while let current = responder, !(current is PTYTextView) {
            responder = current.nextResponder
        }
        return responder as? PTYTextView
    }

    @objc(broadcastInputImpl:fromSession:encoding:forceEncoding:)
    func broadcastInputImpl(
        _ string: String,
        fromSession session: PTYSession,
        encoding: UInt,
        forceEncoding: Bool
    ) -> Bool {
        let recipients = broadcastRecipients(for: session) ?? []
        for recipient in recipients {
            recipient.noteUserInput()
            recipient.writeTaskNoBroadcast(string, encoding: encoding, forceEncoding: forceEncoding, reporting: false)
        }
        return !recipients.isEmpty
    }

    @objc(broadcastScrollToEndImpl:)
    func broadcastScrollToEndImpl(_ sender: PTYSession?) {
        guard let sender else {
            return
        }
        let recipients = broadcastRecipients(for: sender) ?? []
        let targets = recipients.isEmpty ? [sender] : recipients
        for session in targets {
            session.textview?.scrollEnd()
            (session.textview?.enclosingScrollView as? PTYScrollView)?.detectUserScroll()
        }
    }

    @objc func findUrlsImpl() {
        RLog("begin")
        guard let session = currentSession(),
              let findDriver = session.view?.findDriverCreatingIfNeeded else {
            makeCurrentSessionFirstResponder()
            return
        }
        let regex = iTermAdvancedSettingsModel.findUrlsRegex() ?? ""
        RLog("findDriver=\(findDriver) regex=\(regex)")
        var done = false
        findDriver.closeViewAndDoTemporarySearch(
            for: regex,
            mode: .caseSensitiveRegex,
            extendResultsAcrossSoftBoundaries: iTermAdvancedSettingsModel.findURLsRespectsSoftBoundaries(),
            progress: { [weak session] (linesSearched: NSRange) in
                guard let session, let textview = session.textview, !done else {
                    return
                }
                let visibleLines = textview.rangeOfVisibleLines
                let overflow = session.screen.totalScrollbackOverflow()
                let visibleAbsLines = NSRange(location: Int(Int64(visibleLines.location) + overflow), length: Int(visibleLines.length))
                if NSLocationInRange(visibleAbsLines.location, linesSearched) {
                    session.convertVisibleSearchResultsToContentNavigationShortcuts(with: .open, clearOnEnd: true)
                    done = true
                }
            }
        )
        makeCurrentSessionFirstResponder()
    }

    @objc func turnOnMetalCaptureInInfoPlistImpl() {
        let selection = iTermWarning.show(
            withTitle: "You must restart Latterm to turn on this feature.",
            actions: ["Restart Now", "Cancel"],
            identifier: "RestartAfterMetalCaptureEnabled",
            silenceable: .kiTermWarningTypePersistent,
            window: window
        )
        if selection == .kiTermWarningSelection0 {
            let defaults = iTermUserDefaults.userDefaults()
            defaults.set(true, forKey: "MetalCaptureEnabled")
            defaults.set(Date.timeIntervalSinceReferenceDate + 24 * 60 * 60, forKey: "MetalCaptureEnabledDate")
            NSApp.relaunch()
        }
    }

    @objc func isMetalCaptureEnabledImpl() -> Bool {
        let infoValue = (Bundle.main.infoDictionary?["MetalCaptureEnabled"] as? NSNumber)?.boolValue ?? false
        return infoValue || iTermUserDefaults.userDefaults().bool(forKey: "MetalCaptureEnabled")
    }

    // MARK: Cluster 3 - Window Style, FullScreen Chrome, Blur, Tab Bar Actions & Reorder

    @objc(setWindowStyleImpl:)
    func setWindowStyleImpl(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem else {
            RLog("Bogus sender: \(String(describing: sender))")
            return
        }
        guard let targetType = iTermWindowType(rawValue: Int32(menuItem.tag)) else {
            return
        }
        let selection = TerminalWindowMenuValidationCoordinator.windowStyleSelection(
            for: targetType,
            previousPercentage: windowPercentageValue
        )
        windowPercentageValue = selection.percentage
        let didChange = change(to: targetType)
        if !didChange && selection.forceCanonicalize {
            canonicalizeWindowFrame()
        }
        currentTab()?.recheckBlur()
    }

    @objc func hideStandardWindowButtonsAndTitlebarAccessoriesImpl() {
        RLog("hideStandardWindowButtonsAndTitlebarAccessories \(self)")
        window?.standardWindowButton(.closeButton)?.isHidden = true
        window?.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window?.standardWindowButton(.zoomButton)?.isHidden = true
        returnTabBarToContentView()
        guard let window, window.styleMask.contains(.titled) else {
            RLog("Style mask does not include titled")
            return
        }
        titlebarAccessoryNanny?.removeAll()
        titlebarAccessoryNanny?.updateIfNeeded()
    }

    @objc func updateActivePaneBordersAfterFullScreenTransitionImpl() {
        let sessions = allSessions() ?? []
        RLog("updateActivePaneBordersAfterFullScreenTransition window=\(window?.windowNumber ?? -1) sessionCount=\(sessions.count)")
        for session in sessions {
            session.view?.updateActivePaneBorder()
        }
    }

    @objc func disableBlurImpl() {
        guard let ptyWindow = ptyWindow(),
              ptyWindow.responds(to: NSSelectorFromString("disableBlur")) else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.reallyDisableBlurIfNeeded()
        }
    }

    @objc(tabViewShouldCloseTabViewItemImpl:suppressConfirmation:)
    func tabViewShouldCloseTabViewItemImpl(_ tabViewItem: NSTabViewItem?, suppressConfirmation: Bool) -> Bool {
        if layoutLockedFlag {
            return false
        }
        guard let tab = tabViewItem?.identifier as? PTYTab else {
            return false
        }
        return confirmCloseTab(tab, suppressConfirmation: suppressConfirmation)
    }

    @objc func useSeparateStatusbarsPerPaneImpl() -> Bool {
        return TerminalWindowBorderAndChromeCoordinator.shouldUseSeparateStatusbarsPerPane(
            preferenceEnabled: iTermPreferences.bool(forKey: kPreferenceKeySeparateStatusBarsPerPane),
            isTmuxTab: currentTab()?.isTmuxTab ?? false
        )
    }

    @objc(tabViewDoubleClickTabViewItemImpl:tabView:)
    func tabViewDoubleClickTabViewItemImpl(_ tabViewItem: NSTabViewItem?, tabView: NSTabView) {
        guard let tabViewItem else {
            return
        }
        tabView.selectTabViewItem(tabViewItem)
        if iTermAdvancedSettingsModel.doubleClickTabToEdit() {
            openEditTabTitleWindow()
        }
    }

    @objc(tabViewUpdateStateForTabViewItemImpl:)
    func tabViewUpdateStateForTabViewItemImpl(_ tabViewItem: NSTabViewItem) {
        guard let tab = tabViewItem.identifier as? PTYTab,
              let tabBarControl = contentView?.tabBarControl else {
            return
        }
        tabBarControl.setIsProcessing(tab.isProcessing(), forTabWithIdentifier: tab)
        tabBarControl.setProgress(tab.progress, forTabWithIdentifier: tab)
        tabBarControl.setIcon(tab.icon, forTabWithIdentifier: tab)
        tabBarControl.setObjectCount(Int(tab.objectCount), forTabWithIdentifier: tab)
        tabBarControl.setIsPinned(tab.isPinned, for: tabViewItem)
    }

    @objc func updateSessionProgressBarVisibilityImpl() {
        let fullscreen = togglingLionFullScreenFlag || anyFullScreen()
        let visible = TerminalWindowBorderAndChromeCoordinator.shouldShowInlineProgressBar(
            isFullScreenOrToggling: fullscreen,
            shouldShowPermanentFullScreenTabBar: shouldShowPermanentFullScreenTabBar(),
            tabBarShouldBeVisible: tabBarShouldBeVisible()
        )
        contentView?.tabBarControl.updateInlineProgress(for: tabs(), tabBarVisible: visible)
    }

    @objc func tabsDidReorderImpl() {
        var controller: TmuxController?
        var windowIds: [NSNumber] = []
        for tab in tabs() {
            if let tmuxController = tab.tmuxController() {
                controller = tmuxController
                windowIds.append(NSNumber(value: tab.tmuxWindow()))
            }
        }
        controller?.setPartialWindowIdOrder(windowIds)
        NotificationCenter.default.post(name: .iTermTabDidChangePositionInWindow, object: nil)
        for session in allSessions() {
            session.didMove()
        }
    }

    @objc func tabViewDidClickAddTabButtonImpl() {
        if currentSession()?.isTmuxClient == true {
            newTmuxTab(nil)
            return
        }
        var profile: [AnyHashable: Any]?
        var divorced = false
        if iTermAdvancedSettingsModel.addTabButtonUsesCurrentProfile() {
            let originalBookmark = currentSession()?.profile
            if let originalBookmark {
                profile = newProfileBased(onProfile: originalBookmark)
            }
            if let profile, let originalBookmark {
                divorced = (profile as NSDictionary) !== (originalBookmark as NSDictionary)
            }
        }
        iTermSessionLauncher.launchBookmark(
            profile,
            in: self,
            respectTabbingMode: false,
            completion: { session in
                if divorced {
                    session.divorceAddressBookEntryFromPreferences()
                    session.refreshOverriddenFields()
                }
            }
        )
    }

    @objc(fillPathImpl:)
    func fillPathImpl(_ path: NSBezierPath) {
        guard let tabBarControl = contentView?.tabBarControl else {
            return
        }
        if tabBarControl.isHidden && !anyFullScreen() {
            NSColor.windowBackgroundColor.set()
            path.fill()
            NSColor.darkGray.set()
            path.stroke()
        } else {
            tabBarControl.fill(path)
        }
    }

    @objc(accessoryTextColorForMiniImpl:)
    func accessoryTextColorForMiniImpl(_ mini: Bool) -> NSColor? {
        if mini {
            return currentSession()?.textColorForStatusBar
        }
        guard let tabBarControl = contentView?.tabBarControl else {
            return NSColor.controlTextColor
        }
        if tabBarControl.isHidden && !anyFullScreen() {
            return NSColor.controlTextColor
        }
        return tabBarControl.accessoryTextColor()
    }

    // MARK: Cluster 4 - Instant Replay, Flags, Session Insertion, Title, Actions, Merging & Fitting

    @objc(closeInstantReplayImpl:orTerminateSession:)
    func closeInstantReplayImpl(_ sender: Any?, orTerminateSession: Bool) -> Bool {
        if currentSession()?.live?.screen.dvr?.readOnly != true {
            closeInstantReplayCoordinator()
            return true
        } else if orTerminateSession {
            _ = closeInstantReplayImpl(self, orTerminateSession: false)
            close(sender as? PTYSession)
            return true
        }
        return false
    }

    @objc(flagsChangedImpl:)
    func flagsChangedImpl(_ event: NSEvent) {
        NotificationCenter.default.post(name: NSNotification.Name("iTermFlagsChanged"), object: event, userInfo: nil)
        let modifierFlags = event.it_modifierFlags
        contentView?.tabView.cycleFlagsChanged(modifierFlags.rawValue)
        handleFindCursorFlagsChanged(withModifierFlags: modifierFlags.rawValue)
        contentView?.tabBarControl.cmdPressed = modifierFlags.contains(.command)
    }

    @objc(insertSessionImpl:atIndex:)
    func insertSessionImpl(_ session: PTYSession?, atIndex index: Int32) -> PTYTab? {
        guard let session else {
            return nil
        }
        if allSessions().contains(where: { $0 === session }) {
            return tab(for: session)
        }
        let tab = PTYTab(session: session, parentWindow: self)
        session.ignoreResizeNotifications = true
        if numberOfTabs() == 0 {
            tab?.setReportIdealSizeAsCurrent(true)
        }
        insert(tab, at: index)
        tab?.setReportIdealSizeAsCurrent(false)
        return tab
    }

    @objc func undecoratedWindowTitleImpl() -> String {
        let scope = windowGenericScope()
        let overrideFormat = scope?.value(forVariableName: iTermVariableKeyWindowTitleOverrideFormat) as? String
        let overrideTitle = scope?.value(forVariableName: iTermVariableKeyWindowTitleOverride) as? String
        return TerminalWindowTabChromeCoordinator.undecoratedWindowTitle(
            overrideFormat: overrideFormat,
            overrideTitle: overrideTitle,
            tabBarVisible: tabBarShouldBeVisible(),
            showWindowTitleWhenTabBarInvisible: iTermAdvancedSettingsModel.showWindowTitleWhenTabBarInvisible(),
            presentationSessionTitle: currentSession()?.nameController.presentationSessionTitle,
            presentationWindowTitle: currentSession()?.nameController.presentationWindowTitle
        )
    }

    @objc func clearToStartOfSelectionImpl() {
        guard let session = currentSession(),
              let line = session.textview?.selection?.firstAbsRange.coordRange.start.y else {
            return
        }
        session.resetMode()
        autoreleasepool {
            session.screen.performBlock(joinedThreads: { _, mutableState, _ in
                autoreleasepool {
                    mutableState.clearFromAbsoluteLine(toEnd: line)
                }
            })
        }
    }

    @objc func startStopLoggingImpl() {
        guard let session = currentSession() else {
            return
        }
        if session.logging {
            session.logStop()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.currentSession()?.logStart()
            }
        }
    }

    @objc func mergeAllWindowsImpl() {
        let terminals = iTermController.sharedInstance().terminals() ?? []
        for term in terminals where term !== self {
            while let firstTab = term.tabs().first {
                MovePaneController.moveTab(firstTab, to: self, at: tabs().count)
            }
        }
    }

    @objc func fitTabsToWindowImpl() {
        guard let tabView = contentView?.tabView else {
            return
        }
        let size = tabView.contentRect.size
        let count = tabView.numberOfTabViewItems
        for i in 0..<count {
            if let tab = tabView.tabViewItem(at: i).identifier as? PTYTab {
                DLog("fitTabToWindow calling setSize for content size of \(NSStringFromSize(size))")
                tab.setSize(size)
            }
        }
    }

    @objc func fitNonTmuxTabsToWindowImpl() {
        guard let tabView = contentView?.tabView else {
            return
        }
        RLog("fitNonTmuxTabsToWindow starting")
        let size = tabView.contentRect.size
        for tab in tabs() where !tab.isTmuxTab {
            DLog("fitTabToWindow calling setSize for content size of \(NSStringFromSize(size))")
            tab.setSize(size)
        }
        RLog("fitNonTmuxTabsToWindow returning")
    }

    @objc(newTabToTheRightImpl:)
    func newTabToTheRightImpl(_ sender: Any?) {
        guard let item = (sender as? AnyObject)?.representedObject as? NSTabViewItem,
              let tab = item.identifier as? PTYTab,
              let index = tabs().firstIndex(of: tab) else {
            return
        }
        (NSApplication.shared.delegate as? iTermApplicationDelegate)?.newTab(atIndex: NSNumber(value: index + 1))
    }

    @objc func indexForNewTabImpl() -> UInt {
        let tabCount = contentView?.tabView.numberOfTabViewItems ?? 0
        let current = currentTab()
        let currentIndex = current.map { Int(index(of: $0)) } ?? 0
        return UInt(TerminalWindowTabChromeCoordinator.indexForNewTab(
            openAtEndPreference: iTermPreferences.bool(forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar),
            hasCurrentTab: current != nil,
            tabCount: tabCount,
            currentTabIndex: currentIndex
        ))
    }

    @objc(saveTabAsWindowArrangementImpl:)
    func saveTabAsWindowArrangementImpl(_ sender: Any?) {
        let representedTab = ((sender as? AnyObject)?.representedObject as? NSTabViewItem)?.identifier as? PTYTab
        guard let tab = representedTab ?? currentTab() else {
            return
        }
        saveTabAsWindowArrangement(for: tab)
    }

    @objc(notifyViewsWindowDidMoveToScreenImpl:)
    func notifyViewsWindowDidMoveToScreenImpl(_ screen: NSScreen?) {
        contentView?.enumerateHierarchy { view in
            if let handler = view as? iTermViewScreenNotificationHandling {
                handler.enclosingWindowDidMove(to: screen)
            }
        }
    }

    @objc(newWindowWithBookmarkGuidImpl:)
    func newWindowWithBookmarkGuidImpl(_ guid: String) {
        if let bookmark = ProfileModel.sharedInstance()?.bookmark(withGuid: guid) {
            iTermSessionLauncher.launchBookmark(bookmark, in: nil, respectTabbingMode: false, completion: nil)
        }
    }

    @objc(newTabWithBookmarkGuidImpl:)
    func newTabWithBookmarkGuidImpl(_ guid: String) {
        if let bookmark = ProfileModel.sharedInstance()?.bookmark(withGuid: guid) {
            iTermSessionLauncher.launchBookmark(bookmark, in: self, respectTabbingMode: false, completion: nil)
        }
    }

    @objc(frameFittingWindowToTabsImplExcludingTmuxTabs:preservingHeight:sizeOfLargestTab:)
    func frameFittingWindowToTabsImpl(
        excludingTmuxTabs: Bool,
        preservingHeight: Bool,
        sizeOfLargestTab maxTabSize: NSSize
    ) -> NSRect {
        if togglingFullScreenFlag || NSEqualSizes(.zero, maxTabSize) {
            return NSRect(x: CGFloat.nan, y: CGFloat.nan, width: CGFloat.nan, height: CGFloat.nan)
        }
        let preferredHeight: NSNumber? = preservingHeight ? NSNumber(value: Double(window?.frame.size.height ?? 0)) : nil
        return frameFittingWindow(toTabSize: maxTabSize, preferredHeight: preferredHeight)
    }

    @objc func updateWindowNumberVisibilityImpl() {
        if let accessory = shortcutAccessoryViewController {
            accessory.view.isHidden = !iTermPreferences.bool(forKey: kPreferenceKeyShowWindowNumber)
        } else {
            setWindowTitle()
        }
        repositionWidgets()
    }

    // MARK: - Wave 36 Migrations

    @objc(registerWindowNotificationsImplWithToolbeltShouldHide:windowOcclusionDidChange:tabDragDidEnd:tabDragDidBegin:)
    func registerWindowNotificationsImpl(
        toolbeltShouldHide: String,
        windowOcclusionDidChange: String,
        tabDragDidEnd: String,
        tabDragDidBegin: String
    ) {
        let center = NotificationCenter.default
        let registrations: [(selector: String, name: Notification.Name)] = [
            ("updateWindowNumberVisibility:", .updateLabels),
            ("refreshTerminal:", .refreshTerminal),
            ("scrollerStyleDidChange:", Notification.Name("NSPreferredScrollerStyleDidChangeNotification")),
            ("tmuxFontDidChange:", Notification.Name("kPTYSessionTmuxFontDidChange")),
            ("reloadBookmarks", Notification.Name(kReloadAllProfiles)),
            ("hideToolbelt", Notification.Name(toolbeltShouldHide)),
            ("updateFullScreenTabBar:", Notification.Name(kShowFullscreenTabsSettingDidChange)),
            ("colorPresetsDidChange:", .rebuildColorPresetsMenu),
            ("keyBindingsDidChange:", .keyBindingsChanged),
            ("applicationDidBecomeActive:", NSApplication.didBecomeActiveNotification),
            ("applicationDidResignActive:", NSApplication.didResignActiveNotification),
            ("windowOcclusionDidChange:", Notification.Name(windowOcclusionDidChange)),
            ("draggingDidBeginOrEnd:", Notification.Name(tabDragDidEnd)),
            ("draggingDidBeginOrEnd:", Notification.Name(tabDragDidBegin))
        ]
        for entry in registrations {
            center.addObserver(self,
                               selector: NSSelectorFromString(entry.selector),
                               name: entry.name,
                               object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: NSSelectorFromString("activeSpaceDidChange:"),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        NamedMarksDidChangeNotification.subscribe(owner: self) { [weak self] notif in
            guard let self else { return }
            if notif.sessionGuid == nil || notif.sessionGuid == self.currentSession()?.guid {
                self.refreshNamedMarks()
            }
        }
    }

    @objc(draggingDidBeginOrEndImpl:beginNotificationName:)
    func draggingDidBeginOrEndImpl(_ notification: Notification, beginNotificationName: String) {
        // While a tab drag is in flight, force kPreferenceKeyHideTabBar to read as
        // NO so that single-tab windows show their tab bar and become real drop
        // targets (issue 12846). The setter posts kRefreshTerminalNotification on
        // a real change, so every window refits as if the user had toggled the
        // setting in Settings.
        let begin = (notification.name.rawValue == beginNotificationName)
        iTermPreferences.setHideTabBarSuppressedDuringDrag(begin)
        updateUseMetalInAllTabs()
    }

    @objc func fitFixedSizeTmuxWindowToTabsImpl() {
        // Make the window the right size for the tmux tabs. This prevents the
        // non-tmux tabs from causing a window resize, which could get us into
        // a resize loop. See issue 10249.
        fitWindowToTabsImpl(excludingTmuxTabs: false,
                            preservingHeight: false,
                            sizeOfLargestTab: sizeOfLargestTab(withExclusionRaw: 2))
        // Ensure the non-tmux tabs fit ok.
        fitNonTmuxTabsToWindow()
    }

    @objc(windowDidChangeScreenImpl:)
    func windowDidChangeScreenImpl(_ notification: Notification) {
        // See comments on -forceFrame:
        let frameString = NSStringFromRect(window?.frame ?? .zero)
        let forceFrameString = NSStringFromRect(forceFrameValue)
        let timeLeft = NSDate.it_timeSinceBoot() - forceFrameUntilValue
        let screenConfig = screenConfigurationAtTimeOfForceFrameDescription() ?? "(null)"
        RLog("windowDidChangeScreen frame=\(frameString) forceFrame=\(forceFrameString) time left in forceFrameUntil=\(timeLeft) screenConfig=\(screenConfig)")
        DLog("\(Thread.callStackSymbols)")
        notifyScreenAndMoveCoordinatorWindowDidChangeScreen()
        RLog("Returning from windowDidChangeScreen:.")
    }

    @MainActor
    @objc func preferredWindowFrameToPerfectlyFitCurrentSessionInInitialConfigurationImpl() -> NSSize {
        let session = currentSession()
        let textView = session?.textview
        let cellSize = NSSize(width: textView?.charWidth ?? 0, height: textView?.lineHeight ?? 0)
        let decorationSize = windowDecorationSize()
        let screenSize = screenFrame(forEdgeSpanningWindows: window?.screen).size
        return windowSizeHelper.preferredSize(cellSize: cellSize,
                                              decorationSize: decorationSize,
                                              profile: session?.profile,
                                              screenSize: screenSize)
    }

    @MainActor
    @objc func minWidthImpl() -> Float {
        let tabMinWidths = tabsImpl().map { $0.minSize().width }
        return TerminalWindowScreenAndMoveCoordinator.minimumWindowWidth(
            tabMinWidths: tabMinWidths,
            floor: 400
        )
    }

    @objc func tabBarShouldBeVisibleEvenWhenOnLoanImpl() -> Bool {
        return TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisibleEvenWhenOnLoan(
            togglingLionFullScreen: togglingLionFullScreenFlag,
            lionFullScreen: lionFullScreen(),
            contentViewTabBarShouldBeVisibleEvenWhenOnLoan: contentView?.tabBarShouldBeVisibleEvenWhenOnLoan ?? false
        )
    }

    @objc func tabBarShouldBeVisibleImpl() -> Bool {
        return TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisible(
            togglingLionFullScreen: togglingLionFullScreenFlag,
            lionFullScreen: lionFullScreen(),
            tabBarControlOnLoan: contentView?.tabBarControlOnLoan ?? false,
            contentViewTabBarShouldBeVisible: contentView?.tabBarShouldBeVisible ?? false
        )
    }

    @objc func scrollerStyleImpl() -> NSScroller.Style {
        return TerminalWindowBorderAndChromeCoordinator.scrollerStyle(
            anyFullScreen: anyFullScreen(),
            preferredStyle: NSScroller.preferredScrollerStyle
        )
    }

    @objc func rootTerminalViewSharedStatusBarViewControllerImpl() -> iTermStatusBarViewController? {
        if useSeparateStatusbarsPerPane() {
            return nil
        }
        return currentSession()?.statusBarViewController
    }

    @MainActor
    @objc func rootTerminalViewFullScreenTabBarAccessoryOverlapsContentImpl() -> Bool {
        return TerminalWindowBorderAndChromeCoordinator.fullScreenTabBarAccessoryOverlapsContent(
            styleMask: window?.styleMask ?? []
        )
    }

    @MainActor
    @objc func rootTerminalViewDidLayoutSubviewsImpl() {
        for session in allSessionsImpl() {
            session.view?.updateActivePaneBorder()
        }
    }

    @objc func shouldPlaceStatusBarOutsideTabviewImpl() -> Bool {
        return TerminalWindowBorderAndChromeCoordinator.shouldPlaceStatusBarOutsideTabview(
            useSeparateStatusbarsPerPane: useSeparateStatusbarsPerPane(),
            hasCurrentSessionStatusBar: currentSession()?.statusBarViewController != nil
        )
    }

    @objc func shouldCompensateForDisappearingTabBarAccessoryImpl() -> Bool {
        return TerminalWindowBorderAndChromeCoordinator.shouldCompensateForDisappearingTabBarAccessory(
            tabBarShouldBeAccessory: tabBarShouldBeAccessory(),
            tabBarControlOnLoan: contentView?.tabBarControlOnLoan ?? false
        )
    }

    @objc(copySettingsFromImpl:)
    func copySettingsFromImpl(_ other: PseudoTerminal?) {
        if let other, other.inInstantReplay() {
            other.closeInstantReplayCoordinator()
            showHideInstantReplay()
        }
    }
}

@objc enum TerminalWindowBroadcastCommand: UInt {
    case clear
    case reset
}
