import AppKit
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class SplitPanelTests: XCTestCase {
    func testMenuActionsAreExposedToTheResponderChain() {
        for action in ["openSplitHorizontallySheet:", "openSplitVerticallySheet:", "splitHorizontally:", "splitVertically:"] {
            XCTAssertTrue(PseudoTerminal.instancesRespond(to: NSSelectorFromString(action)), action)
        }
    }

    func testProfileChoiceDoubleClickAndCancellation() throws {
        let model = try XCTUnwrap(ProfileModel.sharedInstance())
        for vertical in [false, true] {
            let controller = try XCTUnwrap(SplitPanel(vertical: vertical, model: model))
            let content = try XCTUnwrap(controller.window?.contentView)
            let label = try XCTUnwrap(content.subviews.compactMap { $0 as? NSTextField }.first)
            XCTAssertTrue(label.stringValue.contains(vertical ? "vertically" : "horizontally"))
            let buttons = content.subviews.compactMap { $0 as? NSButton }
            let accept = try XCTUnwrap(buttons.first { $0.keyEquivalent == "\r" })
            let cancel = try XCTUnwrap(buttons.first { $0.keyEquivalent == "\u{1b}" })
            let profiles = try XCTUnwrap(content.subviews.compactMap { $0 as? ProfileListView }.first)
            profiles.allowEmptySelection()
            profiles.deselectAll()
            XCTAssertFalse(accept.isEnabled)
            XCTAssertNil(controller.selectedGUID)
            XCTAssertGreaterThan(profiles.numberOfRows, 0)
            profiles.selectRowIndex(0)
            let guid = try XCTUnwrap(profiles.selectedGuid)
            XCTAssertTrue(accept.isEnabled)
            profiles.onDoubleClick(nil)
            XCTAssertEqual(controller.selectedGUID, guid)
            cancel.performClick(nil)
            XCTAssertNil(controller.selectedGUID)
            accept.performClick(nil)
            XCTAssertEqual(controller.selectedGUID, guid)
            controller.close()
        }
    }

    func testFractionalWidthsRoundAfterMultiplyingColumns() {
        let cell = NSSize(width: 7.5, height: 14.5)
        let size = TerminalWindowSizeHelper.minimumPaneSize(cell: cell)
        XCTAssertEqual(size.width, ceil(7.5 * CGFloat(kVT100ScreenMinColumns)) + 2 * CGFloat(iTermPreferences.sideMargins()))
        XCTAssertEqual(size.height, 14.5 * CGFloat(kVT100ScreenMinRows) + 2 * CGFloat(iTermPreferences.topBottomMargins()))
    }
}
