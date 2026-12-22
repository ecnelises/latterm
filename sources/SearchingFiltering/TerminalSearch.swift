import Foundation

/// A compiled query and its in-flight matches. Nothing here keeps a
/// LineBlock, its cells, or a previous version of the buffer alive.
struct TerminalSearch {
    struct Batch {
        var results = [ResultRange]()
        var includesPartialLastLine = false
        var reachedStop = false

        mutating func record(_ span: Range<Int64>, partial: Bool, dropped: Int64) {
            guard span.lowerBound >= dropped, span.upperBound - dropped <= Int32.max else { return }
            results.append(ResultRange(position: Int32(span.lowerBound - dropped),
                                       length: Int32(span.upperBound - span.lowerBound)))
            includesPartialLastLine = includesPartialLastLine || partial
        }
    }

    private struct Candidate {
        let block: Int64
        var span: Range<Int64>
        var partial: Bool
        var matched: Int
    }

    private let patterns: [TerminalLineMatcher]
    private let backwards: Bool
    private let multiple: Bool
    private let firstPerRow: Bool
    private let emptyMatches: Bool
    private var pending = [Candidate]()

    init(_ query: String, mode: iTermFindMode, options: FindOptions) {
        let reverse = options.contains(.optBackwards)
        backwards = reverse
        multiple = options.contains(.multipleResults)
        firstPerRow = !multiple || options.contains(.oneResultPerRawLine)
        emptyMatches = options.contains(.optEmptyQueryMatches)
        let parts = options.contains(.optMultiLine) ? (query as NSString).components(separatedBy: "\n") : [query]
        patterns = parts.indices.map { i in
            let edge: TerminalLineMatcher.Edge
            if parts.count == 1 {
                edge = .anywhere
            } else if i == 0 {
                edge = .suffix
            } else if i == parts.count - 1 {
                edge = .prefix
            } else {
                edge = .entire
            }
            return TerminalLineMatcher(parts[i], mode: mode, backwards: reverse, edge: edge)
        }
    }

    mutating func discardContinuations() {
        pending.removeAll(keepingCapacity: true)
    }

    mutating func scan(_ block: LineBlock, number: Int64, firstBlock: Int64, lastBlock: Bool,
                       origin: Int64, dropped: Int64, offset: Int32, stop: Int64) -> Batch {
        if !pending.isEmpty {
            pending.removeAll { $0.block < firstBlock || $0.span.lowerBound < dropped }
        }
        var batch = Batch()
        block.withRawRows { cells, ends, count, head, partial in
            let rows = Int(count)
            let from = backwards ? rows - 1 : 0
            let limit = backwards ? -1 : rows
            for i in stride(from: from, to: limit, by: backwards ? -1 : 1) {
                let start = i == 0 ? head : ends[i - 1]
                let length = Int(ends[i] - start)
                let absolute = origin + Int64(start)
                // Stop bounds constrain the beginning of a match. A search
                // starting before stop can still finish in a later block.
                if backwards ? absolute + Int64(length) < stop : (absolute >= stop && pending.isEmpty) {
                    batch.reachedStop = true
                    break
                }
                if offset >= 0 && (backwards ? start > offset : ends[i] < offset) { continue }
                let skip = backwards && offset < 0 ? length : max(0, Int(offset - start))
                let open = partial && lastBlock && i == rows - 1
                // Preserve the terminal's existing upper bound on work per raw line.
                let row = UnsafeBufferPointer(start: cells.advanced(by: Int(start)), count: min(length, 30_000_000))
                if patterns.count == 1 {
                    let hits = patterns[0].matches(in: row, skip: skip, firstOnly: firstPerRow,
                                                   emptyMatches: emptyMatches)
                    for hit in hits {
                        let lower = absolute + Int64(hit.lowerBound)
                        guard backwards ? lower >= stop : lower < stop else {
                            batch.reachedStop = true
                            break
                        }
                        batch.record(lower..<(absolute + Int64(hit.upperBound)), partial: open, dropped: dropped)
                    }
                } else {
                    advance(in: row, length: length, absolute: absolute, block: number, skip: skip,
                            partial: open, stop: stop, dropped: dropped, batch: &batch)
                }
                if batch.reachedStop || (!multiple && !batch.results.isEmpty) { break }
            }
        }
        return batch
    }

    /// Every viable start advances by exactly one row. Earlier candidates
    /// cannot displace later ones, even if a block ends after every line.
    private mutating func advance(in row: UnsafeBufferPointer<screen_char_t>, length: Int, absolute: Int64,
                                  block: Int64, skip: Int, partial: Bool, stop: Int64, dropped: Int64,
                                  batch: inout Batch) {
        func match(_ matched: Int) -> Range<Int64>? {
            let index = backwards ? patterns.count - 1 - matched : matched
            let pattern = patterns[index]
            guard row.count == length || index == patterns.count - 1,
                  let hit = pattern.anchoredMatch(in: row) else { return nil }
            return (absolute + Int64(hit.lowerBound))..<(absolute + Int64(hit.upperBound))
        }

        var kept = 0
        for i in pending.indices {
            var candidate = pending[i]
            guard let hit = match(candidate.matched) else { continue }
            // The buffer can be truncated or rewritten between turns.
            guard backwards ? hit.upperBound == candidate.span.lowerBound :
                    hit.lowerBound == candidate.span.upperBound else { continue }
            candidate.span = backwards ? hit.lowerBound..<candidate.span.upperBound :
                candidate.span.lowerBound..<hit.upperBound
            candidate.partial = candidate.partial || partial
            candidate.matched += 1
            if candidate.matched == patterns.count {
                if backwards && candidate.span.lowerBound < stop {
                    batch.reachedStop = true
                } else if !candidate.span.isEmpty {
                    batch.record(candidate.span, partial: candidate.partial, dropped: dropped)
                }
            } else {
                pending[kept] = candidate
                kept += 1
            }
        }
        if kept < pending.count { pending.removeSubrange(kept...) }

        guard let hit = match(0) else { return }
        let position = hit.lowerBound - absolute
        guard backwards ? position <= skip : position >= skip && hit.lowerBound < stop else { return }
        pending.append(Candidate(block: block, span: hit, partial: partial, matched: 1))
    }
}
