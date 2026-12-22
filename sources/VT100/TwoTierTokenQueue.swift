//
//  TwoTierTokenQueue.swift
//  iTerm2
//
//  Created by George Nachman on 5/11/25.
//

import Synchronization

/// A single control-bearing read, or a run of text reads that the terminal
/// can execute together. Keep the run bounded so one very deep PTY queue
/// cannot become a single uninterruptible gang token.
struct TokenArrayGroup {
    let arrays: [TokenArray]
    private let coalesced: Bool
    private static let byteLimit = 64 * 1024

    fileprivate init?(_ pending: [TokenArray]) {
        guard let first = pending.first else { return nil }
        var count = 0
        var bytes = 0
        for batch in pending {
            if count > 0 && bytes + batch.lengthTotal > Self.byteLimit { break }
            guard batch.canCoalesce(withNext: pending[safe: count + 1]?.peek) else { break }
            bytes += batch.lengthTotal
            count += 1
        }
        coalesced = count > 0
        arrays = coalesced ? Array(pending.prefix(count)) : [first]
    }

    var peek: VT100Token? {
        guard coalesced else { return arrays[0].peek }
        var tokens = [VT100Token]()
        tokens.reserveCapacity(arrays.reduce(0) { $0 + Int($1.numberRemaining) })
        for batch in arrays { batch.appendRemaining(to: &tokens) }
        let gang = VT100Token()
        gang.type = VT100_GANG
        gang.subtokens = tokens
        return gang
    }

    func consume() -> Bool {
        guard coalesced else { return arrays[0].consume() }
        for batch in arrays { batch.skipToEnd() }
        return false
    }
}

final class TwoTierTokenQueue {
    // Publish both queues before either producer or consumer can use them.
    private let queues = [Queue(), Queue()]

    private var nextQueueAndTokenArrayGroup: (Queue, TokenArrayGroup, Int)? {
        for (i, queue) in queues.enumerated() {
            if let group = queue.firstGroup {
                return (queue, group, i)
            }
        }
        return nil
    }

    var isEmpty: Bool {
        return queues.allSatisfy {
            $0.isEmpty
        }
    }

    // Used to hold on to unused arrays so they can be cleaned up in another queue to reduce latency.
    private var garbage: [TokenArray] = []

    struct ExecutedBytes {
        var total = 0
        var excludingInBandSignaling = 0
    }

    // Charge each PTY read once, when its last token leaves the queue. A group can
    // be interrupted for a join or a higher-priority token and resumed later.
    func enumerateTokenArrayGroups(_ closure: (TokenArrayGroup, Int) -> Bool) -> ExecutedBytes {
        var executed = ExecutedBytes()
        if gDebugLogging.boolValue {
            DLog("Begin number remaining=\(queues.map { $0.totalNumberRemaining })")
        }
        while let tuple = nextQueueAndTokenArrayGroup {
            let (queue, tokenArrayGroup, priority) = tuple
            let shouldContinue = closure(tokenArrayGroup, priority)
            let finished = tokenArrayGroup.arrays.prefix { !$0.hasNext }
            if !finished.isEmpty {
                queue.removeConsumed(finished)
                for batch in finished {
                    executed.total += batch.lengthTotal
                    executed.excludingInBandSignaling += batch.lengthExcludingInBandSignaling
                    garbage.append(batch)
                }
            }
            if !shouldContinue {
                if gDebugLogging.boolValue {
                    DLog("Stopping early with number remaining=\(queues.map { $0.totalNumberRemaining })")
                }
                break
            }
        }
        if garbage.count >= 16 {
            let arrays = garbage
            garbage = []
            TokenArray.destroyQueue.async {
                for array in arrays {
                    array.cleanup(asyncFree: false)
                }
            }
        }
        return executed
    }

    var hasHighPriorityToken: Bool {
        return !queues[0].isEmpty
    }

    func removeAll() {
        DLog("remove all")
        for i in 0..<queues.count {
            queues[i].removeAll()
        }
    }

    func addTokens(_ tokenArray: TokenArray, highPriority: Bool) {
        if gDebugLogging.boolValue {
            DLog("add \(tokenArray.count) tokens, highpri=\(highPriority)")
        }
        queues[highPriority ? 0 : 1].append(tokenArray)
    }
}

/// One producer and one consumer may run concurrently. Snapshot under
/// the lock and inspect tokens outside it. The consumer alone advances
/// token positions and retires the prefix.
private final class Queue {
    private let batches = Synchronization.Mutex([TokenArray]())
    // Every non-injected token checks for trigger output. Only transitions
    // into and out of the empty state need a store under the queue lock.
    private let empty = Synchronization.Atomic(true)

    var firstGroup: TokenArrayGroup? {
        let pending = batches.withLock { $0 }
        return TokenArrayGroup(pending)
    }

    func removeConsumed(_ consumed: ArraySlice<TokenArray>) {
        batches.withLock { pending in
            // Execution can invalidate the terminal reentrantly. Never
            // remove a new read that replaced the group during that call.
            guard pending.first === consumed.first, pending.count >= consumed.count else { return }
            pending.removeFirst(consumed.count)
            if pending.isEmpty { empty.store(true, ordering: .releasing) }
        }
    }

    func removeAll() {
        batches.withLock { pending in
            pending.removeAll()
            empty.store(true, ordering: .releasing)
        }
    }

    func append(_ tokenArray: TokenArray) {
        batches.withLock { pending in
            pending.append(tokenArray)
            if pending.count == 1 { empty.store(false, ordering: .releasing) }
        }
    }

    var isEmpty: Bool { empty.load(ordering: .acquiring) }

    var totalNumberRemaining: Int {
        batches.withLock { $0.reduce(0) { $0 + Int($1.numberRemaining) } }
    }
}
