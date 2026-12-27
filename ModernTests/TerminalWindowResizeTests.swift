import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowResizeTests: XCTestCase {
    private final class Context: TerminalWindowResizeContext {
        var terminalWindowMeasurements = TerminalWindowMeasurements(screen: NSRect(x: 0, y: 0, width: 800, height: 600),
                                                                   window: NSRect(x: 20, y: 30, width: 700, height: 501),
                                                                   cell: NSSize(width: 10, height: 20),
                                                                   grid: VT100GridSizeMake(68, 24))
        var locksTerminalColumns = false
        var fullscreen = false
        var permission = PTYSessionResizePermission.allowed
        var promptForInactive: Bool?
        var onAllow: (() -> Void)?
        var cellRequest: VT100GridSize?
        var pointRequest: NSSize?
        func screenWindowIsFullscreen() -> Bool { fullscreen }
        func screenShouldInitiateWindowResize() -> PTYSessionResizePermission { permission }
        func confirmResize(whenInactive: Bool, once: @escaping () -> Void) {
            promptForInactive = whenInactive
            onAllow = once
        }
        func resizeTerminalGrid(_ size: VT100GridSize) { cellRequest = size }
        func resizeTerminalFrame(_ size: NSSize) { pointRequest = size }
    }

    func testCellAndPointRequestsUseTheirOwnUnitsAndSentinels() {
        let context = Context()
        TerminalResizeRequest.cells(rows: 0, columns: -1).perform(in: context)
        XCTAssertEqual(context.cellRequest?.height, 29)
        XCTAssertEqual(context.cellRequest?.width, 68)
        XCTAssertEqual(context.terminalWindowMeasurements.availableGrid(rounding: .towardZero).height, 28)
        TerminalResizeRequest.points(NSSize(width: 0, height: -1)).perform(in: context)
        XCTAssertEqual(context.pointRequest, NSSize(width: 800, height: 501))
    }

    func testApprovalMeasuresTheWindowWhenTheUserResponds() {
        let context = Context()
        context.permission = .deniedInactive
        TerminalResizeRequest.cells(rows: -1, columns: 0).perform(in: context)
        XCTAssertNil(context.cellRequest)
        XCTAssertEqual(context.promptForInactive, true)
        context.terminalWindowMeasurements = TerminalWindowMeasurements(screen: NSRect(x: 0, y: 0, width: 1200, height: 800),
                                                                       window: NSRect(x: 20, y: 30, width: 700, height: 501),
                                                                       cell: NSSize(width: 10, height: 20),
                                                                       grid: VT100GridSizeMake(68, 24))
        context.onAllow?()
        XCTAssertEqual(context.cellRequest?.height, 24)
        XCTAssertEqual(context.cellRequest?.width, 118)
    }

    func testFullscreenAndFixedColumnsRespectDifferentRequests() {
        let context = Context()
        context.permission = .denied
        context.fullscreen = true
        TerminalResizeRequest.points(NSSize(width: 500, height: 300)).perform(in: context)
        XCTAssertNil(context.onAllow)
        context.fullscreen = false
        context.locksTerminalColumns = true
        TerminalResizeRequest.cells(rows: 20, columns: 80).perform(in: context)
        XCTAssertNil(context.onAllow)
        TerminalResizeRequest.points(NSSize(width: 500, height: 300)).perform(in: context)
        XCTAssertEqual(context.promptForInactive, false)
        context.onAllow?()
        XCTAssertEqual(context.pointRequest, NSSize(width: 500, height: 300))
    }

    func testScreenDelegateUsesRowsThenColumnsForARealWindow() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        pane.setSessionSpecificProfileValues([KEY_DISABLE_WINDOW_RESIZING: false,
                                              KEY_DISABLE_UNFOCUSED_WINDOW_RESIZING: false])
        pane.screenSetSize(VT100GridSizeMake(20, 60))
        XCTAssertEqual(pane.screen.width(), 60)
        XCTAssertEqual(pane.screen.height(), 20)
    }

    func testWindowReportsUseTheSameDisplayOriginAsMoveRequests() {
        let display = NSRect(x: -1440, y: 120, width: 1440, height: 830)
        let coordinates = TerminalWindowCoordinates(display: display)
        let frame = NSRect(x: -1420, y: 600, width: 500, height: 300)
        let reported = coordinates.reportedFrame(for: frame)
        XCTAssertEqual(reported, NSRect(x: 20, y: 50, width: 500, height: 300))
        XCTAssertEqual(coordinates.appKitPoint(for: reported.origin), NSPoint(x: frame.minX, y: frame.maxY))
    }

    func testRealWindowConfigurationReportsItsVisibleFrameAndCellSize() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        let config = VT100MutableScreenConfiguration()
        _ = pane.updateTerminalWindowConfiguration(config)
        let display = try XCTUnwrap(fixture.window.screen).visibleFrame
        let frame = fixture.window.frame
        XCTAssertEqual(config.windowFrame.origin, NSPoint(x: frame.minX - display.minX, y: display.maxY - frame.maxY))
        XCTAssertEqual(config.windowFrame.size, frame.size)
        XCTAssertEqual(config.cellSize, pane.screenCellSize())
        XCTAssertTrue(config.sessionIsVisible)
    }

    func testProposedWindowFrameClampsAndAnchorsTopEdge() {
        let invalid = TerminalWindowSizeHelper.proposedWindowFrame(tabSize: NSSize(width: 400, height: 300),
                                                                   decorationSize: NSSize(width: 0, height: 28),
                                                                   preferredHeight: nil,
                                                                   currentFrame: NSRect(x: 100, y: 200, width: 400, height: 328),
                                                                   showToolbelt: false,
                                                                   toolbeltWidth: 0,
                                                                   maxFrameSize: .zero)
        XCTAssertFalse(invalid.ok)

        let grown = TerminalWindowSizeHelper.proposedWindowFrame(tabSize: NSSize(width: 500, height: 300),
                                                                 decorationSize: NSSize(width: 10, height: 28),
                                                                 preferredHeight: 400,
                                                                 currentFrame: NSRect(x: 100, y: 500, width: 400, height: 300),
                                                                 showToolbelt: true,
                                                                 toolbeltWidth: 120.7,
                                                                 maxFrameSize: NSSize(width: 1000, height: 800))
        XCTAssertTrue(grown.ok)
        XCTAssertFalse(grown.mustResizeTabs)
        XCTAssertEqual(grown.frame, NSRect(x: 100, y: 400, width: 630, height: 400))

        let clamped = TerminalWindowSizeHelper.proposedWindowFrame(tabSize: NSSize(width: 1200, height: 900),
                                                                   decorationSize: NSSize(width: 0, height: 28),
                                                                   preferredHeight: 100,
                                                                   currentFrame: NSRect(x: 0, y: 200, width: 500, height: 400),
                                                                   showToolbelt: false,
                                                                   toolbeltWidth: 0,
                                                                   maxFrameSize: NSSize(width: 1000, height: 800))
        XCTAssertTrue(clamped.ok)
        XCTAssertTrue(clamped.mustResizeTabs)
        XCTAssertEqual(clamped.frame, NSRect(x: 0, y: -200, width: 1000, height: 800))
    }

    func testShouldLazyFitWindowSkipsSubCellShrink() {
        let cell = NSSize(width: 8, height: 16)
        let current = NSSize(width: 800, height: 600)
        XCTAssertFalse(TerminalWindowSizeHelper.shouldLazyFitWindow(from: current,
                                                                      proposedSize: NSSize(width: 792, height: 584),
                                                                      cellSize: cell))
        XCTAssertTrue(TerminalWindowSizeHelper.shouldLazyFitWindow(from: current,
                                                                     proposedSize: NSSize(width: 791, height: 600),
                                                                     cellSize: cell))
        XCTAssertTrue(TerminalWindowSizeHelper.shouldLazyFitWindow(from: current,
                                                                     proposedSize: NSSize(width: 800, height: 583),
                                                                     cellSize: cell))
        XCTAssertTrue(TerminalWindowSizeHelper.shouldLazyFitWindow(from: current,
                                                                     proposedSize: NSSize(width: 801, height: 600),
                                                                     cellSize: cell))
    }

    func testResizeSnapPolicyHandlesControlModifierEdgePercentageAndZeroCellSize() {
        let cell = NSSize(width: 10, height: 20)
        let size = NSSize(width: 800, height: 600)

        let normal = TerminalWindowSizeHelper.snapPolicy(
            windowType: .WINDOW_TYPE_NORMAL,
            proposedFrameSize: size,
            currentWindowSize: size,
            isOwnWindow: true,
            modifierFlags: [],
            disableSnap: false,
            accessibilityResizing: false,
            charSize: cell
        )
        XCTAssertTrue(normal.snapWidth)
        XCTAssertTrue(normal.snapHeight)

        let controlOnly = TerminalWindowSizeHelper.snapPolicy(
            windowType: .WINDOW_TYPE_NORMAL,
            proposedFrameSize: size,
            currentWindowSize: size,
            isOwnWindow: true,
            modifierFlags: [.control],
            disableSnap: false,
            accessibilityResizing: false,
            charSize: cell
        )
        XCTAssertFalse(controlOnly.snapWidth)
        XCTAssertFalse(controlOnly.snapHeight)

        let controlAndShift = TerminalWindowSizeHelper.snapPolicy(
            windowType: .WINDOW_TYPE_NORMAL,
            proposedFrameSize: size,
            currentWindowSize: size,
            isOwnWindow: true,
            modifierFlags: [.control, .shift],
            disableSnap: false,
            accessibilityResizing: false,
            charSize: cell
        )
        XCTAssertTrue(controlAndShift.snapWidth)
        XCTAssertTrue(controlAndShift.snapHeight)

        for flags: (isOwn: Bool, disable: Bool, ax: Bool) in [(false, false, false), (true, true, false), (true, false, true)] {
            let policy = TerminalWindowSizeHelper.snapPolicy(
                windowType: .WINDOW_TYPE_NORMAL,
                proposedFrameSize: size,
                currentWindowSize: size,
                isOwnWindow: flags.isOwn,
                modifierFlags: [],
                disableSnap: flags.disable,
                accessibilityResizing: flags.ax,
                charSize: cell
            )
            XCTAssertFalse(policy.snapWidth)
            XCTAssertFalse(policy.snapHeight)
        }

        for type: iTermWindowType in [.WINDOW_TYPE_LEFT_PERCENTAGE, .WINDOW_TYPE_RIGHT_PERCENTAGE] {
            let sameHeight = TerminalWindowSizeHelper.snapPolicy(
                windowType: type,
                proposedFrameSize: NSSize(width: 750, height: 600),
                currentWindowSize: size,
                isOwnWindow: true,
                modifierFlags: [],
                disableSnap: false,
                accessibilityResizing: false,
                charSize: cell
            )
            XCTAssertTrue(sameHeight.snapWidth)
            XCTAssertFalse(sameHeight.snapHeight)
        }

        for type: iTermWindowType in [.WINDOW_TYPE_TOP_PERCENTAGE, .WINDOW_TYPE_BOTTOM_PERCENTAGE] {
            let sameWidth = TerminalWindowSizeHelper.snapPolicy(
                windowType: type,
                proposedFrameSize: NSSize(width: 800, height: 500),
                currentWindowSize: size,
                isOwnWindow: true,
                modifierFlags: [],
                disableSnap: false,
                accessibilityResizing: false,
                charSize: cell
            )
            XCTAssertFalse(sameWidth.snapWidth)
            XCTAssertTrue(sameWidth.snapHeight)
        }

        let zeroWidth = TerminalWindowSizeHelper.snapPolicy(
            windowType: .WINDOW_TYPE_NORMAL,
            proposedFrameSize: size,
            currentWindowSize: size,
            isOwnWindow: true,
            modifierFlags: [],
            disableSnap: false,
            accessibilityResizing: false,
            charSize: NSSize(width: 0, height: 20)
        )
        XCTAssertFalse(zeroWidth.snapWidth)
        XCTAssertTrue(zeroWidth.snapHeight)

        let zeroHeight = TerminalWindowSizeHelper.snapPolicy(
            windowType: .WINDOW_TYPE_NORMAL,
            proposedFrameSize: size,
            currentWindowSize: size,
            isOwnWindow: true,
            modifierFlags: [],
            disableSnap: false,
            accessibilityResizing: false,
            charSize: NSSize(width: 10, height: 0)
        )
        XCTAssertTrue(zeroHeight.snapWidth)
        XCTAssertFalse(zeroHeight.snapHeight)
    }

    func testSnappedWindowSizeAppliesGridRoundingMinTabHysteresisAndFillScreenSnap() {
        let identity: (NSSize) -> NSSize = { $0 }

        // Grid rounding with margins and decorations:
        // proposed 249x145, dec 10x20, internal 4x6 => tab 235x119
        // margins 8x4 => content minus margins 227x115 => 22x5 cells => 220x100 => +margins 228x104 => +dec 242x130
        let rounded = TerminalWindowSizeHelper.snappedWindowSize(
            inputs: .init(
                proposedFrameSize: NSSize(width: 249, height: 145),
                currentWindowSize: NSSize(width: 200, height: 100),
                senderSize: NSSize(width: 200, height: 100),
                isOwnWindow: true,
                windowType: .WINDOW_TYPE_NORMAL,
                modifierFlags: [],
                disableSnap: false,
                accessibilityResizing: false,
                charSize: NSSize(width: 10, height: 20),
                horizontalMargins: 8,
                verticalMargins: 4,
                decorationSize: NSSize(width: 10, height: 20),
                internalDecorationSize: NSSize(width: 4, height: 6),
                minTabSize: .zero,
                screenVisibleSize: NSSize(width: 1000, height: 800)
            ),
            contentSizeForTabSize: identity,
            tabSizeForContentSize: identity
        )
        XCTAssertEqual(rounded, NSSize(width: 242, height: 130))

        // minTabSize clamping
        let clamped = TerminalWindowSizeHelper.snappedWindowSize(
            inputs: .init(
                proposedFrameSize: NSSize(width: 100, height: 100),
                currentWindowSize: NSSize(width: 100, height: 100),
                senderSize: NSSize(width: 100, height: 100),
                isOwnWindow: true,
                windowType: .WINDOW_TYPE_NORMAL,
                modifierFlags: [],
                disableSnap: false,
                accessibilityResizing: false,
                charSize: NSSize(width: 10, height: 20),
                horizontalMargins: 0,
                verticalMargins: 0,
                decorationSize: NSSize(width: 10, height: 20),
                internalDecorationSize: .zero,
                minTabSize: NSSize(width: 300, height: 200),
                screenVisibleSize: NSSize(width: 1000, height: 800)
            ),
            contentSizeForTabSize: identity,
            tabSizeForContentSize: identity
        )
        XCTAssertEqual(clamped, NSSize(width: 310, height: 220))

        // Half-cell hysteresis keeps senderSize when delta < floor(charSize / 2)
        let hysteresisHeld = TerminalWindowSizeHelper.snappedWindowSize(
            inputs: .init(
                proposedFrameSize: NSSize(width: 204, height: 209),
                currentWindowSize: NSSize(width: 204, height: 209),
                senderSize: NSSize(width: 204, height: 209),
                isOwnWindow: true,
                windowType: .WINDOW_TYPE_NORMAL,
                modifierFlags: [],
                disableSnap: false,
                accessibilityResizing: false,
                charSize: NSSize(width: 10, height: 20),
                horizontalMargins: 0,
                verticalMargins: 0,
                decorationSize: .zero,
                internalDecorationSize: .zero,
                minTabSize: .zero,
                screenVisibleSize: NSSize(width: 1000, height: 800)
            ),
            contentSizeForTabSize: identity,
            tabSizeForContentSize: identity
        )
        XCTAssertEqual(hysteresisHeld, NSSize(width: 204, height: 209))

        // Hysteresis releases when delta >= floor(charSize / 2)
        let hysteresisReleased = TerminalWindowSizeHelper.snappedWindowSize(
            inputs: .init(
                proposedFrameSize: NSSize(width: 205, height: 210),
                currentWindowSize: NSSize(width: 205, height: 210),
                senderSize: NSSize(width: 205, height: 210),
                isOwnWindow: true,
                windowType: .WINDOW_TYPE_NORMAL,
                modifierFlags: [],
                disableSnap: false,
                accessibilityResizing: false,
                charSize: NSSize(width: 10, height: 20),
                horizontalMargins: 0,
                verticalMargins: 0,
                decorationSize: .zero,
                internalDecorationSize: .zero,
                minTabSize: .zero,
                screenVisibleSize: NSSize(width: 1000, height: 800)
            ),
            contentSizeForTabSize: identity,
            tabSizeForContentSize: identity
        )
        XCTAssertEqual(hysteresisReleased, NSSize(width: 200, height: 200))

        // Fill-screen edge snap: screen 207x215 => snapped 200x200; snappedMargin = 7, 15
        // desired 205x210 => desiredMargin = 2 <= ceil(7/2)=4, 5 <= ceil(15/2)=8 => snaps to screen
        let filled = TerminalWindowSizeHelper.snappedWindowSize(
            inputs: .init(
                proposedFrameSize: NSSize(width: 205, height: 210),
                currentWindowSize: NSSize(width: 180, height: 180),
                senderSize: NSSize(width: 180, height: 180),
                isOwnWindow: true,
                windowType: .WINDOW_TYPE_NORMAL,
                modifierFlags: [],
                disableSnap: false,
                accessibilityResizing: false,
                charSize: NSSize(width: 10, height: 20),
                horizontalMargins: 0,
                verticalMargins: 0,
                decorationSize: .zero,
                internalDecorationSize: .zero,
                minTabSize: .zero,
                screenVisibleSize: NSSize(width: 207, height: 215)
            ),
            contentSizeForTabSize: identity,
            tabSizeForContentSize: identity
        )
        XCTAssertEqual(filled, NSSize(width: 207, height: 215))

        // Farther than half snapped margin does not snap to screen
        let notFilled = TerminalWindowSizeHelper.snappedWindowSize(
            inputs: .init(
                proposedFrameSize: NSSize(width: 202, height: 205),
                currentWindowSize: NSSize(width: 180, height: 180),
                senderSize: NSSize(width: 180, height: 180),
                isOwnWindow: true,
                windowType: .WINDOW_TYPE_NORMAL,
                modifierFlags: [],
                disableSnap: false,
                accessibilityResizing: false,
                charSize: NSSize(width: 10, height: 20),
                horizontalMargins: 0,
                verticalMargins: 0,
                decorationSize: .zero,
                internalDecorationSize: .zero,
                minTabSize: .zero,
                screenVisibleSize: NSSize(width: 207, height: 215)
            ),
            contentSizeForTabSize: identity,
            tabSizeForContentSize: identity
        )
        XCTAssertEqual(notFilled, NSSize(width: 200, height: 200))
    }

    func testStandardFrameRespectsLionFullScreenKeyDownAndShiftXOR() {
        let current = NSRect(x: 100, y: 200, width: 500, height: 400)
        let defaultFrame = NSRect(x: 0, y: 50, width: 1440, height: 850)
        let verticalOnlyExpected = NSRect(x: 100, y: 50, width: 500, height: 850)

        XCTAssertEqual(
            TerminalWindowSizeHelper.standardFrame(
                currentFrame: current,
                defaultFrame: defaultFrame,
                inLionFullScreen: true,
                maximizeVerticallyPreference: true,
                isKeyDownEvent: true,
                shiftPressed: true
            ),
            defaultFrame
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.standardFrame(
                currentFrame: current,
                defaultFrame: defaultFrame,
                inLionFullScreen: false,
                maximizeVerticallyPreference: true,
                isKeyDownEvent: true,
                shiftPressed: true
            ),
            verticalOnlyExpected
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.standardFrame(
                currentFrame: current,
                defaultFrame: defaultFrame,
                inLionFullScreen: false,
                maximizeVerticallyPreference: false,
                isKeyDownEvent: true,
                shiftPressed: true
            ),
            defaultFrame
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.standardFrame(
                currentFrame: current,
                defaultFrame: defaultFrame,
                inLionFullScreen: false,
                maximizeVerticallyPreference: false,
                isKeyDownEvent: false,
                shiftPressed: true
            ),
            verticalOnlyExpected
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.standardFrame(
                currentFrame: current,
                defaultFrame: defaultFrame,
                inLionFullScreen: false,
                maximizeVerticallyPreference: true,
                isKeyDownEvent: false,
                shiftPressed: true
            ),
            defaultFrame
        )
    }

    func testUpdatedPercentageAfterLiveResizeUpdatesAxesAndGuardsZeroScreen() {
        let helper = TerminalWindowSizeHelper()
        let initial = iTermPercentage(width: 50, height: 40)

        let topUpdated = helper.updatedPercentageAfterLiveResize(
            windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
            currentPercentage: initial,
            frameSize: NSSize(width: 600, height: 300),
            edgeSpanningScreenSize: NSSize(width: 1200, height: 600),
            isMovingScreen: false
        )
        XCTAssertEqual(topUpdated.width, 50)
        XCTAssertEqual(topUpdated.height, 50)

        let topSkippedNegativeHeight = helper.updatedPercentageAfterLiveResize(
            windowType: .WINDOW_TYPE_BOTTOM_PERCENTAGE,
            currentPercentage: iTermPercentage(width: 80, height: -1),
            frameSize: NSSize(width: 300, height: 300),
            edgeSpanningScreenSize: NSSize(width: 1000, height: 1000),
            isMovingScreen: false
        )
        XCTAssertEqual(topSkippedNegativeHeight.width, 30)
        XCTAssertEqual(topSkippedNegativeHeight.height, -1)

        let topMoving = helper.updatedPercentageAfterLiveResize(
            windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
            currentPercentage: initial,
            frameSize: NSSize(width: 100, height: 100),
            edgeSpanningScreenSize: NSSize(width: 1000, height: 1000),
            isMovingScreen: true
        )
        XCTAssertEqual(topMoving.width, initial.width)
        XCTAssertEqual(topMoving.height, initial.height)

        let zeroScreen = helper.updatedPercentageAfterLiveResize(
            windowType: .WINDOW_TYPE_LEFT_PERCENTAGE,
            currentPercentage: initial,
            frameSize: NSSize(width: 400, height: 300),
            edgeSpanningScreenSize: .zero,
            isMovingScreen: false
        )
        XCTAssertEqual(zeroScreen.width, initial.width)
        XCTAssertEqual(zeroScreen.height, initial.height)

        let leftUpdated = helper.updatedPercentageAfterLiveResize(
            windowType: .WINDOW_TYPE_LEFT_PERCENTAGE,
            currentPercentage: iTermPercentage(width: -1, height: 60),
            frameSize: NSSize(width: 400, height: 450),
            edgeSpanningScreenSize: NSSize(width: 1000, height: 900),
            isMovingScreen: false
        )
        XCTAssertEqual(leftUpdated.width, -1)
        XCTAssertEqual(leftUpdated.height, 50)
    }

    func testClampedSessionGridSizeRespectsMinimumsAndMaxGrowth() {
        let mins = TerminalWindowSizeHelper.clampedSessionGridSize(
            requestedRows: 1,
            requestedColumns: 5,
            currentRows: 24,
            lineHeight: 20,
            maxFrameSize: NSSize(width: 1440, height: 900),
            decorationSize: NSSize(width: 0, height: 28),
            currentTabSize: NSSize(width: 800, height: 500)
        )
        XCTAssertEqual(mins.width, 20)
        XCTAssertEqual(mins.height, 2)

        // maxTabHeight = 900 - 28 = 872, maxGrowth = 872 - 800 = 72, maxNewRows = 3
        // requested 30 from current 24 => newRows = 6 > 3 => clamped height = 27
        let capped = TerminalWindowSizeHelper.clampedSessionGridSize(
            requestedRows: 30,
            requestedColumns: 80,
            currentRows: 24,
            lineHeight: 20,
            maxFrameSize: NSSize(width: 1440, height: 900),
            decorationSize: NSSize(width: 0, height: 28),
            currentTabSize: NSSize(width: 800, height: 800)
        )
        XCTAssertEqual(capped.width, 80)
        XCTAssertEqual(capped.height, 27)

        let zeroLineHeight = TerminalWindowSizeHelper.clampedSessionGridSize(
            requestedRows: 40,
            requestedColumns: 100,
            currentRows: 24,
            lineHeight: 0,
            maxFrameSize: NSSize(width: 1440, height: 900),
            decorationSize: NSSize(width: 0, height: 28),
            currentTabSize: NSSize(width: 800, height: 800)
        )
        XCTAssertEqual(zeroLineHeight.width, 100)
        XCTAssertEqual(zeroLineHeight.height, 40)
    }

    func testTabBarVisibilityResizeDecisionAndExcursionDetection() {
        let initial = TerminalWindowSizeHelper.tabBarVisibilityResizeDecision(
            willShowTabBar: true,
            willHideTabBar: false,
            windowNeedsInitialSize: true,
            generallyPreserveWindowSize: true,
            preserveOnlyIfExcursion: true,
            wouldCauseExcursion: true,
            excursionPrevented: false
        )
        XCTAssertTrue(initial.shouldResizeWindow)
        XCTAssertFalse(initial.nextExcursionPrevented)

        let prevented = TerminalWindowSizeHelper.tabBarVisibilityResizeDecision(
            willShowTabBar: true,
            willHideTabBar: false,
            windowNeedsInitialSize: false,
            generallyPreserveWindowSize: true,
            preserveOnlyIfExcursion: true,
            wouldCauseExcursion: true,
            excursionPrevented: false
        )
        XCTAssertFalse(prevented.shouldResizeWindow)
        XCTAssertTrue(prevented.nextExcursionPrevented)

        let clearedOnHide = TerminalWindowSizeHelper.tabBarVisibilityResizeDecision(
            willShowTabBar: false,
            willHideTabBar: true,
            windowNeedsInitialSize: false,
            generallyPreserveWindowSize: false,
            preserveOnlyIfExcursion: false,
            wouldCauseExcursion: false,
            excursionPrevented: true
        )
        XCTAssertFalse(clearedOnHide.shouldResizeWindow)
        XCTAssertFalse(clearedOnHide.nextExcursionPrevented)

        let screen = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let inside = NSRect(x: 100, y: 100, width: 500, height: 400)
        let overflowing = NSRect(x: 100, y: 100, width: 950, height: 400)
        let alreadyOutside = NSRect(x: -10, y: 100, width: 500, height: 400)
        let nanRect = NSRect(x: CGFloat.nan, y: 0, width: 500, height: 400)

        XCTAssertFalse(TerminalWindowSizeHelper.wouldFrameCauseExcursion(nanRect, currentFrame: inside, screenVisibleFrame: screen))
        XCTAssertFalse(TerminalWindowSizeHelper.wouldFrameCauseExcursion(overflowing, currentFrame: alreadyOutside, screenVisibleFrame: screen))
        XCTAssertFalse(TerminalWindowSizeHelper.wouldFrameCauseExcursion(inside, currentFrame: inside, screenVisibleFrame: screen))
        XCTAssertTrue(TerminalWindowSizeHelper.wouldFrameCauseExcursion(overflowing, currentFrame: inside, screenVisibleFrame: screen))
    }

    func testWindowDecorationContentSize() {
        let topVisible = TerminalWindowSizeHelper.windowDecorationContentSize(
            tabBarFlashing: false,
            tabBarShouldBeVisible: true,
            tabPosition: .topTab,
            tabBarVisibleInAccessory: false,
            tabBarHeight: 28,
            usePreferredLeftTabBarWidth: false,
            leftTabBarPreferredWidth: 160,
            leftTabBarWidth: 120,
            drawWindowTitleInPlaceOfTabBar: false,
            titleBarTabBarHeight: 24,
            divisionViewVisible: true,
            statusBarOutsideTabView: true,
            statusBarHeight: 22
        )
        XCTAssertEqual(topVisible, NSSize(width: 0, height: 51))

        let topAccessory = TerminalWindowSizeHelper.windowDecorationContentSize(
            tabBarFlashing: false,
            tabBarShouldBeVisible: true,
            tabPosition: .topTab,
            tabBarVisibleInAccessory: true,
            tabBarHeight: 28,
            usePreferredLeftTabBarWidth: false,
            leftTabBarPreferredWidth: 160,
            leftTabBarWidth: 120,
            drawWindowTitleInPlaceOfTabBar: false,
            titleBarTabBarHeight: 24,
            divisionViewVisible: false,
            statusBarOutsideTabView: false,
            statusBarHeight: 22
        )
        XCTAssertEqual(topAccessory, .zero)

        let leftPreferred = TerminalWindowSizeHelper.windowDecorationContentSize(
            tabBarFlashing: false,
            tabBarShouldBeVisible: true,
            tabPosition: .leftTab,
            tabBarVisibleInAccessory: false,
            tabBarHeight: 28,
            usePreferredLeftTabBarWidth: true,
            leftTabBarPreferredWidth: 160,
            leftTabBarWidth: 120,
            drawWindowTitleInPlaceOfTabBar: false,
            titleBarTabBarHeight: 24,
            divisionViewVisible: false,
            statusBarOutsideTabView: false,
            statusBarHeight: 22
        )
        XCTAssertEqual(leftPreferred, NSSize(width: 160, height: 0))

        let titleInPlace = TerminalWindowSizeHelper.windowDecorationContentSize(
            tabBarFlashing: true,
            tabBarShouldBeVisible: true,
            tabPosition: .topTab,
            tabBarVisibleInAccessory: false,
            tabBarHeight: 28,
            usePreferredLeftTabBarWidth: false,
            leftTabBarPreferredWidth: 160,
            leftTabBarWidth: 120,
            drawWindowTitleInPlaceOfTabBar: true,
            titleBarTabBarHeight: 24,
            divisionViewVisible: false,
            statusBarOutsideTabView: false,
            statusBarHeight: 22
        )
        XCTAssertEqual(titleInPlace, NSSize(width: 0, height: 24))
    }

    func testWindowWillResizeDecisionPrecedence() {
        let current = NSSize(width: 800, height: 600)
        let visible = NSSize(width: 1440, height: 900)

        XCTAssertEqual(
            TerminalWindowSizeHelper.windowWillResizeDecision(
                currentWindowSize: current,
                windowType: .WINDOW_TYPE_MAXIMIZED,
                togglingLionFullScreen: true,
                lionFullScreen: false,
                hasScreen: true,
                isMovingScreen: false,
                resizingForTiling: false,
                sizeLocked: true,
                windowTypeSupportsSizeLock: true,
                hasCurrentTab: true,
                visibleFrameIgnoringHiddenDockSize: visible
            ),
            .acceptProposed
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.windowWillResizeDecision(
                currentWindowSize: current,
                windowType: .WINDOW_TYPE_MAXIMIZED,
                togglingLionFullScreen: false,
                lionFullScreen: false,
                hasScreen: true,
                isMovingScreen: false,
                resizingForTiling: false,
                sizeLocked: false,
                windowTypeSupportsSizeLock: false,
                hasCurrentTab: true,
                visibleFrameIgnoringHiddenDockSize: visible
            ),
            .blockWithSize(visible, recordResizeTime: true)
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.windowWillResizeDecision(
                currentWindowSize: current,
                windowType: .WINDOW_TYPE_NORMAL,
                togglingLionFullScreen: false,
                lionFullScreen: false,
                hasScreen: true,
                isMovingScreen: false,
                resizingForTiling: false,
                sizeLocked: true,
                windowTypeSupportsSizeLock: true,
                hasCurrentTab: true,
                visibleFrameIgnoringHiddenDockSize: visible
            ),
            .blockWithSize(current, recordResizeTime: true)
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.windowWillResizeDecision(
                currentWindowSize: current,
                windowType: .WINDOW_TYPE_NORMAL,
                togglingLionFullScreen: false,
                lionFullScreen: false,
                hasScreen: true,
                isMovingScreen: false,
                resizingForTiling: false,
                sizeLocked: false,
                windowTypeSupportsSizeLock: true,
                hasCurrentTab: false,
                visibleFrameIgnoringHiddenDockSize: visible
            ),
            .acceptProposed
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.windowWillResizeDecision(
                currentWindowSize: current,
                windowType: .WINDOW_TYPE_LEFT_PERCENTAGE,
                togglingLionFullScreen: false,
                lionFullScreen: false,
                hasScreen: true,
                isMovingScreen: false,
                resizingForTiling: false,
                sizeLocked: false,
                windowTypeSupportsSizeLock: false,
                hasCurrentTab: true,
                visibleFrameIgnoringHiddenDockSize: visible
            ),
            .snap(recordResizeTime: true)
        )
        XCTAssertEqual(
            TerminalWindowSizeHelper.windowWillResizeDecision(
                currentWindowSize: current,
                windowType: .WINDOW_TYPE_NORMAL,
                togglingLionFullScreen: false,
                lionFullScreen: false,
                hasScreen: true,
                isMovingScreen: false,
                resizingForTiling: false,
                sizeLocked: false,
                windowTypeSupportsSizeLock: true,
                hasCurrentTab: true,
                visibleFrameIgnoringHiddenDockSize: visible
            ),
            .snap(recordResizeTime: false)
        )
    }

    func testPerformCloseLeavesOtherTerminalOpen() {
        let other = TerminalWindowTestFixture()
        defer { other.close() }
        let target = TerminalWindowTestFixture()
        let window = target.window
        XCTAssertTrue(window.isVisible)
        // Unlike close(), performClose sends windowShouldClose: first.
        window.performClose(nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(other.window.isVisible)
        XCTAssertNotNil(other.terminal.currentSession())
    }

    func testWindowCloseAndLiveResizePolicies() {
        XCTAssertTrue(PseudoTerminal.shouldPromptOnWindowClose(hasPromptOnCloseReason: true, confirmClosingMultipleTabs: false, numRunningSessions: 1))
        XCTAssertTrue(PseudoTerminal.shouldPromptOnWindowClose(hasPromptOnCloseReason: false, confirmClosingMultipleTabs: true, numRunningSessions: 2))
        XCTAssertFalse(PseudoTerminal.shouldPromptOnWindowClose(hasPromptOnCloseReason: false, confirmClosingMultipleTabs: true, numRunningSessions: 1))

        XCTAssertTrue(PseudoTerminal.shouldForceNonResizableTitleNoteOnLiveResize(windowTitleIsVisible: true, windowType: .WINDOW_TYPE_MAXIMIZED))
        XCTAssertTrue(PseudoTerminal.shouldForceNonResizableTitleNoteOnLiveResize(windowTitleIsVisible: true, windowType: .WINDOW_TYPE_TOP_PERCENTAGE))
        XCTAssertFalse(PseudoTerminal.shouldForceNonResizableTitleNoteOnLiveResize(windowTitleIsVisible: false, windowType: .WINDOW_TYPE_MAXIMIZED))
        XCTAssertFalse(PseudoTerminal.shouldForceNonResizableTitleNoteOnLiveResize(windowTitleIsVisible: true, windowType: .WINDOW_TYPE_NORMAL))

        XCTAssertTrue(PseudoTerminal.shouldShowWindowSizeOverlayOnLiveResize(windowTitleIsVisible: false, anyFullScreen: false))
        XCTAssertFalse(PseudoTerminal.shouldShowWindowSizeOverlayOnLiveResize(windowTitleIsVisible: true, anyFullScreen: false))
        XCTAssertFalse(PseudoTerminal.shouldShowWindowSizeOverlayOnLiveResize(windowTitleIsVisible: false, anyFullScreen: true))
    }

    func testWave26LifecycleAndFittingPolicies() {
        XCTAssertTrue(PseudoTerminal.shouldAutoHideHotkeyWindowOnResignKey(openingSheet: false, characterPanelOpen: false, securityAgentActive: false))
        XCTAssertFalse(PseudoTerminal.shouldAutoHideHotkeyWindowOnResignKey(openingSheet: true, characterPanelOpen: false, securityAgentActive: false))
        XCTAssertFalse(PseudoTerminal.shouldAutoHideHotkeyWindowOnResignKey(openingSheet: false, characterPanelOpen: true, securityAgentActive: false))
        XCTAssertFalse(PseudoTerminal.shouldAutoHideHotkeyWindowOnResignKey(openingSheet: false, characterPanelOpen: false, securityAgentActive: true))

        XCTAssertFalse(PseudoTerminal.shouldFitWindowOnScrollerStyleChange(screenMaxX: 1440.0, windowMaxX: 1440.4))
        XCTAssertTrue(PseudoTerminal.shouldFitWindowOnScrollerStyleChange(screenMaxX: 1440.0, windowMaxX: 1439.0))

        XCTAssertTrue(PseudoTerminal.shouldUseBugfixView(hasShortcutAccessory: false))
        XCTAssertFalse(PseudoTerminal.shouldUseBugfixView(hasShortcutAccessory: true))
    }
}
