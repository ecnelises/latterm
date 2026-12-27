import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalTabTmuxCoordinatorTests: XCTestCase {
    func testAdjustedTmuxSizeAddsRowWhenPaneBorderStatusEnabled() {
        XCTAssertEqual(
            TerminalTabTmuxCoordinator.adjustedTmuxSize(contentSize: NSSize(width: 80, height: 24),
                                                        paneBorderStatus: .off),
            NSSize(width: 80, height: 24)
        )
        XCTAssertEqual(
            TerminalTabTmuxCoordinator.adjustedTmuxSize(contentSize: NSSize(width: 80, height: 24),
                                                        paneBorderStatus: .top),
            NSSize(width: 80, height: 25)
        )
        XCTAssertEqual(
            TerminalTabTmuxCoordinator.adjustedTmuxSize(contentSize: NSSize(width: 80, height: 0),
                                                        paneBorderStatus: .bottom),
            NSSize(width: 80, height: 0)
        )
    }

    func testMaximizedPaneGridSizeUsesVisibleTreeAndSubtractsBorderRow() {
        let parseTree: NSDictionary = [
            kLayoutDictWidthKey: 100,
            kLayoutDictHeightKey: 30
        ]
        let visibleTree: NSDictionary = [
            kLayoutDictWidthKey: "80",
            kLayoutDictHeightKey: "24"
        ]

        let fromParse = TerminalTabTmuxCoordinator.maximizedPaneGridSize(parseTree: parseTree,
                                                                         visibleParseTree: nil,
                                                                         paneBorderStatus: .off)
        XCTAssertEqual(fromParse.width, 100)
        XCTAssertEqual(fromParse.height, 30)

        let fromVisible = TerminalTabTmuxCoordinator.maximizedPaneGridSize(parseTree: parseTree,
                                                                           visibleParseTree: visibleTree,
                                                                           paneBorderStatus: .top)
        XCTAssertEqual(fromVisible.width, 80)
        XCTAssertEqual(fromVisible.height, 23)

        let floor = TerminalTabTmuxCoordinator.maximizedPaneGridSize(parseTree: [
            kLayoutDictWidthKey: 10,
            kLayoutDictHeightKey: 1
        ], visibleParseTree: nil, paneBorderStatus: .top)
        XCTAssertEqual(floor.width, 10)
        XCTAssertEqual(floor.height, 1)
    }

    func testRequiresLayoutAdjustmentHandlesResizingEnabledAndDisabled() {
        let cell = NSSize(width: 8, height: 16)
        XCTAssertFalse(
            TerminalTabTmuxCoordinator.requiresLayoutAdjustment(rootSize: NSSize(width: 80, height: 160),
                                                                flexibleSize: NSSize(width: 87, height: 175),
                                                                cellSize: cell,
                                                                disableWindowResizing: true)
        )
        XCTAssertTrue(
            TerminalTabTmuxCoordinator.requiresLayoutAdjustment(rootSize: NSSize(width: 80, height: 160),
                                                                flexibleSize: NSSize(width: 88, height: 175),
                                                                cellSize: cell,
                                                                disableWindowResizing: true)
        )
        XCTAssertTrue(
            TerminalTabTmuxCoordinator.requiresLayoutAdjustment(rootSize: NSSize(width: 81, height: 160),
                                                                flexibleSize: NSSize(width: 80, height: 160),
                                                                cellSize: cell,
                                                                disableWindowResizing: true)
        )
        XCTAssertFalse(
            TerminalTabTmuxCoordinator.requiresLayoutAdjustment(rootSize: NSSize(width: 80, height: 160),
                                                                flexibleSize: NSSize(width: 120, height: 240),
                                                                cellSize: cell,
                                                                disableWindowResizing: false)
        )
        XCTAssertTrue(
            TerminalTabTmuxCoordinator.requiresLayoutAdjustment(rootSize: NSSize(width: 80, height: 241),
                                                                flexibleSize: NSSize(width: 120, height: 240),
                                                                cellSize: cell,
                                                                disableWindowResizing: false)
        )
    }

    func testJuniorSessionToActivateFindsFirstNonSeniorAndResetsAllFlags() throws {
        let s1 = try XCTUnwrap(PTYSession(synthetic: true))
        let s2 = try XCTUnwrap(PTYSession(synthetic: true))
        let s3 = try XCTUnwrap(PTYSession(synthetic: true))

        XCTAssertNil(TerminalTabTmuxCoordinator.juniorSessionToActivate(in: [s1, s2]))

        s1.sessionIsSeniorToTmuxSplitPane = true
        let junior = TerminalTabTmuxCoordinator.juniorSessionToActivate(in: [s1, s2, s3])
        XCTAssertTrue(junior === s2)
        XCTAssertFalse(s1.sessionIsSeniorToTmuxSplitPane)
        XCTAssertFalse(s2.sessionIsSeniorToTmuxSplitPane)
        XCTAssertFalse(s3.sessionIsSeniorToTmuxSplitPane)

        s1.sessionIsSeniorToTmuxSplitPane = true
        s2.sessionIsSeniorToTmuxSplitPane = true
        XCTAssertNil(TerminalTabTmuxCoordinator.juniorSessionToActivate(in: [s1, s2]))
        XCTAssertFalse(s1.sessionIsSeniorToTmuxSplitPane)
        XCTAssertFalse(s2.sessionIsSeniorToTmuxSplitPane)
    }

    func testPerformResizeBalancesCounterOnNormalReturn() throws {
        let fixture = TerminalWindowTestFixture(showWindow: false)
        defer { fixture.close() }
        let tab = try XCTUnwrap(fixture.terminal.currentTab())
        let coordinator = TerminalTabTmuxCoordinator()
        var activeInside = false

        coordinator.performResize(in: tab,
                                  root: tab.rootView as? NSSplitView,
                                  flexibleView: nil,
                                  replacingTree: false) {
            activeInside = coordinator.isOriginatedResizeInProgress
        }

        XCTAssertTrue(activeInside)
        XCTAssertFalse(coordinator.isOriginatedResizeInProgress)
        XCTAssertEqual(coordinator.originatedResizeCount, 0)
    }
}
