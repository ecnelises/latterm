//
//  TerminalWindowRightExtraCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowRightExtraCoordinatorTests: XCTestCase {
    func testShouldSkipResizeWhenPinnedToRightEdge() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertTrue(TerminalWindowRightExtraCoordinator.shouldSkipResizeWhenPinnedToRightEdge(
            beforeFrame: NSRect(x: 635, y: 100, width: 800, height: 600),
            screenVisibleFrame: screen,
            priorGrowthDelta: 0
        ))
        XCTAssertFalse(TerminalWindowRightExtraCoordinator.shouldSkipResizeWhenPinnedToRightEdge(
            beforeFrame: NSRect(x: 635, y: 100, width: 800, height: 600),
            screenVisibleFrame: screen,
            priorGrowthDelta: 20
        ))
        XCTAssertFalse(TerminalWindowRightExtraCoordinator.shouldSkipResizeWhenPinnedToRightEdge(
            beforeFrame: NSRect(x: 100, y: 100, width: 800, height: 600),
            screenVisibleFrame: screen,
            priorGrowthDelta: 0
        ))
    }

    func testCorrectedWidthDeltaClampsOverageAndCapsShrink() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Growth fits on screen.
        let fits = TerminalWindowRightExtraCoordinator.correctedWidthDelta(
            beforeFrame: NSRect(x: 100, y: 0, width: 800, height: 600),
            afterFrame: NSRect(x: 100, y: 0, width: 920, height: 600),
            screenVisibleFrame: screen,
            priorGrowthDelta: 0
        )
        XCTAssertEqual(fits, 120, accuracy: 0.001)

        // Growth exceeds right edge by 50pt.
        let clamped = TerminalWindowRightExtraCoordinator.correctedWidthDelta(
            beforeFrame: NSRect(x: 500, y: 0, width: 800, height: 600),
            afterFrame: NSRect(x: 500, y: 0, width: 990, height: 600),
            screenVisibleFrame: screen,
            priorGrowthDelta: 0
        )
        XCTAssertEqual(clamped, 140, accuracy: 0.001)

        // Shrink exceeds prior growth delta.
        let cappedShrink = TerminalWindowRightExtraCoordinator.correctedWidthDelta(
            beforeFrame: NSRect(x: 100, y: 0, width: 900, height: 600),
            afterFrame: NSRect(x: 100, y: 0, width: 700, height: 600),
            screenVisibleFrame: screen,
            priorGrowthDelta: 80
        )
        XCTAssertEqual(cappedShrink, -80, accuracy: 0.001)

        // Shrink within prior growth delta passes through.
        let fullShrink = TerminalWindowRightExtraCoordinator.correctedWidthDelta(
            beforeFrame: NSRect(x: 100, y: 0, width: 900, height: 600),
            afterFrame: NSRect(x: 100, y: 0, width: 850, height: 600),
            screenVisibleFrame: screen,
            priorGrowthDelta: 80
        )
        XCTAssertEqual(fullShrink, -50, accuracy: 0.001)
    }

    func testUpdatedGrowthDeltaNeverNegative() {
        XCTAssertEqual(
            TerminalWindowRightExtraCoordinator.updatedGrowthDelta(priorGrowthDelta: 50, actualDelta: 30),
            80,
            accuracy: 0.001
        )
        XCTAssertEqual(
            TerminalWindowRightExtraCoordinator.updatedGrowthDelta(priorGrowthDelta: 50, actualDelta: -80),
            0,
            accuracy: 0.001
        )
    }
}
