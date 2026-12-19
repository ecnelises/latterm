//
//  TerminalWindowPopupAndGestureCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowPopupAndGestureCoordinatorTests: XCTestCase {
    func testAccumulateMagnificationSubThresholdAndReset() {
        let sub = TerminalWindowPopupAndGestureCoordinator.accumulateMagnification(
            current: 0.1,
            lastChangeTime: 10.0,
            now: 10.1,
            delta: 0.2
        )
        XCTAssertEqual(sub.direction, 0)
        XCTAssertEqual(sub.remaining, 0.3, accuracy: 0.0001)

        // Timeout clears stale accumulation.
        let timedOut = TerminalWindowPopupAndGestureCoordinator.accumulateMagnification(
            current: 0.35,
            lastChangeTime: 10.0,
            now: 10.5,
            delta: 0.1
        )
        XCTAssertEqual(timedOut.direction, 0)
        XCTAssertEqual(timedOut.remaining, 0.1, accuracy: 0.0001)
    }

    func testAccumulateMagnificationThresholds() {
        let grow = TerminalWindowPopupAndGestureCoordinator.accumulateMagnification(
            current: 0.25,
            lastChangeTime: 10.0,
            now: 10.05,
            delta: 0.2
        )
        XCTAssertEqual(grow.direction, 1)
        XCTAssertEqual(grow.remaining, 0, accuracy: 0.0001)

        let shrink = TerminalWindowPopupAndGestureCoordinator.accumulateMagnification(
            current: -0.25,
            lastChangeTime: 10.0,
            now: 10.05,
            delta: -0.2
        )
        XCTAssertEqual(shrink.direction, -1)
        XCTAssertEqual(shrink.remaining, 0, accuracy: 0.0001)
    }

    func testFindCursorHoldExpiry() {
        XCTAssertFalse(TerminalWindowPopupAndGestureCoordinator.isFindCursorHoldExpired(
            startTime: 100,
            now: 100.3,
            holdTime: 0.5
        ))
        XCTAssertTrue(TerminalWindowPopupAndGestureCoordinator.isFindCursorHoldExpired(
            startTime: 100,
            now: 100.6,
            holdTime: 0.5
        ))
    }

    func testInvalidateIsSafeOnFreshCoordinator() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowPopupAndGestureCoordinator(terminal: terminal)
        XCTAssertFalse(coordinator.hasVisiblePopup())
        XCTAssertFalse(coordinator.isOpeningPopupWindow)
        coordinator.closeAllPopups()
        coordinator.closeAutocompleteIfVisible()
        coordinator.invalidate()
        XCTAssertFalse(coordinator.hasVisiblePopup())
    }
}
