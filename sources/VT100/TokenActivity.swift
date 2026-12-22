import Dispatch

/// The producer can momentarily fall behind the executor even in the
/// middle of a single write. Starting a full refresh interval at that
/// point leaves the last few bytes waiting for the next frame.
struct TokenActivity {
    typealias Bytes = TwoTierTokenQueue.ExecutedBytes

    static let interval = DispatchTimeInterval.nanoseconds(1_000_000_000 / 120)
    static let quietTime = DispatchTimeInterval.microseconds(250)

    private var pending = Bytes()
    private var nextFrame: DispatchTime?
    private var limit: DispatchTime?
    private(set) var deadline: DispatchTime?

    /// Emptying the last input slot publishes immediately. If the parser
    /// holds the next slot, keep the first update open for that batch.
    /// The short fallback covers reads producing no complete tokens. A
    /// steady stream cannot postpone publication past one frame.
    mutating func record(_ bytes: Bytes, moreInputPending: Bool, at now: DispatchTime) {
        pending.total += bytes.total
        pending.excludingInBandSignaling += bytes.excludingInBandSignaling

        if deadline != nil && limit == nil { return }
        if let nextFrame, now < nextFrame {
            deadline = nextFrame
        } else if moreInputPending {
            let end = limit ?? now + Self.interval
            limit = end
            deadline = min(end, now + Self.quietTime)
        } else {
            deadline = now
        }
    }

    mutating func take(at now: DispatchTime, force: Bool = false) -> Bytes? {
        guard let deadline, force || now >= deadline else { return nil }
        let bytes = pending
        pending = Bytes()
        limit = nil
        self.deadline = nil
        nextFrame = now + Self.interval
        return bytes
    }
}
