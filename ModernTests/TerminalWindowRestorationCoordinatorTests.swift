//
//  TerminalWindowRestorationCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowRestorationCoordinatorTests: XCTestCase {
    func testWindowRestorationEnabled() {
        XCTAssertTrue(TerminalWindowRestorationCoordinator.windowRestorationEnabled(
            isHotKeyWindow: true,
            openArrangementAtStartup: true,
            openNoWindowsAtStartup: true
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.windowRestorationEnabled(
            isHotKeyWindow: false,
            openArrangementAtStartup: true,
            openNoWindowsAtStartup: false
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.windowRestorationEnabled(
            isHotKeyWindow: false,
            openArrangementAtStartup: false,
            openNoWindowsAtStartup: true
        ))
        XCTAssertTrue(TerminalWindowRestorationCoordinator.windowRestorationEnabled(
            isHotKeyWindow: false,
            openArrangementAtStartup: false,
            openNoWindowsAtStartup: false
        ))
    }

    func testShouldSaveRestorableState() {
        XCTAssertFalse(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: true,
            windowRestorationEnabled: true,
            legacy: true,
            isHotKeyWindow: false,
            allTabsAreTmuxTabs: false
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: false,
            legacy: true,
            isHotKeyWindow: false,
            allTabsAreTmuxTabs: false
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: true,
            legacy: true,
            isHotKeyWindow: true,
            allTabsAreTmuxTabs: false
        ))
        XCTAssertTrue(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: true,
            legacy: false,
            isHotKeyWindow: true,
            allTabsAreTmuxTabs: false
        ))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: true,
            legacy: true,
            isHotKeyWindow: false,
            allTabsAreTmuxTabs: true
        ))
        XCTAssertTrue(TerminalWindowRestorationCoordinator.shouldSaveRestorableState(
            doNotSetRestorableState: false,
            windowRestorationEnabled: true,
            legacy: true,
            isHotKeyWindow: false,
            allTabsAreTmuxTabs: false
        ))
    }

    func testExpurgatedInitialProfileKeepsOnlyAllowedKeys() {
        let profile: [AnyHashable: Any] = [
            KEY_CUSTOM_WINDOW_TITLE: "Work",
            KEY_USE_CUSTOM_WINDOW_TITLE: true,
            KEY_DISABLE_AUTO_FRAME: false,
            KEY_NAME: "Secret Profile Name",
            KEY_COMMAND_LINE: "secret"
        ]
        let expurgated = TerminalWindowRestorationCoordinator.expurgatedInitialProfile(profile)
        XCTAssertEqual(expurgated.count, 3)
        XCTAssertEqual(expurgated[KEY_CUSTOM_WINDOW_TITLE] as? String, "Work")
        XCTAssertEqual(expurgated[KEY_USE_CUSTOM_WINDOW_TITLE] as? Bool, true)
        XCTAssertEqual(expurgated[KEY_DISABLE_AUTO_FRAME] as? Bool, false)
        XCTAssertNil(expurgated[KEY_NAME])
        XCTAssertNil(expurgated[KEY_COMMAND_LINE])
    }

    func testGetAndResetRestorableState() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowRestorationCoordinator(terminal: terminal)
        XCTAssertFalse(coordinator.getAndResetRestorableState())
        coordinator.invalidateRestorableState()
        XCTAssertTrue(coordinator.getAndResetRestorableState())
        XCTAssertFalse(coordinator.getAndResetRestorableState())
        coordinator.invalidate()
        XCTAssertTrue(coordinator.doNotSetRestorableState)
    }

    func testArrangementPassesTest() {
        let session: [AnyHashable: Any] = ["GUID": "abc"]
        let tab: [AnyHashable: Any] = [TAB_ARRANGEMENT_ROOT: [TAB_ARRANGEMENT_SESSION: session]]
        let window: [AnyHashable: Any] = [TERMINAL_ARRANGEMENT_TABS: [tab]]
        XCTAssertTrue(TerminalWindowRestorationCoordinator.arrangement(window) {
            ($0["GUID"] as? String) == "abc"
        })
        XCTAssertFalse(TerminalWindowRestorationCoordinator.arrangement(window) {
            ($0["GUID"] as? String) == "xyz"
        })
    }

    func testWindowIDRejectsMissingDuplicateAndMalformedValues() {
        let saved = "pty-test-0"
        XCTAssertEqual(TerminalWindowRestorationCoordinator.windowID(saved) { _ in false }, saved)
        var ids = Set<String>()
        for original in ["", "pty broken", "window/1", saved] {
            let id = TerminalWindowRestorationCoordinator.windowID(original) { $0 == saved }
            XCTAssertTrue(id.hasPrefix("pty-"))
            XCTAssertNotEqual(id, original)
            XCTAssertTrue(ids.insert(id).inserted)
        }
    }

    func testUnknownAndRetiredWindowTypesRespectTheCurrentTheme() {
        for raw in [-1, 3, 999] {
            let geometry = WindowArrangementGeometry(arrangement: [TERMINAL_ARRANGEMENT_WINDOW_TYPE: raw])
            XCTAssertEqual(geometry.windowType, iTermWindowDefaultType())
        }
    }

    func testMissingDisplayMovesWindowWithoutShrinkingIt() {
        let display = NSRect(x: -1024, y: 0, width: 1024, height: 768)
        let frame = NSRect(x: 100, y: 600, width: 720, height: 600)
        XCTAssertEqual(WindowArrangementGeometry.constrained(frame, to: [display]),
                       NSRect(x: -720, y: 168, width: 720, height: 600))
        XCTAssertEqual(WindowArrangementGeometry.constrained(frame, to: []), frame)
        let oversized = NSRect(x: -9999, y: 100, width: 1400, height: 1000)
        XCTAssertEqual(WindowArrangementGeometry.constrained(oversized, to: [display]),
                       NSRect(origin: display.origin, size: oversized.size))
    }

    func testArchiveOpensOnlyAnExitedPaneWithoutStartingAJob() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let original = try XCTUnwrap(terminal.currentSession())
        let tab = try XCTUnwrap(terminal.currentTab()?.arrangement())
        let archive: PTYTab.Arrangement = [TERMINAL_ARRANGEMENT_ARCHIVE: [:], TERMINAL_ARRANGEMENT_TABS: [tab]]
        let done = expectation(description: "Archive bypassed daemon lookup")
        terminal.openPartialAttachments(forArrangement: archive, timeout: { _ in
            XCTFail("An archive cannot produce orphan jobs")
        }, completion: { connections in
            XCTAssertTrue(connections.isEmpty)
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
        XCTAssertTrue(terminal.restoreSavedTabs(archive, named: nil, sessions: nil,
                                               partialAttachments: nil, largeContentProvider: nil))
        let pane = try XCTUnwrap(terminal.tabs()?.last?.activeSession)
        XCTAssertFalse(original === pane)
        XCTAssertTrue(pane.isArchive)
        XCTAssertEqual((pane.shell.delegate as? PTYSessionLifecycle)?.startup, .snapshot)
        XCTAssertTrue(pane.exited)
        XCTAssertLessThanOrEqual(pane.shell.pid, 0)
        XCTAssertFalse(original.exited)
    }

    func testUndoCannotClaimTheSameLivePaneInTwoTabs() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        let tab = try XCTUnwrap(fixture.terminal.currentTab()?.arrangement())
        let single: PTYTab.Arrangement = [TERMINAL_ARRANGEMENT_TABS: [tab]]
        XCTAssertNotNil(TerminalWindowTabRestoration(single, sessions: [pane]))
        XCTAssertNil(TerminalWindowTabRestoration(single, sessions: []))
        XCTAssertNil(TerminalWindowTabRestoration([TERMINAL_ARRANGEMENT_TABS: [tab, tab]], sessions: [pane]))
        let invalid: PTYTab.Arrangement = [TERMINAL_ARRANGEMENT_TABS: [tab, [:]]]
        XCTAssertFalse(fixture.terminal.restoreSavedTabs(invalid, named: nil, sessions: nil,
                                                        partialAttachments: nil, largeContentProvider: nil))
        XCTAssertEqual(fixture.terminal.numberOfTabs(), 1)
        XCTAssertTrue(fixture.terminal.currentSession() === pane)
    }

    func testSavedTabsCannotAdoptTheSameSessionIdentity() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let first = try XCTUnwrap(fixture.terminal.currentTab()?.arrangement())
        fixture.addTab()
        let second = try XCTUnwrap(fixture.terminal.currentTab()?.arrangement())
        var duplicate = first
        duplicate[TAB_GUID] = UUID().uuidString
        XCTAssertNotNil(TerminalWindowTabRestoration([TERMINAL_ARRANGEMENT_TABS: [first, second]], sessions: nil))
        XCTAssertNil(TerminalWindowTabRestoration([TERMINAL_ARRANGEMENT_TABS: [first, duplicate]], sessions: nil))
    }

    func testMissingHotkeyProfileDoesNotConsumeUndo() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = fixture.addTab()
        fixture.terminal.closeSessionWithoutConfirmation(session)
        let timer = try XCTUnwrap(session.swiftState.terminationUndoTimer)
        defer { timer.fire() }
        let arrangement: PTYTab.Arrangement = [TERMINAL_ARRANGEMENT_IS_HOTKEY_WINDOW: true,
                                               "Hotkey Profile GUID": UUID().uuidString]
        XCTAssertNil(TerminalWindowRestorationCoordinator.window(arrangement: arrangement, named: nil,
                                                                sessions: [session], forceOpeningHotKeyWindow: true))
        XCTAssertTrue(timer.isValid)
        XCTAssertTrue(session.shell.paused)
        XCTAssertTrue(session.exited)
    }

    func testUndoTabKeepsItsOriginalSessionAndOrderAndCannotRunTwice() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let predecessor = try XCTUnwrap(terminal.currentTab())
        let session = fixture.addTab()
        let task = session.shell
        let tab = try XCTUnwrap(terminal.currentTab())
        let arrangement = try XCTUnwrap(tab.arrangement())
        let id = tab.uniqueId
        let last = fixture.addTab()
        terminal.close(tab)
        XCTAssertEqual(terminal.numberOfTabs(), 2)
        defer { iTermController.sharedInstance()?.removeSession(fromRestorableSessions: session) }
        let predecessors = [NSNumber(value: predecessor.uniqueId), NSNumber(value: -1)]
        for _ in 0..<2 {
            terminal.restoreClosedTab(arrangement, uniqueId: id, sessions: [session], predecessors: predecessors)
            let tabs = try XCTUnwrap(terminal.tabs())
            XCTAssertEqual(tabs.count, 3)
            guard tabs.count == 3 else { return }
            XCTAssertTrue(tabs[0] === predecessor)
            XCTAssertEqual(tabs[1].uniqueId, id)
            XCTAssertTrue(tabs[1].activeSession === session)
            XCTAssertTrue(session.shell === task)
            XCTAssertTrue(tabs[2].activeSession === last)
        }
    }

    func testUndoWithNewSplitPreservesAddedPaneAndRecoversClosedOneSeparately() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let tab = try XCTUnwrap(terminal.currentTab())
        let original = try XCTUnwrap(tab.activeSession)
        let closed = fixture.split(original, vertically: true)
        let layout = try XCTUnwrap(tab.arrangement())
        terminal.closeSessionWithoutConfirmation(closed)
        defer { iTermController.sharedInstance()?.removeSession(fromRestorableSessions: closed) }
        let added = fixture.split(original, vertically: false)
        terminal.restorePanes(in: tab, arrangement: layout, sessions: [closed], revive: true)
        XCTAssertEqual(terminal.numberOfTabs(), 2)
        XCTAssertTrue(tab.sessions().contains { $0 === added })
        XCTAssertTrue(tab.sessions().contains { $0 === original })
        XCTAssertTrue(terminal.currentSession() === closed)
    }

    func testExpiredPaneDoesNotReplaceTheRemainingSessionWithANewJob() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let surviving = fixture.addTab()
        let expired = fixture.split(surviving, vertically: true)
        let tab = try XCTUnwrap(terminal.currentTab())
        let task = surviving.shell
        terminal.close(tab)
        XCTAssertEqual(terminal.numberOfTabs(), 1)
        defer { iTermController.sharedInstance()?.removeSession(fromRestorableSessions: surviving) }
        try XCTUnwrap(expired.swiftState.terminationUndoTimer).fire()
        let entry = try XCTUnwrap(iTermController.sharedInstance()?.popRestorableSession())
        XCTAssertEqual(entry.group, .kiTermRestorableSessionGroupTab)
        XCTAssertEqual(entry.tabUniqueId, tab.uniqueId)
        XCTAssertEqual(entry.sessions.count, 1)
        guard entry.sessions.first === surviving else { return XCTFail("Lost surviving pane") }
        terminal.restoreClosedTab(entry.arrangement, uniqueId: entry.tabUniqueId, sessions: entry.sessions,
                                  predecessors: entry.predecessors)
        XCTAssertEqual(terminal.numberOfTabs(), 2)
        XCTAssertTrue(terminal.currentSession() === surviving)
        XCTAssertTrue(surviving.shell === task)
        XCTAssertNil(expired.textview)
    }

    func testUndoIntoMaximizedTabReattachesEveryPaneAndKeepsFocus() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let tab = try XCTUnwrap(terminal.currentTab())
        let left = try XCTUnwrap(tab.activeSession)
        let right = fixture.split(left, vertically: true)
        let closed = fixture.split(right, vertically: false)
        let layout = try XCTUnwrap(tab.arrangement())
        terminal.closeSessionWithoutConfirmation(closed)
        defer { iTermController.sharedInstance()?.removeSession(fromRestorableSessions: closed) }
        let active = try XCTUnwrap(tab.activeSession)
        tab.maximize()
        XCTAssertTrue(tab.isMaximized)
        terminal.restorePanes(in: tab, arrangement: layout, sessions: [closed], revive: true)
        XCTAssertFalse(tab.isMaximized)
        XCTAssertTrue(tab.activeSession === active)
        XCTAssertEqual(Set(tab.sessions().map(ObjectIdentifier.init)), Set([left, right, closed].map(ObjectIdentifier.init)))
        for pane in [left, right, closed] {
            XCTAssertTrue(pane.view?.window === fixture.window)
        }
    }

    func testWindowUndoKeepsIntactSplitWhenAnotherTabPartiallyExpired() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let surviving = fixture.addTab()
        let expired = fixture.split(surviving, vertically: true)
        let firstTab = try XCTUnwrap(terminal.currentTab())
        let left = fixture.addTab()
        let right = fixture.split(left, vertically: true)
        let selectedTab = try XCTUnwrap(terminal.currentTab())
        let originalTask = left.shell
        let originalView = try XCTUnwrap(right.view)
        var layout = try XCTUnwrap(terminal.arrangement())
        layout[TERMINAL_ARRANGEMENT_TABS] = [try XCTUnwrap(firstTab.arrangement()),
                                             try XCTUnwrap(selectedTab.arrangement())]
        layout[TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX] = 1
        let sessions = [expired, surviving, right, left]
        terminal.close(firstTab)
        terminal.close(selectedTab)
        XCTAssertEqual(terminal.numberOfTabs(), 1)
        defer {
            for pane in sessions {
                iTermController.sharedInstance()?.removeSession(fromRestorableSessions: pane)
            }
        }
        try XCTUnwrap(expired.swiftState.terminationUndoTimer).fire()
        let restored = try XCTUnwrap(TerminalWindowRestorationCoordinator.window(
            arrangement: layout, named: nil, sessions: sessions, forceOpeningHotKeyWindow: false))
        defer { restored.close() }
        XCTAssertEqual(restored.numberOfTabs(), 2)
        XCTAssertEqual(Set((restored.allSessions() ?? []).map(ObjectIdentifier.init)),
                       Set([surviving, left, right].map(ObjectIdentifier.init)))
        let selected = try XCTUnwrap(restored.currentTab())
        XCTAssertEqual(Set((selected.sessions() ?? []).map(ObjectIdentifier.init)),
                       Set([left, right].map(ObjectIdentifier.init)))
        XCTAssertTrue(left.shell === originalTask)
        XCTAssertTrue(right.view === originalView)
        XCTAssertTrue(originalView.window === restored.window)
        XCTAssertNotEqual(terminal.terminalGuid, restored.terminalGuid)
    }

    func testCloseHistoryPrunesIndividualPanesBeforeAndAfterCommit() throws {
        let history = SessionCloseHistory()
        let first = try XCTUnwrap(PTYSession(synthetic: true))
        let last = try XCTUnwrap(PTYSession(synthetic: true))
        let grouped = iTermRestorableSession()
        grouped.sessions = [first, last]
        let nested = iTermRestorableSession()
        let stopped = try XCTUnwrap(PTYSession(synthetic: true))
        nested.sessions = [stopped]
        history.begin(grouped)
        history.begin(nested)
        history.removeSession(stopped)
        XCTAssertTrue(history.current === nested)
        history.commit()
        XCTAssertTrue(history.current === grouped)
        history.add(grouped)
        history.removeSession(first)
        history.commit()
        XCTAssertNil(history.current)
        XCTAssertTrue(history.canUndo)
        let atShutdown = history.sessions
        XCTAssertEqual(atShutdown.count, 1)
        XCTAssertTrue(atShutdown.first === last)
        history.removeSession(last)
        XCTAssertTrue(atShutdown.first === last)
        XCTAssertFalse(history.canUndo)
        XCTAssertNil(history.pop())
    }

    func testClosingWindowPreservesUndoEntryUntilLastPaneExpires() throws {
        let fixture = TerminalWindowTestFixture()
        let terminal = fixture.terminal
        let surviving = try XCTUnwrap(terminal.currentSession())
        let expiring = fixture.split(surviving, vertically: true)
        let other = fixture.addTab()
        let guid = terminal.terminalGuid
        fixture.close()
        try XCTUnwrap(expiring.swiftState.terminationUndoTimer).fire()
        let entry = try XCTUnwrap(iTermController.sharedInstance()?.popRestorableSession())
        XCTAssertEqual(entry.group, .kiTermRestorableSessionGroupWindow)
        XCTAssertEqual(entry.terminalGuid, guid)
        let expected = Set([surviving, other].map(ObjectIdentifier.init))
        guard Set(entry.sessions.map(ObjectIdentifier.init)) == expected else {
            return XCTFail("Window undo must keep both remaining jobs")
        }
        let restored = try XCTUnwrap(TerminalWindowRestorationCoordinator.window(
            arrangement: entry.arrangement, named: nil, sessions: entry.sessions, forceOpeningHotKeyWindow: true))
        defer { restored.close() }
        XCTAssertEqual(Set((restored.allSessions() ?? []).map(ObjectIdentifier.init)), expected)
        XCTAssertFalse(surviving.exited)
        XCTAssertFalse(other.exited)
    }

    func testSupersededDecodeCannotOpenTabsOrClearTheNewPendingFlag() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let coordinator = TerminalWindowRestorationCoordinator(terminal: terminal)
        let layout = try XCTUnwrap(terminal.arrangement())
        let completed = expectation(description: "Superseded decode completes once")
        terminal.restorableStateDecodePending = true
        coordinator.asyncRestoreArrangement(layout, timeout: { _ in XCTFail() },
                                            largeContentProvider: nil) { completed.fulfill() }
        // Replace this request before its attachment results reach the main queue.
        coordinator.restoreArrangement(nil)
        XCTAssertFalse(terminal.restorableStateDecodePending)
        terminal.restorableStateDecodePending = true
        defer { terminal.restorableStateDecodePending = false }
        wait(for: [completed], timeout: 5)
        XCTAssertTrue(terminal.restorableStateDecodePending)
        XCTAssertEqual(terminal.numberOfTabs(), 1)
    }

    func testInvalidRestorationClearsPendingFlagAndCompletesOnce() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowRestorationCoordinator(terminal: terminal)
        terminal.restorableStateDecodePending = true
        var completions = 0
        coordinator.asyncRestoreArrangement([TERMINAL_ARRANGEMENT_TABS: []], timeout: { _ in XCTFail() },
                                            largeContentProvider: nil) { completions += 1 }
        XCTAssertFalse(terminal.restorableStateDecodePending)
        XCTAssertEqual(completions, 1)
    }

    func testDuplicateSessionPolicyLocalWorkingDirectoryDivorcesProfile() {
        let base: [AnyHashable: Any] = [KEY_GUID: "orig-guid"]
        let result = TerminalWindowDuplicateSessionPolicy.duplicatedProfile(
            from: base,
            hasSSHIdentity: false,
            sshSequence: [],
            scopePath: nil,
            currentLocalWorkingDirectory: "/tmp/work",
            isDivorced: false,
            uuidGenerator: { "new-guid" }
        )
        XCTAssertNil(result.pendingJumps)
        XCTAssertEqual(result.profile[KEY_CUSTOM_DIRECTORY] as? String, "Yes")
        XCTAssertEqual(result.profile[KEY_WORKING_DIRECTORY] as? String, "/tmp/work")
        XCTAssertEqual(result.profile[KEY_ORIGINAL_GUID] as? String, "orig-guid")
        XCTAssertEqual(result.profile[KEY_GUID] as? String, "new-guid")
    }

    func testDuplicateSessionPolicySSHIntegrationAndEmptySequenceDoesNotCrash() {
        let base: [AnyHashable: Any] = [KEY_GUID: "ssh-guid"]
        let result = TerminalWindowDuplicateSessionPolicy.duplicatedProfile(
            from: base,
            hasSSHIdentity: true,
            sshSequence: [],
            scopePath: "/home/alice",
            currentLocalWorkingDirectory: nil,
            isDivorced: false,
            uuidGenerator: { "dup-guid" }
        )
        XCTAssertEqual(result.pendingJumps?.count, 0)
        XCTAssertEqual(result.profile[KEY_CUSTOM_DIRECTORY] as? String, kProfilePreferenceInitialDirectoryCustomValue)
        XCTAssertEqual(result.profile[KEY_WORKING_DIRECTORY] as? String, "/home/alice")
        XCTAssertEqual(result.profile[KEY_GUID] as? String, "dup-guid")
    }

    func testDuplicateSessionPolicyUnchangedNonDivorcedKeepsOriginalGUID() {
        let base: [AnyHashable: Any] = [KEY_GUID: "same-guid"]
        let result = TerminalWindowDuplicateSessionPolicy.duplicatedProfile(
            from: base,
            hasSSHIdentity: false,
            sshSequence: [],
            scopePath: nil,
            currentLocalWorkingDirectory: nil,
            isDivorced: false,
            uuidGenerator: { "unused-guid" }
        )
        XCTAssertEqual(result.profile[KEY_GUID] as? String, "same-guid")
        XCTAssertNil(result.profile[KEY_ORIGINAL_GUID])
    }

    // MARK: - Wave 19

    func testTabCreationPoliciesObjectTypeLayoutLockCommandOverrideAndDirectoryRecycling() {
        XCTAssertEqual(TerminalWindowRestorationCoordinator.tabCreationObjectType(existingTabCount: 0), .windowObject)
        XCTAssertEqual(TerminalWindowRestorationCoordinator.tabCreationObjectType(existingTabCount: 2), .tabObject)

        XCTAssertTrue(TerminalWindowRestorationCoordinator.canCreateTab(layoutLocked: true, objectType: .windowObject))
        XCTAssertFalse(TerminalWindowRestorationCoordinator.canCreateTab(layoutLocked: true, objectType: .tabObject))
        XCTAssertTrue(TerminalWindowRestorationCoordinator.canCreateTab(layoutLocked: false, objectType: .tabObject))

        let base: [AnyHashable: Any] = [KEY_GUID: "g"]
        XCTAssertEqual(TerminalWindowRestorationCoordinator.profileForTabCreation(base, command: nil)[KEY_CUSTOM_COMMAND] as? String, nil)
        let withCmd = TerminalWindowRestorationCoordinator.profileForTabCreation(base, command: "htop")
        XCTAssertEqual(withCmd[KEY_CUSTOM_COMMAND] as? String, kProfilePreferenceCommandTypeCustomValue)
        XCTAssertEqual(withCmd[KEY_COMMAND_LINE] as? String, "htop")

        XCTAssertNil(TerminalWindowRestorationCoordinator.directoryRecyclingSession(currentSession: nil))
    }

    func testSplitPanePoliciesTabColorFocusAndDivorceInheritance() {
        let own = NSColor.red
        let inherited = NSColor.blue
        XCTAssertEqual(TerminalSplitTree.resolvedSplitTabColor(newSessionTabColor: own, inheritedTabColor: inherited), own)
        XCTAssertEqual(TerminalSplitTree.resolvedSplitTabColor(newSessionTabColor: nil, inheritedTabColor: inherited), inherited)
        XCTAssertNil(TerminalSplitTree.resolvedSplitTabColor(newSessionTabColor: nil, inheritedTabColor: nil))

        XCTAssertTrue(TerminalSplitTree.shouldFocusNewSplitPane(isTargetActiveInCurrentTab: true, focusFollowsMouse: false, focusNewSplitPaneWithFocusFollowsMouse: false))
        XCTAssertFalse(TerminalSplitTree.shouldFocusNewSplitPane(isTargetActiveInCurrentTab: true, focusFollowsMouse: true, focusNewSplitPaneWithFocusFollowsMouse: false))
        XCTAssertTrue(TerminalSplitTree.shouldFocusNewSplitPane(isTargetActiveInCurrentTab: true, focusFollowsMouse: true, focusNewSplitPaneWithFocusFollowsMouse: true))
        XCTAssertFalse(TerminalSplitTree.shouldFocusNewSplitPane(isTargetActiveInCurrentTab: false, focusFollowsMouse: false, focusNewSplitPaneWithFocusFollowsMouse: true))

        XCTAssertTrue(TerminalSplitTree.shouldInheritDivorceOnSplit(hasSessionProfileBookmark: true, targetIsDivorced: true))
        XCTAssertFalse(TerminalSplitTree.shouldInheritDivorceOnSplit(hasSessionProfileBookmark: true, targetIsDivorced: false))
        XCTAssertFalse(TerminalSplitTree.shouldInheritDivorceOnSplit(hasSessionProfileBookmark: false, targetIsDivorced: true))
    }

    func testBroadcastCommandPromptSpecAndTargetResolution() throws {
        let clearSpec = PseudoTerminal.broadcastCommandPromptSpec(command: .clear, broadcastCount: 3)
        XCTAssertEqual(clearSpec.action, "Clear")
        XCTAssertEqual(clearSpec.identifier, "NoSyncClearAllBroadcast")
        XCTAssertEqual(clearSpec.actions, ["Clear All", "Clear Current Session Only", "Cancel"])
        XCTAssertTrue(clearSpec.title.contains("3 sessions"))

        let resetSpec = PseudoTerminal.broadcastCommandPromptSpec(command: .reset, broadcastCount: 2)
        XCTAssertEqual(resetSpec.action, "Reset")
        XCTAssertEqual(resetSpec.identifier, "NoSyncResetAllBroadcast")

        let s1 = try XCTUnwrap(PTYSession(synthetic: true))
        let s2 = try XCTUnwrap(PTYSession(synthetic: true))
        XCTAssertEqual(PseudoTerminal.resolvedBroadcastTargets(selection: .kiTermWarningSelection0, broadcastSessions: [s1, s2], currentSession: s1), [s1, s2])
        XCTAssertEqual(PseudoTerminal.resolvedBroadcastTargets(selection: .kiTermWarningSelection1, broadcastSessions: [s1, s2], currentSession: s2), [s2])
        XCTAssertEqual(PseudoTerminal.resolvedBroadcastTargets(selection: .kiTermWarningSelection1, broadcastSessions: [s1, s2], currentSession: nil), [])
        XCTAssertEqual(PseudoTerminal.resolvedBroadcastTargets(selection: .kiTermWarningSelection2, broadcastSessions: [s1, s2], currentSession: s1), [])
    }
}
