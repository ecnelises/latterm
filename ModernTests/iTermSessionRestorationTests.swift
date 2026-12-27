//
//  iTermSessionRestorationTests.swift
//  iTerm2
//
//  Regression tests for issue 12866: after restart, a pane could relaunch in $HOME instead of
//  its saved working directory. Root cause: a session arrangement POD nested an NSMutableSet
//  (Automatic Profile Switching's "Overridden Fields"). The restorable-state graph store archives
//  PODs with secure coding (any class) but decodes them with a restricted basic-classes allowlist
//  that lacked NSSet, so the whole POD failed to decode and every key but the separately stored
//  Contents was dropped, leaving the session to launch fresh in $HOME.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermSessionRestorationTests: XCTestCase {
    func testNamedKeyLabelFramesSurviveArrangementRestore() {
        let state = PTYSessionKeyLabels()
        XCTAssertFalse(state.push("before-first-label"))
        state.set(label: "ready", for: "status") { 15 }
        state.set(label: "ready", for: "status") { 16 }
        XCTAssertEqual(state.statusChangedAbsLine, 15)
        XCTAssertTrue(state.push(".overlay"))
        XCTAssertEqual(state.labels?["status"], "ready")
        state.set(label: "building", for: "status") { 17 }
        XCTAssertTrue(state.push("clear"))
        XCTAssertTrue(state.labels?.isEmpty == true)
        state.set(label: "Build", for: "F1") { 18 }

        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        state.encode(into: encoder)
        let restored = PTYSessionKeyLabels()
        restored.restore(from: encoder.mutableDictionary, updateStatusLine: true) { 40 }
        XCTAssertEqual(restored.labels, ["F1": "Build"])
        XCTAssertEqual(restored.statusChangedAbsLine, -1)
        restored.pop("")
        XCTAssertEqual(restored.labels, ["status": "building"])
        restored.pop(".overlay")
        XCTAssertEqual(restored.labels, ["status": "ready"])
        restored.pop("absent")
        XCTAssertNil(restored.labels)
    }

    func testArchivedStatusLabelTakesItsLineOnlyWhenRestoringContents() {
        let archive: NSDictionary = ["Key Labels": ["status": "busy", "F2": ""]]
        let state = PTYSessionKeyLabels()
        state.restore(from: archive, updateStatusLine: false) { 7 }
        XCTAssertEqual(state.statusChangedAbsLine, -1)
        XCTAssertEqual(state.labels, ["status": "busy"])
        state.restore(from: archive, updateStatusLine: true) { 12 }
        XCTAssertEqual(state.statusChangedAbsLine, 12)
    }


    func testClippingHistoryRoundTripAndStaleIndexRepair() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let clipping = ["type": "text", "title": "sample", "detail": "one"]
        let archive: NSDictionary = ["Clippings": [clipping], "Clippings Archive": [[clipping]],
                                     "Clippings View Index": 0, "Clippings Visible": true,
                                     "Auto Send Clippings When Idle": true]
        PTYSessionArrangementState.restoreClippings(archive, session: session)
        XCTAssertEqual(session.localClippingsAsDictionaries, [clipping])
        XCTAssertEqual(session.localClippingsArchiveAsDictionaries, [[clipping]])
        XCTAssertEqual(session.localClippingsViewIndex, 0)
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        PTYSessionArrangementState.encodeClippings(of: session, with: encoder)
        XCTAssertTrue(encoder.mutableDictionary.isEqual(archive))
        PTYSessionArrangementState.restoreClippings(["Clippings View Index": 7], session: session)
        XCTAssertEqual(session.localClippingsViewIndex, -1)
        XCTAssertFalse(session.autoSendClippingsWhenIdle)
    }

    func testReattachedSessionCanRestoreTTYWhileNewSessionKeepsItsLiveTTY() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let scope = session.genericScope
        _ = scope.setValue("live", forVariableNamed: iTermVariableKeySessionTTY)
        let archive: NSDictionary = ["Variables": [iTermVariableKeySessionTTY: "saved",
                                                    iTermVariableKeyIsBroadcastSource: true,
                                                    "user.test": "value"]]
        PTYSessionArrangementState.restorePresentation(archive, session: session, attached: false)
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionTTY) as? String, "live")
        XCTAssertEqual(scope.value(forVariableName: "user.test") as? String, "value")
        XCTAssertNotEqual(scope.value(forVariableName: iTermVariableKeyIsBroadcastSource) as? Bool, true)
        PTYSessionArrangementState.restorePresentation(archive, session: session, attached: true)
        XCTAssertEqual(scope.value(forVariableName: iTermVariableKeySessionTTY) as? String, "saved")
    }

    func testSavedProgramRoundTripsCustomShellAndForcesWorkingDirectoryWithContents() throws {
        let customShell = "/bin/zsh"
        let command = try XCTUnwrap(ITAddressBookMgr.shellLauncherCommand(withCustomShell: customShell))
        let encoded = try XCTUnwrap(PTYSessionArrangementProgram.encode(command: command, customShell: customShell))
        XCTAssertEqual(encoded, [kProgramType: kProgramTypeCustomShell, kCustomShell: customShell])
        let archive: NSDictionary = [SESSION_ARRANGEMENT_PROGRAM: encoded, SESSION_ARRANGEMENT_ENVIRONMENT: ["TEST": "1"],
                                     SESSION_ARRANGEMENT_IS_UTF_8: false, SESSION_ARRANGEMENT_SUBSTITUTIONS: ["name": "pane"]]
        let program = PTYSessionArrangementProgram(arrangement: archive)
        XCTAssertTrue(program.complete)
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let request = program.request(for: session, type: .paneObject, oldCWD: "/tmp", hasContents: true,
                                      arrangementName: "saved") { _, _ in }
        XCTAssertEqual(request.command, command)
        XCTAssertEqual(request.customShell, customShell)
        XCTAssertEqual(request.environment?["TEST"] as? String, "1")
        XCTAssertEqual(request.substitutions?["name"] as? String, "pane")
        XCTAssertFalse(request.isUTF8)
        XCTAssertTrue(request.forceUseOldCWD)
        XCTAssertEqual(request.arrangementName, "saved")
        XCTAssertTrue(request.fromArrangement)
    }

    func testPartialLegacyProgramFallsBackToProfileForRelaunch() throws {
        let archive: NSDictionary = [SESSION_ARRANGEMENT_PROGRAM: [kProgramType: kProgramTypeCommand,
                                                                    kProgramCommand: "saved-command"],
                                     SESSION_ARRANGEMENT_ENVIRONMENT: ["OLD": "1"],
                                     SESSION_ARRANGEMENT_IS_UTF_8: true]
        let program = PTYSessionArrangementProgram(arrangement: archive)
        XCTAssertFalse(program.complete)
        XCTAssertEqual(program.command, "saved-command")
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let request = program.request(for: session, type: .paneObject, oldCWD: "/tmp", hasContents: false,
                                      arrangementName: nil) { _, _ in }
        XCTAssertNil(request.command)
        XCTAssertTrue(request.environment?.isEmpty == true)
        XCTAssertNil(request.substitutions)
        XCTAssertEqual(request.oldCWD, "/tmp")
        XCTAssertFalse(request.forceUseOldCWD)
    }

    func testLocaleRepairUpdatesOnlySharedProfileWhenArrangementUsesItsGuid() {
        let archive: NSDictionary = [SESSION_ARRANGEMENT_BOOKMARK: [KEY_GUID: "shared"]]
        var changed = [String]()
        let repaired = PTYSessionArrangementProfile.repair(arrangement: archive, locale: "en_US.UTF-8",
            lookup: { $0 == "shared" ? [KEY_NAME: "underlying"] : nil }, defaultProfile: { nil },
            updateShared: { if let name = $0[KEY_NAME] as? String { changed.append(name) } },
            updateSession: { _ in XCTFail("Unexpected session profile write") })
        XCTAssertTrue(repaired === archive)
        XCTAssertEqual(changed, ["underlying"])
    }

    func testLocaleRepairOfDivorcedPaneRetainsBothOverrideKeys() throws {
        let archive: NSDictionary = [SESSION_ARRANGEMENT_BOOKMARK: [KEY_GUID: "pane", KEY_ORIGINAL_GUID: "shared"],
                                     SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS: [KEY_NAME, KEY_CUSTOM_LOCALE]]
        var updatedSession = false
        let repaired = PTYSessionArrangementProfile.repair(arrangement: archive, locale: nil,
            lookup: { $0 == "shared" ? [KEY_CUSTOM_LOCALE: "previous"] : nil }, defaultProfile: { nil },
            updateShared: { _ in XCTFail("Unexpected shared profile write") }, updateSession: { _ in updatedSession = true })
        let profile = try XCTUnwrap(repaired[SESSION_ARRANGEMENT_BOOKMARK] as? [String: Any])
        XCTAssertEqual(profile[KEY_CUSTOM_LOCALE] as? String, "previous")
        XCTAssertEqual(profile[KEY_SET_LOCALE_VARS] as? UInt, iTermSetLocalVarsMode.minimal.rawValue)
        let fields = try XCTUnwrap(repaired[SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS] as? [String])
        XCTAssertEqual(Set(fields), [KEY_NAME, KEY_CUSTOM_LOCALE, KEY_SET_LOCALE_VARS])
        XCTAssertTrue(updatedSession)
    }

    func testRestoredDivorcedProfileInheritsEditsWhilePreservingOverridesAndRemovals() throws {
        let underlying = [KEY_GUID: "shared", KEY_NAME: "new name", KEY_NORMAL_FONT: "new font",
                          KEY_NON_ASCII_FONT: "remove me"]
        let saved = [KEY_GUID: "pane", KEY_ORIGINAL_GUID: "shared", KEY_NAME: "old name", KEY_NORMAL_FONT: "local font"]
        let archive: NSDictionary = [SESSION_ARRANGEMENT_BOOKMARK: saved,
                                     SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS: [KEY_NORMAL_FONT, KEY_NON_ASCII_FONT]]
        let result = PTYSessionArrangementProfile(arrangement: archive, dark: false,
                                                  lookup: { $0 == "shared" ? underlying : nil },
                                                  defaultProfile: { nil })
        let profile = try XCTUnwrap(result.profile)
        XCTAssertTrue(result.needsDivorce)
        XCTAssertFalse(result.missingProfile)
        XCTAssertNotEqual(profile[KEY_GUID] as? String, "pane")
        XCTAssertEqual(profile[KEY_ORIGINAL_GUID] as? String, "shared")
        XCTAssertEqual(profile[KEY_NAME] as? String, "new name")
        XCTAssertEqual(profile[KEY_NORMAL_FONT] as? String, "local font")
        XCTAssertNil(profile[KEY_NON_ASCII_FONT])
    }

    func testLegacyDivorcedArrangementRetainsItsSavedSettings() throws {
        let archive: NSDictionary = [SESSION_ARRANGEMENT_BOOKMARK: [KEY_GUID: "pane", KEY_ORIGINAL_GUID: "shared",
                                                                    KEY_NAME: "saved name"]]
        let result = PTYSessionArrangementProfile(arrangement: archive, dark: false,
                                                  lookup: { $0 == "shared" ? [KEY_NAME: "current name"] : nil },
                                                  defaultProfile: { nil })
        XCTAssertEqual(result.profile?[KEY_NAME] as? String, "saved name")
        XCTAssertTrue(result.needsDivorce)
        XCTAssertFalse(result.missingProfile)
    }

    func testRestoredTmuxTabColorCanDisableASharedProfileColorWithoutEditingTheSharedProfile() throws {
        let underlying: [String: Any] = [KEY_GUID: "shared", KEY_USE_TAB_COLOR: true]
        let archive: NSDictionary = [SESSION_ARRANGEMENT_BOOKMARK: [KEY_GUID: "shared"],
                                     SESSION_ARRANGEMENT_TMUX_PANE: 0,
                                     SESSION_ARRANGEMENT_TMUX_TAB_COLOR: "none",
                                     SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS: []]
        let result = PTYSessionArrangementProfile(arrangement: archive, dark: true,
                                                  lookup: { $0 == "shared" ? underlying : nil },
                                                  defaultProfile: { nil })
        XCTAssertTrue(result.needsDivorce)
        XCTAssertEqual(result.profile?[KEY_USE_TAB_COLOR] as? Bool, false)
        XCTAssertEqual(result.profile?[KEY_ORIGINAL_GUID] as? String, "shared")
        XCTAssertEqual(underlying[KEY_USE_TAB_COLOR] as? Bool, true)
    }

    @MainActor
    func testUndoTerminationReattachesTheOriginalViewAndSession() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = fixture.addTab()
        let originalViewID = ObjectIdentifier(try XCTUnwrap(session.view))
        session.terminate()
        XCTAssertEqual(session.swiftState.viewAwaitingTerminationUndo.map(ObjectIdentifier.init), originalViewID)
        XCTAssertFalse(fixture.terminal.currentSession() === session)

        let expiry = try XCTUnwrap(session.swiftState.terminationUndoTimer)
        XCTAssertTrue(session.revive())
        XCTAssertFalse(expiry.isValid)
        XCTAssertFalse(session.revive())
        XCTAssertNil(session.swiftState.terminationUndoTimer)
        expiry.fire()
        XCTAssertFalse(session.exited)
        iTermController.sharedInstance()?.removeSession(fromRestorableSessions: session)
        fixture.terminal.addRevivedSession(session)
        XCTAssertNil(session.swiftState.viewAwaitingTerminationUndo)
        XCTAssertTrue(fixture.terminal.currentSession() === session)
        let revivedView = try XCTUnwrap(session.view)
        XCTAssertEqual(ObjectIdentifier(revivedView), originalViewID)
        XCTAssertTrue(revivedView.window === fixture.window)
    }

    @MainActor
    func testUndoExpiryReleasesViewAndPreventsRevival() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = fixture.addTab()
        session.terminate()
        let expiry = try XCTUnwrap(session.swiftState.terminationUndoTimer)
        XCTAssertNotNil(session.swiftState.viewAwaitingTerminationUndo)
        expiry.fire()
        XCTAssertNil(session.swiftState.terminationUndoTimer)
        XCTAssertNil(session.swiftState.viewAwaitingTerminationUndo)
        XCTAssertNil(session.textview)
        XCTAssertNil(session.shell.delegate)
        XCTAssertFalse(session.revive())
    }

    @MainActor
    func testAppKitResolvesTheSavedWindowRestorerAndReadsItsArchivedArrangement() throws {
        XCTAssertTrue(NSClassFromString("PseudoTerminalRestorer") === PseudoTerminalRestorer.self)
        let archive = NSKeyedArchiver(requiringSecureCoding: false)
        archive.encode(["Tab GUID": "tab"], forKey: kTerminalWindowStateRestorationWindowArrangementKey)
        archive.finishEncoding()
        let coder = try NSKeyedUnarchiver(forReadingFrom: archive.encodedData)
        coder.requiresSecureCoding = false
        let state = PseudoTerminalState(coder: coder)
        XCTAssertTrue(state.coder === coder)
        XCTAssertEqual(state.arrangement?["Tab GUID"] as? String, "tab")
        coder.finishDecoding()
    }

    @MainActor
    func testDatabaseFinishingDuringFullscreenWaitsForTheLastWindow() {
        let queue = WindowRestorationQueue()
        var events: [String] = []
        queue.enqueue {
            events.append("fullscreen")
            queue.pauseForFullscreen()
            queue.drain()
        }
        queue.enqueue { events.append("window") }
        queue.afterRestoration { events.append("post") }
        queue.drain()
        queue.externalRestorationFinished()
        queue.afterWindows { events.append("after windows") }
        XCTAssertEqual(events, ["fullscreen"])
        queue.fullscreenFinished()
        queue.externalRestorationFinished()
        XCTAssertEqual(events, ["fullscreen", "window", "after windows", "post"])
    }

    @MainActor
    func testLastFullscreenWindowAndReentrantPostRestorationCallbacks() {
        let queue = WindowRestorationQueue()
        var events: [Int] = []
        queue.enqueue { queue.pauseForFullscreen() }
        queue.afterRestoration {
            events.append(1)
            queue.afterRestoration { events.append(3) }
            queue.externalRestorationFinished()
        }
        queue.afterRestoration { events.append(2) }
        queue.drain()
        queue.externalRestorationFinished()
        XCTAssertTrue(events.isEmpty)
        queue.fullscreenFinished()
        queue.afterRestoration { events.append(4) }
        XCTAssertEqual(events, [1, 2, 3, 4])
    }

    @MainActor
    func testSynchronousResumeDoesNotRepeatTheCurrentWindow() {
        let queue = WindowRestorationQueue()
        var events: [Int] = []
        queue.enqueue {
            events.append(1)
            queue.pauseForFullscreen()
            queue.fullscreenFinished()
        }
        queue.enqueue { events.append(2) }
        queue.afterRestoration { events.append(3) }
        queue.drain()
        XCTAssertEqual(events, [1, 2])
        queue.externalRestorationFinished()
        XCTAssertEqual(events, [1, 2, 3])
    }

    func testTerminalRestoresModifierLevelWithoutOverwritingKittyFlags() {
        let terminal = VT100Terminal()
        var state = terminal.stateDictionary!
        state["Send Modifiers"] = [-1, -1, -1, -1, 2]
        state["Key Reporting Flags"] = 1
        terminal.setStateFrom(state)
        XCTAssertEqual(terminal.sendModifiers[4] as? Int, 2)
        XCTAssertEqual(terminal.keyReportingFlags.rawValue, 1)
        let restored = VT100Terminal()
        restored.setStateFrom(terminal.stateDictionary)
        XCTAssertEqual(restored.sendModifiers[4] as? Int, 2)
        XCTAssertEqual(restored.keyReportingFlags.rawValue, 1)
    }

    func testTerminalPadsLegacyModifierState() {
        let terminal = VT100Terminal()
        var state = terminal.stateDictionary!
        state["Send Modifiers"] = [1, 2]
        terminal.setStateFrom(state)
        XCTAssertEqual(terminal.sendModifiers.count, 5)
        XCTAssertEqual(terminal.sendModifiers[0] as? Int, 1)
        XCTAssertEqual(terminal.sendModifiers[4] as? Int, -1)
    }

    // The reader fix: a node POD that nests an NSSet must survive the exact archive/unarchive
    // round trip the graph store uses (-[iTermEncoderGraphRecord data] to write,
    // it_unarchivedObjectOfBasicClasses to read). Before adding NSSet to the decode allowlist,
    // the read returned nil and the entire POD was lost.
    func testGraphPODWithNestedNSSetSurvivesRoundTrip() throws {
        // Mimics the real shape: a session dict whose APS state holds a set of overridden fields.
        let pod: [String: Any] = [
            "Working Directory": "/Users/nickka/work",
            "Automatic Profile Switching": [
                "Profile Stack": [
                    ["Overridden Fields": NSMutableSet(array: ["Name", "Command"])]
                ]
            ]
        ]
        // -data archives with requiresSecureCoding == YES, exactly as the graph store persists PODs.
        let data = iTermEncoderGraphRecord.withPODs(pod,
                                                    graphs: [],
                                                    generation: 1,
                                                    key: "Session",
                                                    identifier: "",
                                                    rowid: nil).data

        let restored = try XCTUnwrap((try? (data as NSData).it_unarchivedObjectOfBasicClasses()) as? [String: Any],
                                     "Basic-classes decode dropped the POD; NSSet must be in the allowlist")
        XCTAssertEqual(restored as NSDictionary, pod as NSDictionary)
    }

    // The writer fix: iTermSavedProfile must serialize overridden fields as a plist/allowlist-safe
    // array (never an NSSet) so it can't poison the arrangement, while still round tripping back to
    // a set.
    func testSavedProfileSerializesOverriddenFieldsAsArray() {
        let saved = iTermSavedProfile()
        saved.profile = ["Name": "Work"]
        saved.originalProfile = ["Name": "Work"]
        saved.overriddenFields = NSMutableSet(array: ["Name", "Command"])

        let state = saved.savedState()

        // The serialized value must be a plain array, not a set.
        let fields = state["Overridden Fields"]
        XCTAssertTrue(fields is [Any], "Expected an array, got \(String(describing: fields))")
        XCTAssertFalse(fields is NSSet)

        // It round trips back to the original set.
        let restored = iTermSavedProfile(savedState: state)
        XCTAssertEqual(restored.overriddenFields, NSMutableSet(array: ["Name", "Command"]))
    }

    // Backward compatibility: state written by an older build still held an NSSet. It must still load.
    func testSavedProfileLoadsLegacySetForm() {
        let legacy: [String: Any] = [
            "Profile": ["Name": "Work"],
            "Original Profile": ["Name": "Work"],
            "Overridden Fields": NSMutableSet(array: ["Name", "Command"])
        ]
        let restored = iTermSavedProfile(savedState: legacy)
        XCTAssertEqual(restored.overriddenFields, NSMutableSet(array: ["Name", "Command"]))
    }
}

extension iTermSessionRestorationTests {
    // The collector passes attachment objects through by identity. It never starts a job.
    private final class Attachment: NSObject, iTermPartialAttachment {
        var partialResult: iTermJobManagerPartialResult!
        var jobManager: iTermJobManager!
        var queue: DispatchQueue!
    }

    @MainActor
    func testRestorationSelectsExactlyOneSourceBeforeLaunching() {
        var attempts = 0
        func resolve(archive: Bool = false, pane: Int32? = nil, replay: Bool = false, attached: Bool = false,
                     restartable: Bool = true, inhibit: Bool = false) -> PTYSessionRestoration.Source {
            PTYSessionRestoration.source(archive: archive, pane: pane, replay: replay, restartable: restartable,
                                         inhibit: { inhibit }, attach: { attempts += 1; return attached })
        }
        XCTAssertEqual(resolve(archive: true, attached: true), .archive)
        XCTAssertEqual(resolve(pane: 0), .tmux(0))
        XCTAssertEqual(resolve(replay: true), .replay)
        XCTAssertEqual(attempts, 0)
        XCTAssertEqual(resolve(attached: true, inhibit: true), .attached)
        XCTAssertEqual(resolve(inhibit: true), .stopped)
        XCTAssertEqual(resolve(restartable: false, inhibit: true), .launch)
        XCTAssertEqual(resolve(), .launch)
        XCTAssertEqual(attempts, 4)
    }

    @MainActor
    func testRegisteredContentsSupplyScrollbackEvenWhenTheLayoutOmitsIt() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let guid = UUID().uuidString
        let contents: NSDictionary = ["test": 17]
        PTYSession.registerSession(inArrangement: [SESSION_ARRANGEMENT_GUID: guid, SESSION_ARRANGEMENT_CONTENTS: contents])
        defer { PTYSession.removeAllRegisteredSessions() }
        let arrangement: NSDictionary = [SESSION_ARRANGEMENT_GUID: guid, SESSION_ARRANGEMENT_LIVE_SESSION: [:]]
        let plan = PTYSessionRestoration(session: session, arrangement: arrangement, startingUp: false)
        plan.resolve(session, arrangement: arrangement, options: nil, attachments: nil) { _ in }
        XCTAssertEqual(plan.source, .replay)
        XCTAssertTrue(plan.adoptIdentity)
        XCTAssertEqual(plan.contents, contents)
        XCTAssertEqual(plan.restoreContents, iTermAdvancedSettingsModel.restoreWindowContents())
    }

    private final class JobResult: NSObject, iTermJobManagerPartialResult {
        let shouldRegister = true
    }

    private final class AttachingTask: PTYTask {
        var received = Attachment()

        override func finishAttaching(toMultiserver partialResult: iTermJobManagerPartialResult!,
                                      jobManager: iTermJobManager!, queue: DispatchQueue!) -> iTermJobManagerAttachResults {
            received.partialResult = partialResult
            received.jobManager = jobManager
            received.queue = queue
            return [.attached, .registered]
        }
    }

    private final class ReconnectingManager: MultiServerJobManager {
        var socketNumber: Int32?
        var launchID: UInt64?
        var pid: NSNumber?
        var reply: ((iTermJobManagerPartialResult?) -> Void)?

        override func reserve(_ identity: MultiServerJobIdentity,
                              completion: @escaping (iTermJobManagerPartialResult?) -> Void) {
            socketNumber = identity.socket
            launchID = identity.launchID
            pid = NSNumber(value: identity.pid)
            reply = completion
        }
    }

    func testDedicatedIdentityRequiresAnExactPositivePIDAndNeverAliasesASharedRecord() throws {
        let key = SESSION_ARRANGEMENT_SERVER_PID
        let fields = SESSION_ARRANGEMENT_SERVER_DICT
        let invalid: [Any] = [0, -1, 3.5, true, "123", Int64(Int32.max) + 1, NSNull()]
        for pid in invalid {
            XCTAssertNil(RestorationJob(in: [key: pid, fields: ["pid": 8]]))
        }
        XCTAssertNil(RestorationJob(in: [fields: [key: 123]]))
        XCTAssertNil(RestorationJob(in: [key: 123, SESSION_ARRANGEMENT_TMUX_PANE: 0]))
        let legacy = try XCTUnwrap(RestorationJob(in: [key: Int32.max, fields: ["pid": 8]]))
        XCTAssertEqual(legacy.key, [key: Int32.max])
        let replay = try XCTUnwrap(RestorationJob(in: [
            key: 9, SESSION_ARRANGEMENT_LIVE_SESSION: [key: Int32.max]
        ]))
        XCTAssertEqual(replay.key, legacy.key)
    }

    func testDedicatedLookupRunsOffMainAndReportsConnectionFailureOnMain() {
        let finished = expectation(description: "Unreachable helper")
        RestorationJob.reserve(pid: 99, connect: { pid in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(pid, 99)
            return iTermFileDescriptorServerConnection()
        }, completion: { result in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertNil(result)
            finished.fulfill()
        })
        wait(for: [finished], timeout: 5)
    }

    @MainActor
    func testDedicatedReservationRestoresTTYOnceAndMissingBatchEntriesNeverRetry() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let task = try XCTUnwrap(AttachingTask())
        session.shell = task
        let manager = SingleJobManager(queue: .main, server: true)
        let reservation = RestoredJobAttachment(result: JobResult(), manager: manager, queue: .main)
        let sessionRecord: NSDictionary = [SESSION_ARRANGEMENT_SERVER_PID: 882,
                                           SESSION_ARRANGEMENT_TTY: "/dev/ttys099"]
        let attachments: NSDictionary = [[SESSION_ARRANGEMENT_SERVER_PID: 882]: reservation]
        XCTAssertFalse(PTYSessionRestoration.attach(session, arrangement: sessionRecord, attachments: nil))
        XCTAssertFalse(PTYSessionRestoration.attach(session, arrangement: sessionRecord, attachments: [:]))
        XCTAssertTrue((task.delegate as? PTYSessionLifecycle)?.canLaunch == true)
        XCTAssertNil(task.received.jobManager)
        XCTAssertTrue(PTYSessionRestoration.attach(session, arrangement: sessionRecord, attachments: attachments))
        XCTAssertTrue(task.received.jobManager === manager)
        XCTAssertEqual(manager.tty, "/dev/ttys099")
        let other = try XCTUnwrap(PTYSession(synthetic: false))
        other.shell = try XCTUnwrap(AttachingTask())
        XCTAssertFalse(PTYSessionRestoration.attach(other, arrangement: sessionRecord, attachments: attachments))
    }

    func testReplayLooksUpOnlyItsInnermostLiveJob() {
        let key = SESSION_ARRANGEMENT_SERVER_DICT
        let child = SESSION_ARRANGEMENT_LIVE_SESSION
        let identifier = ["Socket": 3, "Child PID": 314]
        let wrapper: PTYTab.Arrangement = [key: ["Child PID": 315], child: [child: [key: identifier]]]
        XCTAssertEqual(PTYSession.restorationServer(in: wrapper) as? [String: Int], identifier)
        XCTAssertNil(PTYSession.restorationServer(in: [key: identifier, child: "invalid"]))
        XCTAssertNil(PTYSession.restorationServer(in: [key: identifier, child: [:]]))
        for other in [SESSION_ARRANGEMENT_TMUX_PANE, SESSION_ARRANGEMENT_SERVER_PID] {
            XCTAssertNil(PTYSession.restorationServer(in: [child: [other: 7, key: identifier]]))
        }
    }

    @MainActor
    func testStandaloneLookupOwnsTheTaskAndFinishesBeforeOrphanDiscovery() async throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.shell = try XCTUnwrap(PTYTask())
        let driver = try XCTUnwrap(session.shell.delegate as? PTYSessionLifecycle)
        var order = [String]()
        let orphanSweep = expectation(description: "The standalone lookup finished")
        let attachment = Attachment()
        let batch = try XCTUnwrap(PTYSessionRestoration.lookup(for: session, orphan: { _ in
            XCTFail("A timely reply belongs to the original pane")
        }, completion: { current, results in
            XCTAssertTrue(current === session)
            XCTAssertTrue(driver.canLaunch)
            XCTAssertTrue(results.values.first as? Attachment === attachment)
            order.append("attached")
        }))
        XCTAssertFalse(driver.canLaunch)
        XCTAssertNil(PTYSessionRestoration.lookup(for: session, orphan: { _ in }, completion: { _, _ in }))
        PTYSessionRestoration.afterPendingLookups {
            order.append("discovery")
            orphanSweep.fulfill()
        }
        XCTAssertTrue(order.isEmpty)
        batch.receive([["id": 7]: attachment])
        batch.finish()
        await fulfillment(of: [orphanSweep], timeout: 5)
        XCTAssertEqual(order, ["attached", "discovery"])
    }

    @MainActor
    func testExpiredLookupRelaunchesOnceAndHandsOffTheLateJob() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.shell = try XCTUnwrap(PTYTask())
        let driver = try XCTUnwrap(session.shell.delegate as? PTYSessionLifecycle)
        var attempts = 0
        var late = [iTermPartialAttachment]()
        let batch = try XCTUnwrap(PTYSessionRestoration.lookup(for: session, orphan: { late += $0 }) { current, results in
            XCTAssertTrue(current === session)
            XCTAssertTrue(results.isEmpty)
            XCTAssertTrue(driver.canLaunch)
            attempts += 1
            driver.startup = .launching
        })
        batch.finish()
        batch.finish()
        let attachment = Attachment()
        batch.receive([["id": 7]: attachment])
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(late.count, 1)
        XCTAssertTrue(late.first as? Attachment === attachment)
        XCTAssertEqual(driver.startup, .launching)
    }

    @MainActor
    func testReplacementDuringLookupCannotReceiveTheOldConnection() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.shell = try XCTUnwrap(PTYTask())
        var late = [iTermPartialAttachment]()
        let batch = try XCTUnwrap(PTYSessionRestoration.lookup(for: session, orphan: { late += $0 }) { _, _ in
            XCTFail("Replacement has its own startup")
        })
        session.shell = try XCTUnwrap(PTYTask())
        let attachment = Attachment()
        batch.receive([["id": 7]: attachment])
        XCTAssertTrue(late.first as? Attachment === attachment)
        XCTAssertTrue(try XCTUnwrap(session.shell.delegate as? PTYSessionLifecycle).canLaunch)
    }

    @MainActor
    func testLookupDuringUndoCloseOnlyResumesARevivedSession() throws {
        for revive in [true, false] {
            let fixture = TerminalWindowTestFixture()
            defer { fixture.close() }
            let session = fixture.addTab()
            session.shell = try XCTUnwrap(PTYTask())
            var restored = 0
            var adopted = 0
            let batch = try XCTUnwrap(PTYSessionRestoration.lookup(for: session, orphan: { adopted += $0.count }) { _, _ in
                restored += 1
            })
            session.terminate()
            let timer = try XCTUnwrap(session.swiftState.terminationUndoTimer)
            batch.receive([["id": 7]: Attachment()])
            XCTAssertEqual(restored + adopted, 0)
            if revive {
                XCTAssertTrue(session.revive())
                iTermController.sharedInstance()?.removeSession(fromRestorableSessions: session)
                fixture.terminal.addRevivedSession(session)
            }
            timer.fire()
            XCTAssertEqual(restored, revive ? 1 : 0)
            XCTAssertEqual(adopted, revive ? 0 : 1)
        }
    }

    func testJobAttachmentPreservesServerIdentifierManagerQueueAndResult() throws {
        let manager = ReconnectingManager(queue: .main, pool: .shared)
        let result = JobResult()
        let identifier = ["Type": "multiserver", "Version": 1, "Socket": 3, "Child PID": 314] as [AnyHashable: Any]
        var requestedQueue: DispatchQueue?
        var received: RestorationAttachments?
        PTYSession.openJobAttachment(for: identifier, makeManager: { queue in
            requestedQueue = queue
            return manager
        }, completion: { received = $0 })
        XCTAssertNil(received)
        XCTAssertEqual(manager.socketNumber, 3)
        XCTAssertEqual(manager.launchID, 0)
        XCTAssertEqual(manager.pid, 314)
        let reply = try XCTUnwrap(manager.reply)
        manager.reply = nil
        reply(result)
        // Production uses the dictionary decoded from disk as an Objective-C dictionary key.
        let objcMap = try XCTUnwrap(received) as NSDictionary
        let restored = try XCTUnwrap(objcMap[identifier as NSDictionary] as? iTermPartialAttachment)
        XCTAssertTrue(restored.jobManager === manager)
        XCTAssertTrue(restored.partialResult === result)
        XCTAssertTrue(restored.queue === requestedQueue)

        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let task = try XCTUnwrap(AttachingTask())
        session.shell = task
        XCTAssertTrue(session.finishAttaching(nil).isEmpty)
        XCTAssertEqual(session.finishAttaching(restored), [.attached, .registered])
        XCTAssertTrue(task.received.jobManager === manager)
        XCTAssertTrue(task.received.partialResult === result)
        XCTAssertTrue(task.received.queue === requestedQueue)

        let duplicate = try XCTUnwrap(PTYSession(synthetic: false))
        let secondTask = try XCTUnwrap(AttachingTask())
        duplicate.shell = secondTask
        XCTAssertTrue(duplicate.finishAttaching(restored).isEmpty)
        XCTAssertNil(secondTask.received.jobManager)
    }

    func testLaunchIdentitySurvivesPropertyListAndAttachmentRoundTrip() throws {
        for nonce in [UInt64(1), 0x8000000000001234, UInt64.max] {
            let fields = try XCTUnwrap(MultiServerJobManager.restorationIdentifier(socket: 7, pid: 321,
                                                                                        launchID: nonce))
            let data = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            let record = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            let manager = ReconnectingManager(queue: .main, pool: .shared)
            PTYSession.openJobAttachment(for: record, makeManager: { _ in manager }) { _ in }
            XCTAssertEqual(manager.socketNumber, 7)
            XCTAssertEqual(manager.pid, 321)
            XCTAssertEqual(manager.launchID, nonce)
            manager.reply = nil
        }
    }

    func testDamagedIdentityNeverDowngradesToAPIDOnlyLookup() throws {
        let identity = try XCTUnwrap(MultiServerJobIdentity(socket: 2, pid: 41, launchID: 77))
        var fields = identity.restorationIdentifier
        fields["Launch ID"] = nil
        XCTAssertNil(MultiServerJobIdentity(restorationIdentifier: fields))
        for bad in ["0000000000000000", "xyz", "+000000000000001", "ffffffffffffffff0", 77] as [Any] {
            fields["Launch ID"] = bad
            XCTAssertNil(MultiServerJobIdentity(restorationIdentifier: fields))
        }
        fields = identity.restorationIdentifier
        fields["Version"] = 1
        XCTAssertNil(MultiServerJobIdentity(restorationIdentifier: fields))
        for bad in [true, -1, 0, 1.5, "2", UInt64.max, Int64(Int32.max) + 1] as [Any] {
            fields = identity.restorationIdentifier
            fields["Socket"] = bad
            XCTAssertNil(MultiServerJobIdentity(restorationIdentifier: fields))
            fields = identity.restorationIdentifier
            fields["Child PID"] = bad
            XCTAssertNil(MultiServerJobIdentity(restorationIdentifier: fields))
        }
    }

    func testUnsupportedServerIdentifierCompletesWithoutOpeningAManager() {
        let identifier: [AnyHashable: Any] = ["Type": "multiserver", "Version": 100, "Socket": 3, "Child PID": 314]
        var calls = 0
        PTYSession.openJobAttachment(for: identifier, makeManager: { _ in
            XCTFail("An unsupported identifier must never open a connection")
            return nil
        }, completion: { results in
            XCTAssertTrue(results.isEmpty)
            calls += 1
        })
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testSlowSplitCannotHoldBackItsSiblingOrDuplicateAReplayJob() async throws {
        let first: PTYTab.Arrangement = [SESSION_ARRANGEMENT_SERVER_DICT: ["pid": 1]]
        let replay: PTYTab.Arrangement = [SESSION_ARRANGEMENT_LIVE_SESSION: first]
        let second: PTYTab.Arrangement = [SESSION_ARRANGEMENT_SERVER_PID: 2]
        let tab: PTYTab.Arrangement = [TAB_ARRANGEMENT_ROOT: [
            TAB_ARRANGEMENT_VIEW_TYPE: VIEW_TYPE_SPLITTER,
            SUBVIEWS: [replay, first, second].map { [TAB_ARRANGEMENT_SESSION: $0] }
        ] as PTYTab.Arrangement]
        var replies = [Int: (RestorationAttachments) -> Void]()
        var completions = 0
        let fast = Attachment()
        let slow = Attachment()
        let late = expectation(description: "Only the slow pane reaches the orphan adopter")
        let batch = RestorationAttachmentBatch.collect(tabs: [tab], open: { server, reply in
            if let pid = (server.key["pid"] ?? server.key[SESSION_ARRANGEMENT_SERVER_PID]) as? Int {
                XCTAssertNil(replies.updateValue(reply, forKey: pid))
            }
        }, completion: { results in
            completions += 1
            XCTAssertEqual(results.count, 1)
            XCTAssertTrue(results[["pid": 1]] as? Attachment === fast)
        }, late: { results in
            XCTAssertTrue(results.first as? Attachment === slow)
            late.fulfill()
        })
        XCTAssertEqual(replies.count, 2)
        try XCTUnwrap(replies[1])([["pid": 1]: fast])
        // Both replies and the simulated deadline use the same serial queue.
        DispatchQueue.main.async { batch.finish() }
        try XCTUnwrap(replies[2])([[SESSION_ARRANGEMENT_SERVER_PID: 2]: slow])
        await fulfillment(of: [late], timeout: 5)
        XCTAssertEqual(completions, 1)
    }

    func testTimeoutDeliversOnlyReadyAttachmentsAndForwardsEveryLatePane() {
        let first = Attachment()
        let lateFirst = Attachment()
        let lateSecond = Attachment()
        let identifier: NSDictionary = ["pid": 1]
        var deliveries = [RestorationAttachments]()
        var orphans = [[iTermPartialAttachment]]()
        let batch = RestorationAttachmentBatch(count: 3, completion: { deliveries.append($0) },
                                                late: { orphans.append($0) })
        batch.receive([identifier: first])
        batch.finish() // deadline
        batch.receive([identifier: lateFirst])
        batch.receive([["pid": 2]: lateSecond])
        batch.finish() // all tabs eventually returned
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertTrue(deliveries.first?[["pid": 1]] as? Attachment === first)
        XCTAssertEqual(orphans.count, 2)
        XCTAssertTrue(orphans.first?.first as? Attachment === lateFirst)
        XCTAssertTrue(orphans.last?.first as? Attachment === lateSecond)
    }

    func testAllPanesArriveBeforeDeadlineAndEqualIdentifiersMerge() {
        let first = Attachment()
        let replacement = Attachment()
        var deliveries = [RestorationAttachments]()
        let batch = RestorationAttachmentBatch(count: 2, completion: { deliveries.append($0) },
                                                late: { _ in XCTFail("No tab arrived late") })
        batch.receive([["pid": 1]: first])
        batch.receive([["pid": 1]: replacement, ["pid": 2]: first])
        XCTAssertEqual(deliveries.count, 1, "The last pane must finish restoration immediately")
        batch.finish()
        XCTAssertEqual(deliveries.count, 1)
        XCTAssertEqual(deliveries.first?.count, 2)
        XCTAssertTrue(deliveries.first?[["pid": 1]] as? Attachment === replacement)
    }

    func testLayoutsWithoutReattachableJobsCompleteOnMain() {
        let skipped = [TAB_ARRANGEMENT_SESSION: [SESSION_ARRANGEMENT_TMUX_PANE: 0]]
        let invalid = [TAB_ARRANGEMENT_SESSION: [SESSION_ARRANGEMENT_SERVER_DICT: ["type": "unknown"]]]
        let split: PTYTab.Arrangement = [TAB_ARRANGEMENT_VIEW_TYPE: VIEW_TYPE_SPLITTER, SUBVIEWS: [skipped, invalid]]
        let layouts: [PTYTab.Arrangement] = [[:], [TAB_ARRANGEMENT_ROOT: skipped], [TAB_ARRANGEMENT_ROOT: split]]
        let restored = expectation(description: "Every tab completes once")
        restored.expectedFulfillmentCount = layouts.count
        for layout in layouts {
            RestorationAttachmentBatch.collect(tabs: [layout], open: { server, callback in
                guard case .shared(let fields) = server else { return XCTFail("Unexpected dedicated job") }
                PTYSession.openJobAttachment(for: fields, makeManager: { _ in
                    XCTFail("Skipped and invalid records cannot open connections")
                    return nil
                }, completion: callback)
            }, completion: { results in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertTrue(results.isEmpty)
                restored.fulfill()
            }, late: { _ in XCTFail("No late jobs") })
        }
        wait(for: [restored], timeout: 5)
    }

    func testSessionMapRequiresEveryLeafAndSupportsLegacyIdentifiers() throws {
        let first = try XCTUnwrap(PTYSession(synthetic: true))
        let second = try XCTUnwrap(PTYSession(synthetic: true))
        func layout(_ ids: [PTYTab.Arrangement]) -> PTYTab.Arrangement {
            [TAB_ARRANGEMENT_ROOT: [TAB_ARRANGEMENT_VIEW_TYPE: VIEW_TYPE_SPLITTER, SUBVIEWS: ids]]
        }
        let legacy = [TAB_ARRANGEMENT_SESSION: [SESSION_UNIQUE_ID: first.guid]]
        let modern = [TAB_ARRANGEMENT_SESSION: [SESSION_ARRANGEMENT_GUID: second.guid]]
        let nested = [TAB_ARRANGEMENT_VIEW_TYPE: VIEW_TYPE_SPLITTER, SUBVIEWS: [legacy, modern]] as PTYTab.Arrangement
        let saved = layout([nested, legacy])
        let map = try XCTUnwrap(PTYTab.sessionMap(withArrangement: saved, sessions: [second, first, first]))
        XCTAssertEqual(map.count, 2)
        XCTAssertTrue(map[first.guid] === first)
        XCTAssertTrue(map[second.guid] === second)
        XCTAssertNil(PTYTab.sessionMap(withArrangement: saved, sessions: [first]))
        XCTAssertNil(PTYTab.sessionMap(withArrangement: layout([legacy, [:]]), sessions: [first]))
        XCTAssertNil(PTYTab.sessionMap(withArrangement: [:], sessions: [first]))
        XCTAssertNil(PTYSession.guid(inArrangement: [SESSION_ARRANGEMENT_GUID: 42]))
        XCTAssertEqual(PTYTab.sessionMap(withArrangement: layout([]), sessions: [first])?.count, 0)
    }

    func testRegistrationKeepsLatestContentsUntilStartupCleanup() {
        let id = UUID().uuidString
        let first: NSDictionary = ["generation": 1]
        let latest: NSDictionary = ["generation": 2]
        PTYSession.registerSession(inArrangement: [SESSION_ARRANGEMENT_GUID: id, SESSION_ARRANGEMENT_CONTENTS: first])
        XCTAssertEqual(PTYSession.registeredContents(forGUID: id), first)
        PTYSession.registerSession(inArrangement: [SESSION_ARRANGEMENT_GUID: id, SESSION_ARRANGEMENT_CONTENTS: latest])
        PTYSession.registerSession(inArrangement: [SESSION_ARRANGEMENT_GUID: id])
        XCTAssertEqual(PTYSession.registeredContents(forGUID: id), latest)
        PTYSession.removeAllRegisteredSessions()
        XCTAssertNil(PTYSession.registeredContents(forGUID: id))
    }

    func testArrangementFromTmuxParsedLayoutCopiesRequiredAndOptionalFields() {
        let bookmark: [AnyHashable: Any] = [KEY_GUID: "bm-1"]
        let minimalNode: [AnyHashable: Any] = [
            kLayoutDictWidthKey: 80,
            kLayoutDictHeightKey: 24,
            kLayoutDictWindowPaneKey: 7
        ]
        let minimal = PTYSessionArrangementState.arrangementFromTmuxParsedLayout(
            parseNode: minimalNode,
            bookmark: bookmark,
            fontOverrides: nil,
            keyboardMapOverrides: nil
        )
        XCTAssertEqual(minimal["Columns"] as? Int, 80)
        XCTAssertEqual(minimal["Rows"] as? Int, 24)
        XCTAssertEqual(minimal[SESSION_ARRANGEMENT_TMUX_PANE] as? Int, 7)
        XCTAssertEqual(minimal[SESSION_ARRANGEMENT_WORKING_DIRECTORY] as? String, "")
        XCTAssertNil(minimal["Session Hotkey"])
        XCTAssertNil(minimal[SESSION_ARRANGEMENT_FONT_OVERRIDES])
        XCTAssertNil(minimal[SESSION_ARRANGEMENT_KEYBOARD_MAP_OVERRIDES])

        let fullNode: [AnyHashable: Any] = [
            kLayoutDictWidthKey: 120,
            kLayoutDictHeightKey: 40,
            kLayoutDictWindowPaneKey: 3,
            kLayoutDictHotkeyKey: ["k": "v"],
            kLayoutDictHistoryKey: ["h"],
            kLayoutDictAltHistoryKey: ["a"],
            kLayoutDictStateKey: ["s": 1],
            kLayoutDictTabColorKey: "#ff0000"
        ]
        let full = PTYSessionArrangementState.arrangementFromTmuxParsedLayout(
            parseNode: fullNode,
            bookmark: bookmark,
            fontOverrides: [KEY_NORMAL_FONT: "Menlo 12"],
            keyboardMapOverrides: ["x": "y"]
        )
        XCTAssertEqual(full["Columns"] as? Int, 120)
        XCTAssertEqual(full["Rows"] as? Int, 40)
        XCTAssertEqual(full[SESSION_ARRANGEMENT_TMUX_PANE] as? Int, 3)
        XCTAssertEqual((full["Session Hotkey"] as? [String: String])?["k"], "v")
        XCTAssertEqual(full["Tmux History"] as? [String], ["h"])
        XCTAssertEqual(full["Tmux AltHistory"] as? [String], ["a"])
        XCTAssertEqual((full["Tmux State"] as? [String: Int])?["s"], 1)
        XCTAssertEqual(full[SESSION_ARRANGEMENT_TMUX_TAB_COLOR] as? String, "#ff0000")
        XCTAssertEqual((full[SESSION_ARRANGEMENT_FONT_OVERRIDES] as? [String: String])?[KEY_NORMAL_FONT], "Menlo 12")
        XCTAssertEqual((full[SESSION_ARRANGEMENT_KEYBOARD_MAP_OVERRIDES] as? [String: String])?["x"], "y")
    }

    func testLocalePolicySuspiciousNonUTF8AndAllowRememberRules() {
        XCTAssertFalse(PTYSessionLocalePolicy.isSuspiciousNonUTF8Locale(lang: nil, encoding: .utf8))
        XCTAssertFalse(PTYSessionLocalePolicy.isSuspiciousNonUTF8Locale(lang: "en_US.UTF-8", encoding: .utf8))
        XCTAssertTrue(PTYSessionLocalePolicy.isSuspiciousNonUTF8Locale(lang: "C", encoding: .utf8))
        XCTAssertFalse(PTYSessionLocalePolicy.isSuspiciousNonUTF8Locale(lang: "C", encoding: .isoLatin1))

        XCTAssertFalse(PTYSessionLocalePolicy.shouldAllowRemember(isDynamicProfile: true, fromArrangement: false, arrangementName: nil))
        XCTAssertFalse(PTYSessionLocalePolicy.shouldAllowRemember(isDynamicProfile: false, fromArrangement: true, arrangementName: nil))
        XCTAssertTrue(PTYSessionLocalePolicy.shouldAllowRemember(isDynamicProfile: false, fromArrangement: true, arrangementName: "Work"))
        XCTAssertTrue(PTYSessionLocalePolicy.shouldAllowRemember(isDynamicProfile: false, fromArrangement: false, arrangementName: nil))

        XCTAssertEqual(PTYSessionLocalePolicy.utf8MismatchWarningIdentifier(guid: "g1"), "NoSyncUTF8Mismatch_g1")
        XCTAssertEqual(PTYSessionLocalePolicy.utf8MismatchWarningIdentifier(guid: nil), "NoSyncUTF8Mismatch_")
    }

    func testArrangementForChannelIDIncludesAndOmitsWorkingDirectory() {
        let profile: [AnyHashable: Any] = [KEY_GUID: "p1", KEY_NAME: "Test"]
        let withCWD = PTYSessionArrangementState.arrangement(
            forChannelID: "chan-1",
            profile: profile,
            workingDirectory: "/tmp",
            size: VT100GridSizeMake(100, 30)
        )
        XCTAssertEqual(withCWD[PTYSessionArrangementState.Key.columns] as? Int32, 100)
        XCTAssertEqual(withCWD[PTYSessionArrangementState.Key.rows] as? Int32, 30)
        XCTAssertEqual(withCWD[PTYSessionArrangementState.Key.channelID] as? String, "chan-1")
        XCTAssertEqual(withCWD[SESSION_ARRANGEMENT_WORKING_DIRECTORY] as? String, "/tmp")
        XCTAssertEqual((withCWD[SESSION_ARRANGEMENT_BOOKMARK] as? [AnyHashable: Any])?[KEY_GUID] as? String, "p1")

        let withoutCWD = PTYSessionArrangementState.arrangement(
            forChannelID: "chan-2",
            profile: profile,
            workingDirectory: nil,
            size: VT100GridSizeMake(80, 24)
        )
        XCTAssertNil(withoutCWD[SESSION_ARRANGEMENT_WORKING_DIRECTORY])
        XCTAssertEqual(withoutCWD[PTYSessionArrangementState.Key.channelID] as? String, "chan-2")
    }

    func testServerRestorationFieldsGatingAndIdentifierKinds() {
        let pidFields = PTYSessionArrangementState.serverRestorationFields(
            includeContents: true,
            isTmuxClient: false,
            runJobsInServers: true,
            isRestorationPossible: true,
            restorationIdentifier: NSNumber(value: 4242),
            tty: "/dev/ttys001"
        )
        XCTAssertEqual(pidFields.serverPID, NSNumber(value: 4242))
        XCTAssertNil(pidFields.serverDict)
        XCTAssertEqual(pidFields.tty, "/dev/ttys001")

        let dict: NSDictionary = ["host": "local", "id": 7]
        let dictFields = PTYSessionArrangementState.serverRestorationFields(
            includeContents: true,
            isTmuxClient: false,
            runJobsInServers: true,
            isRestorationPossible: true,
            restorationIdentifier: dict,
            tty: "/dev/ttys002"
        )
        XCTAssertNil(dictFields.serverPID)
        XCTAssertEqual(dictFields.serverDict, dict)
        XCTAssertEqual(dictFields.tty, "/dev/ttys002")

        let empty = PTYSessionArrangementState.ServerRestorationFields(serverPID: nil, serverDict: nil, tty: nil)
        XCTAssertEqual(PTYSessionArrangementState.serverRestorationFields(
            includeContents: false, isTmuxClient: false, runJobsInServers: true,
            isRestorationPossible: true, restorationIdentifier: NSNumber(value: 1), tty: "/dev/ttys003"
        ), empty)
        XCTAssertEqual(PTYSessionArrangementState.serverRestorationFields(
            includeContents: true, isTmuxClient: true, runJobsInServers: true,
            isRestorationPossible: true, restorationIdentifier: NSNumber(value: 1), tty: "/dev/ttys003"
        ), empty)
        XCTAssertEqual(PTYSessionArrangementState.serverRestorationFields(
            includeContents: true, isTmuxClient: false, runJobsInServers: false,
            isRestorationPossible: true, restorationIdentifier: NSNumber(value: 1), tty: "/dev/ttys003"
        ), empty)
        XCTAssertEqual(PTYSessionArrangementState.serverRestorationFields(
            includeContents: true, isTmuxClient: false, runJobsInServers: true,
            isRestorationPossible: false, restorationIdentifier: NSNumber(value: 1), tty: "/dev/ttys003"
        ), empty)
    }

    func testTmuxGatewayFieldsGatingAndOptionalDCSID() {
        XCTAssertNil(PTYSessionArrangementState.tmuxGatewayFields(
            includeContents: false, tmuxMode: TMUX_GATEWAY, sessionName: "main", sessionID: 3, dcsID: "dcs"
        ))
        XCTAssertNil(PTYSessionArrangementState.tmuxGatewayFields(
            includeContents: true, tmuxMode: TMUX_NONE, sessionName: "main", sessionID: 3, dcsID: "dcs"
        ))
        XCTAssertNil(PTYSessionArrangementState.tmuxGatewayFields(
            includeContents: true, tmuxMode: TMUX_GATEWAY, sessionName: nil, sessionID: 3, dcsID: "dcs"
        ))
        let withDCS = PTYSessionArrangementState.tmuxGatewayFields(
            includeContents: true, tmuxMode: TMUX_GATEWAY, sessionName: "main", sessionID: 3, dcsID: "dcs-9"
        )
        XCTAssertEqual(withDCS, .init(sessionID: 3, sessionName: "main", dcsID: "dcs-9"))
        let withoutDCS = PTYSessionArrangementState.tmuxGatewayFields(
            includeContents: true, tmuxMode: TMUX_GATEWAY, sessionName: "work", sessionID: 5, dcsID: nil
        )
        XCTAssertEqual(withoutDCS, .init(sessionID: 5, sessionName: "work", dcsID: nil))
    }

    func testShouldExpectPromptMarksLegacyPrecedenceAndFallback() {
        XCTAssertTrue(PTYSessionArrangementState.shouldExpectPromptMarks(in: [
            PTYSessionArrangementState.Key.shellIntegrationEverUsedDeprecated: true,
            PTYSessionArrangementState.Key.shouldExpectPromptMarks: false
        ]))
        XCTAssertFalse(PTYSessionArrangementState.shouldExpectPromptMarks(in: [
            PTYSessionArrangementState.Key.shellIntegrationEverUsedDeprecated: false,
            PTYSessionArrangementState.Key.shouldExpectPromptMarks: true
        ]))
        XCTAssertTrue(PTYSessionArrangementState.shouldExpectPromptMarks(in: [
            PTYSessionArrangementState.Key.shouldExpectPromptMarks: true
        ]))
        XCTAssertFalse(PTYSessionArrangementState.shouldExpectPromptMarks(in: [:]))
    }

    func testHasBrokenArrangementProfileDetection() {
        XCTAssertFalse(PTYSessionArrangementState.hasBrokenArrangementProfile(in: [:]))
        XCTAssertFalse(PTYSessionArrangementState.hasBrokenArrangementProfile(in: [
            SESSION_ARRANGEMENT_BOOKMARK: [KEY_NAME: "Default", KEY_GUID: "abc"]
        ]))
        XCTAssertTrue(PTYSessionArrangementState.hasBrokenArrangementProfile(in: [
            SESSION_ARRANGEMENT_BOOKMARK: [KEY_NAME: "Default"]
        ]))
        XCTAssertTrue(PTYSessionArrangementState.hasBrokenArrangementProfile(in: [
            SESSION_ARRANGEMENT_BOOKMARK: [KEY_GUID: "abc"]
        ]))
    }

    func testSavedGridSizeClampsToAtLeastOne() {
        let missing = PTYSessionArrangementState.savedGridSize(from: [:])
        XCTAssertEqual(missing.width, 1)
        XCTAssertEqual(missing.height, 1)

        let zeroOrNegative = PTYSessionArrangementState.savedGridSize(from: [
            PTYSessionArrangementState.Key.columns: -5,
            PTYSessionArrangementState.Key.rows: 0
        ])
        XCTAssertEqual(zeroOrNegative.width, 1)
        XCTAssertEqual(zeroOrNegative.height, 1)

        let valid = PTYSessionArrangementState.savedGridSize(from: [
            PTYSessionArrangementState.Key.columns: 132,
            PTYSessionArrangementState.Key.rows: 43
        ])
        XCTAssertEqual(valid.width, 132)
        XCTAssertEqual(valid.height, 43)
    }

    func testShouldRegisterWorkgroupRestorationRespectsArchiveFlag() {
        XCTAssertTrue(PTYSessionArrangementState.shouldRegisterWorkgroupRestoration(workgroupState: ["id": "wg"], isArchive: false))
        XCTAssertFalse(PTYSessionArrangementState.shouldRegisterWorkgroupRestoration(workgroupState: ["id": "wg"], isArchive: true))
        XCTAssertFalse(PTYSessionArrangementState.shouldRegisterWorkgroupRestoration(workgroupState: nil, isArchive: false))
        XCTAssertFalse(PTYSessionArrangementState.shouldRegisterWorkgroupRestoration(workgroupState: "invalid", isArchive: false))
    }

    func testReconnectionInfosDecodingAndMalformedEntries() {
        XCTAssertNil(PTYSessionArrangementState.reconnectionInfos(from: [:]))
        let validInfo = SSHReconnectionInfoObjC(SSHReconnectionInfo(sshargs: "user@host", initialDirectory: "/srv", boolargs: "-t"))
        let decoded = PTYSessionArrangementState.reconnectionInfos(from: [
            PTYSessionArrangementState.Key.pendingJumps: [validInfo.serialized, Data("bad".utf8), "not-data"]
        ])
        XCTAssertEqual(decoded?.count, 1)
        XCTAssertEqual(decoded?.first?.sshargs, "user@host")
        XCTAssertEqual(decoded?.first?.initialDirectory, "/srv")
        XCTAssertEqual(decoded?.first?.boolargs, "-t")
        XCTAssertEqual(PTYSessionArrangementState.reconnectionInfos(from: [
            PTYSessionArrangementState.Key.pendingJumps: "not-an-array"
        ])?.count, 0)
    }

    @MainActor
    func testEncodeArrangementIncludesCoreMetadataAndPromptMarkFlag() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let profile: [AnyHashable: Any] = [KEY_GUID: "test-guid", KEY_NAME: "Test Profile"]
        session.profile = profile
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        let ok = PTYSessionArrangementState.encodeArrangement(
            of: session,
            includeContents: false,
            encoder: encoder,
            replacementProfile: nil,
            saveProgram: false,
            pendingJumps: nil,
            options: nil
        )
        XCTAssertTrue(ok)
        let dict = encoder.mutableDictionary
        XCTAssertEqual(dict[PTYSessionArrangementState.Key.columns] as? Int32, session.screen.width())
        XCTAssertEqual(dict[PTYSessionArrangementState.Key.rows] as? Int32, session.screen.height())
        XCTAssertEqual(dict[SESSION_ARRANGEMENT_GUID] as? String, session.guid)
        XCTAssertEqual(dict[SESSION_ARRANGEMENT_STABLE_ID] as? String, session.stableID)
        XCTAssertEqual((dict[SESSION_ARRANGEMENT_BOOKMARK] as? [AnyHashable: Any])?[KEY_GUID] as? String, "test-guid")
        XCTAssertNotNil(dict[PTYSessionArrangementState.Key.shouldExpectPromptMarks])
        XCTAssertNotNil(dict[SESSION_ARRANGEMENT_WORKING_DIRECTORY])
        XCTAssertNil(dict[SESSION_ARRANGEMENT_CONTENTS])
    }
}
