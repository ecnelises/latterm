import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalWindowDisplayLayoutTests: XCTestCase {
    private final class Host: TerminalWindowDisplayHost {
        var currentDisplayMetrics = TerminalDisplayMetrics(number: 1, size: NSSize(width: 1440, height: 960),
                                                         scale: 2, safeAreaTop: 0)
        var fullscreenLayout = TerminalFullscreenLayout.native
        var changingFullscreenLayout = false
        var hasLoanedTabBar = false
        var refreshes = [TerminalFullscreenLayout]()
        func refreshDisplayLayout(_ mode: TerminalFullscreenLayout) { refreshes.append(mode) }
    }

    private func finishPendingRefresh() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func testMovingBetweenEqualSizeDisplaysRefreshesOnlyLayout() async {
        let host = Host()
        let coordinator = TerminalWindowDisplayLayout(host: host)
        coordinator.recordCurrentDisplay()
        host.currentDisplayMetrics.number = 2
        XCTAssertFalse(coordinator.windowChangedDisplay())
        host.currentDisplayMetrics.safeAreaTop = 32
        coordinator.displayParametersChanged()
        XCTAssertFalse(coordinator.windowChangedDisplay())
        XCTAssertTrue(host.refreshes.isEmpty)
        await finishPendingRefresh()
        XCTAssertEqual(host.refreshes, [.native])
        XCTAssertFalse(coordinator.windowChangedDisplay())
        await finishPendingRefresh()
        XCTAssertEqual(host.refreshes, [.native])
    }

    func testScaleChangeInvalidatesRendererAndQueuedRefreshChecksCurrentMode() async {
        let host = Host()
        let coordinator = TerminalWindowDisplayLayout(host: host)
        coordinator.recordCurrentDisplay()
        host.currentDisplayMetrics.scale = 1
        XCTAssertTrue(coordinator.windowChangedDisplay())
        host.changingFullscreenLayout = true
        await finishPendingRefresh()
        XCTAssertTrue(host.refreshes.isEmpty)
        host.changingFullscreenLayout = false
        host.currentDisplayMetrics.size.height += 40
        XCTAssertTrue(coordinator.windowChangedDisplay())
        host.fullscreenLayout = .traditional
        await finishPendingRefresh()
        XCTAssertEqual(host.refreshes, [.traditional])
    }

    func testNativeTitlebarOnLoanRefreshesWithoutGeometryChange() async {
        let host = Host()
        let coordinator = TerminalWindowDisplayLayout(host: host)
        coordinator.recordCurrentDisplay()
        host.hasLoanedTabBar = true
        coordinator.displayParametersChanged()
        coordinator.displayParametersChanged()
        await finishPendingRefresh()
        XCTAssertEqual(host.refreshes, [.native])
        host.fullscreenLayout = .traditional
        coordinator.displayParametersChanged()
        await finishPendingRefresh()
        XCTAssertEqual(host.refreshes, [.native])
    }

    func testRealWindowKeepsActivePaneAcrossFullscreenDisplayNotification() async throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let terminal = fixture.terminal
        let pane = try XCTUnwrap(terminal.currentSession())
        terminal.toggleTraditionalFullScreenMode()
        XCTAssertEqual(terminal.fullscreenLayout, .traditional)
        terminal.screenParametersDidChange()
        await finishPendingRefresh()
        XCTAssertTrue(terminal.currentSession() === pane)
        XCTAssertEqual(pane.view?.window, fixture.window)
        XCTAssertGreaterThan(pane.screen.height(), 0)
        terminal.toggleTraditionalFullScreenMode()
        XCTAssertEqual(terminal.fullscreenLayout, .windowed)
        XCTAssertTrue(terminal.currentSession() === pane)
    }

    func testRevealingAnInactiveSplitPaneSelectsItsTabAndPane() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let target = try XCTUnwrap(fixture.terminal.currentSession())
        let targetTab = try XCTUnwrap(fixture.terminal.currentTab())
        _ = fixture.split(target, vertically: true)
        let otherTab = fixture.addTab()
        target.revealAsPeerWithoutActivatingWindow()
        XCTAssertTrue(fixture.terminal.currentSession() === otherTab)
        target.reveal()
        XCTAssertTrue(fixture.terminal.currentTab() === targetTab)
        XCTAssertTrue(fixture.terminal.currentSession() === target)
    }
}
