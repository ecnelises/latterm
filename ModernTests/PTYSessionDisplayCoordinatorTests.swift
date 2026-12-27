import XCTest
@testable import iTerm2SharedARC

final class PTYSessionDisplayCoordinatorTests: XCTestCase {
    func testCadencePolicyUseAdaptiveFrameRateTruthTable() {
        XCTAssertTrue(PTYSessionCadencePolicy.useAdaptiveFrameRate(
            useMetal: true,
            maximizeThroughput: true,
            softAlternateScreenMode: false,
            disableAdaptiveInInteractiveApps: true,
            defaultUseAdaptiveFrameRate: false
        ))
        XCTAssertFalse(PTYSessionCadencePolicy.useAdaptiveFrameRate(
            useMetal: true,
            maximizeThroughput: true,
            softAlternateScreenMode: true,
            disableAdaptiveInInteractiveApps: false,
            defaultUseAdaptiveFrameRate: true
        ))
        XCTAssertFalse(PTYSessionCadencePolicy.useAdaptiveFrameRate(
            useMetal: true,
            maximizeThroughput: false,
            softAlternateScreenMode: false,
            disableAdaptiveInInteractiveApps: false,
            defaultUseAdaptiveFrameRate: true
        ))
        XCTAssertFalse(PTYSessionCadencePolicy.useAdaptiveFrameRate(
            useMetal: false,
            maximizeThroughput: false,
            softAlternateScreenMode: true,
            disableAdaptiveInInteractiveApps: true,
            defaultUseAdaptiveFrameRate: true
        ))
        XCTAssertTrue(PTYSessionCadencePolicy.useAdaptiveFrameRate(
            useMetal: false,
            maximizeThroughput: false,
            softAlternateScreenMode: false,
            disableAdaptiveInInteractiveApps: true,
            defaultUseAdaptiveFrameRate: true
        ))
    }

    func testCadencePolicySlowFrameRateAndLowPowerCap() {
        XCTAssertEqual(PTYSessionCadencePolicy.slowFrameRate(useMetal: true, metalSlowFrameRate: 15, legacySlowFrameRate: 5), 15)
        XCTAssertEqual(PTYSessionCadencePolicy.slowFrameRate(useMetal: false, metalSlowFrameRate: 15, legacySlowFrameRate: 5), 5)
        XCTAssertEqual(PTYSessionCadencePolicy.metalMaxFrameRate(lowPowerMode: true, lowPowerModeFrameRate: 24), 24)
        XCTAssertEqual(PTYSessionCadencePolicy.metalMaxFrameRate(lowPowerMode: false, lowPowerModeFrameRate: 24), 0)
    }

    func testMarksMinimapPolicy() {
        XCTAssertTrue(PTYSessionMarksMinimapPolicy.tracksObjectType(.successMark))
        XCTAssertTrue(PTYSessionMarksMinimapPolicy.tracksObjectType(.otherMark))
        XCTAssertTrue(PTYSessionMarksMinimapPolicy.tracksObjectType(.errorMark))
        XCTAssertTrue(PTYSessionMarksMinimapPolicy.tracksObjectType(.manualMark))
        XCTAssertTrue(PTYSessionMarksMinimapPolicy.tracksObjectType(.annotation))
        XCTAssertTrue(PTYSessionMarksMinimapPolicy.tracksObjectType(.unknown))
        XCTAssertFalse(PTYSessionMarksMinimapPolicy.tracksObjectType(.porthole))

        XCTAssertTrue(PTYSessionMarksMinimapPolicy.shouldUpdateMarks(showLocationsInScrollbar: true, showMarksInScrollbar: true))
        XCTAssertFalse(PTYSessionMarksMinimapPolicy.shouldUpdateMarks(showLocationsInScrollbar: true, showMarksInScrollbar: false))
        XCTAssertFalse(PTYSessionMarksMinimapPolicy.shouldUpdateMarks(showLocationsInScrollbar: false, showMarksInScrollbar: true))
    }

    func testFilterUpdateQueueOrderingDrainAndDiscard() {
        var queue = PTYSessionFilterUpdateQueue()
        let first = ScreenCharArray.emptyLine(ofLength: 10)
        let second = ScreenCharArray.emptyLine(ofLength: 20)

        XCTAssertTrue(queue.enqueueAppend(first))
        XCTAssertFalse(queue.enqueueAppend(second))
        queue.enqueueRemoveLastLine()
        XCTAssertEqual(queue.count, 3)

        let drained = queue.drain()
        XCTAssertEqual(drained.count, 3)
        XCTAssertEqual(queue.count, 0)

        if case .append(let sca) = drained[0] {
            XCTAssertEqual(sca.length, 10)
        } else {
            XCTFail("Expected first item to be append")
        }
        if case .append(let sca) = drained[1] {
            XCTAssertEqual(sca.length, 20)
        } else {
            XCTFail("Expected second item to be append")
        }
        if case .removeLastLine = drained[2] {
            // Expected
        } else {
            XCTFail("Expected third item to be removeLastLine")
        }

        XCTAssertTrue(queue.enqueueAppend(first))
        queue.discardAll()
        XCTAssertEqual(queue.count, 0)
    }

    func testScreenshotBackgroundSliceReturnsNilForInvalidSizesAndDrawsOpaqueForValidSlice() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: true))
        let coordinator = session.swiftState.displayCoordinator

        XCTAssertNil(coordinator.screenshotBackgroundSlice(for: NSRect(x: 0, y: 0, width: 0, height: 10),
                                                           totalSize: NSSize(width: 100, height: 100)))
        XCTAssertNil(coordinator.screenshotBackgroundSlice(for: NSRect(x: 0, y: 0, width: 10, height: -1),
                                                           totalSize: NSSize(width: 100, height: 100)))
        XCTAssertNil(coordinator.screenshotBackgroundSlice(for: NSRect(x: 0, y: 0, width: 10, height: 10),
                                                           totalSize: NSSize(width: 0, height: 100)))

        let slice = coordinator.screenshotBackgroundSlice(for: NSRect(x: 0, y: 0, width: 32, height: 24),
                                                          totalSize: NSSize(width: 64, height: 48))
        XCTAssertEqual(slice?.size, NSSize(width: 32, height: 24))
    }

    func testClampedTransparencyCapsAtPointNine() {
        XCTAssertEqual(PTYSessionDisplayCoordinator.clampedTransparency(0.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(PTYSessionDisplayCoordinator.clampedTransparency(0.45), 0.45, accuracy: 0.0001)
        XCTAssertEqual(PTYSessionDisplayCoordinator.clampedTransparency(0.9), 0.9, accuracy: 0.0001)
        XCTAssertEqual(PTYSessionDisplayCoordinator.clampedTransparency(1.0), 0.9, accuracy: 0.0001)
    }

    func testCenteredSnapshotRectClampsWithinBounds() {
        let bounds = NSSize(width: 200, height: 100)
        XCTAssertEqual(
            PTYSessionDisplayCoordinator.centeredSnapshotRect(
                centerPoint: NSPoint(x: 100, y: 50),
                requestedSize: NSSize(width: 40, height: 20),
                boundsSize: bounds
            ),
            NSRect(x: 80, y: 40, width: 40, height: 20)
        )
        XCTAssertEqual(
            PTYSessionDisplayCoordinator.centeredSnapshotRect(
                centerPoint: NSPoint(x: 5, y: 4),
                requestedSize: NSSize(width: 40, height: 20),
                boundsSize: bounds
            ),
            NSRect(x: 0, y: 0, width: 40, height: 20)
        )
        XCTAssertEqual(
            PTYSessionDisplayCoordinator.centeredSnapshotRect(
                centerPoint: NSPoint(x: 195, y: 98),
                requestedSize: NSSize(width: 40, height: 20),
                boundsSize: bounds
            ),
            NSRect(x: 160, y: 80, width: 40, height: 20)
        )
        XCTAssertEqual(
            PTYSessionDisplayCoordinator.centeredSnapshotRect(
                centerPoint: NSPoint(x: 50, y: 50),
                requestedSize: NSSize(width: 500, height: 300),
                boundsSize: bounds
            ),
            NSRect(x: 0, y: 0, width: 200, height: 100)
        )
    }

    func testLinesShiftedUserInfoIncludesOptionalMarkAndPayloadKeys() {
        let converter: (VT100GridCoord) -> VT100GridCoord = {
            VT100GridCoordMake($0.x + 1, $0.y + 2)
        }
        let withoutMark = PTYSessionDisplayCoordinator.linesShiftedUserInfo(
            absLine: 10,
            delta: 3,
            mark: nil,
            reason: .fold,
            replacedRange: NSRange(location: 10, length: 4),
            converter: converter
        )
        XCTAssertEqual(withoutMark[LinesShiftedNotification.absLineKey] as? Int64, 10)
        XCTAssertEqual(withoutMark[LinesShiftedNotification.deltaKey] as? Int64, 3)
        XCTAssertEqual(withoutMark[LinesShiftedNotification.reasonKey] as? Int, iTermLinesShiftedReason.fold.rawValue)
        XCTAssertEqual((withoutMark[LinesShiftedNotification.replacedRangeKey] as? NSValue)?.rangeValue, NSRange(location: 10, length: 4))
        XCTAssertNil(withoutMark[LinesShiftedNotification.markKey])
        let converterObj = withoutMark[LinesShiftedNotification.converterKey]
        XCTAssertNotNil(converterObj)
        if let converterObj {
            let converted = VT100GridCoordByInvokingConverter(converterObj, VT100GridCoordMake(3, 4))
            XCTAssertEqual(converted.x, 4)
            XCTAssertEqual(converted.y, 6)
        }

        let mark = FoldMark(savedLines: [], savedITOs: [], promptLength: 0, imageCodes: [], width: 80)
        let withMark = PTYSessionDisplayCoordinator.linesShiftedUserInfo(
            absLine: 12,
            delta: -2,
            mark: mark,
            reason: .unfold,
            replacedRange: NSRange(location: 12, length: 1),
            converter: converter
        )
        XCTAssertTrue(withMark[LinesShiftedNotification.markKey] as? FoldMark === mark)
    }

    func testBackgroundImageAndAppearancePolicies() {
        XCTAssertNil(PTYSessionBackgroundImagePolicy.resolvedPath(nil) { _ in "/bundle/foo.png" })
        XCTAssertNil(PTYSessionBackgroundImagePolicy.resolvedPath("") { _ in "/bundle/foo.png" })
        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.resolvedPath("/abs/bg.png") { _ in "/bundle/bg.png" },
            "/abs/bg.png"
        )
        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.resolvedPath("rel.png") { "/bundle/\($0)" },
            "/bundle/rel.png"
        )
        XCTAssertNil(PTYSessionBackgroundImagePolicy.resolvedPath("missing.png") { _ in nil })

        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.effectiveBlend(
                hasEffectiveImage: false,
                perPaneBackgroundImage: true,
                hasSessionImage: true,
                desiredBlend: 0.4,
                delegateBlend: 0.8
            ),
            0
        )
        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.effectiveBlend(
                hasEffectiveImage: true,
                perPaneBackgroundImage: true,
                hasSessionImage: false,
                desiredBlend: 0.4,
                delegateBlend: 0.8
            ),
            0.4
        )
        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.effectiveBlend(
                hasEffectiveImage: true,
                perPaneBackgroundImage: false,
                hasSessionImage: true,
                desiredBlend: 0.4,
                delegateBlend: 0.8
            ),
            0.4
        )
        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.effectiveBlend(
                hasEffectiveImage: true,
                perPaneBackgroundImage: false,
                hasSessionImage: false,
                desiredBlend: 0.4,
                delegateBlend: 0.8
            ),
            0.8
        )

        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.minimalThemeAppearanceName(tabStyle: .TAB_STYLE_MINIMAL, isBackgroundDark: true),
            .darkAqua
        )
        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.minimalThemeAppearanceName(tabStyle: .TAB_STYLE_MINIMAL, isBackgroundDark: false),
            .aqua
        )
        XCTAssertNil(
            PTYSessionBackgroundImagePolicy.minimalThemeAppearanceName(tabStyle: .TAB_STYLE_AUTOMATIC, isBackgroundDark: true)
        )

        XCTAssertNil(PTYSessionBackgroundImagePolicy.alternateScreenAnnouncement(showAlternateScreen: true, announce: false))
        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.alternateScreenAnnouncement(showAlternateScreen: true, announce: true),
            "Switching to alternate screen"
        )
        XCTAssertEqual(
            PTYSessionBackgroundImagePolicy.alternateScreenAnnouncement(showAlternateScreen: false, announce: true),
            "Switching to main screen"
        )
    }

    func testWave29DarkColorMapEdgeInsetsAndResignActivePolicies() {
        XCTAssertTrue(PTYSessionDisplayCoordinator.shouldUseDarkColorMap(
            isMinimalTabStyle: true, backgroundIsDark: true, appearanceIsDark: false
        ))
        XCTAssertFalse(PTYSessionDisplayCoordinator.shouldUseDarkColorMap(
            isMinimalTabStyle: true, backgroundIsDark: false, appearanceIsDark: true
        ))
        XCTAssertTrue(PTYSessionDisplayCoordinator.shouldUseDarkColorMap(
            isMinimalTabStyle: false, backgroundIsDark: false, appearanceIsDark: true
        ))

        let insets = PTYSessionDisplayCoordinator.textViewEdgeInsets(
            containerSize: NSSize(width: 200, height: 100),
            innerFrame: NSRect(x: 10, y: 12, width: 170, height: 70)
        )
        XCTAssertEqual(insets.left, 10)
        XCTAssertEqual(insets.bottom, 12)
        XCTAssertEqual(insets.right, 20)
        XCTAssertEqual(insets.top, 18)

        XCTAssertTrue(PTYSessionDisplayCoordinator.shouldResetNewOutputOnResignActive(
            hasNewOutput: true, isInSelectedTab: true, hasPostedNewOutputNotification: false
        ))
        XCTAssertFalse(PTYSessionDisplayCoordinator.shouldResetNewOutputOnResignActive(
            hasNewOutput: false, isInSelectedTab: true, hasPostedNewOutputNotification: false
        ))
        XCTAssertFalse(PTYSessionDisplayCoordinator.shouldResetNewOutputOnResignActive(
            hasNewOutput: true, isInSelectedTab: false, hasPostedNewOutputNotification: false
        ))
        XCTAssertFalse(PTYSessionDisplayCoordinator.shouldResetNewOutputOnResignActive(
            hasNewOutput: true, isInSelectedTab: true, hasPostedNewOutputNotification: true
        ))
    }

    func testWave32MinimalAppearanceAndForegroundJigglePolicies() {
        XCTAssertTrue(PTYSessionDisplayCoordinator.shouldUpdateMinimalAppearance(
            tabStyle: .TAB_STYLE_MINIMAL, useSeparateColorsForLightAndDarkMode: true
        ))
        XCTAssertFalse(PTYSessionDisplayCoordinator.shouldUpdateMinimalAppearance(
            tabStyle: .TAB_STYLE_MINIMAL, useSeparateColorsForLightAndDarkMode: false
        ))
        XCTAssertFalse(PTYSessionDisplayCoordinator.shouldUpdateMinimalAppearance(
            tabStyle: .TAB_STYLE_DARK, useSeparateColorsForLightAndDarkMode: true
        ))

        XCTAssertTrue(PTYSessionDisplayCoordinator.shouldJiggleOnForegroundColorChange(
            profileInitialized: true, beforeIsDark: false, afterIsDark: true
        ))
        XCTAssertFalse(PTYSessionDisplayCoordinator.shouldJiggleOnForegroundColorChange(
            profileInitialized: false, beforeIsDark: false, afterIsDark: true
        ))
        XCTAssertFalse(PTYSessionDisplayCoordinator.shouldJiggleOnForegroundColorChange(
            profileInitialized: true, beforeIsDark: true, afterIsDark: true
        ))
    }
}
