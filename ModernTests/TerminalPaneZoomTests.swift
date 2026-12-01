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
        let cancelled = TerminalPaneZoom(pane: pane, readingOrder: [pane]) { _ in nil }
        XCTAssertNil(cancelled)
        XCTAssertTrue(pane.superview === root)
        XCTAssertEqual(pane.frame, frame)
    }
}
