//
//  TerminalWindowRestorationCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowRestorationCoordinatorTests: XCTestCase {
    func testWindowRestorationEnabled() {
        XCTAssertTrue(TerminalWindowRestorationCoordinator.windowRestorationEnabled(
            isHotKeyWindow: true,
            openArrangementAtStartup: true,
            openNoWindowsAtStartup: true
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.windowRestorationEnabled(
            isHotKeyWindow: false,
            openArrangementAtStartup: true,
            openNoWindowsAtStartup: false
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.windowRestorationEnabled(
            isHotKeyWindow: false,
            openArrangementAtStartup: false,
            openNoWindowsAtStartup: true
        ))
        XCTAssertTrue(TerminalWindowRestorationCoordinator.windowRestorationEnabled(
            isHotKeyWindow: false,
            openArrangementAtStartup: false,
            openNoWindowsAtStartup: false
        ))
    }

    func testShouldSaveRestorableState() {
        XCTAssertFalse(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: true,
            windowRestorationEnabled: true,
            legacy: true,
            isHotKeyWindow: false,
            allTabsAreTmuxTabs: false
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: false,
            legacy: true,
            isHotKeyWindow: false,
            allTabsAreTmuxTabs: false
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: true,
            legacy: true,
            isHotKeyWindow: true,
            allTabsAreTmuxTabs: false
        ))
        XCTAssertTrue(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: true,
            legacy: false,
            isHotKeyWindow: true,
            allTabsAreTmuxTabs: false
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: true,
            legacy: true,
            isHotKeyWindow: false,
            allTabsAreTmuxTabs: true
        ))
        XCTAssertTrue(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: true,
            legacy: true,
            isHotKeyWindow: false,
            allTabsAreTmuxTabs: false
        ))
    }

    func testExpurgatedInitialProfileKeepsOnlyAllowedKeys() {
        let profile: [AnyHashable: Any] = [
            KEY_CUSTOM_WINDOW_TITLE: "Work",
            KEY_USE_CUSTOM_WINDOW_TITLE: true,
            KEY_DISABLE_AUTO_FRAME: false,
            KEY_NAME: "Secret Profile Name",
            KEY_COMMAND_LINE: "secret"
        ]
        let expurgated = TerminalWindowRestorationCoordinator.expurgatedInitialProfile(profile)
        XCTAssertEqual(expurgated.count, 3)
        XCTAssertEqual(expurgated[KEY_CUSTOM_WINDOW_TITLE] as? String, "Work")
        XCTAssertEqual(expurgated[KEY_USE_CUSTOM_WINDOW_TITLE] as? Bool, true)
        XCTAssertEqual(expurgated[KEY_DISABLE_AUTO_FRAME] as? Bool, false)
        XCTAssertNil(expurgated[KEY_NAME])
        XCTAssertNil(expurgated[KEY_COMMAND_LINE])
    }

    func testGetAndResetRestorableState() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowRestorationCoordinator(terminal: terminal)
        XCTAssertFalse(coordinator.getAndResetRestorableState())
        coordinator.invalidateRestorableState()
        XCTAssertTrue(coordinator.getAndResetRestorableState())
        XCTAssertFalse(coordinator.getAndResetRestorableState())
        coordinator.invalidate()
        XCTAssertTrue(coordinator.doNotSetRestorableState)
    }

    func testArrangementPassesTest() {
        let session: [AnyHashable: Any] = ["GUID": "abc"]
        let tab: [AnyHashable: Any] = [TAB_ARRANGEMENT_ROOT: [TAB_ARRANGEMENT_SESSION: session]]
        let window: [AnyHashable: Any] = [TERMINAL_ARRANGEMENT_TABS: [tab]]
        XCTAssertTrue(TerminalWindowRestorationCoordinator.arrangement(window) {
            ($0["GUID"] as? String) == "abc"
        })
        XCTAssertFalse(TerminalWindowRestorationCoordinator.arrangement(window) {
            ($0["GUID"] as? String) == "xyz"
        })
    }
}
