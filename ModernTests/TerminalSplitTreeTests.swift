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

    func testDividerUsesOnlyNeighboringSubtreesAndSnapsTowardStart() throws {
        let panes = (0..<4).map { _ in SessionView(frame: .zero) }
        let column = split(vertical: false, children: [panes[1], panes[2]])
        let root = split(vertical: true, children: [panes[0], column, panes[3]])
        column.frame = NSRect(x: 31, y: 0, width: 40, height: 80)
        panes[3].frame = NSRect(x: 72, y: 0, width: 29, height: 80)
        let divider = try XCTUnwrap(TerminalSplitDivider(split: root, index: 1))
        XCTAssertTrue(divider.leadingPane === panes[1])
        XCTAssertEqual(divider.adjacentPanes, Array(panes.dropFirst()))
        XCTAssertEqual(divider.bound(minimum: true) { _ in NSSize(width: 12, height: 6) }, 43)
        XCTAssertEqual(divider.bound(minimum: false) { _ in NSSize(width: 12, height: 6) },
                       101 - 12 - root.dividerThickness)
        XCTAssertEqual(divider.snappedPosition(80, step: 7.5), 78.5)
        XCTAssertEqual(divider.snappedPosition(63, step: 7.5), 63.5)
        XCTAssertEqual(divider.snappedPosition(69, step: 0), 69)
        XCTAssertEqual(divider.cellDelta(movement: NSSize(width: -16, height: 0),
                                         cellSize: NSSize(width: 7.5, height: 14)), -2)
        XCTAssertEqual(divider.cellDelta(movement: NSSize(width: 12, height: 0), cellSize: .zero), 0)
        panes[1].removeFromSuperview()
        panes[2].removeFromSuperview()
        XCTAssertNil(divider.leadingPane)
        panes[3].removeFromSuperview()
        XCTAssertNil(TerminalSplitDivider(split: root, index: 1))
        XCTAssertNil(TerminalSplitDivider(split: root, index: -1))
        XCTAssertNil(TerminalSplitDivider(split: root, index: Int.max))
    }

    func testStackedDividerMeasuresHeightAndIgnoresHorizontalDrift() throws {
        let first = SessionView(frame: .zero), second = SessionView(frame: .zero)
        let root = split(vertical: false, children: [first, second])
        first.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
        second.frame = NSRect(x: 0, y: 41, width: 100, height: 36)
        let divider = try XCTUnwrap(TerminalSplitDivider(split: root, index: 0))
        XCTAssertEqual(divider.bound(minimum: true) { _ in NSSize(width: 30, height: 9) }, 9)
        XCTAssertEqual(divider.snappedPosition(59, step: 16), 56)
        XCTAssertEqual(divider.cellDelta(movement: NSSize(width: 1, height: 32),
                                         cellSize: NSSize(width: 7.5, height: 16)), 2)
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

extension TerminalSplitTreeTests {
    func testSplitCapacityCountsNewPaneDividersAndMovingSiblings() {
        let a = SessionView(frame: .zero), b = SessionView(frame: .zero)
        let root = split(vertical: true, children: [a, b])
        let minimum = NSSize(width: 30, height: 12)
        func fits(_ width: CGFloat, moving: SessionView? = nil) -> Bool {
            TerminalSplitTree.canSplit(a, in: root, zoom: nil, vertical: true,
                                       minimum: NSSize(width: width, height: 12), moving: moving) { _ in minimum }
        }
        let available = root.bounds.width - 2 * minimum.width - 2 * root.dividerThickness
        XCTAssertTrue(fits(available))
        XCTAssertFalse(fits(available + 0.5))
        XCTAssertTrue(fits(available + 0.5, moving: b))
        XCTAssertFalse(fits(1, moving: a))
        XCTAssertEqual(root.subviews, [a, b])
    }

    func testPerpendicularSplitChecksOnlyRequestedSlot() {
        let small = SessionView(frame: .zero), large = SessionView(frame: .zero)
        let root = split(vertical: false, children: [small, large])
        small.frame = NSRect(x: 0, y: 0, width: 101, height: 10)
        large.frame = NSRect(x: 0, y: 11, width: 101, height: 66)
        let minimum = NSSize(width: 30, height: 12)
        func fits(_ pane: SessionView) -> Bool {
            TerminalSplitTree.canSplit(pane, in: root, zoom: nil, vertical: true,
                                       minimum: minimum, moving: nil) { _ in minimum }
        }
        XCTAssertFalse(fits(small))
        XCTAssertTrue(fits(large))
        let other = split(vertical: true, children: [large])
        XCTAssertFalse(fits(large))
        TerminalSplitTree.remove(large, in: root)
        XCTAssertTrue(large.superview === other)
    }

    func testInsertionBeforeAndAfterKeepsRootAndAlternatesAxes() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let root = try XCTUnwrap(tab.realRootView as? NSSplitView)
        let original = try XCTUnwrap(tab.activeSession)
        let last = fixture.split(original, vertically: true)
        let middle = fixture.split(original, vertically: true)
        XCTAssertEqual(tab.sessions(), [original, middle, last])
        XCTAssertEqual(TerminalSplitTree.tmuxLayout(for: root), "even-horizontal")
        let top = try XCTUnwrap(PTYSession(synthetic: false))
        top.profile = middle.profile
        XCTAssertTrue(fixture.terminal.splitVertically(false, before: true, adding: top,
                                                       targetSession: middle, performSetup: true))
        XCTAssertTrue(tab.realRootView === root)
        XCTAssertEqual(tab.sessions(), [original, top, middle, last])
        XCTAssertEqual(TerminalSplitTree.tmuxLayout(for: root), "tiled")
        let column = try XCTUnwrap(top.view?.superview as? PTYSplitView)
        XCTAssertEqual(TerminalSplitTree.tmuxLayout(for: column), "even-vertical")
        XCTAssertTrue(column.delegate === tab)
        XCTAssertNil(TerminalSplitTree.validationError(in: root))
        tab.remove(top)
        XCTAssertEqual(tab.sessions(), [original, middle, last])
        XCTAssertTrue(middle.view?.superview === root)
    }

    func testZoomedSplitUsesOriginalParentCapacityAndLeavesZoomIntact() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let left = try XCTUnwrap(tab.activeSession)
        let right = fixture.split(left, vertically: true)
        let width = tab.realRootView.bounds.width
        let minimum = NSSize(width: width * 0.55, height: 10)
        XCTAssertTrue(tab.canSplit(left, vertically: true, minimum: minimum, moving: nil))
        tab.activeSession = right
        tab.maximize()
        XCTAssertTrue(tab.canSplit(left, vertically: true, minimum: minimum, moving: nil))
        XCTAssertFalse(tab.canSplit(left, vertically: false, minimum: minimum, moving: nil))
        XCTAssertFalse(tab.canSplit(left, vertically: true, minimum: tab.realRootView.bounds.size, moving: nil))
        XCTAssertTrue(tab.isMaximized)
        XCTAssertTrue(tab.activeSession === right)
        tab.unmaximize()
    }

    func testWindowRejectsForeignSplitWithoutMutatingEitherTab() throws {
        let first = TerminalWindowTestFixture(), other = TerminalWindowTestFixture()
        defer { first.close(); other.close() }
        let target = try XCTUnwrap(other.terminal.currentSession())
        let child = try XCTUnwrap(PTYSession(synthetic: false))
        let original = first.terminal.currentSession()
        XCTAssertFalse(first.terminal.splitVertically(true, before: false, adding: child,
                                                      targetSession: target, performSetup: true))
        XCTAssertNil(child.delegate)
        XCTAssertTrue(first.terminal.currentSession() === original)
        XCTAssertEqual(other.terminal.currentTab()?.sessions(), [target])
    }
}
