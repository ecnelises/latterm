import XCTest
@testable import iTerm2SharedARC

final class PTYSessionCommandSelectionTests: XCTestCase {
    func testCommandHistoryAndVariablePublicationRespectThePauseBoundary() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let range = VT100GridAbsCoordRangeMake(0, 0, 4, 0)
        func execute(_ text: String?, paused: Bool) {
            session.screenDidExecuteCommand(text, absRange: range, onHost: nil, inDirectory: nil, mark: nil,
                                            keyReportingFlags: [], paused: paused)
        }
        execute("  ls  ", paused: true)
        XCTAssertEqual(session.commands, ["ls"])
        XCTAssertEqual(session.genericScope.value(forVariableName: iTermVariableKeySessionLastCommand) as? String,
                       "  ls  ")
        execute("pwd", paused: false)
        XCTAssertEqual(session.commands, ["ls", "pwd"])
        XCTAssertEqual(session.genericScope.value(forVariableName: iTermVariableKeySessionLastCommand) as? String,
                       "  ls  ")

        let delivered = expectation(description: "last command updated after the side effect")
        DispatchQueue.main.async {
            XCTAssertEqual(session.genericScope.value(forVariableName: iTermVariableKeySessionLastCommand) as? String,
                           "pwd")
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 5)
        execute(nil, paused: true)
        XCTAssertEqual(session.commands, ["ls", "pwd"])
        XCTAssertNil(session.genericScope.value(forVariableName: iTermVariableKeySessionLastCommand))
    }

    func testCommandAbortPublishesOutputRangeWithoutAnExitStatus() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let mark = VT100ScreenMark()
        let delivered = expectation(description: "command abort published")
        var callReturned = false
        let token = NotificationCenter.default.addObserver(forName: .PTYCommandDidExit, object: nil, queue: nil) { note in
            guard note.object as? String == session.guid else { return }
            XCTAssertTrue(callReturned)
            XCTAssertEqual(note.userInfo?[PTYCommandDidExitUserInfoKeyCommand] as? String, "broken")
            XCTAssertEqual(note.userInfo?[PTYCommandDidExitUserInfoKeyStartLine] as? Int, 2)
            XCTAssertEqual(note.userInfo?[PTYCommandDidExitUserInfoKeyLineCount] as? Int, 3)
            XCTAssertTrue(note.userInfo?[PTYCommandDidExitUserInfoKeyDataSource] as? VT100Screen === session.screen)
            XCTAssertEqual(note.userInfo?[PTYCommandDidExitUserInfoKeyURL] as? URL, session.promptMarkURL(mark: mark))
            XCTAssertNil(note.userInfo?[PTYCommandDidExitUserInfoKeyExitCode])
            delivered.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }
        session.screenCommandDidAbort(onLine: 0, outputRange: VT100GridCoordRangeMake(0, 2, 2, 4),
                                      command: "broken", mark: mark)
        callReturned = true
        wait(for: [delivered], timeout: 5)
    }

    func testPromptSelectionTrimsCommandAndRejectsClicksInPromptOrMargin() {
        let harness = TerminalTestHarness(width: 20, height: 4)
        let selection = PTYSessionCommandSelection(screen: harness.screen)
        harness.sendPromptStart()
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText("  echo  ")
        harness.sync()

        XCTAssertTrue(selection.canSelectCurrentCommand)
        XCTAssertEqual(selection.currentCommand, "echo  ")
        XCTAssertEqual(selection.currentCommandUpToCursor, "echo  ")
        let expected = VT100GridAbsCoordRangeMake(4, 0, 8, 0)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(selection.rangeOfCurrentCommand, expected))
        XCTAssertEqual(selection.subSelectionsOfCurrentCommand.count, 1)
        var vertical: ObjCBool = true
        XCTAssertFalse(selection.shouldPlaceCursor(at: VT100GridCoordMake(1, 0), verticalOK: &vertical))
        XCTAssertTrue(selection.shouldPlaceCursor(at: VT100GridCoordMake(2, 0), verticalOK: &vertical))
        XCTAssertFalse(vertical.boolValue)
        XCTAssertFalse(selection.shouldPlaceCursor(at: VT100GridCoordMake(20, 0), verticalOK: &vertical))
    }

    func testEmptyFirstOutputLineFallsBackToCompletedOutput() {
        let harness = TerminalTestHarness(width: 20, height: 4)
        let selection = PTYSessionCommandSelection(screen: harness.screen)
        harness.appendText("old")
        harness.newline()
        let completed = VT100GridAbsCoordRangeMake(0, 0, 3, 0)
        harness.screen.performBlock(joinedThreads: { _, state, _ in
            state.lastCommandOutputRange = completed
            state.startOfRunningCommandOutput = VT100GridAbsCoordMake(0, 1)
        })
        harness.sync()
        XCTAssertTrue(selection.canSelectOutputOfLastCommand)
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(selection.rangeOfLastCommandOutput, completed))

        harness.appendText("  new ")
        harness.sync()
        XCTAssertTrue(VT100GridAbsCoordRangeEquals(selection.rangeOfLastCommandOutput,
                                                   VT100GridAbsCoordRangeMake(0, 1, 5, 1)))
    }

    func testContinuationPromptIsExcludedBeforeAndAfterExecution() {
        let harness = TerminalTestHarness(width: 20, height: 4)
        let selection = PTYSessionCommandSelection(screen: harness.screen)
        harness.sendPromptStart()
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText("a")
        harness.newline()
        harness.sendPromptStart(kind: .secondary)
        harness.appendText("> ")
        harness.sendCommandStart()
        harness.appendText("b")
        harness.sync()

        let before = selection.subSelectionsOfCurrentCommand.map { $0.absRange.coordRange }
        XCTAssertEqual(before.count, 2)
        XCTAssertEqual(before.last?.start.x, 2)
        XCTAssertEqual(before.last?.start.y, 1)
        selection.executedCommandRange = selection.rangeOfCurrentCommand
        harness.sendCommandEnd()
        harness.sync()

        let after = selection.subSelectionsOfCurrentCommand.map { $0.absRange.coordRange }
        XCTAssertEqual(before.count, after.count)
        for (live, executed) in zip(before, after) {
            XCTAssertTrue(VT100GridAbsCoordRangeEquals(live, executed))
        }
    }

    func testExecutedCommandFallsOutOfSelectionWhenScrollbackOverflows() {
        let harness = TerminalTestHarness(width: 20, height: 2)
        let selection = PTYSessionCommandSelection(screen: harness.screen)
        XCTAssertFalse(selection.canSelectCurrentCommand)
        harness.appendText("run")
        selection.executedCommandRange = VT100GridAbsCoordRangeMake(0, 0, 3, 0)
        XCTAssertTrue(selection.canSelectCurrentCommand)
        harness.screen.performBlock(joinedThreads: { _, state, _ in
            state.cumulativeScrollbackOverflow = 1
        })
        harness.sync()
        XCTAssertGreaterThan(harness.screen.totalScrollbackOverflow(), 0)
        XCTAssertFalse(selection.canSelectCurrentCommand)
        XCTAssertTrue(selection.subSelectionsOfCurrentCommand.isEmpty)
    }
}
