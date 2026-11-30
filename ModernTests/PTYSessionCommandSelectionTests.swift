import XCTest
@testable import iTerm2SharedARC

final class PTYSessionCommandSelectionTests: XCTestCase {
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
