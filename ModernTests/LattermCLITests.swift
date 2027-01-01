import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class LattermCLITests: XCTestCase {
    private struct Response {
        let code: Int32
        let output: String
        let diagnostics: String

        func json() throws -> [String: Any] {
            let text = output.isEmpty ? diagnostics : output
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }
    }

    /// Invoke the actual helper embedded in this test host. The tool resolves
    /// its own enclosing bundle, never another installed copy of Latterm.
    private func runCLI(_ arguments: [String], caller: String? = nil) async throws -> Response {
        let task = Process()
        task.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/latterm")
        task.arguments = arguments
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".profraw")
        defer { try? FileManager.default.removeItem(at: profile) }
        var environment = ["PATH": "/usr/bin:/bin", "LLVM_PROFILE_FILE": profile.path]
        environment["ITERM_SESSION_ID"] = caller
        task.environment = environment
        let output = Pipe()
        let diagnostics = Pipe()
        task.standardOutput = output
        task.standardError = diagnostics
        let stopped = expectation(description: "CLI finished")
        task.terminationHandler = { _ in stopped.fulfill() }
        try task.run()
        await fulfillment(of: [stopped], timeout: 20)
        guard !task.isRunning else {
            task.terminate()
            throw LattermQuery.Failure.timeout
        }
        return Response(code: task.terminationStatus,
                        output: String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
                        diagnostics: String(decoding: diagnostics.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    }

    func testUsageAndInvalidOptionsDoNotNeedARunningTerminal() async throws {
        let help = try await runCLI(["--help"])
        XCTAssertEqual(help.code, 0)
        XCTAssertTrue(help.output.contains("latterm screen"))
        XCTAssertTrue(help.output.contains("latterm wait"))
        XCTAssertTrue(help.output.contains("latterm watch"))
        XCTAssertTrue(help.output.contains("latterm timeline"))
        for args in [["screen"], ["screen", "--all"], ["screen", "--errors"], ["screen", "--context", "0"],
                     ["screen", "--command", UUID().uuidString], ["screen", "--include-command"], ["output"], ["output", "--errors", "--warnings"], ["output", "--context", "21"],
                     ["output", "--session", "0"], ["output", "--session", "3", "--command", "invalid"],
                     ["output", "--session", "1", "--command", UUID().uuidString, "--last-failed"],
                     ["sessions", "--include-command"], ["wait", "--timeout", "nan"], ["watch"],
                     ["watch", "--command", UUID().uuidString], ["watch", "--include-command"],
                     ["watch", "--session", "1", "--all"], ["watch", "--all", "--since", "invalid"],
                     ["timeline", "--limit", "0"], ["timeline", "--limit", "129"], ["watch", "--limit", "2"],
                     ["timeline", "--command", UUID().uuidString], ["timeline", "--timeout", "1"],
                     ["output", "--all"], ["sessions", "--since", UUID().uuidString],
                     ["watch", "--timeout", "-1"], ["watch", "--timeout", "86401"],
                     ["wait", "--session", "1", "--timeout", "0"], ["wait", "--timeout", "86401"]] {
            let response = try await runCLI(args + ["--json"])
            XCTAssertEqual(response.code, 2, "\(args) \(response.diagnostics)")
            XCTAssertTrue(response.output.isEmpty)
            XCTAssertEqual(try response.json()["error"] as? String, args.count == 1 ? "missingSession" : "invalidRequest")
        }
    }

    private func begin(_ command: String, output: [String], screen: VT100Screen) {
        screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminalPromptDidStart(false, kind: .initial, freshLine: true, aid: nil)
            state.appendString(atCursor: "$ ")
            state.terminalCommandDidStart()
            state.appendString(atCursor: command)
            state.appendCarriageReturnLineFeed()
            state.terminalCommandDidEnd()
            for line in output {
                state.appendString(atCursor: line)
                state.appendCarriageReturnLineFeed()
            }
        })
        screen.performBlock(joinedThreads: { _, _, _ in })
    }

    private func finish(_ code: Int, screen: VT100Screen) {
        screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalReturnCode(ofLastCommandWas: NSNumber(value: code), aid: nil)
        })
        screen.performBlock(joinedThreads: { _, _, _ in })
    }

    func testBundledCLIReportsAutomationRequirementWithoutPrompting() async throws {
        let response = try await runCLI(["sessions", "--json"])
        let json = try response.json()
        XCTAssertEqual(json["formatVersion"] as? Int, 1)
        if response.code == 4 {
            let reason = try XCTUnwrap(json["error"] as? String)
            XCTAssertTrue(["automationRequired", "automationDenied"].contains(reason), response.diagnostics)
            XCTAssertTrue(response.output.isEmpty)
        } else {
            XCTAssertEqual(response.code, 0, response.diagnostics)
            XCTAssertNotNil(json["sessions"] as? [[String: Any]])
        }
    }

    // Exercise the same Apple event, SDEF handler and encoded reply in-process,
    // regardless of whether the user has authorized this unsigned test CLI.
    private func send(_ query: LattermQuery) async throws -> LattermQuery.Reply {
        try await Task.detached { try query.send(to: getpid(), timeout: 5) }.value
    }

    func testAppleEventQueriesAreBoundToOnePaneAndCompletedCommand() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let other = fixture.addTab()
        let caller = "w7t3p2:" + session.guid
        begin("private build", output: ["excluded", "before", "file.swift:7:2: error: 失败", "after", "extra"],
              screen: session.screen)
        finish(7, screen: session.screen)
        let failedID = try XCTUnwrap(PTYSessionCommandOutput(session: session).markedOutput()?.commandID)
        begin("ok", output: ["success"], screen: session.screen)
        finish(0, screen: session.screen)
        let list = try LattermQuery(operation: .sessions).send(to: getpid(), timeout: 5)
        let sessions = try XCTUnwrap(list.sessions)
        let item = try XCTUnwrap(sessions.first { $0.sessionID == session.guid })
        XCTAssertEqual(item.pane, String(session.sessionId.prefix(while: { $0 != ":" })))
        XCTAssertEqual(item.state, .completed)
        XCTAssertEqual(item.exitCode, 0)
        let failure = try await send(.init(operation: .output, session: caller, lastFailed: true,
                                           filter: .errors, context: 1, json: true))
        let text = try XCTUnwrap(failure.output)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(json["sessionID"] as? String, session.guid)
        XCTAssertEqual(json["commandID"] as? String, failedID)
        XCTAssertNil(json["command"])
        XCTAssertEqual(json["exitCode"] as? Int, 7)
        let lines = try XCTUnwrap(json["lines"] as? [[String: Any]])
        XCTAssertEqual(lines.compactMap { $0["text"] as? String }, ["before", "file.swift:7:2: error: 失败", "after"])
        let exact = try await send(.init(operation: .output, session: String(item.index), commandID: failedID,
                                         includeCommand: true))
        XCTAssertTrue(try XCTUnwrap(exact.output).contains("private build"))
        XCTAssertFalse(try XCTUnwrap(exact.output).contains("success"))
        do {
            _ = try await send(.init(operation: .output, session: other.guid, commandID: failedID))
            XCTFail("A command from another session was accepted")
        } catch {
            XCTAssertEqual(error as? LattermQuery.Failure, .commandNotFound)
        }
        do {
            _ = try await send(.init(operation: .output, session: other.guid))
            XCTFail("Unmarked scrollback was returned")
        } catch {
            XCTAssertEqual(error as? LattermQuery.Failure, .noCommandMarks)
        }
        let completed = try await send(.init(operation: .status, session: session.guid, commandID: failedID))
        XCTAssertEqual(completed.status?.exitCode, 7)
        begin("in progress", output: ["not ready"], screen: session.screen)
        let previous = try await send(.init(operation: .output, session: caller))
        XCTAssertTrue(try XCTUnwrap(previous.output).contains("success"))
        XCTAssertFalse(try XCTUnwrap(previous.output).contains("not ready"))
    }

    func testLiveJournalPreservesFastCommandsAndUnreportedExitCodes() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let journal = TaskEventJournal.shared
        let before = journal.cursor
        begin("failed", output: [], screen: session.screen)
        finish(7, screen: session.screen)
        begin("unknown", output: [], screen: session.screen)
        begin("quick", output: [], screen: session.screen)
        finish(0, screen: session.screen)
        let entries = journal.page(after: before, limit: 32) { $0.sessionID == session.guid }.entries
        XCTAssertEqual(entries.map(\.state), [.idle, .running, .completed, .idle, .running, .completed,
                                             .idle, .running, .completed])
        XCTAssertTrue(entries.filter { $0.state == .idle }.allSatisfy(\.atShellPrompt))
        let started = entries.filter { $0.state == .running }
        let finished = entries.filter { $0.state == .completed }
        XCTAssertEqual(Set(started.compactMap(\.commandID)).count, 3)
        XCTAssertEqual(started.compactMap(\.commandID), finished.compactMap(\.commandID))
        XCTAssertEqual(finished.map(\.exitCode), [7, nil, 0])
        XCTAssertTrue(finished.allSatisfy { ($0.duration ?? -1) >= 0 })
    }

    func testAppleEventTimelineCanResumeBetweenTwoFastCommands() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let second = fixture.addTab()
        let initial = try await send(.init(operation: .events, session: session.guid))
        let cursor = try XCTUnwrap(initial.cursor)
        begin("private first", output: ["private log"], screen: session.screen)
        finish(1, screen: session.screen)
        begin("private other", output: ["private log"], screen: second.screen)
        finish(2, screen: second.screen)
        begin("private third", output: ["private log"], screen: session.screen)
        finish(0, screen: session.screen)
        let first = try await send(.init(operation: .events, session: session.guid, cursor: cursor, limit: 3))
        XCTAssertEqual(first.events?.map(\.event), [.waitingForInput, .running, .failed])
        XCTAssertEqual(first.hasMore, true)
        XCTAssertEqual(first.gap, false)
        let next = try await send(.init(operation: .events, session: session.guid, cursor: first.cursor))
        XCTAssertEqual(next.events?.map(\.event), [.waitingForInput, .running, .succeeded])
        XCTAssertEqual(next.hasMore, false)
        let all = try await send(.init(operation: .events, cursor: cursor, limit: 20))
        let history = try XCTUnwrap(all.events).filter { [session.guid, second.guid].contains($0.status.sessionID) }
        XCTAssertEqual(history.compactMap { $0.status.exitCode }, [1, 2, 0])
        XCTAssertTrue(history.allSatisfy { $0.timestampMs != nil })
        XCTAssertEqual(Set(history.compactMap(\.cursor)).count, 9)
        XCTAssertFalse(try LattermQuery.jsonString(all).contains("private"))
        let last = try XCTUnwrap(history.last)
        let empty = try await send(.init(operation: .events, session: session.guid, cursor: last.cursor))
        XCTAssertTrue(empty.events?.isEmpty == true)
        let stale = try await send(.init(operation: .events, session: session.guid, cursor: UUID().uuidString))
        XCTAssertEqual(stale.gap, true)
        XCTAssertEqual(stale.events?.map(\.event), [.gap, .succeeded])
        XCTAssertEqual(stale.events?.last?.cursor, stale.cursor)
    }

    private func snapshot(_ harness: TerminalTestHarness) throws -> LattermQuery.Screen {
        let pane = LattermQueryService.Pane(id: UUID().uuidString,
                                            history: PTYSessionCommandOutput(screen: harness.screen),
                                            screen: harness.screen)
        guard case .immediate(let reply) = try LattermQueryService.prepare(
            .init(operation: .screen, session: "1"), panes: [pane]) else {
            throw LattermQuery.Failure.transportError
        }
        return try XCTUnwrap(reply.screen)
    }

    func testOfflineScreenDiffTracksPhysicalRowsAndLayout() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID().uuidString
        func write(_ name: String, _ lines: [String], session: String? = nil, rows: Int? = nil,
                   alternate: Bool = false) throws -> String {
            let url = folder.appendingPathComponent(name)
            let screen = LattermQuery.Screen(formatVersion: 1, sessionID: session ?? id,
                                              columns: 24, rows: rows ?? lines.count,
                                              cursor: .init(column: 2, row: 1),
                                              alternateScreen: alternate, lines: lines)
            try JSONEncoder().encode(screen).write(to: url)
            return url.path
        }
        let old = try write("old", ["👩‍💻", "50%", ""])
        let new = try write("new", ["👩‍💻", "80%"], alternate: true)
        let plain = try await runCLI(["screen-diff", old, new])
        XCTAssertEqual(plain.code, 0, plain.diagnostics)
        XCTAssertEqual(plain.output, "@@ main 24x3 cursor 2,1 -> alternate 24x2 cursor 2,1 @@\n- 2 | 50%\n+ 2 | 80%\n- 3 | \n")
        let response = try await runCLI(["screen-diff", old, new, "--json"])
        let body = try response.json()
        XCTAssertEqual(body["sessionID"] as? String, id)
        let changes = try XCTUnwrap(body["changes"] as? [[String: Any]])
        XCTAssertEqual(changes.compactMap { $0["row"] as? Int }, [2, 3])
        XCTAssertEqual(changes.last?["before"] as? String, "")
        XCTAssertNil(changes.last?["after"])
        let same = try await runCLI(["screen-diff", old, old])
        XCTAssertEqual(same.code, 0)
        XCTAssertTrue(same.output.isEmpty)
        for invalid in [try write("other", ["x"], session: UUID().uuidString),
                        try write("shape", ["x"], rows: 2), try write("control", ["\u{1b}[2J"])] {
            let rejected = try await runCLI(["screen-diff", old, invalid, "--json"])
            XCTAssertEqual(rejected.code, 2)
            XCTAssertTrue(rejected.output.isEmpty)
            XCTAssertEqual(try rejected.json()["error"] as? String, "invalidSnapshot")
        }
    }

    func testScreenRetainsPhysicalRowsAndOverwritesWithoutHistory() throws {
        let harness = TerminalTestHarness(width: 12, height: 3)
        harness.feedEscapeSequence(Array("old\r\n  one\r\n\r\n10%\r80%".utf8))
        let value = try snapshot(harness)
        XCTAssertEqual(value.columns, 12)
        XCTAssertEqual(value.rows, 3)
        XCTAssertEqual(value.cursor.column, 4)
        XCTAssertEqual(value.cursor.row, 3)
        XCTAssertEqual(value.lines, ["  one", "", "80%"])
        XCTAssertEqual(value.plainText, "  one\n\n80%\n")
        XCTAssertFalse(value.alternateScreen)
        harness.feedEscapeSequence(Array("\u{1b}[2J\u{1b}[H123456789012A".utf8))
        XCTAssertEqual(try snapshot(harness).lines, ["123456789012", "A", ""])
        XCTAssertEqual(value.lines.last, "80%")
    }

    func testScreenAlternateGridAndConcealedCells() throws {
        let harness = TerminalTestHarness(width: 24, height: 3)
        harness.feedEscapeSequence(Array("main\u{1b}[?1049h\u{1b}[H\u{1b}[2J".utf8))
        harness.feedEscapeSequence(Array("文e\u{301} \u{1b}[8msecret\u{1b}[0m!\r\nA\tB".utf8))
        let value = try snapshot(harness)
        XCTAssertTrue(value.alternateScreen)
        XCTAssertEqual(value.lines, ["文e\u{301}       !", "A       B", ""])
        XCTAssertFalse(try LattermQuery.jsonString(value).contains("secret"))
        harness.feedEscapeSequence(Array("\u{1b}[?1049l".utf8))
        XCTAssertEqual(try snapshot(harness).lines, ["main", "", ""])
    }

    func testScreenRowMasksHiddenWideCharactersAndPlaceholders() {
        var cells = Array(repeating: screen_char_t(), count: 8)
        cells[0].code = 65
        cells[1].code = 0x6587
        cells[1].invisible = 1
        ScreenCharSetDWC_RIGHT(&cells[2])
        cells[3].image = 1
        cells[3].code = 80
        cells[4].virtualPlaceholder = 1
        cells[4].code = 81
        cells[5].code = 27
        cells[6].code = 66
        let width = Int32(cells.count)
        let capacity = width * kMaxParts
        var units = [UInt16](repeating: 0, count: Int(capacity))
        XCTAssertEqual(ScreenCharCopyVisibleRow(cells, width, &units, capacity - 1), -1)
        let count = ScreenCharCopyVisibleRow(cells, width, &units, capacity)
        XCTAssertEqual(count, 7)
        XCTAssertEqual(String(decoding: units.prefix(7), as: UTF16.self), "A     B")
    }

    func testScreenRefusesOversizedGrids() {
        let harness = TerminalTestHarness(width: 513, height: 256)
        XCTAssertThrowsError(try snapshot(harness)) {
            XCTAssertEqual($0 as? LattermQuery.Failure, .screenTooLarge)
        }
    }

    func testScreenAppleEventAndBundledHelper() async throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.appendString(atCursor: "screen sample")
        })
        session.screen.performBlock(joinedThreads: { _, _, _ in })
        let other = fixture.addTab()
        let reply = try await send(.init(operation: .screen, session: session.guid, json: true))
        let grid = try XCTUnwrap(reply.screen)
        XCTAssertEqual(grid.sessionID, session.guid)
        XCTAssertEqual(grid.lines.first, "screen sample")
        XCTAssertEqual(grid.lines.count, grid.rows)
        let encoded = try LattermQuery.jsonString(grid)
        let decodedGrid = try JSONDecoder().decode(LattermQuery.Screen.self, from: Data(encoded.utf8))
        XCTAssertEqual(decodedGrid.plainText, grid.plainText)
        let second = try await send(.init(operation: .screen, session: other.guid))
        XCTAssertFalse(try XCTUnwrap(second.screen).plainText.contains("screen sample"))
        let result = try await runCLI(["screen", "--json"], caller: session.guid)
        if result.code == 4 {
            let reason = try XCTUnwrap(result.json()["error"] as? String)
            XCTAssertTrue(["automationRequired", "automationDenied"].contains(reason), result.diagnostics)
            return
        }
        XCTAssertEqual(result.code, 0, result.diagnostics)
        let decoded = try JSONDecoder().decode(LattermQuery.Screen.self, from: Data(result.output.utf8))
        XCTAssertEqual(decoded.lines, grid.lines)
        let plain = try await runCLI(["screen", "--session", session.guid])
        XCTAssertEqual(plain.code, 0, plain.diagnostics)
        XCTAssertEqual(plain.output, grid.plainText)
    }

    func testServiceRefusesInvalidRequestsAndRestrictedSessions() throws {
        let screen = TerminalTestHarness()
        let id = UUID().uuidString
        let history = PTYSessionCommandOutput(screen: screen.screen)
        begin("build", output: ["private"], screen: screen.screen)
        finish(0, screen: screen.screen)
        var pane = LattermQueryService.Pane(id: id, history: history)
        func rejects(_ query: LattermQuery, _ failure: LattermQuery.Failure) {
            XCTAssertThrowsError(try LattermQueryService.prepare(query, panes: [pane])) { error in
                XCTAssertEqual(error as? LattermQuery.Failure, failure)
            }
        }
        rejects(.init(formatVersion: 2, operation: .sessions), .incompatibleVersion)
        rejects(.init(operation: .sessions, session: id), .invalidRequest)
        rejects(.init(operation: .status, session: id, includeCommand: true), .invalidRequest)
        rejects(.init(operation: .status, session: id, changesSince: "bad cursor"), .invalidRequest)
        rejects(.init(operation: .status, session: id, commandID: id, changesSince: id), .invalidRequest)
        rejects(.init(operation: .output, session: id, changesSince: id), .invalidRequest)
        rejects(.init(operation: .output, session: id, context: 21), .invalidRequest)
        rejects(.init(operation: .output, session: id, lastFailed: true), .noFailedCommand)
        rejects(.init(operation: .output, session: "w0t1p0:" + UUID().uuidString), .sessionNotFound)
        rejects(.init(operation: .output, session: "wrong:" + id), .sessionNotFound)
        rejects(.init(operation: .screen, session: id, commandID: id), .invalidRequest)
        rejects(.init(operation: .screen, session: id, includeCommand: true), .invalidRequest)
        pane.screen = screen.screen
        pane.exited = true
        rejects(.init(operation: .screen, session: id), .sessionExited)
        rejects(.init(operation: .output, session: id), .sessionExited)
        pane.exited = false
        pane.restricted = true
        rejects(.init(operation: .screen, session: id), .restricted)
        rejects(.init(operation: .output, session: id), .restricted)
        rejects(.init(operation: .status, session: id), .restricted)
        guard case .immediate(let list) = try LattermQueryService.prepare(.init(operation: .sessions), panes: [pane]) else {
            return XCTFail("Listing sessions must not capture output")
        }
        let info = try XCTUnwrap(list.sessions?.first)
        XCTAssertEqual(info.state, .restricted)
        XCTAssertNil(info.commandID)
        XCTAssertNil(info.exitCode)
        XCTAssertNil(list.output)
    }

    func testWatchRecoversFastCommandsAndOnlySignalsObservedShellInput() throws {
        let harness = TerminalTestHarness()
        let pane = LattermQueryService.Pane(id: UUID().uuidString,
                                           history: PTYSessionCommandOutput(screen: harness.screen))
        var watch = LattermQuery.Watch()
        func sample() throws -> [LattermQuery.Event.Kind] {
            harness.sync()
            let query = LattermQuery(operation: .status, session: pane.id,
                                     changesSince: watch.last.map { $0.commandID ?? "" })
            guard case .immediate(let reply) = try LattermQueryService.prepare(query, panes: [pane]) else {
                XCTFail("Observing a task must not capture output")
                return []
            }
            XCTAssertNil(reply.output)
            let events = try watch.events(for: reply)
            for event in events {
                let line = try LattermQuery.jsonString(event)
                XCTAssertFalse(line.contains("private"))
                XCTAssertFalse(line.contains("\n"))
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
                XCTAssertEqual(json["formatVersion"] as? Int, 1)
                XCTAssertEqual(json["event"] as? String, event.event.rawValue)
                XCTAssertEqual((json["status"] as? [String: Any])?["sessionID"] as? String, pane.id)
            }
            return events.map(\.event)
        }
        XCTAssertEqual(try sample(), [.unavailable])
        harness.sendPromptStart()
        harness.appendText("$ ")
        harness.sendCommandStart()
        harness.appendText("private argument")
        XCTAssertEqual(try sample(), [.waitingForInput])
        XCTAssertEqual(try sample(), [])
        harness.newline()
        harness.sendCommandEnd()
        harness.appendText("private output")
        harness.newline()
        XCTAssertEqual(try sample(), [.running])
        XCTAssertEqual(try sample(), [])
        harness.sendReturnCode(7)
        begin("quick", output: [], screen: harness.screen)
        finish(0, screen: harness.screen)
        begin("another", output: [], screen: harness.screen)
        harness.sendReturnCode(nil)
        harness.sendPromptStart()
        harness.appendText("$ ")
        harness.sendCommandStart()
        XCTAssertEqual(try sample(), [.failed, .succeeded, .completed, .waitingForInput])
        XCTAssertEqual(try sample(), [])
        XCTAssertTrue(pane.history.recentStatuses(since: "", limit: 2).gap)
        let stale = LattermQuery(operation: .status, session: pane.id, changesSince: UUID().uuidString)
        guard case .immediate(let reply) = try LattermQueryService.prepare(stale, panes: [pane]) else {
            return XCTFail("A stale cursor should report a gap")
        }
        XCTAssertTrue(reply.gap == true)
        XCTAssertNil(reply.updates)
        XCTAssertEqual(try watch.events(for: reply).map(\.event), [.gap, .completed, .waitingForInput])
    }

    func testWatchPinsSessionAndStopsAfterClosureWithoutReadingAReplacement() async throws {
        let id = UUID().uuidString
        let mark = UUID().uuidString
        let cursor = UUID().uuidString
        let query = LattermQuery(operation: .events, session: "3")
        var requests = [LattermQuery]()
        var events = [LattermQuery.Event]()
        try await query.watch(timeout: 10, send: { request, _ in
            requests.append(request)
            guard requests.count == 1 else { throw LattermQuery.Failure.sessionNotFound }
            let status = LattermQuery.Session(index: 3, sessionID: id, state: .running, commandID: mark)
            return .init(status: status, events: [.init(event: .running, status: status)], cursor: cursor)
        }, emit: { events.append($0) })
        XCTAssertEqual(requests.map(\.session), ["3", id])
        XCTAssertEqual(requests.map(\.cursor), [nil, cursor])
        XCTAssertEqual(requests.map(\.holdMilliseconds), [nil, LattermQuery.heartbeatMilliseconds])
        XCTAssertEqual(events.map(\.event), [.running, .exited])
        XCTAssertEqual(events.last?.status.sessionID, id)
        XCTAssertNil(events.last?.status.commandID)
    }

    func testWatchRejectsForeignEventsAndIgnoresReordering() throws {
        let id = UUID().uuidString
        var watch = LattermQuery.Watch()
        let first = LattermQuery.Session(index: 1, sessionID: id, state: .idle)
        let moved = LattermQuery.Session(index: 2, sessionID: id, state: .idle)
        let other = LattermQuery.Session(index: 1, sessionID: UUID().uuidString, state: .idle)
        XCTAssertEqual(try watch.events(for: .init(status: first)).map(\.event), [.idle])
        XCTAssertTrue(try watch.events(for: .init(status: moved)).isEmpty)
        XCTAssertThrowsError(try watch.events(for: .init(status: other)))
        XCTAssertThrowsError(try watch.events(for: .init(status: moved, updates: [other])))
    }

    func testWatchCancellationPreventsFurtherRequests() async throws {
        let id = UUID().uuidString
        let query = LattermQuery(operation: .events, session: id)
        let task = Task {
            try await query.watch(timeout: 10, send: { _, _ in
                let status = LattermQuery.Session(index: 1, sessionID: id, state: .idle)
                return .init(status: status, events: [.init(event: .idle, status: status)], cursor: UUID().uuidString)
            }, emit: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }
        do {
            try await task.value
            XCTFail("Cancellation should stop the watcher")
        } catch is CancellationError {}
    }

    func testWaitRejectsAReplacementCommandOrSession() async throws {
        let id = UUID().uuidString
        let commandID = UUID().uuidString
        let query = LattermQuery(operation: .status, session: id, commandID: commandID)
        for replacePane in [true, false] {
            let session = LattermQuery.Session(index: 1, sessionID: replacePane ? UUID().uuidString : id,
                                               state: .completed, commandID: replacePane ? commandID : UUID().uuidString)
            do {
                _ = try await query.waitForCompletion(caller: nil, timeout: 10) { _, _ in .init(status: session) }
                XCTFail("A different command satisfied a pinned wait")
            } catch {
                XCTAssertEqual(error as? LattermQuery.Failure, replacePane ? .sessionNotFound : .commandNotFound)
            }
        }
    }

    func testWaitPinsBothIdentitiesAndReturnsTheOriginalExitCode() async throws {
        let sessionID = UUID().uuidString
        let commandID = UUID().uuidString
        let query = LattermQuery(operation: .status, session: "3")
        var requests = [LattermQuery]()
        let reply = try await query.waitForCompletion(caller: nil, timeout: 10) { request, _ in
            requests.append(request)
            let first = requests.count == 1
            return .init(status: .init(index: first ? 3 : 1, sessionID: sessionID,
                                       state: first ? .running : .completed, commandID: commandID,
                                       exitCode: first ? nil : 7))
        }
        XCTAssertEqual(requests.map(\.session), ["3", sessionID])
        XCTAssertEqual(requests.map(\.commandID), [nil, commandID])
        XCTAssertEqual(reply.status?.exitCode, 7)
    }

    func testWaitStopsOnTimeoutOrItsOwnCommand() async throws {
        let id = UUID().uuidString
        let running = LattermQuery.Session(index: 1, sessionID: id, state: .running, commandID: UUID().uuidString)
        for sameSession in [false, true] {
            let query = LattermQuery(operation: .status, session: id)
            do {
                _ = try await query.waitForCompletion(caller: sameSession ? id : nil, timeout: sameSession ? 10 : 0.02) { _, _ in
                    .init(status: running)
                }
                XCTFail("A running command did not complete")
            } catch {
                XCTAssertEqual(error as? LattermQuery.Failure, sameSession ? .selfWait : .timeout)
            }
        }
    }
}
