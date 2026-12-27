import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SessionHandoffTests: XCTestCase {
    typealias Job = SessionHandoff.Job
    typealias Controller = SessionHandoffController

    // The test host disables server launches. Only substitute the server
    // identity, using the app's session, split and background encoders.
    private final class ServerPane: PTYSession {
        var endpoint = [String: Any]()

        override func encodeArrangement(withContents contents: Bool, encoder: iTermEncoderAdapter,
                                        replacementProfile: PTYTab.Arrangement?, saveProgram: Bool,
                                        pendingJumps: [SSHReconnectionInfoObjC]?, options: PTYTab.Arrangement?) -> Bool {
            guard super.encodeArrangement(withContents: contents, encoder: encoder, replacementProfile: replacementProfile,
                                          saveProgram: saveProgram, pendingJumps: pendingJumps, options: options) else {
                return false
            }
            if contents { encoder.setObject(endpoint, forKey: SESSION_ARRANGEMENT_SERVER_DICT) }
            return true
        }
    }

    private func identifier(_ pid: Int, socket: Int = 1) -> [String: Any] {
        ["Type": "multiserver", "Version": 1, "Socket": socket, "Child PID": pid]
    }

    private func plan(_ pid: Int = 41, background: Bool = true) throws -> SessionHandoff {
        var jobs = [try XCTUnwrap(Job(guid: "visible", identifier: identifier(pid), window: "main"))]
        if background {
            jobs.append(try XCTUnwrap(Job(guid: "hidden", identifier: identifier(42), window: nil)))
        }
        return try XCTUnwrap(SessionHandoff(jobs))
    }

    private func graph(socket: Int = 1, window: String = "main", duplicates: Bool = false,
                       background: Bool = true, live: Bool = false,
                       identity: [String: Any]? = nil) throws -> iTermEncoderGraphRecord {
        let encoder = iTermGraphDeltaEncoder(previousRevision: nil)
        let adapter = iTermGraphEncoderAdapter(graphEncoder: encoder)
        adapter.encodeArray(withKey: "windows", identifiers: [window], generation: 1) { window, _, _, _ in
            window.encodeArray(withKey: TERMINAL_ARRANGEMENT_TABS, identifiers: ["tab"], generation: 1) { tab, _, _, _ in
                tab.encodeDictionary(withKey: TAB_ARRANGEMENT_ROOT, generation: 1) { root in
                    root.setObject(VIEW_TYPE_SPLITTER, forKey: TAB_ARRANGEMENT_VIEW_TYPE)
                    let ids = duplicates ? ["leaf", "duplicate"] : ["leaf"]
                    root.encodeArray(withKey: SUBVIEWS, identifiers: ids, generation: 1) { child, _, _, _ in
                        child.setObject(VIEW_TYPE_SESSIONVIEW, forKey: TAB_ARRANGEMENT_VIEW_TYPE)
                        return child.encodeDictionary(withKey: TAB_ARRANGEMENT_SESSION, generation: 1) { pane in
                            let encode: (iTermEncoderAdapter) -> Bool = { session in
                                session.setObject("visible", forKey: SESSION_ARRANGEMENT_GUID)
                                session.setObject(identity ?? self.identifier(41, socket: socket),
                                                  forKey: SESSION_ARRANGEMENT_SERVER_DICT)
                                return true
                            }
                            if live {
                                pane.setObject("wrapper", forKey: SESSION_ARRANGEMENT_GUID)
                                return pane.encodeDictionary(withKey: SESSION_ARRANGEMENT_LIVE_SESSION,
                                                             generation: 1, block: encode)
                            }
                            return encode(pane)
                        }
                    }
                    return true
                }
            }
            return true
        }
        if background {
            let hidden: [String: Any] = [SESSION_ARRANGEMENT_GUID: "hidden",
                                          SESSION_ARRANGEMENT_SERVER_DICT: identifier(42)]
            let tuple: [Any] = [NSValue(rect: .zero), hidden]
            _ = adapter.encodeDictionary(withKey: "app", generation: 1) { app in
                app.setObject([["sessionFrameTuples": [tuple]]], forKey: iTermBuriedSessionState)
                return true
            }
        }
        return try XCTUnwrap(encoder.record)
    }

    func testCheckpointRequiresTheSameLaunchEvenWhenPIDAndSocketAreReused() throws {
        let before = try XCTUnwrap(MultiServerJobIdentity(socket: 1, pid: 41, launchID: 17))
        let after = try XCTUnwrap(MultiServerJobIdentity(socket: 1, pid: 41, launchID: 18))
        let job = try XCTUnwrap(Job(guid: "visible", identifier: before.restorationIdentifier, window: "main"))
        let plan = try XCTUnwrap(SessionHandoff([job]))
        XCTAssertTrue(try plan.matches(graph(background: false, identity: before.restorationIdentifier)))
        XCTAssertFalse(try plan.matches(graph(background: false, identity: after.restorationIdentifier)))
        XCTAssertFalse(try plan.matches(graph(background: false)))
    }

    func testOnlyCompleteUnambiguousLayoutsMatch() throws {
        let target = try plan()
        XCTAssertTrue(try target.matches(graph()))
        XCTAssertTrue(try target.matches(graph(live: true)))
        XCTAssertFalse(try target.matches(graph(duplicates: true)))
        XCTAssertFalse(try target.matches(graph(window: "moved")))
        XCTAssertFalse(try target.matches(graph(socket: 9)))
        XCTAssertFalse(try target.matches(graph(background: false)))
        XCTAssertFalse(try plan(background: false).matches(graph()))
        XCTAssertFalse(try plan(43).matches(graph()))
        XCTAssertTrue(try plan(background: false).matches(graph(background: false)))
    }

    func testSavedSplitAndBackgroundSessionUseTheSameIdentitiesAsTheWindow() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let windowID = try XCTUnwrap(terminal.terminalGuid)
        let first = try XCTUnwrap(terminal.currentSession())
        let tab = try XCTUnwrap(terminal.currentTab())
        let registry = try XCTUnwrap(iTermBuriedSessions.sharedInstance())
        func split(_ target: PTYSession, _ pid: Int) throws -> ServerPane {
            let pane = try XCTUnwrap(ServerPane(synthetic: false))
            pane.profile = target.profile
            pane.endpoint = identifier(pid)
            XCTAssertTrue(terminal.splitVertically(pid == 41, before: false, adding: pane, targetSession: target, performSetup: true))
            return pane
        }
        let visible = try split(first, 41)
        let hidden = try split(visible, 42)
        let visibleJob = try XCTUnwrap(Job(guid: visible.guid, identifier: visible.endpoint, window: windowID))
        let hiddenJob = try XCTUnwrap(Job(guid: hidden.guid, identifier: hidden.endpoint, window: nil))
        let target = try XCTUnwrap(SessionHandoff([visibleJob, hiddenJob]))
        func snapshot() throws -> iTermEncoderGraphRecord {
            let encoder = iTermGraphDeltaEncoder(previousRevision: nil)
            let adapter = iTermGraphEncoderAdapter(graphEncoder: encoder)
            adapter.encodeArray(withKey: "windows", identifiers: [windowID], generation: 1) { window, _, _, _ in
                WindowArrangementEncoder.encode(tabs: [tab], selected: tab, includingContents: true,
                                                hideAfterOpening: false, hotkey: false, in: window)
            }
            _ = adapter.encodeDictionary(withKey: "app", generation: 1) { app in
                app.setObject(registry.restorableState(), forKey: iTermBuriedSessionState)
                return true
            }
            return try XCTUnwrap(encoder.record)
        }
        XCTAssertFalse(try target.matches(snapshot()))
        guard hidden.moveToBackground() else { return XCTFail("Could not detach split pane") }
        defer { registry.restore(hidden) }
        XCTAssertTrue(try target.matches(snapshot()))
        hidden.endpoint = identifier(72)
        XCTAssertFalse(try target.matches(snapshot()))
    }

    func testDrainPublishesLastOutputAndRejectsIncompleteControlSequences() {
        let harness = TerminalTestHarness(width: 24, height: 3)
        func check(_ bytes: [UInt8], ready: Bool) {
            let result = expectation(description: "checkpoint readiness \(ready)")
            harness.send(bytes)
            harness.screen.prepareForJobHandoff { accepted in
                XCTAssertEqual(accepted, ready)
                result.fulfill()
            }
            wait(for: [result], timeout: 5)
        }
        check(Array("before".utf8) + [0x1b, 0x5b], ready: false)
        check(Array("31mafter".utf8), ready: true)
        XCTAssertTrue(harness.screen.compactLineDumpWithHistory().contains("beforeafter"))
    }

    func testEmptyOrNonRestorableEndpointsAreRejected() throws {
        XCTAssertNil(SessionHandoff([]))
        XCTAssertNil(Job(guid: "pane", identifier: 27, window: nil))
        XCTAssertNil(Job(guid: "pane", identifier: identifier(0), window: nil))
        XCTAssertNil(Job(guid: "pane", identifier: identifier(1, socket: 0), window: nil))
        XCTAssertNil(Job(guid: "", identifier: identifier(27), window: nil))
        let a = try XCTUnwrap(Job(guid: "pane", identifier: identifier(22), window: nil))
        let b = try XCTUnwrap(Job(guid: "other", identifier: identifier(22), window: nil))
        let c = try XCTUnwrap(Job(guid: "pane", identifier: identifier(23), window: "w"))
        XCTAssertNil(SessionHandoff([a, b]))
        XCTAssertNil(SessionHandoff([a, c]))
    }

    func testSaveAndConfirmationFailuresNeverTerminate() throws {
        let target = try plan()
        let request = Controller()
        var failures = [Controller.Failure]()
        let terminate = { XCTFail("Unexpected quit") }
        request.begin(capture: { nil }, confirm: { XCTFail("Not eligible"); return true },
                      save: { _ in XCTFail("Not eligible") }, terminate: terminate, report: { failures.append($0) })
        request.begin(capture: { target }, confirm: { false }, save: { _ in XCTFail("Canceled") },
                      terminate: terminate, report: { failures.append($0) })
        for record in [nil, try graph(background: false)] {
            request.begin(capture: { target }, confirm: { true }, save: { $0(record) },
                          terminate: terminate, report: { failures.append($0) })
            XCTAssertFalse(request.active)
        }
        XCTAssertEqual(failures, [.unavailable, .save, .save])
        XCTAssertFalse(request.accept(capture: { target }, commit: { _ in XCTFail("Stale commit"); return true }))
    }

    func testLateCompletionsCannotQuitOrConsumeAnotherAttempt() throws {
        let target = try plan()
        let record = try graph()
        let request = Controller()
        var callbacks = [Controller.Checkpoint]()
        var terminations = 0
        var failures = [Controller.Failure]()
        func start() {
            request.begin(capture: { target }, confirm: { true }, save: { callbacks.append($0) }, terminate: {
                terminations += 1
                XCTAssertTrue(request.accept(capture: { target }, commit: { $0 === record }))
                XCTAssertFalse(request.accept(capture: { target }, commit: { _ in true }))
            }, report: { failures.append($0) })
        }
        start()
        start()
        XCTAssertEqual(callbacks.count, 1)
        XCTAssertFalse(request.accept(capture: { target }, commit: { _ in true }))
        callbacks[0](nil)
        start()
        callbacks[0](record)
        XCTAssertEqual(terminations, 0)
        callbacks[1](record)
        callbacks[1](record)
        XCTAssertEqual(terminations, 1)
        XCTAssertEqual(failures, [.save])
    }

    func testReplacementDuringConfirmationSaveOrFinalApprovalCancelsQuit() throws {
        let target = try plan()
        let replacement = try plan(99)
        let record = try graph()
        for change in 1...4 {
            let request = Controller()
            var current = target
            var failures = [Controller.Failure]()
            request.begin(capture: { current }, confirm: {
                if change == 1 { current = replacement }
                return true
            }, save: { callback in
                XCTAssertGreaterThan(change, 1)
                if change == 2 { current = replacement }
                callback(record)
            }, terminate: {
                XCTAssertGreaterThan(change, 2)
                if change == 3 { current = replacement }
                XCTAssertFalse(request.accept(capture: { current }, commit: { _ in
                    XCTAssertEqual(change, 4)
                    return false
                }))
            }, report: { failures.append($0) })
            XCTAssertFalse(request.active)
            XCTAssertEqual(failures, [.changed])
        }
    }

    func testTimeoutAlertCannotReenterWithASuccessfulResult() throws {
        let request = Controller()
        let target = try plan()
        let record = try graph()
        var saved: Controller.Checkpoint?
        var reports = 0
        request.begin(capture: { target }, confirm: { true }, save: { saved = $0 },
                      terminate: { XCTFail("Late success while reporting timeout") }, report: { _ in
            reports += 1
            saved?(record)
        })
        saved?(nil)
        XCTAssertEqual(reports, 1)
        XCTAssertFalse(request.active)
        saved = nil
    }

    func testKeepSessionsMenuLeavesOrdinaryQuitIntact() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let menu = try XCTUnwrap(NSApp.mainMenu?.items.first?.submenu)
        let command = try XCTUnwrap(menu.items.first { $0.action == NSSelectorFromString("quitKeepingSessions:") })
        XCTAssertTrue(command.keyEquivalent.isEmpty)
        XCTAssertTrue(command.target is iTermApplicationDelegate)
        let quit = try XCTUnwrap(menu.items.first { $0.keyEquivalent == "q" && $0.keyEquivalentModifierMask == .command })
        XCTAssertEqual(quit.action, #selector(NSApplication.terminate(_:)))
        let alert = Controller.confirmation()
        XCTAssertEqual(alert.buttons.count, 2)
        XCTAssertFalse(alert.informativeText.isEmpty)
        XCTAssertEqual(command.title, alert.buttons[0].title + "…")
        alert.window.appearance = NSAppearance(named: .aqua)
        alert.layout()
        let view = try XCTUnwrap(alert.window.contentView)
        view.layoutSubtreeIfNeeded()
        for button in alert.buttons {
            XCTAssertTrue(view.bounds.contains(button.convert(button.bounds, to: view)))
        }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // NSAlert draws on a transparent effect view. Give the attachment
        // a light canvas so its labels remain readable in dark viewers.
        let foreground = NSImage(cgImage: try XCTUnwrap(bitmap.cgImage), size: view.bounds.size)
        let image = NSImage(size: view.bounds.size, flipped: false) { rect in
            NSColor(white: 0.95, alpha: 1).setFill()
            rect.fill()
            foreground.draw(in: rect)
            return true
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "Quit confirmation"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
