import XCTest
@testable import iTerm2SharedARC

private final class AnnotationTextView: PTYTextView {
    var matchingColumns = Set<Int32>()

    override func smartSelect(atX x: Int32, y: Int32, to range: UnsafeMutablePointer<VT100GridWindowedRange>!,
                              ignoringNewlines: Bool, actionRequired: Bool, respectDividers: Bool) -> SmartMatch! {
        XCTAssertFalse(ignoringNewlines)
        XCTAssertFalse(actionRequired)
        XCTAssertFalse(respectDividers)
        let end = matchingColumns.contains(x) ? x + 1 : x
        range.pointee = VT100GridWindowedRangeMake(VT100GridCoordRangeMake(x, y, end, y), 0, 0)
        return nil
    }

    override func range(byTrimmingNullsFrom range: VT100GridCoordRange, trimSpaces: Bool) -> VT100GridCoordRange {
        XCTAssertTrue(trimSpaces)
        return range
    }
}

private final class AnnotationVisibilityController: NSViewController, PTYAnnotationDelegate {
    override func loadView() { view = NSView() }
    func annotationDidRequestHide(_ annotation: PTYAnnotationReading) {}
    func annotationStringDidChange(_ annotation: PTYAnnotationReading) {}
    func annotationWillBeRemoved(_ annotation: PTYAnnotationReading) {}
    func setNoteHidden(_ hidden: Bool) { view.isHidden = hidden }
    func highlight() {}
}

final class PTYSessionAnnotationTests: XCTestCase {
    func testCursorAnnotationPrefersCursorThenRightThenLeftThenWholeLine() throws {
        for (columns, start, end): ([Int32], Int32, Int32) in [
            ([1, 2, 3], 2, 3), ([1, 3], 3, 4), ([1], 1, 2), ([], 0, 6)
        ] {
            let session = try XCTUnwrap(PTYSession(synthetic: false))
            let textView = try XCTUnwrap(AnnotationTextView(frame: .zero))
            session.textview = textView
            textView.matchingColumns = Set(columns)
            let harness = TerminalTestHarness(width: 6, height: 3)
            defer { withExtendedLifetime(harness) {} }
            let screen = harness.screen
            session.screen = screen
            screen.performBlock(joinedThreads: { _, state, _ in
                state.currentGrid.cursorX = 2
                state.currentGrid.cursorY = 1
            })

            session.addNoteAtCursor()

            let all = screen.annotations(in: VT100GridCoordRangeMake(0, 0, 6, 3))
            XCTAssertEqual(all?.count, 1)
            let note = try XCTUnwrap(all?.first)
            XCTAssertEqual(screen.coordRange(ofAnnotation: note), VT100GridCoordRangeMake(start, 1, end, 1))
        }
    }

    func testSmartSelectionPatternSkipsLowPrecisionAndMalformedRules() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let rules = [
            [kPrecisionKey: kHighPrecision, kRegexKey: "ab|cd"],
            [kPrecisionKey: kLowPrecision, kRegexKey: "skip"],
            [kPrecisionKey: kNormalPrecision, kRegexKey: "("],
            [kPrecisionKey: kNormalPrecision, kRegexKey: "ef"]
        ]
        session.profile = [KEY_GUID: ProfileModel.freshGuid()!, KEY_SMART_SELECTION_RULES: rules]
        XCTAssertEqual(session.smartSelectionPattern, "(?:ab|cd)|(?:ef)")
    }

    func testToggleHidesAllMixedNotesAndRevealsAllHiddenNotes() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let harness = TerminalTestHarness(width: 6, height: 3)
        let screen = harness.screen
        session.screen = screen
        for y: Int32 in [0, 1] {
            screen.addNote(PTYAnnotation(), in: VT100GridCoordRangeMake(0, y, 2, y),
                           focus: false, visible: false)
        }
        harness.sync()
        let notes = try XCTUnwrap(screen.annotations(in: VT100GridCoordRangeMake(0, 0, 6, 3)))
        XCTAssertEqual(notes.count, 2)
        let controllers = notes.map { note in
            let controller = AnnotationVisibilityController()
            note.delegate = controller
            return controller
        }
        controllers.first?.view.isHidden = true
        session.textViewToggleAnnotations()
        XCTAssertTrue(controllers.allSatisfy { $0.view.isHidden })
        session.textViewToggleAnnotations()
        XCTAssertTrue(controllers.allSatisfy { !$0.view.isHidden })
    }
}
