import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalPaneZoomTests: XCTestCase {
    func testMaximizeReplayAndRestoreRetainsTheNestedPanesAndTheirOrder() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let window = fixture.terminal
        let tab = try XCTUnwrap(window.currentTab())
        let left = try XCTUnwrap(tab.activeSession)
        let right = fixture.split(left, vertically: true)
        let bottom = fixture.split(right, vertically: false)
        fixture.window.layoutIfNeeded()
        let active = try XCTUnwrap(tab.activeSession)
        let frames = try [left, right, bottom].map { try XCTUnwrap($0.view).frame }
        func orderedSessions() throws -> [PTYSession] {
            try XCTUnwrap(tab.orderedSessions as? [PTYSession])
        }
        let original = try orderedSessions()
        XCTAssertEqual(Set(original), Set([left, right, bottom]))
        active.screen.dvr = DVR(bufferCapacity: 1 << 20)
        active.screen.save(toDvr: IndexSet())

        tab.maximize()
        XCTAssertTrue(tab.isMaximized)
        XCTAssertEqual(tab.realRootView.subviews.count, 1)
        XCTAssertEqual(try orderedSessions(), original)
        window.irAdvance(-1)
        let replay = try XCTUnwrap(tab.activeSession)
        XCTAssertTrue(replay.live === active)
        XCTAssertTrue(tab.isMaximized)
        XCTAssertTrue(try orderedSessions().contains(replay))
        XCTAssertTrue(window.closeInstantReplay(nil, orTerminateSession: false))
        XCTAssertTrue(tab.isMaximized)
        XCTAssertTrue(tab.activeSession === active)

        tab.unmaximize()
        XCTAssertFalse(tab.isMaximized)
        XCTAssertEqual(try orderedSessions(), original)
        XCTAssertEqual(try [left, right, bottom].map { try XCTUnwrap($0.view).frame }, frames)
    }

    func testFailedCaptureDoesNotDetachOrResizeTheActivePane() {
        let root = NSSplitView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let pane = SessionView(frame: root.bounds)
        root.addSubview(pane)
        let frame = pane.frame
        let cancelled = TerminalPaneZoom(pane: pane, root: root) { _ in nil }
        XCTAssertNil(cancelled)
        XCTAssertTrue(pane.superview === root)
        XCTAssertEqual(pane.frame, frame)
    }
}

extension TerminalPaneZoomTests {
    func testDirectionalFocusUsesOriginalFramesWhileZoomed() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let window = fixture.terminal
        let tab = try XCTUnwrap(window.currentTab())
        let left = try XCTUnwrap(tab.activeSession)
        let top = fixture.split(left, vertically: true)
        let bottom = fixture.split(top, vertically: false)
        fixture.window.layoutIfNeeded()
        let original = try [left, top, bottom].map { try XCTUnwrap($0.view).frame }
        tab.activeSession = bottom
        tab.maximize()
        window.selectPaneUp(nil)
        XCTAssertTrue(tab.activeSession === top)
        XCTAssertTrue(tab.realRootView.subviews.first === top.view)
        XCTAssertEqual(try XCTUnwrap(top.view).frame, tab.realRootView.bounds)
        window.selectPaneLeft(nil)
        XCTAssertTrue(tab.activeSession === left)
        XCTAssertTrue(tab.realRootView.subviews.first === left.view)
        XCTAssertTrue(tab.isMaximized)
        XCTAssertEqual(tab.sessionsAtRight, [left])
        window.selectPaneRight(nil)
        XCTAssertTrue(tab.activeSession === top)
        window.selectPaneDown(nil)
        XCTAssertTrue(tab.activeSession === bottom)
        tab.unmaximize()
        XCTAssertTrue(tab.activeSession === bottom)
        XCTAssertEqual(try [left, top, bottom].map { try XCTUnwrap($0.view).frame }, original)
        XCTAssertEqual(tab.sessionsAtRight, [top, bottom])
        XCTAssertEqual(tab.sessionsAtLeft, [left])
    }

    func testProjectionPrefersRecentVisiblePaneAndWrapsToFarEdge() throws {
        let sessions = try (0..<5).map { index -> PTYSession in
            let session = try XCTUnwrap(PTYSession(synthetic: true))
            session.activityCounter = NSNumber(value: index)
            return session
        }
        let frames = [
            NSRect(x: 0, y: 0, width: 40, height: 80),
            NSRect(x: 41, y: 0, width: 30, height: 39),
            NSRect(x: 41, y: 40, width: 30, height: 40),
            NSRect(x: 72, y: 0, width: 30, height: 80),
            NSRect(x: 0, y: 81, width: 102, height: 20)
        ]
        let panes = zip(sessions, frames).map { TerminalPaneNavigation.Pane(session: $0, frame: $1) }
        let navigation = TerminalPaneNavigation(panes: panes, columnsFirst: true)
        let left = sessions[0], top = sessions[1], bottom = sessions[2], right = sessions[3]
        XCTAssertTrue(navigation.neighbor(of: left, toward: .maxX, wrap: false) === bottom)
        top.activityCounter = 10
        XCTAssertTrue(navigation.neighbor(of: left, toward: .maxX, wrap: false) === top)
        XCTAssertNil(navigation.neighbor(of: left, toward: .minX, wrap: false))
        XCTAssertTrue(navigation.neighbor(of: left, toward: .minX, wrap: true) === right)
        XCTAssertTrue(navigation.neighbor(of: right, toward: .maxX, wrap: true) === left)
        XCTAssertTrue(navigation.neighbor(of: top, toward: .minY, wrap: true) === sessions[4])
        XCTAssertEqual(navigation.sessions(at: .minY), [left, top, right])
        XCTAssertEqual(navigation.sessions(at: .maxY), [sessions[4]])
        XCTAssertEqual(navigation.readingOrder, [left, sessions[4], top, bottom, right])
        XCTAssertEqual(TerminalPaneNavigation(panes: panes, columnsFirst: false).readingOrder,
                       [left, top, right, bottom, sessions[4]])
        XCTAssertEqual(TerminalPaneNavigation.activityOrder(sessions), [left, bottom, right, sessions[4], top])
    }

    func testReadingOrderGroupsFractionalOffsetsWithoutChainingRows() {
        let points = [NSPoint(x: 10, y: 0), NSPoint(x: 5, y: 0.75), NSPoint(x: 0, y: 1.5)]
        let order = TerminalPaneNavigation.readingOrder(Array(points.reversed()), columnsFirst: false) { $0 }
        XCTAssertEqual(order, [points[1], points[0], points[2]])
    }

    func testReplacementSkipsDetachedAndEmptySubtrees() {
        let root = NSSplitView(frame: .zero)
        let nested = NSSplitView(frame: .zero)
        let first = SessionView(frame: .zero), last = SessionView(frame: .zero)
        root.addSubview(first)
        root.addSubview(nested)
        XCTAssertNil(TerminalPaneNavigation.replacement(for: first))
        nested.addSubview(last)
        XCTAssertTrue(TerminalPaneNavigation.replacement(for: first) === last)
        first.removeFromSuperview()
        XCTAssertNil(TerminalPaneNavigation.replacement(for: first))
        XCTAssertNil(TerminalPaneNavigation.replacement(for: last))
    }
}
