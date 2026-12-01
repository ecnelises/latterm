import XCTest
@testable import iTerm2SharedARC

@MainActor
final class FindIndicatorWindowTests: XCTestCase {
    private func layout(_ range: VT100GridCoordRange, left: Int32 = 0, width: Int32 = 0) -> FindIndicatorLayout? {
        FindIndicatorLayout(match: VT100GridWindowedRangeMake(range, left, width),
                            visibleLines: VT100GridRangeMake(10, 4), columns: 80,
                            cell: NSSize(width: 8.5, height: 15),
                            margins: NSSize(width: 5, height: 3), padding: TextClipDrawing.padding)
    }

    func testSingleRowUsesMatchedColumnsAndFractionalCellSize() throws {
        let result = try XCTUnwrap(layout(VT100GridCoordRangeMake(3, 11, 8, 11)))
        XCTAssertEqual(result.imageSize, NSSize(width: 688, height: 20))
        XCTAssertEqual(result.crop, NSRect(x: 30.5, y: 0, width: 50.5, height: 20))
        XCTAssertEqual(result.frameInView, NSRect(x: 26.5, y: 15.5, width: 50.5, height: 20))
    }

    func testMultilineMatchClampsRowsAndUsesColumnWindow() throws {
        let result = try XCTUnwrap(layout(VT100GridCoordRangeMake(17, 8, 21, 16), left: 12, width: 20))
        XCTAssertEqual(result.range.start.x, 0)
        XCTAssertEqual(result.range.start.y, 10)
        XCTAssertEqual(result.range.end.x, 80)
        XCTAssertEqual(result.range.end.y, 13)
        XCTAssertEqual(result.crop, NSRect(x: 107, y: 0, width: 178, height: 65))
        XCTAssertEqual(result.frameInView, NSRect(x: 103, y: 0.5, width: 178, height: 65))
        XCTAssertNil(layout(VT100GridCoordRangeMake(0, 7, 2, 9)))
        XCTAssertNil(layout(VT100GridCoordRangeMake(0, 14, 5, 15)))
    }

    func testTextViewDelegateAddsChildWindowOnlyForVisibleMatch() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let lines = try XCTUnwrap(session.textview).rangeOfVisibleLines
        XCTAssertGreaterThan(lines.length, 0)
        func show(_ line: Int32) {
            session.textViewShowFindIndicator(VT100GridWindowedRangeMake(VT100GridCoordRangeMake(2, line, 4, line), 0, 0))
        }
        show(VT100GridRangeMax(lines) + 1)
        XCTAssertFalse(fixture.window.childWindows?.contains { $0 is FindIndicatorWindow } == true)
        show(lines.location)
        let child = try XCTUnwrap(fixture.window.childWindows?.first { $0 is FindIndicatorWindow })
        XCTAssertIdentical(child.parent, fixture.window)
        XCTAssertFalse(child.canBecomeKey)
    }
}
