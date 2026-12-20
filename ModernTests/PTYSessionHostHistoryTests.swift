import XCTest
@testable import iTerm2SharedARC

final class PTYSessionHostHistoryTests: XCTestCase {
    private let history = PTYSessionHostHistory()
    private let local = VT100RemoteHost(username: "me", hostname: "mac-2.local", locality: .localhost)
    private let jump = VT100RemoteHost(username: "me", hostname: "jump", locality: .remote)
    private let server = VT100RemoteHost(username: "me", hostname: "server", locality: .remote)

    func testOnlyOrdinaryHostChangesResetTerminalModes() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_PREVENT_APS: true]
        let renamed = VT100RemoteHost(username: "me", hostname: "mac-3.local", locality: .localhost)
        let otherUser = VT100RemoteHost(username: "root", hostname: "jump", locality: .remote)
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminal?.sendResizeNotifications = true
        })
        func change(_ host: VT100RemoteHost, ssh: Bool = false, expectResize: Bool = true) {
            session.screenCurrentHostDidChange(host, pwd: nil, viaSSHIntegration: ssh)
            XCTAssertTrue(session.currentHost === host)
            session.screen.performBlock(joinedThreads: { terminal, _, _ in
                XCTAssertEqual(terminal?.sendResizeNotifications, expectResize, host.description)
            })
        }
        change(local)
        change(renamed)
        change(jump, ssh: true)
        change(otherUser)
        change(server, expectResize: false)
    }

    func testHostReportsPublishFrozenLocalityAndClearUnknownValues() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_PREVENT_APS: true]
        let scope = session.genericScope
        session.screenCurrentHostDidChange(local, pwd: nil, viaSSHIntegration: true)
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionIsLocalhost) as? Bool, true)
        session.screenCurrentHostDidChange(jump, pwd: nil, viaSSHIntegration: true)
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionIsLocalhost) as? Bool, false)
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionHostname) as? String, "jump")
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionUsername) as? String, "me")
        let legacy = VT100RemoteHost(username: nil, hostname: "old", locality: .unknown)
        session.screenCurrentHostDidChange(legacy, pwd: nil, viaSSHIntegration: true)
        XCTAssertNil(scope.value(forVariableName: iTermVariableKeySessionIsLocalhost))
        XCTAssertNil(scope.value(forVariableName: iTermVariableKeySessionUsername))
        session.screenCurrentDirectoryDidChange(to: "/work", remoteHost: legacy)
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionPath) as? String, "/work")
        session.screenCurrentDirectoryDidChange(to: nil, remoteHost: nil)
        XCTAssertNil(scope.value(forVariableName: iTermVariableKeySessionPath))
    }

    func testReturningToRenamedLocalhostPopsNestedHosts() throws {
        XCTAssertNil(history.transition(to: jump, leaving: local, keyMappingMode: .raw,
                                        iconName: nil, windowName: "editor"))
        XCTAssertNil(history.transition(to: server, leaving: jump, keyMappingMode: .standard,
                                        iconName: "jump", windowName: nil))

        let renamed = VT100RemoteHost(username: "me", hostname: "mac-3.local", locality: .localhost)
        let saved = try XCTUnwrap(history.transition(to: renamed, leaving: server, keyMappingMode: .standard,
                                                     iconName: "server", windowName: nil))
        XCTAssertEqual(saved.keyMappingMode, .raw)
        XCTAssertNil(saved.iconName)
        XCTAssertEqual(saved.windowName, "editor")
        XCTAssertFalse(saved.titlesDiffer(iconName: "", windowName: "editor"))
        XCTAssertTrue(saved.titlesDiffer(iconName: "server", windowName: "editor"))
        XCTAssertTrue(saved.titlesDiffer(iconName: nil, windowName: nil))

        XCTAssertNil(history.transition(to: jump, leaving: renamed, keyMappingMode: .standard,
                                        iconName: nil, windowName: nil))
    }

    func testReturningOneLevelPreservesOuterHost() {
        _ = history.transition(to: jump, leaving: local, keyMappingMode: .raw, iconName: nil, windowName: nil)
        _ = history.transition(to: server, leaving: jump, keyMappingMode: .standard, iconName: "jump", windowName: nil)
        XCTAssertEqual(history.transition(to: jump, leaving: server, keyMappingMode: .raw,
                                          iconName: nil, windowName: nil)?.iconName, "jump")
        XCTAssertEqual(history.transition(to: local, leaving: jump, keyMappingMode: .standard,
                                          iconName: nil, windowName: nil)?.keyMappingMode, .raw)
    }

    func testUserInitiatedResetDiscardsSavedModesAndTitles() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let history = session.swiftState.hostHistory
        _ = history.transition(to: jump, leaving: local, keyMappingMode: .raw, iconName: "old", windowName: nil)
        session.userInitiatedReset()
        XCTAssertNil(history.transition(to: local, leaving: jump, keyMappingMode: .standard,
                                        iconName: nil, windowName: nil))
    }
}
