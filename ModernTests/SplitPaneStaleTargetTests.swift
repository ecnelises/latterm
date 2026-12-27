import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SplitPaneStaleTargetTests: XCTestCase {
    // Pause the directory lookup while the layout changes.
    private final class Target: PTYSession {
        var resolve: ((String?) -> Void)?
        override func initialDirectoryForNewSession(sshIdentity: SSHIdentity?, completion: @escaping (String?) -> Void) {
            resolve = completion
        }
    }

    private final class Factory: iTermSessionFactory {
        var created = 0
        var launches = 0
        var rejectLaunch = false
        var directory: String?

        override func newSession(withProfile profile: [AnyHashable: Any], parent: PTYSession?) -> PTYSession {
            created += 1
            return super.newSession(withProfile: profile, parent: parent)
        }

        override func attachOrLaunch(with request: SessionLaunchRequest) {
            launches += 1
            directory = request.oldCWD
            request.completion?(rejectLaunch ? nil : request.session, !rejectLaunch)
            request.ready?(!rejectLaunch)
        }
    }

    private final class Terminal: PseudoTerminal {
        let factory = Factory()
        override var sessionFactory: iTermSessionFactory! { factory }
    }

    private func makeTerminal() throws -> (Terminal, Target) {
        let profile = try XCTUnwrap(ProfileModel.sharedInstance()?.defaultBookmark())
        let terminal = try XCTUnwrap(Terminal(smartLayout: false, windowType: .WINDOW_TYPE_NORMAL,
                                              savedWindowType: .WINDOW_TYPE_NORMAL,
                                              percentage: iTermPercentage(width: 0, height: 0),
                                              screen: -1, profile: profile))
        terminal.window?.setFrame(NSRect(x: 0, y: 0, width: 1200, height: 900), display: false)
        let target = try XCTUnwrap(Target(synthetic: false))
        target.profile = profile
        terminal.addSession(inNewTab: target)
        XCTAssertTrue(terminal.currentTab()?.activeSession === target)
        return (terminal, target)
    }

    private final class Events {
        var created = [Bool]()
        var ready = [Bool]()
        var child: PTYSession?
    }

    private func split(in terminal: Terminal, target: PTYSession?) -> Events {
        let events = Events()
        terminal.asyncSplitVertically(true, before: false, profile: ProfileModel.sharedInstance()?.defaultBookmark(),
                                      targetSession: target, completion: { session, ok in
            XCTAssertEqual(session != nil, ok)
            events.created.append(ok)
            events.child = session
        }, ready: { session, ok in
            XCTAssertEqual(session != nil, ok)
            events.ready.append(ok)
        })
        return events
    }

    private func assertRefused(_ events: Events, in terminal: Terminal) {
        XCTAssertEqual(events.created, [false])
        XCTAssertEqual(events.ready, [false])
        XCTAssertNil(events.child)
        XCTAssertEqual(terminal.factory.created, 0)
        XCTAssertEqual(terminal.factory.launches, 0)
        XCTAssertEqual(terminal.currentTab()?.sessions()?.count, 1)
    }

    func testSplitWithTargetNotInWindowFailsCleanly() throws {
        let (terminal, _) = try makeTerminal()
        defer { terminal.window?.close() }
        let stranger = try XCTUnwrap(Target(synthetic: false))
        assertRefused(split(in: terminal, target: stranger), in: terminal)
    }

    func testSplitWithTargetInAnotherWindowFailsCleanly() throws {
        let (terminal, _) = try makeTerminal()
        let (other, target) = try makeTerminal()
        defer { terminal.window?.close(); other.window?.close() }
        assertRefused(split(in: terminal, target: target), in: terminal)
        XCTAssertEqual(other.currentTab()?.sessions()?.count, 1)
        XCTAssertNil(target.resolve)
    }

    func testSplitWithNilTargetFailsCleanly() throws {
        let (terminal, _) = try makeTerminal()
        defer { terminal.window?.close() }
        assertRefused(split(in: terminal, target: nil), in: terminal)
    }

    func testLockingDuringDirectoryLookupRejectsThePendingSplit() throws {
        let (terminal, target) = try makeTerminal()
        defer { terminal.window?.close() }
        let events = split(in: terminal, target: target)
        let resolve = try XCTUnwrap(target.resolve)
        target.resolve = nil
        _ = terminal.perform(NSSelectorFromString("toggleLayoutLocked:"), with: nil)
        resolve("/tmp")
        assertRefused(events, in: terminal)
    }

    func testPinningTargetDuringDirectoryLookupLeavesNoRoomForNewPane() throws {
        let (terminal, target) = try makeTerminal()
        defer { terminal.window?.close() }
        let events = split(in: terminal, target: target)
        let resolve = try XCTUnwrap(target.resolve)
        target.resolve = nil
        let view = try XCTUnwrap(target.view)
        let tab = try XCTUnwrap(terminal.currentTab())
        view.preferredWidth = NSNumber(value: Double(tab.realRootView.bounds.width))
        resolve("/tmp")
        assertRefused(events, in: terminal)
        XCTAssertTrue(tab.activeSession === target)
    }

    func testCancellationWhilePromptingRemovesOnlyTheProvisionalPane() throws {
        let (terminal, target) = try makeTerminal()
        defer { terminal.window?.close() }
        terminal.factory.rejectLaunch = true
        let events = split(in: terminal, target: target)
        let resolve = try XCTUnwrap(target.resolve)
        target.resolve = nil
        resolve("/tmp")
        XCTAssertEqual(events.created, [false])
        XCTAssertEqual(events.ready, [false])
        XCTAssertNil(events.child)
        XCTAssertEqual(terminal.factory.launches, 1)
        XCTAssertEqual(terminal.currentTab()?.sessions()?.count, 1)
        XCTAssertTrue(terminal.currentSession() === target)
    }

    func testSplittingAnInactiveTabUsesItsDirectoryAndKeepsTheCurrentSelection() throws {
        let (terminal, target) = try makeTerminal()
        defer { terminal.window?.close() }
        let original = try XCTUnwrap(terminal.currentTab())
        let other = try XCTUnwrap(Target(synthetic: false))
        other.profile = target.profile
        terminal.addSession(inNewTab: other)
        let current = try XCTUnwrap(terminal.currentTab())
        XCTAssertFalse(current === original)
        let events = split(in: terminal, target: target)
        XCTAssertNil(other.resolve)
        let resolve = try XCTUnwrap(target.resolve)
        target.resolve = nil
        resolve("/tmp")
        XCTAssertEqual(events.created, [true])
        XCTAssertEqual(events.ready, [true])
        XCTAssertTrue(terminal.tab(for: events.child) === original)
        XCTAssertEqual(original.sessions()?.count, 2)
        XCTAssertEqual(current.sessions()?.count, 1)
        XCTAssertTrue(terminal.currentTab() === current)
    }

    func testSplitWithTargetInWindowSplitsOnlyOnce() throws {
        let (terminal, target) = try makeTerminal()
        defer { terminal.window?.close() }
        let events = split(in: terminal, target: target)
        let resolve = try XCTUnwrap(target.resolve)
        target.resolve = nil
        XCTAssertTrue(events.created.isEmpty)
        XCTAssertTrue(events.ready.isEmpty)
        resolve("/tmp")
        resolve("/wrong")
        XCTAssertEqual(events.created, [true])
        XCTAssertEqual(events.ready, [true])
        XCTAssertNotNil(events.child)
        XCTAssertEqual(terminal.factory.created, 1)
        XCTAssertEqual(terminal.factory.launches, 1)
        XCTAssertEqual(terminal.factory.directory, "/tmp")
        XCTAssertEqual(terminal.currentTab()?.sessions()?.count, 2)
    }
}
