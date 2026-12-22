import Foundation

/// Each parsed batch owns one slot until its last token is consumed or
/// discarded. An empty read, incomplete escape sequence or EOF drops the
/// permit immediately, without making the caller balance a second operation.
@objc final class PTYInputPermit: NSObject {
    fileprivate let gate: PTYInputGate

    fileprivate init(_ gate: PTYInputGate) { self.gate = gate }

    deinit { gate.releaseSlot() }
}

/// The PTY reader serves every pane. Never sleep on that thread while a
/// paused pane waits for its mutation queue. Test capacity and arm the wake
/// under the same lock so a concurrent release cannot go unnoticed.
@objc final class PTYInputGate: NSObject {
    private let condition = NSCondition()
    private let capacity: Int
    private var available: Int
    private var needsWake = false
    private var channelWaiters = 0
    private let wake: () -> Void

    @objc(initWithDepth:)
    convenience init(depth: Int) {
        self.init(depth: depth, wake: UnblockTaskNotifier)
    }

    init(depth: Int, wake: @escaping () -> Void) {
        capacity = max(1, depth)
        available = capacity
        self.wake = wake
    }

    // A permit covers parsing as well as execution. The token queue
    // alone can look empty while another batch is being parsed.
    var hasPendingInput: Bool {
        condition.lock()
        defer { condition.unlock() }
        return available < capacity || channelWaiters > 0
    }

    @objc var canRead: Bool {
        condition.lock()
        defer { condition.unlock() }
        return checkCapacity()
    }

    @objc func tryReserve() -> PTYInputPermit? {
        condition.lock()
        defer { condition.unlock() }
        guard checkCapacity() else { return nil }
        available -= 1
        return PTYInputPermit(self)
    }

    private func checkCapacity() -> Bool {
        guard available == 0 else { return true }
        needsWake = true
        return false
    }

    /// Non-PTY channel clients supply bytes from their own producer queue.
    /// Preserve their bounded, blocking behavior without waking the reactor.
    func reserveForChannel() -> PTYInputPermit {
        condition.lock()
        defer { condition.unlock() }
        if available == 0 {
            channelWaiters += 1
            while available == 0 { condition.wait() }
            channelWaiters -= 1
        }
        available -= 1
        return PTYInputPermit(self)
    }

    fileprivate func releaseSlot() {
        condition.lock()
        available += 1
        let shouldWake = needsWake
        needsWake = false
        if channelWaiters > 0 { condition.signal() }
        condition.unlock()
        if shouldWake { wake() }
    }
}
