import Foundation

/// Prefix sums over a deque of nonnegative lengths. Only the two end
/// buckets can change. Advancing the origin changes the first length
/// without having to touch any subsequent entry.
struct CumulativeSumCache: CustomStringConvertible {
    enum Boundary {
        /// A wrapped row belongs to the next nonempty block.
        case next
        /// A cell position may denote the insertion point past a block.
        case previous
    }

    struct Location: Equatable {
        let index: Int
        let remainder: Int
    }

    private var ends = [Int]()
    private var head = 0
    private var origin = 0
    var count: Int { ends.count - head }
    var sumOfAllValues: Int { (ends.last ?? origin) - origin }

    init(capacity: Int = 0) { ends.reserveCapacity(capacity) }

    func prefix(_ length: Int) -> Int {
        length == 0 ? 0 : ends[head + length - 1] - origin
    }

    func sumOfValues(in range: NSRange) -> Int {
        it_assert(range.location >= 0 && range.location <= count &&
                  range.length >= 0 && range.length <= count - range.location)
        return prefix(range.location + range.length) - prefix(range.location)
    }

    func value(at index: Int) -> Int { prefix(index + 1) - prefix(index) }

    func locate(_ value: Int, boundary: Boundary) -> Location? {
        guard value >= 0, value <= sumOfAllValues else { return nil }
        let target = origin + value
        var lo = head
        var hi = ends.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            let end = ends[mid]
            if end < target || (boundary == .next && end == target) {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        guard lo < ends.count else { return nil }
        let index = lo - head
        return Location(index: index, remainder: value - prefix(index))
    }

    /// Copy just the live suffix. Long-lived small snapshots should not
    /// keep a discarded history's entire index allocation alive.
    func droppingFirst(_ n: Int) -> Self {
        if n == 0 { return self }
        it_assert(n <= count)
        var result = Self()
        result.origin = ends[head + n - 1]
        result.ends = Array(ends[(head + n)...])
        return result
    }

    mutating func appendValue(_ value: Int) {
        it_assert(value >= 0)
        ends.append((ends.last ?? origin) + value)
    }

    mutating func update(_ value: Int, first: Bool) {
        guard self.value(at: first ? 0 : count - 1) != value else { return }
        if first { setFirstValue(value) } else { setLastValue(value) }
    }

    mutating func setFirstValue(_ value: Int) {
        it_assert(count > 0 && value >= 0)
        origin = ends[head] - value
    }

    mutating func setLastValue(_ value: Int) {
        it_assert(count > 0 && value >= 0)
        ends[ends.count - 1] = (count == 1 ? origin : ends[ends.count - 2]) + value
    }

    mutating func removeFirstValue() {
        origin = ends[head]
        head += 1
        if head >= count {
            ends.removeFirst(head)
            head = 0
            if ends.isEmpty { origin = 0 }
        }
    }

    mutating func removeLastValue() {
        ends.removeLast()
        if count == 0 {
            ends.removeAll(keepingCapacity: true)
            head = 0
            origin = 0
        }
    }

    var description: String {
        (0..<count).map { "\($0) \(value(at: $0)) → \(prefix($0 + 1))" }.joined(separator: "\n")
    }
}
