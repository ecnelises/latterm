import XCTest
@testable import iTerm2SharedARC

final class ScrollbackHistoryTests: XCTestCase {
    private func history(_ lines: [String]) -> LineBuffer {
        let buffer = LineBuffer()
        for (i, text) in lines.enumerated() {
            if i > 0 { buffer.forceSeal() }
            buffer.append(screenCharArrayWithDefaultStyle(text, eol: EOL_HARD), width: 80)
        }
        return buffer
    }

    private func archive(_ buffer: LineBuffer, maxLines: Int = 1000) -> [AnyHashable: Any] {
        let adapter = iTermMutableDictionaryEncoderAdapter.encoder()
        buffer.encode(adapter, maxLines: maxLines)
        return adapter.mutableDictionary as? [AnyHashable: Any] ?? [:]
    }

    private func restore(_ dictionary: [AnyHashable: Any]) throws -> LineBuffer {
        try XCTUnwrap(LineBuffer(dictionary: dictionary, maintainBidiInfo: true))
    }

    private func texts(_ buffer: LineBuffer) -> [String] {
        buffer.allScreenCharArrays.map(\.stringValue)
    }

    func testWrapperAndLegacyBlocksRetainSearchOrigins() throws {
        let buffer = history(["first", "second"])
        var state = archive(buffer)
        let wrappers = try XCTUnwrap(state["Blocks"] as? [[String: Any]])
        XCTAssertEqual(wrappers.count, 2)
        let origin = Int64(Int32.max) + 716
        state["Dropped Chars"] = origin
        let restored = try restore(state)
        XCTAssertEqual(texts(restored), ["first", "second"])
        XCTAssertEqual(restored.firstPosition().absolutePosition, origin)
        XCTAssertEqual(restored.lastPosition().absolutePosition, origin + 11)
        XCTAssertTrue(restored.maintainBidiInfo)

        state["Blocks"] = try wrappers.map { try XCTUnwrap($0["Block Wrapper"] as? [String: Any]) }
        let legacy = try restore(state)
        XCTAssertEqual(texts(legacy), ["first", "second"])
        XCTAssertEqual(legacy.numberOfDroppedChars, origin)
    }

    func testForwardSearchResumesAtFirstLiveCellAfterWholeBlocksScrollOff() {
        let buffer = history(["start here", "also gone", "needle"])
        let search = FindContext()
        let start = buffer.firstPosition()
        start.absolutePosition += 6
        buffer.prepareToSearch(for: "needle", startingAt: start, options: [],
                               mode: .caseSensitiveSubstring, with: search)
        buffer.setMaxLines(1)
        XCTAssertEqual(buffer.dropExcessLines(withWidth: 80), 2)
        buffer.findSubstring(search, stopAt: buffer.lastPosition())
        XCTAssertEqual(search.status, .Matched)
        XCTAssertEqual(search.results.count, 1)
        XCTAssertEqual(search.lastAbsPositionsSearched, NSRange(location: 19, length: 6))
    }

    func testBackwardSearchStopsWhenItsPositionScrollsOff() {
        let buffer = history(["gone", "needle"])
        let search = FindContext()
        buffer.prepareToSearch(for: "needle", startingAt: buffer.firstPosition(), options: .optBackwards,
                               mode: .caseSensitiveSubstring, with: search)
        buffer.setMaxLines(1)
        XCTAssertEqual(buffer.dropExcessLines(withWidth: 80), 1)
        buffer.findSubstring(search, stopAt: buffer.firstPosition())
        XCTAssertEqual(search.status, .NotFound)
        XCTAssertTrue(search.results.isEmpty)
    }

    func testMultiLineContinuationTracksItsOriginAcrossDroppedBlocks() {
        for keepStart in [false, true] {
            let buffer = history(["unrelated", "left", "right"])
            let search = FindContext()
            buffer.prepareToSearch(for: "left\nright", startingAt: buffer.firstPosition(),
                                   options: .optMultiLine, mode: .caseSensitiveSubstring, with: search)
            for _ in 0..<2 {
                buffer.findSubstring(search, stopAt: buffer.lastPosition())
                XCTAssertEqual(search.status, .Searching)
            }
            buffer.setMaxLines(keepStart ? 2 : 1)
            XCTAssertEqual(buffer.dropExcessLines(withWidth: 80), keepStart ? 1 : 2)
            buffer.findSubstring(search, stopAt: buffer.lastPosition())
            if keepStart {
                XCTAssertEqual(search.status, .Matched)
                XCTAssertEqual(search.results, [ResultRange(position: 0, length: 9)])
            } else {
                XCTAssertTrue(search.results.isEmpty)
            }
        }
    }

    func testRestartCannotReusePartialMatchOrPreviousResults() {
        let buffer = history(["first", "second", "third"])
        let search = FindContext()
        buffer.prepareToSearch(for: "first\nsecond", startingAt: buffer.firstPosition(),
                               options: .optMultiLine, mode: .caseSensitiveSubstring, with: search)
        buffer.findSubstring(search, stopAt: buffer.lastPosition())
        let refined = search.refining("unmatched\nsecond")
        buffer.findSubstring(refined, stopAt: buffer.lastPosition())
        XCTAssertTrue(refined.results.isEmpty)
        buffer.findSubstring(search, stopAt: buffer.lastPosition())
        XCTAssertEqual(search.results, [ResultRange(position: 0, length: 11)])
        buffer.findSubstring(search, stopAt: buffer.lastPosition())
        XCTAssertTrue(search.results.isEmpty)
        XCTAssertEqual(search.status, .Searching)
        buffer.prepareToSearch(for: "third", startingAt: buffer.lastPosition(),
                               options: .optBackwards, mode: .caseSensitiveSubstring, with: search)
        buffer.findSubstring(search, stopAt: buffer.firstPosition())
        XCTAssertEqual(search.takeResults(), [ResultRange(position: 11, length: 5)])
        XCTAssertTrue(search.results.isEmpty)
    }

    func testSearchPositionsStayStableWhenPartOfTheFirstBlockRollsOff() throws {
        let buffer = LineBuffer()
        buffer.append(screenCharArrayWithDefaultStyle("abc", eol: EOL_HARD), width: 80)
        buffer.append(screenCharArrayWithDefaultStyle("left", eol: EOL_HARD), width: 80)
        buffer.forceSeal()
        buffer.append(screenCharArrayWithDefaultStyle("right", eol: EOL_HARD), width: 80)
        let end = buffer.lastPosition().absolutePosition
        let search = FindContext()
        buffer.prepareToSearch(for: "left\nright", startingAt: buffer.firstPosition(),
                               options: .optMultiLine, mode: .caseSensitiveSubstring, with: search)
        buffer.findSubstring(search, stopAt: buffer.lastPosition())
        buffer.setMaxLines(2)
        XCTAssertEqual(buffer.dropExcessLines(withWidth: 80), 1)
        XCTAssertEqual(buffer.firstPosition().absolutePosition, 3)
        XCTAssertEqual(buffer.lastPosition().absolutePosition, end)
        buffer.findSubstring(search, stopAt: buffer.lastPosition())
        let match = try XCTUnwrap(search.results.first)
        XCTAssertEqual(buffer.positionForStart(of: match).absolutePosition, 3)
        let xy = try XCTUnwrap(buffer.convertPositions([match], withWidth: 80)?.first)
        XCTAssertEqual(xy.xStart, 0)
        XCTAssertEqual(xy.yStart, 0)
        XCTAssertEqual(xy.xEnd, 4)
        XCTAssertEqual(xy.yEnd, 1)
    }

    func testRepeatedTrimsPreserveAllLiveCoordinatesAndAbsoluteOrigins() throws {
        let width: Int32 = 4
        let segments = ["abcdefgh", "i", "jklmn", "opqrst", "uvwxy", "z"]
        for split in [false, true] {
            let buffer = LineBuffer()
            for (i, text) in segments.enumerated() {
                if split && i > 0 && i % 2 == 0 { buffer.forceSeal() }
                buffer.append(screenCharArrayWithDefaultStyle(text, eol: EOL_HARD), width: width)
            }
            let lengths = [4, 4, 1, 4, 1, 4, 2, 4, 1, 1]
            let frozen = buffer.copy()
            var origin: Int64 = 0
            for start in lengths.indices {
                let count = Int32(lengths.count - start)
                buffer.setMaxLines(count)
                XCTAssertEqual(buffer.dropExcessLines(withWidth: width), start == 0 ? 0 : 1)
                XCTAssertEqual(buffer.numLines(withWidth: width), count)
                XCTAssertEqual(buffer.firstPosition().absolutePosition, origin)
                XCTAssertEqual(buffer.lastPosition().absolutePosition, 26)
                var absolute = origin
                for (y, length) in lengths[start...].enumerated() {
                    for x in 0..<length {
                        let coord = VT100GridCoord(x: Int32(x), y: Int32(y))
                        let position = try XCTUnwrap(buffer.position(forCoordinate: coord, width: width, offset: 0))
                        var valid = ObjCBool(false)
                        let found = buffer.coordinate(for: position, width: width, extendsRight: false, ok: &valid)
                        guard valid.boolValue && position.absolutePosition == absolute && found == coord else {
                            XCTFail("Split \(split), drop \(start), \(coord) expected \(absolute), got \(position) at \(found)")
                            return
                        }
                        absolute += 1
                    }
                }
                XCTAssertEqual(absolute, 26)
                origin += Int64(lengths[start])
            }
            XCTAssertEqual(texts(frozen), segments)
        }
    }

    func testExpandedMatchesAtEqualBlockOffsetsBelongToDifferentRows() throws {
        let buffer = history(["abc", "def", "ghi"])
        let hits = [1, 2, 4, 7].map { ResultRange(position: $0, length: 1) }
        let expanded = NSMutableArray()
        let positions = try XCTUnwrap(buffer.convertPositions(hits, expandedResultRanges: expanded, withWidth: 80))
        XCTAssertEqual(positions.map(\.yStart), [0, 1, 2])
        XCTAssertEqual(expanded as? [ResultRange], [0, 3, 6].map { ResultRange(position: $0, length: 3) })
    }

    private func multiline(_ query: String, in lines: [String], backwards: Bool,
                           multiple: Bool = true, regex: Bool = false,
                           partial: Bool = false) -> ([ResultRange], Bool) {
        let buffer = history(partial ? Array(lines.dropLast()) : lines)
        if partial, let last = lines.last {
            buffer.forceSeal()
            buffer.append(screenCharArrayWithDefaultStyle(last, eol: EOL_SOFT), width: 80)
        }
        let search = FindContext()
        var options: FindOptions = .optMultiLine
        if backwards { options.insert(.optBackwards) }
        if multiple { options.insert(.multipleResults) }
        buffer.prepareToSearch(for: query, startingAt: backwards ? buffer.lastPosition() : buffer.firstPosition(),
                               options: options, mode: regex ? .caseSensitiveRegex : .caseSensitiveSubstring,
                               with: search)
        var hits = [ResultRange]()
        var includesPartial = false
        for _ in 0...lines.count {
            buffer.findSubstring(search, stopAt: backwards ? buffer.firstPosition() : buffer.lastPosition())
            hits += search.results
            includesPartial = includesPartial || search.includesPartialLastLine
            if search.status == .NotFound || (!multiple && !hits.isEmpty) { break }
        }
        return (hits, includesPartial)
    }

    func testOverlappingMatchesAcrossBlocksSurviveEachOther() {
        let hits = [ResultRange(position: 0, length: 2), ResultRange(position: 1, length: 2)]
        for backwards in [false, true] {
            let repeated = multiline("a\na", in: ["a", "a", "a"], backwards: backwards)
            XCTAssertEqual(repeated.0, backwards ? hits.reversed() : hits)
            let forward = multiline("a\na\nb", in: ["a", "a", "a", "b"], backwards: backwards)
            XCTAssertEqual(forward.0, [ResultRange(position: 1, length: 3)])
            let reverse = multiline("b\na\na", in: ["b", "a", "a", "a"], backwards: backwards)
            XCTAssertEqual(reverse.0, [ResultRange(position: 0, length: 3)])
        }
    }

    func testMultilineEdgesAreAnchoredBeforeSingleResultLimit() {
        for backwards in [false, true] {
            for regex in [false, true] {
                let (hits, partial) = multiline("aa\nbb", in: ["aaa", "bbb"], backwards: backwards,
                                                multiple: false, regex: regex, partial: true)
                XCTAssertEqual(hits, [ResultRange(position: 1, length: 4)])
                XCTAssertTrue(partial)
                let (_, incomplete) = multiline("aaa\nother", in: ["aaa", "bbb"], backwards: backwards,
                                                 multiple: false, regex: regex, partial: true)
                XCTAssertFalse(incomplete)
            }
        }
    }

    func testMultiLineSearchSpansWideAndEmptyRows() {
        for backwards in [false, true] {
            for regex in [false, true] {
                let wide = multiline("界\n\nb", in: ["x界", "", "b!"], backwards: backwards, regex: regex)
                XCTAssertEqual(wide.0, [ResultRange(position: 1, length: 3)])
                let middle = multiline("界\n\nb", in: ["x界", "x", "b!"], backwards: backwards, regex: regex)
                XCTAssertTrue(middle.0.isEmpty)
                let before = multiline("\nb", in: ["aa", "bc"], backwards: backwards, regex: regex)
                XCTAssertEqual(before.0, [ResultRange(position: 2, length: 1)])
                let after = multiline("a\n", in: ["aa", "bc"], backwards: backwards, regex: regex)
                XCTAssertEqual(after.0, [ResultRange(position: 1, length: 1)])
            }
        }
    }

    func testTruncationAccountsForEveryOmittedBlockAndCell() throws {
        let buffer = history(["abc", "defg", "h", "ij"])
        buffer.forceSeal()
        buffer.setCursor(2)
        buffer.append(screenCharArrayWithDefaultStyle("klm", eol: EOL_HARD), width: 80)
        let limited = archive(buffer, maxLines: 2)
        XCTAssertEqual(limited["Truncated"] as? Bool, true)
        let restored = try restore(limited)
        XCTAssertEqual(texts(restored), ["ij", "klm"])
        XCTAssertEqual(restored.numberOfDroppedBlocks(), 3)
        XCTAssertEqual(restored.firstPosition().absolutePosition, 8)
        XCTAssertEqual(restored.lastPosition().absolutePosition, buffer.lastPosition().absolutePosition)
        var x: Int32 = 0
        XCTAssertTrue(restored.getCursorInLastLine(withWidth: 80, atX: &x))
        XCTAssertEqual(x, 2)
        XCTAssertEqual(archive(buffer, maxLines: 5)["Truncated"] as? Bool, false)
        XCTAssertEqual(texts(buffer), ["abc", "defg", "h", "ij", "klm"])
        let suffix = try XCTUnwrap(buffer.copy(withMinimumLines: 2, atWidth: 80))
        XCTAssertEqual(texts(suffix), ["ij", "klm"])
        XCTAssertTrue(suffix.getCursorInLastLine(withWidth: 80, atX: &x))
        XCTAssertEqual(x, 2)
    }

    func testArchivePreservesHistoryBeyondTheAutomaticRestoreLimit() throws {
        let limit = Int(iTermAdvancedSettingsModel.maxHistoryLinesToRestore())
        try XCTSkipUnless((1...100_000).contains(limit), "Use the standard bounded restoration setting")
        let screen = VT100Screen()
        let session = FakeSession()
        session.screen = screen
        screen.delegate = session
        let encoder = iTermMutableDictionaryEncoderAdapter.encoder()
        let total = limit + 1
        screen.performBlock(joinedThreads: { _, state, _ in
            screen.destructivelySetScreenWidth(80, height: 5, mutableState: state)
            let buffer = state.linebuffer
            buffer.append(screenCharArrayWithDefaultStyle("first", eol: EOL_HARD), width: 80)
            buffer.forceSeal()
            let row = screenCharArrayWithDefaultStyle("z", eol: EOL_HARD)
            for _ in 0..<limit { buffer.append(row, width: 80) }
            var offset: Int64 = 1
            let dropped = state.numberOfLinesDroppedWhenEncodingContents(includingGrid: false, encoder: encoder,
                                                                          intervalOffset: &offset, unlimited: true)
            XCTAssertEqual(dropped, 0)
            XCTAssertEqual(offset, 0)
        })
        let state = try XCTUnwrap(encoder.mutableDictionary as? [AnyHashable: Any])
        XCTAssertEqual(state["Truncated"] as? Bool, false)
        let restored = try restore(state)
        XCTAssertEqual(restored.numLines(withWidth: 80), Int32(total))
        XCTAssertEqual(restored.testOnlyBlock(at: 0).screenCharArray(forRawLine: 0).stringValue, "first")
    }

    func testBoundedSnapshotForksOnlyRetainedBlocksAndHonorsBothWrapWidths() {
        let row = String(repeating: "x", count: 120)
        for width: Int32 in [40, 160] {
            let source = history(["older", "newer", row, row])
            _ = source.numLines(withWidth: width)
            let end = source.lastPosition().absolutePosition
            let prefix = source.testOnlyBlock(at: 0)
            XCTAssertFalse(prefix.hasBeenCopied)
            let snapshot = source.copy(withMinimumLines: 4, atWidth: width, limitAt80Columns: 4)
            XCTAssertFalse(prefix.hasBeenCopied)
            XCTAssertTrue(source.testOnlyBlock(at: 2).hasBeenCopied)
            XCTAssertEqual(texts(snapshot), [row, row])
            XCTAssertEqual(snapshot.firstPosition().absolutePosition, 10)
            XCTAssertEqual(snapshot.lastPosition().absolutePosition, end)
            XCTAssertEqual(snapshot.numLines(withWidth: width), width == 40 ? 6 : 2)
            snapshot.append(screenCharArrayWithDefaultStyle("last", eol: EOL_HARD), width: width)
            XCTAssertEqual(texts(source), ["older", "newer", row, row])
            XCTAssertEqual(texts(snapshot), [row, row, "last"])
        }
    }

    private func checkFreshBuffer(_ state: [AnyHashable: Any], file: StaticString = #filePath,
                                  line: UInt = #line) throws {
        let buffer = try restore(state)
        XCTAssertTrue(texts(buffer).isEmpty, file: file, line: line)
        XCTAssertTrue(buffer.maintainBidiInfo, file: file, line: line)
        XCTAssertEqual(buffer.numberOfDroppedBlocks(), 0, file: file, line: line)
        XCTAssertEqual(buffer.numberOfDroppedChars, 0, file: file, line: line)
        XCTAssertEqual(buffer.maxLines(), -1, file: file, line: line)
        buffer.setCursor(1)
        buffer.append(screenCharArrayWithDefaultStyle("ok", eol: EOL_HARD), width: 80)
        XCTAssertEqual(texts(buffer), ["ok"], file: file, line: line)
        var x: Int32 = 0
        XCTAssertTrue(buffer.getCursorInLastLine(withWidth: 80, atX: &x), file: file, line: line)
        XCTAssertEqual(x, 1, file: file, line: line)
    }

    func testMalformedBlockCannotLeaveHalfRestoredHistoryOrDisableBidi() throws {
        let original = archive(history(["good", "bad", "later"]))
        for position in 0..<3 {
            var wrappers = try XCTUnwrap(original["Blocks"] as? [[String: Any]])
            wrappers[position]["Block Wrapper"] = ["Cumulative Line Lengths": [-1]]
            var state = original
            state["Blocks"] = wrappers
            try checkFreshBuffer(state)
        }
    }

    func testInvalidHistoryFieldsAreRejectedBeforeAccess() throws {
        let original = archive(history(["first", "next"]))
        let invalid: [(String, Any)] = [
            ("Version", 2), ("Version", NSNull()), ("Blocks", "invalid"),
            ("Block Size", 0), ("Block Size", Int64(Int32.max) + 1),
            ("Cursor X", -1), ("Cursor X", 2.5), ("Cursor Rawline", "abc"),
            ("Max Lines", -2), ("Num Dropped Blocks", -1), ("Num Dropped Blocks", Int64.max),
            ("Dropped Chars", Int64.max), ("Dropped Chars", -1),
            ("May Have Double Width Character", 100), ("Truncated", "false"),
            ("Blocks", [NSNull()]), ("Blocks", [["Block Wrapper": NSNull()]])
        ]
        for (key, value) in invalid {
            var state = original
            state[key] = value
            try checkFreshBuffer(state)
        }
        let wrappers = try XCTUnwrap(original["Blocks"] as? [[String: Any]])
        var duplicate = original
        duplicate["Blocks"] = [wrappers[0], wrappers[0]]
        try checkFreshBuffer(duplicate)
    }

    func testEmptyAndLegacyHistoryCanBeAppendedAfterRestore() throws {
        var state = archive(history([]))
        state["Blocks"] = []
        state["Cursor Rawline"] = -1
        state["Dropped Chars"] = 37
        state["Num Dropped Blocks"] = 3
        let restored = try restore(state)
        XCTAssertEqual(restored.numberOfDroppedChars, 37)
        XCTAssertEqual(restored.numberOfDroppedBlocks(), 3)
        var column: Int32 = 0
        XCTAssertFalse(restored.getCursorInLastLine(withWidth: 80, atX: &column))
        restored.append(screenCharArrayWithDefaultStyle("next", eol: EOL_HARD), width: 80)
        XCTAssertEqual(texts(restored), ["next"])
        XCTAssertEqual(restored.lastPosition().absolutePosition, 41)

        var old = archive(history(["abc"]))
        let wrapper = try XCTUnwrap((old["Blocks"] as? [[String: Any]])?.first)
        var fields = try XCTUnwrap(wrapper["Block Wrapper"] as? [String: Any])
        fields["Generation"] = nil
        let fallback = 171
        old["Blocks"] = [["Block Wrapper": fields, "Block Wrapper_Generation": fallback]]
        old["Truncated"] = nil
        old["Dropped Chars"] = nil
        old["Num Dropped Blocks"] = nil
        let legacy = try XCTUnwrap(LineBuffer(dictionary: old, maintainBidiInfo: false))
        XCTAssertEqual(legacy.testOnlyBlock(at: 0).generation, fallback)
        XCTAssertEqual(texts(legacy), ["abc"])
    }

    func testPartialRowRequiresLiveContentAndIdentifiersMustBeUnambiguous() throws {
        let empty = archive(history([]))
        let wrapper = try XCTUnwrap((empty["Blocks"] as? [[String: Any]])?.first)
        let block = try XCTUnwrap(wrapper["Block Wrapper"] as? [String: Any])
        for (key, value) in [("Is Partial", true as Any), ("GUID", ""), ("GUID", "a\tb")] {
            var broken = block
            broken[key] = value
            var state = empty
            state["Blocks"] = [broken]
            try checkFreshBuffer(state)
        }
    }

    func testRawRangeCountsOnlyRetainedRowsOfTheFirstBlock() {
        let buffer = LineBuffer()
        for text in ["gone", "abcd", "ef"] {
            buffer.append(screenCharArrayWithDefaultStyle(text, eol: EOL_HARD), width: 4)
        }
        buffer.forceSeal()
        buffer.append(screenCharArrayWithDefaultStyle("tail", eol: EOL_HARD), width: 4)
        buffer.setMaxLines(3)
        XCTAssertEqual(buffer.dropExcessLines(withWidth: 4), 1)
        XCTAssertEqual(buffer.testOnlyBlock(at: 0).firstEntry, 1)
        XCTAssertEqual(buffer.numberOfUnwrappedLines(in: .init(location: 0, length: 3), width: 4), 3)
        XCTAssertEqual(buffer.numberOfUnwrappedLines(in: .init(location: 1, length: 2), width: 4), 2)
        XCTAssertEqual(buffer.numberOfUnwrappedLines(in: .init(location: 0, length: 4), width: 2), 3)
        XCTAssertEqual(texts(buffer), ["abcd", "ef", "tail"])
    }

    func testWrappedRangesEnumerateEmptyRowsAcrossBlocksAndHonorStop() {
        let buffer = history(["abcdef", "", "gh", "ijklmn"])
        var seen = [Int32]()
        var values = [String]()
        let complete = buffer.enumerateLines(in: NSRange(location: 1, length: 5), width: 3) { n, row, _, stop in
            seen.append(n)
            values.append(row.stringValue)
            if seen.count == 4 { stop.pointee = true }
        }
        XCTAssertFalse(complete)
        XCTAssertEqual(seen, [1, 2, 3, 4])
        XCTAssertEqual(values, ["def", "", "gh", "ijk"])
    }

    func testAbsoluteBlockNumbersSurviveLongRunningSessions() throws {
        var state = archive(history(["first", "needle"]))
        let origin = Int64(Int32.max) + 9
        state["Num Dropped Blocks"] = origin
        state["Dropped Chars"] = origin * 80
        let restored = try restore(state)
        XCTAssertEqual(restored.nextBlockNumber, origin + 2)
        XCTAssertEqual(restored.testOnlyBlock(at: 0).absoluteBlockNumber, origin)
        let search = FindContext()
        restored.prepareToSearch(for: "needle", startingAt: restored.firstPosition(), options: [],
                                 mode: .caseSensitiveSubstring, with: search)
        XCTAssertEqual(search.absBlockNum, origin)
        restored.findSubstring(search, stopAt: restored.lastPosition())
        XCTAssertEqual(search.absBlockNum, origin + 1)
        restored.findSubstring(search, stopAt: restored.lastPosition())
        XCTAssertEqual(search.status, .Matched)
        XCTAssertEqual(search.lastAbsPositionsSearched, NSRange(location: Int(origin * 80) + 5, length: 6))
    }
}
