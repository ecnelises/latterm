import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class DetachedSessionTests: XCTestCase {
    func testFailedOrReentrantHandoffNeverLosesOwnership() throws {
        let store = DetachedSessionStore()
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let unrelated = try XCTUnwrap(PTYSession(synthetic: false))
        let record = iTermRestorableSession()
        record.sessions = [session]
        XCTAssertFalse(store.detach(session, record: nil) { XCTFail("Removed without an owner") })
        XCTAssertFalse(store.detach(unrelated, record: record) { XCTFail("Removed the wrong pane") })
        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertTrue(store.detach(session, record: record) {
            XCTAssertTrue(store.sessions.first === session)
            XCTAssertFalse(store.detach(session, record: record) { XCTFail("Removed twice") })
            XCTAssertFalse(store.restore(session) { _ in XCTFail("Restored during removal"); return true })
        })
        XCTAssertFalse(store.restore(session) { owner in
            XCTAssertTrue(owner === record)
            XCTAssertFalse(store.replace(session, with: unrelated))
            return false
        })
        XCTAssertTrue(store.sessions.first === session)
        XCTAssertTrue(store.restore(session) { owner in
            XCTAssertTrue(owner === record)
            XCTAssertFalse(store.restore(session) { _ in XCTFail("Restored twice"); return true })
            return true
        })
        XCTAssertTrue(store.sessions.isEmpty)
    }

    func testChannelSwapKeepsExactlyOneOwner() throws {
        let store = DetachedSessionStore()
        let old = try XCTUnwrap(PTYSession(synthetic: false))
        let new = try XCTUnwrap(PTYSession(synthetic: false))
        let record = iTermRestorableSession()
        record.sessions = [old]
        XCTAssertTrue(store.register(record))
        XCTAssertFalse(store.register(record))
        XCTAssertTrue(store.replace(old, with: new))
        XCTAssertFalse(store.replace(old, with: new))
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertTrue(store.sessions.first === new)
    }

    func testLockedPaneKeepsItsViewAndTab() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        session.locked = true
        XCTAssertFalse(session.canMoveToBackground)
        XCTAssertFalse(session.moveToBackground())
        XCTAssertTrue(fixture.terminal.currentSession() === session)
        XCTAssertTrue(session.textview?.delegate === session)
        XCTAssertTrue(session.textview?.dataSource === session.screen)
        session.locked = false
    }

    func testWorkspaceWatchSeesTabClosureAfterSessionLeavesLookup() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = fixture.addTab()
        let id = session.guid
        let snapshot = try await send(.init(operation: .events))
        XCTAssertTrue(try XCTUnwrap(snapshot.events).contains { $0.status.sessionID == id })
        fixture.terminal.closeSessionWithoutConfirmation(session)
        defer { session.swiftState.terminationUndoTimer?.fire() }
        XCTAssertFalse(TaskSession.current().contains { $0.id == id })
        let page = try await send(.init(operation: .events, cursor: snapshot.cursor))
        let events = try XCTUnwrap(page.events).filter { $0.status.sessionID == id }
        XCTAssertEqual(events.map(\.event), [.exited])
        XCTAssertNil(events.first?.status.commandID)
    }

    func testRunningShellKeepsItsIdentityAndProducesOutputWithoutAWindow() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = fixture.addTab()
        var profile = try XCTUnwrap(session.profile)
        profile[KEY_AUTOLOG] = false
        profile[KEY_INITIAL_TEXT] = ""
        profile[KEY_SEND_SESSION_ENDED_ALERT] = false
        profile[KEY_SET_LOCALE_VARS] = iTermSetLocalVarsMode.minimal.rawValue
        session.profile = profile
        session.endAction = .default
        let program = PTYSessionArrangementProgram(
            command: #"/bin/bash --noprofile --norc -c 'echo ready-first; read -rt 60 token || exit; printf "\033]133;A\007> \033]133;B\007build\n\033]133;C\007done-$token\n\033]133;D;7\007"; read -rt 60 token && echo back-$token; read -rt 60 quit'"#,
            customShell: "/bin/bash", environment: ["BASH_ENV": "/dev/null"], isUTF8: true, substitutions: [:])
        let started = expectation(description: "Shell started")
        let request = program.request(for: session, type: .paneObject, oldCWD: NSTemporaryDirectory(),
                                      hasContents: true, arrangementName: nil) { pane, success in
            XCTAssertTrue(success)
            if success { pane?.didFinishInitialization() }
            started.fulfill()
        }
        iTermSessionFactory().attachOrLaunch(with: request)
        defer {
            if session.delegate == nil { iTermBuriedSessions.sharedInstance()?.restore(session) }
            session.writeTaskNoBroadcast("quit\nquit\nquit\n")
        }
        await fulfillment(of: [started], timeout: 15)
        guard received("ready-first", from: session) else { return XCTFail("Shell never became ready") }
        let task = session.shell
        let pid = task.pid
        let id = session.guid
        XCTAssertGreaterThan(pid, 0)
        let anchor = TaskEventJournal.shared.cursor
        guard session.moveToBackground() else { return XCTFail("Could not detach the second tab") }
        XCTAssertNil(session.delegate)
        XCTAssertFalse(session.shell.paused)
        XCTAssertNil(session.textview?.delegate)
        XCTAssertFalse(session.moveToBackground())
        XCTAssertFalse(fixture.terminal.allSessions().contains(session))
        XCTAssertEqual(TaskSession.current().filter { $0.id == id }.map(\.pane), ["detached"])

        session.writeTaskNoBroadcast("background\n")
        guard received("done-background", from: session) else { return XCTFail("Detached PTY stopped reading") }
        let events = try await send(.init(operation: .events, session: id, cursor: anchor))
        XCTAssertEqual(events.events?.first?.event, .detached)
        let failure = try XCTUnwrap(events.events?.last { $0.event == .failed })
        XCTAssertEqual(failure.status.pane, "detached")
        XCTAssertEqual(failure.status.exitCode, 7)
        let result = try await send(.init(operation: .output, session: id, commandID: failure.status.commandID))
        XCTAssertTrue(try XCTUnwrap(result.output).contains("done-background"))
        iTermBuriedSessions.sharedInstance()?.restore(session)
        XCTAssertNotNil(session.delegate)
        XCTAssertTrue(session.shell === task)
        XCTAssertEqual(session.shell.pid, pid)
        XCTAssertEqual(session.guid, id)
        XCTAssertTrue(session.textview?.delegate === session)
        XCTAssertEqual(TaskSession.current().filter { $0.id == id }.map(\.location), [.tab])
        let resumed = try await send(.init(operation: .events, session: id, cursor: events.cursor))
        XCTAssertEqual(resumed.events?.map(\.event), [.attached])
        XCTAssertEqual(resumed.events?.first?.status.commandID, failure.status.commandID)
        session.writeTaskNoBroadcast("attached\n")
        XCTAssertTrue(received("back-attached", from: session))
    }

    // Output formatting resumes the Apple event on the main queue. Never
    // block that queue in a synchronous in-process send.
    private func send(_ query: LattermQuery) async throws -> LattermQuery.Reply {
        try await Task.detached { try query.send(to: getpid(), timeout: 5) }.value
    }

    private func received(_ marker: String, from session: PTYSession) -> Bool {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated {
                session.sync()
                let screen = session.screen
                return (screen.numberOfScrollbackLines()..<screen.numberOfLines()).contains {
                    screen.screenCharArray(forLine: $0).stringValue == marker
                }
            }
        }, object: nil)
        return XCTWaiter().wait(for: [ready], timeout: 15) == .completed
    }
}
