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

    func testDecorationBackgroundAndControlColors() {
        let minimal = NSColor(calibratedRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationBackgroundColor(
                isMinimal: true,
                minimalBackgroundColor: minimal,
                resolvedTabStyle: .TAB_STYLE_DARK
            ),
            minimal
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationBackgroundColor(
                isMinimal: false,
                minimalBackgroundColor: minimal,
                resolvedTabStyle: .TAB_STYLE_LIGHT
            )?.whiteComponent,
            0.70
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationBackgroundColor(
                isMinimal: false,
                minimalBackgroundColor: minimal,
                resolvedTabStyle: .TAB_STYLE_LIGHT_HIGH_CONTRAST
            )?.whiteComponent,
            0.80
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationBackgroundColor(
                isMinimal: false,
                minimalBackgroundColor: minimal,
                resolvedTabStyle: .TAB_STYLE_DARK
            )?.whiteComponent,
            0.27
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationBackgroundColor(
                isMinimal: false,
                minimalBackgroundColor: minimal,
                resolvedTabStyle: .TAB_STYLE_DARK_HIGH_CONTRAST
            )?.whiteComponent,
            0.17
        )

        let sharedDimmed = NSColor(calibratedRed: 0.4, green: 0.4, blue: 0.4, alpha: 1)
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationControlColor(
                isMinimal: true,
                minimalDividerProminence: 0,
                dimOnlyText: false,
                dimInactiveSplitPanes: true,
                otherSessionBackgroundColors: [sharedDimmed, sharedDimmed],
                decorationBackgroundColor: minimal,
                resolvedTabStyle: .TAB_STYLE_DARK
            ),
            sharedDimmed
        )
        let otherColor = NSColor(calibratedRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationControlColor(
                isMinimal: true,
                minimalDividerProminence: 0,
                dimOnlyText: false,
                dimInactiveSplitPanes: true,
                otherSessionBackgroundColors: [sharedDimmed, otherColor],
                decorationBackgroundColor: minimal,
                resolvedTabStyle: .TAB_STYLE_DARK
            ),
            minimal
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationControlColor(
                isMinimal: false,
                minimalDividerProminence: 0,
                dimOnlyText: false,
                dimInactiveSplitPanes: true,
                otherSessionBackgroundColors: [],
                decorationBackgroundColor: nil,
                resolvedTabStyle: .TAB_STYLE_LIGHT
            ),
            .lightGray
        )
        XCTAssertEqual(
            TerminalWindowAppearanceCoordinator.decorationControlColor(
                isMinimal: false,
                minimalDividerProminence: 0,
                dimOnlyText: false,
                dimInactiveSplitPanes: true,
                otherSessionBackgroundColors: [],
                decorationBackgroundColor: nil,
                resolvedTabStyle: .TAB_STYLE_DARK_HIGH_CONTRAST
            ),
            .darkGray
        )
    }

    func testShouldDimSessionPolicy() {
        XCTAssertFalse(TerminalWindowAppearanceCoordinator.shouldDimSession(
            dimInactiveSplitPanes: false,
            isActiveSession: false,
            broadcastsToSession: false,
            broadcastsToCurrentSession: false
        ))
        XCTAssertFalse(TerminalWindowAppearanceCoordinator.shouldDimSession(
            dimInactiveSplitPanes: true,
            isActiveSession: true,
            broadcastsToSession: false,
            broadcastsToCurrentSession: false
        ))
        XCTAssertTrue(TerminalWindowAppearanceCoordinator.shouldDimSession(
            dimInactiveSplitPanes: true,
            isActiveSession: false,
            broadcastsToSession: false,
            broadcastsToCurrentSession: true
        ))
        XCTAssertFalse(TerminalWindowAppearanceCoordinator.shouldDimSession(
            dimInactiveSplitPanes: true,
            isActiveSession: false,
            broadcastsToSession: true,
            broadcastsToCurrentSession: true
        ))
        XCTAssertTrue(TerminalWindowAppearanceCoordinator.shouldDimSession(
            dimInactiveSplitPanes: true,
            isActiveSession: false,
            broadcastsToSession: true,
            broadcastsToCurrentSession: false
        ))
    }
}
