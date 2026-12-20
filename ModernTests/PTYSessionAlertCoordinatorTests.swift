//
//  PTYSessionAlertCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionAlertCoordinatorTests: XCTestCase {
    func testCustomButtonEscapeSequence() {
        XCTAssertEqual(
            PTYSessionAlertCoordinator.customButtonEscapeSequence(for: 42),
            "\u{1b}[?1337;42~"
        )
        XCTAssertEqual(
            PTYSessionAlertCoordinator.customButtonEscapeSequence(for: 0),
            "\u{1b}[?1337;0~"
        )
    }

    func testJoinedDroppedFilenames() {
        XCTAssertEqual(
            PTYSessionAlertCoordinator.joinedDroppedFilenames([]),
            ""
        )
        XCTAssertEqual(
            PTYSessionAlertCoordinator.joinedDroppedFilenames(["/tmp/a", "/tmp/b"]),
            "/tmp/a /tmp/b"
        )
    }

    func testIsOnLocalhost() {
        XCTAssertTrue(PTYSessionAlertCoordinator.isOnLocalhost(hostExists: false, hostIsLocalhost: false))
        XCTAssertTrue(PTYSessionAlertCoordinator.isOnLocalhost(hostExists: true, hostIsLocalhost: true))
        XCTAssertFalse(PTYSessionAlertCoordinator.isOnLocalhost(hostExists: true, hostIsLocalhost: false))
    }

    func testEnableOffscreenMarkAlertsIfNeeded() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.alertCoordinator

        coordinator.temporarilySuspendOffscreenMarkAlerts = false
        coordinator.enableOffscreenMarkAlertsIfNeeded()
        XCTAssertFalse(coordinator.temporarilySuspendOffscreenMarkAlerts)

        coordinator.temporarilySuspendOffscreenMarkAlerts = true
        coordinator.enableOffscreenMarkAlertsIfNeeded()
        XCTAssertFalse(coordinator.temporarilySuspendOffscreenMarkAlerts)
    }

    func testProfileDidChangeFlag() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.alertCoordinator

        coordinator.profileDidChange = true
        XCTAssertTrue(coordinator.profileDidChange)
        coordinator.profileDidChange = false
        XCTAssertFalse(coordinator.profileDidChange)
    }
}
