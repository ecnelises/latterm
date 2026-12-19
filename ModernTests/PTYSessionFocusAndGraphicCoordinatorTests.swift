//
//  PTYSessionFocusAndGraphicCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionFocusAndGraphicCoordinatorTests: XCTestCase {
    func testShouldApplyFocusChange() {
        XCTAssertTrue(PTYSessionFocusAndGraphicCoordinator.shouldApplyFocusChange(
            currentFocused: false,
            newFocused: true,
            disableCount: 0,
            passwordManagerOpen: false,
            isTmuxGateway: false
        ))
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldApplyFocusChange(
            currentFocused: true,
            newFocused: true,
            disableCount: 0,
            passwordManagerOpen: false,
            isTmuxGateway: false
        ))
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldApplyFocusChange(
            currentFocused: false,
            newFocused: true,
            disableCount: 1,
            passwordManagerOpen: false,
            isTmuxGateway: false
        ))
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldApplyFocusChange(
            currentFocused: false,
            newFocused: true,
            disableCount: 0,
            passwordManagerOpen: true,
            isTmuxGateway: false
        ))
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldApplyFocusChange(
            currentFocused: false,
            newFocused: true,
            disableCount: 0,
            passwordManagerOpen: false,
            isTmuxGateway: true
        ))
    }

    func testShouldReloadAutomaticGraphic() {
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldReloadAutomaticGraphic(
            icon: .custom,
            exited: false,
            isTmuxClient: false,
            tmuxJobName: nil,
            effectiveRootPid: 123,
            enabled: true,
            hasDeepestForegroundJob: true
        ))
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldReloadAutomaticGraphic(
            icon: .automatic,
            exited: true,
            isTmuxClient: false,
            tmuxJobName: nil,
            effectiveRootPid: 123,
            enabled: true,
            hasDeepestForegroundJob: true
        ))
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldReloadAutomaticGraphic(
            icon: .automatic,
            exited: false,
            isTmuxClient: true,
            tmuxJobName: "",
            effectiveRootPid: nil,
            enabled: true,
            hasDeepestForegroundJob: false
        ))
        XCTAssertTrue(PTYSessionFocusAndGraphicCoordinator.shouldReloadAutomaticGraphic(
            icon: .automatic,
            exited: false,
            isTmuxClient: true,
            tmuxJobName: "vim",
            effectiveRootPid: nil,
            enabled: true,
            hasDeepestForegroundJob: false
        ))
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldReloadAutomaticGraphic(
            icon: .automatic,
            exited: false,
            isTmuxClient: false,
            tmuxJobName: nil,
            effectiveRootPid: 0,
            enabled: true,
            hasDeepestForegroundJob: true
        ))
        XCTAssertFalse(PTYSessionFocusAndGraphicCoordinator.shouldReloadAutomaticGraphic(
            icon: .automatic,
            exited: false,
            isTmuxClient: false,
            tmuxJobName: nil,
            effectiveRootPid: 42,
            enabled: true,
            hasDeepestForegroundJob: false
        ))
        XCTAssertTrue(PTYSessionFocusAndGraphicCoordinator.shouldReloadAutomaticGraphic(
            icon: .automatic,
            exited: false,
            isTmuxClient: false,
            tmuxJobName: nil,
            effectiveRootPid: 42,
            enabled: false,
            hasDeepestForegroundJob: false
        ))
    }

    func testPerformBlockWithoutFocusReportingBalancesCount() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = PTYSessionFocusAndGraphicCoordinator(session: session)
        XCTAssertFalse(coordinator.focused)
        XCTAssertFalse(coordinator.reportingFocus)
        var ranInner = false
        coordinator.performBlockWithoutFocusReporting {
            coordinator.performBlockWithoutFocusReporting {
                ranInner = true
                coordinator.setFocused(true)
                XCTAssertFalse(coordinator.focused)
            }
        }
        XCTAssertTrue(ranInner)
    }
}
