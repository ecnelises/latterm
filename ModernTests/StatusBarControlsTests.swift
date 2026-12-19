import XCTest
@testable import iTerm2SharedARC

@MainActor
final class StatusBarControlsTests: XCTestCase {
    private final class MockFilterDelegate: MiniFilterViewControllerDelegate {
        var didClose = false
        var lastQuery: String?

        func closeFilterComponent() {
            didClose = true
        }

        func searchQueryDidChange(_ query: String, editor: NSTextView?) {
            lastQuery = query
        }

        func filterViewControllerFindDriver() -> iTermFindDriver? {
            nil
        }
    }

    func testTextPopoverLoadsProgrammaticallyAndClampsMaxHeight() {
        let controller = iTermTextPopoverViewController()
        // Popover must be lazily available before accessing `view`.
        XCTAssertEqual(controller.popover.behavior, .transient)
        XCTAssertTrue(controller.popover.contentViewController === controller)

        _ = controller.view
        XCTAssertNotNil(controller.textView)
        XCTAssertFalse(controller.textView.isEditable)
        XCTAssertTrue(controller.textView.isSelectable)
        XCTAssertEqual(controller.textView.enclosingScrollView?.contentView.automaticallyAdjustsContentInsets, false)
        XCTAssertEqual(controller.textView.enclosingScrollView?.contentView.contentInsets.top, 0)

        controller.maxHeight = 80
        let lines = (1...20).map { "Line \($0) sample text" }.joined(separator: "\n")
        controller.append(lines)
        controller.append(NSAttributedString(string: "\nTail"))
        controller.sizeToFit()

        XCTAssertEqual(controller.view.frame.height, 80, accuracy: 0.5)
        XCTAssertEqual(controller.textView.enclosingScrollView?.verticalScrollElasticity, .automatic)
    }

    func testMiniFilterBuildsControlsMenuAndHandlesEscape() {
        let controller = MiniFilterViewController()
        let delegate = MockFilterDelegate()
        controller.delegate = delegate

        controller.canClose = false
        XCTAssertTrue(controller.closeButton.isHidden)
        controller.canClose = true
        XCTAssertFalse(controller.closeButton.isHidden)

        let modeItems = (controller.searchField.searchMenuTemplate?.items ?? []).filter { !$0.isSeparatorItem }
        XCTAssertEqual(modeItems.map(\.tag), [0, 1, 2, 3, 4])
        XCTAssertTrue(modeItems.allSatisfy { $0.target === controller })

        controller.sizeToFit(size: NSSize(width: 240, height: 18))
        XCTAssertEqual(controller.view.frame.width, 240, accuracy: 0.5)
        XCTAssertGreaterThan(controller.searchField.frame.width, 100)

        controller.searchField.stringValue = "hello"
        let handled = controller.control(
            controller.searchField,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertTrue(handled)
        XCTAssertTrue(delegate.didClose)
        XCTAssertEqual(controller.searchField.stringValue, "")
    }

    func testMiniSearchBuildsLayoutViewMenuAndControls() throws {
        let controller = try XCTUnwrap(iTermMiniSearchFieldViewController())
        let root = try XCTUnwrap(controller.view as? iTermLayoutReportingView)
        XCTAssertTrue(root.layoutReportingDelegate === controller)
        XCTAssertFalse(root.autoresizesSubviews)

        let searchField = try XCTUnwrap(root.subviews.compactMap { $0 as? iTermMiniSearchField }.first)
        let arrows = try XCTUnwrap(root.subviews.compactMap { $0 as? NSSegmentedControl }.first)
        let closeButton = try XCTUnwrap(root.subviews.compactMap { $0 as? NSButton }.first)

        XCTAssertEqual(arrows.segmentCount, 2)
        let menuItems = (searchField.searchMenuTemplate?.items ?? []).filter { !$0.isSeparatorItem }
        XCTAssertEqual(menuItems.map(\.tag), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(menuItems.last?.action, NSSelectorFromString("eraseSearchHistory:"))

        controller.canClose = false
        controller.size(toFit: NSSize(width: 260, height: 18))
        XCTAssertTrue(closeButton.isHidden)
        controller.canClose = true
        controller.size(toFit: NSSize(width: 260, height: 18))
        XCTAssertFalse(closeButton.isHidden)

        controller.tintColor = .systemBlue
        XCTAssertEqual(searchField.textColor, .systemBlue)
        controller.findString = "query"
        XCTAssertEqual(controller.findString, "query")
    }
}
