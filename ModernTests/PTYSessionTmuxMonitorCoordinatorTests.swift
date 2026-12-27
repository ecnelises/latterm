//
//  PTYSessionTmuxMonitorCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionTmuxMonitorCoordinatorTests: XCTestCase {
    func testPaneTargetString() {
        XCTAssertEqual(PTYSessionTmuxMonitorCoordinator.paneTargetString(for: 0), "%0")
        XCTAssertEqual(PTYSessionTmuxMonitorCoordinator.paneTargetString(for: 42), "%42")
    }

    func testSupportsTmuxStatusBarMonitor() {
        XCTAssertFalse(PTYSessionTmuxMonitorCoordinator.supportsTmuxStatusBarMonitor(minimumServerVersion: nil))
        XCTAssertFalse(PTYSessionTmuxMonitorCoordinator.supportsTmuxStatusBarMonitor(minimumServerVersion: 2.8))
        XCTAssertTrue(PTYSessionTmuxMonitorCoordinator.supportsTmuxStatusBarMonitor(minimumServerVersion: 2.9))
        XCTAssertTrue(PTYSessionTmuxMonitorCoordinator.supportsTmuxStatusBarMonitor(minimumServerVersion: 3.5))
    }

    func testEffectiveTmuxPaneKeyMode() {
        let mode = TmuxPaneKeyMode.mode(for: "Ext 2")
        XCTAssertNotNil(mode)
        XCTAssertNil(PTYSessionTmuxMonitorCoordinator.effectiveTmuxPaneKeyMode(
            isTmuxClient: false,
            serverEncodesAllKeys: true,
            paneKeyMode: mode
        ))
        XCTAssertNil(PTYSessionTmuxMonitorCoordinator.effectiveTmuxPaneKeyMode(
            isTmuxClient: true,
            serverEncodesAllKeys: false,
            paneKeyMode: mode
        ))
        XCTAssertEqual(
            PTYSessionTmuxMonitorCoordinator.effectiveTmuxPaneKeyMode(
                isTmuxClient: true,
                serverEncodesAllKeys: true,
                paneKeyMode: mode
            ),
            mode
        )
    }

    func testCoordinatorFlagsAndSafeTeardown() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.tmuxMonitorCoordinator

        coordinator.tmuxTitleOutOfSync = true
        XCTAssertTrue(coordinator.tmuxTitleOutOfSync)
        coordinator.profileSessionNameDidEndEditing(guid: "nonexistent")
        XCTAssertTrue(coordinator.tmuxTitleOutOfSync)

        coordinator.setTmuxPaneKeyModeString("Kitty 7")
        XCTAssertEqual(coordinator.tmuxPaneKeyMode?.kittyFlags, 7)
        coordinator.setTmuxPaneKeyModeString(nil)
        XCTAssertNil(coordinator.tmuxPaneKeyMode)
        coordinator.setTmuxPaneKeyModeString("unknown-mode-xyz")
        XCTAssertNil(coordinator.tmuxPaneKeyMode)

        coordinator.setTmuxPaneKeyModeString("Ext 2")
        XCTAssertEqual(coordinator.tmuxPaneKeyMode?.modifyOtherKeys, 2)
        coordinator.invalidateAll()
        XCTAssertFalse(coordinator.tmuxTitleOutOfSync)
        XCTAssertNil(coordinator.tmuxPaneKeyMode)
        coordinator.invalidateAll()
    }

    func testTmuxFontSyncPolicy() {
        XCTAssertFalse(PTYSessionTmuxFontSyncPolicy.shouldApplyFontUpdate(
            exited: true,
            isTmuxClient: true,
            matchesController: true,
            variableWindowSize: false,
            notificationWindow: 1,
            sessionWindow: 1
        ))
        XCTAssertFalse(PTYSessionTmuxFontSyncPolicy.shouldApplyFontUpdate(
            exited: false,
            isTmuxClient: false,
            matchesController: true,
            variableWindowSize: false,
            notificationWindow: 1,
            sessionWindow: 1
        ))
        XCTAssertFalse(PTYSessionTmuxFontSyncPolicy.shouldApplyFontUpdate(
            exited: false,
            isTmuxClient: true,
            matchesController: false,
            variableWindowSize: false,
            notificationWindow: 1,
            sessionWindow: 1
        ))
        XCTAssertTrue(PTYSessionTmuxFontSyncPolicy.shouldApplyFontUpdate(
            exited: false,
            isTmuxClient: true,
            matchesController: true,
            variableWindowSize: false,
            notificationWindow: 1,
            sessionWindow: 2
        ))
        XCTAssertFalse(PTYSessionTmuxFontSyncPolicy.shouldApplyFontUpdate(
            exited: false,
            isTmuxClient: true,
            matchesController: true,
            variableWindowSize: true,
            notificationWindow: 1,
            sessionWindow: 2
        ))
        XCTAssertTrue(PTYSessionTmuxFontSyncPolicy.shouldApplyFontUpdate(
            exited: false,
            isTmuxClient: true,
            matchesController: true,
            variableWindowSize: true,
            notificationWindow: 2,
            sessionWindow: 2
        ))
    }
}
