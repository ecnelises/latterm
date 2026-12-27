//
//  TerminalWindowTabChromeCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 3) to isolate proxy icon updates,
//  tab object count coalescing, fullscreen tab bar flash/backing policy,
//  document-edited state, tab chrome delegate handlers, and find actions.
//

import AppKit

@MainActor
@objc final class TerminalWindowTabChromeCoordinator: NSObject {
    private weak var terminal: PseudoTerminal?

    private let proxyIconOrderEnforcer = iTermOrderEnforcer()

    // When restoring an arrangement with lots of tabs, updating object counts is
    // slow because it adds and removes tracking rects for each tab.
    private var needsUpdateTabObjectCounts = false

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    @objc func invalidate() {
        needsUpdateTabObjectCounts = false
    }

    // MARK: - Pure Policy Helpers

    static func proxyIconShouldBeVisible(
        tabStyle: iTermPreferencesTabStyle,
        windowType: iTermWindowType
    ) -> Bool {
        switch tabStyle {
        case .TAB_STYLE_MINIMAL:
            return false
        case .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_COMPACT,
             .TAB_STYLE_LIGHT,
             .TAB_STYLE_LIGHT_HIGH_CONTRAST,
             .TAB_STYLE_DARK,
             .TAB_STYLE_DARK_HIGH_CONTRAST:
            break
        @unknown default:
            break
        }

        switch windowType {
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return false
        case .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_MAXIMIZED:
            return true
        @unknown default:
            return true
        }
    }

    static func isEligibleForFullScreenTabBarFlash(
        anyFullScreen: Bool,
        exitingLionFullscreen: Bool,
        showFullscreenTabBar: Bool,
        findingCursor: Bool
    ) -> Bool {
        anyFullScreen && !exitingLionFullscreen && !showFullscreenTabBar && !findingCursor
    }

    static func shouldHideTabBarBacking(
        tabStyle: iTermPreferencesTabStyle,
        tabPosition: PSMTabPosition,
        anyFullScreen: Bool,
        tabBarShouldBeVisible: Bool,
        tabBarControlOnLoan: Bool
    ) -> Bool {
        if tabStyle != .TAB_STYLE_MINIMAL {
            return true
        }
        if tabPosition == .topTab &&
            anyFullScreen &&
            !tabBarShouldBeVisible &&
            !tabBarControlOnLoan {
            return true
        }
        return false
    }

    static func shouldMarkDocumentEdited(
        disabledBySetting: Bool,
        sessionStates: [(commandType: String?, hasNontrivialJob: Bool)]
    ) -> Bool {
        if disabledBySetting {
            return false
        }
        return sessionStates.contains { state in
            if state.commandType == kProfilePreferenceCommandTypeCustomValue ||
                state.commandType == kProfilePreferenceCommandTypeSSHValue {
                return false
            }
            return state.hasNontrivialJob
        }
    }

    static func expectedTabSize(
        tabViewSize: NSSize,
        compensateForDisappearingAccessory: Bool,
        tabBarHeight: CGFloat
    ) -> NSSize {
        var size = tabViewSize
        if compensateForDisappearingAccessory {
            size.height += tabBarHeight
        }
        return size
    }

    // MARK: - Proxy Icon

    @objc func proxyIconIsAllowed() -> Bool {
        iTermPreferences.bool(forKey: kPreferenceKeyEnableProxyIcon)
    }

    @objc func proxyIconShouldBeVisible() -> Bool {
        guard let terminal else {
            return false
        }
        let rawStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        let style = iTermPreferencesTabStyle(rawValue: rawStyle) ?? .TAB_STYLE_AUTOMATIC
        return Self.proxyIconShouldBeVisible(tabStyle: style, windowType: terminal.windowType())
    }

    @objc func updateProxyIcon() {
        guard let terminal else {
            return
        }
        if !proxyIconIsAllowed() {
            terminal.window?.representedURL = nil
            terminal.contentView?.updateProxyIcon()
            return
        }
        if let preferred = terminal.currentSession()?.preferredProxyIcon {
            terminal.window?.representedURL = preferred
            updateProxyIconVisibility()
            return
        }
        guard let session = terminal.currentSession() else {
            return
        }
        let token = proxyIconOrderEnforcer.newToken()
        session.asyncGetCurrentLocation { [weak self, weak terminal, weak session] url in
            guard let self, let terminal, let session else {
                return
            }
            if terminal.currentSession() !== session {
                return
            }
            if !token.commit() {
                return
            }
            terminal.window?.representedURL = url
            self.updateProxyIconVisibility()
        }
    }

    @objc func updateProxyIconVisibility() {
        guard let terminal else {
            return
        }
        let hideProxy = proxyIconIsAllowed() && !proxyIconShouldBeVisible()
        terminal.window?.standardWindowButton(.documentIconButton)?.isHidden = hideProxy
        terminal.contentView?.updateProxyIcon()
    }

    // MARK: - Tab Object Counts

    @objc(setNeedsUpdateTabObjectCounts:)
    func setNeedsUpdateTabObjectCounts(_ needsUpdate: Bool) {
        if needsUpdateTabObjectCounts == needsUpdate {
            return
        }
        if !needsUpdate {
            needsUpdateTabObjectCounts = false
            return
        }
        needsUpdateTabObjectCounts = true
        DispatchQueue.main.async { [weak self] in
            self?.updateTabObjectCounts()
        }
    }

    @objc func updateTabObjectCounts() {
        guard needsUpdateTabObjectCounts, let terminal else {
            return
        }
        setNeedsUpdateTabObjectCounts(false)
        let tabs = terminal.tabs() ?? []
        for (index, tab) in tabs.enumerated() {
            tab.setObjectCount(Int32(index + 1))
            terminal.contentView?.tabBarControl?.setIsProcessing(tab.isProcessing(), forTabWithIdentifier: tab)
        }
    }

    // MARK: - Tab Bar Flash & Backing

    @objc func eligibleForFullScreenTabBarToFlash() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: terminal.anyFullScreen(),
            exitingLionFullscreen: terminal.isExitingLionFullscreen,
            showFullscreenTabBar: iTermPreferences.bool(forKey: kPreferenceKeyShowFullscreenTabBar),
            findingCursor: terminal.currentSession()?.textview?.isFindingCursor ?? false
        )
    }

    @objc func tabBarShouldFlashAutomatically() -> Bool {
        iTermPreferences.bool(forKey: kPreferenceKeyFlashTabBarInFullscreen) &&
            eligibleForFullScreenTabBarToFlash()
    }

    @objc func tabBarWillBeginFlash() {
        guard let terminal else {
            return
        }
        terminal.contentView?.tabBarControl?.setAlphaValue(0, animated: false)
        terminal.contentView?.tabBarControl?.isHidden = false
        terminal.repositionWidgets()
        terminal.updateUseMetalInAllTabs()
    }

    @objc func tabBarDidFinishFlash() {
        guard let terminal else {
            return
        }
        terminal.contentView?.tabBarControl?.setAlphaValue(1, animated: false)
        terminal.contentView?.tabBarControl?.isHidden = true
        terminal.repositionWidgets()
        terminal.updateUseMetalInAllTabs()
    }

    @objc func tabBarShouldHideBacking() -> Bool {
        guard let terminal else {
            return true
        }
        let rawStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        let style = iTermPreferencesTabStyle(rawValue: rawStyle) ?? .TAB_STYLE_AUTOMATIC
        let rawPos = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        let position = PSMTabPosition(rawValue: rawPos) ?? .topTab
        return Self.shouldHideTabBarBacking(
            tabStyle: style,
            tabPosition: position,
            anyFullScreen: terminal.anyFullScreen(),
            tabBarShouldBeVisible: terminal.tabBarShouldBeVisible(),
            tabBarControlOnLoan: terminal.contentView?.tabBarControlOnLoan ?? false
        )
    }

    // MARK: - Tab Chrome Delegate Methods

    @objc(tabRemoveTab:)
    func tabRemoveTab(_ tab: PTYTab) {
        guard let terminal,
              let tabView = terminal.contentView?.tabView else {
            return
        }
        if tabView.numberOfTabViewItems <= 1 && terminal.windowInitialized {
            terminal.window?.close()
        } else {
            if let item = tab.tabViewItem {
                tabView.removeTabViewItem(item)
            }
            terminal.lazyFitWindowToTabs()
        }
    }

    @objc(tabSessionDidChangeBackgroundColor:)
    func tabSessionDidChangeBackgroundColor(_ tab: PTYTab) {
        guard let terminal else {
            return
        }
        let rawStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        if iTermPreferencesTabStyle(rawValue: rawStyle) == .TAB_STYLE_MINIMAL {
            terminal.contentView?.needsDisplay = true
            terminal.contentView?.tabBarControl?.backgroundColorWillChange()
            terminal.updateTabColors()
        }
        terminal.updateToolbeltAppearance()
        if let ptyWindow = terminal.ptyWindow() {
            terminal.update(forTransparency: ptyWindow)
        }
    }

    @objc(tab:didChangeToState:)
    func tab(_ tab: PTYTab, didChangeToState newState: PTYTabState) {
        guard let terminal, terminal.numberOfTabs() == 1 else {
            return
        }
        terminal.setWindowTitle()
    }

    @objc(tabCanUseMetal:reason:)
    func tabCanUseMetal(
        _ tab: PTYTab,
        reason: UnsafeMutablePointer<iTermMetalUnavailableReason>?
    ) -> Bool {
        if terminal?.contentView?.tabBarControl?.flashing == true {
            reason?.pointee = .tabBarTemporarilyVisible
            return false
        }
        return true
    }

    @objc func updateContentViewExpectsMetal() {
        guard let terminal else {
            return
        }
        let panes = terminal.currentTab().map { MetalPanes(tab: $0) }
        terminal.contentView?.useMetal = panes?.allVisible { session in
            guard let metalView = session.view?.metalView else { return false }
            return !metalView.isHidden && metalView.alphaValue == 1
        } ?? false
    }

    @objc(tabDidSetWindowTitle:to:)
    func tabDidSetWindowTitle(_ tab: PTYTab, to title: String) {
        guard let terminal,
              !iTermPreferences.bool(forKey: kPreferenceKeySeparateWindowTitlePerTab) else {
            return
        }
        for session in terminal.allSessions() ?? [] {
            session.windowTitle = title
        }
    }

    @objc func updateDocumentEdited() {
        guard let terminal else {
            return
        }
        let sessions = terminal.currentTab()?.sessions() ?? []
        let states = sessions.map { session in
            (
                commandType: session.profile.flatMap {
                    iTermProfilePreferences.string(forKey: KEY_CUSTOM_COMMAND, inProfile: $0)
                },
                hasNontrivialJob: session.hasNontrivialJob
            )
        }
        terminal.window?.isDocumentEdited = Self.shouldMarkDocumentEdited(
            disabledBySetting: iTermAdvancedSettingsModel.disableDocumentedEditedIndicator(),
            sessionStates: states
        )
    }

    @objc func tabExpectedSize() -> NSSize {
        guard let terminal,
              let contentView = terminal.contentView else {
            return .zero
        }
        return Self.expectedTabSize(
            tabViewSize: contentView.tabView.frame.size,
            compensateForDisappearingAccessory: terminal.shouldCompensateForDisappearingTabBarAccessory,
            tabBarHeight: contentView.tabBarControl?.frame.size.height ?? 0
        )
    }

    // MARK: - Find Actions

    @objc func findPrevious() {
        guard let session = terminal?.currentSession() else {
            return
        }
        if iTermAdvancedSettingsModel.swapFindNextPrevious() {
            session.searchNext()
        } else {
            session.searchPrevious()
        }
    }

    @objc func findNext() {
        guard let session = terminal?.currentSession() else {
            return
        }
        if iTermAdvancedSettingsModel.swapFindNextPrevious() {
            session.searchPrevious()
        } else {
            session.searchNext()
        }
    }

    @objc func jumpToSelection() {
        if let textView = terminal?.currentSession()?.textview {
            textView.scrollToSelection()
        } else {
            NSSound.beep()
        }
    }
}

extension TerminalWindowTabChromeCoordinator {
    /// Keep a single snapshot while checking eligibility, preparing contexts and
    /// switching renderers. Parked panes must stay off even if the tab is on.
    @MainActor
    struct MetalPanes {
        private let sessions: [PTYSession]
        private let zoomed: PTYSession?
        private let visible: [PTYSession]

        init(tab: PTYTab) {
            self.init(sessions: tab.sessions() ?? [], maximized: tab.isMaximized, active: tab.activeSession)
        }

        init(sessions: [PTYSession], maximized: Bool, active: PTYSession?) {
            self.sessions = sessions
            zoomed = maximized ? active : nil
            if maximized {
                visible = active.flatMap { pane in sessions.contains { $0 === pane } ? [pane] : nil } ?? []
            } else {
                visible = sessions
            }
        }

        func allVisible(_ check: (PTYSession) -> Bool) -> Bool {
            !visible.isEmpty && visible.allSatisfy(check)
        }

        func availability(foreground: Bool, resizing: Bool, power: @autoclosure () -> Bool,
                          disableWhenIdle: @autoclosure () -> Bool, bouncing: Bool,
                          swiping: @autoclosure () -> Bool,
                          windowAllows: (inout iTermMetalUnavailableReason) -> Bool) -> iTermMetalUnavailableReason {
            guard foreground else { return .tabInactive }
            guard !resizing else { return .windowResizing }
            guard power() else { return .disconnectedFromPower }
            var reason = iTermMetalUnavailableReason.sessionInitializing
            guard allVisible({ $0.metalAllowed(&reason) }) else {
                return reason == .none ? .sessionInitializing : reason
            }
            if disableWhenIdle() && allVisible({ $0.idleForMetal }) { return .idle }
            reason = .initializing
            guard windowAllows(&reason) else { return reason == .none ? .initializing : reason }
            guard !bouncing else { return .screensChanging }
            guard !swiping() else { return .swipingBetweenTabs }
            guard allVisible({ $0.willEnableMetal() }) else { return .contextAllocationFailure }
            return .none
        }

        func apply(enabled: Bool) {
            for session in sessions {
                session.useMetal = enabled && (zoomed == nil || session === zoomed)
            }
        }
    }

    @objc(updateMetalForTab:foreground:resizing:bouncing:reason:)
    static func updateMetal(for tab: PTYTab, foreground: Bool, resizing: Bool, bouncing: Bool,
                            reason: UnsafeMutablePointer<iTermMetalUnavailableReason>) -> Bool {
        let panes = MetalPanes(tab: tab)
        let result = panes.availability(foreground: foreground, resizing: resizing,
                                        power: iTermPowerManager.sharedInstance()?.metalAllowed == true,
                                        disableWhenIdle: iTermAdvancedSettingsModel.disableMetalWhenIdle(),
                                        bouncing: bouncing, swiping: tab.delegate?.tabIsSwiping() == true) {
            tab.delegate?.tabCanUseMetal(tab, reason: &$0) == true
        }
        reason.pointee = result
        let enabled = result == .none
        panes.apply(enabled: enabled)
        return enabled
    }
}

// MARK: - Close Confirmation

@MainActor
extension TerminalWindowTabChromeCoordinator {
    static func closeConfirmationMessage(jobNames: [String], identifier: String) -> String {
        let sortedNames = ((jobNames as NSArray).countedInstancesStrings() as? [String]) ?? []
        if sortedNames.count == 1 {
            return "\(identifier) is running \(sortedNames[0])."
        } else if sortedNames.count > 1 && sortedNames.count <= 10 {
            let joined = (sortedNames as NSArray).componentsJoinedWithOxfordComma() ?? ""
            return "\(identifier) is running the following jobs: \(joined)."
        } else if sortedNames.count > 10 {
            let shown = Array(sortedNames.prefix(10))
            let joined = (shown as NSArray).componentsJoinedWithOxfordComma() ?? ""
            let overflow = sortedNames.count - 10
            let noun = overflow == 1 ? "other" : "others"
            return "\(identifier) is running the following jobs: \(joined), plus \(overflow) \(noun)."
        } else {
            return "\(identifier) will be closed."
        }
    }

    static func runningJobNames(from sessions: [PTYSession]) -> [String] {
        var names: [String] = []
        for session in sessions where !session.exited {
            for tuple in session.childJobNameTuples {
                if tuple.firstObject == "login" {
                    continue
                }
                if let job = tuple.secondObject {
                    names.append((job as NSString).lastPathComponent)
                }
            }
        }
        return names
    }

    static func tabCloseConfirmationIdentifier(
        isPinned: Bool,
        runningSessionCount: Int,
        totalSessionCount: Int,
        hasPromptReason: Bool,
        confirmClosingMultipleTabs: Bool,
        anySessionLocked: Bool,
        suppressConfirmation: Bool
    ) -> String? {
        let mustAsk = isPinned ||
            (runningSessionCount > 0 && hasPromptReason) ||
            (runningSessionCount > 1 && confirmClosingMultipleTabs)
        guard mustAsk && !suppressConfirmation else {
            return nil
        }
        let pinnedPrefix = isPinned ? "pinned " : ""
        let singular = (runningSessionCount > 0) ? (runningSessionCount == 1) : (totalSessionCount <= 1)
        if singular {
            return anySessionLocked
                ? "This \(pinnedPrefix)tab (with a locked session)"
                : "This \(pinnedPrefix)tab"
        } else {
            return anySessionLocked
                ? "This \(pinnedPrefix)multi-pane tab (with locked sessions)"
                : "This \(pinnedPrefix)multi-pane tab"
        }
    }

    @objc(closeConfirmationMessageForSessions:identifier:)
    static func closeConfirmationMessage(for sessions: [PTYSession], identifier: String) -> String {
        closeConfirmationMessage(jobNames: runningJobNames(from: sessions), identifier: identifier)
    }

    @objc(tabCloseConfirmationIdentifierForTab:suppressConfirmation:)
    static func tabCloseConfirmationIdentifier(for tab: PTYTab, suppressConfirmation: Bool) -> String? {
        let sessions = tab.sessions() ?? []
        let runningSessionCount = sessions.filter { !$0.exited }.count
        let hasPromptReason = runningSessionCount > 0 ? tab.promptOnCloseReason.hasReason : false
        let confirmClosingMultipleTabs = iTermPreferences.bool(forKey: kPreferenceKeyConfirmClosingMultipleTabs)
        let anySessionLocked = sessions.contains { $0.locked }
        return tabCloseConfirmationIdentifier(
            isPinned: tab.isPinned,
            runningSessionCount: runningSessionCount,
            totalSessionCount: sessions.count,
            hasPromptReason: hasPromptReason,
            confirmClosingMultipleTabs: confirmClosingMultipleTabs,
            anySessionLocked: anySessionLocked,
            suppressConfirmation: suppressConfirmation
        )
    }
}

// MARK: - Tab Reordering

@MainActor
extension TerminalWindowTabChromeCoordinator {
    static func destinationIndexForMoveTab(
        selectedIndex: Int,
        requestedDestinationIndex: Int,
        tabsPinned: [Bool]
    ) -> Int? {
        guard !tabsPinned.isEmpty, selectedIndex >= 0, selectedIndex < tabsPinned.count else {
            return nil
        }
        var destination = requestedDestinationIndex
        if destination < 0 {
            destination = tabsPinned.count - 1
        }
        guard destination < tabsPinned.count else {
            return nil
        }
        if selectedIndex == destination {
            return nil
        }
        let lastPinnedIndex = tabsPinned.lastIndex(of: true) ?? -1
        if tabsPinned[selectedIndex] {
            if destination > lastPinnedIndex {
                destination = lastPinnedIndex
            }
        } else {
            if destination <= lastPinnedIndex {
                destination = lastPinnedIndex + 1
            }
        }
        if selectedIndex == destination || destination < 0 || destination >= tabsPinned.count {
            return nil
        }
        return destination
    }

    @objc(destinationIndexForMoveTabAtIndex:toIndex:tabs:)
    static func destinationIndexForMoveTab(
        selectedIndex: Int,
        requestedDestinationIndex: Int,
        tabs: [PTYTab]
    ) -> Int {
        destinationIndexForMoveTab(
            selectedIndex: selectedIndex,
            requestedDestinationIndex: requestedDestinationIndex,
            tabsPinned: tabs.map { $0.isPinned }
        ) ?? NSNotFound
    }

    @objc(moveTabRightDestinationIndexForSelectedIndex:tabs:)
    static func moveTabRightDestinationIndex(
        selectedIndex: Int,
        tabs: [PTYTab]
    ) -> Int {
        guard !tabs.isEmpty, selectedIndex >= 0, selectedIndex < tabs.count else {
            return NSNotFound
        }
        return destinationIndexForMoveTab(
            selectedIndex: selectedIndex,
            requestedDestinationIndex: (selectedIndex + 1) % tabs.count,
            tabs: tabs
        )
    }

    // MARK: - Titlebar Accessory Policy (Wave 15)

    enum TitlebarAccessoryAction: Equatable {
        case ignoreUntitled
        case attachAccessory(frame: NSRect, fullScreenMinHeight: CGFloat)
        case returnLoanedTabBar
        case noChange
    }

    static func titlebarAccessoryAction(
        isTitled: Bool,
        tabBarShouldBeAccessory: Bool,
        tabBarControlOnLoan: Bool,
        windowWidth: CGFloat,
        desiredTabBarHeight: CGFloat,
        shouldShowPermanentFullScreenTabBar: Bool
    ) -> TitlebarAccessoryAction {
        guard isTitled else {
            return .ignoreUntitled
        }
        if tabBarShouldBeAccessory {
            let frame = NSRect(x: 0, y: 0, width: windowWidth, height: desiredTabBarHeight)
            let minHeight = shouldShowPermanentFullScreenTabBar ? desiredTabBarHeight : 0
            return .attachAccessory(frame: frame, fullScreenMinHeight: minHeight)
        }
        if tabBarControlOnLoan {
            return .returnLoanedTabBar
        }
        return .noChange
    }

    @objc(titlebarAccessoryPlanForIsTitled:tabBarShouldBeAccessory:tabBarControlOnLoan:windowWidth:desiredTabBarHeight:shouldShowPermanentFullScreenTabBar:)
    static func titlebarAccessoryPlan(
        isTitled: Bool,
        tabBarShouldBeAccessory: Bool,
        tabBarControlOnLoan: Bool,
        windowWidth: CGFloat,
        desiredTabBarHeight: CGFloat,
        shouldShowPermanentFullScreenTabBar: Bool
    ) -> TerminalWindowTitlebarAccessoryPlan {
        let action = titlebarAccessoryAction(
            isTitled: isTitled,
            tabBarShouldBeAccessory: tabBarShouldBeAccessory,
            tabBarControlOnLoan: tabBarControlOnLoan,
            windowWidth: windowWidth,
            desiredTabBarHeight: desiredTabBarHeight,
            shouldShowPermanentFullScreenTabBar: shouldShowPermanentFullScreenTabBar
        )
        switch action {
        case .ignoreUntitled:
            return TerminalWindowTitlebarAccessoryPlan(kind: .ignoreUntitled, frame: .zero, fullScreenMinHeight: 0)
        case .attachAccessory(let frame, let minHeight):
            return TerminalWindowTitlebarAccessoryPlan(kind: .attachAccessory, frame: frame, fullScreenMinHeight: minHeight)
        case .returnLoanedTabBar:
            return TerminalWindowTitlebarAccessoryPlan(kind: .returnLoanedTabBar, frame: .zero, fullScreenMinHeight: 0)
        case .noChange:
            return TerminalWindowTitlebarAccessoryPlan(kind: .noChange, frame: .zero, fullScreenMinHeight: 0)
        }
    }

    // MARK: - Wave 19: Tab Dragging Moves Window

    static func droppingTabOutsideWindowMovesWindow(
        numberOfTabs: Int,
        tabStyle: iTermPreferencesTabStyle,
        stretchTabsToFillBar: Bool,
        tabPosition: PSMTabPosition
    ) -> Bool {
        guard numberOfTabs == 1 else {
            return false
        }
        switch tabStyle {
        case .TAB_STYLE_MINIMAL, .TAB_STYLE_COMPACT:
            break
        case .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_LIGHT,
             .TAB_STYLE_LIGHT_HIGH_CONTRAST,
             .TAB_STYLE_DARK,
             .TAB_STYLE_DARK_HIGH_CONTRAST:
            return false
        @unknown default:
            return false
        }
        guard stretchTabsToFillBar else {
            return false
        }
        switch tabPosition {
        case .leftTab, .rightTab:
            return false
        case .bottomTab, .topTab:
            return true
        @unknown default:
            return false
        }
    }

    @objc func droppingTabOutsideWindowMovesWindow() -> Bool {
        guard let terminal else {
            return false
        }
        let rawStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        let style = iTermPreferencesTabStyle(rawValue: rawStyle) ?? .TAB_STYLE_AUTOMATIC
        let rawPos = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        let position = PSMTabPosition(rawValue: rawPos) ?? .topTab
        return Self.droppingTabOutsideWindowMovesWindow(
            numberOfTabs: Int(terminal.numberOfTabs()),
            tabStyle: style,
            stretchTabsToFillBar: iTermPreferences.bool(forKey: kPreferenceKeyStretchTabsToFillBar),
            tabPosition: position
        )
    }
}

@objc enum TerminalWindowTitlebarAccessoryActionKind: Int {
    case ignoreUntitled
    case attachAccessory
    case returnLoanedTabBar
    case noChange
}

@objc final class TerminalWindowTitlebarAccessoryPlan: NSObject {
    @objc let kind: TerminalWindowTitlebarAccessoryActionKind
    @objc let frame: NSRect
    @objc let fullScreenMinHeight: CGFloat

    init(kind: TerminalWindowTitlebarAccessoryActionKind, frame: NSRect, fullScreenMinHeight: CGFloat) {
        self.kind = kind
        self.frame = frame
        self.fullScreenMinHeight = fullScreenMinHeight
        super.init()
    }
}

// MARK: - Wave 22: Tab Selection, Count Changes, Dragging & Lifecycle

@MainActor
extension TerminalWindowTabChromeCoordinator {
    static func prefersLightContentViewColor(backgroundBrightnesses: [CGFloat]) -> Bool {
        var darkCount = 0
        var lightCount = 0
        for brightness in backgroundBrightnesses {
            if brightness < 0.5 {
                darkCount += 1
            } else {
                lightCount += 1
            }
        }
        return lightCount > darkCount
    }

    enum TabDropDecision: Equatable {
        case moveSourceWindow
        case allow
        case deny
    }

    static func tabDropDecision(
        hasDestinationTabView: Bool,
        isInSameTabView: Bool,
        destinationTabCount: Int,
        droppingOutsideMovesWindow: Bool,
        canMoveSourceWindow: Bool,
        allowDragIntoNewWindow: Bool
    ) -> TabDropDecision {
        if !hasDestinationTabView {
            if canMoveSourceWindow && droppingOutsideMovesWindow {
                return .moveSourceWindow
            }
            return allowDragIntoNewWindow ? .allow : .deny
        }
        if isInSameTabView {
            return destinationTabCount > 1 ? .allow : .deny
        }
        return .allow
    }

    struct TabBarVisibilityChange: Equatable {
        let willShowTabBar: Bool
        let willHideTabBar: Bool
        let shouldRefitForTabBarChange: Bool
    }

    static func tabBarVisibilityChange(
        hideTabBarPref: Bool,
        tabCount: Int,
        tabBarEffectivelyHidden: Bool
    ) -> TabBarVisibilityChange {
        let willShow = hideTabBarPref && tabCount > 1 && tabBarEffectivelyHidden
        let willHide = hideTabBarPref && tabCount == 1 && !tabBarEffectivelyHidden
        return TabBarVisibilityChange(
            willShowTabBar: willShow,
            willHideTabBar: willHide,
            shouldRefitForTabBarChange: (tabCount == 1) || willShow
        )
    }

    static func shouldShowPaneTitleAfterTabDrag(
        perPaneTitleBarEnabled: Bool,
        showEvenIfOnePane: Bool,
        tabIsMaximized: Bool,
        sessionCount: Int,
        statusBarsOnTop: Bool,
        perPaneStatusBars: Bool,
        sessionHasStatusBar: Bool
    ) -> Bool {
        let forcePerPaneTitleBar = perPaneTitleBarEnabled && showEvenIfOnePane
        let showTitleBar = forcePerPaneTitleBar || (perPaneTitleBarEnabled && (tabIsMaximized || sessionCount > 1))
        let showTopStatusBar = statusBarsOnTop && perPaneStatusBars && sessionHasStatusBar
        return showTitleBar || showTopStatusBar
    }

    static func shouldOpenToolbeltForFirstTab(
        tabCount: Int,
        previousTabCount: Int,
        profileOpensToolbelt: Bool,
        alreadyShowingToolbelt: Bool
    ) -> Bool {
        tabCount == 1 && previousTabCount == 0 && profileOpensToolbelt && !alreadyShowingToolbelt
    }

    static func draggedWindowTopLeftPoint(
        dropPoint: NSPoint,
        tabPosition: PSMTabPosition,
        windowType: iTermWindowType,
        titleBarHeight: CGFloat,
        tabBarHeight: CGFloat,
        hideTabBar: Bool
    ) -> NSPoint? {
        switch tabPosition {
        case .topTab:
            switch windowType {
            case .WINDOW_TYPE_COMPACT,
                 .WINDOW_TYPE_ACCESSORY,
                 .WINDOW_TYPE_NORMAL:
                var y = dropPoint.y + titleBarHeight
                if hideTabBar {
                    y -= tabBarHeight
                }
                return NSPoint(x: dropPoint.x, y: y)
            case .WINDOW_TYPE_NO_TITLE_BAR:
                var y = dropPoint.y
                if hideTabBar {
                    y -= tabBarHeight
                }
                return NSPoint(x: dropPoint.x, y: y)
            case .WINDOW_TYPE_MAXIMIZED,
                 .WINDOW_TYPE_COMPACT_MAXIMIZED,
                 .WINDOW_TYPE_TOP_PERCENTAGE,
                 .WINDOW_TYPE_LEFT_PERCENTAGE,
                 .WINDOW_TYPE_RIGHT_PERCENTAGE,
                 .WINDOW_TYPE_BOTTOM_PERCENTAGE,
                 .WINDOW_TYPE_CENTERED,
                 .WINDOW_TYPE_TOP_CELLS,
                 .WINDOW_TYPE_LEFT_CELLS,
                 .WINDOW_TYPE_RIGHT_CELLS,
                 .WINDOW_TYPE_BOTTOM_CELLS,
                 .WINDOW_TYPE_LION_FULL_SCREEN,
                 .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                return nil
            @unknown default:
                return nil
            }
        case .bottomTab:
            switch windowType {
            case .WINDOW_TYPE_NORMAL,
                 .WINDOW_TYPE_ACCESSORY,
                 .WINDOW_TYPE_COMPACT,
                 .WINDOW_TYPE_NO_TITLE_BAR:
                if !hideTabBar {
                    return NSPoint(x: dropPoint.x, y: dropPoint.y - tabBarHeight)
                }
                return nil
            case .WINDOW_TYPE_MAXIMIZED,
                 .WINDOW_TYPE_COMPACT_MAXIMIZED,
                 .WINDOW_TYPE_TOP_PERCENTAGE,
                 .WINDOW_TYPE_LEFT_PERCENTAGE,
                 .WINDOW_TYPE_RIGHT_PERCENTAGE,
                 .WINDOW_TYPE_BOTTOM_PERCENTAGE,
                 .WINDOW_TYPE_CENTERED,
                 .WINDOW_TYPE_TOP_CELLS,
                 .WINDOW_TYPE_LEFT_CELLS,
                 .WINDOW_TYPE_RIGHT_CELLS,
                 .WINDOW_TYPE_BOTTOM_CELLS,
                 .WINDOW_TYPE_LION_FULL_SCREEN,
                 .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                return nil
            @unknown default:
                return nil
            }
        case .leftTab, .rightTab:
            switch windowType {
            case .WINDOW_TYPE_COMPACT,
                 .WINDOW_TYPE_NO_TITLE_BAR:
                return dropPoint
            case .WINDOW_TYPE_ACCESSORY,
                 .WINDOW_TYPE_NORMAL:
                return NSPoint(x: dropPoint.x, y: dropPoint.y + titleBarHeight)
            case .WINDOW_TYPE_MAXIMIZED,
                 .WINDOW_TYPE_COMPACT_MAXIMIZED,
                 .WINDOW_TYPE_TOP_PERCENTAGE,
                 .WINDOW_TYPE_LEFT_PERCENTAGE,
                 .WINDOW_TYPE_RIGHT_PERCENTAGE,
                 .WINDOW_TYPE_BOTTOM_PERCENTAGE,
                 .WINDOW_TYPE_CENTERED,
                 .WINDOW_TYPE_TOP_CELLS,
                 .WINDOW_TYPE_LEFT_CELLS,
                 .WINDOW_TYPE_RIGHT_CELLS,
                 .WINDOW_TYPE_BOTTOM_CELLS,
                 .WINDOW_TYPE_LION_FULL_SCREEN,
                 .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
                return nil
            @unknown default:
                return nil
            }
        @unknown default:
            return nil
        }
    }

    static func clampedTabInsertIndex(_ requestedIndex: Int, existingCount: Int) -> Int {
        max(0, min(existingCount, requestedIndex))
    }

    static func shouldSelectInsertedTab(
        automaticallySelectNewTabs: Bool,
        newTabCount: Int,
        openInBackground: Bool
    ) -> Bool {
        var select = automaticallySelectNewTabs || newTabCount == 1
        if openInBackground && newTabCount > 1 {
            select = false
        }
        return select
    }

    enum InsertedTabWindowPresentation: Equatable {
        case none
        case showHiddenHotKeyWindow
        case orderBehindKeyWindow
        case orderFrontWithoutFocus
        case makeKeyAndOrderFront
    }

    static func insertedTabWindowPresentation(
        windowInitialized: Bool,
        fullScreen: Bool,
        restoringWindow: Bool,
        isHiddenHotKeyWindow: Bool,
        openInBackground: Bool,
        hasOtherKeyWindow: Bool,
        automaticallyOrderFrontNewTabs: Bool,
        newTabCount: Int
    ) -> InsertedTabWindowPresentation {
        guard windowInitialized && !fullScreen && !restoringWindow else {
            return .none
        }
        if isHiddenHotKeyWindow {
            return .showHiddenHotKeyWindow
        }
        if openInBackground {
            return hasOtherKeyWindow ? .orderBehindKeyWindow : .orderFrontWithoutFocus
        }
        if automaticallyOrderFrontNewTabs || newTabCount == 1 {
            return .makeKeyAndOrderFront
        }
        return .none
    }

    static func shouldMakeCurrentTerminalOnInsert(
        suppressMakeCurrentTerminalNone: Bool,
        openInBackground: Bool,
        automaticallyOrderFrontNewTabs: Bool,
        newTabCount: Int
    ) -> Bool {
        suppressMakeCurrentTerminalNone && !openInBackground && (automaticallyOrderFrontNewTabs || newTabCount == 1)
    }

    static func predecessorUniqueIDs(forTabAt index: Int?, allTabUniqueIDs: [Int32]) -> [NSNumber] {
        guard let index, index > 0 else {
            return []
        }
        return allTabUniqueIDs.prefix(index).map { NSNumber(value: $0) }
    }

    static func shouldCloseWindowAfterRemovingTab(
        tabCountBeforeRemoval: Int,
        windowInitialized: Bool
    ) -> Bool {
        tabCountBeforeRemoval <= 1 && windowInitialized
    }

    @objc(tabView:didSelectTabViewItem:)
    func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem) {
        guard let terminal else {
            return
        }
        RLog("Did select tab view \(tabViewItem)")
        terminal.contentView?.tabBarControl?.flashing = true

        let tab = tabViewItem.identifier as? PTYTab
        let tabSessions = tab?.sessions() ?? []
        let windowIsKey = terminal.window?.isKeyWindow ?? false
        for aSession in tabSessions {
            RLog("Clear new-output flag in \(aSession)")
            aSession.newOutput = false

            // Background tabs' timers run infrequently so make sure the display is
            // up to date to avoid a jump when it's shown.
            aSession.textview?.requestDelegateRedraw()
            aSession.updateDisplayBecause("tabView:didSelectTabViewItem:")
            aSession.active = true
            terminal.setDimmingFor(aSession)
            aSession.view?.setBackgroundDimmed(!windowIsKey)
            aSession.view?.didBecomeVisible()
            // A workgroup .diff session's initial launch is deferred until it
            // is shown. Its tab was just selected, so fire the deferred
            // launch now if there are diffable changes.
            aSession.fireDeferredDiffLaunchIfVisibleNow()
            aSession.textview?.updateScrollerForBackgroundColor()
        }

        for session in terminal.allSessions() ?? [] {
            if session.textview?.isFindingCursor == true {
                session.textview?.endFindCursor()
            }
        }
        if !terminal.isTraditionalFullScreen {
            tab?.updateLabelAttributes()
            terminal.setWindowTitle()
        }

        if let responder = tab?.activeSession?.mainResponder,
           responder.window === terminal.window {
            terminal.window?.makeFirstResponder(responder)
        }
        if tab?.blur() == true {
            terminal.enableBlur(tab?.blurRadius() ?? 0)
        } else {
            terminal.disableBlur()
        }

        terminal.refreshInstantReplay()
        NotificationCenter.default.post(
            name: NSNotification.Name(iTermSessionBecameKey),
            object: tab?.activeSession
        )

        let activeSession = terminal.currentSession()
        for s in terminal.allSessions() ?? [] {
            s.setFocused(s === activeSession)
        }
        terminal.showOrHideInstantReplayBar()
        terminal.refreshTools()
        terminal.updateTabColors()
        terminal.updateSessionProgressBarVisibility()
        terminal.updateToolbeltAppearance()
        NotificationCenter.default.post(
            name: NSNotification.Name(kCurrentSessionDidChange),
            object: nil
        )
        terminal.notifyTmuxOfTabChange()
        SessionEditorCoordinator.follow(terminal.currentSession())
        terminal.updateTouchBarIfNeeded(false)

        let brightnesses = tabSessions.compactMap { $0.effectiveUnprocessedBackgroundColor?.perceivedBrightness }
        if Self.prefersLightContentViewColor(backgroundBrightnesses: brightnesses) {
            // Matches bottom line color for tab bar
            terminal.contentView?.color = NSColor(srgbRed: 170.0 / 255.0, green: 167.0 / 255.0, blue: 170.0 / 255.0, alpha: 1)
        } else {
            terminal.contentView?.color = .windowBackgroundColor
        }
        self.updateProxyIcon()
        terminal.contentView?.layoutIfStatusBarChanged()
        if iTermAdvancedSettingsModel.clearBellIconAggressively() {
            terminal.currentSession()?.bell = false
        }
        terminal.updateUseMetalInAllTabs()
        terminal.windowGenericScope().setValue(terminal.currentTab()?.variables, forVariableNamed: iTermVariableKeyWindowCurrentTab)
        if let ptyWindow = terminal.ptyWindow() {
            terminal.update(forTransparency: ptyWindow)
        }
        self.updateDocumentEdited()
        iTermFindPasteboard.sharedInstance().updateObservers(nil, internallyGenerated: false)
        terminal.updateBackgroundImage()
        terminal.contentView?.setCurrentSessionAlpha(terminal.currentSession()?.textview?.transparencyAlpha ?? 1)
        tab?.didSelect()
        NotificationCenter.default.post(
            name: NSNotification.Name(iTermSelectedTabDidChange),
            object: tab
        )
        RLog("Finished")
    }

    @objc(tabView:shouldDropTabViewItem:inTabBar:moveSourceWindow:)
    func tabView(
        _ tabView: NSTabView,
        shouldDrop tabViewItem: NSTabViewItem,
        in tabBarControl: TerminalTabBarView?,
        moveSourceWindow: UnsafeMutablePointer<ObjCBool>?
    ) -> Bool {
        let destinationTabView = tabBarControl?.tabView
        let isInSameTabView = destinationTabView?.indexOfTabViewItem(tabViewItem) != NSNotFound
        let decision = Self.tabDropDecision(
            hasDestinationTabView: destinationTabView != nil,
            isInSameTabView: isInSameTabView,
            destinationTabCount: destinationTabView?.numberOfTabViewItems ?? 0,
            droppingOutsideMovesWindow: droppingTabOutsideWindowMovesWindow(),
            canMoveSourceWindow: moveSourceWindow != nil,
            allowDragIntoNewWindow: iTermAdvancedSettingsModel.allowDragOfTabIntoNewWindow()
        )
        switch decision {
        case .moveSourceWindow:
            moveSourceWindow?.pointee = true
            return false
        case .allow:
            return true
        case .deny:
            return false
        }
    }

    @objc(didDonateTab:toWindowController:)
    func didDonateTab(_ tab: PTYTab, to destination: PseudoTerminal) {
        if destination.numberOfTabs() == 1 {
            destination.fitWindowToTabs()
        } else {
            destination.fitWindow(to: tab)
        }
        setNeedsUpdateTabObjectCounts(true)

        // In fullscreen mode reordering the tabs causes the tabview not to be displayed properly.
        // This seems to fix it.
        terminal?.contentView?.tabView?.display()

        for session in tab.sessions() ?? [] {
            session.ignoreResizeNotifications = false
        }
        terminal?.tabsDidReorder()
    }

    @objc(tabViewDidChangeNumberOfTabViewItems:)
    func tabViewDidChangeNumberOfTabViewItems(_ tabView: NSTabView) {
        guard let terminal else {
            return
        }
        RLog("-[PseudoTerminal tabViewDidChangeNumberOfTabViewItems]")
        if let swipeIdentifier = terminal.swipeIdentifier {
            NotificationCenter.default.post(
                name: NSNotification.Name(iTermSwipeHandlerCancelSwipe),
                object: swipeIdentifier
            )
        }
        for session in terminal.allSessions() ?? [] {
            session.ignoreResizeNotifications = false
        }

        guard let contentView = terminal.contentView,
              let contentTabView = contentView.tabView else {
            return
        }
        let tabCount = contentTabView.numberOfTabViewItems
        let tabBarEffectivelyHidden = (contentView.tabBarControl?.isHidden ?? false) ||
            terminal.rootTerminalViewShouldLeaveEmptyAreaAtTop()
        let visibilityChange = Self.tabBarVisibilityChange(
            hideTabBarPref: iTermPreferences.bool(forKey: kPreferenceKeyHideTabBar),
            tabCount: tabCount,
            tabBarEffectivelyHidden: tabBarEffectivelyHidden
        )

        if visibilityChange.shouldRefitForTabBarChange {
            RLog("tabViewDidChangeNumberOfTabViewItems - calling fitWindowToTab")
            let firstTab = contentTabView.tabViewItems.first?.identifier as? PTYTab
            let originalOrigin = terminal.window?.frame.origin ?? .zero
            if terminal.wasDraggedFromAnotherWindow, let firstTab {
                firstTab.setReportIdealSizeAsCurrent(true)
                let perPaneTitleBarEnabled = iTermPreferences.bool(forKey: kPreferenceKeyShowPaneTitles)
                let showEvenIfOnePane = iTermPreferences.bool(forKey: kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane)
                let statusBarsOnTop = iTermPreferences.unsignedInteger(forKey: kPreferenceKeyStatusBarPosition) == iTermStatusBarPosition.top.rawValue
                let perPaneStatusBars = terminal.useSeparateStatusbarsPerPane()
                let sessions = firstTab.sessions() ?? []
                for session in sessions {
                    let sessionHasStatusBar = session.profile.map {
                        iTermProfilePreferences.bool(forKey: KEY_SHOW_STATUS_BAR, inProfile: $0)
                    } ?? false
                    let show = Self.shouldShowPaneTitleAfterTabDrag(
                        perPaneTitleBarEnabled: perPaneTitleBarEnabled,
                        showEvenIfOnePane: showEvenIfOnePane,
                        tabIsMaximized: firstTab.isMaximized,
                        sessionCount: sessions.count,
                        statusBarsOnTop: statusBarsOnTop,
                        perPaneStatusBars: perPaneStatusBars,
                        sessionHasStatusBar: sessionHasStatusBar
                    )
                    session.view?.setShowTitle(show, adjustScrollView: true)
                }
            }
            contentView.invalidateAutomaticTabBarBackingHiding()

            let tabPosition = PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition)) ?? .topTab
            if visibilityChange.willShowTabBar && (tabPosition == .leftTab || tabPosition == .rightTab) {
                contentView.willShowTabBar()
            }
            let generallyPreserveWindowSize = iTermPreferences.bool(forKey: kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges)
            let preserveOnlyIfExcursion = iTermPreferences.bool(forKey: kPreferenceKeyPreserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges)
            let wouldCauseExcursion = visibilityChange.willShowTabBar && terminal.fittingWindowToTabsWouldCauseExcursion()
            let decision = TerminalWindowSizeHelper.tabBarVisibilityResizeDecision(
                willShowTabBar: visibilityChange.willShowTabBar,
                willHideTabBar: visibilityChange.willHideTabBar,
                windowNeedsInitialSize: terminal.windowNeedsInitialSize,
                generallyPreserveWindowSize: generallyPreserveWindowSize,
                preserveOnlyIfExcursion: preserveOnlyIfExcursion,
                wouldCauseExcursion: wouldCauseExcursion,
                excursionPrevented: terminal.excursionPrevented
            )

            if decision.shouldResizeWindow {
                let neededInitialSize = terminal.windowNeedsInitialSize
                let frameBefore = terminal.window?.frame ?? .zero
                if neededInitialSize {
                    RLog("Perform initial fitWindowToTabs")
                }
                terminal.lazyFitWindowToTabs()
                let frameAfter = terminal.window?.frame ?? .zero
                RLog("tabViewDidChangeNumberOfTabViewItems: window frame after=\(NSStringFromRect(frameAfter))")
                if NSEqualRects(frameBefore, frameAfter) && neededInitialSize {
                    terminal.fitTabsToWindow()
                }
            } else {
                terminal.excursionPrevented = decision.nextExcursionPrevented
            }
            terminal.updateTabBarControlIsTitlebarAccessory()
            RLog("After updateTabBarControlIsTitlebarAccessory with \(tabCount) tabs: tabBarControl.hidden=\(contentView.tabBarControl?.isHidden ?? false) alpha=\(contentView.tabBarControl?.alphaValue ?? 0) frame=\(NSStringFromRect(contentView.tabBarControl?.frame ?? .zero))")
            terminal.repositionWidgets()
            terminal.notifyTmuxOfWindowResize()
            if terminal.wasDraggedFromAnotherWindow {
                terminal.wasDraggedFromAnotherWindow = false
                firstTab?.setReportIdealSizeAsCurrent(false)
                if TerminalWindowScreenAndMoveCoordinator.shouldRestoreOriginAfterTabDrag(windowType: terminal.windowType()) {
                    terminal.window?.setFrameOrigin(originalOrigin)
                }
            }
        }

        terminal.updateTabColors()
        contentView.tabBarControl?.refreshTabProgress()
        terminal.updateToolbeltAppearance()
        setNeedsUpdateTabObjectCounts(true)
        terminal.updateTouchBarIfNeeded(false)

        let profileOpensToolbelt = terminal.currentSession()?.profile.map {
            iTermProfilePreferences.bool(forKey: KEY_OPEN_TOOLBELT, inProfile: $0)
        } ?? false
        if Self.shouldOpenToolbeltForFirstTab(
            tabCount: tabCount,
            previousTabCount: terminal.previousNumberOfTabs,
            profileOpensToolbelt: profileOpensToolbelt,
            alreadyShowingToolbelt: contentView.shouldShowToolbelt
        ) {
            terminal.toggleToolbeltVisibility(terminal)
        }

        terminal.previousNumberOfTabs = tabCount
        NotificationCenter.default.post(
            name: NSNotification.Name("iTermNumberOfSessionsDidChange"),
            object: terminal,
            userInfo: nil
        )
        terminal.invalidateRestorableState()
        if iTermPreferences.bool(forKey: kPreferenceKeyHideTabBar) &&
            (terminal.lionFullScreen() || terminal.togglingLionFullScreen()) {
            terminal.updateTabBarStyle()
        }
    }

    @objc(newTabBarForDraggedTabViewItem:atPoint:)
    func newTabBar(
        forDraggedTabViewItem tabViewItem: NSTabViewItem,
        at point: NSPoint
    ) -> TerminalTabBarView? {
        guard let terminal,
              let _ = tabViewItem.identifier as? PTYTab,
              let term = terminal.terminalDraggedFromAnotherWindow(at: point) else {
            return nil
        }
        let tabPosition = PSMTabPosition(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabPosition)) ?? .topTab
        let contentHeight = term.window?.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: 100, height: 100)).size.height ?? 100
        let titleBarHeight = 100 - contentHeight
        let tabBarHeight = terminal.tabBarControl()?.frame.size.height ?? 0
        let hideTabBar = iTermPreferences.bool(forKey: kPreferenceKeyHideTabBar)
        if let topLeft = Self.draggedWindowTopLeftPoint(
            dropPoint: point,
            tabPosition: tabPosition,
            windowType: term.windowType(),
            titleBarHeight: titleBarHeight,
            tabBarHeight: tabBarHeight,
            hideTabBar: hideTabBar
        ) {
            term.window?.setFrameTopLeftPoint(topLeft)
        }
        return term.tabBarControl()
    }

    @objc(insertTab:atIndex:openInBackground:)
    func insertTab(_ tab: PTYTab, atIndex index: Int32, openInBackground: Bool) {
        guard let terminal,
              let tabView = terminal.contentView?.tabView else {
            return
        }
        RLog("insertTab:atIndex:\(index)")
        guard tabView.indexOfTabViewItem(withIdentifier: tab) == NSNotFound else {
            return
        }
        for session in tab.sessions() ?? [] {
            session.ignoreResizeNotifications = true
        }
        let tabViewItem = NSTabViewItem(identifier: tab)
        tabViewItem.label = ""
        tab.tabViewItem = tabViewItem
        let safeIndex = Self.clampedTabInsertIndex(Int(index), existingCount: tabView.tabViewItems.count)
        tabView.insertTabViewItem(tabViewItem, at: safeIndex)
        let newTabCount = tabView.tabViewItems.count
        if Self.shouldSelectInsertedTab(
            automaticallySelectNewTabs: terminal.automaticallySelectNewTabs,
            newTabCount: newTabCount,
            openInBackground: openInBackground
        ) {
            tabView.selectTabViewItem(at: safeIndex)
        }
        if terminal.windowInitialized && !terminal.restoringWindow && (terminal.tabs()?.count ?? 0) == 1 {
            // Post before makeKeyAndOrderFront so API clients learn the window exists before focus.
            NotificationCenter.default.post(
                name: .iTermDidCreateTerminalWindow,
                object: terminal
            )
        }
        let keyWindow = NSApp.keyWindow
        let presentation = Self.insertedTabWindowPresentation(
            windowInitialized: terminal.windowInitialized,
            fullScreen: terminal.isTraditionalFullScreen,
            restoringWindow: terminal.restoringWindow,
            isHiddenHotKeyWindow: terminal.isHotKeyWindow() && (terminal.window?.alphaValue ?? 1) == 0,
            openInBackground: openInBackground,
            hasOtherKeyWindow: keyWindow != nil && keyWindow !== terminal.window,
            automaticallyOrderFrontNewTabs: terminal.automaticallyOrderFrontNewTabs,
            newTabCount: newTabCount
        )
        switch presentation {
        case .none:
            RLog("window not initialized, is fullscreen, or is being restored.")
        case .showHiddenHotKeyWindow:
            RLog("This appears to be an invisible hotkey window \(terminal)")
            terminal.showHiddenHotKeyWindowIfNeeded()
        case .orderBehindKeyWindow:
            RLog("Opening in background. Reveal the window without taking key focus.")
            if let keyWindow {
                terminal.window?.order(.below, relativeTo: keyWindow.windowNumber)
            }
        case .orderFrontWithoutFocus:
            RLog("Opening in background. Reveal the window without taking key focus.")
            terminal.window?.orderFront(terminal)
        case .makeKeyAndOrderFront:
            RLog("not a hidden hotkey window. Just order front.")
            terminal.window?.makeKeyAndOrderFront(terminal)
        }
        if Self.shouldMakeCurrentTerminalOnInsert(
            suppressMakeCurrentTerminalNone: terminal.isSuppressMakeCurrentTerminalNone,
            openInBackground: openInBackground,
            automaticallyOrderFrontNewTabs: terminal.automaticallyOrderFrontNewTabs,
            newTabCount: newTabCount
        ) {
            iTermController.sharedInstance()?.currentTerminal = terminal
        }
    }

    @objc(removeTab:)
    func removeTab(_ tab: PTYTab) {
        guard let terminal else {
            return
        }
        RLog("Remove tab \(tab)")
        let tabSessions = tab.sessions() ?? []
        if !tab.isTmuxTab {
            // Exit synthetic sessions so the restorable session captures live sessions.
            terminal.restorePanes(beforeClosing: tab)
            let restorableSession = iTermRestorableSession()
            restorableSession.sessions = tabSessions
            restorableSession.terminalGuid = terminal.terminalGuid
            restorableSession.tabUniqueId = tab.uniqueId
            restorableSession.windowTitle = terminal.windowGenericScope().value(forVariableName: iTermVariableKeyWindowTitleOverrideFormat) as? String
            terminal.storeWindowState(in: restorableSession)
            let tabs = terminal.tabs() ?? []
            let index = tabs.firstIndex { $0 === tab }
            if index != nil {
                restorableSession.predecessors = Self.predecessorUniqueIDs(
                    forTabAt: index,
                    allTabUniqueIDs: tabs.map { $0.uniqueId }
                )
            }
            if terminal.numberOfTabs() == 1 {
                restorableSession.arrangement = terminal.arrangement()
                restorableSession.group = .kiTermRestorableSessionGroupWindow
            } else {
                restorableSession.arrangement = tab.arrangement()
                restorableSession.group = .kiTermRestorableSessionGroupTab
            }
            if restorableSession.arrangement != nil {
                iTermController.sharedInstance()?.pushCurrentRestorableSession(restorableSession)
            }
            for session in tabSessions {
                session.terminate()
            }
            if restorableSession.arrangement != nil {
                iTermController.sharedInstance()?.commitAndPopCurrentRestorableSession()
            }
            NotificationCenter.default.post(
                name: .iTermTabDidClose,
                object: tab
            )
        } else {
            for session in tabSessions {
                session.terminate()
            }
        }

        let tabView = terminal.contentView?.tabView
        if Self.shouldCloseWindowAfterRemovingTab(
            tabCountBeforeRemoval: tabView?.numberOfTabViewItems ?? 0,
            windowInitialized: terminal.windowInitialized
        ) {
            terminal.window?.close()
        } else {
            if let item = tab.tabViewItem {
                tabView?.removeTabViewItem(item)
            }
            RLog("closeSession - calling fitWindowToTabs")
            terminal.fitWindowToTabs()
        }
    }

    // MARK: - Wave 26 Titlebar Accessory & Active Session Transition

    @MainActor
    @objc func updateTabBarControlIsTitlebarAccessory() {
        guard let terminal, let window = terminal.window, let contentView = terminal.contentView else {
            return
        }
        RLog("updateTabBarControlIsTitlebarAccessory \(terminal)")
        let plan = Self.titlebarAccessoryPlan(
            isTitled: window.styleMask.contains(.titled),
            tabBarShouldBeAccessory: terminal.tabBarShouldBeAccessory(),
            tabBarControlOnLoan: contentView.tabBarControlOnLoan,
            windowWidth: window.frame.size.width,
            desiredTabBarHeight: terminal.desiredTabBarHeight,
            shouldShowPermanentFullScreenTabBar: terminal.shouldShowPermanentFullScreenTabBar()
        )
        switch plan.kind {
        case .ignoreUntitled:
            RLog("Style mask does not include titled")
            return
        case .attachAccessory:
            RLog("tab bar should be accessory")
            guard let viewController = terminal.titleBarAccessoryTabBarViewControllerIfNeeded(),
                  let nanny = terminal.titlebarAccessoryNanny else {
                return
            }
            RLog("Set tabbar's fullScreenMinHeight to \(plan.fullScreenMinHeight)")
            let frameView = contentView.tabBarControl.window?.contentView?.superview ?? contentView.tabBarControl.window?.contentView
            DLog("View hierarchy:\n\(frameView?.iterm_recursiveDescription() ?? "")")
            nanny.add(viewController: viewController)
            let minHeightChanged = nanny.updateMinHeight(
                viewController: viewController,
                minHeight: plan.fullScreenMinHeight,
                frame: plan.frame
            )
            if minHeightChanged {
                DispatchQueue.main.async { [weak terminal] in
                    terminal?.repositionWidgets()
                    terminal?.notifyTmuxOfWindowResize()
                }
            }
        case .returnLoanedTabBar:
            RLog("tab bar should NOT be accessory, but is on loan.")
            returnTabBarToContentView()
        case .noChange:
            break
        }
        terminal.updateSessionProgressBarVisibility()
        RLog("Tab bar state after updateTabBarControlIsTitlebarAccessory: hidden=\(contentView.tabBarControl.isHidden) alpha=\(contentView.tabBarControl.alphaValue) frame=\(NSStringFromRect(contentView.tabBarControl.frame))")
    }

    @MainActor
    @objc func returnTabBarToContentView() {
        guard let terminal, let window = terminal.window, let contentView = terminal.contentView else {
            return
        }
        RLog("returnTabBarToContentView \(terminal)")
        guard window.styleMask.contains(.titled) else {
            RLog("Style mask does not include titled")
            return
        }
        guard let nanny = terminal.titlebarAccessoryNanny else {
            return
        }
        guard let viewController = terminal.existingTitleBarAccessoryTabBarViewController(),
              nanny.has(viewController: viewController) else {
            it_assert(!contentView.tabBarControlOnLoan)
            return
        }
        it_assert(contentView.tabBarControlOnLoan)

        nanny.remove(viewController: viewController)
        nanny.updateIfNeeded()

        terminal.returnTabBarControlView(fromAccessory: viewController)
        terminal.clearTitleBarAccessoryTabBarViewController()
        contentView.layoutSubviews()
    }

    @MainActor
    @objc func tabActiveSessionDidChange() {
        guard let terminal, let contentView = terminal.contentView else {
            return
        }
        contentView.toolbelt?.refreshTools()
        NotificationCenter.default.post(name: NSNotification.Name(iTermSnippetsTagsDidChange), object: nil)
        NotificationCenter.default.post(name: NSNotification.Name(kCurrentSessionDidChange), object: nil)
        let currentSession = terminal.currentSession()
        SessionEditorCoordinator.follow(currentSession)
        if iTermAdvancedSettingsModel.clearBellIconAggressively() {
            currentSession?.bell = false
        }
        terminal.updateTouchBarForActiveSessionChange()
        terminal.updateProxyIconForRefresh()
        let preferredStyle = iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)) ?? .TAB_STYLE_AUTOMATIC
        if preferredStyle == .TAB_STYLE_MINIMAL {
            contentView.needsDisplay = true
            terminal.tabBarControl()?.needsDisplay = true
        }
        if let ptyWindow = terminal.ptyWindow() {
            terminal.update(forTransparency: ptyWindow)
        }
        contentView.layoutIfStatusBarChanged()
        terminal.updateToolbeltAppearance()
        iTermFindPasteboard.sharedInstance().updateObservers(nil, internallyGenerated: false)
        for session in terminal.currentTab()?.sessions() ?? [] {
            session.updateViewBackgroundImage()
        }
        if let alpha = currentSession?.textview?.transparencyAlpha {
            contentView.setCurrentSessionAlpha(alpha)
        }
        contentView.tabBarControl.refreshTabProgress()
    }

    // MARK: - Wave 30 ToolTip, Tab Select & Lion Fullscreen Creation Delay

    static func formattedTabToolTip(
        label: String,
        profileName: String?,
        command: String?
    ) -> String {
        "Name: \(label)\nProfile: \(profileName ?? "(null)")\nCommand: \(command ?? "None")"
    }

    static func shouldDelayWindowCreationForLionFullScreen(
        willAutoFullScreenNewWindow: Bool,
        lionFullScreen: Bool,
        anyWindowIsEnteringLionFullScreen: Bool
    ) -> Bool {
        anyWindowIsEnteringLionFullScreen && (willAutoFullScreenNewWindow || lionFullScreen)
    }

    @objc(performWhenWindowCreationIsSafeForLionFullScreen:block:)
    static func performWhenWindowCreationIsSafeForLionFullScreen(
        _ lionFullScreen: Bool,
        block: @escaping () -> Void
    ) {
        let shouldDelay = shouldDelayWindowCreationForLionFullScreen(
            willAutoFullScreenNewWindow: PseudoTerminal.willAutoFullScreenNewWindow(),
            lionFullScreen: lionFullScreen,
            anyWindowIsEnteringLionFullScreen: PseudoTerminal.anyWindowIsEnteringLionFullScreen()
        )
        if shouldDelay {
            RLog("Trying again in .25 sec")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                performWhenWindowCreationIsSafeForLionFullScreen(lionFullScreen, block: block)
            }
        } else {
            block()
        }
    }

    @objc func tabViewWillSelect() {
        guard let terminal else {
            return
        }
        if let session = terminal.currentSession() {
            if !session.exited {
                RLog("Clear new-output flag in \(session)")
                session.newOutput = false
            }
            session.textview?.aboutToHide()
        }
        terminal.currentTab()?.willDeselect()
        terminal.closeAutocompleteIfVisible()
    }

    @objc(toolTipForTabViewItem:)
    func toolTip(for tabViewItem: NSTabViewItem) -> String? {
        if iTermAdvancedSettingsModel.disableTabBarTooltips() {
            return nil
        }
        let tab = tabViewItem.identifier as? PTYTab
        let session = tab?.activeSession
        let sessionProfile = session?.profile
        var profileName = sessionProfile?[KEY_NAME] as? String
        if let guid = sessionProfile?[KEY_GUID] as? String {
            var resolved = ProfileModel.sharedInstance()?.bookmark(withGuid: guid)
            if resolved == nil, let originalGuid = sessionProfile?[KEY_ORIGINAL_GUID] as? String {
                resolved = ProfileModel.sharedInstance()?.bookmark(withGuid: originalGuid)
            }
            if let resolvedName = resolved?[KEY_NAME] as? String {
                profileName = resolvedName
            }
        }
        return Self.formattedTabToolTip(
            label: tabViewItem.label.removingHTMLFromTabTitleIfNeeded(),
            profileName: profileName,
            command: session?.shell.originalCommand()
        )
    }

    // MARK: - Wave 35 Pure Policies

    static func shouldCloseSessionWithoutPrompt(
        exited: Bool,
        hasPromptOnCloseReason: Bool
    ) -> Bool {
        return exited || !hasPromptOnCloseReason
    }

    static func sessionCloseIdentifier(locked: Bool) -> String {
        return locked ? "This locked session" : "This session"
    }

    static func undecoratedWindowTitle(
        overrideFormat: String?,
        overrideTitle: String?,
        tabBarVisible: Bool,
        showWindowTitleWhenTabBarInvisible: Bool,
        presentationSessionTitle: String?,
        presentationWindowTitle: String?
    ) -> String {
        if let overrideFormat, !overrideFormat.isEmpty {
            return overrideTitle ?? ""
        }
        if !tabBarVisible && !showWindowTitleWhenTabBarInvisible {
            return presentationSessionTitle ?? "Untitled"
        }
        return presentationWindowTitle ?? "Untitled"
    }

    static func indexForNewTab(
        openAtEndPreference: Bool,
        hasCurrentTab: Bool,
        tabCount: Int,
        currentTabIndex: Int
    ) -> Int {
        return (openAtEndPreference || !hasCurrentTab) ? tabCount : currentTabIndex + 1
    }
}
