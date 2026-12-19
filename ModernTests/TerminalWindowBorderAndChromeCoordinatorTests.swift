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
}
