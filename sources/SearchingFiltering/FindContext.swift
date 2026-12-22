import Foundation

/// A search consumes one block per turn. Block numbers and the origin of
/// each saved position stay absolute as older output scrolls away. A cell
/// offset is relative to one block, including any dropped prefix.
@objc(FindContext)
public final class FindContext: NSObject {
    @objc private(set) var absBlockNum: Int64 = 0
    @objc private(set) var offset: Int32 = 0

    private var matcher: TerminalSearch?
    private(set) var options: FindOptions = []
    private(set) var mode: iTermFindMode = .smartCaseSensitivity
    private var backward: Bool { options.contains(.optBackwards) }

    public internal(set) var status: FindContextStatus = .Searching
    public private(set) var results = [ResultRange]()
    private(set) var includesPartialLastLine = false
    private(set) var lastAbsPositionsSearched = NSRange()
    private(set) var progress = 0.0

    var briefDescription: String {
        "<FindContext block=\(absBlockNum) offset=\(offset) backward=\(backward) " +
            "status=\(status.rawValue) results=\(results.count) searched=\(lastAbsPositionsSearched)>"
    }

    @objc(prepareFor:options:mode:blockNumber:offset:)
    func prepare(for query: String, options: FindOptions, mode: iTermFindMode,
                 blockNumber: Int64, offset: Int32) {
        self.options = options
        if options.contains(.optMultiLine) && !query.utf8.contains(10) {
            self.options.remove(.optMultiLine)
        }
        self.mode = mode
        absBlockNum = blockNumber
        self.offset = offset
        status = blockNumber < 0 ? .NotFound : .Searching
        matcher = TerminalSearch(query, mode: mode, options: self.options)
        results = []
        includesPartialLastLine = false
        lastAbsPositionsSearched = NSRange()
        progress = 0
    }

    /// Refining a filter can reuse the cursor, but matches and partially
    /// matched query lines belong to the old query.
    func refining(_ query: String) -> FindContext {
        let next = FindContext()
        next.prepare(for: query, options: options, mode: mode, blockNumber: absBlockNum, offset: offset)
        next.status = status
        return next
    }

    func takeResults() -> [ResultRange] {
        defer { results = [] }
        return results
    }

    func reset() {
        matcher = nil
        results = []
        includesPartialLastLine = false
        status = .NotFound
    }

    @objc(searchIn:firstBlock:droppedCells:until:)
    func search(in blocks: iTermLineBlockArray, firstBlock: Int64, droppedCells: Int64, until stop: Int64) {
        results = []
        includesPartialLastLine = false
        status = .NotFound
        guard blocks.count > 0 else { return }

        if absBlockNum < firstBlock {
            // Forward scanning can catch up at the new head. A backward
            // search has already passed everything still in the buffer.
            guard !backward, absBlockNum >= 0 else { return }
            absBlockNum = firstBlock
            offset = 0
            matcher?.discardContinuations()
        }
        guard let index = UInt(exactly: absBlockNum - firstBlock), index < blocks.count else { return }
        let block = blocks[index]
        if index == 0 && offset >= 0 && offset < block.startOffset() {
            guard !backward else { return }
            offset = block.startOffset()
            matcher?.discardContinuations()
        }

        let base = blocks.liveCellCount(in: NSRange(location: 0, length: Int(index)))
        let start = droppedCells + Int64(base)
        let length = Int(block.numberOfCharacters)
        let origin = start - Int64(block.startOffset())
        lastAbsPositionsSearched = NSRange(location: Int(start), length: length)
        guard let batch = matcher?.scan(block, number: absBlockNum, firstBlock: firstBlock,
                                        lastBlock: index + 1 == blocks.count, origin: origin, dropped: droppedCells,
                                        offset: offset, stop: stop) else { return }
        results = batch.results
        includesPartialLastLine = batch.includesPartialLastLine
        status = results.isEmpty ? (batch.reachedStop ? .NotFound : .Searching) : .Matched
        offset = backward ? -1 : 0
        absBlockNum += backward ? -1 : 1
        // A wrapped search can visit both ends of the starting block.
        progress += 1 / Double(blocks.count + 1)
    }
}
