//
//  TerminalWindowBorderAndChromeCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class TerminalWindowBorderAndChromeCoordinatorTests: XCTestCase {
    func testShouldRevealStandardWindowButtons() {
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldRevealStandardWindowButtons(
            enteringLionFullscreen: true,
            exitingLionFullscreen: false,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            windowType: .WINDOW_TYPE_COMPACT
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldRevealStandardWindowButtons(
            enteringLionFullscreen: false,
            exitingLionFullscreen: true,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            windowType: .WINDOW_TYPE_LION_FULL_SCREEN
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldRevealStandardWindowButtons(
            enteringLionFullscreen: false,
            exitingLionFullscreen: false,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            windowType: .WINDOW_TYPE_COMPACT
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldRevealStandardWindowButtons(
            enteringLionFullscreen: false,
            exitingLionFullscreen: false,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            windowType: .WINDOW_TYPE_MAXIMIZED
        ))
    }

    func testShouldDrawStoplightButtons() {
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldDrawStoplightButtons(
            enteringLionFullscreen: true,
            exitingLionFullscreen: false,
            anyFullScreen: true,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            windowType: .WINDOW_TYPE_COMPACT,
            tabPosition: .topTab
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldDrawStoplightButtons(
            enteringLionFullscreen: false,
            exitingLionFullscreen: true,
            anyFullScreen: false,
            savedWindowType: .WINDOW_TYPE_COMPACT_MAXIMIZED,
            windowType: .WINDOW_TYPE_NORMAL,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldDrawStoplightButtons(
            enteringLionFullscreen: false,
            exitingLionFullscreen: true,
            anyFullScreen: false,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            windowType: .WINDOW_TYPE_NORMAL,
            tabPosition: .bottomTab
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldDrawStoplightButtons(
            enteringLionFullscreen: false,
            exitingLionFullscreen: false,
            anyFullScreen: false,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            windowType: .WINDOW_TYPE_COMPACT,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldDrawStoplightButtons(
            enteringLionFullscreen: false,
            exitingLionFullscreen: false,
            anyFullScreen: true,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            windowType: .WINDOW_TYPE_COMPACT,
            tabPosition: .topTab
        ))
    }

    func testTabBarBackingAndTopEmptyArea() {
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldLeaveEmptyAreaAtTop(
            hasFullSizeContentView: true,
            anyFullScreen: false,
            tabPosition: .bottomTab,
            tabBarShouldBeAccessory: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldLeaveEmptyAreaAtTop(
            hasFullSizeContentView: false,
            anyFullScreen: true,
            tabPosition: .topTab,
            tabBarShouldBeAccessory: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldLeaveEmptyAreaAtTop(
            hasFullSizeContentView: false,
            anyFullScreen: true,
            tabPosition: .topTab,
            tabBarShouldBeAccessory: true
        ))

        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldHideTabBarBacking(
            hasFullSizeContentView: true,
            drawsWindowTitleInPlaceOfTabBar: true,
            anyFullScreen: false,
            tabStyle: .TAB_STYLE_DARK
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldHideTabBarBacking(
            hasFullSizeContentView: true,
            drawsWindowTitleInPlaceOfTabBar: true,
            anyFullScreen: false,
            tabStyle: .TAB_STYLE_MINIMAL
        ))
    }

    func testWindowSizeViewDetailString() {
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.windowSizeViewDetailString(
                windowType: .WINDOW_TYPE_NORMAL,
                sizeLocked: true,
                windowTypeSupportsSizeLock: true
            ),
            "Window size locked"
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.windowSizeViewDetailString(
                windowType: .WINDOW_TYPE_MAXIMIZED,
                sizeLocked: false,
                windowTypeSupportsSizeLock: false
            ),
            "Fixed-size window"
        )
        XCTAssertNil(
            TerminalWindowBorderAndChromeCoordinator.windowSizeViewDetailString(
                windowType: .WINDOW_TYPE_NORMAL,
                sizeLocked: false,
                windowTypeSupportsSizeLock: true
            )
        )
    }

    func testBorderPolicies() {
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldShowBorder(
            preferenceEnabled: false,
            anyPaneIsTransparent: true,
            bordersOnlyInLightMode: false,
            isDark: false
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldShowBorder(
            preferenceEnabled: true,
            anyPaneIsTransparent: true,
            bordersOnlyInLightMode: true,
            isDark: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldShowBorder(
            preferenceEnabled: true,
            anyPaneIsTransparent: false,
            bordersOnlyInLightMode: true,
            isDark: true
        ))

        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.haveLeftBorder(
            shouldShowBorder: true,
            anyFullScreen: false,
            windowType: .WINDOW_TYPE_NORMAL,
            tabPosition: .leftTab,
            tabBarVisible: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.haveBottomBorder(
            shouldShowBorder: true,
            anyFullScreen: false,
            windowType: .WINDOW_TYPE_NORMAL,
            tabPosition: .bottomTab,
            tabBarVisible: false
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.haveTopBorder(
            shouldShowBorder: true,
            windowType: .WINDOW_TYPE_COMPACT,
            tabPosition: .topTab,
            tabBarVisible: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.haveTopBorder(
            shouldShowBorder: true,
            windowType: .WINDOW_TYPE_NO_TITLE_BAR,
            tabPosition: .topTab,
            tabBarVisible: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.haveRightBorder(
            hasRightBorderIgnoringScrollBar: true,
            isLegacyScroller: true,
            scrollbarShouldBeVisible: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.haveRightBorder(
            hasRightBorderIgnoringScrollBar: true,
            isLegacyScroller: false,
            scrollbarShouldBeVisible: true
        ))
    }

    func testFieldEditorCachingAndClear() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowBorderAndChromeCoordinator(terminal: terminal)
        var calls = 0
        let first = coordinator.fieldEditor {
            calls += 1
            return NSTextView()
        }
        let second = coordinator.fieldEditor {
            calls += 1
            return NSTextView()
        }
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(first === second)
        XCTAssertTrue(first.isFieldEditor)

        coordinator.clearFieldEditor()
        let third = coordinator.fieldEditor {
            calls += 1
            return NSTextView()
        }
        XCTAssertEqual(calls, 2)
        XCTAssertFalse(first === third)
    }

    func testTabBarInsetsForRegularAndCompactWindows() {
        let regularZero = TerminalWindowBorderAndChromeCoordinator.tabBarInsets(
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            exitingLionFullscreen: false,
            anyFullScreen: false,
            lionFullScreen: false,
            traditionalFullScreen: false,
            togglingLionFullScreen: false,
            tabStyle: .TAB_STYLE_LIGHT,
            tabPosition: .topTab,
            titleHidden: false,
            tabBarControlOnLoan: false,
            isMacOS26OrLater: false,
            proxyIconWidth: 0,
            showWindowNumberLabel: false,
            extraSpaceBeforeCompactTopTabBar: 0
        )
        XCTAssertEqual(regularZero.top, 0)
        XCTAssertEqual(regularZero.left, 0)
        XCTAssertEqual(regularZero.bottom, 0)
        XCTAssertEqual(regularZero.right, 0)

        let minimalTahoe = TerminalWindowBorderAndChromeCoordinator.tabBarInsets(
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            exitingLionFullscreen: false,
            anyFullScreen: false,
            lionFullScreen: false,
            traditionalFullScreen: false,
            togglingLionFullScreen: false,
            tabStyle: .TAB_STYLE_MINIMAL,
            tabPosition: .topTab,
            titleHidden: true,
            tabBarControlOnLoan: false,
            isMacOS26OrLater: true,
            proxyIconWidth: 0,
            showWindowNumberLabel: false,
            extraSpaceBeforeCompactTopTabBar: 0
        )
        XCTAssertEqual(minimalTahoe.top, 0)
        XCTAssertEqual(minimalTahoe.bottom, 0)

        let topHiddenTitle = TerminalWindowBorderAndChromeCoordinator.tabBarInsets(
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            exitingLionFullscreen: false,
            anyFullScreen: false,
            lionFullScreen: false,
            traditionalFullScreen: false,
            togglingLionFullScreen: false,
            tabStyle: .TAB_STYLE_LIGHT,
            tabPosition: .topTab,
            titleHidden: true,
            tabBarControlOnLoan: false,
            isMacOS26OrLater: true,
            proxyIconWidth: 0,
            showWindowNumberLabel: false,
            extraSpaceBeforeCompactTopTabBar: 0
        )
        XCTAssertEqual(topHiddenTitle.top, 4.5, accuracy: 0.001)
        XCTAssertEqual(topHiddenTitle.bottom, 3.5, accuracy: 0.001)
        XCTAssertEqual(topHiddenTitle.left, 8, accuracy: 0.001)
        XCTAssertEqual(topHiddenTitle.right, 8, accuracy: 0.001)

        let bottomWindowed = TerminalWindowBorderAndChromeCoordinator.tabBarInsets(
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            exitingLionFullscreen: false,
            anyFullScreen: false,
            lionFullScreen: false,
            traditionalFullScreen: false,
            togglingLionFullScreen: false,
            tabStyle: .TAB_STYLE_DARK,
            tabPosition: .bottomTab,
            titleHidden: true,
            tabBarControlOnLoan: false,
            isMacOS26OrLater: true,
            proxyIconWidth: 0,
            showWindowNumberLabel: false,
            extraSpaceBeforeCompactTopTabBar: 0
        )
        XCTAssertEqual(bottomWindowed.top, 7.0, accuracy: 0.001)
        XCTAssertEqual(bottomWindowed.bottom, 1.0, accuracy: 0.001)

        let lionLoaned = TerminalWindowBorderAndChromeCoordinator.tabBarInsets(
            windowType: .WINDOW_TYPE_LION_FULL_SCREEN,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            exitingLionFullscreen: false,
            anyFullScreen: true,
            lionFullScreen: true,
            traditionalFullScreen: false,
            togglingLionFullScreen: false,
            tabStyle: .TAB_STYLE_LIGHT,
            tabPosition: .topTab,
            titleHidden: false,
            tabBarControlOnLoan: true,
            isMacOS26OrLater: true,
            proxyIconWidth: 0,
            showWindowNumberLabel: false,
            extraSpaceBeforeCompactTopTabBar: 0
        )
        XCTAssertEqual(lionLoaned.top, 3.5, accuracy: 0.001)
        XCTAssertEqual(lionLoaned.bottom, 4.5, accuracy: 0.001)

        let compactTop = TerminalWindowBorderAndChromeCoordinator.compactWindowTabBarInsets(
            tabPosition: .topTab,
            isMacOS26OrLater: true,
            proxyIconWidth: 16,
            showWindowNumberLabel: false,
            extraSpaceBeforeCompactTopTabBar: 5
        )
        XCTAssertEqual(compactTop.left, 78 + 16 + 4 + 5, accuracy: 0.001)
        XCTAssertEqual(compactTop.top, 0)

        let compactLeft = TerminalWindowBorderAndChromeCoordinator.compactWindowTabBarInsets(
            tabPosition: .leftTab,
            isMacOS26OrLater: false,
            proxyIconWidth: 0,
            showWindowNumberLabel: false,
            extraSpaceBeforeCompactTopTabBar: 0
        )
        XCTAssertEqual(compactLeft.top, 24)
        XCTAssertEqual(compactLeft.left, 0)
    }

    func testAccessoryFullscreenAndSizeLockPolicies() {
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldMoveTabBarToTitlebarAccessoryInLionFullScreen(
            tabPosition: .bottomTab,
            flashTabBarInFullscreen: false,
            showFullscreenTabBar: true,
            placeTabsInTitlebarAccessoryInFullScreen: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldMoveTabBarToTitlebarAccessoryInLionFullScreen(
            tabPosition: .topTab,
            flashTabBarInFullscreen: true,
            showFullscreenTabBar: false,
            placeTabsInTitlebarAccessoryInFullScreen: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldMoveTabBarToTitlebarAccessoryInLionFullScreen(
            tabPosition: .topTab,
            flashTabBarInFullscreen: false,
            showFullscreenTabBar: true,
            placeTabsInTitlebarAccessoryInFullScreen: true
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldShowPermanentFullScreenTabBar(
            togglingLionFullScreen: true,
            showFullscreenTabBar: false,
            hideTabBarWhenOneTab: true,
            tabCount: 1
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldShowPermanentFullScreenTabBar(
            togglingLionFullScreen: false,
            showFullscreenTabBar: true,
            hideTabBarWhenOneTab: true,
            tabCount: 1
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldShowPermanentFullScreenTabBar(
            togglingLionFullScreen: false,
            showFullscreenTabBar: true,
            hideTabBarWhenOneTab: true,
            tabCount: 2
        ))

        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeAccessory(
            windowIsTitled: false,
            exitingLionFullscreen: false,
            lionFullScreen: false,
            togglingLionFullScreen: false,
            tabBarShouldBeVisibleEvenWhenOnLoan: true,
            tabPosition: .topTab,
            tabStyle: .TAB_STYLE_LIGHT,
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            isMacOS26OrLater: true,
            allowTabbarInTitlebarAccessoryBigSur: false,
            shouldMoveInLionFullScreen: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeAccessory(
            windowIsTitled: true,
            exitingLionFullscreen: false,
            lionFullScreen: false,
            togglingLionFullScreen: false,
            tabBarShouldBeVisibleEvenWhenOnLoan: true,
            tabPosition: .topTab,
            tabStyle: .TAB_STYLE_LIGHT,
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            isMacOS26OrLater: true,
            allowTabbarInTitlebarAccessoryBigSur: false,
            shouldMoveInLionFullScreen: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeAccessory(
            windowIsTitled: true,
            exitingLionFullscreen: false,
            lionFullScreen: false,
            togglingLionFullScreen: false,
            tabBarShouldBeVisibleEvenWhenOnLoan: true,
            tabPosition: .topTab,
            tabStyle: .TAB_STYLE_COMPACT,
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            isMacOS26OrLater: true,
            allowTabbarInTitlebarAccessoryBigSur: true,
            shouldMoveInLionFullScreen: true
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.windowTypeSupportsSizeLock(.WINDOW_TYPE_NORMAL))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowTypeSupportsSizeLock(.WINDOW_TYPE_LION_FULL_SCREEN))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowTypeSupportsSizeLock(.WINDOW_TYPE_MAXIMIZED))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.toggleFullScreenShouldUseLionFullScreen(
            lionFullScreen: true,
            windowType: .WINDOW_TYPE_ACCESSORY,
            isHotKeyWindow: true,
            lionStyleFullscreenPreference: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.toggleFullScreenShouldUseLionFullScreen(
            lionFullScreen: false,
            windowType: .WINDOW_TYPE_NORMAL,
            isHotKeyWindow: true,
            lionStyleFullscreenPreference: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.toggleFullScreenShouldUseLionFullScreen(
            lionFullScreen: false,
            windowType: .WINDOW_TYPE_NORMAL,
            isHotKeyWindow: false,
            lionStyleFullscreenPreference: true
        ))
    }

    func testEnableStoplightHotbox() {
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.enableStoplightHotbox(
            windowType: .WINDOW_TYPE_NORMAL,
            tabPosition: .bottomTab,
            tabBarShouldBeVisible: false
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.enableStoplightHotbox(
            windowType: .WINDOW_TYPE_COMPACT,
            tabPosition: .bottomTab,
            tabBarShouldBeVisible: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.enableStoplightHotbox(
            windowType: .WINDOW_TYPE_COMPACT,
            tabPosition: .topTab,
            tabBarShouldBeVisible: false
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.enableStoplightHotbox(
            windowType: .WINDOW_TYPE_COMPACT_MAXIMIZED,
            tabPosition: .leftTab,
            tabBarShouldBeVisible: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.enableStoplightHotbox(
            windowType: .WINDOW_TYPE_COMPACT,
            tabPosition: .rightTab,
            tabBarShouldBeVisible: true
        ))
    }

    func testWindowNumberLabelShouldBeVisible() {
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.windowNumberLabelShouldBeVisible(
            windowType: .WINDOW_TYPE_LION_FULL_SCREEN,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            exitingLionFullscreen: true,
            lionFullScreen: true,
            togglingLionFullScreen: false,
            tabPosition: .topTab,
            showWindowNumber: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowNumberLabelShouldBeVisible(
            windowType: .WINDOW_TYPE_COMPACT,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            exitingLionFullscreen: false,
            lionFullScreen: true,
            togglingLionFullScreen: false,
            tabPosition: .topTab,
            showWindowNumber: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowNumberLabelShouldBeVisible(
            windowType: .WINDOW_TYPE_COMPACT,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            exitingLionFullscreen: false,
            lionFullScreen: false,
            togglingLionFullScreen: true,
            tabPosition: .topTab,
            showWindowNumber: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowNumberLabelShouldBeVisible(
            windowType: .WINDOW_TYPE_COMPACT,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            exitingLionFullscreen: false,
            lionFullScreen: false,
            togglingLionFullScreen: false,
            tabPosition: .bottomTab,
            showWindowNumber: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowNumberLabelShouldBeVisible(
            windowType: .WINDOW_TYPE_COMPACT,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            exitingLionFullscreen: false,
            lionFullScreen: false,
            togglingLionFullScreen: false,
            tabPosition: .topTab,
            showWindowNumber: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowNumberLabelShouldBeVisible(
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            exitingLionFullscreen: false,
            lionFullScreen: false,
            togglingLionFullScreen: false,
            tabPosition: .topTab,
            showWindowNumber: true
        ))
    }

    func testTallTabBarDesiredHeightAndStoplightOffset() {
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldHaveTallTabBar(
            tabPosition: .topTab,
            windowType: .WINDOW_TYPE_COMPACT,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            tabStyle: .TAB_STYLE_MINIMAL
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldHaveTallTabBar(
            tabPosition: .leftTab,
            windowType: .WINDOW_TYPE_COMPACT,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            tabStyle: .TAB_STYLE_MINIMAL
        ))
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.desiredTabBarHeight(
                tabPosition: .topTab,
                windowType: .WINDOW_TYPE_COMPACT,
                savedWindowType: .WINDOW_TYPE_NORMAL,
                tabStyle: .TAB_STYLE_MINIMAL,
                compactMinimalHeight: 37,
                defaultHeight: 24,
                isMacOS26OrLater: true,
                useSequoiaStyleTabs: false,
                tahoeHorizontalHeight: 30
            ),
            37
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.stoplightButtonsOffset(
                shouldHaveTallTabBar: true,
                compactMinimalHeight: 37
            ),
            6
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.stoplightButtonsOffset(
                shouldHaveTallTabBar: false,
                compactMinimalHeight: 37
            ),
            0
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.desiredTabBarHeight(
                tabPosition: .topTab,
                windowType: .WINDOW_TYPE_COMPACT,
                savedWindowType: .WINDOW_TYPE_NORMAL,
                tabStyle: .TAB_STYLE_DARK,
                compactMinimalHeight: 37,
                defaultHeight: 24,
                isMacOS26OrLater: true,
                useSequoiaStyleTabs: false,
                tahoeHorizontalHeight: 30
            ),
            24
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.desiredTabBarHeight(
                tabPosition: .topTab,
                windowType: .WINDOW_TYPE_NORMAL,
                savedWindowType: .WINDOW_TYPE_NORMAL,
                tabStyle: .TAB_STYLE_DARK,
                compactMinimalHeight: 37,
                defaultHeight: 24,
                isMacOS26OrLater: true,
                useSequoiaStyleTabs: false,
                tahoeHorizontalHeight: 30
            ),
            30
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.desiredTabBarHeight(
                tabPosition: .topTab,
                windowType: .WINDOW_TYPE_NORMAL,
                savedWindowType: .WINDOW_TYPE_NORMAL,
                tabStyle: .TAB_STYLE_DARK,
                compactMinimalHeight: 37,
                defaultHeight: 24,
                isMacOS26OrLater: true,
                useSequoiaStyleTabs: true,
                tahoeHorizontalHeight: 30
            ),
            24
        )
    }

    func testTabSubtitleShouldBeVisible() {
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.tabSubtitleShouldBeVisible(
            windowType: .WINDOW_TYPE_COMPACT,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            exitingLionFullscreen: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.tabSubtitleShouldBeVisible(
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_COMPACT_MAXIMIZED,
            exitingLionFullscreen: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.tabSubtitleShouldBeVisible(
            windowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            exitingLionFullscreen: false
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.tabSubtitleShouldBeVisible(
            windowType: .WINDOW_TYPE_COMPACT,
            savedWindowType: .WINDOW_TYPE_LION_FULL_SCREEN,
            exitingLionFullscreen: true
        ))
    }

    func testWindowStyleVariableForAllWindowTypes() {
        let cases: [(iTermWindowType, iTermPercentage, String)] = [
            (.WINDOW_TYPE_NORMAL, iTermPercentage(width: -1, height: -1), "normal"),
            (.WINDOW_TYPE_TRADITIONAL_FULL_SCREEN, iTermPercentage(width: -1, height: -1), "non-native full screen"),
            (.WINDOW_TYPE_LION_FULL_SCREEN, iTermPercentage(width: -1, height: -1), "native full screen"),
            (.WINDOW_TYPE_COMPACT_MAXIMIZED, iTermPercentage(width: -1, height: -1), "compact maximized"),
            (.WINDOW_TYPE_MAXIMIZED, iTermPercentage(width: -1, height: -1), "maximized"),
            (.WINDOW_TYPE_TOP_PERCENTAGE, iTermPercentage(width: 100, height: -1), "full-width top"),
            (.WINDOW_TYPE_TOP_PERCENTAGE, iTermPercentage(width: 60, height: -1), "percentage-width top"),
            (.WINDOW_TYPE_BOTTOM_PERCENTAGE, iTermPercentage(width: 100, height: -1), "full-width bottom"),
            (.WINDOW_TYPE_BOTTOM_PERCENTAGE, iTermPercentage(width: 75, height: -1), "percentage-width bottom"),
            (.WINDOW_TYPE_LEFT_PERCENTAGE, iTermPercentage(width: -1, height: 100), "full-height left"),
            (.WINDOW_TYPE_LEFT_PERCENTAGE, iTermPercentage(width: -1, height: 50), "percentage-height left"),
            (.WINDOW_TYPE_RIGHT_PERCENTAGE, iTermPercentage(width: -1, height: 100), "full-height right"),
            (.WINDOW_TYPE_RIGHT_PERCENTAGE, iTermPercentage(width: -1, height: 80), "percentage-height right"),
            (.WINDOW_TYPE_BOTTOM_CELLS, iTermPercentage(width: -1, height: -1), "bottom"),
            (.WINDOW_TYPE_CENTERED, iTermPercentage(width: -1, height: -1), "centered"),
            (.WINDOW_TYPE_TOP_CELLS, iTermPercentage(width: -1, height: -1), "top"),
            (.WINDOW_TYPE_LEFT_CELLS, iTermPercentage(width: -1, height: -1), "left"),
            (.WINDOW_TYPE_RIGHT_CELLS, iTermPercentage(width: -1, height: -1), "right"),
            (.WINDOW_TYPE_NO_TITLE_BAR, iTermPercentage(width: -1, height: -1), "no-title-bar"),
            (.WINDOW_TYPE_COMPACT, iTermPercentage(width: -1, height: -1), "compact"),
            (.WINDOW_TYPE_ACCESSORY, iTermPercentage(width: -1, height: -1), "accessory")
        ]
        for (type, pct, expected) in cases {
            XCTAssertEqual(
                TerminalWindowBorderAndChromeCoordinator.windowStyleVariable(windowType: type, percentage: pct),
                expected
            )
        }
    }

    func testShouldHaveTitlebarSeparator() {
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldHaveTitlebarSeparator(
            togglingLionFullScreen: true,
            lionFullScreen: false,
            tabBarControlOnLoan: true,
            tabBarShouldBeVisible: true,
            tabPosition: .topTab
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldHaveTitlebarSeparator(
            togglingLionFullScreen: false,
            lionFullScreen: true,
            tabBarControlOnLoan: true,
            tabBarShouldBeVisible: true,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldHaveTitlebarSeparator(
            togglingLionFullScreen: false,
            lionFullScreen: false,
            tabBarControlOnLoan: true,
            tabBarShouldBeVisible: false,
            tabPosition: .bottomTab
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldHaveTitlebarSeparator(
            togglingLionFullScreen: false,
            lionFullScreen: false,
            tabBarControlOnLoan: false,
            tabBarShouldBeVisible: false,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldHaveTitlebarSeparator(
            togglingLionFullScreen: false,
            lionFullScreen: false,
            tabBarControlOnLoan: false,
            tabBarShouldBeVisible: true,
            tabPosition: .topTab
        ))
        for pos: PSMTabPosition in [.leftTab, .rightTab, .bottomTab] {
            XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldHaveTitlebarSeparator(
                togglingLionFullScreen: false,
                lionFullScreen: false,
                tabBarControlOnLoan: false,
                tabBarShouldBeVisible: true,
                tabPosition: pos
            ))
        }
    }

    func testWave26TitleBarDraggableAccessoryMenuAndTitleVisibilityPolicies() {
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.titleBarFlavor(
                lionFullScreen: true, togglingLionFullScreen: false, windowType: .WINDOW_TYPE_TOP_PERCENTAGE
            ),
            .default
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.titleBarFlavor(
                lionFullScreen: false, togglingLionFullScreen: true, windowType: .WINDOW_TYPE_NORMAL
            ),
            .default
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.titleBarFlavor(
                lionFullScreen: false, togglingLionFullScreen: false, windowType: .WINDOW_TYPE_TOP_PERCENTAGE
            ),
            .zeroPoints
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.titleBarFlavor(
                lionFullScreen: false, togglingLionFullScreen: false, windowType: .WINDOW_TYPE_TOP_CELLS
            ),
            .zeroPoints
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.titleBarFlavor(
                lionFullScreen: false, togglingLionFullScreen: false, windowType: .WINDOW_TYPE_NORMAL
            ),
            .onePoint
        )

        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.isWindowDraggable(
            lionFullScreen: true, togglingLionFullScreen: false, windowType: .WINDOW_TYPE_NORMAL
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.isWindowDraggable(
            lionFullScreen: false, togglingLionFullScreen: false, windowType: .WINDOW_TYPE_TOP_PERCENTAGE
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.isWindowDraggable(
            lionFullScreen: false, togglingLionFullScreen: false, windowType: .WINDOW_TYPE_NORMAL
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.isWindowDraggable(
            lionFullScreen: false, togglingLionFullScreen: false, windowType: .WINDOW_TYPE_COMPACT
        ))

        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldHaveShortcutAccessory(themedWindowType: .WINDOW_TYPE_COMPACT))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldHaveShortcutAccessory(themedWindowType: .WINDOW_TYPE_NO_TITLE_BAR))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldHaveShortcutAccessory(themedWindowType: .WINDOW_TYPE_NORMAL))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldHaveShortcutAccessory(themedWindowType: .WINDOW_TYPE_LION_FULL_SCREEN))

        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.windowMenuUpdateKind(
                includeShortcutInWindowsMenu: true, isFullScreen: false, tabStyle: .TAB_STYLE_LIGHT
            ),
            .shortcutTitle
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.windowMenuUpdateKind(
                includeShortcutInWindowsMenu: false, isFullScreen: false, tabStyle: .TAB_STYLE_MINIMAL
            ),
            .none
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.windowMenuUpdateKind(
                includeShortcutInWindowsMenu: false, isFullScreen: true, tabStyle: .TAB_STYLE_MINIMAL
            ),
            .fullScreenWindowTitle
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.windowMenuUpdateKind(
                includeShortcutInWindowsMenu: false, isFullScreen: true, tabStyle: .TAB_STYLE_DARK
            ),
            .none
        )

        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowTitleIsVisible(
            themedWindowType: .WINDOW_TYPE_LION_FULL_SCREEN, drawsTitleInPlaceOfTabBar: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.windowTitleIsVisible(
            themedWindowType: .WINDOW_TYPE_COMPACT, drawsTitleInPlaceOfTabBar: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.windowTitleIsVisible(
            themedWindowType: .WINDOW_TYPE_COMPACT, drawsTitleInPlaceOfTabBar: false
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.windowTitleIsVisible(
            themedWindowType: .WINDOW_TYPE_NORMAL, drawsTitleInPlaceOfTabBar: false
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.canDragByPaneTitleBar(tabCount: 1, windowType: .WINDOW_TYPE_NO_TITLE_BAR))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.canDragByPaneTitleBar(tabCount: 2, windowType: .WINDOW_TYPE_NO_TITLE_BAR))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.canDragByPaneTitleBar(tabCount: 1, windowType: .WINDOW_TYPE_NORMAL))
    }

    func testWave30DivisionViewTitlePlaceAndDecorationColorPolicies() {
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldShowDivisionView(
            enableDivisionView: true,
            tabStyle: .TAB_STYLE_DARK,
            togglingFullScreen: false,
            windowIsTitled: true,
            titleBarShouldAppearTransparent: false,
            anyFullScreen: false,
            tabBarVisibleOnTopEvenWhenOnLoan: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldShowDivisionView(
            enableDivisionView: true,
            tabStyle: .TAB_STYLE_MINIMAL,
            togglingFullScreen: false,
            windowIsTitled: true,
            titleBarShouldAppearTransparent: false,
            anyFullScreen: false,
            tabBarVisibleOnTopEvenWhenOnLoan: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldShowDivisionView(
            enableDivisionView: true,
            tabStyle: .TAB_STYLE_DARK,
            togglingFullScreen: false,
            windowIsTitled: true,
            titleBarShouldAppearTransparent: false,
            anyFullScreen: false,
            tabBarVisibleOnTopEvenWhenOnLoan: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldShowDivisionView(
            enableDivisionView: false,
            tabStyle: .TAB_STYLE_DARK,
            togglingFullScreen: false,
            windowIsTitled: true,
            titleBarShouldAppearTransparent: false,
            anyFullScreen: false,
            tabBarVisibleOnTopEvenWhenOnLoan: false
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldDrawWindowTitleInPlaceOfTabBar(
            togglingLionFullScreen: false,
            anyFullScreen: false,
            windowType: .WINDOW_TYPE_COMPACT,
            tabBarShouldBeVisible: false,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldDrawWindowTitleInPlaceOfTabBar(
            togglingLionFullScreen: true,
            anyFullScreen: false,
            windowType: .WINDOW_TYPE_COMPACT,
            tabBarShouldBeVisible: false,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldDrawWindowTitleInPlaceOfTabBar(
            togglingLionFullScreen: false,
            anyFullScreen: true,
            windowType: .WINDOW_TYPE_COMPACT,
            tabBarShouldBeVisible: false,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldDrawWindowTitleInPlaceOfTabBar(
            togglingLionFullScreen: false,
            anyFullScreen: false,
            windowType: .WINDOW_TYPE_NORMAL,
            tabBarShouldBeVisible: false,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldDrawWindowTitleInPlaceOfTabBar(
            togglingLionFullScreen: false,
            anyFullScreen: false,
            windowType: .WINDOW_TYPE_COMPACT,
            tabBarShouldBeVisible: true,
            tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldDrawWindowTitleInPlaceOfTabBar(
            togglingLionFullScreen: false,
            anyFullScreen: false,
            windowType: .WINDOW_TYPE_COMPACT,
            tabBarShouldBeVisible: false,
            tabPosition: .bottomTab
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldUseFirstTabColorForWindowDecoration(
            hasTabColor: true,
            fakeWindowTitleBar: true,
            treatLeftInsetAsPartOfFirstTab: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldUseFirstTabColorForWindowDecoration(
            hasTabColor: false,
            fakeWindowTitleBar: true,
            treatLeftInsetAsPartOfFirstTab: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldUseFirstTabColorForWindowDecoration(
            hasTabColor: true,
            fakeWindowTitleBar: false,
            treatLeftInsetAsPartOfFirstTab: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldUseFirstTabColorForWindowDecoration(
            hasTabColor: true,
            fakeWindowTitleBar: true,
            treatLeftInsetAsPartOfFirstTab: false
        ))
    }

    func testWave35ProgressBarStatusbarAndActiveSpacePolicies() {
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldShowInlineProgressBar(
            isFullScreenOrToggling: true,
            shouldShowPermanentFullScreenTabBar: true,
            tabBarShouldBeVisible: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldShowInlineProgressBar(
            isFullScreenOrToggling: true,
            shouldShowPermanentFullScreenTabBar: false,
            tabBarShouldBeVisible: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldShowInlineProgressBar(
            isFullScreenOrToggling: false,
            shouldShowPermanentFullScreenTabBar: false,
            tabBarShouldBeVisible: true
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldUseSeparateStatusbarsPerPane(
            preferenceEnabled: true,
            isTmuxTab: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldUseSeparateStatusbarsPerPane(
            preferenceEnabled: true,
            isTmuxTab: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldUseSeparateStatusbarsPerPane(
            preferenceEnabled: false,
            isTmuxTab: false
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldActivateAppOnActiveSpaceChange(
            isUIElement: true,
            isAppActive: false,
            isLionFullScreen: true,
            isOnActiveSpace: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldActivateAppOnActiveSpaceChange(
            isUIElement: false,
            isAppActive: false,
            isLionFullScreen: true,
            isOnActiveSpace: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldActivateAppOnActiveSpaceChange(
            isUIElement: true,
            isAppActive: true,
            isLionFullScreen: true,
            isOnActiveSpace: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldActivateAppOnActiveSpaceChange(
            isUIElement: true,
            isAppActive: false,
            isLionFullScreen: false,
            isOnActiveSpace: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldActivateAppOnActiveSpaceChange(
            isUIElement: true,
            isAppActive: false,
            isLionFullScreen: true,
            isOnActiveSpace: false
        ))
    }

    func testWave36TabBarVisibilityScrollerStyleAndLayoutFlagPolicies() {
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisibleEvenWhenOnLoan(
            togglingLionFullScreen: true, lionFullScreen: false, contentViewTabBarShouldBeVisibleEvenWhenOnLoan: false
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisibleEvenWhenOnLoan(
            togglingLionFullScreen: false, lionFullScreen: true, contentViewTabBarShouldBeVisibleEvenWhenOnLoan: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisibleEvenWhenOnLoan(
            togglingLionFullScreen: false, lionFullScreen: false, contentViewTabBarShouldBeVisibleEvenWhenOnLoan: false
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisibleEvenWhenOnLoan(
            togglingLionFullScreen: false, lionFullScreen: false, contentViewTabBarShouldBeVisibleEvenWhenOnLoan: true
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisible(
            togglingLionFullScreen: true, lionFullScreen: false, tabBarControlOnLoan: true, contentViewTabBarShouldBeVisible: false
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisible(
            togglingLionFullScreen: false, lionFullScreen: false, tabBarControlOnLoan: true, contentViewTabBarShouldBeVisible: true
        ))
        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.tabBarShouldBeVisible(
            togglingLionFullScreen: false, lionFullScreen: false, tabBarControlOnLoan: false, contentViewTabBarShouldBeVisible: true
        ))

        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.scrollerStyle(anyFullScreen: true, preferredStyle: .legacy),
            .overlay
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.scrollerStyle(anyFullScreen: false, preferredStyle: .legacy),
            .legacy
        )
        XCTAssertEqual(
            TerminalWindowBorderAndChromeCoordinator.scrollerStyle(anyFullScreen: false, preferredStyle: .overlay),
            .overlay
        )

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.fullScreenTabBarAccessoryOverlapsContent(
            styleMask: [.titled, .fullSizeContentView]
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.fullScreenTabBarAccessoryOverlapsContent(
            styleMask: [.titled, .closable]
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldPlaceStatusBarOutsideTabview(
            useSeparateStatusbarsPerPane: false, hasCurrentSessionStatusBar: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldPlaceStatusBarOutsideTabview(
            useSeparateStatusbarsPerPane: true, hasCurrentSessionStatusBar: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldPlaceStatusBarOutsideTabview(
            useSeparateStatusbarsPerPane: false, hasCurrentSessionStatusBar: false
        ))

        XCTAssertTrue(TerminalWindowBorderAndChromeCoordinator.shouldCompensateForDisappearingTabBarAccessory(
            tabBarShouldBeAccessory: false, tabBarControlOnLoan: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldCompensateForDisappearingTabBarAccessory(
            tabBarShouldBeAccessory: true, tabBarControlOnLoan: true
        ))
        XCTAssertFalse(TerminalWindowBorderAndChromeCoordinator.shouldCompensateForDisappearingTabBarAccessory(
            tabBarShouldBeAccessory: false, tabBarControlOnLoan: false
        ))
    }
}
