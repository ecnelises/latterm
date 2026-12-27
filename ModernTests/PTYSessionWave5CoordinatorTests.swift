//
//  PTYSessionWave5CoordinatorTests.swift
//  ModernTests
//

import Cocoa
import XCTest
@testable import iTerm2SharedARC

final class PTYSessionWave5CoordinatorTests: XCTestCase {
    func testAnnouncementCoordinatorQueueReplaceCompletionAndDismiss() {
        var addedControllers: [iTermAnnouncementViewController] = []
        let coordinator = PTYSessionAnnouncementCoordinator(session: nil) { controller in
            addedControllers.append(controller)
        }

        var firstSelections: [Int32] = []
        let first = iTermAnnouncementViewController.announcement(
            withTitle: "First notice",
            style: .warning,
            withActions: ["OK"]
        ) { selection in
            firstSelections.append(selection)
        }

        coordinator.queueAnnouncement(first, identifier: "id.one")
        XCTAssertTrue(coordinator.hasAnnouncement(withIdentifier: "id.one"))
        XCTAssertTrue(coordinator.announcement(withIdentifier: "id.one") === first)
        XCTAssertEqual(addedControllers.count, 1)

        // Non--2 selection keeps the entry until dismiss (-2) runs.
        first.completion?(0)
        XCTAssertEqual(firstSelections, [0])
        XCTAssertTrue(coordinator.hasAnnouncement(withIdentifier: "id.one"))

        // Queueing a second announcement with the same identifier dismisses the first (-2).
        var secondSelections: [Int32] = []
        let second = iTermAnnouncementViewController.announcement(
            withTitle: "Second notice",
            style: .warning,
            withActions: ["OK"]
        ) { selection in
            secondSelections.append(selection)
        }
        coordinator.queueAnnouncement(second, identifier: "id.one")
        XCTAssertEqual(firstSelections, [0, -2])
        XCTAssertTrue(coordinator.announcement(withIdentifier: "id.one") === second)
        XCTAssertEqual(addedControllers.count, 2)

        coordinator.dismissAnnouncement(withIdentifier: "id.one")
        XCTAssertEqual(secondSelections, [-2])
        XCTAssertFalse(coordinator.hasAnnouncement(withIdentifier: "id.one"))
        XCTAssertNil(coordinator.announcement(withIdentifier: "id.one"))
    }

    private final class BellOutput: NSObject, PTYSessionBellOutput {
        var lastFocusReportDate: Date?
        var lastNonFocusReportingWrite: Date?
        var suppressed = false

        func setSuppressAllOutput(_ suppress: Bool) { suppressed = suppress }
        func offerToTurnOffFocusReporting(_ terminal: VT100Terminal?) {}
    }

    func testVisibleBellOfferSuppressesOutputAndDrainsQueuedBellsOnResume() {
        let suite = "test.bell." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var offers = [iTermAnnouncementViewController]()
        let announcements = PTYSessionAnnouncementCoordinator(session: nil) { offers.append($0) }
        let output = BellOutput()
        var now: TimeInterval = 100
        let bell = PTYSessionBell(output: output, announcements: announcements, defaults: defaults) { now }

        for _ in 0..<250 {
            XCTAssertFalse(bell.shouldIgnore(audible: false, visible: true))
            now += 0.012
        }
        XCTAssertEqual(offers.count, 1)
        offers.first?.completion?(0)
        XCTAssertTrue(output.suppressed)
        bell.didResumeOutput()
        now += 4.9
        XCTAssertTrue(bell.shouldIgnore(audible: true, visible: false))
        now += 0.2
        XCTAssertFalse(bell.shouldIgnore(audible: true, visible: false))
    }

    func testRapidBellsRespectAutomaticSilencingAndRecoverAfterSixtySeconds() {
        let suite = "test.bell." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "NoSyncSilenceAnnoyingBellAutomatically")
        let announcements = PTYSessionAnnouncementCoordinator(session: nil) { _ in XCTFail("Unexpected bell offer") }
        let output = BellOutput()
        var now: TimeInterval = 100
        let bell = PTYSessionBell(output: output, announcements: announcements, defaults: defaults) { now }

        // Multiple BELs in the same sample count as one observation.
        for _ in 0..<250 { XCTAssertFalse(bell.shouldIgnore(audible: true, visible: false)) }
        var silenced = false
        for _ in 0..<250 {
            now += 0.012
            if bell.shouldIgnore(audible: true, visible: false) {
                silenced = true
                break
            }
        }
        XCTAssertTrue(silenced)
        now += 59
        XCTAssertTrue(bell.shouldIgnore(audible: true, visible: false))
        now += 1
        XCTAssertFalse(bell.shouldIgnore(audible: true, visible: false))
    }

    func testFilterPolicySkipAndRefineDecisions() {
        XCTAssertFalse(PTYSessionFilterPolicy.shouldSkipUpdate(
            newFilter: "err",
            currentFilter: "err",
            currentMode: .caseSensitiveSubstring,
            requestedMode: .caseSensitiveSubstring,
            hasActiveAsyncFilter: false
        ))
        XCTAssertTrue(PTYSessionFilterPolicy.shouldSkipUpdate(
            newFilter: "err",
            currentFilter: "err",
            currentMode: .caseSensitiveSubstring,
            requestedMode: .caseSensitiveSubstring,
            hasActiveAsyncFilter: true
        ))
        XCTAssertFalse(PTYSessionFilterPolicy.shouldSkipUpdate(
            newFilter: "err",
            currentFilter: "err",
            currentMode: .caseSensitiveSubstring,
            requestedMode: .caseInsensitiveSubstring,
            hasActiveAsyncFilter: true
        ))
        XCTAssertFalse(PTYSessionFilterPolicy.shouldSkipUpdate(
            newFilter: nil,
            currentFilter: "err",
            currentMode: .caseSensitiveSubstring,
            requestedMode: .caseSensitiveSubstring,
            hasActiveAsyncFilter: true
        ))

        XCTAssertTrue(PTYSessionFilterPolicy.shouldRefine(
            existingMode: .caseInsensitiveSubstring,
            requestedMode: .caseInsensitiveSubstring,
            isRegex: false
        ))
        XCTAssertFalse(PTYSessionFilterPolicy.shouldRefine(
            existingMode: .caseInsensitiveSubstring,
            requestedMode: .caseSensitiveSubstring,
            isRegex: false
        ))
        XCTAssertFalse(PTYSessionFilterPolicy.shouldRefine(
            existingMode: .caseSensitiveRegex,
            requestedMode: .caseSensitiveRegex,
            isRegex: true
        ))
    }

    func testFindCoordinatorSafeStateWithoutViewOrWindow() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let coordinator = PTYSessionFindCoordinator(session: session)
        XCTAssertFalse(coordinator.hasActiveAsyncFilter)
        XCTAssertNil(coordinator.currentFilter)
        XCTAssertFalse(coordinator.canSearch())
        XCTAssertFalse(coordinator.findInProgress())
        XCTAssertEqual(coordinator.findDriverNumberOfSearchResults(), 0)
        XCTAssertEqual(coordinator.findDriverCurrentIndex(), 0)
        XCTAssertTrue(coordinator.findDriverSearchEngine() === session.screen.searchEngine())
    }

    func testUserOpeningFindHidesFilterOnlyWhenPanelWasClosed() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let view = FindPanelView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
        session.view = view
        let original = try XCTUnwrap(view.findDriver)
        let controller = try XCTUnwrap(original.viewController)
        let driver = try XCTUnwrap(FilterVisibilityDriver(viewController: controller,
                                                          filterViewController: original.filterViewController))
        view.recordingDriver = driver
        controller.view.isHidden = true

        session.userInitiatedShowFindPanel()
        XCTAssertTrue(controller.searchIsVisible)
        XCTAssertEqual(driver.filterHiddenRequests, [true])

        session.userInitiatedShowFindPanel()
        XCTAssertEqual(driver.filterHiddenRequests, [true])
    }

    func testViewLayoutPolicyGeometryAndFlags() {
        let grown = PTYSessionViewLayoutPolicy.safeWrapperFrame(
            proposed: NSRect(x: 0, y: 0, width: 400, height: 120),
            minimumHeight: 200
        )
        XCTAssertEqual(grown, NSRect(x: 0, y: 0, width: 400, height: 200))

        let unchanged = PTYSessionViewLayoutPolicy.safeWrapperFrame(
            proposed: NSRect(x: 0, y: 0, width: 400, height: 250),
            minimumHeight: 200
        )
        XCTAssertEqual(unchanged, NSRect(x: 0, y: 0, width: 400, height: 250))

        let clamped = PTYSessionViewLayoutPolicy.clampedTmuxScrollViewSize(
            proposed: NSSize(width: 900, height: 700),
            ideal: NSSize(width: 800, height: 600),
            charWidth: 8,
            lineHeight: 16
        )
        XCTAssertEqual(clamped, NSSize(width: 807, height: 615))

        XCTAssertTrue(PTYSessionViewLayoutPolicy.useSeparateStatusBarsPerPane(preferenceEnabled: true, isTmuxClient: false))
        XCTAssertFalse(PTYSessionViewLayoutPolicy.useSeparateStatusBarsPerPane(preferenceEnabled: true, isTmuxClient: true))
        XCTAssertFalse(PTYSessionViewLayoutPolicy.useSeparateStatusBarsPerPane(preferenceEnabled: false, isTmuxClient: false))

        XCTAssertFalse(PTYSessionViewLayoutPolicy.splitPaneWidthLockAllowed(tmuxMode: TMUX_CLIENT, sessionCount: 2, hasVerticalSplitAncestor: true))
        XCTAssertFalse(PTYSessionViewLayoutPolicy.splitPaneWidthLockAllowed(tmuxMode: TMUX_NONE, sessionCount: 1, hasVerticalSplitAncestor: true))
        XCTAssertFalse(PTYSessionViewLayoutPolicy.splitPaneWidthLockAllowed(tmuxMode: TMUX_NONE, sessionCount: 2, hasVerticalSplitAncestor: false))
        XCTAssertTrue(PTYSessionViewLayoutPolicy.splitPaneWidthLockAllowed(tmuxMode: TMUX_NONE, sessionCount: 2, hasVerticalSplitAncestor: true))

        XCTAssertTrue(PTYSessionViewLayoutPolicy.selectionScrollAllowed(disabledInAltScreen: false, isAltScreen: true, isScrolledToBottom: true))
        XCTAssertTrue(PTYSessionViewLayoutPolicy.selectionScrollAllowed(disabledInAltScreen: true, isAltScreen: false, isScrolledToBottom: true))
        XCTAssertTrue(PTYSessionViewLayoutPolicy.selectionScrollAllowed(disabledInAltScreen: true, isAltScreen: true, isScrolledToBottom: false))
        XCTAssertFalse(PTYSessionViewLayoutPolicy.selectionScrollAllowed(disabledInAltScreen: true, isAltScreen: true, isScrolledToBottom: true))
    }

    func testWave25ViewLayoutPolicies() {
        let grid = PTYSessionViewLayoutPolicy.initialGridSize(
            contentSize: NSSize(width: 650, height: 392),
            sideMargins: 5,
            topBottomMargins: 4,
            charWidth: 8,
            lineHeight: 16
        )
        XCTAssertEqual(grid.width, 80)
        XCTAssertEqual(grid.height, 24)

        let legacyFrame = PTYSessionViewLayoutPolicy.legacyViewFrame(
            bottomMarginHeight: 6,
            textViewWidth: 640,
            lineHeight: 16,
            screenHeight: 24
        )
        XCTAssertEqual(legacyFrame, NSRect(x: 0, y: 6, width: 640, height: 384))

        XCTAssertTrue(PTYSessionViewLayoutPolicy.shouldUpdateSubviewsFramesAutomatically(isTmuxClient: false, splitsBeingDragged: true))
        XCTAssertTrue(PTYSessionViewLayoutPolicy.shouldUpdateSubviewsFramesAutomatically(isTmuxClient: true, splitsBeingDragged: false))
        XCTAssertFalse(PTYSessionViewLayoutPolicy.shouldUpdateSubviewsFramesAutomatically(isTmuxClient: true, splitsBeingDragged: true))

        let rel = PTYSessionViewLayoutPolicy.normalizedFlippedRelativeFrame(
            viewRect: NSRect(x: 100, y: 50, width: 200, height: 100),
            containerBounds: NSRect(x: 0, y: 0, width: 400, height: 200)
        )
        XCTAssertEqual(rel, CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))

        XCTAssertNil(PTYSessionViewLayoutPolicy.resizedWrapperFrameIfNeeded(
            currentTextViewFrame: NSRect(x: 0, y: 4, width: 500, height: 200),
            desiredHeight: 200.4,
            topBottomMargins: 4,
            minimumWrapperHeight: 100
        ))
        XCTAssertEqual(
            PTYSessionViewLayoutPolicy.resizedWrapperFrameIfNeeded(
                currentTextViewFrame: NSRect(x: 0, y: 4, width: 500, height: 200),
                desiredHeight: 220,
                topBottomMargins: 4,
                minimumWrapperHeight: 250
            ),
            NSRect(x: 0, y: 4, width: 500, height: 250)
        )
        XCTAssertEqual(
            PTYSessionViewLayoutPolicy.resizedWrapperFrameIfNeeded(
                currentTextViewFrame: NSRect(x: 0, y: 4, width: 500, height: 200),
                desiredHeight: 260,
                topBottomMargins: 4,
                minimumWrapperHeight: 250
            ),
            NSRect(x: 0, y: 4, width: 500, height: 264)
        )

        XCTAssertNil(PTYSessionViewLayoutPolicy.tmuxPauseMenuTitle(isTmuxClient: false, pauseModeEnabled: true, isTmuxPaused: false))
        XCTAssertNil(PTYSessionViewLayoutPolicy.tmuxPauseMenuTitle(isTmuxClient: true, pauseModeEnabled: false, isTmuxPaused: false))
        XCTAssertEqual(PTYSessionViewLayoutPolicy.tmuxPauseMenuTitle(isTmuxClient: true, pauseModeEnabled: true, isTmuxPaused: false), "Pause tmux Pane")
        XCTAssertEqual(PTYSessionViewLayoutPolicy.tmuxPauseMenuTitle(isTmuxClient: true, pauseModeEnabled: true, isTmuxPaused: true), "Unpause tmux Pane")

        XCTAssertFalse(PTYSessionViewLayoutPolicy.shouldScrollToNewTopLine(userScroll: false, newTop: 5))
        XCTAssertFalse(PTYSessionViewLayoutPolicy.shouldScrollToNewTopLine(userScroll: true, newTop: -1))
        XCTAssertTrue(PTYSessionViewLayoutPolicy.shouldScrollToNewTopLine(userScroll: true, newTop: 0))
    }

    func testWave29ResizeGracePeriodAndMenuItemParsingPolicies() {
        XCTAssertTrue(PTYSessionTerminalPolicyCoordinator.haveResizedRecently(now: 10.125, lastResize: 10.0, gracePeriod: 0.25))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.haveResizedRecently(now: 10.25, lastResize: 10.0, gracePeriod: 0.25))
        XCTAssertFalse(PTYSessionTerminalPolicyCoordinator.haveResizedRecently(now: 10.5, lastResize: 10.0, gracePeriod: 0.25))

        let titleOnly = PTYSessionTerminalPolicyCoordinator.parseMenuItemSelection("Copy")
        XCTAssertEqual(titleOnly.title, "Copy")
        XCTAssertNil(titleOnly.identifier)

        let withID = PTYSessionTerminalPolicyCoordinator.parseMenuItemSelection("Copy\nedit.copy")
        XCTAssertEqual(withID.title, "Copy")
        XCTAssertEqual(withID.identifier, "edit.copy")
    }

    func testWave32SelectionTruncationProgressTransitionAndAutoComposerPolicies() {
        let short = PTYSessionViewBridgeCoordinator.truncatedSelectionVariable(from: "hello", maxBytes: 10)
        XCTAssertEqual(short.value, "hello")
        XCTAssertEqual(short.fullLength, 5)

        let truncated = PTYSessionViewBridgeCoordinator.truncatedSelectionVariable(from: "abcdef", maxBytes: 3)
        XCTAssertEqual(truncated.value, "abc")
        XCTAssertEqual(truncated.fullLength, 6)

        let empty = PTYSessionViewBridgeCoordinator.truncatedSelectionVariable(from: nil, maxBytes: 5)
        XCTAssertEqual(empty.value, "")
        XCTAssertEqual(empty.fullLength, 0)

        let unchanged = PTYSessionViewBridgeCoordinator.progressBarTransition(
            previous: .stopped, current: .stopped, hasTrigger: true
        )
        XCTAssertFalse(unchanged.didChange)
        XCTAssertFalse(unchanged.shouldFireTrigger)

        let appeared = PTYSessionViewBridgeCoordinator.progressBarTransition(
            previous: .stopped, current: .indeterminate, hasTrigger: true
        )
        XCTAssertTrue(appeared.didChange)
        XCTAssertTrue(appeared.shouldFireTrigger)
        XCTAssertTrue(appeared.appeared)

        let disappearedNoTrigger = PTYSessionViewBridgeCoordinator.progressBarTransition(
            previous: .indeterminate, current: .stopped, hasTrigger: false
        )
        XCTAssertTrue(disappearedNoTrigger.didChange)
        XCTAssertFalse(disappearedNoTrigger.shouldFireTrigger)
        XCTAssertFalse(disappearedNoTrigger.appeared)

        XCTAssertTrue(PTYSessionViewBridgeCoordinator.shouldAllowAutoComposer(
            preferenceEnabled: true, promptStateAllows: true
        ))
        XCTAssertFalse(PTYSessionViewBridgeCoordinator.shouldAllowAutoComposer(
            preferenceEnabled: false, promptStateAllows: true
        ))
        XCTAssertFalse(PTYSessionViewBridgeCoordinator.shouldAllowAutoComposer(
            preferenceEnabled: true, promptStateAllows: false
        ))
    }

    func testWave37InitialSessionScopeValuesAndCreationTimeFormatting() {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 27
        components.hour = 13
        components.minute = 45
        components.second = 9
        let date = Calendar.current.date(from: components)!
        XCTAssertEqual(PTYSessionLifecycle.formattedCreationTimeString(from: date), "20261227_134509")

        let values = PTYSessionLifecycle.initialSessionScopeValues(
            creationDate: date,
            autoLogID: 4242,
            guid: "guid-123",
            homeDirectory: "/Users/test"
        )
        XCTAssertEqual(values.count, 8)
        XCTAssertEqual(values[iTermVariableKeySessionCreationTimeString] as? String, "20261227_134509")
        XCTAssertEqual(values[iTermVariableKeySessionAutoLogID] as? String, "4242")
        XCTAssertEqual(values[iTermVariableKeySessionID] as? String, "guid-123")
        XCTAssertEqual(values[iTermVariableKeySessionSelection] as? String, "")
        XCTAssertEqual(values[iTermVariableKeySessionSelectionLength] as? Int, 0)
        XCTAssertEqual(values[iTermVariableKeySessionShowingAlternateScreen] as? Bool, false)
        XCTAssertEqual(values[iTermVariableKeySessionHomeDirectory] as? String, "/Users/test")
        XCTAssertEqual(values[iTermVariableKeySSHIntegrationLevel] as? Int, 0)
    }
}

private final class FindPanelView: SessionView {
    var recordingDriver: iTermFindDriver?

    override var findDriver: iTermFindDriver? { recordingDriver ?? super.findDriver }

    override func showFindUI() {
        findDriver?.viewController.view.isHidden = false
    }
}

private final class FilterVisibilityDriver: iTermFindDriver {
    var filterHiddenRequests = [Bool]()

    override func setFilterHidden(_ hidden: Bool) {
        filterHiddenRequests.append(hidden)
    }
}
