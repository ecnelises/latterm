import XCTest
@testable import iTerm2SharedARC

final class iTermPromptOnCloseReasonTests: XCTestCase {
    private func compound() -> PromptOnCloseReason {
        return PromptOnCloseReason.none()
    }

    private func pinned(_ tabNumber: Int32) -> PromptOnCloseReason {
        return PromptOnCloseReason.pinnedTab(tabNumber)
    }

    func testSessionAndTabUseProfilePolicyAndLockState() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.view = SessionView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        let tab = try XCTUnwrap(PTYTab(session: session, parentWindow: nil))
        session.profile = [KEY_NAME: "Test", KEY_PROMPT_CLOSE: PROMPT_ALWAYS]
        XCTAssertEqual(tab.promptOnCloseReason.message, "• The profile “Test” always requires confirmation.\nYou can change this setting in Settings > Profiles > Session")
        session.profile = [KEY_NAME: "Test", KEY_PROMPT_CLOSE: PROMPT_NEVER]
        XCTAssertFalse(tab.promptOnCloseReason.hasReason)
        session.locked = true
        XCTAssertEqual(tab.promptOnCloseReason.message, "• This pane is locked.")
    }

    @MainActor
    func testQuitPromptsForBackgroundSessionsAndHonorsPreferences() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        session.profile = [KEY_NAME: "Build", KEY_PROMPT_CLOSE: PROMPT_NEVER]
        let defaults = SessionQuitPolicy.Preferences(confirmQuit: true, confirmWithoutWindows: false, confirmMultiple: true)
        let quiet = SessionQuitPolicy.Preferences(confirmQuit: false, confirmWithoutWindows: true, confirmMultiple: false)
        func prompt(_ sessions: [PTYSession], _ preferences: SessionQuitPolicy.Preferences,
                    automatic: Bool = false, preserving: Bool = false) -> String? {
            SessionQuitPolicy.confirmation(appName: "TestApp", automatic: automatic, preserving: preserving,
                                           windows: [], background: sessions, preferences: preferences)
        }
        XCTAssertNil(prompt([], defaults))
        XCTAssertNotNil(prompt([], .init(confirmQuit: true, confirmWithoutWindows: true, confirmMultiple: false)))
        XCTAssertNotNil(prompt([session], defaults))
        XCTAssertTrue(try XCTUnwrap(prompt([session], defaults, preserving: true)).contains("TestApp"))
        XCTAssertNil(prompt([session], defaults, automatic: true))
        XCTAssertNil(prompt([session], quiet))
        let other = try XCTUnwrap(PTYSession(synthetic: false))
        other.profile = session.profile
        XCTAssertNotNil(prompt([session, other], defaults, automatic: true))
        XCTAssertNil(prompt([session, other], quiet))
        session.profile = [KEY_NAME: "Build", KEY_PROMPT_CLOSE: PROMPT_ALWAYS]
        XCTAssertNotNil(prompt([session], quiet))
        session.setExitedSilently(true)
        XCTAssertNil(prompt([session], defaults))
        XCTAssertNil(prompt([session], quiet))
        XCTAssertTrue(SessionQuitPolicy.running([session]).isEmpty)
    }

    @MainActor
    func testBackgroundHandoffCountsOneSessionAndProtectsTheLastPane() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        session.profile = [KEY_NAME: "Build", KEY_PROMPT_CLOSE: PROMPT_NEVER]
        let multiple = SessionQuitPolicy.Preferences(confirmQuit: false, confirmWithoutWindows: false, confirmMultiple: true)
        XCTAssertNil(SessionQuitPolicy.confirmation(appName: "TestApp", automatic: false, preserving: false,
                                                     windows: [fixture.terminal], background: [session], preferences: multiple))
        let another = try XCTUnwrap(PTYSession(synthetic: false))
        another.profile = session.profile
        XCTAssertNotNil(SessionQuitPolicy.confirmation(appName: "TestApp", automatic: false, preserving: false,
                                                        windows: [fixture.terminal], background: [another], preferences: multiple))
        guard session.moveToBackground() else { return XCTFail("Cannot detach the last pane") }
        defer {
            iTermBuriedSessions.sharedInstance()?.restore(session)
            let restored = iTermController.sharedInstance()?.terminal(with: session)
            if restored !== fixture.terminal { restored?.window?.close() }
        }
        XCTAssertTrue(SessionQuitPolicy.hasRunningBackgroundSessions)
        XCTAssertFalse(session.exited)
        XCTAssertNil(session.delegate)
        let delegate = try XCTUnwrap(NSApp.delegate)
        XCTAssertEqual(delegate.applicationShouldTerminateAfterLastWindowClosed?(NSApp), false)
    }

    func testJobsAreGroupedByProfileAndSortedBeforePinnedTabs() {
        let reason = compound()
        reason.add(pinned(1))
        reason.add(.profile([KEY_NAME: "Build"], blockedByJobs: ["a", "b", "c", "d"]))
        XCTAssertEqual(reason.message.components(separatedBy: "\n"), [
            "• A session with profile “Build” is running a, b, c, and 1 other job.",
            "You can change this setting in Settings > Profiles > Session", "", "• Tab #1 is pinned."
        ])
    }

    func testNoReasonHasNoReason() {
        XCTAssertFalse(compound().hasReason)
    }

    func testTabIsPinnedHasReasonAndIncludesTabNumber() {
        let reason = pinned(3)
        XCTAssertTrue(reason.hasReason)
        XCTAssertEqual(reason.message, "Tab #3 is pinned.")
    }

    func testCompoundContainsAddedReasonMessage() {
        let c = compound()
        c.add(pinned(7))
        XCTAssertTrue(c.hasReason)
        XCTAssertTrue(c.message.contains("Tab #7 is pinned."))
    }

    func testCompoundListsEveryPinnedTabSeparately() {
        let c = compound()
        c.add(pinned(1))
        c.add(pinned(2))
        c.add(pinned(3))
        XCTAssertTrue(c.message.contains("Tab #1 is pinned."))
        XCTAssertTrue(c.message.contains("Tab #2 is pinned."))
        XCTAssertTrue(c.message.contains("Tab #3 is pinned."))
    }

    func testCompoundDeduplicatesIdenticalMessages() {
        let c = compound()
        c.add(PromptOnCloseReason.sessionIsLocked())
        c.add(PromptOnCloseReason.sessionIsLocked())
        let occurrences = c.message.components(separatedBy: "This pane is locked.").count - 1
        XCTAssertEqual(occurrences, 1)
    }

    func testTabIsPinnedAndSessionIsLockedBothAppear() {
        let c = compound()
        c.add(PromptOnCloseReason.sessionIsLocked())
        c.add(pinned(5))
        XCTAssertTrue(c.message.contains("This pane is locked."))
        XCTAssertTrue(c.message.contains("Tab #5 is pinned."))
    }
}
