import Foundation

/// A search consumes one block per turn. Block numbers and the origin of
/// each saved position stay absolute as older output scrolls away. A cell
/// offset is relative to one block, including any dropped prefix.
@objc(FindContext)
public final class FindContext: NSObject {
    @objc private(set) var absBlockNum: Int64 = 0
    @objc private(set) var offset: Int32 = 0

    private var query = ""
    private(set) var options: FindOptions = []
    private(set) var mode: iTermFindMode = .smartCaseSensitivity
    private var backward: Bool { options.contains(.optBackwards) }
    private struct Pending {
        let state: LineBlockMultiLineSearchState
        let blockNumber: Int64
        let origin: Int64
    }

    private var pending: Pending?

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
        self.query = query
        self.options = options
        if options.contains(.optMultiLine) && !query.utf8.contains(10) {
            self.options.remove(.optMultiLine)
        }
        self.mode = mode
        absBlockNum = blockNumber
        self.offset = offset
        status = blockNumber < 0 ? .NotFound : .Searching
        pending = nil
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
        query = ""
        results = []
        pending = nil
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
            pending = nil
        }
        guard let index = UInt(exactly: absBlockNum - firstBlock), index < blocks.count else { return }
        let block = blocks[index]
        if index == 0 && offset >= 0 && offset < block.startOffset() {
            guard !backward else { return }
            offset = block.startOffset()
            pending = nil
        }

        let base = blocks.liveCellCount(in: NSRange(location: 0, length: Int(index)))
        let start = droppedCells + Int64(base)
        let length = Int(block.numberOfCharacters)
        let origin = start - Int64(block.startOffset())
        lastAbsPositionsSearched = NSRange(location: Int(start), length: length)
        guard backward ? start + Int64(length) >= stop : start < stop else { return }

        if let prior = pending, !backward {
            let beginning = prior.origin + Int64(prior.state.partialResult?.position ?? 0)
            if prior.blockNumber < firstBlock || beginning < droppedCells {
                pending = nil
            }
        }
        let prior = pending
        // A search may start at the insertion point past the final cell.
        // LineBlock uses -1 for a backwards search from the end.
        let searchOffset: Int32 = backward && offset == block.rawSpaceUsed() ? -1 : offset

        let raw = NSMutableArray()
        var partial = ObjCBool(false)
        var continuation: LineBlockMultiLineSearchState?
        var absoluteMatches = 0
        block.findSubstring(query, options: options, mode: mode, atOffset: searchOffset, results: raw,
                            multipleResults: options.contains(.multipleResults),
                            includesPartialLastLine: &partial, multiLinePriorState: prior?.state,
                            continuationState: &continuation, crossBlockResultCount: &absoluteMatches)
        if let continuation {
            // A failed continuation can be followed by a new partial
            // match within this block. Only the former keeps its origin.
            if let prior, prior.state.partialResult === continuation.partialResult {
                pending = Pending(state: continuation, blockNumber: prior.blockNumber, origin: prior.origin)
            } else {
                pending = Pending(state: continuation, blockNumber: absBlockNum, origin: origin)
            }
        } else {
            pending = nil
        }

        status = .Searching
        results.reserveCapacity(raw.count)
        for (i, object) in raw.enumerated() {
            guard let range = object as? ResultRange else { continue }
            let source = i < absoluteMatches ? prior?.origin ?? origin : origin
            let absolute = source + Int64(range.position)
            guard absolute >= droppedCells,
                  let position = Int32(exactly: absolute - droppedCells) else { continue }
            guard backward ? absolute >= stop : absolute < stop else {
                if results.isEmpty { status = .NotFound }
                continue
            }
            results.append(position == range.position ? range : ResultRange(position: position, length: range.length))
        }
        if !results.isEmpty {
            status = .Matched
            includesPartialLastLine = partial.boolValue && index + 1 == blocks.count
        }
        offset = backward ? -1 : 0
        absBlockNum += backward ? -1 : 1
        // A wrapped search can visit both ends of the starting block.
        progress += 1 / Double(blocks.count + 1)
    }
}
