//
//  TerminalWindowMenuValidationCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class TerminalWindowMenuValidationCoordinatorTests: XCTestCase {
    func testLayoutLockedBlockedActions() {
        let blocked = [
            "closeCurrentTab:",
            "closeCurrentSession:",
            "closeTabContextualMenuAction:",
            "splitVertically:",
            "splitHorizontally:",
            "openSplitHorizontallySheet:",
            "openSplitVerticallySheet:",
            "moveTabLeft:",
            "moveTabRight:",
            "moveTabToNewWindow:",
            "moveTabToNewWindowContextualMenuAction:",
            "moveSessionToWindow:",
            "moveSessionToTab:",
            "duplicateTab:",
            "newTabToTheRight:",
            "closeOtherTabs:",
            "closeTabsToTheRight:"
        ]
        for name in blocked {
            XCTAssertTrue(
                TerminalWindowMenuValidationCoordinator.isActionBlockedWhenLayoutLocked(Selector(name)),
                "\(name) should be blocked when layout is locked"
            )
        }
        XCTAssertFalse(TerminalWindowMenuValidationCoordinator.isActionBlockedWhenLayoutLocked(Selector(("toggleLayoutLocked:"))))
        XCTAssertFalse(TerminalWindowMenuValidationCoordinator.isActionBlockedWhenLayoutLocked(Selector(("toggleSizeLocked:"))))
        XCTAssertFalse(TerminalWindowMenuValidationCoordinator.isActionBlockedWhenLayoutLocked(nil))
    }

    func testNormalizedWindowStyleForMenuTag() {
        XCTAssertEqual(
            TerminalWindowMenuValidationCoordinator.normalizedWindowStyleForMenuTag(
                windowType: .WINDOW_TYPE_TOP_CELLS,
                percentageWidth: 100.0,
                percentageHeight: 50.0
            ),
            .WINDOW_TYPE_TOP_PERCENTAGE
        )
        XCTAssertEqual(
            TerminalWindowMenuValidationCoordinator.normalizedWindowStyleForMenuTag(
                windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
                percentageWidth: 80.0,
                percentageHeight: 50.0
            ),
            .WINDOW_TYPE_TOP_CELLS
        )
        XCTAssertEqual(
            TerminalWindowMenuValidationCoordinator.normalizedWindowStyleForMenuTag(
                windowType: .WINDOW_TYPE_LEFT_CELLS,
                percentageWidth: 50.0,
                percentageHeight: 100.0
            ),
            .WINDOW_TYPE_LEFT_PERCENTAGE
        )
        XCTAssertEqual(
            TerminalWindowMenuValidationCoordinator.normalizedWindowStyleForMenuTag(
                windowType: .WINDOW_TYPE_RIGHT_PERCENTAGE,
                percentageWidth: 50.0,
                percentageHeight: 75.0
            ),
            .WINDOW_TYPE_RIGHT_CELLS
        )
        XCTAssertEqual(
            TerminalWindowMenuValidationCoordinator.normalizedWindowStyleForMenuTag(
                windowType: .WINDOW_TYPE_NORMAL,
                percentageWidth: 100.0,
                percentageHeight: 100.0
            ),
            .WINDOW_TYPE_NORMAL
        )
    }

    func testGpuFrameCaptureMenuTitle() {
        XCTAssertEqual(
            TerminalWindowMenuValidationCoordinator.gpuFrameCaptureMenuTitle(isMetalCaptureEnabled: true),
            NSLocalizedString("Capture GPU Frame", comment: "Menu item title")
        )
        XCTAssertEqual(
            TerminalWindowMenuValidationCoordinator.gpuFrameCaptureMenuTitle(isMetalCaptureEnabled: false),
            NSLocalizedString("Enable GPU Frame Capture", comment: "Menu item title")
        )
    }
}
