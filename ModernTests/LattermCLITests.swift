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
        XCTAssertTrue(help.output.contains("latterm wait"))
        for args in [["output"], ["output", "--errors", "--warnings"], ["output", "--context", "21"],
                     ["output", "--session", "0"], ["output", "--session", "3", "--command", "invalid"],
                     ["output", "--session", "1", "--command", UUID().uuidString, "--last-failed"],
                     ["sessions", "--include-command"], ["wait", "--timeout", "nan"],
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
        rejects(.init(operation: .output, session: id, context: 21), .invalidRequest)
        rejects(.init(operation: .output, session: id, lastFailed: true), .noFailedCommand)
        rejects(.init(operation: .output, session: "w0t1p0:" + UUID().uuidString), .sessionNotFound)
        rejects(.init(operation: .output, session: "wrong:" + id), .sessionNotFound)
        pane.exited = true
        rejects(.init(operation: .output, session: id), .sessionExited)
        pane.exited = false
        pane.restricted = true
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
