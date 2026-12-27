import XCTest
@testable import iTerm2SharedARC

final class PTYTextViewPolicyTests: XCTestCase {
    func testTimestampsMenuItemStateAndPasteboardAndMovePanePolicies() {
        XCTAssertEqual(PTYTextView.timestampsMenuItemState(for: .overlap), .on)
        XCTAssertEqual(PTYTextView.timestampsMenuItemState(for: .adjacent), .on)
        XCTAssertEqual(PTYTextView.timestampsMenuItemState(for: .off), .off)
        XCTAssertEqual(PTYTextView.timestampsMenuItemState(for: .hover), .mixed)

        XCTAssertFalse(PTYTextView.pasteboardHasPasteableContent(
            hasString: false,
            hasUTF8PlainText: false,
            hasNonTextContent: false
        ))
        XCTAssertTrue(PTYTextView.pasteboardHasPasteableContent(
            hasString: true,
            hasUTF8PlainText: false,
            hasNonTextContent: false
        ))
        XCTAssertTrue(PTYTextView.pasteboardHasPasteableContent(
            hasString: false,
            hasUTF8PlainText: true,
            hasNonTextContent: false
        ))
        XCTAssertTrue(PTYTextView.pasteboardHasPasteableContent(
            hasString: false,
            hasUTF8PlainText: false,
            hasNonTextContent: true
        ))

        XCTAssertTrue(PTYTextView.canMovePane(
            hasActiveMoveSession: false,
            isLocked: false,
            windowIsLayoutLocked: false
        ))
        XCTAssertFalse(PTYTextView.canMovePane(
            hasActiveMoveSession: true,
            isLocked: false,
            windowIsLayoutLocked: false
        ))
        XCTAssertFalse(PTYTextView.canMovePane(
            hasActiveMoveSession: false,
            isLocked: true,
            windowIsLayoutLocked: false
        ))
        XCTAssertFalse(PTYTextView.canMovePane(
            hasActiveMoveSession: false,
            isLocked: false,
            windowIsLayoutLocked: true
        ))
    }

    func testDragOperationDecisionPriorityAndUploadMode() {
        let generic = PTYTextView.dragOperationDecision(
            optionPressed: false,
            pasteOK: true,
            uploadOK: false,
            sourceMask: [.copy, .link, .generic],
            escapedFilenameCount: { 0 },
            unescapedFilenameCount: { 99 }
        )
        XCTAssertEqual(generic, .init(operation: .generic, validItemCount: 1))

        let link = PTYTextView.dragOperationDecision(
            optionPressed: false,
            pasteOK: true,
            uploadOK: false,
            sourceMask: [.copy, .link],
            escapedFilenameCount: { 3 },
            unescapedFilenameCount: { 99 }
        )
        XCTAssertEqual(link, .init(operation: .link, validItemCount: 3))

        let copy = PTYTextView.dragOperationDecision(
            optionPressed: false,
            pasteOK: true,
            uploadOK: false,
            sourceMask: [.copy],
            escapedFilenameCount: { 2 },
            unescapedFilenameCount: { 99 }
        )
        XCTAssertEqual(copy, .init(operation: .copy, validItemCount: 2))

        let upload = PTYTextView.dragOperationDecision(
            optionPressed: true,
            pasteOK: true,
            uploadOK: true,
            sourceMask: [.copy],
            escapedFilenameCount: { 99 },
            unescapedFilenameCount: { 4 }
        )
        XCTAssertEqual(upload, .init(operation: .copy, validItemCount: 4))

        let disallowed = PTYTextView.dragOperationDecision(
            optionPressed: true,
            pasteOK: true,
            uploadOK: false,
            sourceMask: [.copy],
            escapedFilenameCount: { 1 },
            unescapedFilenameCount: { 1 }
        )
        XCTAssertEqual(disallowed, .init(operation: [], validItemCount: nil))
    }

    func testResolvedFilenamesForDropAndFormatting() {
        XCTAssertNil(PTYTextView.resolvedFilenamesForDrop(
            ["/a", "/b"],
            cdToDirectory: true,
            isDirectory: { _ in true }
        ))
        XCTAssertEqual(
            PTYTextView.resolvedFilenamesForDrop(
                ["/tmp/dir"],
                cdToDirectory: true,
                isDirectory: { $0 == "/tmp/dir" }
            ),
            ["/tmp/dir"]
        )
        XCTAssertEqual(
            PTYTextView.resolvedFilenamesForDrop(
                ["/tmp/dir/file.txt"],
                cdToDirectory: true,
                isDirectory: { _ in false }
            ),
            ["/tmp/dir"]
        )
        XCTAssertEqual(
            PTYTextView.resolvedFilenamesForDrop(
                ["/a", "/b"],
                cdToDirectory: false,
                isDirectory: { _ in false }
            ),
            ["/a", "/b"]
        )

        let cdPaste = PTYTextView.formattedFileDropPaste(filenames: ["/tmp/dir"], cdToDirectory: true)
        XCTAssertEqual(cdPaste.text, "cd /tmp/dir\r")
        XCTAssertTrue(cdPaste.withoutBracketing)

        let filesPaste = PTYTextView.formattedFileDropPaste(filenames: ["/a", "/b"], cdToDirectory: false)
        XCTAssertEqual(filesPaste.text, "/a /b ")
        XCTAssertFalse(filesPaste.withoutBracketing)
    }

    func testIndicatorVisibilityEntriesBroadcastAndSecureKeyboardExclusivity() {
        func map(for inputs: PTYTextView.IndicatorInputs) -> [String: Bool] {
            Dictionary(uniqueKeysWithValues: PTYTextView.indicatorVisibilityEntries(inputs))
        }

        let base = PTYTextView.IndicatorInputs(
            isMaximized: true,
            sendsBroadcasts: true,
            receivesBroadcasts: true,
            hasCoprocess: false,
            alertOnNextMark: false,
            suppressingAllOutput: false,
            isZoomedIn: false,
            copyMode: false,
            debugLogging: false,
            isFiltered: false,
            inPinnedHotkeyWindow: false,
            hasChannelParent: false,
            isBufferingInput: false,
            showRememberedAlerts: false,
            isInScreenshotMode: false,
            secureKeyboardEntryEnabled: true,
            secureKeyboardEntryByUserDefault: true,
            allowSecureKeyboardEntryIndicator: true
        )
        let sending = map(for: base)
        XCTAssertEqual(sending[kiTermIndicatorMaximized], true)
        XCTAssertEqual(sending[kItermIndicatorBroadcastInput], true)
        XCTAssertEqual(sending[kItermIndicatorBroadcastInputReceiver], false)
        XCTAssertEqual(sending[kiTermIndicatorSecureKeyboardEntry_User], true)
        XCTAssertEqual(sending[kiTermIndicatorSecureKeyboardEntry_Forced], false)

        var receivingInputs = base
        receivingInputs.sendsBroadcasts = false
        receivingInputs.secureKeyboardEntryByUserDefault = false
        let receiving = map(for: receivingInputs)
        XCTAssertEqual(receiving[kItermIndicatorBroadcastInput], false)
        XCTAssertEqual(receiving[kItermIndicatorBroadcastInputReceiver], true)
        XCTAssertEqual(receiving[kiTermIndicatorSecureKeyboardEntry_User], false)
        XCTAssertEqual(receiving[kiTermIndicatorSecureKeyboardEntry_Forced], true)

        var disallowedInputs = receivingInputs
        disallowedInputs.allowSecureKeyboardEntryIndicator = false
        let disallowed = map(for: disallowedInputs)
        XCTAssertEqual(disallowed[kiTermIndicatorSecureKeyboardEntry_User], false)
        XCTAssertEqual(disallowed[kiTermIndicatorSecureKeyboardEntry_Forced], false)
    }

    func testResolvedButtonAbsCoordHandlesTransientFloatingAndNonFloating() {
        let transient = PTYTextView.resolvedButtonAbsCoord(
            hasMark: false,
            transientAbsY: 42,
            isMarkButton: false,
            markButtonDx: 0,
            shouldFloat: false,
            dataSourceWidth: 80,
            markCoordRange: nil,
            visibleRange: NSRange(location: 0, length: 24),
            intervalStart: nil
        )
        XCTAssertEqual(transient.x, -1)
        XCTAssertEqual(transient.y, 42)

        let floating = PTYTextView.resolvedButtonAbsCoord(
            hasMark: true,
            transientAbsY: -1,
            isMarkButton: true,
            markButtonDx: -3,
            shouldFloat: true,
            dataSourceWidth: 80,
            markCoordRange: VT100GridAbsCoordRangeMake(0, 5, 80, 20),
            visibleRange: NSRange(location: 10, length: 25),
            intervalStart: VT100GridAbsCoordMake(0, 5)
        )
        XCTAssertEqual(floating.x, 77)
        XCTAssertEqual(floating.y, 10)

        let floatingNotVisible = PTYTextView.resolvedButtonAbsCoord(
            hasMark: true,
            transientAbsY: -1,
            isMarkButton: true,
            markButtonDx: -3,
            shouldFloat: true,
            dataSourceWidth: 80,
            markCoordRange: VT100GridAbsCoordRangeMake(0, 5, 80, 20),
            visibleRange: NSRange(location: NSNotFound, length: 0),
            intervalStart: VT100GridAbsCoordMake(0, 5)
        )
        XCTAssertEqual(floatingNotVisible.x, -1)
        XCTAssertEqual(floatingNotVisible.y, -1)

        let nonFloatingMark = PTYTextView.resolvedButtonAbsCoord(
            hasMark: true,
            transientAbsY: -1,
            isMarkButton: true,
            markButtonDx: -6,
            shouldFloat: false,
            dataSourceWidth: 80,
            markCoordRange: nil,
            visibleRange: NSRange(location: 0, length: 24),
            intervalStart: VT100GridAbsCoordMake(0, 12)
        )
        XCTAssertEqual(nonFloatingMark.x, 74)
        XCTAssertEqual(nonFloatingMark.y, 11)

        let nonMark = PTYTextView.resolvedButtonAbsCoord(
            hasMark: true,
            transientAbsY: -1,
            isMarkButton: false,
            markButtonDx: 0,
            shouldFloat: false,
            dataSourceWidth: 80,
            markCoordRange: nil,
            visibleRange: NSRange(location: 0, length: 24),
            intervalStart: VT100GridAbsCoordMake(4, 9)
        )
        XCTAssertEqual(nonMark.x, 4)
        XCTAssertEqual(nonMark.y, 9)

        let missingInterval = PTYTextView.resolvedButtonAbsCoord(
            hasMark: true,
            transientAbsY: -1,
            isMarkButton: false,
            markButtonDx: 0,
            shouldFloat: false,
            dataSourceWidth: 80,
            markCoordRange: nil,
            visibleRange: NSRange(location: 0, length: 24),
            intervalStart: nil
        )
        XCTAssertEqual(missingInterval.x, -1)
        XCTAssertEqual(missingInterval.y, -1)
    }

    func testAccessibilityAnnouncementLineRangeCapsBurstAndHandlesEmpty() {
        XCTAssertNil(PTYTextView.accessibilityAnnouncementLineRange(oldAbsY: 10, absCursorY: 10))
        XCTAssertNil(PTYTextView.accessibilityAnnouncementLineRange(oldAbsY: 15, absCursorY: 10))
        XCTAssertEqual(PTYTextView.accessibilityAnnouncementLineRange(oldAbsY: 10, absCursorY: 15), 10...14)
        XCTAssertEqual(PTYTextView.accessibilityAnnouncementLineRange(oldAbsY: 0, absCursorY: 500), 244...499)
    }

    func testAccessibilityStringForScreenLineReplacesNullImageAndPrivateCodes() {
        var cells = [screen_char_t](repeating: screen_char_t(), count: 4)
        cells[0].code = unichar(UnicodeScalar("A").value)
        cells[1].code = 0
        cells[2].code = unichar(UnicodeScalar("B").value)
        cells[2].image = 1
        cells[3].code = UInt16(ITERM2_PRIVATE_BEGIN)
        let text = cells.withUnsafeBufferPointer { buffer in
            PTYTextView.swiftAccessibilityString(forScreenLine: buffer.baseAddress, length: Int32(buffer.count))
        }
        XCTAssertEqual(text, "A   ")
    }

    // MARK: - Wave 14

    func testClampedAbsCoordRangeClampsAndRejectsOutOfBounds() {
        XCTAssertNil(PTYTextView.clampedAbsCoordRange(
            VT100GridAbsCoordRangeMake(0, 100, 5, 105),
            overflow: 10,
            numberOfLines: 20,
            width: 80
        ))
        XCTAssertNil(PTYTextView.clampedAbsCoordRange(
            VT100GridAbsCoordRangeMake(0, 2, 5, 9),
            overflow: 10,
            numberOfLines: 20,
            width: 80
        ))
        let clamped = PTYTextView.clampedAbsCoordRange(
            VT100GridAbsCoordRangeMake(5, 8, 12, 35),
            overflow: 10,
            numberOfLines: 20,
            width: 80
        )
        XCTAssertEqual(clamped?.start.x, 0)
        XCTAssertEqual(clamped?.start.y, 10)
        XCTAssertEqual(clamped?.end.x, 80)
        XCTAssertEqual(clamped?.end.y, 29)
    }

    func testMarkedTextOverlapRange() {
        XCTAssertNil(PTYTextView.markedTextOverlapRange(
            proposedRange: NSRange(location: 0, length: 5),
            markedRange: NSRange(location: 10, length: 4)
        ))
        let hit = PTYTextView.markedTextOverlapRange(
            proposedRange: NSRange(location: 11, length: 5),
            markedRange: NSRange(location: 10, length: 4)
        )
        XCTAssertEqual(hit?.overlap, NSRange(location: 11, length: 3))
        XCTAssertEqual(hit?.substringRange, NSRange(location: 1, length: 3))
    }

    func testAdjustedImageDragPointAndDragTextPreview() {
        let adjusted = PTYTextView.adjustedImageDragPoint(
            dragPoint: NSPoint(x: 55, y: 80),
            clickedCellCoord: VT100GridCoordMake(5, 4),
            positionInImage: VT100GridCoordMake(2, 1),
            cellSize: NSSize(width: 10, height: 20),
            sideMargins: 5
        )
        XCTAssertEqual(adjusted.x, 35, accuracy: 0.001)
        XCTAssertEqual(adjusted.y, 60, accuracy: 0.001)

        let short = PTYTextView.dragTextPreview(for: "hello")
        XCTAssertEqual(short.preview, "hello")
        XCTAssertEqual(short.cellCount, 5)

        let long = PTYTextView.dragTextPreview(for: "0123456789abcdef")
        XCTAssertEqual(long.preview, "0123456789ab…")
        XCTAssertEqual(long.cellCount, 15)
    }

    func testFindPanelStringEscapesRegexModesOnly() {
        XCTAssertNil(PTYTextView.findPanelString(selectedText: nil, mode: .caseSensitiveRegex))
        XCTAssertEqual(
            PTYTextView.findPanelString(selectedText: "a.b+c", mode: .caseInsensitiveSubstring),
            "a.b+c"
        )
        XCTAssertEqual(
            PTYTextView.findPanelString(selectedText: "a.b+c", mode: .smartCaseSensitivity),
            "a.b+c"
        )
        XCTAssertEqual(
            PTYTextView.findPanelString(selectedText: "a+b?c", mode: .caseSensitiveRegex),
            "a\\+b\\?c"
        )
        XCTAssertEqual(
            PTYTextView.findPanelString(selectedText: "a+b?c", mode: .caseInsensitiveRegex),
            "a\\+b\\?c"
        )
    }

    func testCursorAnimationAndDebugOutlineRectPolicies() {
        let visible = NSRect(x: 0, y: 0, width: 200, height: 100)
        let prev = NSRect(x: 10, y: 10, width: 8, height: 16)
        let next = NSRect(x: 18, y: 10, width: 8, height: 16)
        XCTAssertTrue(PTYTextView.shouldAnimateCursorMovement(previousFrame: prev, cursorFrame: next, visibleRect: visible))
        XCTAssertFalse(PTYTextView.shouldAnimateCursorMovement(previousFrame: prev, cursorFrame: prev, visibleRect: visible))
        XCTAssertFalse(PTYTextView.shouldAnimateCursorMovement(previousFrame: .zero, cursorFrame: next, visibleRect: visible))
        XCTAssertFalse(PTYTextView.shouldAnimateCursorMovement(previousFrame: prev, cursorFrame: NSRect(x: 250, y: 10, width: 8, height: 16), visibleRect: visible))

        XCTAssertEqual(
            PTYTextView.cursorAnimationKind(
                smoothSlideEnabled: true, cursorSupportsSmoothSlide: true, shouldSmoothSlide: true,
                smearPreferred: true, smearGateOpen: true
            ),
            .smoothSlide
        )
        XCTAssertEqual(
            PTYTextView.cursorAnimationKind(
                smoothSlideEnabled: true, cursorSupportsSmoothSlide: false, shouldSmoothSlide: true,
                smearPreferred: true, smearGateOpen: true
            ),
            .smear
        )
        XCTAssertEqual(
            PTYTextView.cursorAnimationKind(
                smoothSlideEnabled: false, cursorSupportsSmoothSlide: false, shouldSmoothSlide: false,
                smearPreferred: true, smearGateOpen: false
            ),
            .none
        )

        XCTAssertTrue(PTYTextView.debugRowOutlineRects(
            for: VT100GridCoordRangeMake(0, 5, 10, 3),
            width: 80,
            cellSize: NSSize(width: 10, height: 20),
            sideMargin: 4
        ).isEmpty)
        let single = PTYTextView.debugRowOutlineRects(
            for: VT100GridCoordRangeMake(2, 1, 6, 1),
            width: 80,
            cellSize: NSSize(width: 10, height: 20),
            sideMargin: 4
        )
        XCTAssertEqual(single, [NSRect(x: 25, y: 21, width: 38, height: 18)])
        let multi = PTYTextView.debugRowOutlineRects(
            for: VT100GridCoordRangeMake(70, 0, 10, 2),
            width: 80,
            cellSize: NSSize(width: 10, height: 20),
            sideMargin: 0
        )
        XCTAssertEqual(multi.count, 3)
    }

    func testDominantBackgroundColorAndScrollbackOverflowPolicies() {
        var c1 = screen_char_t()
        c1.backgroundColorMode = ColorModeNormal.rawValue
        c1.backgroundColor = 1
        var c2 = screen_char_t()
        c2.backgroundColorMode = ColorModeNormal.rawValue
        c2.backgroundColor = 2
        XCTAssertTrue(PTYTextView.backgroundColorsEqual(c1, c1))
        XCTAssertFalse(PTYTextView.backgroundColorsEqual(c1, c2))

        var rgb1 = screen_char_t()
        rgb1.backgroundColorMode = ColorMode24bit.rawValue
        rgb1.backgroundColor = 10
        rgb1.bgGreen = 20
        rgb1.bgBlue = 30
        var rgb2 = rgb1
        rgb2.bgBlue = 31
        XCTAssertFalse(PTYTextView.backgroundColorsEqual(rgb1, rgb2))

        let empty: [screen_char_t] = []
        empty.withUnsafeBufferPointer { buf in
            if let base = buf.baseAddress {
                XCTAssertNil(PTYTextView.dominantBackgroundColor(in: base, count: 0, threshold: 0.8))
            }
        }
        let samples = [c1, c1, c1, c1, c2]
        samples.withUnsafeBufferPointer { buf in
            let dominant = PTYTextView.dominantBackgroundColor(in: buf.baseAddress!, count: buf.count, threshold: 0.8)
            XCTAssertNotNil(dominant)
            XCTAssertEqual(dominant?.backgroundColor, 1)
            XCTAssertNil(PTYTextView.dominantBackgroundColor(in: buf.baseAddress!, count: buf.count, threshold: 0.9))
        }

        let clamped = PTYTextView.scrollbackOverflowScrollAdjustment(
            visibleRect: NSRect(x: 0, y: 20, width: 100, height: 100),
            verticalLineScroll: 15,
            scrollbackOverflow: 2
        )
        XCTAssertEqual(clamped.scrollRect.origin.y, 0)
        XCTAssertFalse(clamped.canSkipRedraw)

        let shifted = PTYTextView.scrollbackOverflowScrollAdjustment(
            visibleRect: NSRect(x: 0, y: 100, width: 100, height: 100),
            verticalLineScroll: 15,
            scrollbackOverflow: 2
        )
        XCTAssertEqual(shifted.scrollRect.origin.y, 70)
        XCTAssertTrue(shifted.canSkipRedraw)
    }

    func testAccessibilityRefreshDecisionPolicy() {
        let deleted = PTYTextView.accessibilityRefreshDecision(
            announcedDeletion: true, oldAbsY: 10, previousRefreshAbsY: 10, absCursorY: 10,
            oldCursorX: 5, newCursorX: 4, hadPendingOutput: false
        )
        XCTAssertFalse(deleted.shouldPostValueChanged)
        XCTAssertFalse(deleted.shouldPostSelectedTextChanged)
        XCTAssertFalse(deleted.shouldPostRowColChanged)

        let movedDown = PTYTextView.accessibilityRefreshDecision(
            announcedDeletion: false, oldAbsY: 10, previousRefreshAbsY: 10, absCursorY: 12,
            oldCursorX: 5, newCursorX: 1, hadPendingOutput: false
        )
        XCTAssertTrue(movedDown.cursorMovedDown)
        XCTAssertTrue(movedDown.shouldSchedulePendingOutput)
        XCTAssertTrue(movedDown.outputAnnouncementPending)
        XCTAssertFalse(movedDown.shouldPostValueChanged)
        XCTAssertFalse(movedDown.shouldPostSelectedTextChanged)
        XCTAssertTrue(movedDown.shouldPostRowColChanged)

        let movedUp = PTYTextView.accessibilityRefreshDecision(
            announcedDeletion: false, oldAbsY: 12, previousRefreshAbsY: 12, absCursorY: 8,
            oldCursorX: 1, newCursorX: 1, hadPendingOutput: true
        )
        XCTAssertTrue(movedUp.shouldCancelPendingOutput)
        XCTAssertFalse(movedUp.outputAnnouncementPending)
        XCTAssertTrue(movedUp.shouldPostValueChanged)
        XCTAssertTrue(movedUp.shouldPostSelectedTextChanged)
    }

    func testSelectionTrimmingEndpointCopyCursorPlacementAndFileDropPolicies() {
        XCTAssertTrue(PTYTextView.shouldTrimCell(code: 0, isComplex: false, isImage: false, trimSpaces: false))
        XCTAssertTrue(PTYTextView.shouldTrimCell(code: unichar(DWL_SPACER), isComplex: false, isImage: false, trimSpaces: false))
        XCTAssertFalse(PTYTextView.shouldTrimCell(code: 0x20, isComplex: false, isImage: false, trimSpaces: false))
        XCTAssertTrue(PTYTextView.shouldTrimCell(code: 0x20, isComplex: false, isImage: false, trimSpaces: true))
        XCTAssertTrue(PTYTextView.shouldTrimCell(code: unichar(TAB_FILLER), isComplex: false, isImage: false, trimSpaces: true))
        XCTAssertFalse(PTYTextView.shouldTrimCell(code: 0, isComplex: true, isImage: false, trimSpaces: true))
        XCTAssertFalse(PTYTextView.shouldTrimCell(code: 0, isComplex: false, isImage: true, trimSpaces: true))

        let topZero = PTYTextView.adjustedSelectionEndpoint(
            x: 10, y: 5, locationInTextView: NSPoint(x: 20, y: 0),
            sideMargins: 5, liveRangeStartY: 1, width: 80, numberOfLines: 24, liveRangeIsVisual: false
        )
        XCTAssertEqual(topZero, .init(x: 0, y: 0, completingPreviousLine: false, shouldConvertVisualToLogical: true))

        let prevLine = PTYTextView.adjustedSelectionEndpoint(
            x: 0, y: 5, locationInTextView: NSPoint(x: 2, y: 50),
            sideMargins: 5, liveRangeStartY: 2, width: 80, numberOfLines: 24, liveRangeIsVisual: false
        )
        XCTAssertEqual(prevLine, .init(x: 80, y: 4, completingPreviousLine: true, shouldConvertVisualToLogical: false))

        let clamped = PTYTextView.adjustedSelectionEndpoint(
            x: 5, y: 99, locationInTextView: NSPoint(x: 50, y: 500),
            sideMargins: 5, liveRangeStartY: 2, width: 80, numberOfLines: 24, liveRangeIsVisual: true
        )
        XCTAssertEqual(clamped, .init(x: 5, y: 23, completingPreviousLine: false, shouldConvertVisualToLogical: false))

        XCTAssertTrue(PTYTextView.shouldDisallowCopyEmptyString(disallowSetting: true, length: 0))
        XCTAssertFalse(PTYTextView.shouldDisallowCopyEmptyString(disallowSetting: true, length: 1))
        XCTAssertFalse(PTYTextView.shouldDisallowCopyEmptyString(disallowSetting: false, length: 0))

        XCTAssertTrue(PTYTextView.shouldMoveHorizontallyBeforeVerticalCursorPlacement(cursorX: 10, targetX: 4))
        XCTAssertFalse(PTYTextView.shouldMoveHorizontallyBeforeVerticalCursorPlacement(cursorX: 4, targetX: 10))
        XCTAssertEqual(PTYTextView.verticalCursorStepCount(cursorY: 5, targetY: 2), -3)
        XCTAssertEqual(PTYTextView.verticalCursorStepCount(cursorY: 2, targetY: 6), 4)

        XCTAssertEqual(
            PTYTextView.fileDropAction(dragOperation: .copy, hasFileURLType: true, fileCount: 1, optionKeyHeld: true, isOnLocalhost: true),
            .upload
        )
        XCTAssertEqual(
            PTYTextView.fileDropAction(dragOperation: .generic, hasFileURLType: true, fileCount: 1, optionKeyHeld: false, isOnLocalhost: true),
            .pastePaths(cdToDirectory: true)
        )
        XCTAssertEqual(
            PTYTextView.fileDropAction(dragOperation: .copy, hasFileURLType: true, fileCount: 1, optionKeyHeld: false, isOnLocalhost: false),
            .showRemotePasteOptions
        )
        XCTAssertEqual(
            PTYTextView.fileDropAction(dragOperation: .link, hasFileURLType: false, fileCount: 0, optionKeyHeld: false, isOnLocalhost: true),
            .pasteText(cdToDirectory: false)
        )
        XCTAssertEqual(
            PTYTextView.fileDropAction(dragOperation: [], hasFileURLType: true, fileCount: 1, optionKeyHeld: false, isOnLocalhost: true),
            .reject
        )
    }

    func testWave27ScrollViewportAndCharacterWidthPolicies() {
        XCTAssertEqual(
            PTYTextView.visibleRelativeRange(visibleOriginY: 0, lineHeight: 0, screenHeight: 24),
            NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertEqual(
            PTYTextView.visibleRelativeRange(visibleOriginY: 32, lineHeight: 16, screenHeight: 24),
            NSRange(location: 2, length: 24)
        )
        XCTAssertEqual(
            PTYTextView.scrollRangeAction(
                desiredRange: VT100GridRangeMake(5, 3),
                visibleRange: NSRange(location: 2, length: 24),
                rangeOfVisibleLines: VT100GridRangeMake(2, 24),
                screenHeight: 24
            ),
            .none
        )
        XCTAssertEqual(
            PTYTextView.scrollRangeAction(
                desiredRange: VT100GridRangeMake(40, 4),
                visibleRange: NSRange(location: 2, length: 24),
                rangeOfVisibleLines: VT100GridRangeMake(2, 24),
                screenHeight: 24
            ),
            .center(42)
        )
        XCTAssertEqual(
            PTYTextView.scrollRangeAction(
                desiredRange: VT100GridRangeMake(30, 30),
                visibleRange: NSRange(location: 2, length: 24),
                rangeOfVisibleLines: VT100GridRangeMake(2, 24),
                screenHeight: 24
            ),
            .scrollByLines(34)
        )

        XCTAssertFalse(PTYTextView.shouldUpdateCharacterWidth(
            currentCharWidth: 8.0,
            newCharWidth: 8.0005,
            currentUnspacedWidth: 7.5,
            newUnspacedWidth: 7.5005
        ))
        XCTAssertTrue(PTYTextView.shouldUpdateCharacterWidth(
            currentCharWidth: 8.0,
            newCharWidth: 8.01,
            currentUnspacedWidth: 7.5,
            newUnspacedWidth: 7.5
        ))
    }

    func testWave27IMEAndPillAndScrollerPolicies() {
        let skipped = PTYTextView.imeInvalidationAction(
            screenWidth: 0, imeLines: 1, topRow: 2, sideMargins: 4, charWidth: 8, lineHeight: 16, priorRect: .zero
        )
        XCTAssertEqual(skipped.action, .skip)

        let cleared = PTYTextView.imeInvalidationAction(
            screenWidth: 80, imeLines: 0, topRow: 2, sideMargins: 4, charWidth: 8, lineHeight: 16,
            priorRect: NSRect(x: 4, y: 32, width: 640, height: 16)
        )
        XCTAssertEqual(cleared.action, .fullRedraw)
        XCTAssertEqual(cleared.nextPriorRect, .zero)

        let firstRect = PTYTextView.imeInvalidationAction(
            screenWidth: 80, imeLines: 1, topRow: 2, sideMargins: 4, charWidth: 8, lineHeight: 16, priorRect: .zero
        )
        XCTAssertEqual(firstRect.action, .partialRect(NSRect(x: 4, y: 32, width: 640, height: 16)))

        let shrunk = PTYTextView.imeInvalidationAction(
            screenWidth: 80, imeLines: 1, topRow: 2, sideMargins: 4, charWidth: 8, lineHeight: 16,
            priorRect: NSRect(x: 4, y: 32, width: 640, height: 32)
        )
        XCTAssertEqual(shrunk.action, .fullRedraw)

        XCTAssertNil(PTYTextView.pillButtonIndex(relativeX: 5, buttonCount: 0, dividerXPositions: []))
        XCTAssertEqual(PTYTextView.pillButtonIndex(relativeX: 50, buttonCount: 1, dividerXPositions: []), 0)
        XCTAssertEqual(PTYTextView.pillButtonIndex(relativeX: 10, buttonCount: 3, dividerXPositions: [20, 40]), 0)
        XCTAssertEqual(PTYTextView.pillButtonIndex(relativeX: 25, buttonCount: 3, dividerXPositions: [20, 40]), 1)
        XCTAssertEqual(PTYTextView.pillButtonIndex(relativeX: 60, buttonCount: 3, dividerXPositions: [20, 40]), 2)

        XCTAssertEqual(PTYTextView.scrollerKnobStyle(isBackgroundDark: true, isAppearanceDark: false), .light)
        XCTAssertEqual(PTYTextView.scrollerKnobStyle(isBackgroundDark: false, isAppearanceDark: true), .dark)
        XCTAssertEqual(PTYTextView.scrollerKnobStyle(isBackgroundDark: false, isAppearanceDark: false), .default)

        XCTAssertNil(PTYTextView.scrollerAppearanceName(backgroundDeterminesWindowDecoration: false, isBackgroundDark: true))
        XCTAssertEqual(PTYTextView.scrollerAppearanceName(backgroundDeterminesWindowDecoration: true, isBackgroundDark: true), .darkAqua)
        XCTAssertEqual(PTYTextView.scrollerAppearanceName(backgroundDeterminesWindowDecoration: true, isBackgroundDark: false), .aqua)

        XCTAssertEqual(PTYTextView.bottomExcessHeight(contentHeight: 110, topBottomMargins: 4, lineHeight: 16), 10)
        XCTAssertEqual(PTYTextView.bottomExcessHeight(contentHeight: 104, topBottomMargins: 4, lineHeight: 16), 4)
    }

    func testWave27UploadServiceScreenKeyAndBackspacePolicies() {
        XCTAssertNil(PTYTextView.uploadConfirmationMessage(files: [], useSSHIntegration: false, username: "u", hostname: "h", path: "/p"))
        XCTAssertEqual(
            PTYTextView.uploadConfirmationMessage(files: ["a.txt"], useSSHIntegration: true, username: "u", hostname: "h", path: "/p"),
            "OK to copy\na.txt\nto\nu@h:/p?"
        )
        XCTAssertEqual(
            PTYTextView.uploadConfirmationMessage(files: ["a", "b"], useSSHIntegration: false, username: "u", hostname: "h", path: "/p"),
            "OK to scp the following files:\na, b\n\nto\nu@h:/p?"
        )

        let str = NSPasteboard.PasteboardType.string.rawValue
        XCTAssertFalse(PTYTextView.isValidServiceRequestor(sendType: nil, returnType: "public.png", hasSelection: true, selectionLength: 5, screenWidth: 80))
        XCTAssertFalse(PTYTextView.isValidServiceRequestor(sendType: str, returnType: nil, hasSelection: false, selectionLength: 5, screenWidth: 80))
        XCTAssertFalse(PTYTextView.isValidServiceRequestor(sendType: str, returnType: nil, hasSelection: true, selectionLength: 800_001, screenWidth: 80))
        XCTAssertTrue(PTYTextView.isValidServiceRequestor(sendType: str, returnType: str, hasSelection: true, selectionLength: 800_000, screenWidth: 80))

        let windowFrame = NSRect(x: 100, y: 100, width: 400, height: 300)
        XCTAssertEqual(PTYTextView.unionScreenFrame(windowFrame: windowFrame, screenFrames: []), windowFrame)
        XCTAssertEqual(
            PTYTextView.unionScreenFrame(
                windowFrame: windowFrame,
                screenFrames: [
                    NSRect(x: 0, y: 0, width: 300, height: 500),
                    NSRect(x: 300, y: 0, width: 300, height: 500),
                    NSRect(x: 1000, y: 0, width: 300, height: 500)
                ]
            ),
            NSRect(x: 0, y: 0, width: 600, height: 500)
        )

        XCTAssertTrue(PTYTextView.isLegacyCommandEnterFullScreenEvent(
            charactersIgnoringModifiers: "\r", modifierFlags: .command, toggleFullScreenHasCmdEnterShortcut: false
        ))
        XCTAssertFalse(PTYTextView.isLegacyCommandEnterFullScreenEvent(
            charactersIgnoringModifiers: "\r", modifierFlags: .command, toggleFullScreenHasCmdEnterShortcut: true
        ))
        XCTAssertFalse(PTYTextView.isLegacyCommandEnterFullScreenEvent(
            charactersIgnoringModifiers: "\r", modifierFlags: [.command, .shift], toggleFullScreenHasCmdEnterShortcut: false
        ))
        XCTAssertFalse(PTYTextView.isLegacyCommandEnterFullScreenEvent(
            charactersIgnoringModifiers: "f", modifierFlags: .command, toggleFullScreenHasCmdEnterShortcut: false
        ))

        XCTAssertFalse(PTYTextView.shouldBackspaceForReplacementRange(
            rangeMax: 9, cursorMax: 10, softAlternateScreenMode: false, experimentalKeyHandling: false, enableCharacterAccentMenu: false
        ))
        XCTAssertTrue(PTYTextView.shouldBackspaceForReplacementRange(
            rangeMax: 10, cursorMax: 10, softAlternateScreenMode: false, experimentalKeyHandling: false, enableCharacterAccentMenu: false
        ))
        XCTAssertFalse(PTYTextView.shouldBackspaceForReplacementRange(
            rangeMax: 10, cursorMax: 10, softAlternateScreenMode: true, experimentalKeyHandling: false, enableCharacterAccentMenu: false
        ))
        XCTAssertTrue(PTYTextView.shouldBackspaceForReplacementRange(
            rangeMax: 10, cursorMax: 10, softAlternateScreenMode: true, experimentalKeyHandling: false, enableCharacterAccentMenu: true
        ))
        XCTAssertTrue(PTYTextView.shouldBackspaceForReplacementRange(
            rangeMax: 10, cursorMax: 10, softAlternateScreenMode: true, experimentalKeyHandling: true, enableCharacterAccentMenu: false
        ))
    }

    func testWave31ScrollCharacterIndexAndHoverButtonPolicies() {
        let centered = PTYTextView.centerScrollRect(
            line: 20,
            lineHeight: 16,
            visibleHeight: 160,
            topBottomMargins: 0,
            viewWidth: 800,
            totalHeight: 1000
        )
        XCTAssertEqual(centered.origin.x, 0)
        XCTAssertEqual(centered.origin.y, 20 * 16 - 4 * 16)
        XCTAssertEqual(centered.size.width, 800)
        XCTAssertEqual(centered.size.height, 4 * 16 * 2 + 16)

        let centeredClampedTop = PTYTextView.centerScrollRect(
            line: 0,
            lineHeight: 16,
            visibleHeight: 160,
            topBottomMargins: 0,
            viewWidth: 800,
            totalHeight: 1000
        )
        XCTAssertEqual(centeredClampedTop.origin.y, 0)

        let centeredClampedBottom = PTYTextView.centerScrollRect(
            line: 60,
            lineHeight: 16,
            visibleHeight: 160,
            topBottomMargins: 0,
            viewWidth: 800,
            totalHeight: 1000
        )
        XCTAssertLessThanOrEqual(centeredClampedBottom.maxY, 1000)

        let centeredZeroLineHeight = PTYTextView.centerScrollRect(
            line: 5, lineHeight: 0, visibleHeight: 160, topBottomMargins: 0, viewWidth: 800, totalHeight: 1000
        )
        XCTAssertEqual(centeredZeroLineHeight, .zero)

        let topRect = PTYTextView.topScrollRect(
            line: 10,
            lineHeight: 16,
            visibleHeight: 160,
            topBottomMargins: 4,
            viewWidth: 640,
            totalHeight: 1000
        )
        XCTAssertEqual(topRect, NSRect(x: 0, y: 156, width: 640, height: 160))

        let topClampedBottom = PTYTextView.topScrollRect(
            line: 60,
            lineHeight: 16,
            visibleHeight: 160,
            topBottomMargins: 0,
            viewWidth: 640,
            totalHeight: 1000
        )
        XCTAssertEqual(topClampedBottom, NSRect(x: 0, y: 840, width: 640, height: 160))

        XCTAssertEqual(
            PTYTextView.characterIndex(
                localPoint: NSPoint(x: 20, y: 32),
                sideMargins: 4,
                charWidth: 8,
                lineHeight: 16,
                width: 80,
                numberOfLines: 24,
                totalScrollbackOverflow: 100
            ),
            UInt(2 + 102 * 80)
        )
        XCTAssertEqual(
            PTYTextView.characterIndex(
                localPoint: NSPoint(x: 20, y: 32),
                sideMargins: 4,
                charWidth: 8,
                lineHeight: 16,
                width: 0,
                numberOfLines: 24,
                totalScrollbackOverflow: 100
            ),
            0
        )
        XCTAssertEqual(
            PTYTextView.characterIndex(
                localPoint: NSPoint(x: -50, y: 5000),
                sideMargins: 4,
                charWidth: 8,
                lineHeight: 16,
                width: 80,
                numberOfLines: 24,
                totalScrollbackOverflow: 10
            ),
            UInt(0 + 33 * 80)
        )

        let r1 = NSRange(location: 10, length: 5)
        let r2 = NSRange(location: 10, length: 6)
        XCTAssertFalse(PTYTextView.shouldRemakeHoverFoldButton(
            currentCopyBlockID: "b1", block: "b1", currentFolded: false, folded: false, currentAbsLineRange: r1, absLineRange: r1
        ))
        XCTAssertTrue(PTYTextView.shouldRemakeHoverFoldButton(
            currentCopyBlockID: "b2", block: "b1", currentFolded: false, folded: false, currentAbsLineRange: r1, absLineRange: r1
        ))
        XCTAssertTrue(PTYTextView.shouldRemakeHoverFoldButton(
            currentCopyBlockID: "b1", block: "b1", currentFolded: true, folded: false, currentAbsLineRange: r1, absLineRange: r1
        ))
        XCTAssertTrue(PTYTextView.shouldRemakeHoverFoldButton(
            currentCopyBlockID: "b1", block: "b1", currentFolded: false, folded: false, currentAbsLineRange: r1, absLineRange: r2
        ))

        XCTAssertTrue(PTYTextView.shouldRemoveHoverFoldButton(absLineLength: 2, wasFolded: false))
        XCTAssertFalse(PTYTextView.shouldRemoveHoverFoldButton(absLineLength: 2, wasFolded: true))
        XCTAssertFalse(PTYTextView.shouldRemoveHoverFoldButton(absLineLength: 3, wasFolded: false))
    }

    func testWave31MouseReportingPasteAndFlashPolicies() {
        XCTAssertEqual(
            PTYTextView.scrollDeltaForMouseReporting(unit: 16, delta: 20, fastTrackpad: false),
            20
        )
        XCTAssertEqual(
            PTYTextView.scrollDeltaForMouseReporting(unit: 16, delta: 20, fastTrackpad: true),
            2
        )
        XCTAssertEqual(
            PTYTextView.scrollDeltaForMouseReporting(unit: 16, delta: -4, fastTrackpad: true),
            -1
        )
        XCTAssertEqual(
            PTYTextView.scrollDeltaForMouseReporting(unit: 0, delta: 1.25, fastTrackpad: true),
            1.25
        )

        XCTAssertEqual(
            PTYTextView.dominantScrollDelta(delta: CGSize(width: 24, height: 8), unitX: 8, unitY: 16, fastTrackpad: true),
            CGSize(width: 3, height: 0)
        )
        XCTAssertEqual(
            PTYTextView.dominantScrollDelta(delta: CGSize(width: 4, height: -20), unitX: 8, unitY: 16, fastTrackpad: true),
            CGSize(width: 0, height: -2)
        )

        XCTAssertEqual(
            PTYTextView.reportableViewPoint(
                point: NSPoint(x: 12, y: 34),
                liveRectOrigin: NSPoint(x: 4, y: 2),
                charWidth: 8,
                lineHeight: 16,
                gridWidth: 80,
                gridHeight: 24
            ),
            NSPoint(x: 8, y: 32)
        )
        XCTAssertEqual(
            PTYTextView.reportableViewPoint(
                point: NSPoint(x: -10, y: 9999),
                liveRectOrigin: NSPoint(x: 4, y: 2),
                charWidth: 8,
                lineHeight: 16,
                gridWidth: 80,
                gridHeight: 24
            ),
            NSPoint(x: 0, y: 24 * 16 - 1)
        )

        XCTAssertTrue(PTYTextView.shouldClearSelectionAfterPaste(selectionIsLive: false, pastingClearsSelection: true))
        XCTAssertFalse(PTYTextView.shouldClearSelectionAfterPaste(selectionIsLive: true, pastingClearsSelection: true))
        XCTAssertFalse(PTYTextView.shouldClearSelectionAfterPaste(selectionIsLive: false, pastingClearsSelection: false))

        XCTAssertTrue(PTYTextView.shouldFlashFullScreenForIndicator(kiTermIndicatorBell, traditionalVisualBell: true))
        XCTAssertFalse(PTYTextView.shouldFlashFullScreenForIndicator(kiTermIndicatorBell, traditionalVisualBell: false))
        XCTAssertFalse(PTYTextView.shouldFlashFullScreenForIndicator("other", traditionalVisualBell: true))
    }

    func testWave34EventPhaseScrollVisibleRectVirtualOffsetAndSlideSmearPolicies() {
        XCTAssertEqual(PTYTextView.eventPhaseDescription([]), "None")
        XCTAssertEqual(PTYTextView.eventPhaseDescription([.began, .changed]), "Began|Changed")
        XCTAssertEqual(
            PTYTextView.eventPhaseDescription([.ended, .cancelled, .stationary, .mayBegin]),
            "Ended|Cancelled|Stationary|MayBegin"
        )

        XCTAssertTrue(PTYTextView.shouldIgnoreMomentumScroll(ignoreFlag: true, momentumPhase: .changed, eventPhase: []))
        XCTAssertFalse(PTYTextView.shouldIgnoreMomentumScroll(ignoreFlag: false, momentumPhase: .changed, eventPhase: []))
        XCTAssertFalse(PTYTextView.shouldIgnoreMomentumScroll(ignoreFlag: true, momentumPhase: .ended, eventPhase: []))
        XCTAssertFalse(PTYTextView.shouldIgnoreMomentumScroll(ignoreFlag: true, momentumPhase: .changed, eventPhase: .began))

        let excluded = PTYTextView.computedVisibleRect(
            documentVisibleRect: NSRect(x: 0, y: 10, width: 400, height: 200),
            startingAtRow: 5,
            lineHeight: 16,
            topBottomMargins: 4,
            excludeTopMargin: true
        )
        XCTAssertEqual(excluded, NSRect(x: 0, y: 80, width: 400, height: 196))

        let included = PTYTextView.computedVisibleRect(
            documentVisibleRect: NSRect(x: 0, y: 10, width: 400, height: 200),
            startingAtRow: 5,
            lineHeight: 16,
            topBottomMargins: 4,
            excludeTopMargin: false
        )
        XCTAssertEqual(included, NSRect(x: 0, y: 76, width: 400, height: 200))

        XCTAssertEqual(
            PTYTextView.computedVirtualOffset(
                userScroll: true,
                visibleRectMinY: 120,
                numberOfLines: 100,
                height: 24,
                numberOfIMELines: 2,
                lineHeight: 16,
                topBottomMargins: 4
            ),
            116
        )
        XCTAssertEqual(
            PTYTextView.computedVirtualOffset(
                userScroll: false,
                visibleRectMinY: 120,
                numberOfLines: 100,
                height: 24,
                numberOfIMELines: 2,
                lineHeight: 16,
                topBottomMargins: 4
            ),
            (100 - 24 + 2) * 16 - 4
        )

        XCTAssertTrue(PTYTextView.shouldSmoothSlide(
            from: NSRect(x: 10, y: 20, width: 8, height: 16),
            to: NSRect(x: 26, y: 20.5, width: 8, height: 16),
            charWidth: 8,
            maxCells: 4
        ))
        XCTAssertFalse(PTYTextView.shouldSmoothSlide(
            from: NSRect(x: 10, y: 20, width: 8, height: 16),
            to: NSRect(x: 10, y: 20, width: 8, height: 16),
            charWidth: 8,
            maxCells: 4
        ))
        XCTAssertFalse(PTYTextView.shouldSmoothSlide(
            from: NSRect(x: 10, y: 20, width: 8, height: 16),
            to: NSRect(x: 26, y: 25, width: 8, height: 16),
            charWidth: 8,
            maxCells: 4
        ))
        XCTAssertFalse(PTYTextView.shouldSmoothSlide(
            from: NSRect(x: 10, y: 20, width: 8, height: 16),
            to: NSRect(x: 60, y: 20, width: 8, height: 16),
            charWidth: 8,
            maxCells: 4
        ))

        XCTAssertTrue(PTYTextView.isSmearGateOpen(
            animateOnlyInInteractiveApps: true,
            inInteractiveApp: true,
            timeSinceLastUserInput: 0.1,
            inputWindow: 0.5
        ))
        XCTAssertFalse(PTYTextView.isSmearGateOpen(
            animateOnlyInInteractiveApps: true,
            inInteractiveApp: false,
            timeSinceLastUserInput: 0.1,
            inputWindow: 0.5
        ))
        XCTAssertFalse(PTYTextView.isSmearGateOpen(
            animateOnlyInInteractiveApps: false,
            inInteractiveApp: false,
            timeSinceLastUserInput: 0.6,
            inputWindow: 0.5
        ))
    }

    func testWave34RelativeRangeLiveRectAndAccessibilityPolicies() {
        XCTAssertEqual(
            PTYTextView.relativeLineRange(fromAbsRange: NSRange(location: 5, length: 10), totalScrollbackOverflow: 8),
            NSRange(location: 0, length: 7)
        )
        XCTAssertEqual(
            PTYTextView.relativeLineRange(fromAbsRange: NSRange(location: 2, length: 3), totalScrollbackOverflow: 10),
            NSRange(location: 0, length: 0)
        )
        XCTAssertEqual(
            PTYTextView.relativeLineRange(fromAbsRange: NSRange(location: 12, length: 4), totalScrollbackOverflow: 10),
            NSRange(location: 2, length: 4)
        )

        XCTAssertEqual(
            PTYTextView.computedLiveRect(
                numLines: 100,
                height: 24,
                width: 80,
                lineHeight: 16,
                charWidth: 8,
                sideMargins: 5
            ),
            NSRect(x: 5, y: 76 * 16, width: 80 * 8, height: 24 * 16)
        )

        XCTAssertEqual(
            PTYTextView.accessibilityConvertedScreenRect(
                bounds: CGRect(x: 10, y: 100, width: 200, height: 50),
                primaryScreenHeight: 900
            ),
            CGRect(x: 10, y: 750, width: 200, height: 50)
        )
        XCTAssertEqual(
            PTYTextView.accessibilityConvertedScreenRect(
                bounds: CGRect(x: 10, y: 100, width: 200, height: 50),
                primaryScreenHeight: nil
            ),
            .zero
        )

        XCTAssertEqual(
            PTYTextView.accessibilityVisualColumn(viewX: 69, sideMargins: 5, visibleOriginX: 0, charWidth: 8),
            8
        )
        XCTAssertEqual(
            PTYTextView.accessibilityVisualColumn(viewX: 69, sideMargins: 5, visibleOriginX: 0, charWidth: 0),
            0
        )
    }
}
