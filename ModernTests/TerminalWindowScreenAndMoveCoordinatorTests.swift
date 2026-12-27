//
//  TerminalWindowScreenAndMoveCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class TerminalWindowScreenAndMoveCoordinatorTests: XCTestCase {
    func testAdjustedRectSkipsFixedAndFullscreenWindowTypes() {
        let base = NSRect(x: 10, y: 20, width: 800, height: 600)
        let skipped: [iTermWindowType] = [
            .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
            .WINDOW_TYPE_LION_FULL_SCREEN,
            .WINDOW_TYPE_TOP_PERCENTAGE,
            .WINDOW_TYPE_BOTTOM_PERCENTAGE,
            .WINDOW_TYPE_MAXIMIZED,
            .WINDOW_TYPE_COMPACT_MAXIMIZED
        ]
        for type in skipped {
            XCTAssertEqual(
                TerminalWindowScreenAndMoveCoordinator.adjustedRect(base, windowType: type, widthAdjustment: 17),
                base,
                "Window type \(type.rawValue) should not adjust width"
            )
        }
    }

    func testAdjustedRectAppliesDeltaForResizableWindowTypes() {
        let base = NSRect(x: 10, y: 20, width: 800, height: 600)
        let expected = NSRect(x: 10, y: 20, width: 815, height: 600)
        let adjustable: [iTermWindowType] = [
            .WINDOW_TYPE_NORMAL,
            .WINDOW_TYPE_COMPACT,
            .WINDOW_TYPE_NO_TITLE_BAR,
            .WINDOW_TYPE_ACCESSORY,
            .WINDOW_TYPE_CENTERED,
            .WINDOW_TYPE_LEFT_PERCENTAGE,
            .WINDOW_TYPE_RIGHT_PERCENTAGE,
            .WINDOW_TYPE_TOP_CELLS,
            .WINDOW_TYPE_BOTTOM_CELLS,
            .WINDOW_TYPE_LEFT_CELLS,
            .WINDOW_TYPE_RIGHT_CELLS
        ]
        for type in adjustable {
            XCTAssertEqual(
                TerminalWindowScreenAndMoveCoordinator.adjustedRect(base, windowType: type, widthAdjustment: 15),
                expected,
                "Window type \(type.rawValue) should adjust width"
            )
        }
    }

    func testShouldDropScreenAnchor() {
        XCTAssertTrue(
            TerminalWindowScreenAndMoveCoordinator.shouldDropScreenAnchor(
                wasMoving: true,
                isAnchored: true,
                screenBefore: 0,
                screenAfter: 1
            )
        )
        XCTAssertFalse(
            TerminalWindowScreenAndMoveCoordinator.shouldDropScreenAnchor(
                wasMoving: true,
                isAnchored: true,
                screenBefore: 0,
                screenAfter: 0
            )
        )
        XCTAssertFalse(
            TerminalWindowScreenAndMoveCoordinator.shouldDropScreenAnchor(
                wasMoving: false,
                isAnchored: true,
                screenBefore: 0,
                screenAfter: 1
            )
        )
        XCTAssertFalse(
            TerminalWindowScreenAndMoveCoordinator.shouldDropScreenAnchor(
                wasMoving: true,
                isAnchored: false,
                screenBefore: 0,
                screenAfter: 1
            )
        )
    }

    func testShouldBounceMetalForBackingScaleChange() {
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldBounceMetalForBackingScaleChange(previous: 2.0, current: 2.0))
        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldBounceMetalForBackingScaleChange(previous: 1.0, current: 2.0))
    }

    func testWidthAdjustmentAndFlags() {
        let terminal = PseudoTerminal()
        let coordinator = TerminalWindowScreenAndMoveCoordinator(terminal: terminal)

        coordinator.updateWidthAdjustment(savedScrollerWidth: 15, preferredWidth: 0)
        XCTAssertEqual(coordinator.widthAdjustment, -15)

        coordinator.clearWidthAdjustment()
        XCTAssertEqual(coordinator.widthAdjustment, 0)

        coordinator.markNeedsCanonicalize()
        coordinator.canonicalizeIfNeeded()
        coordinator.markConstrainFrameAfterDeminiaturization()
        coordinator.constrainFrameAfterDeminiaturizationIfNeeded()
    }

    func testScreenFrameKindClassification() {
        let fullScreenTypes: [iTermWindowType] = [
            .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
            .WINDOW_TYPE_LION_FULL_SCREEN
        ]
        for type in fullScreenTypes {
            XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.screenFrameKind(for: type), .fullScreen)
        }

        let edgeSpanningTypes: [iTermWindowType] = [
            .WINDOW_TYPE_BOTTOM_CELLS,
            .WINDOW_TYPE_TOP_CELLS,
            .WINDOW_TYPE_LEFT_CELLS,
            .WINDOW_TYPE_RIGHT_CELLS
        ]
        for type in edgeSpanningTypes {
            XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.screenFrameKind(for: type), .edgeSpanning)
        }

        let visibleTypes: [iTermWindowType] = [
            .WINDOW_TYPE_NORMAL,
            .WINDOW_TYPE_TOP_PERCENTAGE,
            .WINDOW_TYPE_BOTTOM_PERCENTAGE,
            .WINDOW_TYPE_LEFT_PERCENTAGE,
            .WINDOW_TYPE_RIGHT_PERCENTAGE,
            .WINDOW_TYPE_NO_TITLE_BAR,
            .WINDOW_TYPE_COMPACT,
            .WINDOW_TYPE_ACCESSORY,
            .WINDOW_TYPE_MAXIMIZED,
            .WINDOW_TYPE_COMPACT_MAXIMIZED,
            .WINDOW_TYPE_CENTERED
        ]
        for type in visibleTypes {
            XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.screenFrameKind(for: type), .visible)
        }
    }

    func testEdgeSpanningScreenFrameRules() {
        let full = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let noMenu = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let noDock = NSRect(x: 0, y: 50, width: 1440, height: 825)

        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.edgeSpanningScreenFrame(
                floats: true,
                menuBarHidden: true,
                hasAnotherAppsFullScreenWindow: false,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrameIgnoringHiddenDock: noDock
            ),
            full
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.edgeSpanningScreenFrame(
                floats: true,
                menuBarHidden: true,
                hasAnotherAppsFullScreenWindow: true,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrameIgnoringHiddenDock: noDock
            ),
            noMenu
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.edgeSpanningScreenFrame(
                floats: true,
                menuBarHidden: false,
                hasAnotherAppsFullScreenWindow: false,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrameIgnoringHiddenDock: noDock
            ),
            noMenu
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.edgeSpanningScreenFrame(
                floats: false,
                menuBarHidden: true,
                hasAnotherAppsFullScreenWindow: false,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrameIgnoringHiddenDock: noDock
            ),
            noDock
        )
    }

    func testVisibleScreenFrameRules() {
        let full = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let noMenu = NSRect(x: 0, y: 0, width: 1440, height: 875)
        let visible = NSRect(x: 0, y: 60, width: 1440, height: 815)
        let lionSame = NSRect(x: 0, y: 0, width: 1440, height: 868)

        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.visibleScreenFrame(
                floats: true,
                menuBarHidden: true,
                isFullScreen: false,
                activeLionFullScreenFrameOnSameScreen: lionSame,
                otherScreenHasActiveLionFullScreen: true,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrame: visible
            ),
            full
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.visibleScreenFrame(
                floats: true,
                menuBarHidden: false,
                isFullScreen: false,
                activeLionFullScreenFrameOnSameScreen: lionSame,
                otherScreenHasActiveLionFullScreen: true,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrame: visible
            ),
            noMenu
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.visibleScreenFrame(
                floats: false,
                menuBarHidden: false,
                isFullScreen: true,
                activeLionFullScreenFrameOnSameScreen: lionSame,
                otherScreenHasActiveLionFullScreen: true,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrame: visible
            ),
            visible
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.visibleScreenFrame(
                floats: false,
                menuBarHidden: false,
                isFullScreen: false,
                activeLionFullScreenFrameOnSameScreen: lionSame,
                otherScreenHasActiveLionFullScreen: true,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrame: visible
            ),
            lionSame
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.visibleScreenFrame(
                floats: false,
                menuBarHidden: false,
                isFullScreen: false,
                activeLionFullScreenFrameOnSameScreen: nil,
                otherScreenHasActiveLionFullScreen: true,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrame: visible
            ),
            noMenu
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.visibleScreenFrame(
                floats: false,
                menuBarHidden: false,
                isFullScreen: false,
                activeLionFullScreenFrameOnSameScreen: nil,
                otherScreenHasActiveLionFullScreen: false,
                screenFrame: full,
                frameExceptMenuBar: noMenu,
                visibleFrame: visible
            ),
            visible
        )
    }

    func testWindowTypeEdgeAndDragPredicates() {
        let edgeTypes: Set<iTermWindowType> = [
            .WINDOW_TYPE_LEFT_PERCENTAGE,
            .WINDOW_TYPE_TOP_PERCENTAGE,
            .WINDOW_TYPE_BOTTOM_PERCENTAGE,
            .WINDOW_TYPE_RIGHT_PERCENTAGE,
            .WINDOW_TYPE_LEFT_CELLS,
            .WINDOW_TYPE_TOP_CELLS,
            .WINDOW_TYPE_BOTTOM_CELLS,
            .WINDOW_TYPE_RIGHT_CELLS
        ]
        let movableTypes: Set<iTermWindowType> = [
            .WINDOW_TYPE_NORMAL,
            .WINDOW_TYPE_NO_TITLE_BAR,
            .WINDOW_TYPE_COMPACT,
            .WINDOW_TYPE_ACCESSORY
        ]
        let allTypes: [iTermWindowType] = [
            .WINDOW_TYPE_NORMAL,
            .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
            .WINDOW_TYPE_LION_FULL_SCREEN,
            .WINDOW_TYPE_LEFT_PERCENTAGE,
            .WINDOW_TYPE_TOP_PERCENTAGE,
            .WINDOW_TYPE_BOTTOM_PERCENTAGE,
            .WINDOW_TYPE_RIGHT_PERCENTAGE,
            .WINDOW_TYPE_LEFT_CELLS,
            .WINDOW_TYPE_TOP_CELLS,
            .WINDOW_TYPE_BOTTOM_CELLS,
            .WINDOW_TYPE_RIGHT_CELLS,
            .WINDOW_TYPE_MAXIMIZED,
            .WINDOW_TYPE_COMPACT_MAXIMIZED,
            .WINDOW_TYPE_NO_TITLE_BAR,
            .WINDOW_TYPE_COMPACT,
            .WINDOW_TYPE_ACCESSORY,
            .WINDOW_TYPE_CENTERED
        ]
        for type in allTypes {
            XCTAssertEqual(
                TerminalWindowScreenAndMoveCoordinator.isEdgeWindowType(type),
                edgeTypes.contains(type),
                "Unexpected isEdgeWindowType for \(type.rawValue)"
            )
            XCTAssertEqual(
                TerminalWindowScreenAndMoveCoordinator.movesWhenDraggedOntoSelf(windowType: type),
                movableTypes.contains(type),
                "Unexpected movesWhenDraggedOntoSelf for \(type.rawValue)"
            )
        }
    }

    func testShouldPreserveMiniaturizedFrameAndTabDragOriginRestore() {
        let preserveMiniaturized: Set<iTermWindowType> = [
            .WINDOW_TYPE_NORMAL,
            .WINDOW_TYPE_NO_TITLE_BAR,
            .WINDOW_TYPE_ACCESSORY
        ]
        let restoreOrigin: Set<iTermWindowType> = [
            .WINDOW_TYPE_NORMAL,
            .WINDOW_TYPE_COMPACT,
            .WINDOW_TYPE_NO_TITLE_BAR,
            .WINDOW_TYPE_ACCESSORY
        ]
        let allTypes: [iTermWindowType] = [
            .WINDOW_TYPE_NORMAL,
            .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
            .WINDOW_TYPE_LION_FULL_SCREEN,
            .WINDOW_TYPE_LEFT_PERCENTAGE,
            .WINDOW_TYPE_TOP_PERCENTAGE,
            .WINDOW_TYPE_BOTTOM_PERCENTAGE,
            .WINDOW_TYPE_RIGHT_PERCENTAGE,
            .WINDOW_TYPE_LEFT_CELLS,
            .WINDOW_TYPE_TOP_CELLS,
            .WINDOW_TYPE_BOTTOM_CELLS,
            .WINDOW_TYPE_RIGHT_CELLS,
            .WINDOW_TYPE_MAXIMIZED,
            .WINDOW_TYPE_COMPACT_MAXIMIZED,
            .WINDOW_TYPE_NO_TITLE_BAR,
            .WINDOW_TYPE_COMPACT,
            .WINDOW_TYPE_ACCESSORY,
            .WINDOW_TYPE_CENTERED
        ]
        for type in allTypes {
            XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldPreserveMiniaturizedFrame(
                isMiniaturized: false,
                windowType: type
            ))
            XCTAssertEqual(
                TerminalWindowScreenAndMoveCoordinator.shouldPreserveMiniaturizedFrame(
                    isMiniaturized: true,
                    windowType: type
                ),
                preserveMiniaturized.contains(type),
                "Unexpected shouldPreserveMiniaturizedFrame for \(type.rawValue)"
            )
            XCTAssertEqual(
                TerminalWindowScreenAndMoveCoordinator.shouldRestoreOriginAfterTabDrag(windowType: type),
                restoreOrigin.contains(type),
                "Unexpected shouldRestoreOriginAfterTabDrag for \(type.rawValue)"
            )
        }
    }

    func testCanonicalizeActionCoversAllWindowTypes() {
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.canonicalizeAction(for: .WINDOW_TYPE_NORMAL), .updateScrollbarsAndFitTabs)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.canonicalizeAction(for: .WINDOW_TYPE_COMPACT), .updateScrollbarsAndFitTabs)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.canonicalizeAction(for: .WINDOW_TYPE_LION_FULL_SCREEN), .updateScrollbarsAndFitTabs)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.canonicalizeAction(for: .WINDOW_TYPE_MAXIMIZED), .setCanonicalFrame)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.canonicalizeAction(for: .WINDOW_TYPE_LEFT_PERCENTAGE), .setCanonicalFrame)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.canonicalizeAction(for: .WINDOW_TYPE_CENTERED), .setCanonicalFrame)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.canonicalizeAction(for: .WINDOW_TYPE_TOP_CELLS), .setCanonicalFrame)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.canonicalizeAction(for: .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN), .setTraditionalFullScreenFrame)
    }

    func testShouldFitTabsAfterTraditionalFullScreenCanonicalize() {
        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldFitTabsAfterTraditionalFullScreenCanonicalize(
            changedScrollBars: true,
            originalSize: NSSize(width: 800, height: 600),
            newSize: NSSize(width: 800, height: 600)
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldFitTabsAfterTraditionalFullScreenCanonicalize(
            changedScrollBars: false,
            originalSize: NSSize(width: 800, height: 600),
            newSize: NSSize(width: 800, height: 600)
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldFitTabsAfterTraditionalFullScreenCanonicalize(
            changedScrollBars: true,
            originalSize: NSSize(width: 800, height: 600),
            newSize: NSSize(width: 1024, height: 768)
        ))
    }

    func testDesiredWindowCollectionBehaviorForAccessoryNormalSpacesAndHotKeyWindows() {
        let accessory = TerminalWindowScreenAndMoveCoordinator.desiredWindowCollectionBehavior(
            current: [.canJoinAllSpaces],
            windowType: .WINDOW_TYPE_ACCESSORY,
            spaceSetting: .openInCurrentSpace,
            hotkeyWindowType: .none,
            hotkeyWindowsExcludedFromCycling: true,
            isHotKeyWindowOpen: false
        )
        XCTAssertEqual(accessory, [.fullScreenAuxiliary, .managed, .participatesInCycle])

        let normalAllSpaces = TerminalWindowScreenAndMoveCoordinator.desiredWindowCollectionBehavior(
            current: [],
            windowType: .WINDOW_TYPE_NORMAL,
            spaceSetting: .joinsAllSpaces,
            hotkeyWindowType: .none,
            hotkeyWindowsExcludedFromCycling: false,
            isHotKeyWindowOpen: false
        )
        XCTAssertEqual(normalAllSpaces, [.canJoinAllSpaces, .fullScreenPrimary])

        let closedHotKey = TerminalWindowScreenAndMoveCoordinator.desiredWindowCollectionBehavior(
            current: [.participatesInCycle],
            windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
            spaceSetting: .openInCurrentSpace,
            hotkeyWindowType: .floatingPanel,
            hotkeyWindowsExcludedFromCycling: false,
            isHotKeyWindowOpen: false
        )
        XCTAssertTrue(closedHotKey.contains(.fullScreenAuxiliary))
        XCTAssertTrue(closedHotKey.contains(.ignoresCycle))
        XCTAssertFalse(closedHotKey.contains(.participatesInCycle))

        let openHotKey = TerminalWindowScreenAndMoveCoordinator.desiredWindowCollectionBehavior(
            current: [.ignoresCycle],
            windowType: .WINDOW_TYPE_TOP_PERCENTAGE,
            spaceSetting: .openInCurrentSpace,
            hotkeyWindowType: .regular,
            hotkeyWindowsExcludedFromCycling: false,
            isHotKeyWindowOpen: true
        )
        XCTAssertTrue(openHotKey.contains(.fullScreenAuxiliary))
        XCTAssertTrue(openHotKey.contains(.participatesInCycle))
        XCTAssertFalse(openHotKey.contains(.ignoresCycle))
    }

    func testDraggedTabWindowPointScreenAndWindowTypePolicies() {
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldUsePointScreenForDraggedTabWindow(windowType: .WINDOW_TYPE_NORMAL))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldUsePointScreenForDraggedTabWindow(windowType: .WINDOW_TYPE_COMPACT))
        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldUsePointScreenForDraggedTabWindow(windowType: .WINDOW_TYPE_MAXIMIZED))
        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldUsePointScreenForDraggedTabWindow(windowType: .WINDOW_TYPE_TOP_PERCENTAGE))

        let traditionalFS = TerminalWindowScreenAndMoveCoordinator.draggedTabWindowTypes(
            currentWindowType: .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
            savedWindowType: .WINDOW_TYPE_MAXIMIZED,
            lionFullScreen: false,
            defaultWindowType: .WINDOW_TYPE_NORMAL
        )
        XCTAssertEqual(traditionalFS, .init(windowType: .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN, savedWindowType: .WINDOW_TYPE_MAXIMIZED))

        let lionFS = TerminalWindowScreenAndMoveCoordinator.draggedTabWindowTypes(
            currentWindowType: .WINDOW_TYPE_NORMAL,
            savedWindowType: .WINDOW_TYPE_COMPACT,
            lionFullScreen: true,
            defaultWindowType: .WINDOW_TYPE_NORMAL
        )
        XCTAssertEqual(lionFS, .init(windowType: .WINDOW_TYPE_COMPACT, savedWindowType: .WINDOW_TYPE_COMPACT))

        let percentage = TerminalWindowScreenAndMoveCoordinator.draggedTabWindowTypes(
            currentWindowType: .WINDOW_TYPE_TOP_PERCENTAGE,
            savedWindowType: .WINDOW_TYPE_TOP_PERCENTAGE,
            lionFullScreen: false,
            defaultWindowType: .WINDOW_TYPE_NORMAL
        )
        XCTAssertEqual(percentage, .init(windowType: .WINDOW_TYPE_NORMAL, savedWindowType: .WINDOW_TYPE_NORMAL))

        let accessory = TerminalWindowScreenAndMoveCoordinator.draggedTabWindowTypes(
            currentWindowType: .WINDOW_TYPE_ACCESSORY,
            savedWindowType: .WINDOW_TYPE_NORMAL,
            lionFullScreen: false,
            defaultWindowType: .WINDOW_TYPE_NORMAL
        )
        XCTAssertEqual(accessory, .init(windowType: .WINDOW_TYPE_ACCESSORY, savedWindowType: .WINDOW_TYPE_ACCESSORY))

        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.draggedTabPostCreateAction(newWindowType: .WINDOW_TYPE_NORMAL), .setFrameOrigin)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.draggedTabPostCreateAction(newWindowType: .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN), .makeKeyAndUpdatePresentation)
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.draggedTabPostCreateAction(newWindowType: .WINDOW_TYPE_MAXIMIZED), .none)
    }

    func testMovedWindowFrame() {
        let moved = TerminalWindowScreenAndMoveCoordinator.movedWindowFrame(
            originalFrame: NSRect(x: 100, y: 50, width: 400, height: 300),
            sourceScreenFrame: NSRect(x: 0, y: 0, width: 1000, height: 500),
            destinationScreenFrame: NSRect(x: 1000, y: 0, width: 2000, height: 1000)
        )
        XCTAssertEqual(moved, NSRect(x: 1200, y: 100, width: 400, height: 300))

        let clamped = TerminalWindowScreenAndMoveCoordinator.movedWindowFrame(
            originalFrame: NSRect(x: 900, y: 400, width: 800, height: 600),
            sourceScreenFrame: NSRect(x: 0, y: 0, width: 1000, height: 500),
            destinationScreenFrame: NSRect(x: 100, y: 50, width: 500, height: 300)
        )
        XCTAssertEqual(clamped, NSRect(x: 100, y: 50, width: 500, height: 300))

        let zeroSource = TerminalWindowScreenAndMoveCoordinator.movedWindowFrame(
            originalFrame: NSRect(x: 10, y: 20, width: 400, height: 300),
            sourceScreenFrame: .zero,
            destinationScreenFrame: NSRect(x: 50, y: 60, width: 300, height: 200)
        )
        XCTAssertEqual(zeroSource, NSRect(x: 50, y: 60, width: 300, height: 200))
    }

    func testWave30ScreenSelectionAnchorClearPointLookupAndRectEqualityPolicies() {
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenChoice(
                screenCount: 0,
                isAnchored: true,
                anchoredScreenNumber: 0,
                hasCurrentWindowScreen: true,
                screenNumberFromFirstProfile: 0
            ),
            .none
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenChoice(
                screenCount: 2,
                isAnchored: true,
                anchoredScreenNumber: 1,
                hasCurrentWindowScreen: true,
                screenNumberFromFirstProfile: 0
            ),
            .anchored(1)
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenChoice(
                screenCount: 2,
                isAnchored: true,
                anchoredScreenNumber: 5,
                hasCurrentWindowScreen: true,
                screenNumberFromFirstProfile: 0
            ),
            .currentWindow
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenChoice(
                screenCount: 2,
                isAnchored: false,
                anchoredScreenNumber: 0,
                hasCurrentWindowScreen: false,
                screenNumberFromFirstProfile: 1
            ),
            .firstProfile(1)
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenChoice(
                screenCount: 2,
                isAnchored: false,
                anchoredScreenNumber: 0,
                hasCurrentWindowScreen: false,
                screenNumberFromFirstProfile: -2
            ),
            .firstAvailable
        )

        let screenA = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let screenB = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldClearScreenAnchor(
            isAnchored: false,
            anchoredScreenNumber: 0,
            screenCount: 2,
            currentScreenFrame: screenA,
            targetScreenFrame: screenB
        ))
        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldClearScreenAnchor(
            isAnchored: true,
            anchoredScreenNumber: 2,
            screenCount: 2,
            currentScreenFrame: nil,
            targetScreenFrame: screenB
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldClearScreenAnchor(
            isAnchored: true,
            anchoredScreenNumber: 0,
            screenCount: 2,
            currentScreenFrame: screenA,
            targetScreenFrame: screenA
        ))
        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldClearScreenAnchor(
            isAnchored: true,
            anchoredScreenNumber: 0,
            screenCount: 2,
            currentScreenFrame: screenA,
            targetScreenFrame: screenB
        ))

        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.screenIndex(
                containing: NSPoint(x: 1500, y: 100),
                in: [screenA, screenB]
            ),
            1
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.screenIndex(
                containing: NSPoint(x: -500, y: -500),
                in: [screenA, screenB]
            ),
            0
        )

        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.approximatelyEqualRects(
            NSRect(x: 10.0, y: 20.0, width: 100.0, height: 200.0),
            NSRect(x: 10.25, y: 19.75, width: 100.25, height: 199.75),
            epsilon: 0.5
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.approximatelyEqualRects(
            NSRect(x: 10.0, y: 20.0, width: 100.0, height: 200.0),
            NSRect(x: 10.0, y: 20.0, width: 101.0, height: 200.0),
            epsilon: 0.5
        ))
    }

    func testWave35PreferredScreenAnchorChaseForceFrameAndUnionPolicies() {
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenNumber(
                screenNumber: -1,
                windowType: .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
                defaultScreenIndex: 2,
                cursorScreenIndex: 1
            ),
            2
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenNumber(
                screenNumber: -1,
                windowType: .WINDOW_TYPE_LION_FULL_SCREEN,
                defaultScreenIndex: nil,
                cursorScreenIndex: 1
            ),
            0
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenNumber(
                screenNumber: -2,
                windowType: .WINDOW_TYPE_NORMAL,
                defaultScreenIndex: 2,
                cursorScreenIndex: 1
            ),
            1
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.preferredScreenNumber(
                screenNumber: 3,
                windowType: .WINDOW_TYPE_NORMAL,
                defaultScreenIndex: 2,
                cursorScreenIndex: 1
            ),
            3
        )

        let outOfRange = TerminalWindowScreenAndMoveCoordinator.anchoredScreenResolution(screenNumber: 4, screenCount: 2)
        XCTAssertNil(outOfRange.screenIndex)
        XCTAssertEqual(outOfRange.anchoredNumber, -1)
        let inRange = TerminalWindowScreenAndMoveCoordinator.anchoredScreenResolution(screenNumber: 1, screenCount: 2)
        XCTAssertEqual(inRange.screenIndex, 1)
        XCTAssertEqual(inRange.anchoredNumber, 1)

        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldChaseAnchoredScreen(
            chaseEnabled: true, isAnchored: true, anchoredScreenNumber: 1, currentScreenIndex: 0, screenCount: 2
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldChaseAnchoredScreen(
            chaseEnabled: true, isAnchored: true, anchoredScreenNumber: 1, currentScreenIndex: 1, screenCount: 2
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldChaseAnchoredScreen(
            chaseEnabled: false, isAnchored: true, anchoredScreenNumber: 1, currentScreenIndex: 0, screenCount: 2
        ))

        let frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let force = NSRect(x: 100, y: 100, width: 800, height: 600)
        XCTAssertTrue(TerminalWindowScreenAndMoveCoordinator.shouldApplyForceFrame(
            currentFrame: frame, forceFrame: force, timeSinceBoot: 10, forceFrameUntil: 15, screenConfigMatches: true
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldApplyForceFrame(
            currentFrame: force, forceFrame: force, timeSinceBoot: 10, forceFrameUntil: 15, screenConfigMatches: true
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldApplyForceFrame(
            currentFrame: frame, forceFrame: .zero, timeSinceBoot: 10, forceFrameUntil: 15, screenConfigMatches: true
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldApplyForceFrame(
            currentFrame: frame, forceFrame: force, timeSinceBoot: 20, forceFrameUntil: 15, screenConfigMatches: true
        ))
        XCTAssertFalse(TerminalWindowScreenAndMoveCoordinator.shouldApplyForceFrame(
            currentFrame: frame, forceFrame: force, timeSinceBoot: 10, forceFrameUntil: 15, screenConfigMatches: false
        ))

        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.unionVisibleFrame(of: [
                NSRect(x: 0, y: 0, width: 1000, height: 800),
                NSRect(x: 1000, y: -100, width: 500, height: 900)
            ]),
            NSRect(x: 0, y: -100, width: 1500, height: 900)
        )
        XCTAssertEqual(TerminalWindowScreenAndMoveCoordinator.unionVisibleFrame(of: []), .zero)
    }

    func testWave36InitialFrameSavedWindowTypeAndMinWidthPolicies() {
        let defaultFrame = NSRect(x: 131, y: 73, width: 400, height: 400)
        let dockVisible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let tradFS = NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let baseVisible = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let destVisible = NSRect(x: 1440, y: 25, width: 500, height: 450)

        let maximized = TerminalWindowScreenAndMoveCoordinator.resolveInitialFrame(
            windowType: .WINDOW_TYPE_MAXIMIZED,
            defaultFrame: defaultFrame,
            visibleFrameIgnoringHiddenDock: dockVisible,
            traditionalFullScreenFrame: tradFS,
            isAnchoredToScreen: true,
            baseVisibleFrame: baseVisible,
            destinationVisibleFrame: destVisible
        )
        XCTAssertEqual(maximized.initialFrame, dockVisible)
        XCTAssertFalse(maximized.setOldFrameToDefault)
        XCTAssertFalse(maximized.oldFrameSizeIsBogus)
        XCTAssertFalse(maximized.unknownWindowType)

        let lionFS = TerminalWindowScreenAndMoveCoordinator.resolveInitialFrame(
            windowType: .WINDOW_TYPE_LION_FULL_SCREEN,
            defaultFrame: defaultFrame,
            visibleFrameIgnoringHiddenDock: dockVisible,
            traditionalFullScreenFrame: tradFS,
            isAnchoredToScreen: false,
            baseVisibleFrame: baseVisible,
            destinationVisibleFrame: destVisible
        )
        XCTAssertEqual(lionFS.initialFrame, tradFS)
        XCTAssertTrue(lionFS.setOldFrameToDefault)
        XCTAssertTrue(lionFS.oldFrameSizeIsBogus)
        XCTAssertFalse(lionFS.unknownWindowType)

        let unanchored = TerminalWindowScreenAndMoveCoordinator.resolveInitialFrame(
            windowType: .WINDOW_TYPE_NORMAL,
            defaultFrame: defaultFrame,
            visibleFrameIgnoringHiddenDock: dockVisible,
            traditionalFullScreenFrame: tradFS,
            isAnchoredToScreen: false,
            baseVisibleFrame: baseVisible,
            destinationVisibleFrame: destVisible
        )
        XCTAssertEqual(unanchored.initialFrame, defaultFrame)

        // Anchored normal window translates offset and clamps top-right overflow.
        let anchoredClamped = TerminalWindowScreenAndMoveCoordinator.resolveInitialFrame(
            windowType: .WINDOW_TYPE_NORMAL,
            defaultFrame: defaultFrame,
            visibleFrameIgnoringHiddenDock: dockVisible,
            traditionalFullScreenFrame: tradFS,
            isAnchoredToScreen: true,
            baseVisibleFrame: baseVisible,
            destinationVisibleFrame: destVisible
        )
        // xOffset = 131, yOffset = 48 -> destPoint = (1571, 73), width/height = 400
        // maxX = 1971 > 1940 (xOver = 31) -> x = 1540; maxY = 473 <= 475 -> y = 73
        XCTAssertEqual(anchoredClamped.initialFrame, NSRect(x: 1540, y: 73, width: 400, height: 400))

        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.sanitizedSavedWindowType(
                savedWindowType: .WINDOW_TYPE_COMPACT,
                windowType: .WINDOW_TYPE_LION_FULL_SCREEN,
                defaultWindowType: .WINDOW_TYPE_NORMAL
            ),
            .WINDOW_TYPE_COMPACT
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.sanitizedSavedWindowType(
                savedWindowType: .WINDOW_TYPE_LION_FULL_SCREEN,
                windowType: .WINDOW_TYPE_COMPACT,
                defaultWindowType: .WINDOW_TYPE_NORMAL
            ),
            .WINDOW_TYPE_COMPACT
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.sanitizedSavedWindowType(
                savedWindowType: .WINDOW_TYPE_TRADITIONAL_FULL_SCREEN,
                windowType: .WINDOW_TYPE_LION_FULL_SCREEN,
                defaultWindowType: .WINDOW_TYPE_NORMAL
            ),
            .WINDOW_TYPE_NORMAL
        )

        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.minimumWindowWidth(tabMinWidths: [120, 350], floor: 400),
            400
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.minimumWindowWidth(tabMinWidths: [120, 640, 500], floor: 400),
            640
        )
        XCTAssertEqual(
            TerminalWindowScreenAndMoveCoordinator.minimumWindowWidth(tabMinWidths: [], floor: 400),
            400
        )
    }
}
