//
//  PTYSessionActivityAndCadenceCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionActivityAndCadenceCoordinatorTests: XCTestCase {
    func testProcessingAndIdlePolicies() {
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.isProcessing(now: 10, lastOutput: 8.5, idleTime: 2))
        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.isProcessing(now: 10, lastOutput: 7.5, idleTime: 2))

        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.isIdle(now: 10, lastOutput: 7.5, idleTime: 2))
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.isIdle(now: 10, lastOutput: 6.5, idleTime: 2))
    }

    func testShortLivedAndAntiIdlePolicies() {
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.isShortLived(elapsedSinceCreation: 1.0, threshold: 2.0))
        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.isShortLived(elapsedSinceCreation: 2.5, threshold: 2.0))

        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.shouldSendAntiIdle(
            isTmuxGateway: false,
            now: 100,
            lastInput: 40,
            antiIdlePeriod: 60,
            gracePeriod: 1
        ))
        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.shouldSendAntiIdle(
            isTmuxGateway: true,
            now: 100,
            lastInput: 40,
            antiIdlePeriod: 60,
            gracePeriod: 1
        ))
        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.shouldSendAntiIdle(
            isTmuxGateway: false,
            now: 90,
            lastInput: 40,
            antiIdlePeriod: 60,
            gracePeriod: 1
        ))
    }

    func testTimeSinceLastUserInput() {
        XCTAssertEqual(PTYSessionActivityAndCadenceCoordinator.timeSinceLastUserInput(now: 50, lastUserInput: 0), .infinity)
        XCTAssertEqual(PTYSessionActivityAndCadenceCoordinator.timeSinceLastUserInput(now: 50, lastUserInput: 42), 8)
    }

    func testUpdateCountAndActivityRecording() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.activityAndCadenceCoordinator

        var hits = 0
        for _ in 0..<25 {
            if coordinator.recordUpdateAndShouldRefreshMetal(useMetal: true) {
                hits += 1
            }
        }
        XCTAssertEqual(hits, 2)
        XCTAssertEqual(coordinator.updateCount, 25)
        XCTAssertFalse(coordinator.recordUpdateAndShouldRefreshMetal(useMetal: false))

        coordinator.recordNewline()
        coordinator.recordActivity()
        XCTAssertGreaterThan(coordinator.activityInfo.lastNewline, 0)
        XCTAssertGreaterThan(coordinator.activityInfo.lastActivity, 0)

        coordinator.noteUserInput()
        XCTAssertGreaterThan(coordinator.lastUserInput, 0)
        XCTAssertLessThan(coordinator.timeSinceLastUserInput(), .infinity)
    }

    func testDisplayActiveAndExecutorOutputPolicies() {
        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.shouldRemainActiveAfterDisplayUpdate(
            somethingIsBlinking: false, transientTitle: false, animationPlaying: false
        ))
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.shouldRemainActiveAfterDisplayUpdate(
            somethingIsBlinking: true, transientTitle: false, animationPlaying: false
        ))
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.shouldRemainActiveAfterDisplayUpdate(
            somethingIsBlinking: false, transientTitle: true, animationPlaying: false
        ))
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.shouldRemainActiveAfterDisplayUpdate(
            somethingIsBlinking: false, transientTitle: false, animationPlaying: true
        ))

        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.shouldRecordNewOutputFromExecutor(
            bytesExecuted: 0, timeSinceLastJiggle: 1.0
        ))
        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.shouldRecordNewOutputFromExecutor(
            bytesExecuted: 10, timeSinceLastJiggle: 0.25
        ))
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.shouldRecordNewOutputFromExecutor(
            bytesExecuted: 10, timeSinceLastJiggle: 0.26
        ))

        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.shouldMarkProcessInfoNeedsUpdate(
            bytesExecuted: 0, titleRootPID: 100, jobName: "vim"
        ))
        XCTAssertFalse(PTYSessionActivityAndCadenceCoordinator.shouldMarkProcessInfoNeedsUpdate(
            bytesExecuted: 10, titleRootPID: 0, jobName: ""
        ))
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.shouldMarkProcessInfoNeedsUpdate(
            bytesExecuted: 10, titleRootPID: 42, jobName: nil
        ))
        XCTAssertTrue(PTYSessionActivityAndCadenceCoordinator.shouldMarkProcessInfoNeedsUpdate(
            bytesExecuted: 10, titleRootPID: 0, jobName: "vim"
        ))
    }
}
