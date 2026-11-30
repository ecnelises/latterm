import XCTest
@testable import iTerm2SharedARC

final class PTYSessionBookmarkTests: XCTestCase {
    private func makeSession() throws -> PTYSession {
        let session = try XCTUnwrap(PTYSession(synthetic: false))
        let screen = session.screen
        screen.delegate = session
        screen.performBlock(joinedThreads: { _, state, _ in
            state.terminalEnabled = true
            state.terminal?.termType = "xterm"
            screen.destructivelySetScreenWidth(40, height: 4, mutableState: state)
            state.appendString(atCursor: "bookmark this line")
        })
        return session
    }

    func testSaveScrollPositionAddsOneMark() throws {
        let session = try makeSession()
        session.screenSaveScrollPosition()
        session.sync()
        let marks = try XCTUnwrap(session.screen.lastMarks())
        XCTAssertEqual(marks.count, 1)
        let interval = try XCTUnwrap(marks.first?.entry?.interval)
        let position = try XCTUnwrap(session.currentMarkOrNotePosition)
        XCTAssertEqual(position.location, interval.location)
        XCTAssertEqual(position.length, interval.length)
    }

    func testNamedBookmarkCanBeRenamedAndRemoved() throws {
        let session = try makeSession()
        session.saveScrollPosition(withName: "before")
        session.sync()
        let mark = try XCTUnwrap(session.screen.namedMarks().first)
        XCTAssertEqual(mark.name, "before")

        session.renameMark(mark, to: "after")
        session.sync()
        XCTAssertEqual(session.screen.namedMarks().map(\.name), ["after"])
        session.renameMark(mark, to: nil)
        session.sync()
        XCTAssertTrue(session.screen.namedMarks().isEmpty)
        XCTAssertTrue(session.screen.lastMarks()?.isEmpty ?? true)

        // A menu can still hold a mark after it has left the scrollback.
        session.renameMark(mark, to: "stale")
        session.sync()
        XCTAssertTrue(session.screen.namedMarks().isEmpty)
    }

    func testMultilineBookmarksOnlyRemoveTheirOwnAnnotations() throws {
        let session = try makeSession()
        let screen = session.screen
        let firstLineText = "user note at start"
        let sameTextAsLabel = PTYAnnotation.bookmarkText(for: "same")
        var userNotes = [String: String]()
        screen.performBlock(joinedThreads: { _, state, _ in
            state.appendCarriageReturnLineFeed()
            state.appendString(atCursor: "second line")
            for (line, text) in [firstLineText, sameTextAsLabel].enumerated() {
                let range = VT100GridAbsCoordRangeMake(0, Int64(line), 8, Int64(line))
                if let note = state.addNote(withText: text, inAbsoluteRange: range) {
                    userNotes[note.uniqueID] = text
                }
            }
        })
        XCTAssertEqual(userNotes.count, 2)

        func notes() throws -> [String: String] {
            session.sync()
            let all = try XCTUnwrap(screen.annotations(in: VT100GridCoordRangeMake(0, 0, 40, 2)))
            var result = [String: String]()
            for note in all {
                XCTAssertNil(result.updateValue(note.stringValue, forKey: note.uniqueID))
            }
            return result
        }

        session.saveScrollPosition(withName: "same")
        let withFirstBookmark = try notes()
        let firstID = try XCTUnwrap(Set(withFirstBookmark.keys).subtracting(userNotes.keys).first)
        let first = try XCTUnwrap(screen.namedMarks().first)
        let interval = try XCTUnwrap(first.entry?.interval)
        let markRange = screen.absCoordRange(for: interval)
        XCTAssertEqual(markRange.start.y, 0)
        XCTAssertEqual(markRange.end.y, 1)
        session.saveScrollPosition(withName: "same")
        let withBothBookmarks = try notes()
        let secondID = try XCTUnwrap(Set(withBothBookmarks.keys).subtracting(withFirstBookmark.keys).first)
        let second = try XCTUnwrap(screen.namedMarks().first { $0.guid != first.guid })

        let labels = try XCTUnwrap(screen.annotations(in: VT100GridCoordRangeMake(0, 1, 40, 1)))
        let label = try XCTUnwrap(labels.first { $0.uniqueID == firstID })
        let restored = try XCTUnwrap(PTYAnnotation(dictionary: label.dictionaryValue()))
        XCTAssertEqual(restored.uniqueID, firstID)
        XCTAssertEqual(restored.doppelganger().uniqueID, firstID)

        session.renameMark(first, to: "renamed")
        var expected = userNotes
        expected[firstID] = PTYAnnotation.bookmarkText(for: "renamed")
        expected[secondID] = sameTextAsLabel
        XCTAssertEqual(try notes(), expected)
        session.renameMark(second, to: nil)
        expected[secondID] = nil
        XCTAssertEqual(try notes(), expected)
        session.renameMark(first, to: nil)
        XCTAssertEqual(try notes(), userNotes)
    }
}
