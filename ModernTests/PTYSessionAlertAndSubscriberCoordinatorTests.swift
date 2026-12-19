//
//  PTYSessionAlertAndSubscriberCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionAlertAndSubscriberCoordinatorTests: XCTestCase {
    func testCustomButtonEscapeSequence() {
        XCTAssertEqual(
            PTYSessionAlertAndSubscriberCoordinator.customButtonEscapeSequence(for: 42),
            "\u{1b}[?1337;42~"
        )
        XCTAssertEqual(
            PTYSessionAlertAndSubscriberCoordinator.customButtonEscapeSequence(for: 0),
            "\u{1b}[?1337;0~"
        )
    }

    func testJoinedDroppedFilenames() {
        XCTAssertEqual(
            PTYSessionAlertAndSubscriberCoordinator.joinedDroppedFilenames([]),
            ""
        )
        XCTAssertEqual(
            PTYSessionAlertAndSubscriberCoordinator.joinedDroppedFilenames(["/tmp/a", "/tmp/b"]),
            "/tmp/a /tmp/b"
        )
    }

    func testIsOnLocalhost() {
        XCTAssertTrue(PTYSessionAlertAndSubscriberCoordinator.isOnLocalhost(hostExists: false, hostIsLocalhost: false))
        XCTAssertTrue(PTYSessionAlertAndSubscriberCoordinator.isOnLocalhost(hostExists: true, hostIsLocalhost: true))
        XCTAssertFalse(PTYSessionAlertAndSubscriberCoordinator.isOnLocalhost(hostExists: true, hostIsLocalhost: false))
    }

    func testEnableOffscreenMarkAlertsIfNeeded() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.alertAndSubscriberCoordinator

        coordinator.temporarilySuspendOffscreenMarkAlerts = false
        coordinator.enableOffscreenMarkAlertsIfNeeded()
        XCTAssertFalse(coordinator.temporarilySuspendOffscreenMarkAlerts)

        coordinator.temporarilySuspendOffscreenMarkAlerts = true
        coordinator.enableOffscreenMarkAlertsIfNeeded()
        XCTAssertFalse(coordinator.temporarilySuspendOffscreenMarkAlerts)
    }

    func testContentSubscribersAddAndRemove() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.alertAndSubscriberCoordinator
        let subscriber = NSObject()

        XCTAssertEqual(coordinator.contentSubscribers.count, 0)
        coordinator.addContentSubscriber(subscriber)
        XCTAssertEqual(coordinator.contentSubscribers.count, 1)
        XCTAssertTrue(coordinator.contentSubscribers.contains(subscriber))

        coordinator.removeContentSubscriber(subscriber)
        XCTAssertEqual(coordinator.contentSubscribers.count, 0)
    }

    func testProfileDidChangeFlag() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.alertAndSubscriberCoordinator

        coordinator.profileDidChange = true
        XCTAssertTrue(coordinator.profileDidChange)
        coordinator.profileDidChange = false
        XCTAssertFalse(coordinator.profileDidChange)
    }
}
