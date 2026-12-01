import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalMarkAlertTests: XCTestCase {
    func testBackgroundTabAndExplicitNextMarkRespectSuspension() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        _ = fixture.addTab()
        XCTAssertTrue(pane.shouldAlertForMark(offscreenEnabled: true, suspended: false))
        XCTAssertFalse(pane.shouldAlertForMark(offscreenEnabled: true, suspended: true))
        XCTAssertFalse(pane.shouldAlertForMark(offscreenEnabled: false, suspended: false))
        pane.alertOnNextMark = true
        XCTAssertTrue(pane.shouldAlertForMark(offscreenEnabled: false, suspended: true))
    }

    func testSuppressedMarkCompletesBeforeRearmingOffscreenAlerts() async throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let pane = try XCTUnwrap(fixture.terminal.currentSession())
        pane.saveScrollPosition(withName: "example")
        pane.sync()
        let mark = try XCTUnwrap(pane.screen.lastMarks()?.first)
        var events = [String]()
        await withCheckedContinuation { continuation in
            pane.deliverMarkAlert(mark, requested: false, suspended: true) {
                events.append("rearmed")
                continuation.resume()
            } completion: {
                events.append("completed")
            }
            XCTAssertEqual(events, ["completed"])
        }
        XCTAssertEqual(events, ["completed", "rearmed"])
    }
}
