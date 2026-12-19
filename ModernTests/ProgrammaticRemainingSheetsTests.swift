//
//  ProgrammaticRemainingSheetsTests.swift
//  ModernTests
//
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class ProgrammaticRemainingSheetsTests: XCTestCase {
    func testHotkeyPreferencesWindowLoadsProgrammatically() {
        let controller = iTermHotkeyPreferencesWindowController()
        defer { controller.close() }
        controller.setExplanation("Test hotkey explanation")
        let model = iTermHotkeyPreferencesModel()
        controller.model = model

        XCTAssertEqual(controller.window?.title, "HotKey Window Preferences")
        let cell = iTermAdditionalHotKeyTableCellView(frame: NSRect(x: 0, y: 0, width: 223, height: 31))
        cell.objectValue = iTermAdditionalHotKeyObjectValue.objectValue(with: iTermShortcut(), inUseDescriptors: [])
        XCTAssertNotNil(cell.objectValue)
    }

    func testTmuxDashboardLoadsProgrammatically() {
        let controller = TmuxDashboardController()
        defer { controller.close() }
        XCTAssertEqual(controller.window?.title, "tmux Dashboard")
        XCTAssertNotNil(controller.window?.contentView)
    }

    func testStatusBarSetupViewLoadsProgrammatically() throws {
        let controller = try XCTUnwrap(iTermStatusBarSetupViewController(
            layoutDictionary: [:],
            darkBackground: false,
            allowRainbow: true
        ))
        let view = controller.view
        XCTAssertGreaterThan(view.subviews.count, 5)
        XCTAssertFalse(controller.layoutDictionary.isEmpty)
    }
}
