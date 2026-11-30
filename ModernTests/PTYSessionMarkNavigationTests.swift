import XCTest
@testable import iTerm2SharedARC

private final class MarkNavigationTextView: PTYTextView {
    var flashes = [String]()
    var scrolledIntoView: Int32?
    var scrolledToTop: Int32?
    var lastHighlight: (line: Int32, hasErrorCode: Bool)?
    var savedOffset: Int64?
    var savedHeight: Int32?

    override func beginFlash(_ identifier: String!) {
        flashes.append(identifier)
    }
    override func scrollLineNumberRange(intoView range: VT100GridRange) {
        scrolledIntoView = range.location
    }
    override func scrollLineNumberRange(toTop range: VT100GridRange) {
        scrolledToTop = range.location
    }
    override func highlightMark(onLine line: Int32, hasErrorCode: Bool) {
        lastHighlight = (line, hasErrorCode)
    }
    override func scroll(toAbsoluteOffset offset: Int64, height: Int32) {
        savedOffset = offset
        savedHeight = height
    }
}

final class PTYSessionMarkNavigationTests: XCTestCase {
    func testTraversalDistinguishesCommandsAndNotesAndFlashesOnlyOnWrap() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let view = try XCTUnwrap(MarkNavigationTextView(frame: .zero))
        session.textview = view
        session.screen.delegate = session
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            session.screen.destructivelySetScreenWidth(20, height: 8, mutableState: state)
            let tree = state.mutableIntervalTree()
            let command = VT100ScreenMark()
            command.firstLineOfCommand = "build"
            command.code = 1
            tree.add(command, with: Interval(location: 21, length: 1))
            tree.add(PTYAnnotation(), with: Interval(location: 42, length: 1))
            tree.add(VT100ScreenMark(), with: Interval(location: 63, length: 1))
        })
        session.sync()
        XCTAssertTrue(session.hasSavedScrollPosition)

        session.nextMark()
        XCTAssertEqual(view.scrolledToTop, 1)
        XCTAssertEqual(view.lastHighlight?.hasErrorCode, true)
        session.nextMark()
        XCTAssertEqual(view.scrolledIntoView, 3)
        XCTAssertEqual(view.lastHighlight?.hasErrorCode, false)
        XCTAssertTrue(view.flashes.isEmpty)

        session.nextMark()
        XCTAssertEqual(session.currentMarkOrNotePosition?.location, 21)
        session.previousMark()
        XCTAssertEqual(session.currentMarkOrNotePosition?.location, 63)
        XCTAssertEqual(view.flashes, [kiTermIndicatorWrapToTop, kiTermIndicatorWrapToBottom])

        session.previousAnnotation()
        XCTAssertEqual(view.scrolledIntoView, 2)
        XCTAssertEqual(session.currentMarkOrNotePosition?.location, 42)
        XCTAssertEqual(view.flashes.count, 2)
        session.nextAnnotation()
        XCTAssertEqual(view.flashes.last, kiTermIndicatorWrapToTop)
        XCTAssertEqual(view.flashes.count, 3)

        session.jumpToSavedScrollPosition()
        XCTAssertEqual(session.currentMarkOrNotePosition?.location, 63)
        XCTAssertEqual(view.savedOffset, 3 + session.screen.totalScrollbackOverflow())
        XCTAssertEqual(view.savedHeight, 8)
    }

    func testEmptyScreenHasNoNavigationDestination() throws {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let view = try XCTUnwrap(MarkNavigationTextView(frame: .zero))
        session.textview = view
        XCTAssertFalse(session.hasSavedScrollPosition)
        session.previousMark()
        session.nextAnnotation()
        session.scroll(toMark: VT100ScreenMark())
        XCTAssertNil(session.currentMarkOrNotePosition)
        XCTAssertTrue(view.flashes.isEmpty)
        XCTAssertNil(view.scrolledIntoView)
    }
}
