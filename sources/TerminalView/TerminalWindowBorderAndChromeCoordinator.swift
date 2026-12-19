//
//  TerminalWindowBorderAndChromeCoordinator.swift
//  iTerm2SharedARC
//
//  Extracted from PseudoTerminal.m (Wave 4) to isolate window button/stoplight
//  visibility, tab bar backing/top area policies, titlebar separator syncing,
//  border visibility rules, tab color syncing, and field editor caching.
//

import Cocoa

@objc final class TerminalWindowBorderAndChromeCoordinator: NSObject {
    private enum TitlebarSeparatorState {
        case uninitialized
        case yes
        case no
    }

    private weak var terminal: PseudoTerminal?
    private var previousTitlebarSeparator: TitlebarSeparatorState = .uninitialized
    @objc var normalBackgroundColor: NSColor?
    private var cachedFieldEditor: NSTextView?

    @objc(initWithTerminal:)
    init(terminal: PseudoTerminal) {
        self.terminal = terminal
        super.init()
    }

    // MARK: - Pure Policy Helpers

    static func shouldRevealStandardWindowButtons(
        enteringLionFullscreen: Bool,
        exitingLionFullscreen: Bool,
        savedWindowType: iTermWindowType,
        windowType: iTermWindowType
    ) -> Bool {
        if enteringLionFullscreen {
            return true
        }
        let effective = exitingLionFullscreen ? savedWindowType : windowType
        switch effective {
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return false
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return true
        @unknown default:
            it_assert(false, "Unexpected window type \(effective.rawValue)")
            return true
        }
    }

    static func shouldDrawStoplightButtons(
        enteringLionFullscreen: Bool,
        exitingLionFullscreen: Bool,
        anyFullScreen: Bool,
        savedWindowType: iTermWindowType,
        windowType: iTermWindowType,
        tabPosition: PSMTabPosition
    ) -> Bool {
        if enteringLionFullscreen {
            return false
        }
        if exitingLionFullscreen {
            switch tabPosition {
            case .topTab, .leftTab, .rightTab:
                switch savedWindowType {
                case .WINDOW_TYPE_COMPACT, .WINDOW_TYPE_COMPACT_MAXIMIZED:
                    return true
                default:
                    return false
                }
            case .bottomTab:
                return false
            @unknown default:
                return false
            }
        }
        if anyFullScreen {
            return false
        }
        return iTermWindowTypeIsCompact(windowType)
    }

    static func shouldLeaveEmptyAreaAtTop(
        hasFullSizeContentView: Bool,
        anyFullScreen: Bool,
        tabPosition: PSMTabPosition,
        tabBarShouldBeAccessory: Bool
    ) -> Bool {
        if hasFullSizeContentView {
            return true
        }
        if !anyFullScreen {
            return false
        }
        if tabPosition != .topTab {
            return false
        }
        return !tabBarShouldBeAccessory
    }

    static func shouldHideTabBarBacking(
        hasFullSizeContentView: Bool,
        drawsWindowTitleInPlaceOfTabBar: Bool,
        anyFullScreen: Bool,
        tabStyle: iTermPreferencesTabStyle
    ) -> Bool {
        if !hasFullSizeContentView {
            return true
        }
        if !drawsWindowTitleInPlaceOfTabBar {
            return true
        }
        if anyFullScreen {
            return true
        }
        if tabStyle == .TAB_STYLE_MINIMAL {
            return true
        }
        return false
    }

    static func windowSizeViewDetailString(
        windowType: iTermWindowType,
        sizeLocked: Bool,
        windowTypeSupportsSizeLock: Bool
    ) -> String? {
        if sizeLocked && windowTypeSupportsSizeLock {
            return "Window size locked"
        }
        switch windowType {
        case .WINDOW_TYPE_MAXIMIZED, .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return "Fixed-size window"
        default:
            return nil
        }
    }

    static func shouldShowBorder(
        preferenceEnabled: Bool,
        anyPaneIsTransparent: Bool,
        bordersOnlyInLightMode: Bool,
        isDark: Bool
    ) -> Bool {
        if !preferenceEnabled {
            return false
        }
        if anyPaneIsTransparent {
            return true
        }
        if bordersOnlyInLightMode {
            return !isDark
        }
        return true
    }

    static func haveLeftBorder(
        shouldShowBorder: Bool,
        anyFullScreen: Bool,
        windowType: iTermWindowType,
        tabPosition: PSMTabPosition,
        tabBarVisible: Bool
    ) -> Bool {
        if !shouldShowBorder {
            return false
        }
        if anyFullScreen ||
            windowType == .WINDOW_TYPE_LEFT_PERCENTAGE ||
            (tabPosition == .leftTab && tabBarVisible) {
            return false
        }
        return true
    }

    static func haveBottomBorder(
        shouldShowBorder: Bool,
        anyFullScreen: Bool,
        windowType: iTermWindowType,
        tabPosition: PSMTabPosition,
        tabBarVisible: Bool
    ) -> Bool {
        if !shouldShowBorder {
            return false
        }
        if anyFullScreen || windowType == .WINDOW_TYPE_BOTTOM_PERCENTAGE {
            return false
        }
        if tabPosition != .bottomTab {
            return true
        }
        return !tabBarVisible
    }

    static func haveTopBorder(
        shouldShowBorder: Bool,
        windowType: iTermWindowType,
        tabPosition: PSMTabPosition,
        tabBarVisible: Bool
    ) -> Bool {
        if !shouldShowBorder {
            return false
        }
        if iTermWindowTypeIsCompact(windowType) {
            return true
        }
        let visibleTopTabBar = tabBarVisible && (tabPosition == .topTab)
        let compatible = (windowType == .WINDOW_TYPE_BOTTOM_PERCENTAGE ||
                          windowType == .WINDOW_TYPE_NO_TITLE_BAR ||
                          windowType == .WINDOW_TYPE_BOTTOM_CELLS)
        return !visibleTopTabBar && compatible
    }

    static func haveRightBorderRegardlessOfScrollBar(
        shouldShowBorder: Bool,
        anyFullScreen: Bool,
        windowType: iTermWindowType,
        tabPosition: PSMTabPosition,
        tabBarVisible: Bool
    ) -> Bool {
        if !shouldShowBorder {
            return false
        }
        if anyFullScreen ||
            windowType == .WINDOW_TYPE_RIGHT_PERCENTAGE ||
            (tabPosition == .rightTab && tabBarVisible) {
            return false
        }
        return true
    }

    static func haveRightBorder(
        hasRightBorderIgnoringScrollBar: Bool,
        isLegacyScroller: Bool,
        scrollbarShouldBeVisible: Bool
    ) -> Bool {
        if !hasRightBorderIgnoringScrollBar {
            return false
        }
        return !isLegacyScroller || !scrollbarShouldBeVisible
    }

    private static func currentTabPosition() -> PSMTabPosition {
        let raw = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        return PSMTabPosition(rawValue: raw) ?? .topTab
    }

    private static func currentTabStyle() -> iTermPreferencesTabStyle {
        let raw = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        return iTermPreferencesTabStyle(rawValue: raw) ?? .TAB_STYLE_AUTOMATIC
    }

    // MARK: - Window Chrome & Buttons

    @objc func shouldRevealStandardWindowButtons() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.shouldRevealStandardWindowButtons(
            enteringLionFullscreen: terminal.enteringLionFullscreen(),
            exitingLionFullscreen: terminal.isExitingLionFullscreen,
            savedWindowType: terminal.savedWindowType(),
            windowType: terminal.windowType()
        )
    }

    @objc func rootTerminalViewShouldDrawStoplightButtons() -> Bool {
        guard let terminal else {
            return false
        }
        terminal.updateProxyIconVisibility()
        return Self.shouldDrawStoplightButtons(
            enteringLionFullscreen: terminal.enteringLionFullscreen(),
            exitingLionFullscreen: terminal.isExitingLionFullscreen,
            anyFullScreen: terminal.anyFullScreen(),
            savedWindowType: terminal.savedWindowType(),
            windowType: terminal.windowType(),
            tabPosition: Self.currentTabPosition()
        )
    }

    @objc func rootTerminalViewShouldLeaveEmptyAreaAtTop() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.shouldLeaveEmptyAreaAtTop(
            hasFullSizeContentView: PseudoTerminal.windowTypeHasFullSizeContentView(terminal.windowType()),
            anyFullScreen: terminal.anyFullScreen(),
            tabPosition: Self.currentTabPosition(),
            tabBarShouldBeAccessory: terminal.tabBarShouldBeAccessory()
        )
    }

    @objc func rootTerminalViewShouldHideTabBarBackingWhenTabBarIsHidden() -> Bool {
        guard let terminal else {
            return true
        }
        return Self.shouldHideTabBarBacking(
            hasFullSizeContentView: PseudoTerminal.windowTypeHasFullSizeContentView(terminal.windowType()),
            drawsWindowTitleInPlaceOfTabBar: terminal.rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar(),
            anyFullScreen: terminal.anyFullScreen(),
            tabStyle: Self.currentTabStyle()
        )
    }

    @objc func rootTerminalViewWillLayoutSubviews() {
        guard let terminal else {
            return
        }
        let shouldHave: TitlebarSeparatorState = terminal.terminalWindowShouldHaveTitlebarSeparator() ? .yes : .no
        if shouldHave != previousTitlebarSeparator {
            forceUpdateTitlebarSeparator()
            previousTitlebarSeparator = shouldHave
        }
    }

    @objc func forceUpdateTitlebarSeparator() {
        guard let window = terminal?.window else {
            return
        }
        MainActor.assumeIsolated {
            let saved = window.titlebarSeparatorStyle
            window.titlebarSeparatorStyle = (saved == .automatic) ? .none : .automatic
            window.titlebarSeparatorStyle = saved
        }
    }

    @objc func rootTerminalViewWindowSizeViewDetailString() -> String? {
        guard let terminal else {
            return nil
        }
        return Self.windowSizeViewDetailString(
            windowType: terminal.windowType(),
            sizeLocked: terminal.isSizeLocked(),
            windowTypeSupportsSizeLock: terminal.windowTypeSupportsSizeLock()
        )
    }

    // MARK: - Appearance & Borders

    @objc func isDark() -> Bool {
        guard let resolved = MainActor.assumeIsolated({
            terminal?.window?.effectiveAppearance.it_tabStyle(Self.currentTabStyle())
        }) else {
            return false
        }
        switch resolved {
        case .TAB_STYLE_LIGHT, .TAB_STYLE_LIGHT_HIGH_CONTRAST:
            return false
        case .TAB_STYLE_DARK, .TAB_STYLE_DARK_HIGH_CONTRAST:
            return true
        case .TAB_STYLE_AUTOMATIC, .TAB_STYLE_COMPACT, .TAB_STYLE_MINIMAL:
            it_assert(false, "Unexpected resolved tab style \(resolved.rawValue)")
            return false
        @unknown default:
            it_assert(false, "Unknown resolved tab style \(resolved.rawValue)")
            return false
        }
    }

    @objc func shouldShowBorder() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.shouldShowBorder(
            preferenceEnabled: iTermPreferences.bool(forKey: kPreferenceKeyShowWindowBorder),
            anyPaneIsTransparent: terminal.anyPaneIsTransparent(),
            bordersOnlyInLightMode: iTermAdvancedSettingsModel.bordersOnlyInLightMode(),
            isDark: isDark()
        )
    }

    @objc func haveLeftBorder() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.haveLeftBorder(
            shouldShowBorder: shouldShowBorder(),
            anyFullScreen: terminal.anyFullScreen(),
            windowType: terminal.windowType(),
            tabPosition: Self.currentTabPosition(),
            tabBarVisible: terminal.tabBarShouldBeVisible()
        )
    }

    @objc func haveBottomBorder() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.haveBottomBorder(
            shouldShowBorder: shouldShowBorder(),
            anyFullScreen: terminal.anyFullScreen(),
            windowType: terminal.windowType(),
            tabPosition: Self.currentTabPosition(),
            tabBarVisible: terminal.tabBarShouldBeVisible()
        )
    }

    @objc func haveTopBorder() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.haveTopBorder(
            shouldShowBorder: shouldShowBorder(),
            windowType: terminal.windowType(),
            tabPosition: Self.currentTabPosition(),
            tabBarVisible: terminal.tabBarShouldBeVisible()
        )
    }

    @objc func haveRightBorderRegardlessOfScrollBar() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.haveRightBorderRegardlessOfScrollBar(
            shouldShowBorder: shouldShowBorder(),
            anyFullScreen: terminal.anyFullScreen(),
            windowType: terminal.windowType(),
            tabPosition: Self.currentTabPosition(),
            tabBarVisible: terminal.tabBarShouldBeVisible()
        )
    }

    @objc func haveRightBorder() -> Bool {
        guard let terminal else {
            return false
        }
        return Self.haveRightBorder(
            hasRightBorderIgnoringScrollBar: haveRightBorderRegardlessOfScrollBar(),
            isLegacyScroller: terminal.currentSessionUsesLegacyScroller(),
            scrollbarShouldBeVisible: terminal.scrollbarShouldBeVisible()
        )
    }

    // MARK: - Tab Colors

    @objc func updateTabColors() {
        guard let terminal, let contentView = terminal.contentView else {
            return
        }
        let tabBarControl = contentView.tabBarControl
        let tabView = contentView.tabView
        let hideSingleTab = iTermPreferences.bool(forKey: kPreferenceKeyHideTabBar)
        for tab in terminal.tabs() {
            guard let tabViewItem = tab.tabViewItem else {
                continue
            }
            let session = tab.activeSession
            let color = session?.tabColor
            tabBarControl?.setTabColor(color, for: tabViewItem)
            if tabView?.selectedTabViewItem == tabViewItem {
                let newTabColor = tabBarControl?.tabColor(for: tabViewItem)
                if tabView?.numberOfTabViewItems == 1 && hideSingleTab, let newTabColor {
                    terminal.setWindowBackgroundColor(newTabColor)
                    contentView.color = newTabColor
                } else {
                    terminal.setWindowBackgroundColor(nil)
                    if let normalBackgroundColor {
                        contentView.color = normalBackgroundColor
                    }
                }
                for paneSession in tab.sessions() {
                    paneSession.view?.tabColorDidChange()
                }
            }
        }
        contentView.updateTitleAndBorderViews()
    }

    // MARK: - Field Editor

    @objc(fieldEditorUsingFactory:)
    func fieldEditor(make: () -> NSTextView) -> NSTextView {
        if let existing = cachedFieldEditor {
            return existing
        }
        let created = make()
        created.isFieldEditor = true
        cachedFieldEditor = created
        return created
    }

    @objc func clearFieldEditor() {
        cachedFieldEditor = nil
    }
}
