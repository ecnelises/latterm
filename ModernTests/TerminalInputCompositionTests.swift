import XCTest
@testable import iTerm2SharedARC

final class TerminalInputCompositionTests: XCTestCase {
    private func composition(_ text: String, cursor: Int) -> TerminalInputComposition {
        TerminalInputComposition(text: NSAttributedString(string: text), selectedRange: NSRange(location: cursor, length: 0))
    }

    private func layout(_ composition: TerminalInputComposition, column: Int32 = 0,
                        width: Int32 = 4) throws -> TerminalCompositionLayout {
        try XCTUnwrap(composition.layout(atColumn: column, width: width, ambiguousIsDouble: false,
                                         normalization: .none, unicodeVersion: 9, softAlternateScreen: false))
    }

    func testWideCharacterMovesTogetherAcrossTheRightEdge() throws {
        let marked = composition("a中b", cursor: 1)
        let layout = try layout(marked, column: 2)
        XCTAssertEqual(layout.rows.map(\.cells), [NSRange(location: 0, length: 1), NSRange(location: 1, length: 3)])
        XCTAssertEqual(layout.rows.map { $0.origin.x }, [2, 0])
        XCTAssertEqual(layout.occupiedRows, 2)
        XCTAssertEqual(layout.cursor.x, 0)
        XCTAssertEqual(layout.cursor.y, 1)
    }

    func testEndOfLineCaretStaysAtRightEdgeUntilMoreTextArrives() throws {
        let marked = composition("ab", cursor: 2)
        let layout = try layout(marked, column: 2)
        XCTAssertEqual(layout.cursor.x, 4)
        XCTAssertEqual(layout.cursor.y, 0)
        XCTAssertEqual(layout.end.x, 0)
        XCTAssertEqual(layout.end.y, 1)
        XCTAssertEqual(layout.occupiedRows, 1)
    }

    func testPendingWrapMovesTheFirstCharacterAndConvertsTheUTF16Selection() throws {
        let layout = try layout(composition("e\u{301}x", cursor: 2), column: 4)
        XCTAssertEqual(layout.rows.first?.origin.x, 0)
        XCTAssertEqual(layout.rows.first?.origin.y, 1)
        XCTAssertEqual(layout.cursor.x, 1)
        XCTAssertEqual(layout.cursor.y, 1)
    }

    func testResizeRewrapsWhileUnchangedFramesReuseTheLayout() throws {
        let marked = composition("中x", cursor: 1)
        XCTAssertNil(marked.layout(atColumn: 0, width: 0, ambiguousIsDouble: false,
                                   normalization: .none, unicodeVersion: 9, softAlternateScreen: false))
        let first = try layout(marked)
        XCTAssertTrue(try layout(marked) === first)
        let narrow = try layout(marked, width: 1)
        XCTAssertEqual(narrow.occupiedRows, 3)
        XCTAssertEqual(narrow.rows.map(\.cells.length), [1, 1, 1])
        XCTAssertEqual(narrow.cursor.y, 2)
    }
}
