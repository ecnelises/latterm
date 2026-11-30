import XCTest
@testable import iTerm2SharedARC

private final class ZoomTextView: PTYTextView {
    override var firstVisibleAbsoluteLineNumber: Int64 { Int64(Int32.max) + 100 }
    var restoredLine: Int64?
    var restoredHeight: Int32?

    override func scroll(toAbsoluteOffset offset: Int64, height: Int32) {
        restoredLine = offset
        restoredHeight = height
    }
}

private final class ZoomFindDriver: iTermFindDriver {
    var query = ""
    override var findString: String! {
        get { query }
        set { query = newValue }
    }
    override func setFindStringUnconditionally(_ value: String!) {
        query = value
    }
}

private final class ZoomSessionView: SessionView {
    let driverForTest: ZoomFindDriver = ZoomFindDriver(viewController: nil, filterViewController: nil)
    override var findDriver: iTermFindDriver? { driverForTest }
}

final class PTYSessionZoomStateTests: XCTestCase {
    func testRestoresAbsoluteScrollPositionAndSearch() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        let view = ZoomSessionView(frame: frame)
        let textView = try XCTUnwrap(ZoomTextView(frame: frame))
        session.view = view
        session.textview = textView
        view.driverForTest.query = "old query"
        let saved = try XCTUnwrap(session.stateToSaveForZoom)

        view.driverForTest.query = "new query"
        session.restoreState(forZoom: nil)
        XCTAssertNil(textView.restoredLine)
        XCTAssertEqual(view.driverForTest.query, "new query")

        session.restoreState(forZoom: saved)
        XCTAssertEqual(textView.restoredLine, textView.firstVisibleAbsoluteLineNumber)
        XCTAssertEqual(textView.restoredHeight, session.screen.height())
        XCTAssertEqual(view.driverForTest.query, "old query")

        view.driverForTest.query = ""
        let empty = try XCTUnwrap(session.stateToSaveForZoom)
        XCTAssertNil(empty.searchQuery)
        view.driverForTest.query = "keep this search"
        session.restoreState(forZoom: empty)
        XCTAssertEqual(view.driverForTest.query, "keep this search")
    }
}
