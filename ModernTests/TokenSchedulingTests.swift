import XCTest
@testable import iTerm2SharedARC

/// Probe the real terminal mutation queue. Counting visits rather than timing
/// them keeps the fairness checks independent of CPU speed and ASan overhead.
final class TokenSchedulingTests: XCTestCase {
    private let queue = iTermGCD.mutationQueue()

    private final class Pane: NSObject, TokenExecutorDelegate {
        let executor = TokenExecutor(VT100Terminal(), slownessDetector: SlownessDetector(),
                                     queue: iTermGCD.mutationQueue())
        var paused = false
        var checks = 0
        var visited = 0
        var bytes = 0
        var updates = [Int]()
        var onVisit: (() -> Void)?

        override init() {
            super.init()
            executor.delegate = self
        }

        func tokenExecutorShouldQueueTokens() -> Bool {
            checks += 1
            return paused
        }
        func tokenExecutorShouldDiscard(token: VT100Token, highPriority: Bool) -> Bool {
            visited += 1
            onVisit?()
            return true
        }
        func tokenExecutorDidExecute(lengthTotal: Int, lengthExcludingInBandSignaling: Int, throughput: Int) {
            bytes += lengthTotal
            updates.append(lengthTotal)
        }
        func tokenExecutorCursorCoordString() -> NSString { "" }
        func tokenExecutorSync() {}
        func tokenExecutorHandleSideEffectFlags(_ flags: Int64) {}
        func tokenExecutorWillExecuteTokens() {}
    }

    private func onMutationQueue(_ body: @escaping () -> Void) {
        let completed = expectation(description: "mutation turn")
        queue.async {
            body()
            completed.fulfill()
        }
        wait(for: [completed], timeout: 10)
    }

    private func controls(_ count: Int) -> TokenArray {
        var vector = CVector()
        CVectorCreate(&vector, Int32(count))
        let token = VT100Token()
        token.type = VT100CSI_SET_MODIFIERS
        for _ in 0..<count { CVectorAppendVT100Token(&vector, token) }
        return TokenArray(vector, lengthTotal: count, lengthExcludingInBandSignaling: count, permit: nil)
    }

    func testActivityPublishesInteractiveBytesImmediatelyAndLimitsContinuousUpdates() {
        let start = DispatchTime(uptimeNanoseconds: 10_000)
        var activity = TokenActivity()
        activity.record(.init(total: 3, excludingInBandSignaling: 1), moreInputPending: false, at: start)
        let first = activity.take(at: start)
        XCTAssertEqual(first?.total, 3)
        XCTAssertEqual(first?.excludingInBandSignaling, 1)
        let frame = start + TokenActivity.interval
        for i in 1...8 {
            let now = start + .milliseconds(i)
            activity.record(.init(total: 8192, excludingInBandSignaling: i), moreInputPending: false, at: now)
            XCTAssertNil(activity.take(at: now))
            XCTAssertEqual(activity.deadline, frame)
        }
        let last = activity.take(at: frame)
        XCTAssertEqual(last?.total, 8 * 8192)
        XCTAssertEqual(last?.excludingInBandSignaling, 36)
        XCTAssertNil(activity.take(at: frame, force: true))
    }

    func testBulkActivityJoinsTailWithoutWaitingAFrame() {
        let start = DispatchTime(uptimeNanoseconds: 10_000)
        var activity = TokenActivity()
        activity.record(.init(total: 16_384, excludingInBandSignaling: 8192), moreInputPending: true, at: start)
        XCTAssertNil(activity.take(at: start))
        let tail = start + .microseconds(100)
        activity.record(.init(total: 23, excludingInBandSignaling: 21), moreInputPending: false, at: tail)
        let update = activity.take(at: tail)
        XCTAssertEqual(update?.total, 16_407)
        XCTAssertEqual(update?.excludingInBandSignaling, 8213)
        XCTAssertNil(activity.deadline)
    }

    func testAnIncompleteNextReadCannotStrandTheLastActivityUpdate() {
        let start = DispatchTime(uptimeNanoseconds: 10_000)
        var activity = TokenActivity()
        activity.record(.init(total: 8192, excludingInBandSignaling: 0), moreInputPending: true, at: start)
        XCTAssertNil(activity.take(at: start))
        XCTAssertEqual(activity.take(at: start + TokenActivity.quietTime)?.total, 8192)
    }

    func testContinuousBulkActivityCannotPostponeTheFirstFrameOrLoseAForcedFlush() {
        let start = DispatchTime(uptimeNanoseconds: 10_000)
        var activity = TokenActivity()
        for i in 0...83 {
            let now = start + .microseconds(i * 100)
            activity.record(.init(total: 4096, excludingInBandSignaling: 0), moreInputPending: true, at: now)
            XCTAssertNil(activity.take(at: now))
        }
        let frame = start + TokenActivity.interval
        XCTAssertEqual(activity.take(at: frame)?.total, 84 * 4096)
        activity.record(.init(total: 12, excludingInBandSignaling: 12), moreInputPending: false, at: frame)
        XCTAssertNil(activity.take(at: frame))
        XCTAssertEqual(activity.take(at: frame, force: true)?.total, 12)
        XCTAssertNil(activity.take(at: frame + TokenActivity.interval))
    }

    func testLargeControlStreamYieldsToAnotherVisiblePaneAndFinishesOnce() {
        let busy = Pane()
        let peer = Pane()
        let count = 8_192
        let stream = controls(count)
        let drained = expectation(description: "last batch executed")
        onMutationQueue {
            peer.onVisit = {
                XCTAssertGreaterThan(busy.visited, 0)
                XCTAssertLessThan(busy.visited, count)
                XCTAssertEqual(busy.bytes, 0)
            }
            busy.executor.enqueue(stream, injected: false)
            peer.executor.enqueue(self.controls(1), injected: false)
            busy.executor.whenInputDrained { drained.fulfill() }
        }
        wait(for: [drained], timeout: 10)
        onMutationQueue {
            XCTAssertEqual(peer.visited, 1)
            XCTAssertEqual(busy.visited, count)
            XCTAssertEqual(busy.bytes, count)
            XCTAssertEqual(busy.updates.last, count)
            XCTAssertEqual(peer.updates, [1])
        }
    }

    func testBlockedBurstPostsOneTurnAndResumesWithoutNewInput() {
        let pane = Pane()
        let drained = expectation(description: "resumed pane")
        onMutationQueue {
            pane.paused = true
            for _ in 0..<40 { pane.executor.enqueue(self.controls(1), injected: false) }
            pane.executor.whenInputDrained { drained.fulfill() }
        }
        onMutationQueue {
            XCTAssertEqual(pane.visited, 0)
            XCTAssertEqual(pane.checks, 1)
            pane.paused = false
            pane.executor.schedule()
        }
        wait(for: [drained], timeout: 10)
        onMutationQueue {
            XCTAssertEqual(pane.visited, 40)
            XCTAssertEqual(pane.bytes, 40)
        }
    }

    func testReplacingATimedOutCheckpointKeepsExitCallbacksInOrder() {
        let pane = Pane()
        let drained = expectation(description: "checkpoint after both task exits")
        var seen = [String]()
        onMutationQueue {
            pane.paused = true
            pane.executor.enqueue(self.controls(2), injected: false)
            pane.executor.whenPTYClosed { seen.append("previous") }
            pane.executor.whenInputDrained { XCTFail("Superseded checkpoint") }
            pane.executor.whenPTYClosed { seen.append("current") }
            pane.executor.whenInputDrained {
                XCTAssertEqual(seen, ["previous", "current"])
                drained.fulfill()
            }
        }
        onMutationQueue {
            pane.paused = false
            pane.executor.schedule()
        }
        withExtendedLifetime(pane) { wait(for: [drained], timeout: 10) }
    }

    func testTextCoalescingBoundsEachGangAndAccountsForLargerChannelReads() {
        let queue = TwoTierTokenQueue()
        let lengths = [32, 32, 32, 96, 4]
        for length in lengths {
            var vector = CVector()
            CVectorCreate(&vector, 1)
            let token = VT100Token()
            token.type = VT100_ASCIISTRING
            CVectorAppendVT100Token(&vector, token)
            let array = TokenArray(vector, lengthTotal: length * 1024,
                                   lengthExcludingInBandSignaling: length, permit: nil)
            queue.addTokens(array, highPriority: false)
        }
        var counts = [Int]()
        let executed = queue.enumerateTokenArrayGroups { group, _ in
            counts.append(group.peek?.subtokens?.count ?? 0)
            XCTAssertFalse(group.consume())
            return true
        }
        XCTAssertEqual(counts, [2, 1, 1, 1])
        XCTAssertEqual(executed.total, lengths.reduce(0, +) * 1024)
        XCTAssertEqual(executed.excludingInBandSignaling, lengths.reduce(0, +))
        XCTAssertTrue(queue.isEmpty)
    }

    func testHighPriorityWorkArrivingInsideATurnDoesNotNeedAnotherRead() {
        let pane = Pane()
        let drained = expectation(description: "scheduled reentrantly")
        let extra = controls(2)
        var visits = [Int]()
        onMutationQueue { [pane] in
            pane.onVisit = { [weak pane] in
                guard let pane, pane.visited == 1 else { return }
                pane.executor.scheduleHighPriorityTask { [weak pane] in
                    guard let pane else { return }
                    visits.append(pane.visited)
                    pane.executor.enqueue(extra, injected: true)
                }
            }
            pane.executor.enqueue(self.controls(3), injected: false)
            pane.executor.whenInputDrained { drained.fulfill() }
        }
        wait(for: [drained], timeout: 10)
        onMutationQueue {
            XCTAssertEqual(visits, [1])
            XCTAssertEqual(pane.visited, 5)
            XCTAssertEqual(pane.bytes, 5)
        }
    }

    func testReplacingQueueDuringExecutionDoesNotConsumeReplacement() {
        let tokens = TwoTierTokenQueue()
        let replacement = controls(2)
        tokens.addTokens(controls(1), highPriority: false)
        _ = tokens.enumerateTokenArrayGroups { group, _ in
            tokens.removeAll()
            tokens.addTokens(replacement, highPriority: false)
            XCTAssertFalse(group.consume())
            return false
        }
        XCTAssertFalse(tokens.isEmpty)
        let executed = tokens.enumerateTokenArrayGroups { group, _ in
            XCTAssertTrue(group.arrays.first === replacement)
            while group.consume() {}
            return true
        }
        XCTAssertEqual(executed.total, 2)
        XCTAssertTrue(tokens.isEmpty)
    }
}
