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
        let mode = TmuxPaneKeyMode.mode(for: "Vi")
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

        coordinator.setTmuxPaneKeyModeString("unknown-mode-xyz")
        XCTAssertNil(coordinator.tmuxPaneKeyMode)

        coordinator.uninstallTmuxForegroundJobMonitor()
        coordinator.uninstallTmuxTitleMonitor()
        coordinator.deactivateStatusBarMonitor()
        coordinator.invalidateAllForDealloc()
    }
}
