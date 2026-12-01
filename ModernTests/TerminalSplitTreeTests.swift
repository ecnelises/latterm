import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalSplitTreeTests: XCTestCase {
    private func split(vertical: Bool, children: [NSView]) -> NSSplitView {
        let split = NSSplitView(frame: NSRect(x: 0, y: 0, width: 101, height: 77))
        split.dividerStyle = .thin
        split.isVertical = vertical
        children.forEach(split.addSubview)
        return split
    }

    func testRemovingSiblingPromotesTheRemainingSplitIntoTheSameRoot() {
        let first = SessionView(frame: .zero), last = SessionView(frame: .zero)
        let close = SessionView(frame: .zero)
        let column = split(vertical: false, children: [first, last])
        let root = split(vertical: true, children: [column, close])
        TerminalSplitTree.remove(close, in: root)
        XCTAssertFalse(root.isVertical)
        XCTAssertEqual(root.subviews, [first, last])
        XCTAssertNil(TerminalSplitTree.validationError(in: root))
        TerminalSplitTree.remove(first, in: root)
        XCTAssertEqual(root.subviews, [last])
        TerminalSplitTree.remove(first, in: root)
        XCTAssertEqual(root.subviews, [last])
    }

    func testReplacingInteriorSplitPreservesSiblingAndReadingOrder() {
        let panes = (0..<5).map { _ in SessionView(frame: .zero) }
        let inner = split(vertical: true, children: [panes[1], panes[2]])
        let middle = split(vertical: false, children: [inner, panes[3]])
        let root = split(vertical: true, children: [panes[0], middle, panes[4]])
        TerminalSplitTree.remove(panes[3], in: root)
        XCTAssertEqual(root.subviews, [panes[0], panes[1], panes[2], panes[4]])
        XCTAssertNil(TerminalSplitTree.validationError(in: root))
    }

    func testEvenSplitFillsTheLastPixelAndNotifiesNestedSplitFirst() {
        let a = SessionView(frame: .zero), b = SessionView(frame: .zero)
        let nested = split(vertical: false, children: [a, b])
        let last = SessionView(frame: .zero)
        let root = split(vertical: true, children: [nested, SessionView(frame: .zero), last])
        var updated: [NSSplitView] = []
        TerminalSplitTree.arrangeEvenly(root) { updated.append($0) }
        XCTAssertEqual(updated, [nested, root])
        XCTAssertEqual(last.frame.maxX, root.bounds.width)
        XCTAssertEqual(b.frame.maxY, nested.bounds.height)
        XCTAssertEqual(b.frame.minY, a.frame.maxY + nested.dividerThickness)
    }

    func testKeyboardMoveResolvesTheParentDividerOfANestedPane() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let left = try XCTUnwrap(tab.activeSession)
        _ = fixture.split(left, vertically: true)
        let bottom = fixture.split(left, vertically: false)
        fixture.window.layoutIfNeeded()
        let column = try XCTUnwrap(bottom.view?.superview as? NSSplitView)
        let root = try XCTUnwrap(column.superview as? NSSplitView)
        let before = root.subviews[0].frame.maxX
        let pane = try XCTUnwrap(bottom.view)
        let step: (NSSplitView, Int) -> CGFloat = { split, index in
            XCTAssertTrue(split === root)
            XCTAssertEqual(index, 0)
            return 10
        }
        XCTAssertTrue(TerminalSplitTree.moveDivider(of: pane, horizontally: true, by: 1, apply: false, step: step))
        XCTAssertEqual(root.subviews[0].frame.maxX, before)
        XCTAssertTrue(TerminalSplitTree.moveDivider(of: pane, horizontally: true, by: 1, apply: true, step: step))
        XCTAssertGreaterThan(root.subviews[0].frame.maxX, before)
        XCTAssertFalse(TerminalSplitTree.moveDivider(of: pane, horizontally: true, by: 10000, apply: true, step: step))
    }
}
