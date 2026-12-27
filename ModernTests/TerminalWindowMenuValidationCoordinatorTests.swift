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

    func testWindowStyleSelectionSetsFullEdgePercentageAndForceFlag() {
        let topForced = TerminalWindowMenuValidationCoordinator.windowStyleSelection(
            for: .WINDOW_TYPE_TOP_PERCENTAGE,
            previousPercentage: iTermPercentage(width: 60, height: 40)
        )
        XCTAssertEqual(topForced.percentage.width, 100)
        XCTAssertEqual(topForced.percentage.height, -1)
        XCTAssertTrue(topForced.forceCanonicalize)

        let bottomNotForced = TerminalWindowMenuValidationCoordinator.windowStyleSelection(
            for: .WINDOW_TYPE_BOTTOM_PERCENTAGE,
            previousPercentage: iTermPercentage(width: 100, height: 40)
        )
        XCTAssertEqual(bottomNotForced.percentage.width, 100)
        XCTAssertEqual(bottomNotForced.percentage.height, -1)
        XCTAssertFalse(bottomNotForced.forceCanonicalize)

        let leftForced = TerminalWindowMenuValidationCoordinator.windowStyleSelection(
            for: .WINDOW_TYPE_LEFT_PERCENTAGE,
            previousPercentage: iTermPercentage(width: 50, height: 80)
        )
        XCTAssertEqual(leftForced.percentage.width, -1)
        XCTAssertEqual(leftForced.percentage.height, 100)
        XCTAssertTrue(leftForced.forceCanonicalize)

        let rightNotForced = TerminalWindowMenuValidationCoordinator.windowStyleSelection(
            for: .WINDOW_TYPE_RIGHT_PERCENTAGE,
            previousPercentage: iTermPercentage(width: 50, height: 100)
        )
        XCTAssertEqual(rightNotForced.percentage.width, -1)
        XCTAssertEqual(rightNotForced.percentage.height, 100)
        XCTAssertFalse(rightNotForced.forceCanonicalize)

        let normal = TerminalWindowMenuValidationCoordinator.windowStyleSelection(
            for: .WINDOW_TYPE_NORMAL,
            previousPercentage: iTermPercentage(width: 50, height: 50)
        )
        XCTAssertEqual(normal.percentage.width, -1)
        XCTAssertEqual(normal.percentage.height, -1)
        XCTAssertFalse(normal.forceCanonicalize)
    }
}
