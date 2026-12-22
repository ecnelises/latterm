import Foundation

@objc(ScrollbackBlocksDelegate)
protocol ScrollbackBlocksDelegate: AnyObject {
    func lineBlockArrayDidChange(_ blocks: ScrollbackBlocks)
}

/// The block handles belong to a single version of the buffer. Only
/// the head and tail can change in place. Copies share the arrays of
/// prefix sums until the corresponding measurement actually changes.
@objc(ScrollbackBlocks)
final class ScrollbackBlocks: NSObject {
    private struct Layout {
        let width: Int32
        var rows: CumulativeSumCache

        init(width: Int32, blocks: FIFOQueue<LineBlock>) {
            self.width = width
            rows = CumulativeSumCache(capacity: blocks.count)
            for block in blocks {
                rows.appendValue(Int(block.getNumLines(withWrapWidth: width)))
            }
        }

        mutating func append(_ block: LineBlock) {
            rows.appendValue(Int(block.getNumLines(withWrapWidth: width)))
        }

        mutating func update(_ block: LineBlock, first: Bool) {
            let n = Int(block.getNumLines(withWrapWidth: width))
            rows.update(n, first: first)
        }
    }

    private var blocks = FIFOQueue<LineBlock>()
    private var cells = CumulativeSumCache()
    private var rawRows = CumulativeSumCache()
    private var layout: Layout?
    private var alternate: Layout?
    private var headGeneration: Int?
    private var tailGeneration: Int?
    private var mayHaveWideCells = false

    @objc weak var delegate: ScrollbackBlocksDelegate?
    @objc var count: UInt { UInt(blocks.count) }
    @objc var firstBlock: LineBlock? { blocks.first }
    @objc var lastBlock: LineBlock? { blocks.last }
    @objc subscript(index: UInt) -> LineBlock { blocks[Int(index)] }

    @objc var resizing = false {
        didSet {
            if !resizing { alternate = nil }
        }
    }

    // Reclaim large histories off the main queue. A retiring collection
    // has no mutator, and snapshots own independent block handles.
    private final class Retired: @unchecked Sendable {
        let blocks: FIFOQueue<LineBlock>
        init(_ blocks: FIFOQueue<LineBlock>) { self.blocks = blocks }
    }

    private static let releaseQueue = DispatchQueue(label: "app.latterm.scrollback.release", qos: .utility)

    deinit {
        if !blocks.isEmpty {
            let retired = Retired(blocks)
            blocks = FIFOQueue()
            Self.releaseQueue.async { withExtendedLifetime(retired) {} }
        }
    }

    // MARK: - End edits and snapshot ownership

    private func update(_ block: LineBlock, first: Bool) {
        cells.update(Int(block.numberOfCharacters), first: first)
        rawRows.update(Int(block.numRawLines()), first: first)
        layout?.update(block, first: first)
        alternate?.update(block, first: first)
    }

    private func refresh() {
        guard let head = blocks.first else { return }
        let generation = head.generation
        if generation != headGeneration {
            update(head, first: true)
            headGeneration = generation
            if blocks.count == 1 { tailGeneration = generation }
        }
        if blocks.count > 1, let tail = blocks.last, tail.generation != tailGeneration {
            update(tail, first: false)
            tailGeneration = tail.generation
        }
    }

    private func wrapped(_ width: Int32) -> CumulativeSumCache {
        refresh()
        if let layout, layout.width == width { return layout.rows }
        it_assert(width > 0)
        let next: Layout
        if let alternate, alternate.width == width {
            next = alternate
        } else {
            next = Layout(width: width, blocks: blocks)
        }
        alternate = resizing ? layout : nil
        layout = next
        return next.rows
    }

    @objc(setAllBlocksMayHaveDoubleWidthCharacters)
    func enableWideCells() {
        guard !mayHaveWideCells else { return }
        mayHaveWideCells = true
        layout = nil
        alternate = nil
        for block in blocks { block.mayHaveDoubleWidthCharacter = true }
    }

    @objc(addBlockOfSize:number:mayHaveDoubleWidthCharacter:)
    @discardableResult
    func addBlock(ofSize size: Int32, number: Int64, mayHaveDoubleWidthCharacter wide: Bool) -> LineBlock {
        let block = LineBlock(rawBufferSize: size, absoluteBlockNumber: number)
        block.mayHaveDoubleWidthCharacter = wide
        addBlock(block)
        return block
    }

    @objc func addBlock(_ block: LineBlock) {
        // Freeze the old tail's final lengths before it becomes interior.
        refresh()
        blocks.enqueue(block)
        cells.appendValue(Int(block.numberOfCharacters))
        rawRows.appendValue(Int(block.numRawLines()))
        layout?.append(block)
        alternate?.append(block)
        tailGeneration = block.generation
        if blocks.count == 1 { headGeneration = tailGeneration }
        delegate?.lineBlockArrayDidChange(self)
    }

    @objc func removeFirstBlock() {
        refresh()
        guard let removed = blocks.dequeue() else { return }
        removed.invalidate()
        cells.removeFirstValue()
        rawRows.removeFirstValue()
        layout?.rows.removeFirstValue()
        alternate?.rows.removeFirstValue()
        headGeneration = blocks.first?.generation
        if blocks.isEmpty { tailGeneration = nil }
        delegate?.lineBlockArrayDidChange(self)
    }

    @objc func removeLastBlock() {
        refresh()
        guard let removed = blocks.popLast() else { return }
        removed.invalidate()
        cells.removeLastValue()
        rawRows.removeLastValue()
        layout?.rows.removeLastValue()
        alternate?.rows.removeLastValue()
        tailGeneration = blocks.last?.generation
        if blocks.isEmpty { headGeneration = nil }
        delegate?.lineBlockArrayDidChange(self)
    }

    @objc(copyStartingAtIndex:)
    func copy(startingAt index: UInt) -> ScrollbackBlocks {
        let snapshot = ScrollbackBlocks()
        snapshot.mayHaveWideCells = mayHaveWideCells
        snapshot.resizing = resizing
        let start = Int(index)
        snapshot.blocks.reserveCapacity(blocks.count - start)
        if start > 0 { refresh() }
        for i in start..<blocks.count { snapshot.blocks.enqueue(blocks[i].cowCopy()) }
        snapshot.cells = cells.droppingFirst(start)
        snapshot.rawRows = rawRows.droppingFirst(start)
        snapshot.tailGeneration = tailGeneration
        if start == 0 {
            snapshot.layout = layout
            snapshot.alternate = alternate
            snapshot.headGeneration = headGeneration
        } else {
            snapshot.headGeneration = snapshot.blocks.first?.generation
        }
        return snapshot
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ScrollbackBlocks else { return false }
        return self === other || blocks == other.blocks
    }

    override var hash: Int { blocks.count }

    // MARK: - Absolute cells and raw rows

    @objc var numberOfRawLines: Int {
        refresh()
        return rawRows.sumOfAllValues
    }

    @objc(rawLineCountInRangeOfBlocks:)
    func rawLineCount(in range: NSRange) -> Int {
        refresh()
        return rawRows.sumOfValues(in: range)
    }

    @objc var liveCellCount: Int {
        refresh()
        return cells.sumOfAllValues
    }

    @objc(liveCellCountInRangeOfBlocks:)
    func liveCellCount(in range: NSRange) -> Int {
        refresh()
        return cells.sumOfValues(in: range)
    }

    @objc(unwrappedLineAtIndex:)
    func unwrappedLine(at index: Int32) -> ScreenCharArray? {
        refresh()
        guard let row = rawRows.locate(Int(index), boundary: .next) else { return nil }
        let block = blocks[row.index]
        return block.screenCharArray(forRawLine: block.firstEntry + Int32(row.remainder))
    }

    struct Position: Equatable {
        let index: Int32
        let remainder: Int32
        let blockOffset: Int32
    }

    /// The insertion point after a block belongs to that block even if
    /// subsequent blocks begin at the same absolute cell position.
    func position(_ value: Int64, width: Int32) -> Position? {
        refresh()
        guard let hit = cells.locate(Int(value), boundary: .previous) else { return nil }
        let start = blocks[hit.index].startOffset()
        let preceding = width > 0 ? wrapped(width).prefix(hit.index) : 0
        return Position(index: Int32(hit.index), remainder: start + Int32(hit.remainder),
                        blockOffset: Int32(preceding))
    }

    @objc(firstBlockContainingPosition:width:remainder:blockOffset:index:)
    func firstBlock(containing value: Int64, width: Int32,
                    remainder: UnsafeMutablePointer<Int32>?, blockOffset: UnsafeMutablePointer<Int32>?,
                    index: UnsafeMutablePointer<Int32>?) -> LineBlock? {
        guard let hit = position(value, width: blockOffset == nil ? -1 : width) else { return nil }
        remainder?.pointee = hit.remainder
        blockOffset?.pointee = hit.blockOffset
        index?.pointee = hit.index
        return blocks[Int(hit.index)]
    }

    // MARK: - Wrapped coordinates

    @objc(numberOfWrappedLinesForWidth:)
    func wrappedCount(_ width: Int32) -> Int32 {
        guard width > 0 else { return 0 }
        return Int32(wrapped(width).sumOfAllValues)
    }

    @objc(numberOfWrappedLinesForWidth:upToBlockAtIndex:)
    func wrappedCount(_ width: Int32, upTo index: Int) -> Int {
        guard width > 0 else { return 0 }
        return wrapped(width).prefix(min(max(index, 0), blocks.count))
    }

    @objc(indexOfBlockContainingLineNumber:width:remainder:)
    func index(of line: Int32, width: Int32, remainder: UnsafeMutablePointer<Int32>?) -> Int {
        guard width > 0, let hit = wrapped(width).locate(Int(line), boundary: .next) else {
            return NSNotFound
        }
        remainder?.pointee = Int32(hit.remainder)
        return hit.index
    }

    @objc(blockContainingLineNumber:width:remainder:)
    func block(containing line: Int32, width: Int32,
               remainder: UnsafeMutablePointer<Int32>?) -> LineBlockRowReading? {
        let i = index(of: line, width: width, remainder: remainder)
        return i == NSNotFound ? nil : blocks[i]
    }

    @objc(blockForCopyingLine:width:remainder:)
    func blockForCopying(_ line: Int32, width: Int32,
                         remainder: UnsafeMutablePointer<Int32>) -> LineBlockRowReading? {
        let i = index(of: line, width: width, remainder: remainder)
        guard i != NSNotFound else { return nil }
        let block = blocks[i]
        let offset = remainder.pointee
        block.debugInfo = { [weak self] in
            "Block index \(i), width=\(width), lineNum=\(line), remainder=\(offset)\n" +
                (self?.dumpWidths(nil) ?? "")
        }
        return block
    }

    @objc(numberOfRawLinesInRange:width:)
    func numberOfRawLines(in range: NSRange, width: Int32) -> Int {
        guard width > 0, range.length > 0, range.location >= 0 else { return 0 }
        let index = wrapped(width)
        guard range.location <= index.sumOfAllValues,
              range.length <= index.sumOfAllValues - range.location else { return 0 }
        func rawIndex(_ line: Int) -> Int? {
            guard let row = index.locate(line, boundary: .next) else { return nil }
            let block = blocks[row.index]
            guard let n = block.rawLineNumber(atWrappedLineOffset: Int32(row.remainder), width: width) else {
                return nil
            }
            // The block reports a storage index, including any rows
            // removed from its head. Prefix sums count only live rows.
            return rawRows.prefix(row.index) + n.intValue - Int(block.firstEntry)
        }
        guard let first = rawIndex(range.location), let last = rawIndex(NSMaxRange(range) - 1) else { return 0 }
        return last - first + 1
    }

    @objc(enumerateLinesInRange:width:block:)
    func enumerateLines(in range: NSRange, width: Int32,
                        block body: (Int32, ScreenCharArray, iTermImmutableMetadata,
                                     UnsafeMutablePointer<ObjCBool>) -> Void) -> Bool {
        guard range.length > 0 else { return true }
        guard width > 0 else { return false }
        let index = wrapped(width)
        guard let first = index.locate(range.location, boundary: .next),
              range.length <= index.sumOfAllValues - range.location else { return false }
        var next = range.location
        var offset = first.remainder
        for i in first.index..<blocks.count {
            let block = blocks[i]
            let limit = min(index.value(at: i), offset + NSMaxRange(range) - next)
            for row in offset..<limit {
                var line = Int32(row)
                var length: Int32 = 0
                var eol: Int32 = 0
                var continuation = screen_char_t()
                var metadata = iTermImmutableMetadataDefault()
                guard let chars = block.getWrappedLine(withWrapWidth: width, lineNum: &line, lineLength: &length,
                                                      includesEndOfLine: &eol, yOffset: nil, continuation: &continuation,
                                                      isStartOfWrappedLine: nil, metadata: &metadata) else { return false }
                it_assert(length <= width)
                let value = ScreenCharArray(line: chars, length: length, continuation: continuation)
                var stop = ObjCBool(false)
                body(Int32(next), value, metadata, &stop)
                if stop.boolValue { return false }
                next += 1
            }
            if next == NSMaxRange(range) { return true }
            offset = 0
        }
        return false
    }

    // MARK: - Diagnostics

    @objc var cachedWidths: Set<NSNumber> {
        Set([layout, alternate].compactMap { $0.map { NSNumber(value: $0.width) } })
    }

    @objc(dumpWidths:)
    func dumpWidths(_ widths: Set<NSNumber>?) -> String {
        refresh()
        return [layout, alternate].compactMap { item -> String? in
            guard let item, widths?.contains(NSNumber(value: item.width)) != false else { return nil }
            return "Cache for width \(item.width)\n\(item.rows)"
        }.joined(separator: "\n\n")
    }

    @objc(sanityCheck:)
    func sanityCheck(dropped: Int64) {
        refresh()
        it_assert(cells.count == blocks.count && rawRows.count == blocks.count)
        for i in 0..<blocks.count {
            let block = blocks[i]
            it_assert(cells.value(at: i) == block.numberOfCharacters &&
                      rawRows.value(at: i) == block.numRawLines(),
                      "Block \(i) disagrees with history after \(dropped) dropped cells")
            for entry in [layout, alternate].compactMap({ $0 }) {
                let expected = block.totallyUncachedNumLines(withWrapWidth: entry.width)
                it_assert(entry.rows.value(at: i) == expected,
                          "Block \(i) at width \(entry.width) disagrees with history after \(dropped) dropped cells")
            }
        }
    }
}
