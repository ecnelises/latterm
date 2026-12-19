//
//  TerminalWindowToolbeltCoordinatorTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowToolbeltCoordinatorTests: XCTestCase {
    func testShouldResizeOnHideWhenInitialized() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertTrue(TerminalWindowToolbeltCoordinator.shouldResizeOnHideWhenInitialized(
            windowFrame: NSRect(x: 100, y: 100, width: 800, height: 600),
            screenVisibleFrame: screen
        ))
        XCTAssertFalse(TerminalWindowToolbeltCoordinator.shouldResizeOnHideWhenInitialized(
            windowFrame: NSRect(x: 635, y: 100, width: 800, height: 600),
            screenVisibleFrame: screen
        ))
    }

    func testComputeShowToolbeltLayout() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Fits cleanly on screen.
        let fits = TerminalWindowToolbeltCoordinator.computeShowToolbeltLayout(
            windowFrame: NSRect(x: 100, y: 100, width: 800, height: 600),
            screenVisibleFrame: screen,
            toolbeltWidth: 250,
            decorationWidth: 0,
            maxToolbeltWidthForViewWidth: { $0 * 0.5 }
        )
        XCTAssertTrue(fits.didResizeWindow)
        XCTAssertEqual(fits.windowFrame.width, 1050, accuracy: 0.001)
        XCTAssertEqual(fits.toolbeltWidth, 250, accuracy: 0.001)

        // Overflows right edge, narrowed toolbelt remains > 100pt.
        let narrowed = TerminalWindowToolbeltCoordinator.computeShowToolbeltLayout(
            windowFrame: NSRect(x: 490, y: 100, width: 800, height: 600),
            screenVisibleFrame: screen,
            toolbeltWidth: 250,
            decorationWidth: 0,
            maxToolbeltWidthForViewWidth: { $0 * 0.5 }
        )
        XCTAssertTrue(narrowed.didResizeWindow)
        XCTAssertEqual(narrowed.windowFrame.maxX, 1440, accuracy: 0.001)
        XCTAssertEqual(narrowed.toolbeltWidth, 150, accuracy: 0.001)

        // Overflows right edge so badly that narrowed toolbelt <= 100pt.
        let cramped = TerminalWindowToolbeltCoordinator.computeShowToolbeltLayout(
            windowFrame: NSRect(x: 620, y: 100, width: 800, height: 600),
            screenVisibleFrame: screen,
            toolbeltWidth: 250,
            decorationWidth: 0,
            maxToolbeltWidthForViewWidth: { $0 * 0.5 }
        )
        XCTAssertFalse(cramped.didResizeWindow)
        XCTAssertEqual(cramped.toolbeltWidth, 250, accuracy: 0.001)
    }

    func testToolbeltAppearance() {
        XCTAssertEqual(
            TerminalWindowToolbeltCoordinator.toolbeltAppearance(tabStyle: .TAB_STYLE_MINIMAL,
                                                                 minimalBackgroundIsDark: true)?.name,
            .darkAqua
        )
        XCTAssertEqual(
            TerminalWindowToolbeltCoordinator.toolbeltAppearance(tabStyle: .TAB_STYLE_MINIMAL,
                                                                 minimalBackgroundIsDark: false)?.name,
            .aqua
        )
        XCTAssertNil(
            TerminalWindowToolbeltCoordinator.toolbeltAppearance(tabStyle: .TAB_STYLE_COMPACT,
                                                                 minimalBackgroundIsDark: true)
        )
        XCTAssertNil(
            TerminalWindowToolbeltCoordinator.toolbeltAppearance(tabStyle: .TAB_STYLE_AUTOMATIC,
                                                                 minimalBackgroundIsDark: false)
        )
    }

    func testRestoreArrangementStateIsSticky() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowToolbeltCoordinator(terminal: terminal)
        XCTAssertFalse(coordinator.hidingToolbeltShouldResizeWindow)
        coordinator.restoreArrangementState(hidingToolbeltShouldResizeWindow: true)
        XCTAssertTrue(coordinator.hidingToolbeltShouldResizeWindow)
        coordinator.finishToolbeltInitialization()
        XCTAssertTrue(coordinator.hidingToolbeltShouldResizeWindow)
    }
}
