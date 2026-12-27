//
//  TerminalWindowTabChromeCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowTabChromeCoordinatorTests: XCTestCase {
    func testProxyIconShouldBeVisible() {
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.proxyIconShouldBeVisible(
            tabStyle: .TAB_STYLE_MINIMAL,
            windowType: .WINDOW_TYPE_NORMAL
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.proxyIconShouldBeVisible(
            tabStyle: .TAB_STYLE_AUTOMATIC,
            windowType: .WINDOW_TYPE_COMPACT
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.proxyIconShouldBeVisible(
            tabStyle: .TAB_STYLE_AUTOMATIC,
            windowType: .WINDOW_TYPE_NORMAL
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.proxyIconShouldBeVisible(
            tabStyle: .TAB_STYLE_DARK,
            windowType: .WINDOW_TYPE_MAXIMIZED
        ))
    }

    func testEligibleForFullScreenTabBarFlash() {
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: true,
            exitingLionFullscreen: false,
            showFullscreenTabBar: false,
            findingCursor: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: false,
            exitingLionFullscreen: false,
            showFullscreenTabBar: false,
            findingCursor: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: true,
            exitingLionFullscreen: true,
            showFullscreenTabBar: false,
            findingCursor: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: true,
            exitingLionFullscreen: false,
            showFullscreenTabBar: true,
            findingCursor: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.isEligibleForFullScreenTabBarFlash(
            anyFullScreen: true,
            exitingLionFullscreen: false,
            showFullscreenTabBar: false,
            findingCursor: true
        ))
    }

    func testShouldHideTabBarBacking() {
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldHideTabBarBacking(
            tabStyle: .TAB_STYLE_AUTOMATIC,
            tabPosition: .topTab,
            anyFullScreen: false,
            tabBarShouldBeVisible: true,
            tabBarControlOnLoan: false
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldHideTabBarBacking(
            tabStyle: .TAB_STYLE_MINIMAL,
            tabPosition: .topTab,
            anyFullScreen: true,
            tabBarShouldBeVisible: false,
            tabBarControlOnLoan: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldHideTabBarBacking(
            tabStyle: .TAB_STYLE_MINIMAL,
            tabPosition: .topTab,
            anyFullScreen: true,
            tabBarShouldBeVisible: false,
            tabBarControlOnLoan: true
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldHideTabBarBacking(
            tabStyle: .TAB_STYLE_MINIMAL,
            tabPosition: .bottomTab,
            anyFullScreen: true,
            tabBarShouldBeVisible: false,
            tabBarControlOnLoan: false
        ))
    }

    func testShouldMarkDocumentEdited() {
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldMarkDocumentEdited(
            disabledBySetting: true,
            sessionStates: [(commandType: nil, hasNontrivialJob: true)]
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldMarkDocumentEdited(
            disabledBySetting: false,
            sessionStates: [
                (commandType: kProfilePreferenceCommandTypeCustomValue, hasNontrivialJob: true),
                (commandType: kProfilePreferenceCommandTypeSSHValue, hasNontrivialJob: true)
            ]
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldMarkDocumentEdited(
            disabledBySetting: false,
            sessionStates: [
                (commandType: kProfilePreferenceCommandTypeCustomValue, hasNontrivialJob: true),
                (commandType: nil, hasNontrivialJob: true)
            ]
        ))
    }

    func testExpectedTabSize() {
        let base = NSSize(width: 800, height: 600)
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.expectedTabSize(
                tabViewSize: base,
                compensateForDisappearingAccessory: false,
                tabBarHeight: 28
            ),
            base
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.expectedTabSize(
                tabViewSize: base,
                compensateForDisappearingAccessory: true,
                tabBarHeight: 28
            ),
            NSSize(width: 800, height: 628)
        )
    }
}

extension TerminalWindowTabChromeCoordinatorTests {
    private final class MetalPane: PTYSession {
        var unavailable = iTermMetalUnavailableReason.none
        var idle = false
        var prepared = 0
        var hasContext = true
        var enabled = false
        override var idleForMetal: Bool { idle }
        override func metalAllowed(_ reason: UnsafeMutablePointer<iTermMetalUnavailableReason>?) -> Bool {
            reason?.pointee = unavailable
            return unavailable == .none
        }
        override func willEnableMetal() -> Bool {
            prepared += 1
            return hasContext
        }
        override var useMetal: Bool {
            get { enabled }
            set { enabled = newValue }
        }
    }

    private typealias Panes = TerminalWindowTabChromeCoordinator.MetalPanes

    private func evaluate(_ panes: Panes, foreground: Bool = true, resizing: Bool = false,
                          power: Bool = true, flashing: Bool = false, bouncing: Bool = false,
                          swiping: Bool = false) -> iTermMetalUnavailableReason {
        let result = panes.availability(foreground: foreground, resizing: resizing, power: power,
                                        disableWhenIdle: true, bouncing: bouncing, swiping: swiping) { reason in
            if flashing { reason = .tabBarTemporarilyVisible }
            return !flashing
        }
        panes.apply(enabled: result == .none)
        return result
    }

    func testZoomExcludesParkedPanesFromMetalChecksAndRendering() throws {
        let visible = try XCTUnwrap(MetalPane(synthetic: true))
        let parked = try XCTUnwrap(MetalPane(synthetic: true))
        parked.unavailable = .sessionHasNoWindow
        parked.enabled = true
        let panes = Panes(sessions: [parked, visible], maximized: true, active: visible)
        XCTAssertEqual(evaluate(panes), .none)
        XCTAssertTrue(visible.enabled)
        XCTAssertFalse(parked.enabled)
        XCTAssertEqual(parked.prepared, 0)
        XCTAssertEqual(visible.prepared, 1)
        visible.idle = true
        XCTAssertEqual(evaluate(panes), .idle)
        XCTAssertFalse(visible.enabled)
        XCTAssertEqual(visible.prepared, 1)
        XCTAssertEqual(evaluate(Panes(sessions: [parked, visible], maximized: false, active: visible)),
                       .sessionHasNoWindow)
    }

    func testMetalGatesHaveStablePrecedenceAndAvoidContextAllocation() throws {
        let a = try XCTUnwrap(MetalPane(synthetic: true))
        let b = try XCTUnwrap(MetalPane(synthetic: true))
        let panes = Panes(sessions: [a, b], maximized: false, active: a)
        b.unavailable = .noGPU
        XCTAssertEqual(evaluate(panes, foreground: false, resizing: true), .tabInactive)
        XCTAssertEqual(evaluate(panes, resizing: true, power: false), .windowResizing)
        XCTAssertEqual(evaluate(panes, power: false), .disconnectedFromPower)
        XCTAssertEqual(evaluate(panes, flashing: true), .noGPU)
        b.unavailable = .none
        XCTAssertEqual(evaluate(panes, flashing: true, bouncing: true), .tabBarTemporarilyVisible)
        XCTAssertEqual(evaluate(panes, bouncing: true, swiping: true), .screensChanging)
        XCTAssertEqual(evaluate(panes, swiping: true), .swipingBetweenTabs)
        XCTAssertEqual(a.prepared + b.prepared, 0)
        b.hasContext = false
        XCTAssertEqual(evaluate(panes), .contextAllocationFailure)
        XCTAssertFalse(a.enabled || b.enabled)
        b.hasContext = true
        XCTAssertEqual(evaluate(panes), .none)
        XCTAssertTrue(a.enabled && b.enabled)
    }

    func testEmptyOrStaleZoomCannotEnableMetal() throws {
        let pane = try XCTUnwrap(MetalPane(synthetic: true))
        XCTAssertEqual(evaluate(Panes(sessions: [], maximized: false, active: nil)), .sessionInitializing)
        XCTAssertEqual(evaluate(Panes(sessions: [pane], maximized: true, active: nil)), .sessionInitializing)
        XCTAssertEqual(pane.prepared, 0)
    }

    func testCloseConfirmationMessageFormatsEmptySingleTenAndOverflow() {
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.closeConfirmationMessage(jobNames: [], identifier: "This window"),
            "This window will be closed."
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.closeConfirmationMessage(jobNames: ["vim"], identifier: "This window"),
            "This window is running vim."
        )

        let dupes = TerminalWindowTabChromeCoordinator.closeConfirmationMessage(
            jobNames: ["vim", "vim", "ssh"],
            identifier: "This tab"
        )
        XCTAssertTrue(dupes.hasPrefix("This tab is running the following jobs: "))
        XCTAssertTrue(dupes.contains("vim (×2)") || dupes.contains("vim"))
        XCTAssertTrue(dupes.contains("ssh"))

        let tenJobs = (1...10).map { String(format: "job%02d", $0) }
        let exactlyTen = TerminalWindowTabChromeCoordinator.closeConfirmationMessage(
            jobNames: tenJobs,
            identifier: "This window"
        )
        XCTAssertFalse(exactlyTen.contains("plus"))
        for job in tenJobs {
            XCTAssertTrue(exactlyTen.contains(job), "Missing \(job) in \(exactlyTen)")
        }

        let elevenJobs = (1...11).map { String(format: "job%02d", $0) }
        let eleven = TerminalWindowTabChromeCoordinator.closeConfirmationMessage(
            jobNames: elevenJobs,
            identifier: "This window"
        )
        XCTAssertTrue(eleven.hasSuffix(", plus 1 other."))
        XCTAssertFalse(eleven.contains("job11"))

        let twelveJobs = (1...12).map { String(format: "job%02d", $0) }
        let twelve = TerminalWindowTabChromeCoordinator.closeConfirmationMessage(
            jobNames: twelveJobs,
            identifier: "This window"
        )
        XCTAssertTrue(twelve.hasSuffix(", plus 2 others."))
        XCTAssertFalse(twelve.contains("job11"))
        XCTAssertFalse(twelve.contains("job12"))
    }

    func testTabCloseConfirmationIdentifierCoversPinnedLockedSingularAndSuppressed() {
        XCTAssertNil(TerminalWindowTabChromeCoordinator.tabCloseConfirmationIdentifier(
            isPinned: true,
            runningSessionCount: 2,
            totalSessionCount: 2,
            hasPromptReason: true,
            confirmClosingMultipleTabs: true,
            anySessionLocked: true,
            suppressConfirmation: true
        ))
        XCTAssertNil(TerminalWindowTabChromeCoordinator.tabCloseConfirmationIdentifier(
            isPinned: false,
            runningSessionCount: 1,
            totalSessionCount: 1,
            hasPromptReason: false,
            confirmClosingMultipleTabs: true,
            anySessionLocked: false,
            suppressConfirmation: false
        ))
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabCloseConfirmationIdentifier(
                isPinned: true,
                runningSessionCount: 0,
                totalSessionCount: 1,
                hasPromptReason: false,
                confirmClosingMultipleTabs: false,
                anySessionLocked: false,
                suppressConfirmation: false
            ),
            "This pinned tab"
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabCloseConfirmationIdentifier(
                isPinned: true,
                runningSessionCount: 0,
                totalSessionCount: 2,
                hasPromptReason: false,
                confirmClosingMultipleTabs: false,
                anySessionLocked: false,
                suppressConfirmation: false
            ),
            "This pinned multi-pane tab"
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabCloseConfirmationIdentifier(
                isPinned: false,
                runningSessionCount: 1,
                totalSessionCount: 2,
                hasPromptReason: true,
                confirmClosingMultipleTabs: false,
                anySessionLocked: true,
                suppressConfirmation: false
            ),
            "This tab (with a locked session)"
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabCloseConfirmationIdentifier(
                isPinned: false,
                runningSessionCount: 2,
                totalSessionCount: 2,
                hasPromptReason: false,
                confirmClosingMultipleTabs: true,
                anySessionLocked: true,
                suppressConfirmation: false
            ),
            "This multi-pane tab (with locked sessions)"
        )
    }

    func testDestinationIndexForMoveTabRespectsPinnedBoundaryAndWraps() {
        // [pinned, pinned, unpinned, unpinned]
        let layout = [true, true, false, false]
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.destinationIndexForMoveTab(
                selectedIndex: 0,
                requestedDestinationIndex: 3,
                tabsPinned: layout
            ),
            1
        )
        XCTAssertNil(TerminalWindowTabChromeCoordinator.destinationIndexForMoveTab(
            selectedIndex: 1,
            requestedDestinationIndex: 3,
            tabsPinned: layout
        ))
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.destinationIndexForMoveTab(
                selectedIndex: 3,
                requestedDestinationIndex: 0,
                tabsPinned: layout
            ),
            2
        )
        XCTAssertNil(TerminalWindowTabChromeCoordinator.destinationIndexForMoveTab(
            selectedIndex: 2,
            requestedDestinationIndex: 0,
            tabsPinned: layout
        ))
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.destinationIndexForMoveTab(
                selectedIndex: 1,
                requestedDestinationIndex: -1,
                tabsPinned: [false, false, false]
            ),
            2
        )
        XCTAssertNil(TerminalWindowTabChromeCoordinator.destinationIndexForMoveTab(
            selectedIndex: 0,
            requestedDestinationIndex: 1,
            tabsPinned: []
        ))
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.moveTabRightDestinationIndex(selectedIndex: 0, tabs: []),
            NSNotFound
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.moveTabRightDestinationIndex(selectedIndex: NSNotFound, tabs: [PTYTab()]),
            NSNotFound
        )
    }

    func testTitlebarAccessoryActionCoversUntitledAttachReturnAndNoChange() {
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.titlebarAccessoryAction(
                isTitled: false,
                tabBarShouldBeAccessory: true,
                tabBarControlOnLoan: true,
                windowWidth: 900,
                desiredTabBarHeight: 28,
                shouldShowPermanentFullScreenTabBar: true
            ),
            .ignoreUntitled
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.titlebarAccessoryAction(
                isTitled: true,
                tabBarShouldBeAccessory: true,
                tabBarControlOnLoan: false,
                windowWidth: 900,
                desiredTabBarHeight: 28,
                shouldShowPermanentFullScreenTabBar: true
            ),
            .attachAccessory(frame: NSRect(x: 0, y: 0, width: 900, height: 28), fullScreenMinHeight: 28)
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.titlebarAccessoryAction(
                isTitled: true,
                tabBarShouldBeAccessory: true,
                tabBarControlOnLoan: false,
                windowWidth: 900,
                desiredTabBarHeight: 28,
                shouldShowPermanentFullScreenTabBar: false
            ),
            .attachAccessory(frame: NSRect(x: 0, y: 0, width: 900, height: 28), fullScreenMinHeight: 0)
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.titlebarAccessoryAction(
                isTitled: true,
                tabBarShouldBeAccessory: false,
                tabBarControlOnLoan: true,
                windowWidth: 900,
                desiredTabBarHeight: 28,
                shouldShowPermanentFullScreenTabBar: false
            ),
            .returnLoanedTabBar
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.titlebarAccessoryAction(
                isTitled: true,
                tabBarShouldBeAccessory: false,
                tabBarControlOnLoan: false,
                windowWidth: 900,
                desiredTabBarHeight: 28,
                shouldShowPermanentFullScreenTabBar: false
            ),
            .noChange
        )
    }

    func testDroppingTabOutsideWindowMovesWindowMatrix() {
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.droppingTabOutsideWindowMovesWindow(
            numberOfTabs: 1, tabStyle: .TAB_STYLE_MINIMAL, stretchTabsToFillBar: true, tabPosition: .topTab
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.droppingTabOutsideWindowMovesWindow(
            numberOfTabs: 1, tabStyle: .TAB_STYLE_COMPACT, stretchTabsToFillBar: true, tabPosition: .bottomTab
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.droppingTabOutsideWindowMovesWindow(
            numberOfTabs: 2, tabStyle: .TAB_STYLE_MINIMAL, stretchTabsToFillBar: true, tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.droppingTabOutsideWindowMovesWindow(
            numberOfTabs: 1, tabStyle: .TAB_STYLE_AUTOMATIC, stretchTabsToFillBar: true, tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.droppingTabOutsideWindowMovesWindow(
            numberOfTabs: 1, tabStyle: .TAB_STYLE_MINIMAL, stretchTabsToFillBar: false, tabPosition: .topTab
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.droppingTabOutsideWindowMovesWindow(
            numberOfTabs: 1, tabStyle: .TAB_STYLE_MINIMAL, stretchTabsToFillBar: true, tabPosition: .leftTab
        ))
    }

    func testTabDragTopLeftPointPolicy() {
        let drop = NSPoint(x: 100, y: 200)
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.draggedWindowTopLeftPoint(
                dropPoint: drop, tabPosition: .topTab, windowType: .WINDOW_TYPE_NORMAL,
                titleBarHeight: 28, tabBarHeight: 24, hideTabBar: false
            ),
            NSPoint(x: 100, y: 228)
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.draggedWindowTopLeftPoint(
                dropPoint: drop, tabPosition: .topTab, windowType: .WINDOW_TYPE_NORMAL,
                titleBarHeight: 28, tabBarHeight: 24, hideTabBar: true
            ),
            NSPoint(x: 100, y: 204)
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.draggedWindowTopLeftPoint(
                dropPoint: drop, tabPosition: .topTab, windowType: .WINDOW_TYPE_NO_TITLE_BAR,
                titleBarHeight: 28, tabBarHeight: 24, hideTabBar: true
            ),
            NSPoint(x: 100, y: 176)
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.draggedWindowTopLeftPoint(
                dropPoint: drop, tabPosition: .bottomTab, windowType: .WINDOW_TYPE_COMPACT,
                titleBarHeight: 28, tabBarHeight: 24, hideTabBar: false
            ),
            NSPoint(x: 100, y: 176)
        )
        XCTAssertNil(
            TerminalWindowTabChromeCoordinator.draggedWindowTopLeftPoint(
                dropPoint: drop, tabPosition: .bottomTab, windowType: .WINDOW_TYPE_COMPACT,
                titleBarHeight: 28, tabBarHeight: 24, hideTabBar: true
            )
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.draggedWindowTopLeftPoint(
                dropPoint: drop, tabPosition: .leftTab, windowType: .WINDOW_TYPE_NORMAL,
                titleBarHeight: 28, tabBarHeight: 24, hideTabBar: false
            ),
            NSPoint(x: 100, y: 228)
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.draggedWindowTopLeftPoint(
                dropPoint: drop, tabPosition: .rightTab, windowType: .WINDOW_TYPE_COMPACT,
                titleBarHeight: 28, tabBarHeight: 24, hideTabBar: false
            ),
            drop
        )
        XCTAssertNil(
            TerminalWindowTabChromeCoordinator.draggedWindowTopLeftPoint(
                dropPoint: drop, tabPosition: .topTab, windowType: .WINDOW_TYPE_MAXIMIZED,
                titleBarHeight: 28, tabBarHeight: 24, hideTabBar: false
            )
        )
    }

    func testTabSelectionBrightnessDropAndVisibilityPolicies() {
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.prefersLightContentViewColor(backgroundBrightnesses: [0.8, 0.7, 0.2]))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.prefersLightContentViewColor(backgroundBrightnesses: [0.8, 0.2]))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.prefersLightContentViewColor(backgroundBrightnesses: []))

        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabDropDecision(
                hasDestinationTabView: false, isInSameTabView: false, destinationTabCount: 0,
                droppingOutsideMovesWindow: true, canMoveSourceWindow: true, allowDragIntoNewWindow: true
            ),
            .moveSourceWindow
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabDropDecision(
                hasDestinationTabView: false, isInSameTabView: false, destinationTabCount: 0,
                droppingOutsideMovesWindow: false, canMoveSourceWindow: true, allowDragIntoNewWindow: false
            ),
            .deny
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabDropDecision(
                hasDestinationTabView: true, isInSameTabView: true, destinationTabCount: 1,
                droppingOutsideMovesWindow: false, canMoveSourceWindow: false, allowDragIntoNewWindow: true
            ),
            .deny
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabDropDecision(
                hasDestinationTabView: true, isInSameTabView: true, destinationTabCount: 2,
                droppingOutsideMovesWindow: false, canMoveSourceWindow: false, allowDragIntoNewWindow: true
            ),
            .allow
        )

        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabBarVisibilityChange(
                hideTabBarPref: true, tabCount: 2, tabBarEffectivelyHidden: true
            ),
            .init(willShowTabBar: true, willHideTabBar: false, shouldRefitForTabBarChange: true)
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.tabBarVisibilityChange(
                hideTabBarPref: true, tabCount: 1, tabBarEffectivelyHidden: false
            ),
            .init(willShowTabBar: false, willHideTabBar: true, shouldRefitForTabBarChange: true)
        )

        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldShowPaneTitleAfterTabDrag(
            perPaneTitleBarEnabled: true, showEvenIfOnePane: false, tabIsMaximized: false,
            sessionCount: 2, statusBarsOnTop: false, perPaneStatusBars: false, sessionHasStatusBar: false
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldShowPaneTitleAfterTabDrag(
            perPaneTitleBarEnabled: false, showEvenIfOnePane: false, tabIsMaximized: false,
            sessionCount: 1, statusBarsOnTop: true, perPaneStatusBars: true, sessionHasStatusBar: true
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldShowPaneTitleAfterTabDrag(
            perPaneTitleBarEnabled: true, showEvenIfOnePane: false, tabIsMaximized: false,
            sessionCount: 1, statusBarsOnTop: false, perPaneStatusBars: false, sessionHasStatusBar: false
        ))

        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldOpenToolbeltForFirstTab(
            tabCount: 1, previousTabCount: 0, profileOpensToolbelt: true, alreadyShowingToolbelt: false
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldOpenToolbeltForFirstTab(
            tabCount: 1, previousTabCount: 1, profileOpensToolbelt: true, alreadyShowingToolbelt: false
        ))
    }

    func testTabInsertAndRemovePolicies() {
        XCTAssertEqual(TerminalWindowTabChromeCoordinator.clampedTabInsertIndex(-3, existingCount: 4), 0)
        XCTAssertEqual(TerminalWindowTabChromeCoordinator.clampedTabInsertIndex(9, existingCount: 4), 4)
        XCTAssertEqual(TerminalWindowTabChromeCoordinator.clampedTabInsertIndex(2, existingCount: 4), 2)

        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldSelectInsertedTab(
            automaticallySelectNewTabs: false, newTabCount: 1, openInBackground: true
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldSelectInsertedTab(
            automaticallySelectNewTabs: true, newTabCount: 2, openInBackground: true
        ))

        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.insertedTabWindowPresentation(
                windowInitialized: true, fullScreen: false, restoringWindow: false,
                isHiddenHotKeyWindow: true, openInBackground: false, hasOtherKeyWindow: false,
                automaticallyOrderFrontNewTabs: true, newTabCount: 1
            ),
            .showHiddenHotKeyWindow
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.insertedTabWindowPresentation(
                windowInitialized: true, fullScreen: false, restoringWindow: false,
                isHiddenHotKeyWindow: false, openInBackground: true, hasOtherKeyWindow: true,
                automaticallyOrderFrontNewTabs: true, newTabCount: 2
            ),
            .orderBehindKeyWindow
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.insertedTabWindowPresentation(
                windowInitialized: true, fullScreen: false, restoringWindow: false,
                isHiddenHotKeyWindow: false, openInBackground: true, hasOtherKeyWindow: false,
                automaticallyOrderFrontNewTabs: true, newTabCount: 2
            ),
            .orderFrontWithoutFocus
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.insertedTabWindowPresentation(
                windowInitialized: true, fullScreen: false, restoringWindow: false,
                isHiddenHotKeyWindow: false, openInBackground: false, hasOtherKeyWindow: false,
                automaticallyOrderFrontNewTabs: false, newTabCount: 1
            ),
            .makeKeyAndOrderFront
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.insertedTabWindowPresentation(
                windowInitialized: true, fullScreen: true, restoringWindow: false,
                isHiddenHotKeyWindow: false, openInBackground: false, hasOtherKeyWindow: false,
                automaticallyOrderFrontNewTabs: true, newTabCount: 1
            ),
            .none
        )

        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldMakeCurrentTerminalOnInsert(
            suppressMakeCurrentTerminalNone: true, openInBackground: false,
            automaticallyOrderFrontNewTabs: false, newTabCount: 1
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldMakeCurrentTerminalOnInsert(
            suppressMakeCurrentTerminalNone: true, openInBackground: true,
            automaticallyOrderFrontNewTabs: true, newTabCount: 1
        ))

        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.predecessorUniqueIDs(forTabAt: 2, allTabUniqueIDs: [10, 20, 30, 40]),
            [NSNumber(value: 10), NSNumber(value: 20)]
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.predecessorUniqueIDs(forTabAt: 0, allTabUniqueIDs: [10, 20]),
            []
        )
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldCloseWindowAfterRemovingTab(tabCountBeforeRemoval: 1, windowInitialized: true))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldCloseWindowAfterRemovingTab(tabCountBeforeRemoval: 2, windowInitialized: true))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldCloseWindowAfterRemovingTab(tabCountBeforeRemoval: 1, windowInitialized: false))
    }

    func testWave30ToolTipFormattingAndLionFullScreenDelayPolicies() {
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.formattedTabToolTip(
                label: "Shell",
                profileName: "Default",
                command: "/bin/zsh"
            ),
            "Name: Shell\nProfile: Default\nCommand: /bin/zsh"
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.formattedTabToolTip(
                label: "Shell",
                profileName: "Default",
                command: nil
            ),
            "Name: Shell\nProfile: Default\nCommand: None"
        )

        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldDelayWindowCreationForLionFullScreen(
            willAutoFullScreenNewWindow: true,
            lionFullScreen: true,
            anyWindowIsEnteringLionFullScreen: false
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldDelayWindowCreationForLionFullScreen(
            willAutoFullScreenNewWindow: true,
            lionFullScreen: false,
            anyWindowIsEnteringLionFullScreen: true
        ))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldDelayWindowCreationForLionFullScreen(
            willAutoFullScreenNewWindow: false,
            lionFullScreen: true,
            anyWindowIsEnteringLionFullScreen: true
        ))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldDelayWindowCreationForLionFullScreen(
            willAutoFullScreenNewWindow: false,
            lionFullScreen: false,
            anyWindowIsEnteringLionFullScreen: true
        ))
    }

    func testWave35SessionCloseUndecoratedTitleAndNewTabIndexPolicies() {
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldCloseSessionWithoutPrompt(exited: true, hasPromptOnCloseReason: true))
        XCTAssertTrue(TerminalWindowTabChromeCoordinator.shouldCloseSessionWithoutPrompt(exited: false, hasPromptOnCloseReason: false))
        XCTAssertFalse(TerminalWindowTabChromeCoordinator.shouldCloseSessionWithoutPrompt(exited: false, hasPromptOnCloseReason: true))

        XCTAssertEqual(TerminalWindowTabChromeCoordinator.sessionCloseIdentifier(locked: true), "This locked session")
        XCTAssertEqual(TerminalWindowTabChromeCoordinator.sessionCloseIdentifier(locked: false), "This session")

        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.undecoratedWindowTitle(
                overrideFormat: "%(title)",
                overrideTitle: "Custom",
                tabBarVisible: false,
                showWindowTitleWhenTabBarInvisible: false,
                presentationSessionTitle: "Session",
                presentationWindowTitle: "Window"
            ),
            "Custom"
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.undecoratedWindowTitle(
                overrideFormat: nil,
                overrideTitle: "Ignored",
                tabBarVisible: false,
                showWindowTitleWhenTabBarInvisible: false,
                presentationSessionTitle: "Session",
                presentationWindowTitle: "Window"
            ),
            "Session"
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.undecoratedWindowTitle(
                overrideFormat: "",
                overrideTitle: "Ignored",
                tabBarVisible: true,
                showWindowTitleWhenTabBarInvisible: false,
                presentationSessionTitle: "Session",
                presentationWindowTitle: nil
            ),
            "Untitled"
        )

        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.indexForNewTab(
                openAtEndPreference: true, hasCurrentTab: true, tabCount: 5, currentTabIndex: 1
            ),
            5
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.indexForNewTab(
                openAtEndPreference: false, hasCurrentTab: false, tabCount: 5, currentTabIndex: 1
            ),
            5
        )
        XCTAssertEqual(
            TerminalWindowTabChromeCoordinator.indexForNewTab(
                openAtEndPreference: false, hasCurrentTab: true, tabCount: 5, currentTabIndex: 1
            ),
            2
        )
    }
}
