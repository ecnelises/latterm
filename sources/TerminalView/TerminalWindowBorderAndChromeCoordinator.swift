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

    // MARK: - Tab Bar Insets, Accessory, Fullscreen & Size-Lock Policies

    private static var isMacOS26OrLater: Bool {
        if #available(macOS 26, *) {
            return true
        }
        return false
    }

    static func compactWindowTabBarInsets(
        tabPosition: PSMTabPosition,
        isMacOS26OrLater: Bool,
        proxyIconWidth: CGFloat,
        showWindowNumberLabel: Bool,
        extraSpaceBeforeCompactTopTabBar: CGFloat
    ) -> NSEdgeInsets {
        let stoplightButtonsWidth: CGFloat = 75 + (isMacOS26OrLater ? 3 : 0)
        switch tabPosition {
        case .topTab:
            let extraSpace = max(0, extraSpaceBeforeCompactTopTabBar)
            let leftInset: CGFloat
            if showWindowNumberLabel {
                leftInset = stoplightButtonsWidth +
                    proxyIconWidth +
                    CGFloat(iTermRootTerminalViewWindowNumberLabelMargin) * 2 +
                    CGFloat(iTermRootTerminalViewWindowNumberLabelWidth) +
                    extraSpace
            } else {
                let proxyIconExtraPadding: CGFloat = proxyIconWidth > 0 ? 4 : 0
                leftInset = stoplightButtonsWidth + proxyIconWidth + proxyIconExtraPadding + extraSpace
            }
            return NSEdgeInsets(top: 0, left: leftInset, bottom: 0, right: 0)
        case .leftTab, .rightTab:
            return NSEdgeInsets(top: 24, left: 0, bottom: 0, right: 0)
        case .bottomTab:
            return NSEdgeInsetsZero
        @unknown default:
            it_assert(false, "Unexpected tab position \(tabPosition.rawValue)")
            return NSEdgeInsetsZero
        }
    }

    static func tabBarInsets(
        windowType: iTermWindowType,
        savedWindowType: iTermWindowType,
        exitingLionFullscreen: Bool,
        anyFullScreen: Bool,
        lionFullScreen: Bool,
        traditionalFullScreen: Bool,
        togglingLionFullScreen: Bool,
        tabStyle: iTermPreferencesTabStyle,
        tabPosition: PSMTabPosition,
        titleHidden: Bool,
        tabBarControlOnLoan: Bool,
        isMacOS26OrLater: Bool,
        proxyIconWidth: CGFloat,
        showWindowNumberLabel: Bool,
        extraSpaceBeforeCompactTopTabBar: CGFloat
    ) -> NSEdgeInsets {
        let effectiveWindowType = exitingLionFullscreen ? savedWindowType : windowType
        if !iTermWindowTypeIsCompact(effectiveWindowType) {
            guard isMacOS26OrLater else {
                return NSEdgeInsetsZero
            }
            switch tabStyle {
            case .TAB_STYLE_MINIMAL, .TAB_STYLE_COMPACT:
                return NSEdgeInsetsZero
            case .TAB_STYLE_AUTOMATIC,
                 .TAB_STYLE_LIGHT,
                 .TAB_STYLE_LIGHT_HIGH_CONTRAST,
                 .TAB_STYLE_DARK,
                 .TAB_STYLE_DARK_HIGH_CONTRAST:
                var topInset: CGFloat = 0
                var bottomInset: CGFloat = 8
                let leftRightInset: CGFloat = 8

                if titleHidden {
                    switch tabPosition {
                    case .topTab:
                        topInset = 4.5
                        bottomInset = 3.5
                    case .bottomTab:
                        topInset = 3.5
                        bottomInset = 4.5
                    case .leftTab, .rightTab:
                        break
                    @unknown default:
                        break
                    }
                }

                if lionFullScreen && tabBarControlOnLoan {
                    let gap = topInset + bottomInset
                    topInset = gap / 2.0 - 0.5
                    bottomInset = gap / 2.0 + 0.5
                }
                if lionFullScreen && tabPosition == .bottomTab {
                    topInset += 4
                    bottomInset -= 4
                } else if traditionalFullScreen && (tabPosition == .topTab || tabPosition == .bottomTab) {
                    if tabPosition == .topTab {
                        topInset += 4
                    } else {
                        bottomInset -= 4
                        topInset += 4
                    }
                } else if !lionFullScreen && !traditionalFullScreen && tabPosition == .bottomTab {
                    bottomInset -= 3.5
                    topInset += 3.5
                }

                return NSEdgeInsets(top: topInset, left: leftRightInset, bottom: bottomInset, right: leftRightInset)
            @unknown default:
                return NSEdgeInsetsZero
            }
        }
        if !exitingLionFullscreen && (anyFullScreen || togglingLionFullScreen) {
            return NSEdgeInsetsZero
        }
        return compactWindowTabBarInsets(
            tabPosition: tabPosition,
            isMacOS26OrLater: isMacOS26OrLater,
            proxyIconWidth: proxyIconWidth,
            showWindowNumberLabel: showWindowNumberLabel,
            extraSpaceBeforeCompactTopTabBar: extraSpaceBeforeCompactTopTabBar
        )
    }

    static func shouldMoveTabBarToTitlebarAccessoryInLionFullScreen(
        tabPosition: PSMTabPosition,
        flashTabBarInFullscreen: Bool,
        showFullscreenTabBar: Bool,
        placeTabsInTitlebarAccessoryInFullScreen: Bool
    ) -> Bool {
        switch tabPosition {
        case .leftTab, .rightTab, .bottomTab:
            return false
        case .topTab:
            if flashTabBarInFullscreen && !showFullscreenTabBar {
                return false
            }
            if !placeTabsInTitlebarAccessoryInFullScreen {
                return false
            }
            return true
        @unknown default:
            return true
        }
    }

    static func shouldShowPermanentFullScreenTabBar(
        togglingLionFullScreen: Bool,
        showFullscreenTabBar: Bool,
        hideTabBarWhenOneTab: Bool,
        tabCount: Int
    ) -> Bool {
        if togglingLionFullScreen {
            return true
        }
        if !showFullscreenTabBar {
            return false
        }
        if hideTabBarWhenOneTab && tabCount == 1 {
            return false
        }
        return true
    }

    static func tabBarShouldBeAccessory(
        windowIsTitled: Bool,
        exitingLionFullscreen: Bool,
        lionFullScreen: Bool,
        togglingLionFullScreen: Bool,
        tabBarShouldBeVisibleEvenWhenOnLoan: Bool,
        tabPosition: PSMTabPosition,
        tabStyle: iTermPreferencesTabStyle,
        windowType: iTermWindowType,
        savedWindowType: iTermWindowType,
        isMacOS26OrLater: Bool,
        allowTabbarInTitlebarAccessoryBigSur: Bool,
        shouldMoveInLionFullScreen: Bool
    ) -> Bool {
        guard windowIsTitled else { return false }
        if !exitingLionFullscreen && (lionFullScreen || togglingLionFullScreen) {
            return shouldMoveInLionFullScreen
        }
        guard tabBarShouldBeVisibleEvenWhenOnLoan else { return false }
        switch tabPosition {
        case .leftTab, .rightTab, .bottomTab:
            return false
        case .topTab:
            break
        @unknown default:
            return false
        }
        switch tabStyle {
        case .TAB_STYLE_MINIMAL, .TAB_STYLE_COMPACT:
            return false
        case .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_LIGHT,
             .TAB_STYLE_LIGHT_HIGH_CONTRAST,
             .TAB_STYLE_DARK,
             .TAB_STYLE_DARK_HIGH_CONTRAST:
            break
        @unknown default:
            break
        }
        let effective = exitingLionFullscreen ? savedWindowType : windowType
        switch effective {
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return false
        case .WINDOW_TYPE_LION_FULL_SCREEN:
            return !exitingLionFullscreen
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_CENTERED:
            if isMacOS26OrLater {
                return true
            }
            return allowTabbarInTitlebarAccessoryBigSur
        @unknown default:
            it_assert(false, "Unexpected window type \(effective.rawValue)")
            return true
        }
    }

    @objc(windowTypeSupportsSizeLock:)
    static func windowTypeSupportsSizeLock(_ windowType: iTermWindowType) -> Bool {
        switch windowType {
        case .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS:
            return true
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return false
        @unknown default:
            return false
        }
    }

    @objc(toggleFullScreenShouldUseLionFullScreen:windowType:isHotKeyWindow:lionStyleFullscreenPreference:)
    static func toggleFullScreenShouldUseLionFullScreen(
        lionFullScreen: Bool,
        windowType: iTermWindowType,
        isHotKeyWindow: Bool,
        lionStyleFullscreenPreference: Bool
    ) -> Bool {
        if lionFullScreen {
            return true
        }
        if windowType == .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN || windowType == .WINDOW_TYPE_ACCESSORY {
            return false
        }
        if isHotKeyWindow {
            return false
        }
        return lionStyleFullscreenPreference
    }

    @objc(tabBarInsetsForCompactWindowShowingWindowNumberLabel:)
    func tabBarInsetsForCompactWindow(showWindowNumberLabel: Bool) -> NSEdgeInsets {
        Self.compactWindowTabBarInsets(
            tabPosition: Self.currentTabPosition(),
            isMacOS26OrLater: Self.isMacOS26OrLater,
            proxyIconWidth: terminal?.contentView?.compactProxyIconWidthIncludingMargin() ?? 0,
            showWindowNumberLabel: showWindowNumberLabel,
            extraSpaceBeforeCompactTopTabBar: CGFloat(iTermAdvancedSettingsModel.extraSpaceBeforeCompactTopTabBar())
        )
    }

    @objc(tabBarInsetsWithTraditionalFullScreen:showWindowNumberLabel:)
    func tabBarInsets(traditionalFullScreen: Bool, showWindowNumberLabel: Bool) -> NSEdgeInsets {
        guard let terminal else { return NSEdgeInsetsZero }
        return Self.tabBarInsets(
            windowType: terminal.windowType(),
            savedWindowType: terminal.savedWindowType(),
            exitingLionFullscreen: terminal.isExitingLionFullscreen,
            anyFullScreen: terminal.anyFullScreen(),
            lionFullScreen: terminal.lionFullScreen(),
            traditionalFullScreen: traditionalFullScreen,
            togglingLionFullScreen: terminal.enteringLionFullscreen(),
            tabStyle: Self.currentTabStyle(),
            tabPosition: Self.currentTabPosition(),
            titleHidden: terminal.window?.titleVisibility == .hidden,
            tabBarControlOnLoan: terminal.contentView?.tabBarControlOnLoan ?? false,
            isMacOS26OrLater: Self.isMacOS26OrLater,
            proxyIconWidth: terminal.contentView?.compactProxyIconWidthIncludingMargin() ?? 0,
            showWindowNumberLabel: showWindowNumberLabel,
            extraSpaceBeforeCompactTopTabBar: CGFloat(iTermAdvancedSettingsModel.extraSpaceBeforeCompactTopTabBar())
        )
    }

    @objc func shouldMoveTabBarToTitlebarAccessoryInLionFullScreen() -> Bool {
        Self.shouldMoveTabBarToTitlebarAccessoryInLionFullScreen(
            tabPosition: Self.currentTabPosition(),
            flashTabBarInFullscreen: iTermPreferences.bool(forKey: kPreferenceKeyFlashTabBarInFullscreen),
            showFullscreenTabBar: iTermPreferences.bool(forKey: kPreferenceKeyShowFullscreenTabBar),
            placeTabsInTitlebarAccessoryInFullScreen: iTermAdvancedSettingsModel.placeTabsInTitlebarAccessoryInFullScreen()
        )
    }

    @objc func shouldShowPermanentFullScreenTabBar() -> Bool {
        guard let terminal else { return false }
        return Self.shouldShowPermanentFullScreenTabBar(
            togglingLionFullScreen: terminal.enteringLionFullscreen(),
            showFullscreenTabBar: iTermPreferences.bool(forKey: kPreferenceKeyShowFullscreenTabBar),
            hideTabBarWhenOneTab: iTermPreferences.bool(forKey: kPreferenceKeyHideTabBar),
            tabCount: terminal.tabs()?.count ?? 0
        )
    }

    @objc(tabBarShouldBeAccessoryWithVisibleEvenWhenOnLoan:)
    func tabBarShouldBeAccessory(visibleEvenWhenOnLoan: Bool) -> Bool {
        guard let terminal else { return false }
        return Self.tabBarShouldBeAccessory(
            windowIsTitled: terminal.window?.styleMask.contains(.titled) ?? false,
            exitingLionFullscreen: terminal.isExitingLionFullscreen,
            lionFullScreen: terminal.lionFullScreen(),
            togglingLionFullScreen: terminal.enteringLionFullscreen(),
            tabBarShouldBeVisibleEvenWhenOnLoan: visibleEvenWhenOnLoan,
            tabPosition: Self.currentTabPosition(),
            tabStyle: Self.currentTabStyle(),
            windowType: terminal.windowType(),
            savedWindowType: terminal.savedWindowType(),
            isMacOS26OrLater: Self.isMacOS26OrLater,
            allowTabbarInTitlebarAccessoryBigSur: iTermAdvancedSettingsModel.allowTabbarInTitlebarAccessoryBigSur(),
            shouldMoveInLionFullScreen: shouldMoveTabBarToTitlebarAccessoryInLionFullScreen()
        )
    }

    // MARK: - Window Chrome Metrics & Style Variable

    static func enableStoplightHotbox(
        windowType: iTermWindowType,
        tabPosition: PSMTabPosition,
        tabBarShouldBeVisible: Bool
    ) -> Bool {
        guard iTermWindowTypeIsCompact(windowType) else {
            return false
        }
        switch tabPosition {
        case .bottomTab:
            return true
        case .topTab:
            return false
        case .leftTab, .rightTab:
            return !tabBarShouldBeVisible
        @unknown default:
            return false
        }
    }

    static func windowNumberLabelShouldBeVisible(
        windowType: iTermWindowType,
        savedWindowType: iTermWindowType,
        exitingLionFullscreen: Bool,
        lionFullScreen: Bool,
        togglingLionFullScreen: Bool,
        tabPosition: PSMTabPosition,
        showWindowNumber: Bool
    ) -> Bool {
        let effectiveWindowType: iTermWindowType
        if exitingLionFullscreen {
            effectiveWindowType = savedWindowType
        } else {
            if lionFullScreen || togglingLionFullScreen {
                return false
            }
            effectiveWindowType = windowType
        }
        if tabPosition == .bottomTab {
            return false
        }
        if !showWindowNumber {
            return false
        }
        return iTermWindowTypeIsCompact(effectiveWindowType)
    }

    static func shouldHaveTallTabBar(
        tabPosition: PSMTabPosition,
        windowType: iTermWindowType,
        savedWindowType: iTermWindowType,
        tabStyle: iTermPreferencesTabStyle
    ) -> Bool {
        if tabPosition == .leftTab || tabPosition == .rightTab {
            return false
        }
        if !iTermWindowTypeIsCompact(windowType) && !iTermWindowTypeIsCompact(savedWindowType) {
            return false
        }
        return tabStyle == .TAB_STYLE_MINIMAL
    }

    static func desiredTabBarHeight(
        tabPosition: PSMTabPosition,
        windowType: iTermWindowType,
        savedWindowType: iTermWindowType,
        tabStyle: iTermPreferencesTabStyle,
        compactMinimalHeight: CGFloat,
        defaultHeight: CGFloat,
        isMacOS26OrLater: Bool,
        useSequoiaStyleTabs: Bool,
        tahoeHorizontalHeight: CGFloat
    ) -> CGFloat {
        if shouldHaveTallTabBar(
            tabPosition: tabPosition,
            windowType: windowType,
            savedWindowType: savedWindowType,
            tabStyle: tabStyle
        ) {
            return compactMinimalHeight
        }
        if iTermWindowTypeIsCompact(windowType) || iTermWindowTypeIsCompact(savedWindowType) {
            return defaultHeight
        }
        if isMacOS26OrLater && !useSequoiaStyleTabs {
            return tahoeHorizontalHeight
        }
        return defaultHeight
    }

    static func stoplightButtonsOffset(
        shouldHaveTallTabBar: Bool,
        compactMinimalHeight: CGFloat
    ) -> CGFloat {
        shouldHaveTallTabBar ? (compactMinimalHeight - 25.0) / 2.0 : 0.0
    }

    static func tabSubtitleShouldBeVisible(
        windowType: iTermWindowType,
        savedWindowType: iTermWindowType,
        exitingLionFullscreen: Bool
    ) -> Bool {
        let effective = exitingLionFullscreen ? savedWindowType : windowType
        return effective != .WINDOW_TYPE_COMPACT && effective != .WINDOW_TYPE_COMPACT_MAXIMIZED
    }

    @objc(windowStyleVariableForWindowType:percentage:)
    static func windowStyleVariable(
        windowType: iTermWindowType,
        percentage: iTermPercentage
    ) -> String {
        switch windowType {
        case .WINDOW_TYPE_NORMAL:
            return "normal"
        case .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN:
            return "non-native full screen"
        case .WINDOW_TYPE_LION_FULL_SCREEN:
            return "native full screen"
        case .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return "compact maximized"
        case .WINDOW_TYPE_MAXIMIZED:
            return "maximized"
        case .WINDOW_TYPE_TOP_PERCENTAGE:
            return percentage.width == 100 ? "full-width top" : "percentage-width top"
        case .WINDOW_TYPE_BOTTOM_PERCENTAGE:
            return percentage.width == 100 ? "full-width bottom" : "percentage-width bottom"
        case .WINDOW_TYPE_LEFT_PERCENTAGE:
            return percentage.height == 100 ? "full-height left" : "percentage-height left"
        case .WINDOW_TYPE_RIGHT_PERCENTAGE:
            return percentage.height == 100 ? "full-height right" : "percentage-height right"
        case .WINDOW_TYPE_BOTTOM_CELLS:
            return "bottom"
        case .WINDOW_TYPE_CENTERED:
            return "centered"
        case .WINDOW_TYPE_TOP_CELLS:
            return "top"
        case .WINDOW_TYPE_LEFT_CELLS:
            return "left"
        case .WINDOW_TYPE_RIGHT_CELLS:
            return "right"
        case .WINDOW_TYPE_NO_TITLE_BAR:
            return "no-title-bar"
        case .WINDOW_TYPE_COMPACT:
            return "compact"
        case .WINDOW_TYPE_ACCESSORY:
            return "accessory"
        @unknown default:
            return "unknown"
        }
    }

    @objc func enableStoplightHotbox() -> Bool {
        guard let terminal else { return false }
        return Self.enableStoplightHotbox(
            windowType: terminal.windowType(),
            tabPosition: Self.currentTabPosition(),
            tabBarShouldBeVisible: terminal.tabBarShouldBeVisible()
        )
    }

    @objc func windowNumberLabelShouldBeVisible() -> Bool {
        guard let terminal else { return false }
        return Self.windowNumberLabelShouldBeVisible(
            windowType: terminal.windowType(),
            savedWindowType: terminal.savedWindowType(),
            exitingLionFullscreen: terminal.isExitingLionFullscreen,
            lionFullScreen: terminal.lionFullScreen(),
            togglingLionFullScreen: terminal.enteringLionFullscreen(),
            tabPosition: Self.currentTabPosition(),
            showWindowNumber: iTermPreferences.bool(forKey: kPreferenceKeyShowWindowNumber)
        )
    }

    @objc func shouldHaveTallTabBar() -> Bool {
        guard let terminal else { return false }
        return Self.shouldHaveTallTabBar(
            tabPosition: Self.currentTabPosition(),
            windowType: terminal.windowType(),
            savedWindowType: terminal.savedWindowType(),
            tabStyle: Self.currentTabStyle()
        )
    }

    @objc func desiredTabBarHeight() -> CGFloat {
        guard let terminal else { return 0 }
        return MainActor.assumeIsolated {
            let tahoeHeight: CGFloat
            if #available(macOS 26, *) {
                tahoeHeight = PSMTahoeTabStyle.horizontalTabBarHeight
            } else {
                tahoeHeight = CGFloat(iTermAdvancedSettingsModel.defaultTabBarHeight())
            }
            return Self.desiredTabBarHeight(
                tabPosition: Self.currentTabPosition(),
                windowType: terminal.windowType(),
                savedWindowType: terminal.savedWindowType(),
                tabStyle: Self.currentTabStyle(),
                compactMinimalHeight: CGFloat(iTermAdvancedSettingsModel.compactMinimalTabBarHeight()),
                defaultHeight: CGFloat(iTermAdvancedSettingsModel.defaultTabBarHeight()),
                isMacOS26OrLater: Self.isMacOS26OrLater,
                useSequoiaStyleTabs: iTermAdvancedSettingsModel.useSequoiaStyleTabs(),
                tahoeHorizontalHeight: tahoeHeight
            )
        }
    }

    @objc func stoplightButtonsOffset() -> CGFloat {
        Self.stoplightButtonsOffset(
            shouldHaveTallTabBar: shouldHaveTallTabBar(),
            compactMinimalHeight: CGFloat(iTermAdvancedSettingsModel.compactMinimalTabBarHeight())
        )
    }

    @objc func tabSubtitleShouldBeVisible() -> Bool {
        guard let terminal else { return false }
        return Self.tabSubtitleShouldBeVisible(
            windowType: terminal.windowType(),
            savedWindowType: terminal.savedWindowType(),
            exitingLionFullscreen: terminal.isExitingLionFullscreen
        )
    }

    static func shouldHaveTitlebarSeparator(
        togglingLionFullScreen: Bool,
        lionFullScreen: Bool,
        tabBarControlOnLoan: Bool,
        tabBarShouldBeVisible: Bool,
        tabPosition: PSMTabPosition
    ) -> Bool {
        if togglingLionFullScreen || lionFullScreen {
            return true
        }
        if tabBarControlOnLoan {
            return false
        }
        if !tabBarShouldBeVisible {
            return true
        }
        switch tabPosition {
        case .topTab:
            return false
        case .leftTab, .rightTab, .bottomTab:
            return true
        @unknown default:
            return true
        }
    }

    @objc func shouldHaveTitlebarSeparator() -> Bool {
        guard let terminal else { return true }
        return MainActor.assumeIsolated {
            Self.shouldHaveTitlebarSeparator(
                togglingLionFullScreen: terminal.enteringLionFullscreen(),
                lionFullScreen: terminal.lionFullScreen(),
                tabBarControlOnLoan: terminal.contentView?.tabBarControlOnLoan ?? false,
                tabBarShouldBeVisible: terminal.contentView?.tabBarShouldBeVisible ?? false,
                tabPosition: Self.currentTabPosition()
            )
        }
    }

    // MARK: - Wave 26 Title Bar, Accessory & Window Menu Policies

    enum WindowMenuUpdateKind: Equatable {
        case shortcutTitle
        case fullScreenWindowTitle
        case none
    }

    static func titleBarFlavor(lionFullScreen: Bool,
                               togglingLionFullScreen: Bool,
                               windowType: iTermWindowType) -> PTYWindowTitleBarFlavor {
        if lionFullScreen || togglingLionFullScreen {
            return .default
        }
        switch windowType {
        case .WINDOW_TYPE_LION_FULL_SCREEN:
            return .default
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_TOP_CELLS:
            return .zeroPoints
        case .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_CENTERED:
            return .onePoint
        @unknown default:
            it_assert(false, "Unexpected window type \(windowType.rawValue)")
            return .default
        }
    }

    static func isWindowDraggable(lionFullScreen: Bool,
                                  togglingLionFullScreen: Bool,
                                  windowType: iTermWindowType) -> Bool {
        if lionFullScreen || togglingLionFullScreen {
            return false
        }
        switch windowType {
        case .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS:
            return false
        case .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_COMPACT_MAXIMIZED,
             .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_ACCESSORY:
            return true
        @unknown default:
            it_assert(false, "Unexpected window type \(windowType.rawValue)")
            return false
        }
    }

    static func shouldHaveShortcutAccessory(themedWindowType: iTermWindowType) -> Bool {
        switch themedWindowType {
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return false
        case .WINDOW_TYPE_LION_FULL_SCREEN,
             .WINDOW_TYPE_MAXIMIZED,
             .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_NORMAL:
            return true
        @unknown default:
            it_assert(false, "Unexpected themed window type \(themedWindowType.rawValue)")
            return false
        }
    }

    static func windowMenuUpdateKind(includeShortcutInWindowsMenu: Bool,
                                     isFullScreen: Bool,
                                     tabStyle: iTermPreferencesTabStyle) -> WindowMenuUpdateKind {
        if includeShortcutInWindowsMenu {
            return .shortcutTitle
        }
        guard isFullScreen else {
            return .none
        }
        switch tabStyle {
        case .TAB_STYLE_MINIMAL,
             .TAB_STYLE_COMPACT:
            return .fullScreenWindowTitle
        case .TAB_STYLE_AUTOMATIC,
             .TAB_STYLE_LIGHT,
             .TAB_STYLE_LIGHT_HIGH_CONTRAST,
             .TAB_STYLE_DARK,
             .TAB_STYLE_DARK_HIGH_CONTRAST:
            return .none
        @unknown default:
            return .none
        }
    }

    static func windowTitleIsVisible(themedWindowType: iTermWindowType,
                                     drawsTitleInPlaceOfTabBar: Bool) -> Bool {
        switch themedWindowType {
        case .WINDOW_TYPE_TOP_PERCENTAGE,
             .WINDOW_TYPE_BOTTOM_PERCENTAGE,
             .WINDOW_TYPE_LEFT_PERCENTAGE,
             .WINDOW_TYPE_RIGHT_PERCENTAGE,
             .WINDOW_TYPE_CENTERED,
             .WINDOW_TYPE_TOP_CELLS,
             .WINDOW_TYPE_BOTTOM_CELLS,
             .WINDOW_TYPE_LEFT_CELLS,
             .WINDOW_TYPE_RIGHT_CELLS,
             .WINDOW_TYPE_NO_TITLE_BAR,
             .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
             .WINDOW_TYPE_LION_FULL_SCREEN:
            return false
        case .WINDOW_TYPE_COMPACT,
             .WINDOW_TYPE_COMPACT_MAXIMIZED:
            return drawsTitleInPlaceOfTabBar
        case .WINDOW_TYPE_ACCESSORY,
             .WINDOW_TYPE_NORMAL,
             .WINDOW_TYPE_MAXIMIZED:
            return true
        @unknown default:
            it_assert(false, "Unexpected themed window type \(themedWindowType.rawValue)")
            return true
        }
    }

    static func canDragByPaneTitleBar(tabCount: Int, windowType: iTermWindowType) -> Bool {
        guard tabCount == 1 else {
            return false
        }
        return windowType == .WINDOW_TYPE_NO_TITLE_BAR
    }

    @objc func ptyWindowTitleBarFlavor() -> PTYWindowTitleBarFlavor {
        guard let terminal else { return .default }
        return Self.titleBarFlavor(
            lionFullScreen: terminal.lionFullScreen(),
            togglingLionFullScreen: terminal.enteringLionFullscreen(),
            windowType: terminal.rawWindowType
        )
    }

    @objc func ptyWindowIsDraggable() -> Bool {
        guard let terminal else { return false }
        return Self.isWindowDraggable(
            lionFullScreen: terminal.lionFullScreen(),
            togglingLionFullScreen: terminal.enteringLionFullscreen(),
            windowType: terminal.rawWindowType
        )
    }

    @objc func shouldHaveShortcutAccessory() -> Bool {
        guard let terminal else { return false }
        RLog("windowType=\(terminal.windowType().rawValue)")
        return Self.shouldHaveShortcutAccessory(themedWindowType: iTermThemedWindowType(terminal.windowType()))
    }

    @objc func addShortcutAccessorViewControllerToTitleBarIfNeeded() {
        RLog("addShortcutAccessorViewControllerToTitleBarIfNeeded")
        guard let terminal else { return }
        guard let controller = terminal.shortcutAccessoryViewController else {
            RLog("Don't already have a shortcut accessory view controller")
            return
        }
        guard let window = terminal.window, window.styleMask.contains(.titled) else {
            RLog("Style mask does not include titled")
            return
        }
        guard let nanny = terminal.titlebarAccessoryNanny else {
            return
        }
        let shouldHave = shouldHaveShortcutAccessory()
        if shouldHave && nanny.viewControllers.contains(controller) {
            RLog("Have one and should have one")
            return
        }
        if shouldHave {
            RLog("Need to add one")
            // Explicitly load the view before adding to avoid miscalculation on maximized windows.
            _ = controller.view
            nanny.add(viewController: controller)
            terminal.updateWindowNumberVisibilityForAccessory()
        }
    }

    @objc func updateWindowMenu() {
        guard let terminal, let window = terminal.window else { return }
        let tabStyle = iTermPreferencesTabStyle(rawValue: iTermPreferences.int(forKey: kPreferenceKeyTabStyle)) ?? .TAB_STYLE_AUTOMATIC
        let kind = Self.windowMenuUpdateKind(
            includeShortcutInWindowsMenu: iTermAdvancedSettingsModel.includeShortcutInWindowsMenu(),
            isFullScreen: terminal.fullScreen(),
            tabStyle: tabStyle
        )
        switch kind {
        case .shortcutTitle:
            DLog("Include shortcut")
            NSApp.changeWindowsItem(window, title: terminal.titleForWindowMenu ?? window.title, filename: false)
        case .fullScreenWindowTitle:
            RLog("Yes - changeWindowsItem \(terminal)")
            NSApp.changeWindowsItem(window, title: window.title, filename: false)
        case .none:
            if !terminal.fullScreen() {
                RLog("No - not fullscreen \(terminal)")
            } else {
                RLog("No - not minimal/compact \(terminal)")
            }
        }
    }

    @objc func windowTitleIsVisible() -> Bool {
        guard let terminal else { return true }
        return Self.windowTitleIsVisible(
            themedWindowType: iTermThemedWindowType(terminal.rawWindowType),
            drawsTitleInPlaceOfTabBar: terminal.rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar()
        )
    }

    @objc func tabCanDragByPaneTitleBar() -> Bool {
        guard let terminal else { return false }
        return Self.canDragByPaneTitleBar(
            tabCount: terminal.tabs()?.count ?? 0,
            windowType: terminal.windowType()
        )
    }

    // MARK: - Wave 30 Division View, Title Place & Decoration Color Policies

    static func shouldShowDivisionView(
        enableDivisionView: Bool,
        tabStyle: iTermPreferencesTabStyle,
        togglingFullScreen: Bool,
        windowIsTitled: Bool,
        titleBarShouldAppearTransparent: Bool,
        anyFullScreen: Bool,
        tabBarVisibleOnTopEvenWhenOnLoan: Bool
    ) -> Bool {
        enableDivisionView &&
            tabStyle != .TAB_STYLE_MINIMAL &&
            !togglingFullScreen &&
            windowIsTitled &&
            !titleBarShouldAppearTransparent &&
            !anyFullScreen &&
            !tabBarVisibleOnTopEvenWhenOnLoan
    }

    static func shouldDrawWindowTitleInPlaceOfTabBar(
        togglingLionFullScreen: Bool,
        anyFullScreen: Bool,
        windowType: iTermWindowType,
        tabBarShouldBeVisible: Bool,
        tabPosition: PSMTabPosition
    ) -> Bool {
        if togglingLionFullScreen || anyFullScreen {
            return false
        }
        if !iTermWindowTypeIsCompact(windowType) {
            return false
        }
        if tabBarShouldBeVisible {
            return false
        }
        return tabPosition == .topTab
    }

    static func shouldUseFirstTabColorForWindowDecoration(
        hasTabColor: Bool,
        fakeWindowTitleBar: Bool,
        treatLeftInsetAsPartOfFirstTab: Bool
    ) -> Bool {
        hasTabColor && fakeWindowTitleBar && treatLeftInsetAsPartOfFirstTab
    }

    @objc func divisionViewShouldBeVisible() -> Bool {
        guard let terminal else { return false }
        let windowIsTitled = MainActor.assumeIsolated {
            terminal.window?.styleMask.contains(.titled) ?? false
        }
        return Self.shouldShowDivisionView(
            enableDivisionView: iTermPreferences.bool(forKey: kPreferenceKeyEnableDivisionView),
            tabStyle: Self.currentTabStyle(),
            togglingFullScreen: terminal.isTogglingFullScreen,
            windowIsTitled: windowIsTitled,
            titleBarShouldAppearTransparent: terminal.titleBarShouldAppearTransparent,
            anyFullScreen: terminal.anyFullScreen(),
            tabBarVisibleOnTopEvenWhenOnLoan: terminal.tabBarVisibleOnTopEvenWhenOnLoan
        )
    }

    @objc func rootTerminalViewShouldDrawWindowTitleInPlaceOfTabBar() -> Bool {
        guard let terminal else { return false }
        return Self.shouldDrawWindowTitleInPlaceOfTabBar(
            togglingLionFullScreen: terminal.togglingLionFullScreen(),
            anyFullScreen: terminal.anyFullScreen(),
            windowType: terminal.windowType(),
            tabBarShouldBeVisible: terminal.tabBarShouldBeVisible(),
            tabPosition: Self.currentTabPosition()
        )
    }

    @MainActor
    @objc func windowDecorationColor() -> NSColor? {
        guard let terminal,
              let contentView = terminal.contentView,
              let tabBarControl = contentView.tabBarControl else {
            return nil
        }
        let style = tabBarControl.style
        let tabView = contentView.tabView
        let selectedIndex = tabView?.selectedTabViewItem.map { tabView?.indexOfTabViewItem($0) ?? NSNotFound } ?? NSNotFound
        let fakeWindowTitleBar = (selectedIndex == 0 && !terminal.tabBarAlwaysVisible)
        let tabColor = terminal.currentSession()?.tabColor
        if Self.shouldUseFirstTabColorForWindowDecoration(
            hasTabColor: tabColor != nil,
            fakeWindowTitleBar: fakeWindowTitleBar,
            treatLeftInsetAsPartOfFirstTab: iTermAdvancedSettingsModel.minimalTabStyleTreatLeftInsetAsPartOfFirstTab()
        ), let firstCell = tabBarControl.cells().firstObject as? PSMTabBarCell {
            return style.textColor(for: firstCell)
        }
        let mainAndActive = (terminal.window?.isMainWindow == true) && NSApp.isActive
        let color = style.textColorDefaultSelected(
            mainAndActive,
            backgroundColor: fakeWindowTitleBar ? tabColor : nil,
            windowIsMainAndAppIsActive: mainAndActive
        )
        return mainAndActive ? color.withAlphaComponent(0.65) : color
    }

    // MARK: - Wave 35 Pure Policies

    static func shouldShowInlineProgressBar(
        isFullScreenOrToggling: Bool,
        shouldShowPermanentFullScreenTabBar: Bool,
        tabBarShouldBeVisible: Bool
    ) -> Bool {
        return isFullScreenOrToggling ? shouldShowPermanentFullScreenTabBar : tabBarShouldBeVisible
    }

    static func shouldUseSeparateStatusbarsPerPane(
        preferenceEnabled: Bool,
        isTmuxTab: Bool
    ) -> Bool {
        return preferenceEnabled && !isTmuxTab
    }

    static func shouldActivateAppOnActiveSpaceChange(
        isUIElement: Bool,
        isAppActive: Bool,
        isLionFullScreen: Bool,
        isOnActiveSpace: Bool
    ) -> Bool {
        return isUIElement && !isAppActive && isLionFullScreen && isOnActiveSpace
    }

    // MARK: - Wave 36 Pure Policies

    static func tabBarShouldBeVisibleEvenWhenOnLoan(
        togglingLionFullScreen: Bool,
        lionFullScreen: Bool,
        contentViewTabBarShouldBeVisibleEvenWhenOnLoan: Bool
    ) -> Bool {
        if togglingLionFullScreen || lionFullScreen {
            return true
        }
        return contentViewTabBarShouldBeVisibleEvenWhenOnLoan
    }

    static func tabBarShouldBeVisible(
        togglingLionFullScreen: Bool,
        lionFullScreen: Bool,
        tabBarControlOnLoan: Bool,
        contentViewTabBarShouldBeVisible: Bool
    ) -> Bool {
        if togglingLionFullScreen || lionFullScreen {
            return true
        }
        if tabBarControlOnLoan {
            return false
        }
        return contentViewTabBarShouldBeVisible
    }

    static func scrollerStyle(
        anyFullScreen: Bool,
        preferredStyle: NSScroller.Style
    ) -> NSScroller.Style {
        return anyFullScreen ? .overlay : preferredStyle
    }

    static func fullScreenTabBarAccessoryOverlapsContent(
        styleMask: NSWindow.StyleMask
    ) -> Bool {
        return styleMask.contains(.fullSizeContentView)
    }

    static func shouldPlaceStatusBarOutsideTabview(
        useSeparateStatusbarsPerPane: Bool,
        hasCurrentSessionStatusBar: Bool
    ) -> Bool {
        return !useSeparateStatusbarsPerPane && hasCurrentSessionStatusBar
    }

    static func shouldCompensateForDisappearingTabBarAccessory(
        tabBarShouldBeAccessory: Bool,
        tabBarControlOnLoan: Bool
    ) -> Bool {
        return !tabBarShouldBeAccessory && tabBarControlOnLoan
    }
}
