//
//  TerminalWindowScreenAndMoveCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class TerminalWindowScreenAndMoveCoordinatorTests: XCTestCase {
    func testAdjustedRectSkipsFixedAndFullscreenWindowTypes() {
        let base = NSRect(x: 10, y: 20, width: 800, height: 600)
        let skipped: [iTermWindowType] = [
            .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
            .WINDOW_TYPE_LION_FULL_SCREEN,
            .WINDOW_TYPE_TOP_PERCENTAGE,
            .WINDOW_TYPE_BOTTOM_PERCENTAGE,
            .WINDOW_TYPE_MAXIMIZED,
            .WINDOW_TYPE_COMPACT_MAXIMIZED
        ]
        for type in skipped {
            XCTAssertEqual(
                TerminalWindowScreenAndMoveCoordinator.adjustedRect(base, windowType: type, widthAdjustment: 17),
                base,
                "Window type \(type.rawValue) should not adjust width"
            )
        }
    }

    func testAdjustedRectAppliesDeltaForResizableWindowTypes() {
        let base = NSRect(x: 10, y: 20, width: 800, height: 600)
        let expected = NSRect(x: 10, y: 20, width: 815, height: 600)
        let adjustable: [iTermWindowType] = [
            .WINDOW_TYPE_NORMAL,
            .WINDOW_TYPE_COMPACT,
            .WINDOW_TYPE_NO_TITLE_BAR,
            .WINDOW_TYPE_ACCESSORY,
            .WINDOW_TYPE_CENTERED,
            .WINDOW_TYPE_LEFT_PERCENTAGE,
            .WINDOW_TYPE_RIGHT_PERCENTAGE,
            .WINDOW_TYPE_TOP_CELLS,
            .WINDOW_TYPE_BOTTOM_CELLS,
            .WINDOW_TYPE_LEFT_CELLS,
            .WINDOW_TYPE_RIGHT_CELLS
        ]
        for type in adjustable {
            XCTAssertEqual(
                TerminalWindowScreenAndMoveCoordinator.adjustedRect(base, windowType: type, widthAdjustment: 15),
                expected,
                "Window type \(type.rawValue) should adjust width"
            )
        }
    }

    func testShouldDropScreenAnchor() {
        XCTAssertTrue(
            TerminalWindowScreenAndMoveCoordinator.shouldDropScreenAnchor(
                wasMoving: true,
                isAnchored: true,
                screenBefore: 0,
                screenAfter: 1
            )
        )
        XCTAssertFalse(
            TerminalWindowScreenAndMoveCoordinator.shouldDropScreenAnchor(
                wasMoving: true,
                isAnchored: true,
                screenBefore: 0,
                screenAfter: 0
            )
        )
        XCTAssertFalse(
            TerminalWindowScreenAndMoveCoordinator.shouldDropScreenAnchor(
                wasMoving: false,
                isAnchored: true,
                screenBefore: 0,
                screenAfter: 1
            )
        )
        XCTAssertFalse(
            TerminalWindowScreenAndMoveCoordinator.shouldDropScreenAnchor(
                wasMoving: true,
                isAnchored: false,
                screenBefore: 0,
                screenAfter: 1
            )
        )
    }

    func testShouldBounceMetalForBackingScaleChange() {
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldBounceMetalForBackingScaleChange(previous: 2.0, current: 2.0))
        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldBounceMetalForBackingScaleChange(previous: 1.0, current: 2.0))
    }

    func testWidthAdjustmentAndFlags() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowScreenAndMoveCoordinator(terminal: terminal)

        coordinator.updateWidthAdjustment(savedScrollerWidth: 15, preferredWidth: 0)
        XCTAssertEqual(coordinator.widthAdjustment, -15)

        coordinator.clearWidthAdjustment()
        XCTAssertEqual(coordinator.widthAdjustment, 0)

        coordinator.markNeedsCanonicalize()
        coordinator.canonicalizeIfNeeded()
        coordinator.markConstrainFrameAfterDeminiaturization()
        coordinator.constrainFrameAfterDeminiaturizationIfNeeded()
    }
}
