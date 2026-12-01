import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowResizeTests: XCTestCase {
    private final class Context: TerminalWindowResizeContext {
        var terminalWindowMeasurements = TerminalWindowMeasurements(screen: NSRect(x: 0, y: 0, width: 800, height: 600),
                                                                   window: NSRect(x: 20, y: 30, width: 700, height: 501),
                                                                   cell: NSSize(width: 10, height: 20),
                                                                   grid: VT100GridSizeMake(68, 24))
        var locksTerminalColumns = false
        var fullscreen = false
        var permission = PTYSessionResizePermission.allowed
        var promptForInactive: Bool?
        var onAllow: (() -> Void)?
        var cellRequest: VT100GridSize?
        var pointRequest: NSSize?
        func screenWindowIsFullscreen() -> Bool { fullscreen }
        func screenShouldInitiateWindowResize() -> PTYSessionResizePermission { permission }
        func confirmResize(whenInactive: Bool, once: @escaping () -> Void) {
            promptForInactive = whenInactive
            onAllow = once
        }
        func resizeTerminalGrid(_ size: VT100GridSize) { cellRequest = size }
        func resizeTerminalFrame(_ size: NSSize) { pointRequest = size }
    }

    func testCellAndPointRequestsUseTheirOwnUnitsAndSentinels() {
        let context = Context()
        TerminalResizeRequest.cells(rows: 0, columns: -1).perform(in: context)
        XCTAssertEqual(context.cellRequest?.height, 29)
        XCTAssertEqual(context.cellRequest?.width, 68)
        XCTAssertEqual(context.terminalWindowMeasurements.availableGrid(rounding: .towardZero).height, 28)
        TerminalResizeRequest.points(NSSize(width: 0, height: -1)).perform(in: context)
        XCTAssertEqual(context.pointRequest, NSSize(width: 800, height: 501))
    }

    func testApprovalMeasuresTheWindowWhenTheUserResponds() {
        let context = Context()
        context.permission = .deniedInactive
        TerminalResizeRequest.cells(rows: -1, columns: 0).perform(in: context)
        XCTAssertNil(context.cellRequest)
        XCTAssertEqual(context.promptForInactive, true)
        context.terminalWindowMeasurements = TerminalWindowMeasurements(screen: NSRect(x: 0, y: 0, width: 1200, height: 800),
                                                                       window: NSRect(x: 20, y: 30, width: 700, height: 501),
                                                                       cell: NSSize(width: 10, height: 20),
                                                                       grid: VT100GridSizeMake(68, 24))
        context.onAllow?()
        XCTAssertEqual(context.cellRequest?.height, 24)
        XCTAssertEqual(context.cellRequest?.width, 118)
    }

    func testFullscreenAndFixedColumnsRespectDifferentRequests() {
        let context = Context()
        context.permission = .denied
        context.fullscreen = true
        TerminalResizeRequest.points(NSSize(width: 500, height: 300)).perform(in: context)
        XCTAssertNil(context.onAllow)
        context.fullscreen = false
        context.locksTerminalColumns = true
        TerminalResizeRequest.cells(rows: 20, columns: 80).perform(in: context)
        XCTAssertNil(context.onAllow)
        TerminalResizeRequest.points(NSSize(width: 500, height: 300)).perform(in: context)
        XCTAssertEqual(context.promptForInactive, false)
        context.onAllow?()
        XCTAssertEqual(context.pointRequest, NSSize(width: 500, height: 300))
    }

    func testScreenDelegateUsesRowsThenColumnsForARealWindow() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        pane.setSessionSpecificProfileValues([KEY_DISABLE_WINDOW_RESIZING: false,
                                              KEY_DISABLE_UNFOCUSED_WINDOW_RESIZING: false])
        pane.screenSetSize(VT100GridSizeMake(20, 60))
        XCTAssertEqual(pane.screen.width(), 60)
        XCTAssertEqual(pane.screen.height(), 20)
    }

    func testWindowReportsUseTheSameDisplayOriginAsMoveRequests() {
        let display = NSRect(x: -1440, y: 120, width: 1440, height: 830)
        let coordinates = TerminalWindowCoordinates(display: display)
        let frame = NSRect(x: -1420, y: 600, width: 500, height: 300)
        let reported = coordinates.reportedFrame(for: frame)
        XCTAssertEqual(reported, NSRect(x: 20, y: 50, width: 500, height: 300))
        XCTAssertEqual(coordinates.appKitPoint(for: reported.origin), NSPoint(x: frame.minX, y: frame.maxY))
    }

    func testRealWindowConfigurationReportsItsVisibleFrameAndCellSize() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        let config = VT100MutableScreenConfiguration()
        _ = pane.updateTerminalWindowConfiguration(config)
        let display = try XCTUnwrap(fixture.window.screen).visibleFrame
        let frame = fixture.window.frame
        XCTAssertEqual(config.windowFrame.origin, NSPoint(x: frame.minX - display.minX, y: display.maxY - frame.maxY))
        XCTAssertEqual(config.windowFrame.size, frame.size)
        XCTAssertEqual(config.cellSize, pane.screenCellSize())
        XCTAssertTrue(config.sessionIsVisible)
    }
}
