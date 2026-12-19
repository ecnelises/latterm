//
//  TerminalWindowSwipeCoordinatorTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowSwipeCoordinatorTests: XCTestCase {
    func testTruncatedOffsetClampsAndRubberBands() {
        // 3 tabs of width 400 -> valid range [0, 800], maxWiggle = 100.
        XCTAssertEqual(TerminalWindowSwipeCoordinator.truncatedOffset(250, count: 3, width: 400), 250, accuracy: 0.001)
        XCTAssertEqual(TerminalWindowSwipeCoordinator.truncatedOffset(0, count: 3, width: 400), 0, accuracy: 0.001)
        XCTAssertEqual(TerminalWindowSwipeCoordinator.truncatedOffset(800, count: 3, width: 400), 800, accuracy: 0.001)

        let negative = TerminalWindowSwipeCoordinator.truncatedOffset(-50, count: 3, width: 400)
        XCTAssertLessThan(negative, 0)
        XCTAssertGreaterThan(negative, -100)

        let pastEnd = TerminalWindowSwipeCoordinator.truncatedOffset(1000, count: 3, width: 400)
        XCTAssertGreaterThan(pastEnd, 800)
        XCTAssertLessThan(pastEnd, 900)

        let singleTab = TerminalWindowSwipeCoordinator.truncatedOffset(200, count: 1, width: 400)
        XCTAssertGreaterThan(singleTab, 0)
        XCTAssertLessThan(singleTab, 100)
    }

    func testInitialStateAndInvalidate() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowSwipeCoordinator(terminal: terminal)
        XCTAssertFalse(coordinator.isSwiping)
        XCTAssertNil(coordinator.swipeIdentifier)
        XCTAssertFalse(coordinator.shouldBeginNewSwipe())

        coordinator.swipeIdentifier = "swipe-1"
        coordinator.invalidate()
        XCTAssertFalse(coordinator.isSwiping)
        XCTAssertNil(coordinator.swipeIdentifier)
    }
}
