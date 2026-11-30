import XCTest
@testable import iTerm2SharedARC

final class PTYSessionHostHistoryTests: XCTestCase {
    private let history = PTYSessionHostHistory()
    private let local = VT100RemoteHost(username: "me", hostname: "mac-2.local", locality: .localhost)
    private let jump = VT100RemoteHost(username: "me", hostname: "jump", locality: .remote)
    private let server = VT100RemoteHost(username: "me", hostname: "server", locality: .remote)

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
