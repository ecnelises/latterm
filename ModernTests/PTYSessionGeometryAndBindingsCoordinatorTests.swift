//
//  PTYSessionGeometryAndBindingsCoordinatorTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

final class PTYSessionGeometryAndBindingsCoordinatorTests: XCTestCase {
    func testClampedGridSize() {
        let clamped = PTYSessionGeometryAndBindingsCoordinator.clampedGridSize(VT100GridSizeMake(0, -5))
        XCTAssertEqual(clamped.width, 1)
        XCTAssertEqual(clamped.height, 1)

        let normal = PTYSessionGeometryAndBindingsCoordinator.clampedGridSize(VT100GridSizeMake(120, 40))
        XCTAssertEqual(normal.width, 120)
        XCTAssertEqual(normal.height, 40)
    }

    func testWithWindowAdjustmentDisabledRestoresStateIncludingNesting() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.geometryAndBindingsCoordinator

        XCTAssertFalse(coordinator.windowAdjustmentDisabled)
        coordinator.withWindowAdjustmentDisabled {
            XCTAssertTrue(coordinator.windowAdjustmentDisabled)
            coordinator.withWindowAdjustmentDisabled {
                XCTAssertTrue(coordinator.windowAdjustmentDisabled)
            }
            XCTAssertTrue(coordinator.windowAdjustmentDisabled)
        }
        XCTAssertFalse(coordinator.windowAdjustmentDisabled)
    }

    func testSetNeedsJiggleAndSavedGridSize() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.geometryAndBindingsCoordinator

        coordinator.setNeedsJiggle(true, initializationFinished: false)
        XCTAssertFalse(coordinator.needsJiggle)

        coordinator.setNeedsJiggle(true, initializationFinished: true)
        XCTAssertTrue(coordinator.needsJiggle)

        coordinator.setNeedsJiggle(false, initializationFinished: true)
        XCTAssertFalse(coordinator.needsJiggle)

        coordinator.savedGridSize = VT100GridSizeMake(100, 30)
        XCTAssertEqual(coordinator.savedGridSize.width, 100)
        XCTAssertEqual(coordinator.savedGridSize.height, 30)
    }

    func testBindingsLifecycle() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.geometryAndBindingsCoordinator

        XCTAssertEqual(coordinator.bindingCount, 0)
        coordinator.updateBindings(fromProfile: [KEY_BINDINGS: ["title": "'hello'"]])
        XCTAssertEqual(coordinator.bindingCount, 1)

        coordinator.updateBindings(fromProfile: [:])
        XCTAssertEqual(coordinator.bindingCount, 0)

        coordinator.makeBindings(["a": "'1'", "b": "'2'"])
        XCTAssertEqual(coordinator.bindingCount, 2)
        // Let the async evaluateExpression completion run while still in this test.
        let flushed = expectation(description: "evaluateExpression flushed")
        DispatchQueue.main.async {
            flushed.fulfill()
        }
        wait(for: [flushed], timeout: 2.0)
        coordinator.removeBindings()
        XCTAssertEqual(coordinator.bindingCount, 0)
    }

    func testOverUnderVerticalAndHorizontalAlignment() {
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.overUnder(
                proposedSize: 100,
                vertically: true,
                showTitle: false,
                titleHeight: 20,
                showBottomStatusBar: false,
                statusBarHeight: 22,
                topBottomMargins: 0,
                sideMargins: 0,
                lineHeight: 20,
                charWidth: 10
            ),
            0
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.overUnder(
                proposedSize: 105,
                vertically: true,
                showTitle: false,
                titleHeight: 20,
                showBottomStatusBar: false,
                statusBarHeight: 22,
                topBottomMargins: 0,
                sideMargins: 0,
                lineHeight: 20,
                charWidth: 10
            ),
            5
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.overUnder(
                proposedSize: 115,
                vertically: true,
                showTitle: false,
                titleHeight: 20,
                showBottomStatusBar: false,
                statusBarHeight: 22,
                topBottomMargins: 0,
                sideMargins: 0,
                lineHeight: 20,
                charWidth: 10
            ),
            -5
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.overUnder(
                proposedSize: 150,
                vertically: true,
                showTitle: true,
                titleHeight: 20,
                showBottomStatusBar: true,
                statusBarHeight: 22,
                topBottomMargins: 4,
                sideMargins: 0,
                lineHeight: 20,
                charWidth: 10
            ),
            0
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.overUnder(
                proposedSize: 100,
                vertically: true,
                showTitle: false,
                titleHeight: 0,
                showBottomStatusBar: false,
                statusBarHeight: 0,
                topBottomMargins: 0,
                sideMargins: 0,
                lineHeight: 0,
                charWidth: 10
            ),
            0
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.overUnder(
                proposedSize: 114,
                vertically: false,
                showTitle: false,
                titleHeight: 0,
                showBottomStatusBar: false,
                statusBarHeight: 0,
                topBottomMargins: 0,
                sideMargins: 3,
                lineHeight: 20,
                charWidth: 10
            ),
            -2
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.overUnder(
                proposedSize: 100,
                vertically: false,
                showTitle: false,
                titleHeight: 0,
                showBottomStatusBar: false,
                statusBarHeight: 0,
                topBottomMargins: 0,
                sideMargins: 0,
                lineHeight: 20,
                charWidth: 0
            ),
            0
        )
    }

    func testResolvedSplitProfileFallbackAndSSHMerge() {
        let current: [AnyHashable: Any] = [KEY_GUID: "current", KEY_NAME: "Current"]
        let original: [AnyHashable: Any] = [KEY_GUID: "orig", KEY_NAME: "Original"]
        let lookedUp: [AnyHashable: Any] = [KEY_GUID: "orig", KEY_NAME: "Updated Original"]
        let fallback: [AnyHashable: Any] = [KEY_GUID: "default", KEY_NAME: "Default"]

        let divorced = PTYSessionGeometryAndBindingsCoordinator.resolvedSplitProfile(
            useDivorcedProfileToSplit: true,
            isDivorced: true,
            currentProfile: current,
            originalProfile: original,
            lookupByGUID: { _ in lookedUp },
            defaultProfile: { fallback },
            sshCommandLine: "ssh host"
        )
        XCTAssertEqual(divorced?[KEY_GUID] as? String, "current")
        XCTAssertNil(divorced?[KEY_COMMAND_LINE])

        let fromLookupWithSSH = PTYSessionGeometryAndBindingsCoordinator.resolvedSplitProfile(
            useDivorcedProfileToSplit: false,
            isDivorced: true,
            currentProfile: current,
            originalProfile: original,
            lookupByGUID: { guid in guid == "orig" ? lookedUp : nil },
            defaultProfile: { fallback },
            sshCommandLine: "ssh example.com"
        )
        XCTAssertEqual(fromLookupWithSSH?[KEY_NAME] as? String, "Updated Original")
        XCTAssertEqual(fromLookupWithSSH?[KEY_CUSTOM_COMMAND] as? String, kProfilePreferenceCommandTypeSSHValue)
        XCTAssertEqual(fromLookupWithSSH?[KEY_COMMAND_LINE] as? String, "ssh example.com")

        let fromDefault = PTYSessionGeometryAndBindingsCoordinator.resolvedSplitProfile(
            useDivorcedProfileToSplit: false,
            isDivorced: false,
            currentProfile: nil,
            originalProfile: nil,
            lookupByGUID: { _ in nil },
            defaultProfile: { fallback },
            sshCommandLine: nil
        )
        XCTAssertEqual(fromDefault?[KEY_GUID] as? String, "default")
    }

    func testDesiredTimestampsModeAndRightExtraWidth() {
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.desiredTimestampsMode(forProfile: [
                KEY_TIMESTAMPS_VISIBLE: false,
                KEY_TIMESTAMPS_STYLE: iTermTimestampsMode.adjacent.rawValue
            ]),
            .off
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.desiredTimestampsMode(forProfile: [
                KEY_TIMESTAMPS_VISIBLE: true,
                KEY_TIMESTAMPS_STYLE: iTermTimestampsMode.adjacent.rawValue
            ]),
            .adjacent
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.rightExtraWidth(timestampsMode: .overlap, panelReservation: 40),
            40
        )
        XCTAssertEqual(
            PTYSessionGeometryAndBindingsCoordinator.rightExtraWidth(timestampsMode: .adjacent, panelReservation: 40),
            140
        )
    }

    func testScrollbarLayoutDecisionDetectsVisibilityStyleRightExtraAndPanelChanges() {
        let unchanged = PTYSessionGeometryAndBindingsCoordinator.scrollbarLayoutDecision(
            currentHasVerticalScroller: true, desiredVisible: true,
            currentScrollerStyle: .overlay, desiredStyle: .overlay,
            currentRightExtra: 100, desiredRightExtra: 100,
            currentPanelReservation: 0, desiredPanelReservation: 0
        )
        XCTAssertFalse(unchanged.changed)
        XCTAssertFalse(unchanged.shouldUpdateMetal)

        let panelOnly = PTYSessionGeometryAndBindingsCoordinator.scrollbarLayoutDecision(
            currentHasVerticalScroller: true, desiredVisible: true,
            currentScrollerStyle: .overlay, desiredStyle: .overlay,
            currentRightExtra: 100, desiredRightExtra: 100,
            currentPanelReservation: 0, desiredPanelReservation: 50
        )
        XCTAssertTrue(panelOnly.changed)
        XCTAssertTrue(panelOnly.shouldUpdateMetal)
        XCTAssertEqual(panelOnly.nextActualPanelReservation, 50)

        let styleOnly = PTYSessionGeometryAndBindingsCoordinator.scrollbarLayoutDecision(
            currentHasVerticalScroller: true, desiredVisible: true,
            currentScrollerStyle: .overlay, desiredStyle: .legacy,
            currentRightExtra: 0, desiredRightExtra: 0,
            currentPanelReservation: 0, desiredPanelReservation: 0
        )
        XCTAssertTrue(styleOnly.changed)
        XCTAssertFalse(styleOnly.shouldUpdateMetal)
    }

    // MARK: - Wave 18

    func testClampedGridSizeAndSearchRefreshAfterResizePolicy() {
        let clamped = PTYSessionGeometryAndBindingsCoordinator.clampedGridSize(VT100GridSizeMake(0, -3))
        XCTAssertEqual(clamped.width, 1)
        XCTAssertEqual(clamped.height, 1)

        let normal = PTYSessionGeometryAndBindingsCoordinator.clampedGridSize(VT100GridSizeMake(120, 40))
        XCTAssertEqual(normal.width, 120)
        XCTAssertEqual(normal.height, 40)

        XCTAssertFalse(PTYSessionGeometryAndBindingsCoordinator.shouldRefreshSearchAfterResize(inLiveResize: true))
        XCTAssertTrue(PTYSessionGeometryAndBindingsCoordinator.shouldRefreshSearchAfterResize(inLiveResize: false))
    }

    func testWave29RevealAppActivationPolicy() {
        XCTAssertTrue(PTYSessionGeometryAndBindingsCoordinator.shouldActivateAppForSessionReveal(
            isHotKeyWindow: false, hotkeyWindowType: .floatingPanel
        ))
        XCTAssertFalse(PTYSessionGeometryAndBindingsCoordinator.shouldActivateAppForSessionReveal(
            isHotKeyWindow: true, hotkeyWindowType: .floatingPanel
        ))
        XCTAssertTrue(PTYSessionGeometryAndBindingsCoordinator.shouldActivateAppForSessionReveal(
            isHotKeyWindow: true, hotkeyWindowType: .regular
        ))
    }
}
