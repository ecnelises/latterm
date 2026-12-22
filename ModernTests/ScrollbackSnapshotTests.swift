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

    func testRemovingMetadataReleasesAttributesWithAndWithoutWidthCaching() {
        for cache in [false, true] {
            let rows = LineBlockMetadataArray(capacity: 1, useDWCCache: cache)
            weak var released: iTermExternalAttributeIndex?
            autoreleasepool {
                rows.append(iTermImmutableMetadataDefault(), continuation: screen_char_t())
                let index = iTermExternalAttributeIndex()
                released = index
                rows.setLast(index)
                XCTAssertTrue(rows.lastExternalAttributeIndex() === index)
                rows.removeLast()
            }
            XCTAssertNil(released, "Width caching \(cache)")
            XCTAssertEqual(rows.numEntries, 0)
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
