//
//  TwoTierTokenQueueTests.swift
//  iTerm2
//
//  The reader thread adds tokens while the mutation queue checks for and
//  executes them, so the queue's first access can come from two threads at
//  once. It used to initialize its storage lazily, which is not thread safe:
//  each racing thread could build its own storage and tokens added to the
//  losing one were silently lost.
//

import XCTest
@testable import iTerm2SharedARC

final class TwoTierTokenQueueTests: XCTestCase {
    func testSideEffectFlagsReportPreviousBitsAndReset() {
        let queue = iTermTaskQueue()
        XCTAssertEqual(queue.setFlag(1), 0)
        XCTAssertEqual(queue.setFlag(1), 1)
        XCTAssertEqual(queue.setFlag(2), 1)
        XCTAssertEqual(queue.resetFlags(), 3)
        XCTAssertEqual(queue.setFlag(2), 0)
    }

    func testTasksEnqueuedWhileDrainingStayInOrder() {
        let queue = iTermTaskQueue()
        var seen: [Int] = []
        queue.appendTasks([{ seen.append(1) }, { seen.append(2) }])
        queue.dequeue()?()
        queue.append { seen.append(3) }
        XCTAssertEqual(queue.count, 2)
        while let task = queue.dequeue() { task() }
        XCTAssertEqual(seen, [1, 2, 3])
        XCTAssertEqual(queue.count, 0)
    }

    func testCoalescedReadConsumesEveryTokenExactlyOnce() {
        let queue = TwoTierTokenQueue()
        let tokens = (0..<3).map { _ in VT100Token() }
        for token in tokens {
            token.type = VT100_ASCIISTRING
        }
        let first = makeTokenArray(Array(tokens.prefix(2)))
        let second = makeTokenArray([tokens[2]])
        queue.addTokens(first, highPriority: false)
        queue.addTokens(second, highPriority: false)

        var executed = [VT100Token]()
        let bytes = queue.enumerateTokenArrayGroups { group, _ in
            guard let gang = group.peek, let subtokens = gang.subtokens else {
                XCTFail("Expected a gang containing the queued ASCII tokens")
                return false
            }
            executed.append(contentsOf: subtokens)
            XCTAssertFalse(group.consume())
            return true
        }

        XCTAssertEqual(executed.map(ObjectIdentifier.init), tokens.map(ObjectIdentifier.init))
        XCTAssertEqual(first.numberRemaining, 0)
        XCTAssertEqual(second.numberRemaining, 0)
        XCTAssertTrue(queue.isEmpty)
        XCTAssertEqual(bytes.total, 6)
        XCTAssertEqual(bytes.excludingInBandSignaling, 3)
    }

    func testByteCountsFollowCompletionAcrossPreemption() {
        let queue = TwoTierTokenQueue()
        let controls = (0..<2).map { _ -> VT100Token in
            let token = VT100Token()
            token.type = VT100CSI_SET_MODIFIERS
            return token
        }
        queue.addTokens(makeTokenArray(controls), highPriority: false)

        let partial = queue.enumerateTokenArrayGroups { group, _ in
            XCTAssertTrue(group.consume())
            return false
        }
        XCTAssertEqual(partial.total, 0)
        XCTAssertEqual(partial.excludingInBandSignaling, 0)

        queue.addTokens(makeTokenArray([controls[0]]), highPriority: true)
        for (priority, size) in [(0, 1), (1, 2)] {
            let completed = queue.enumerateTokenArrayGroups { group, actualPriority in
                XCTAssertEqual(actualPriority, priority)
                XCTAssertFalse(group.consume())
                return false
            }
            XCTAssertEqual(completed.total, 2 * size)
            XCTAssertEqual(completed.excludingInBandSignaling, size)
        }
        XCTAssertTrue(queue.isEmpty)
    }

    private func makeTokenArray(_ tokens: [VT100Token]) -> TokenArray {
        var vector = CVector()
        CVectorCreate(&vector, Int32(tokens.count))
        for token in tokens {
            CVectorAppendVT100Token(&vector, token)
        }
        return TokenArray(vector, lengthTotal: tokens.count * 2,
                          lengthExcludingInBandSignaling: tokens.count, semaphore: nil)
    }

    private func makeTokenArray() -> TokenArray {
        var vector = CVector()
        CVectorCreate(&vector, 1)
        let token = VT100Token()
        token.type = VT100CSI_SET_MODIFIERS
        CVectorAppendVT100Token(&vector, token)
        return TokenArray(vector, lengthTotal: 1, lengthExcludingInBandSignaling: 1, semaphore: nil)
    }

    func testTokensAddedDuringFirstAccessAreNotLost() {
        // Each iteration races the first read against the first append on a fresh
        // queue. A correct queue never loses the token, however the race goes.
        let reader = DispatchQueue(label: "TwoTierTokenQueueTests.reader", qos: .userInitiated)
        let adder = DispatchQueue(label: "TwoTierTokenQueueTests.adder", qos: .userInitiated)
        var lost = 0
        for _ in 0..<5000 {
            let queue = TwoTierTokenQueue()
            let tokenArray = makeTokenArray()
            let start = DispatchSemaphore(value: 0)
            let group = DispatchGroup()
            reader.async(group: group) {
                start.wait()
                _ = queue.isEmpty
            }
            adder.async(group: group) {
                start.wait()
                queue.addTokens(tokenArray, highPriority: false)
            }
            start.signal()
            start.signal()
            group.wait()
            if queue.isEmpty {
                lost += 1
            }
        }
        XCTAssertEqual(lost, 0, "Tokens added while the queue was first being read were lost")
    }
}
