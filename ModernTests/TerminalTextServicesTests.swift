import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class TerminalTextServicesTests: XCTestCase {
    func testUTF8LimitPreservesWholeCharactersAndUnboundedSentinels() {
        for cluster in ["界", "e\u{301}", "👩🏽‍💻", "🇨🇳", "\r\n"] {
            let input = "a" + cluster + "b"
            let end = 1 + cluster.utf8.count
            for limit in 1..<end {
                XCTAssertEqual(PTYTextView.serviceText(input, maxBytes: limit), "a")
            }
            XCTAssertEqual(PTYTextView.serviceText(input, maxBytes: end), "a" + cluster)
            for limit in [-1, 0, end + 1, Int.max] {
                XCTAssertEqual(PTYTextView.serviceText(input, maxBytes: limit), input)
            }
        }
        XCTAssertEqual(PTYTextView.serviceText("界", maxBytes: 2), "")
        XCTAssertEqual(PTYTextView.serviceText("ab\n", maxBytes: 2), "ab")
    }

    func testMenuValidationAndCappedExtractionUseTheLiveSelection() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        let selection = try XCTUnwrap(view.selection)
        selection.clear()
        XCTAssertNil(view.validRequestor(forSendType: .string, returnType: nil))
        XCTAssertTrue(view.validRequestor(forSendType: nil, returnType: .string) as? PTYTextView === view)
        XCTAssertNil(view.validRequestor(forSendType: nil, returnType: .png))
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.appendString(atCursor: "abcdefghijkl")
        })
        let range = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 8, 0), 0, 0)
        selection.add(iTermSubSelection(absRange: range, mode: .kiTermSelectionModeCharacter,
                                        width: session.screen.width()))
        let utf8 = NSPasteboard.PasteboardType(UTType.utf8PlainText.identifier)
        XCTAssertTrue(view.validRequestor(forSendType: utf8, returnType: .string) as? PTYTextView === view)
        XCTAssertNil(view.validRequestor(forSendType: .png, returnType: .string))
        XCTAssertEqual(view.selectionText(limit: 4), "abcd")
        XCTAssertEqual(view.selectionText(limit: 0), "abcdefgh")

        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        XCTAssertTrue(view.writeServiceSelection(to: board, maxBytes: 4))
        XCTAssertEqual(board.string(forType: .string), "abcd")
        let requestor: NSServicesMenuRequestor = view
        XCTAssertEqual(requestor.writeSelection?(to: board, types: [.string]), true)
        XCTAssertEqual(board.string(forType: .string), "abcdefgh")
        board.clearContents()
        XCTAssertEqual(requestor.readSelection?(from: board), false)
    }

    func testTooSmallBudgetDoesNotClearThePasteboard() throws {
        let fixture = TerminalWindowTestFixture()
        defer { fixture.close() }
        let session = try XCTUnwrap(fixture.terminal.currentSession())
        let view = try XCTUnwrap(session.textview)
        session.screen.performBlock(joinedThreads: { _, state, _ in
            state.appendString(atCursor: "界x")
        })
        let range = VT100GridAbsWindowedRangeMake(VT100GridAbsCoordRangeMake(0, 0, 3, 0), 0, 0)
        let selection = try XCTUnwrap(view.selection)
        selection.add(iTermSubSelection(absRange: range, mode: .kiTermSelectionModeCharacter,
                                        width: session.screen.width()))
        let board = NSPasteboard(name: .init(UUID().uuidString))
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.setString("original", forType: .string))
        XCTAssertFalse(view.writeServiceSelection(to: board, maxBytes: 2))
        XCTAssertEqual(board.string(forType: .string), "original")
        XCTAssertTrue(view.writeServiceSelection(to: board, maxBytes: 3))
        XCTAssertEqual(board.string(forType: .string), "界")
    }
}
