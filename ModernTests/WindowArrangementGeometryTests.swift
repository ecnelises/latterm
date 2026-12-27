import XCTest
@testable import iTerm2SharedARC

@MainActor
final class WindowArrangementGeometryTests: XCTestCase {
    func testFullscreenRoundTripKeepsPreviousFrameAndWindowType() {
        let frame = NSRect(x: -1600, y: 0, width: 1600, height: 1000)
        let previous = NSRect(x: -1550, y: 400, width: 800, height: 600)
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        WindowArrangementGeometry.encode(frame: frame, oldFrame: previous, fullscreen: true,
                                         windowType: .WINDOW_TYPE_LION_FULL_SCREEN,
                                         savedWindowType: .WINDOW_TYPE_TOP_PERCENTAGE,
                                         percentage: iTermPercentage(width: 72, height: -1), in: encoder)
        let restored = WindowArrangementGeometry(arrangement: encoder.mutableDictionary)
        XCTAssertEqual(restored.frame, frame)
        XCTAssertEqual(restored.oldFrame, previous)
        XCTAssertEqual(restored.windowType, .WINDOW_TYPE_LION_FULL_SCREEN)
        XCTAssertEqual(restored.savedWindowType, .WINDOW_TYPE_TOP_PERCENTAGE)
        XCTAssertEqual(restored.percentage.width, 72)
        XCTAssertEqual(restored.percentage.height, -1)
    }

    func testOlderArrangementsChooseTheAxisFromTheSavedFullscreenWindowType() {
        let restored = WindowArrangementGeometry(arrangement: [
            "LionFullscreen": "YES",
            "Saved Window Type": iTermWindowType.WINDOW_TYPE_RIGHT_PERCENTAGE.rawValue,
            "Window Type Percentage": 37,
            "X Origin": "-1280",
            "Y Origin": "40",
            "Width": 0,
            "Height": 480,
        ])
        XCTAssertEqual(restored.windowType, .WINDOW_TYPE_LION_FULL_SCREEN)
        XCTAssertEqual(restored.percentage.width, -1)
        XCTAssertEqual(restored.percentage.height, 37)
        XCTAssertEqual(restored.frame(fallback: NSSize(width: 700, height: 500)),
                       NSRect(x: -1280, y: 40, width: 700, height: 500))
    }

    func testEdgeWindowPreviewsUseTheOffsetOfTheRepresentedDisplay() {
        let screen = NSRect(x: -2000, y: 400, width: 2000, height: 1000)
        let preview = NSRect(x: 320, y: 75, width: 400, height: 200)
        func geometry(_ type: iTermWindowType, legacyCellSize: Bool = false) -> WindowArrangementGeometry {
            WindowArrangementGeometry(arrangement: [
                "Window Type": type.rawValue, "Window Type Percentage": [50, 50],
                "Width": 600, "Height": 400, "Edge Spanning Off": legacyCellSize
            ])
        }
        let bottom = geometry(.WINDOW_TYPE_BOTTOM_PERCENTAGE)
        XCTAssertEqual(bottom.previewFrame(screen: screen, in: preview), NSRect(x: 420, y: 175, width: 200, height: 100))
        let right = geometry(.WINDOW_TYPE_RIGHT_PERCENTAGE)
        XCTAssertEqual(right.previewFrame(screen: screen, in: preview), NSRect(x: 520, y: 125, width: 200, height: 100))
        let cells = geometry(.WINDOW_TYPE_RIGHT_PERCENTAGE, legacyCellSize: true)
        XCTAssertEqual(cells.windowType, .WINDOW_TYPE_RIGHT_CELLS)
        XCTAssertEqual(cells.previewFrame(screen: screen, in: preview), NSRect(x: 600, y: 75, width: 120, height: 80))
    }

    func testSavingOnlySomeTabsTracksSelectionWithinTheSavedArray() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let first = try XCTUnwrap(fixture.terminal.currentTab())
        fixture.addTab()
        fixture.addTab()
        let third = try XCTUnwrap(fixture.terminal.currentTab())
        let saved = iTermMutableDictionaryEncoderAdapter.encoder()
        XCTAssertTrue(WindowArrangementEncoder.encode(tabs: [first, third], selected: third, includingContents: false,
                                                     hideAfterOpening: false, hotkey: false, in: saved))
        XCTAssertEqual(saved.mutableDictionary["Selected Tab Index"] as? Int, 1)
        let tabs = try XCTUnwrap(saved.mutableDictionary["Tabs"] as? [PTYTab.Arrangement])
        XCTAssertEqual(tabs.count, 2)
        let pane = try XCTUnwrap(third.activeSession)
        XCTAssertNotNil(PTYTab.arrangement(forSessionWithGUID: pane.guid, in: tabs[1]))
    }

    func testWindowAndStandaloneArchivesContainTheSameSinglePane() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let live = try XCTUnwrap(fixture.terminal.currentSession())
        let other = fixture.split(live, vertically: true)
        let windowArchive = try XCTUnwrap(fixture.terminal.arrangement(with: live))
        let standalone = try XCTUnwrap(PseudoTerminal.arrangement(with: live))
        for archive in [windowArchive, standalone] {
            let tabs = try XCTUnwrap(archive["Tabs"] as? [PTYTab.Arrangement])
            let tab = try XCTUnwrap(tabs.first)
            XCTAssertEqual(tabs.count, 1)
            XCTAssertNotNil(PTYTab.arrangement(forSessionWithGUID: live.guid, in: tab))
            XCTAssertNil(PTYTab.arrangement(forSessionWithGUID: other.guid, in: tab))
            XCTAssertEqual(archive["Selected Tab Index"] as? Int, 0)
            XCTAssertEqual((archive["Archive"] as? [String: Int])?["columns"], Int(live.screen.width()))
        }
    }

    func testDetachedSessionWithoutAViewCannotProduceAnEmptyArchive() throws {
        let pane = try XCTUnwrap(PTYSession(synthetic: false))
        pane.profile = ProfileModel.sharedInstance().defaultBookmark()
        XCTAssertNil(PseudoTerminal.arrangement(with: pane))
    }

    func testRealWindowArrangementRestoresTheSameFrameBeforeTabsAreLoaded() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let arrangement = try XCTUnwrap(fixture.terminal.arrangement())
        let originalFrame = fixture.window.frame
        let restored = try XCTUnwrap(PseudoTerminal.bareTerminal(arrangement: arrangement,
                                                               forceOpeningHotKeyWindow: false, restoring: true))
        defer { restored.close() }
        XCTAssertEqual(restored.windowType(), fixture.terminal.windowType())
        XCTAssertEqual(restored.window?.frame, originalFrame)
    }

    func testPreviewLayoutHandlesAllTabPositionsToolbeltAndOverflow() throws {
        let windowRect = NSRect(x: 10, y: 20, width: 102, height: 60)
        XCTAssertNil(WindowArrangementGeometry.previewLayout(windowRect: windowRect,
                                                             tabCount: 0,
                                                             tabPosition: .topTab,
                                                             hasToolbelt: false))

        let top = try XCTUnwrap(WindowArrangementGeometry.previewLayout(windowRect: windowRect,
                                                                        tabCount: 2,
                                                                        tabPosition: .topTab,
                                                                        hasToolbelt: true))
        XCTAssertEqual(top.tabsRect, NSRect(x: 11, y: 20, width: 100, height: 10))
        XCTAssertEqual(top.tabRects.count, 2)
        XCTAssertEqual(top.contentRect, NSRect(x: 11, y: 30, width: 100, height: 49))
        XCTAssertEqual(top.toolbeltRect, NSRect(x: 102, y: 20, width: 9, height: 60))

        let bottom = try XCTUnwrap(WindowArrangementGeometry.previewLayout(windowRect: windowRect,
                                                                           tabCount: 2,
                                                                           tabPosition: .bottomTab,
                                                                           hasToolbelt: false))
        XCTAssertEqual(bottom.tabsRect, NSRect(x: 11, y: 70, width: 100, height: 10))
        XCTAssertEqual(bottom.contentRect, NSRect(x: 11, y: 20, width: 100, height: 49))
        XCTAssertNil(bottom.toolbeltRect)

        let left = try XCTUnwrap(WindowArrangementGeometry.previewLayout(windowRect: windowRect,
                                                                         tabCount: 20,
                                                                         tabPosition: .leftTab,
                                                                         hasToolbelt: false))
        XCTAssertEqual(left.tabsRect, NSRect(x: 11, y: 20, width: 20, height: 60))
        XCTAssertEqual(left.contentRect, NSRect(x: 31, y: 20, width: 80, height: 59))
        XCTAssertEqual(left.tabRects.count, 10) // clipped at window bottom (height 60, step 6)

        let right = try XCTUnwrap(WindowArrangementGeometry.previewLayout(windowRect: windowRect,
                                                                          tabCount: 2,
                                                                          tabPosition: .rightTab,
                                                                          hasToolbelt: false))
        XCTAssertEqual(right.tabsRect, NSRect(x: 91, y: 20, width: 20, height: 60))
        XCTAssertEqual(right.contentRect, NSRect(x: 11, y: 20, width: 80, height: 59))
    }
}
