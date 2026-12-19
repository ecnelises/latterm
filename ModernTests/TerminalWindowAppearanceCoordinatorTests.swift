//
//  TerminalWindowAppearanceCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowAppearanceCoordinatorTests: XCTestCase {
    func testPreferredWindowAppearanceForTabStyle() {
        XCTAssertNil(TerminalWindowAppearanceCoordinator.preferredWindowAppearance(forTabStyle: .TAB_STYLE_AUTOMATIC))
        XCTAssertNil(TerminalWindowAppearanceCoordinator.preferredWindowAppearance(forTabStyle: .TAB_STYLE_COMPACT))
        XCTAssertNil(TerminalWindowAppearanceCoordinator.preferredWindowAppearance(forTabStyle: .TAB_STYLE_MINIMAL))
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.preferredWindowAppearance(forTabStyle: .TAB_STYLE_LIGHT)?.name,
            .aqua
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.preferredWindowAppearance(forTabStyle: .TAB_STYLE_LIGHT_HIGH_CONTRAST)?.name,
            .aqua
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.preferredWindowAppearance(forTabStyle: .TAB_STYLE_DARK)?.name,
            .darkAqua
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.preferredWindowAppearance(forTabStyle: .TAB_STYLE_DARK_HIGH_CONTRAST)?.name,
            .darkAqua
        )
    }

    func testTitleBarTransparencyAndWindowShadow() {
        let originalStyle = iTermPreferences.int(forKey: kPreferenceKeyTabStyle)
        defer {
            iTermPreferences.setInt(originalStyle, forKey: kPreferenceKeyTabStyle)
        }
        iTermPreferences.setInt(iTermPreferencesTabStyle.TAB_STYLE_COMPACT.rawValue, forKey: kPreferenceKeyTabStyle)
        XCTAssertTrue(TerminalWindowAppearanceCoordinator.titleBarShouldAppearTransparent(forWindowType: .WINDOW_TYPE_COMPACT))
        XCTAssertTrue(TerminalWindowAppearanceCoordinator.titleBarShouldAppearTransparent(forWindowType: .WINDOW_TYPE_NO_TITLE_BAR))

        iTermPreferences.setInt(iTermPreferencesTabStyle.TAB_STYLE_AUTOMATIC.rawValue, forKey: kPreferenceKeyTabStyle)
        XCTAssertFalse(TerminalWindowAppearanceCoordinator.titleBarShouldAppearTransparent(forWindowType: .WINDOW_TYPE_NORMAL))

        XCTAssertFalse(TerminalWindowAppearanceCoordinator.shouldEnableWindowShadow(forWindowType: .WINDOW_TYPE_LION_FULL_SCREEN))
        XCTAssertFalse(TerminalWindowAppearanceCoordinator.shouldEnableWindowShadow(forWindowType: .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN))
        XCTAssertTrue(TerminalWindowAppearanceCoordinator.shouldEnableWindowShadow(forWindowType: .WINDOW_TYPE_NORMAL))
    }

    func testAnyPaneIsTransparent() {
        XCTAssertTrue(TerminalWindowAppearanceCoordinator.anyPaneIsTransparent(
            perPaneBackgroundImage: true,
            hasSharedBackgroundImage: true,
            currentSessionAlpha: 1,
            paneAlphas: [1, 0.8]
        ))
        XCTAssertFalse(TerminalWindowAppearanceCoordinator.anyPaneIsTransparent(
            perPaneBackgroundImage: false,
            hasSharedBackgroundImage: true,
            currentSessionAlpha: 1,
            paneAlphas: [1, 0.8]
        ))
        XCTAssertTrue(TerminalWindowAppearanceCoordinator.anyPaneIsTransparent(
            perPaneBackgroundImage: false,
            hasSharedBackgroundImage: false,
            currentSessionAlpha: 1,
            paneAlphas: [1, 0.5]
        ))
    }

    func testDeferredAppearanceFlushesWhenDisabled() {
        let terminal = PseudoTerminal()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        terminal.window = window
        let coordinator = TerminalWindowAppearanceCoordinator(terminal: terminal)
        coordinator.deferSetAppearance = true
        coordinator.safeSetAppearance(NSAppearance(named: .darkAqua))
        XCTAssertNil(window.appearance)
        coordinator.disableDeferSetAppearance()
        XCTAssertEqual(window.appearance?.name, .darkAqua)
    }
}
