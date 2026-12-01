import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowBroadcastTests: XCTestCase {
    func testCustomDomainUsesLocalPanesAndSkipsForeignWindow() throws {
        let fixture = TerminalWindowTestFixture()
        let otherWindow = TerminalWindowTestFixture()
        defer {
            otherWindow.close()
            fixture.close()
        }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let second = fixture.split(first, vertically: true)
        let foreign = try XCTUnwrap(otherWindow.terminal.currentSession())
        terminal.setBroadcastingSessions([[first, second, foreign]])
        let recipients = try XCTUnwrap(terminal.broadcastSessions())
        XCTAssertEqual(Set(recipients.map(\.guid)), Set([first.guid, second.guid]))
        terminal.setBroadcastingSessions([])
        XCTAssertTrue(terminal.broadcastSessions().isEmpty)
    }

    func testDelegateFindsOriginatingTabAfterSelectionChanged() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let split = fixture.split(first, vertically: true)
        let secondTab = fixture.addTab()
        let helper = iTermBroadcastInputHelper()
        helper.delegate = terminal
        XCTAssertEqual(terminal.broadcastSessionsInCurrentTab(for: helper, includingExited: true), [secondTab.guid])
        XCTAssertEqual(Set(terminal.broadcastSessions(for: helper, inTabContaining: split.guid, includingExited: false)),
                       Set([first.guid, split.guid]))
        XCTAssertEqual(terminal.broadcastSessions(for: helper, inTabContaining: "missing", includingExited: false), [])
    }
}
