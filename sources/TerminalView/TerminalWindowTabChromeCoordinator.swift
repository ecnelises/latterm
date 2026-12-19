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
        let sessions = terminal.currentTab()?.sessions() ?? []
        let useMetal = sessions.allSatisfy { session in
            guard let metalView = session.view?.metalView else {
                return false
            }
            return !metalView.isHidden && metalView.alphaValue == 1
        }
        terminal.contentView?.useMetal = useMetal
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
