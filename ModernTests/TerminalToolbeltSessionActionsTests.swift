import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalToolbeltSessionActionsTests: XCTestCase {
    func testToolbeltFollowsSelectedTabButCanLocateInactivePane() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let second = fixture.addTab()
        XCTAssertEqual(terminal.toolbeltCurrentSessionGUID(), second.guid)
        XCTAssertTrue(terminal.toolbeltWindowContainsSession(withGUID: first.guid))
        XCTAssertFalse(terminal.toolbeltCurrentSessionHasGuid(first.guid))
        XCTAssertTrue(terminal.toolbeltCurrentSessionHasGuid(second.guid))
        XCTAssertFalse(terminal.toolbeltWindowContainsSession(withGUID: "missing"))
    }

    func testToolbeltRenamesAndRemovesVisibleSessionBookmark() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let session = try XCTUnwrap(terminal.currentSession())
        session.saveScrollPosition(withName: "before")
        session.sync()
        let mark = try XCTUnwrap(terminal.toolbeltNamedMarks()?.first)
        terminal.toolbeltRenameNamedMark(mark, to: "after")
        session.sync()
        XCTAssertEqual(terminal.toolbeltNamedMarks()?.first?.name, "after")
        terminal.toolbeltRemoveNamedMark(mark)
        session.sync()
        XCTAssertTrue(terminal.toolbeltNamedMarks()?.isEmpty == true)
    }
}
