import XCTest
@testable import iTerm2SharedARC

@MainActor
final class PTYSessionCommandOutputTests: XCTestCase {
    private func command(_ name: String, lines: [String], code: Int32?, in harness: TerminalTestHarness) {
        harness.sendPromptStart()
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText(name)
        harness.newline()
        harness.sendCommandEnd()
        for line in lines {
            harness.appendText(line)
            harness.newline()
        }
        harness.sendReturnCode(code)
        harness.sync()
    }

    func testNavigatesCompletedCommandsWithoutIncludingPromptsOrChangingScreen() throws {
        let harness = TerminalTestHarness(width: 30, height: 6)
        command("compile", lines: ["error: missing file", "    detail"], code: 2, in: harness)
        command("run", lines: ["ok"], code: 0, in: harness)
        harness.sendPromptStart()
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText("unfinished")
        harness.sync()
        let screen = harness.screen
        let cursor = VT100GridCoordMake(screen.cursorX(), screen.cursorY())
        let history = PTYSessionCommandOutput(screen: screen)
        let last = try XCTUnwrap(history.latest())
        XCTAssertEqual(last.command, "run")
        XCTAssertEqual(last.exitCode, 0)
        XCTAssertEqual(last.text, "ok")
        XCTAssertFalse(last.isFallback)
        XCTAssertFalse(last.truncated)
        XCTAssertFalse(history.hasNewer)
        XCTAssertNil(history.newer())
        XCTAssertTrue(history.hasOlder)
        let older = try XCTUnwrap(history.older())
        XCTAssertEqual(older.command, "compile")
        XCTAssertEqual(older.exitCode, 2)
        XCTAssertEqual(older.text, "error: missing file\n    detail")
        XCTAssertFalse(history.hasOlder)
        XCTAssertNil(history.older())
        XCTAssertTrue(history.hasNewer)
        XCTAssertEqual(history.newer()?.text, "ok")
        XCTAssertEqual(screen.cursorX(), cursor.x)
        XCTAssertEqual(screen.cursorY(), cursor.y)
        XCTAssertEqual(PTYSessionCommandSelection(screen: screen).currentCommand, "unfinished")
    }

    func testLatestFailureSkipsSucceededAndUnreportedCommands() throws {
        let harness = TerminalTestHarness(width: 48, height: 16)
        let history = PTYSessionCommandOutput(screen: harness.screen)
        command("initial", lines: ["ok"], code: 0, in: harness)
        XCTAssertNil(history.latestFailure())
        command("earlier", lines: ["one"], code: 1, in: harness)
        command("failed", lines: ["two"], code: 2, in: harness)
        command("unknown", lines: ["no status"], code: nil, in: harness)
        command("final", lines: ["ok"], code: 0, in: harness)
        harness.sendPromptStart()
        harness.sync()
        XCTAssertEqual(history.latest()?.command, "final")
        let failure = try XCTUnwrap(history.latestFailure())
        XCTAssertEqual(failure.command, "failed")
        XCTAssertEqual(failure.text, "two")
        XCTAssertEqual(failure.exitCode, 2)
        XCTAssertEqual(history.older()?.command, "earlier")
    }

    func testReturnCodeBeforeNextPromptAndRunningSuccessor() throws {
        let harness = TerminalTestHarness()
        command("finished", lines: ["last result"], code: 3, in: harness)
        let history = PTYSessionCommandOutput(screen: harness.screen)
        XCTAssertEqual(history.latest()?.exitCode, 3)
        harness.sendPromptStart()
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText("still running")
        harness.newline()
        harness.sendCommandEnd()
        harness.appendText("newer partial output")
        harness.sync()
        XCTAssertEqual(history.latest()?.text, "last result")
        XCTAssertFalse(history.hasNewer)
        harness.newline()
        harness.sendReturnCode(0)
        harness.sync()
        XCTAssertEqual(history.newer()?.text, "newer partial output")
    }

    func testPreservesHardBreaksAndJoinsSoftWraps() throws {
        let harness = TerminalTestHarness(width: 12, height: 8)
        command("build", lines: ["a/long/path/to/file.swift:12:3", "", "    abc"], code: 0, in: harness)
        harness.sendPromptStart()
        harness.sync()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        XCTAssertEqual(history.latest()?.text, "a/long/path/to/file.swift:12:3\n\n    abc")
    }

    func testInlinePromptPreservesPartialLastLineButExcludesPromptAndInput() throws {
        let harness = TerminalTestHarness()
        harness.sendPromptStart()
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText("printf foo")
        harness.newline()
        harness.sendCommandEnd()
        harness.appendText("foo")
        harness.sendReturnCode(1)
        harness.sendPromptStart(freshLine: false)
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText("unfinished")
        harness.sync()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        XCTAssertEqual(history.latest()?.text, "foo")
        XCTAssertEqual(history.latestFailure()?.text, "foo")
    }

    func testOuterFailureIncludesNestedOutputWithoutOfferingLocalFileHints() throws {
        let harness = TerminalTestHarness()
        harness.sendPromptStart(aid: "outer")
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText("ssh host")
        harness.newline()
        harness.sendCommandEnd()
        harness.sendPromptStart(aid: "inner")
        harness.appendText("remote$ ")
        harness.sendCommandStart()
        harness.appendText("compile")
        harness.newline()
        harness.sendCommandEnd()
        harness.appendText("file.swift:3: error: failed")
        harness.newline()
        harness.sendReturnCode(255, aid: "outer")
        harness.sendPromptStart()
        harness.sync()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let outer = try XCTUnwrap(history.latestFailure())
        XCTAssertEqual(outer.command, "ssh host")
        XCTAssertTrue(outer.text.contains("file.swift:3"))
        XCTAssertTrue(outer.isRemote)
        XCTAssertEqual(history.newer()?.isRemote, true)
    }

    func testRemoteHostBetweenLocalReportsDisablesLocalHintsInFallbackAndMarkedOutput() throws {
        let local = Host.fullyQualifiedDomainName()
        for marked in [false, true] {
            let harness = TerminalTestHarness()
            harness.sendRemoteHost(user: "test", host: local)
            if marked {
                harness.sendPromptStart()
                harness.appendText("$ ")
                harness.sendCommandStart()
                harness.appendText("ssh host")
                harness.newline()
                harness.sendCommandEnd()
            }
            harness.newline()
            harness.sendRemoteHost(user: "test", host: "remote.example.invalid")
            harness.appendText("/project/file.swift:3")
            harness.newline()
            harness.sendRemoteHost(user: "test", host: local)
            harness.appendText("disconnected")
            harness.newline()
            if marked {
                harness.sendReturnCode(255)
                harness.sendPromptStart()
            }
            harness.sync()
            XCTAssertEqual(harness.screen.lastRemoteHost()?.isRemoteHost, false)
            let history = PTYSessionCommandOutput(screen: harness.screen)
            let output = try XCTUnwrap(history.latest())
            XCTAssertEqual(output.isFallback, !marked)
            XCTAssertTrue(output.isRemote)
        }
    }

    func testEmptyOutputIsNotReplacedWithScrollbackOrAnotherCommand() throws {
        let harness = TerminalTestHarness()
        command("before", lines: ["earlier result"], code: 0, in: harness)
        command("true", lines: [], code: nil, in: harness)
        harness.sendPromptStart()
        harness.sync()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let empty = try XCTUnwrap(history.latest())
        XCTAssertEqual(empty.command, "true")
        XCTAssertEqual(empty.text, "")
        XCTAssertFalse(empty.isFallback)
        XCTAssertNil(empty.exitCode)
        XCTAssertEqual(history.older()?.text, "earlier result")
    }

    func testEvictedMarkCannotResolveToAnUnrelatedCommandAtTheSameRow() throws {
        let harness = TerminalTestHarness(width: 20, height: 4)
        command("first", lines: ["original"], code: 0, in: harness)
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let original = try XCTUnwrap(history.latest())
        for _ in 0..<8 { harness.newline() }
        harness.screen.performBlock(joinedThreads: { _, state, _ in
            state.clearScrollbackBuffer()
        })
        command("second", lines: ["new"], code: 1, in: harness)
        XCTAssertFalse(history.hasOlder)
        XCTAssertFalse(history.hasNewer)
        XCTAssertNil(history.newer())
        XCTAssertEqual(history.latest()?.text, "new")
        XCTAssertEqual(original.text, "original")
    }

    func testCappedOutputKeepsTheEndAndOnlyWholeUTF8Scalars() throws {
        let harness = TerminalTestHarness()
        command("compile", lines: ["line 1", "line 2", "x界尾"], code: 0, in: harness)
        harness.sendPromptStart()
        harness.sync()
        let rows = try XCTUnwrap(PTYSessionCommandOutput(screen: harness.screen, rowLimit: 2).latest())
        XCTAssertEqual(rows.text, "line 2\nx界尾")
        XCTAssertTrue(rows.truncated)
        let bytes = try XCTUnwrap(PTYSessionCommandOutput(screen: harness.screen, byteLimit: 5).latest())
        XCTAssertEqual(bytes.text, "尾")
        XCTAssertTrue(bytes.truncated)
    }

    func testRemoteLocationComesFromTheCommandLine() throws {
        let harness = TerminalTestHarness()
        harness.sendRemoteHost(user: "test", host: "remote.example.invalid")
        harness.sendCurrentDirectory(path: "/project/remote")
        command("compile", lines: ["file.swift:4"], code: 1, in: harness)
        harness.sendRemoteHost(user: "test", host: Host.fullyQualifiedDomainName())
        harness.appendText("disconnected")
        harness.newline()
        harness.sendPromptStart()
        harness.sendCurrentDirectory(path: "/other")
        harness.sync()
        let output = try XCTUnwrap(PTYSessionCommandOutput(screen: harness.screen).latest())
        XCTAssertEqual(output.directory, "/project/remote")
        XCTAssertTrue(output.isRemote)
        let tail = try XCTUnwrap(PTYSessionCommandOutput(screen: harness.screen, rowLimit: 1).latest())
        XCTAssertEqual(tail.text, "disconnected")
        XCTAssertTrue(tail.isRemote)
    }

    func testUnmarkedScrollbackIsExplicitAndReportsLostLines() throws {
        let harness = TerminalTestHarness(width: 12, height: 3)
        harness.appendText("plain text")
        harness.screen.performBlock(joinedThreads: { _, state, _ in
            state.cumulativeScrollbackOverflow = 5
        })
        harness.sync()
        let history = PTYSessionCommandOutput(screen: harness.screen)
        let fallback = try XCTUnwrap(history.latest())
        XCTAssertEqual(fallback.text, "plain text")
        XCTAssertTrue(fallback.truncated)
        XCTAssertTrue(fallback.isFallback)
        XCTAssertNil(fallback.command)
        XCTAssertNil(fallback.exitCode)
        XCTAssertNil(fallback.directory)
        XCTAssertFalse(history.hasOlder)
        XCTAssertFalse(history.hasNewer)
    }
}
