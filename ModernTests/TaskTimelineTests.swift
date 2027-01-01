import AppKit
import Carbon
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TaskTimelineTests: XCTestCase {
    /// Feed a whole command in one mutation, like a fast command arriving in
    /// a single PTY read. No shell needs to be installed or configured.
    private func run(_ name: String, in session: PTYSession, exit: Int?, output: String = "result") {
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminalPromptDidStart(false, kind: .initial, freshLine: true, aid: nil)
            state.appendString(atCursor: "$ ")
            state.terminalCommandDidStart()
            state.appendString(atCursor: name)
            state.appendCarriageReturnLineFeed()
            state.terminalCommandDidEnd()
            state.appendString(atCursor: output)
            state.appendCarriageReturnLineFeed()
            if let exit { state.terminalReturnCode(ofLastCommandWas: NSNumber(value: exit), aid: nil) }
        })
        session.screen.performBlock(joinedThreads: { _, _, _ in })
    }

    private func key(_ text: String, code: Int, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                      timestamp: 0, windowNumber: 0, context: nil, characters: text,
                                      charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)))
    }

    func testSessionMenuOpensOneWindowAndEscapeClosesIt() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let action = #selector(iTermApplicationDelegate.showTaskTimeline(_:))
        let items = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] }
        let item = try XCTUnwrap(items?.first { $0.action == action })
        XCTAssertTrue(NSApp.sendAction(action, to: item.target, from: item))
        let panel = TaskTimelinePanel.shared
        defer { panel.close() }
        XCTAssertTrue(panel.isVisible)
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let row = try XCTUnwrap(panel.rows.first { $0.key.sessionID == session.guid })
        XCTAssertEqual(row.state, .unavailable)
        XCTAssertFalse(row.hasOutput)
        XCTAssertTrue(panel.performKeyEquivalent(with: try key("f", code: kVK_ANSI_F, modifiers: .command)))
        XCTAssertNotNil(panel.search.currentEditor())
        panel.search.stringValue = "no such task"
        panel.changeScope()
        XCTAssertTrue(panel.rows.isEmpty)
        let escape = try key("\u{1b}", code: kVK_Escape)
        panel.sendEvent(escape)
        XCTAssertFalse(panel.rows.isEmpty)
        XCTAssertTrue(panel.isVisible)
        panel.sendEvent(escape)
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(panel.rows.isEmpty)
        panel.present()
        XCTAssertTrue(panel.isVisible)
        panel.close()
        XCTAssertTrue(panel.rows.isEmpty)
    }

    func testCompareFromTimelineKeepsFailedTaskSelected() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let panel = TaskTimelinePanel()
        panel.workspace = { TaskSession.current().filter { $0.id == session.guid } }
        defer {
            session.swiftState.commandOutputBrowser?.dismiss()
            panel.close()
        }
        run("make", in: session, exit: 0, output: "passed")
        run("make", in: session, exit: 1, output: "failed")
        panel.present()
        panel.scope.selectedSegment = TaskTimeline.Scope.failed.rawValue
        panel.changeScope()
        let selected = try XCTUnwrap(panel.selection?.key)
        XCTAssertTrue(panel.performKeyEquivalent(with: try key("d", code: kVK_ANSI_D, modifiers: .command)))
        let browser = try XCTUnwrap(session.swiftState.commandOutputBrowser)
        XCTAssertIdentical(panel.attachedSheet, browser.panel)
        XCTAssertEqual(browser.outputText, "- passed\n+ failed")
        XCTAssertTrue(browser.panel.inspect.isHidden)
        browser.cancel()
        XCTAssertFalse(browser.panel.inspect.isHidden)
        XCTAssertEqual(panel.selection?.key, selected)
    }

    func testInspectFailureInBackgroundWithoutReattachingIt() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = fixture.addTab()
        let id = session.guid
        let panel = TaskTimelinePanel()
        panel.workspace = { TaskSession.current().filter { $0.id == id } }
        defer {
            session.swiftState.commandOutputBrowser?.dismiss()
            if session.delegate == nil { iTermBuriedSessions.sharedInstance()?.restore(session) }
            panel.close()
        }
        run("swift build", in: session, exit: 65, output: "error: missing file")
        run("pwd", in: session, exit: 0, output: "/project")
        panel.present()
        XCTAssertEqual(panel.rows.count, 2)
        panel.scope.selectedSegment = TaskTimeline.Scope.failed.rawValue
        panel.changeScope()
        XCTAssertEqual(panel.rows.map(\.title), ["swift build"])
        let key = try XCTUnwrap(panel.selection?.key)
        XCTAssertTrue(panel.detach.isEnabled)
        panel.moveToBackground()
        XCTAssertNil(session.delegate)
        XCTAssertEqual(panel.selection?.key, key)
        XCTAssertFalse(panel.detach.isEnabled)
        XCTAssertTrue(panel.inspect.isEnabled)
        var copied = ""
        panel.copy = { copied = $0 }
        panel.copyQuery()
        XCTAssertEqual(copied, "latterm output --session \(id) --command \(try XCTUnwrap(key.commandID)) --json")
        panel.sendEvent(try self.key("\r", code: kVK_Return))
        let browser = try XCTUnwrap(session.swiftState.commandOutputBrowser)
        XCTAssertIdentical(panel.attachedSheet, browser.panel)
        XCTAssertEqual(browser.panel.heading.stringValue, "swift build")
        XCTAssertTrue(browser.panel.result.stringValue.contains("65"))
        XCTAssertNil(session.delegate)
        browser.nextCommand()
        XCTAssertEqual(browser.panel.heading.stringValue, "pwd")
        let closed = expectation(forNotification: NSWindow.didEndSheetNotification, object: panel)
        browser.dismiss()
        await fulfillment(of: [closed], timeout: 5)
        panel.scope.selectedSegment = TaskTimeline.Scope.background.rawValue
        panel.changeScope()
        XCTAssertEqual(panel.rows.count, 2)
        panel.showSession()
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(fixture.terminal.currentSession() === session)
    }

    func testEverySplitReportsItsOwnLocation() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let first = try XCTUnwrap(fixture.terminal.currentSession())
        let second = fixture.split(first, vertically: true)
        let panes = [first, second].map { TaskSession(session: $0, location: .tab) }
        XCTAssertNotEqual(panes[0].pane, panes[1].pane)
        XCTAssertTrue(panes[0].pane.hasSuffix("p0"))
        XCTAssertTrue(panes[1].pane.hasSuffix("p1"))
        let rows = TaskTimeline.rows(in: panes, journal: .shared)
        XCTAssertEqual(Set(rows.map(\.source)).count, 2)
    }

    func testSelectionStaysOnItsCommandAndNeverMovesToAReplacement() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let first = try XCTUnwrap(fixture.terminal.currentSession())
        let second = fixture.addTab()
        run("build", in: first, exit: 1)
        let panel = TaskTimelinePanel()
        defer { panel.close() }
        let a = TaskSession(session: first, location: .tab)
        let b = TaskSession(session: second, location: .tab)
        panel.workspace = { [a] }
        panel.present()
        let original = try XCTUnwrap(panel.selection?.key)
        run("update", in: second, exit: nil)
        panel.workspace = { [b, a] }
        panel.refresh()
        XCTAssertEqual(panel.rows.count, 2)
        XCTAssertEqual(panel.selection?.key, original)
        XCTAssertEqual(panel.rows.filter { $0.matches(.running, search: "UPD") }.count, 1)
        let missing = UUID().uuidString
        XCTAssertFalse(first.showCommandOutput(commandID: missing, in: panel))
        XCTAssertNil(panel.attachedSheet)
        XCTAssertNil(PTYSessionCommandOutput(session: first).select(commandID: missing))
        panel.workspace = { [b] }
        panel.refresh()
        XCTAssertNil(panel.selection)
        XCTAssertFalse(panel.inspect.isEnabled)
        run("replacement", in: second, exit: 0)
        panel.refresh()
        XCTAssertNil(panel.selection)
        panel.sendEvent(try key("\r", code: kVK_Return))
        XCTAssertNil(panel.attachedSheet)
        XCTAssertTrue(panel.isVisible)
    }

    func testLiveRefreshFollowsOneCommandFromRunningToFailed() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let panel = TaskTimelinePanel()
        defer { panel.close() }
        panel.workspace = { [TaskSession(session: session, location: .tab)] }
        run("make test", in: session, exit: nil)
        panel.present()
        let key = try XCTUnwrap(panel.selection?.key)
        XCTAssertEqual(panel.selection?.state, .running)
        XCTAssertFalse(panel.inspect.isEnabled)
        var query = ""
        panel.copy = { query = $0 }
        panel.copyQuery()
        let id = try XCTUnwrap(key.commandID)
        XCTAssertEqual(query, "latterm wait --session \(session.guid) --command \(id) --json")
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalReturnCode(ofLastCommandWas: 9, aid: nil)
        })
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        let changed = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { panel.selection?.exitCode == 9 }
        }, evaluatedWith: nil)
        await fulfillment(of: [changed], timeout: 5)
        XCTAssertEqual(panel.rows.count, 1)
        XCTAssertEqual(panel.selection?.key, key)
        XCTAssertTrue(panel.inspect.isEnabled)
        panel.copyQuery()
        XCTAssertEqual(query, "latterm output --session \(session.guid) --command \(id) --json")
    }

    func testOnlyValidIDsCanBeCopied() {
        let invalid = TaskTimeline.Key(sessionID: UUID().uuidString, commandID: "invalid")
        let row = TaskTimeline.Row(key: invalid, title: "private", source: "pane", background: false,
                                   canDetach: false, state: .running)
        XCTAssertNil(row.cliQuery)
        let key = TaskTimeline.Key(sessionID: UUID().uuidString, commandID: UUID().uuidString)
        let hidden = TaskTimeline.Row(key: key, title: "private", source: "pane", background: false,
                                      canDetach: false, state: .restricted)
        XCTAssertNil(hidden.cliQuery)
    }

    func testMinimumAndRegularLayoutInBothAppearances() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let first = try XCTUnwrap(fixture.terminal.currentSession())
        let second = fixture.addTab()
        let panel = TaskTimelinePanel()
        defer { panel.close() }
        run("git status --short", in: first, exit: 0)
        run("swift test --filter WorkspaceTests", in: first, exit: 1)
        run("make build", in: second, exit: 0)
        run("printf 开始构建", in: first, exit: 0)
        run("swift run preview --port 8080", in: second, exit: nil)
        panel.workspace = { [TaskSession(session: first, location: .tab), TaskSession(session: second, location: .buried)] }
        panel.present()
        XCTAssertEqual(panel.rows.count, 5)
        for (appearance, size) in [(NSAppearance.Name.aqua, NSSize(width: 780, height: 488)),
                                   (.darkAqua, panel.contentMinSize)] {
            panel.appearance = NSAppearance(named: appearance)
            panel.setContentSize(size)
            let view = try XCTUnwrap(panel.contentView)
            view.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            XCTAssertLessThanOrEqual(panel.scope.frame.maxX, panel.search.frame.minX)
            XCTAssertLessThanOrEqual(panel.summary.frame.maxX, panel.query.frame.minX)
            XCTAssertLessThanOrEqual(panel.query.frame.maxX, panel.detach.frame.minX)
            XCTAssertLessThanOrEqual(panel.detach.frame.maxX, panel.reveal.frame.minX)
            XCTAssertLessThanOrEqual(panel.reveal.frame.maxX, panel.inspect.frame.minX)
            XCTAssertGreaterThan(panel.summary.frame.width, 100)
            let firstCell = try XCTUnwrap(panel.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
            firstCell.layoutSubtreeIfNeeded()
            for child in firstCell.subviews { XCTAssertTrue(firstCell.bounds.contains(child.frame)) }
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let image = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: view.bounds.size)
            let attachment = XCTAttachment(image: image)
            attachment.name = "Task timeline \(appearance.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
