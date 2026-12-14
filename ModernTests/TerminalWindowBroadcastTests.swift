import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowBroadcastTests: XCTestCase {
    private final class RecordingPane: PTYSession {
        var writes = [String]()

        override func writeTaskNoBroadcast(_ string: String, encoding: UInt, forceEncoding: Bool, reporting: Bool) {
            writes.append(string)
        }
    }

    private func addRecorder(to target: PTYSession, in terminal: PseudoTerminal) throws -> RecordingPane {
        let pane = try XCTUnwrap(RecordingPane(synthetic: false))
        pane.profile = target.profile
        terminal.splitVertically(true, before: false, adding: pane, targetSession: target, performSetup: true)
        return pane
    }

    func testWriteUsesOriginatingGroupAfterChangingTabs() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let firstPeer = try addRecorder(to: first, in: terminal)
        let second = fixture.addTab()
        let secondPeer = try addRecorder(to: second, in: terminal)
        terminal.setBroadcastingSessions([[first, firstPeer], [second, secondPeer]])

        first.writeTask("background")
        XCTAssertEqual(firstPeer.writes, ["background"])
        XCTAssertEqual(secondPeer.writes, [])
        second.writeTask("foreground")
        XCTAssertEqual(firstPeer.writes, ["background"])
        XCTAssertEqual(secondPeer.writes, ["foreground"])
        first.setSessionTmuxMode(TMUX_CLIENT)
        defer { first.setSessionTmuxMode(TMUX_NONE) }
        first.writeTask("tmux")
        XCTAssertEqual(firstPeer.writes, ["background", "tmux"])
        XCTAssertEqual(secondPeer.writes, ["foreground"])
    }

    func testScrollToEndDoesNotMoveAnotherGroup() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let peer = fixture.split(first, vertically: true)
        let second = fixture.addTab()
        let other = fixture.split(second, vertically: true)
        terminal.setBroadcastingSessions([[first, peer], [second, other]])
        let peerScroller = try XCTUnwrap(peer.view?.scrollview.ptyVerticalScroller())
        let otherScroller = try XCTUnwrap(other.view?.scrollview.ptyVerticalScroller())
        peerScroller.userScroll = true
        otherScroller.userScroll = true
        terminal.broadcastScroll(toEnd: first)
        XCTAssertFalse(peerScroller.userScroll)
        XCTAssertTrue(otherScroller.userScroll)
    }

    func testOverlappingGroupsKeepTheFirstValidAssignment() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let peer = try addRecorder(to: first, in: terminal)
        let other = fixture.addTab()
        let otherPeer = try addRecorder(to: other, in: terminal)
        terminal.setBroadcastingSessions([[first, first], [first, peer], [peer, other, otherPeer]])
        first.writeTask("one")
        other.writeTask("two")
        XCTAssertEqual(peer.writes, ["one"])
        XCTAssertEqual(otherPeer.writes, ["two"])
    }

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

    func testTabBroadcastStaysWithItsTabAndRespectsTheWarning() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let peer = try addRecorder(to: first, in: terminal)
        let warning = BroadcastWarning()
        let saved = iTermWarning.warningHandler()
        iTermWarning.setWarningHandler(warning)
        defer { iTermWarning.setWarningHandler(saved) }

        terminal.setBroadcastMode(.BROADCAST_TO_ALL_PANES)
        XCTAssertTrue(terminal.broadcastSessions().isEmpty)
        warning.response = .alertFirstButtonReturn
        terminal.setBroadcastMode(.BROADCAST_TO_ALL_PANES)
        XCTAssertEqual(Set(terminal.broadcastSessions()), [first, peer])
        let second = fixture.addTab()
        let other = try addRecorder(to: second, in: terminal)
        XCTAssertTrue(terminal.broadcastSessions().isEmpty)
        terminal.setBroadcastMode(.BROADCAST_TO_ALL_PANES)
        first.writeTask("first tab")
        XCTAssertEqual(peer.writes, ["first tab"])
        XCTAssertTrue(other.writes.isEmpty)
        terminal.setBroadcastMode(.BROADCAST_TO_ALL_TABS)
        XCTAssertEqual(Set(terminal.broadcastSessions()), [first, peer, second, other])
        terminal.setBroadcastMode(.BROADCAST_OFF)
        XCTAssertTrue(terminal.broadcastSessions().isEmpty)
    }

    private final class BroadcastWarning: NSObject, iTermWarningHandler {
        var response = NSApplication.ModalResponse.alertSecondButtonReturn
        func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
            response
        }
    }

    func testOnlyDesignatedSourceCanWriteToItsPeers() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let second = try addRecorder(to: first, in: terminal)
        let observer = try addRecorder(to: second, in: terminal)
        terminal.setBroadcastingSessions([[first, second, observer]])
        let source = try XCTUnwrap(terminal.currentSession())
        let other = source === first ? second : first
        let action = NSSelectorFromString("toggleBroadcastSource:")
        XCTAssertTrue(terminal.tryToPerform(action, with: nil))
        other.writeTask("blocked")
        source.writeTask("allowed")
        XCTAssertEqual(observer.writes, ["allowed"])
        XCTAssertTrue(terminal.tryToPerform(action, with: nil))
        other.writeTask("allowed again")
        XCTAssertEqual(observer.writes, ["allowed", "allowed again"])
    }

    func testTogglingBuildsAndDissolvesAGroup() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let first = try XCTUnwrap(terminal.currentSession())
        let second = fixture.split(first, vertically: true)
        let current = try XCTUnwrap(terminal.currentSession())
        let other = current === first ? second : first
        terminal.toggleBroadcastingInput(to: current)
        XCTAssertEqual(terminal.broadcastSessions(), [current])
        terminal.toggleBroadcastingInput(to: other)
        XCTAssertEqual(Set(terminal.broadcastSessions()), [first, second])
        terminal.toggleBroadcastingInput(to: other)
        XCTAssertTrue(terminal.broadcastSessions().isEmpty)
    }
}
