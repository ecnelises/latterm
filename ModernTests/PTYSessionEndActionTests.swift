//
//  PTYSessionEndActionTests.swift
//  iTerm2 ModernTests
//
//  PTYSession.forceDefaultEndAction is the durable pin that keeps a
//  workgroup-spawned member (peer, split, or tab) from ever reporting a
//  Close end action, no matter what the profile's "Close Sessions On End"
//  (KEY_SESSION_END_ACTION) setting is or how a later profile sync
//  reconciles it. Without the pin, a member could quietly flip to Close and
//  auto-close when its program exits (e.g. a Diff pane whose difftool
//  finishes), which tears the whole workgroup down.
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionEndActionTests: XCTestCase {
    private final class RecordingTask: PTYTask {
        var kills = [iTermJobManagerKillingMode]()
        var onKill: (() -> Void)?
        var writes = [Data]()
        var commands = [String]()
        var reply: ((Bool) -> Void)?

        override func launch(withPath path: String!, arguments: [Any]!, environment: [AnyHashable: Any]!,
                             customShell: String!, gridSize: VT100GridSize, viewSize: NSSize,
                             maybeScaleFactor: CGFloat, isUTF8: Bool, completion: ((Bool) -> Void)!) {
            commands.append(path)
            reply = completion
        }

        override func kill(with mode: iTermJobManagerKillingMode) {
            kills.append(mode)
            onKill?()
        }

        override func write(_ data: Data!) {
            writes.append(data)
        }
    }

    private func launch(_ session: PTYSession, completion: @escaping (Bool) -> Void) {
        session.startProgram("/bin/echo '$$TEXT$$'", ssh: false, environment: ["PWD": "/"],
                             customShell: nil, isUTF8: true, substitutions: ["$$TEXT$$": "two words"],
                             arrangement: nil, fromArrangement: false, completion: completion)
    }

    @MainActor
    func testUndoKeepsTheLiveJobAndOnlyRestartReplacesIt() throws {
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

        @MainActor func received(_ marker: String) -> Bool {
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

        let shell = "/bin/bash --noprofile --norc -c "
        let script = "echo ready-first; read -rt 60 token && echo resumed-$token; read -rt 60 quit"
        let program = PTYSessionArrangementProgram(command: shell + "'\(script)'", customShell: "/bin/bash",
                                                   environment: ["BASH_ENV": "/dev/null"], isUTF8: true,
                                                   substitutions: [:])
        let started = expectation(description: "Saved program started")
        let request = program.request(for: session, type: .paneObject, oldCWD: NSTemporaryDirectory(),
                                      hasContents: true, arrangementName: nil) { pane, success in
            XCTAssertTrue(pane === session)
            XCTAssertTrue(success)
            if success { pane?.didFinishInitialization() }
            started.fulfill()
        }
        iTermSessionFactory().attachOrLaunch(with: request)
        defer { session.writeTaskNoBroadcast("quit\n") }
        wait(for: [started], timeout: 15)
        guard received("ready-first") else { return XCTFail("The original shell never became ready") }
        let original = session.shell
        let pid = original.pid
        let guid = session.guid
        let stableID = session.stableID
        XCTAssertGreaterThan(pid, 0)
        session.terminate()
        guard session.revive() else { return XCTFail("The live session expired before undo") }
        iTermController.sharedInstance()?.removeSession(fromRestorableSessions: session)
        fixture.terminal.addRevivedSession(session)
        session.writeTaskNoBroadcast("test\n")
        guard received("resumed-test") else { return XCTFail("Undo lost the original read") }
        XCTAssertTrue(original === session.shell)
        XCTAssertEqual(pid, session.shell.pid)
        XCTAssertEqual(guid, session.guid)

        session.restart(withCommand: shell + "'echo ready-second; read -rt 60 quit'")
        guard received("ready-second") else { return XCTFail("The replacement shell never became ready") }
        XCTAssertFalse(original === session.shell)
        XCTAssertNotEqual(pid, session.shell.pid)
        XCTAssertNotEqual(guid, session.guid)
        XCTAssertEqual(stableID, session.stableID)
    }

    @MainActor
    func testLaunchReentrancyAndFailedExecCannotSendInitialText() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_AUTOLOG: false, KEY_INITIAL_TEXT: "ready",
                           KEY_SET_LOCALE_VARS: iTermSetLocalVarsMode.minimal.rawValue]
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        var results = [Bool]()
        launch(session) { results.append($0) }
        launch(session) { results.append($0) }
        XCTAssertEqual(results, [false])
        XCTAssertEqual(task.commands, ["/bin/echo"])
        let reply = try XCTUnwrap(task.reply)
        task.reply = nil
        reply(false)
        reply(true)
        XCTAssertEqual(results, [false, false])
        XCTAssertTrue(task.writes.isEmpty)
        XCTAssertEqual(session.environment?["PWD"] as? String, "/")
        XCTAssertEqual(session.swiftState.launchProgram?.command, "/bin/echo '$$TEXT$$'")
    }

    @MainActor
    func testReplacingTaskWhileExecPendingRejectsItsLateSuccess() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_AUTOLOG: false, KEY_INITIAL_TEXT: "ready",
                           KEY_SET_LOCALE_VARS: iTermSetLocalVarsMode.minimal.rawValue]
        let old = try XCTUnwrap(RecordingTask())
        session.shell = old
        var results = [Bool]()
        launch(session) { results.append($0) }
        let replacement = try XCTUnwrap(RecordingTask())
        session.shell = replacement
        let reply = try XCTUnwrap(old.reply)
        old.reply = nil
        reply(true)
        XCTAssertEqual(results, [false])
        XCTAssertTrue(replacement.writes.isEmpty)
        launch(session) { results.append($0) }
        let current = try XCTUnwrap(replacement.reply)
        replacement.reply = nil
        current(true)
        current(true)
        XCTAssertEqual(results, [false, true])
        XCTAssertEqual(replacement.writes, [Data("ready".utf8), Data("\n".utf8)])
    }

    func testLaunchArgumentsExpandBeforeTokenizingQuotedFields() {
        let argv = PTYSessionLifecycle.arguments(for: "/bin/echo '$$TEXT$$' tail",
                                                substitutions: ["$$TEXT$$": "two words"])
        XCTAssertEqual(argv.path, "/bin/echo")
        XCTAssertEqual(argv.arguments, ["two words", "tail"])
        let empty = PTYSessionLifecycle.arguments(for: "", substitutions: nil)
        XCTAssertEqual(empty.path, "")
        XCTAssertTrue(empty.arguments.isEmpty)
    }

    func testThreadedEOFWaitsForTheLastBytesAcrossOverlappingInputPauses() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_SEND_SESSION_ENDED_ALERT: false]
        session.endAction = .close
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let driver = try XCTUnwrap(task.delegate as? PTYSessionLifecycle)
        let screen = try XCTUnwrap(session.screen)
        // Synthetic sessions have no window to publish their display state.
        let display = SpyingScreenDelegate()
        display.screen = screen
        screen.delegate = display
        task.onKill = {
            XCTAssertTrue(screen.compactLineDumpWithHistory().contains("last line"))
        }
        screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminal?.termType = "xterm"
            screen.destructivelySetScreenWidth(80, height: 6, mutableState: state)
            state.tokenExecutor.setInputPaused(true, for: .copyMode)
            state.tokenExecutor.setInputPaused(true, for: .shortcutNavigation)
        })
        driver.taskDidChangePaused(task, paused: true)
        var final = Array("last line".utf8).map { CChar(bitPattern: $0) }
        let permit = try XCTUnwrap(driver.taskInputGate?.tryReserve())
        final.withUnsafeMutableBufferPointer { bytes in
            driver.threadedReadTask(bytes.baseAddress, length: Int32(bytes.count), permit: permit)
        }
        driver.threadedTaskBrokenPipe()
        let drained = expectation(description: "EOF and checkpoint both delivered")
        screen.prepareForJobHandoff { _ in
            XCTAssertTrue(session.exited)
            XCTAssertEqual(task.kills, [.brokenPipe])
            let snapshot = screen.compactLineDumpWithHistory()
            screen.performBlock(joinedThreads: { _, state, _ in
                let text = state.compactLineDumpWithHistoryAndContinuationMarksAndLineNumbers()
                XCTAssertTrue(text.contains("last line"), text)
                XCTAssertTrue(snapshot.contains("last line"), snapshot)
            })
            drained.fulfill()
        }

        func checkStillPaused() {
            let turn = expectation(description: "mutation and main queues advanced")
            iTermGCD.mutationQueue().async { DispatchQueue.main.async { turn.fulfill() } }
            wait(for: [turn], timeout: 5)
            XCTAssertFalse(session.exited)
            XCTAssertTrue(task.kills.isEmpty)
        }
        checkStillPaused()
        driver.taskDidChangePaused(task, paused: false)
        screen.performBlock(joinedThreads: { _, state, _ in state.tokenExecutor.setInputPaused(false, for: .copyMode) })
        checkStillPaused()
        screen.performBlock(joinedThreads: { _, state, _ in state.tokenExecutor.setInputPaused(false, for: .shortcutNavigation) })
        withExtendedLifetime(display) { wait(for: [drained], timeout: 10) }
    }

    func testExitCleanupRunsOnlyOncePerTask() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_SEND_SESSION_ENDED_ALERT: false]
        session.endAction = .close
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let driver = try XCTUnwrap(session.shell.delegate as? PTYSessionLifecycle)
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminal?.termType = "xterm"
            session.screen.destructivelySetScreenWidth(80, height: 6, mutableState: state)
        })
        driver.brokenPipe()
        driver.brokenPipe()
        XCTAssertTrue(session.exited)
        XCTAssertEqual(task.kills, [.brokenPipe])
    }

    func testInitialTextWaitsForSSHAndStaysWithTheLaunchingTask() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let task = try XCTUnwrap(RecordingTask())
        session.shell = task
        let driver = try XCTUnwrap(session.shell.delegate as? PTYSessionLifecycle)
        let guid = ProfileModel.freshGuid()!
        session.profile = [KEY_GUID: guid, KEY_INITIAL_TEXT: "wait", KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeSSHValue]
        driver.sendInitialTextAfterLaunch()
        XCTAssertTrue(task.writes.isEmpty)
        session.profile = [KEY_GUID: guid, KEY_INITIAL_TEXT: "ready"]
        driver.sendInitialTextAfterLaunch()
        XCTAssertEqual(task.writes, [Data("ready".utf8), Data("\n".utf8)])
        let replacement = try XCTUnwrap(RecordingTask())
        session.shell = replacement
        driver.sendInitialTextAfterLaunch()
        XCTAssertTrue(replacement.writes.isEmpty)
    }

    func testReplacementTaskIgnoresOldLaunchFailureAndPipeClose() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let oldTask = try XCTUnwrap(RecordingTask())
        session.shell = oldTask
        let old = try XCTUnwrap(oldTask.delegate as? PTYSessionLifecycle)
        XCTAssertTrue(old.canLaunch)
        old.execDidFail = true
        old.restarting = true
        oldTask.delegate?.taskDiedWithError("old task")
        oldTask.delegate?.threadedTaskBrokenPipe()
        session.shell = try XCTUnwrap(PTYTask())
        XCTAssertNil(oldTask.delegate)
        XCTAssertFalse(old.canLaunch)
        let replacement = try XCTUnwrap(session.shell.delegate as? PTYSessionLifecycle)
        XCTAssertTrue(replacement.canLaunch)
        XCTAssertFalse(replacement === old)
        XCTAssertFalse(replacement.execDidFail)
        XCTAssertFalse(replacement.restarting)
        let drained = expectation(description: "All queued exit callbacks delivered")
        session.screen.prepareForJobHandoff { _ in drained.fulfill() }
        wait(for: [drained], timeout: 5)
        XCTAssertFalse(session.exited)
        XCTAssertFalse(session.shell === oldTask)
        withExtendedLifetime(old) {}
    }

    func testTaskDelegatePublishesPauseAndMuteState() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        session.shell = try XCTUnwrap(RecordingTask())
        for value in [true, false] {
            session.shell.delegate?.taskDidChangePaused(session.shell, paused: value)
            session.shell.delegate?.taskMuteCoprocessDidChange(session.shell, hasMuteCoprocess: value)
            session.screen.performBlock(joinedThreads: { _, state, _ in
                XCTAssertEqual(state.tokenExecutor.inputPauses.contains(.task), value)
                XCTAssertEqual(state.hasMuteCoprocess, value)
            })
        }
    }

    func testExitAndTmuxMessagesRestoreTrueColorAndGridDefault() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            guard let terminal = state.terminal else { return XCTFail("Expected live terminal") }
            var original = terminal.graphicRendition
            original.fgColorMode = ColorMode24bit
            original.fgColorCode = 77
            original.fgGreen = 130
            original.fgBlue = 240
            original.bgColorMode = ColorMode24bit
            original.bgColorCode = 123
            original.bgGreen = 94
            original.bgBlue = 51
            terminal.graphicRendition = original
            terminal.updateDefaultChar()
            for foreground in [nil, NSColor.blue] {
                state.withMessageColors(terminal: terminal, foreground: foreground) {
                    XCTAssertEqual(terminal.graphicRendition.bgColorMode, ColorModeAlternate)
                }
                let restored = terminal.graphicRendition
                XCTAssertEqual(restored.fgColorMode, original.fgColorMode)
                XCTAssertEqual(restored.fgColorCode, original.fgColorCode)
                XCTAssertEqual(restored.fgGreen, original.fgGreen)
                XCTAssertEqual(restored.fgBlue, original.fgBlue)
                XCTAssertEqual(restored.bgColorMode, original.bgColorMode)
                XCTAssertEqual(restored.bgColorCode, original.bgColorCode)
                XCTAssertEqual(restored.bgGreen, original.bgGreen)
                XCTAssertEqual(restored.bgBlue, original.bgBlue)
                XCTAssertEqual(state.currentGrid.defaultChar.fgGreen, 130)
                XCTAssertEqual(state.currentGrid.defaultChar.bgBlue, 51)
            }
        })
    }

    func testDefaultSessionReportsItsAppliedEndAction() {
        let s = PTYSession(synthetic: false)!
        XCTAssertFalse(s.forceDefaultEndAction,
                       "A plain session must not pin the end action")
        s.endAction = .close
        XCTAssertEqual(s.endAction, .close,
                       "Baseline: endAction reflects the applied Close setting")
    }

    func testForceDefaultEndActionOverridesCloseSetting() {
        let s = PTYSession(synthetic: false)!
        s.endAction = .close
        s.forceDefaultEndAction = true
        XCTAssertEqual(s.endAction, .default,
                       "forceDefaultEndAction must override a Close end action")
    }

    func testPinSurvivesALaterProfileSyncToClose() {
        let s = PTYSession(synthetic: false)!
        s.forceDefaultEndAction = true
        // setPreferencesFromAddressBookEntry drives self.endAction = <profile
        // value> on a profile sync; simulate that reconciling the key back to
        // Close. The pin must win.
        s.endAction = .close
        XCTAssertEqual(s.endAction, .default,
                       "The pin must survive a later setEndAction(.close)")
    }

    func testLifecyclePoliciesTerminateUndoableRemainingSessionsBuryActionAndRestartCommand() {
        XCTAssertTrue(PTYSessionLifecycle.shouldTerminateBeUndoable(isTmuxClient: false, restarting: false, synthetic: false, applicationIsQuitting: false))
        XCTAssertFalse(PTYSessionLifecycle.shouldTerminateBeUndoable(isTmuxClient: true, restarting: false, synthetic: false, applicationIsQuitting: false))
        XCTAssertFalse(PTYSessionLifecycle.shouldTerminateBeUndoable(isTmuxClient: false, restarting: true, synthetic: false, applicationIsQuitting: false))
        XCTAssertFalse(PTYSessionLifecycle.shouldTerminateBeUndoable(isTmuxClient: false, restarting: false, synthetic: true, applicationIsQuitting: false))
        XCTAssertFalse(PTYSessionLifecycle.shouldTerminateBeUndoable(isTmuxClient: false, restarting: false, synthetic: false, applicationIsQuitting: true))

        XCTAssertEqual(PTYSessionLifecycle.remainingSessionsCountAfterRemovingSelf(sessionCount: 1, containsSelf: true), 0)
        XCTAssertEqual(PTYSessionLifecycle.remainingSessionsCountAfterRemovingSelf(sessionCount: 2, containsSelf: true), 1)
        XCTAssertEqual(PTYSessionLifecycle.remainingSessionsCountAfterRemovingSelf(sessionCount: 0, containsSelf: true), 0)
        XCTAssertEqual(PTYSessionLifecycle.remainingSessionsCountAfterRemovingSelf(sessionCount: 2, containsSelf: false), 2)

        XCTAssertEqual(PTYSessionLifecycle.buryAction(synthetic: true, isTmuxClient: false, hasDelegate: true, tmuxWindow: -1), .ignoreSynthetic)
        XCTAssertEqual(PTYSessionLifecycle.buryAction(synthetic: false, isTmuxClient: true, hasDelegate: true, tmuxWindow: 4), .hideTmuxWindow(4))
        XCTAssertEqual(PTYSessionLifecycle.buryAction(synthetic: false, isTmuxClient: true, hasDelegate: false, tmuxWindow: 4), .ignoreSynthetic)
        XCTAssertEqual(PTYSessionLifecycle.buryAction(synthetic: false, isTmuxClient: false, hasDelegate: false, tmuxWindow: -1), .unbindOffscreenPeer)
        XCTAssertEqual(PTYSessionLifecycle.buryAction(synthetic: false, isTmuxClient: false, hasDelegate: true, tmuxWindow: -1), .moveToBackground)

        XCTAssertFalse(PTYSessionLifecycle.shouldUpdateLaunchCommandForRestart(isRestartable: false, command: "ls"))
        XCTAssertFalse(PTYSessionLifecycle.shouldUpdateLaunchCommandForRestart(isRestartable: true, command: nil))
        XCTAssertFalse(PTYSessionLifecycle.shouldUpdateLaunchCommandForRestart(isRestartable: true, command: ""))
        XCTAssertTrue(PTYSessionLifecycle.shouldUpdateLaunchCommandForRestart(isRestartable: true, command: "htop"))
    }

    func testUnavailableWorkingDirectoryMessage() {
        XCTAssertNil(PTYSessionLifecycle.unavailableWorkingDirectoryMessage(for: nil))
        XCTAssertNil(PTYSessionLifecycle.unavailableWorkingDirectoryMessage(for: ""))
        XCTAssertEqual(
            PTYSessionLifecycle.unavailableWorkingDirectoryMessage(for: "/tmp/missing"),
            "The directory “/tmp/missing” is unavailable. Started in home directory instead."
        )
    }
}
