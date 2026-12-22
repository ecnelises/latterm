import XCTest
@testable import iTerm2SharedARC

final class ScrollbackSnapshotTests: XCTestCase {
    private func append(_ text: String, to block: LineBlock, partial: Bool = true) {
        var cells = text.utf16.map { code in
            var cell = screen_char_t()
            cell.code = code
            return cell
        }
        var end = screen_char_t()
        end.code = UInt16(partial ? EOL_SOFT : EOL_HARD)
        let length = Int32(cells.count)
        XCTAssertTrue(block.appendLine(&cells, length: length, partial: partial, width: 80,
                                       metadata: iTermImmutableMetadataDefault(), continuation: end))
    }

    private func source() -> LineBlock {
        let block = LineBlock(rawBufferSize: 2048, absoluteBlockNumber: 0)
        append("abc", to: block)
        return block
    }

    func testIndexesAcrossTwoWidthsAndAChangingTail() {
        let live = ScrollbackBlocks()
        live.resizing = true
        var rows = [Int]()
        for i in 0..<160 {
            let n = i % 13 + 1
            let block = live.addBlock(ofSize: 32, number: Int64(i), mayHaveDoubleWidthCharacter: false)
            append(String(repeating: "x", count: n), to: block, partial: false)
            rows.append(n)
        }
        func check(_ index: ScrollbackBlocks, _ expected: [Int], file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(index.liveCellCount, expected.reduce(0, +), file: file, line: line)
            XCTAssertEqual(index.numberOfRawLines, expected.count, file: file, line: line)
            for width: Int32 in [3, 7] {
                let wrap = Int(width)
                let total = expected.reduce(0) { $0 + ($1 + wrap - 1) / wrap }
                XCTAssertEqual(index.wrappedCount(width), Int32(total), file: file, line: line)
            }
            XCTAssertEqual(index.cachedWidths, [3, 7], file: file, line: line)
            if let last = expected.last {
                let hit = index.position(Int64(index.liveCellCount), width: 7)
                XCTAssertEqual(hit?.remainder, Int32(last), file: file, line: line)
                XCTAssertEqual(hit?.index, Int32(expected.count - 1), file: file, line: line)
            }
        }
        check(live, rows)
        let original = rows
        let copy = live.copy(startingAt: 0)
        for i in 0..<100 {
            live.removeFirstBlock()
            rows.removeFirst()
            live.removeLastBlock()
            rows.removeLast()
            let n = i % 15 + 1
            let block = live.addBlock(ofSize: 32, number: 159, mayHaveDoubleWidthCharacter: false)
            append(String(repeating: "y", count: n), to: block, partial: false)
            rows.append(n)
            check(live, rows)
        }
        check(copy, original)
        live.resizing = false
        XCTAssertEqual(live.cachedWidths, [7])
        _ = live.wrappedCount(6)
        XCTAssertEqual(live.cachedWidths, [6])
        check(copy, original)
    }

    func testLocalEditAfterParentDetachesCannotBorrowItsTail() {
        let parent = source()
        let snapshot = parent.cowCopy()
        append("def", to: parent)
        append("X", to: snapshot)
        XCTAssertFalse(snapshot.canIncrementalMergeFromProgenitor)
        XCTAssertEqual(snapshot.screenCharArray(forRawLine: 0).stringValue, "abcX")
        XCTAssertEqual(parent.screenCharArray(forRawLine: 0).stringValue, "abcdef")
    }

    func testNewForkAfterLineReplacementDoesNotMakeAnOlderSnapshotMergeable() {
        let parent = source()
        let old = parent.cowCopy()
        _ = parent.popLastLine(width: 80)
        append("new", to: parent)
        let current = parent.cowCopy()
        append(" tail", to: parent)
        XCTAssertFalse(old.canIncrementalMergeFromProgenitor)
        XCTAssertTrue(current.canIncrementalMergeFromProgenitor)
        current.incrementalMergeFromProgenitor()
        XCTAssertEqual(current.screenCharArray(forRawLine: 0).stringValue, "new tail")
        XCTAssertEqual(old.screenCharArray(forRawLine: 0).stringValue, "abc")
    }

    func testSnapshotKeepsTheCellsWithoutRetainingTheSourceBlock() {
        weak var released: LineBlock?
        let snapshot = autoreleasepool {
            let original = source()
            released = original
            return original.cowCopy()
        }
        XCTAssertNil(released)
        XCTAssertNil(snapshot.progenitor)
        XCTAssertFalse(snapshot.isSynchronizedWithProgenitor())
        XCTAssertFalse(snapshot.canIncrementalMergeFromProgenitor)
        append("d", to: snapshot)
        XCTAssertEqual(snapshot.screenCharArray(forRawLine: 0).stringValue, "abcd")
    }

    func testDroppingInStagesCountsOnlyNewlyDiscardedCells() {
        let block = LineBlock(rawBufferSize: 16, absoluteBlockNumber: 0)
        append("abcdefgh", to: block, partial: false)
        append("ij", to: block, partial: false)
        let copy = block.cowCopy()
        var count: Int32 = -1
        XCTAssertEqual(block.dropLines(0, withWidth: 4, chars: &count), 0)
        XCTAssertEqual(count, 0)
        XCTAssertEqual(block.dropLines(1, withWidth: 4, chars: nil), 1)
        XCTAssertEqual(block.dropLines(3, withWidth: 4, chars: &count), 2)
        XCTAssertEqual(count, 6)
        XCTAssertTrue(block.isEmpty())
        XCTAssertTrue(block.sharesStorage(with: copy))
        XCTAssertFalse(copy.isSynchronizedWithProgenitor())
        append("fresh", to: block)
        XCTAssertEqual(copy.screenCharArray(forRawLine: 0).stringValue, "abcdefgh")
        XCTAssertEqual(copy.screenCharArray(forRawLine: 1).stringValue, "ij")
    }

    func testWholeLineRemovalCanShareCellsUntilTheNextAppend() {
        let block = LineBlock(rawBufferSize: 16, absoluteBlockNumber: 0)
        append("first", to: block, partial: false)
        append("second", to: block, partial: false)
        let copy = block.cowCopy()
        _ = block.popLastLine(width: 80)
        XCTAssertTrue(block.sharesStorage(with: copy))
        XCTAssertFalse(copy.isSynchronizedWithProgenitor())
        append("other", to: block)
        XCTAssertFalse(block.sharesStorage(with: copy))
        XCTAssertEqual(copy.screenCharArray(forRawLine: 1).stringValue, "second")
        XCTAssertEqual(block.screenCharArray(forRawLine: 1).stringValue, "other")
    }

    func testGrowthAndDeepCopiesKeepExistingViewsStable() {
        let block = LineBlock(rawBufferSize: 3, absoluteBlockNumber: 5)
        append("abc", to: block)
        let frozen = block.cowCopy()
        let deep = block.copy(withAbsoluteBlockNumber: 8)
        XCTAssertFalse(deep.sharesStorage(with: block))
        XCTAssertTrue(block.sharesStorage(with: frozen))
        append(String(repeating: "x", count: 4096), to: block)
        XCTAssertEqual(block.rawSpaceUsed(), 4099)
        XCTAssertEqual(frozen.rawBufferSize, 3)
        XCTAssertTrue(frozen.canIncrementalMergeFromProgenitor)
        frozen.incrementalMergeFromProgenitor()
        XCTAssertEqual(frozen.screenCharArray(forRawLine: 0).stringValue,
                       block.screenCharArray(forRawLine: 0).stringValue)
        XCTAssertEqual(deep.rawBufferSize, 3)
        XCTAssertEqual(deep.screenCharArray(forRawLine: 0).stringValue, "abc")
    }

    func testRemovingMetadataReleasesAttributes() {
        let rows = LineBlockMetadataArray(capacity: 1)
        weak var released: iTermExternalAttributeIndex?
        autoreleasepool {
            rows.append(iTermImmutableMetadataDefault(), continuation: screen_char_t())
            let index = iTermExternalAttributeIndex()
            released = index
            rows.setLast(index)
            XCTAssertTrue(rows.lastExternalAttributeIndex() === index)
            rows.removeLast()
        }
        XCTAssertNil(released)
        XCTAssertEqual(rows.numEntries, 0)
    }

    func testResetPreservesReaderAndDoesNotReuseOldMetadata() {
        let rows = LineBlockMetadataArray(capacity: 3)
        var continuation = screen_char_t()
        for code in UInt16(1)...3 {
            continuation.code = code
            rows.append(iTermImmutableMetadataDefault(), continuation: continuation)
        }
        rows.removeFirst()
        let index = iTermExternalAttributeIndex()
        rows.setLast(index)
        let frozen = rows.cowCopy()
        rows.reset()
        XCTAssertEqual(rows.numEntries, 0)
        XCTAssertEqual(rows.first, 0)
        XCTAssertEqual(rows.capacity, 3)
        rows.append(iTermImmutableMetadataDefault(), continuation: screen_char_t())
        XCTAssertEqual(rows.lastContinuation().code, 0)
        XCTAssertNil(rows.lastExternalAttributeIndex())
        XCTAssertEqual(frozen.numEntries, 3)
        XCTAssertEqual(frozen.first, 1)
        XCTAssertEqual(frozen.lastContinuation().code, 3)
        XCTAssertTrue(frozen.lastExternalAttributeIndex() === index)
    }

    func testMetadataSplitsOnlyWhileAnotherReaderIsAlive() {
        let rows = LineBlockMetadataArray(capacity: 1)
        rows.append(iTermImmutableMetadataDefault(), continuation: screen_char_t())
        let index = iTermExternalAttributeIndex()
        rows.setLast(index)
        autoreleasepool {
            let snapshot = rows.cowCopy()
            XCTAssertTrue(snapshot.lastExternalAttributeIndex() === index)
        }
        rows.willMutate()
        XCTAssertTrue(rows.lastExternalAttributeIndex() === index)
        let other = rows.cowCopy()
        rows.willMutate()
        XCTAssertFalse(rows.lastExternalAttributeIndex() === index)
        XCTAssertTrue(other.lastExternalAttributeIndex() === index)
    }

    func testConcurrentlyEditingAttributeRangesLeavesTheReaderUntouched() {
        let rows = LineBlockMetadataArray(capacity: 1)
        rows.append(iTermImmutableMetadataDefault(), continuation: screen_char_t())
        let index = iTermExternalAttributeIndex()
        func tag(_ name: String) -> iTermExternalAttribute? {
            iTermExternalAttribute(underlineColor: VT100TerminalColorValue(), url: nil,
                                   blockIDList: name, controlCode: nil)
        }
        index.setAttributes(tag("head"), at: 0, count: 32)
        index.setAttributes(tag("tail"), at: 48, count: 16)
        rows.setLast(index)
        let readers = (0..<32).map { _ in rows.cowCopy() }
        DispatchQueue.concurrentPerform(iterations: readers.count) { i in
            let fork = readers[i]
            fork.willMutate()
            guard let privateIndex = fork.lastExternalAttributeIndex() as? iTermExternalAttributeIndex else {
                XCTFail("Missing attributes")
                return
            }
            privateIndex.setAttributes(tag(String(i)), at: Int32(i), count: 1)
        }
        for (i, fork) in readers.enumerated() {
            let attrs = fork.lastExternalAttributeIndex() as? iTermExternalAttributeIndex
            XCTAssertEqual(attrs?.attribute(at: Int32(i))?.blockIDList, String(i))
            XCTAssertEqual(attrs?.attribute(at: Int32((i + 1) % 32))?.blockIDList, "head")
            XCTAssertNil(attrs?.attribute(at: 32))
            XCTAssertEqual(attrs?.attribute(at: 48)?.blockIDList, "tail")
            XCTAssertEqual(index.attribute(at: Int32(i))?.blockIDList, "head")
        }
    }

    func testConcurrentIndependentSnapshotsKeepTheirOwnRowsAndCellLengths() {
        weak var released: LineBlock?
        let copies = autoreleasepool {
            let parent = source()
            released = parent
            return (0..<32).map { _ in parent.cowCopy() }
        }
        XCTAssertNil(released)
        DispatchQueue.concurrentPerform(iterations: copies.count) { index in
            autoreleasepool {
                let block = copies[index]
                self.append(" \(index)", to: block, partial: false)
                let frozen = block.cowCopy()
                for number in 0..<64 {
                    self.append("row \(index).\(number)", to: block, partial: false)
                }
                XCTAssertEqual(frozen.numRawLines(), 1)
                XCTAssertEqual(frozen.screenCharArray(forRawLine: 0).stringValue, "abc \(index)")
            }
        }
        for (i, block) in copies.enumerated() {
            XCTAssertEqual(block.numRawLines(), 65)
            XCTAssertEqual(block.screenCharArray(forRawLine: 0).stringValue, "abc \(i)")
            XCTAssertEqual(block.screenCharArray(forRawLine: 64).stringValue, "row \(i).63")
        }
    }
}
