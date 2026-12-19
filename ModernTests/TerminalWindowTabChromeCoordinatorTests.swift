//
//  TerminalWindowTabChromeCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowTabChromeCoordinatorTests: XCTestCase {
    func testProxyIconShouldBeVisible() {
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.proxyIconShouldBeVisible(
            tabStyle: .TAB_STYLE_MINIMAL,
            windowType: .WINDOW_TYPE_NORMAL
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.proxyIconShouldBeVisible(
            tabStyle: .TAB_STYLE_AUTOMATIC,
            windowType: .WINDOW_TYPE_COMPACT
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.proxyIconShouldBeVisible(
            tabStyle: .TAB_STYLE_AUTOMATIC,
            windowType: .WINDOW_TYPE_NORMAL
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.proxyIconShouldBeVisible(
            tabStyle: .TAB_STYLE_DARK,
            windowType: .WINDOW_TYPE_MAXIMIZED
        ))
    }

    func testEligibleForFullScreenTabBarFlash() {
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: true,
            exitingLionFullscreen: false,
            showFullscreenTabBar: false,
            findingCursor: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: false,
            exitingLionFullscreen: false,
            showFullscreenTabBar: false,
            findingCursor: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: true,
            exitingLionFullscreen: true,
            showFullscreenTabBar: false,
            findingCursor: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: true,
            exitingLionFullscreen: false,
            showFullscreenTabBar: true,
            findingCursor: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: true,
            exitingLionFullscreen: false,
            showFullscreenTabBar: false,
            findingCursor: true
        ))
    }

    func testShouldHideTabBarBacking() {
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldHideTabBarBacking(
            tabStyle: .TAB_STYLE_AUTOMATIC,
            tabPosition: .topTab,
            anyFullScreen: false,
            tabBarShouldBeVisible: true,
            tabBarControlOnLoan: false
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldHideTabBarBacking(
            tabStyle: .TAB_STYLE_MINIMAL,
            tabPosition: .topTab,
            anyFullScreen: true,
            tabBarShouldBeVisible: false,
            tabBarControlOnLoan: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldHideTabBarBacking(
            tabStyle: .TAB_STYLE_MINIMAL,
            tabPosition: .topTab,
            anyFullScreen: true,
            tabBarShouldBeVisible: false,
            tabBarControlOnLoan: true
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldHideTabBarBacking(
            tabStyle: .TAB_STYLE_MINIMAL,
            tabPosition: .bottomTab,
            anyFullScreen: true,
            tabBarShouldBeVisible: false,
            tabBarControlOnLoan: false
        ))
    }

    func testShouldMarkDocumentEdited() {
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldMarkDocumentEdited(
            disabledBySetting: true,
            sessionStates: [(commandType: nil, hasNontrivialJob: true)]
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldMarkDocumentEdited(
            disabledBySetting: false,
            sessionStates: [
                (commandType: kProfilePreferenceCommandTypeCustomValue, hasNontrivialJob: true),
                (commandType: kProfilePreferenceCommandTypeSSHValue, hasNontrivialJob: true)
            ]
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldMarkDocumentEdited(
            disabledBySetting: false,
            sessionStates: [
                (commandType: kProfilePreferenceCommandTypeCustomValue, hasNontrivialJob: true),
                (commandType: nil, hasNontrivialJob: true)
            ]
        ))
    }

    func testExpectedTabSize() {
        let base = NSSize(width: 800, height: 600)
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.expectedTabSize(
                tabViewSize: base,
                compensateForDisappearingAccessory: false,
                tabBarHeight: 28
            ),
            base
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.expectedTabSize(
                tabViewSize: base,
                compensateForDisappearingAccessory: true,
                tabBarHeight: 28
            ),
            NSSize(width: 800, height: 628)
        )
    }
}
