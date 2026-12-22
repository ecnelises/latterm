import Foundation

/// Sorted, non-overlapping spans of immutable terminal attributes. Gaps have no
/// attributes. A published line and its mutable successor share the array until
/// the first edit, and reads never build an auxiliary cache.
@objc final class TerminalAttributeRuns: NSObject, NSCopying {
    private struct Run: Equatable {
        let start: Int
        var end: Int
        let value: iTermExternalAttribute
    }

    private var runs: [Run]

    @objc(initWithRange:value:)
    init(range: NSRange, value: iTermExternalAttribute?) {
        if let value, range.length > 0 {
            runs = [Run(start: range.location, end: range.upperBound, value: value)]
        } else {
            runs = []
        }
    }

    private init(runs: [Run]) {
        self.runs = runs
    }

    func copy(with zone: NSZone? = nil) -> Any {
        TerminalAttributeRuns(runs: runs)
    }

    @objc func matches(_ other: TerminalAttributeRuns) -> Bool {
        runs == other.runs
    }

    @objc var count: Int { runs.count }
    @objc var end: Int { runs.last?.end ?? 0 }
    @objc var firstValue: iTermExternalAttribute? { runs.first?.value }
    @objc var firstRange: NSRange {
        guard let first = runs.first else { return NSRange() }
        return NSRange(location: first.start, length: first.end - first.start)
    }

    private func firstEnding(after x: Int) -> Int {
        var low = 0
        var high = runs.count
        while low < high {
            let mid = low + (high - low) / 2
            if runs[mid].end <= x {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }

    @objc(valueAtIndex:)
    func value(at x: Int) -> iTermExternalAttribute? {
        let i = firstEnding(after: x)
        return i < runs.count && runs[i].start <= x ? runs[i].value : nil
    }

    private func visit(_ start: Int, _ end: Int, _ body: (Int, Int, iTermExternalAttribute) -> Void) {
        guard start < end else { return }
        // The callback can edit the same index (e.g. an overlapping overlay).
        let snapshot = runs
        for i in firstEnding(after: start)..<snapshot.count {
            let run = snapshot[i]
            if run.start >= end { break }
            body(max(start, run.start), min(end, run.end), run.value)
        }
    }

    @objc(enumerateRange:block:)
    func enumerate(_ range: NSRange, block: (NSRange, iTermExternalAttribute) -> Void) {
        visit(range.location, range.upperBound) { start, end, value in
            block(NSRange(location: start, length: end - start), value)
        }
    }

    private static func append(_ start: Int, _ end: Int, _ value: iTermExternalAttribute,
                               to result: inout [Run]) {
        if let last = result.last, last.end == start, last.value == value {
            result[result.count - 1].end = end
        } else {
            result.append(Run(start: start, end: end, value: value))
        }
    }

    /// Replace the destination including any gaps. Insertion and deletion differ
    /// only in how far the untouched suffix moves. Read all inputs before
    /// publishing the new array so either source can alias the destination.
    private func splice(_ range: NSRange, length: Int, insert: (inout [Run]) -> Void) {
        var result = [Run]()
        result.reserveCapacity(runs.count + 2)
        visit(0, range.location) { Self.append($0, $1, $2, to: &result) }
        insert(&result)
        let delta = length - range.length
        visit(range.upperBound, end) { Self.append($0 + delta, $1 + delta, $2, to: &result) }
        runs = result
    }

    @objc(replaceRange:from:sourceRange:)
    func replace(_ destination: NSRange, from source: TerminalAttributeRuns?, range: NSRange) {
        splice(destination, length: range.length) { result in
            let delta = destination.location - range.location
            source?.visit(range.location, range.upperBound) { start, end, value in
                Self.append(start + delta, end + delta, value, to: &result)
            }
        }
    }

    /// Pure formatting changes can update a whole span at once, including
    /// the unformatted gaps. No callback runs for an empty range.
    @objc(transformRange:block:)
    func transform(_ range: NSRange, block: (iTermExternalAttribute?) -> iTermExternalAttribute?) {
        guard range.length > 0 else { return }
        splice(range, length: range.length) { result in
            var position = range.location
            func emit(until end: Int, original: iTermExternalAttribute?) {
                if position < end, let updated = block(original) {
                    Self.append(position, end, updated, to: &result)
                }
                position = end
            }
            visit(range.location, range.upperBound) { start, end, value in
                emit(until: start, original: nil)
                emit(until: end, original: value)
            }
            emit(until: range.upperBound, original: nil)
        }
    }

    @objc(setValue:inRange:)
    func set(_ value: iTermExternalAttribute?, in range: NSRange) {
        if range.location >= end {
            if let value {
                Self.append(range.location, range.upperBound, value, to: &runs)
            }
            return
        }
        splice(range, length: range.length) { result in
            if let value { Self.append(range.location, range.upperBound, value, to: &result) }
        }
    }
}
