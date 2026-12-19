//
//  PTYSessionInputQueueCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionInputQueueCoordinatorTests: XCTestCase {
    func testShouldDeferWritePolicy() {
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: false,
            sendingIsBlocked: false,
            bracketedPastePending: 0,
            reporting: false
        ))
        XCTAssertTrue(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: true,
            sendingIsBlocked: false,
            bracketedPastePending: 0,
            reporting: false
        ))
        XCTAssertTrue(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: false,
            sendingIsBlocked: true,
            bracketedPastePending: 0,
            reporting: false
        ))
        XCTAssertTrue(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: false,
            sendingIsBlocked: false,
            bracketedPastePending: 1,
            reporting: false
        ))
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldDeferWrite(
            buffering: true,
            sendingIsBlocked: true,
            bracketedPastePending: 2,
            reporting: true
        ))
    }

    func testShouldFlushDataQueuePolicy() {
        XCTAssertTrue(PTYSessionInputQueueCoordinator.shouldFlushDataQueue(
            buffering: false,
            sendingIsBlocked: false,
            bracketedPastePending: 0
        ))
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldFlushDataQueue(
            buffering: true,
            sendingIsBlocked: false,
            bracketedPastePending: 0
        ))
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldFlushDataQueue(
            buffering: false,
            sendingIsBlocked: true,
            bracketedPastePending: 0
        ))
        XCTAssertFalse(PTYSessionInputQueueCoordinator.shouldFlushDataQueue(
            buffering: false,
            sendingIsBlocked: false,
            bracketedPastePending: 1
        ))
    }

    func testCommandQueueFIFO() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.inputQueueCoordinator

        XCTAssertNil(coordinator.dequeueNextCommand())
        coordinator.enqueueCommand("echo one")
        coordinator.enqueueCommand("echo two")
        XCTAssertEqual(coordinator.queuedCommandCount, 2)
        XCTAssertEqual(coordinator.dequeueNextCommand(), "echo one")
        XCTAssertEqual(coordinator.dequeueNextCommand(), "echo two")
        XCTAssertNil(coordinator.dequeueNextCommand())
        XCTAssertEqual(coordinator.queuedCommandCount, 0)
    }

    func testDataQueueAndBufferToggle() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.inputQueueCoordinator

        XCTAssertFalse(coordinator.buffering)
        coordinator.enqueueData(Data("abc".utf8))
        XCTAssertEqual(coordinator.queuedDataCount, 1)

        coordinator.toggleBufferInput()
        XCTAssertTrue(coordinator.buffering)
        XCTAssertEqual(coordinator.queuedDataCount, 1)

        coordinator.toggleBufferInput()
        XCTAssertFalse(coordinator.buffering)
        XCTAssertEqual(coordinator.queuedDataCount, 0)
    }

    func testExecDidFailFlag() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.inputQueueCoordinator

        XCTAssertFalse(coordinator.execDidFail)
        coordinator.execDidFail = true
        XCTAssertTrue(coordinator.execDidFail)
        coordinator.execDidFail = false
        XCTAssertFalse(coordinator.execDidFail)
    }
}
