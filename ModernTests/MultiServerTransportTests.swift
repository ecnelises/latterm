import Darwin
import XCTest
@testable import iTerm2SharedARC

final class MultiServerTransportTests: XCTestCase {
    private let queue = DispatchQueue(label: "Latterm tests.control")
    private let handoffs = SessionHandoffWrites()

    @MainActor
    func testHandoffWaitsForEachMatchingReceiptEvenAfterThePipeDrains() throws {
        let pipes = LaunchDescriptors()
        let (fromClient, toServer) = try pipes.pipe()
        let client = MultiServerTransport(queue: queue, handoffs: handoffs)
        defer { queue.sync { client.close() } }
        queue.sync {
            XCTAssertTrue(client.installWriter(taking: pipes.release(toServer)))
            for launchID: UInt64 in [9, 21] {
                XCTAssertTrue(client.expectReceipt(pid: 7, launchID: launchID))
                XCTAssertFalse(client.expectReceipt(pid: 7, launchID: launchID))
                client.send(Data([UInt8(launchID)]), handoff: false) { XCTAssertTrue($0) }
            }
        }
        XCTAssertEqual(try drain(fromClient, count: 2), Data([9, 21]))
        queue.sync {
            XCTAssertFalse(client.receiveReceipt(pid: 8, launchID: 9, accepted: true))
            XCTAssertFalse(client.receiveReceipt(pid: 7, launchID: 11, accepted: true))
            XCTAssertTrue(client.receiveReceipt(pid: 7, launchID: 21, accepted: true))
            XCTAssertFalse(client.receiveReceipt(pid: 7, launchID: 21, accepted: true))
        }
        let done = expectation(description: "both jobs acknowledged")
        XCTAssertTrue(handoffs.waitIfNeeded { ok in
            XCTAssertTrue(ok)
            done.fulfill()
        })
        queue.sync {
            XCTAssertTrue(client.receiveReceipt(pid: 7, launchID: 9, accepted: true))
        }
        wait(for: [done], timeout: 5)
        XCTAssertFalse(handoffs.waitIfNeeded { _ in XCTFail("Already acknowledged") })
    }

    @MainActor
    func testDisconnectAndRefusalReleasePendingReceipts() throws {
        let pipes = LaunchDescriptors()
        let (_, toServer) = try pipes.pipe()
        let client = MultiServerTransport(queue: queue, handoffs: handoffs)
        queue.sync {
            XCTAssertTrue(client.installWriter(taking: pipes.release(toServer)))
            XCTAssertTrue(client.expectReceipt(pid: 1, launchID: 2))
            XCTAssertTrue(client.expectReceipt(pid: 1, launchID: 3))
            XCTAssertTrue(client.receiveReceipt(pid: 1, launchID: 2, accepted: false))
            client.close()
            XCTAssertFalse(client.receiveReceipt(pid: 1, launchID: 3, accepted: true))
        }
        XCTAssertFalse(handoffs.waitIfNeeded { _ in XCTFail("Connection already closed") })
    }

    private func drain(_ fd: Int32, count: Int) throws -> Data {
        let deadline = ContinuousClock.now + .seconds(15)
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while bytes.count < count {
            guard ContinuousClock.now < deadline else { throw POSIXError(.ETIMEDOUT) }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let result = poll(&pfd, 1, 1000)
            if result < 0 && errno != EINTR { throw ProcessSpawn.error(errno) }
            guard result > 0 else { continue }
            let n = Darwin.read(fd, &buffer, min(buffer.count, count - bytes.count))
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw POSIXError(.EPIPE) }
            bytes.append(contentsOf: buffer.prefix(n))
        }
        return bytes
    }

    @MainActor
    func testHandoffFollowsPartialLaunchAndPrecedesReentrantWrite() throws {
        let pipes = LaunchDescriptors()
        let (fromClient, toServer) = try pipes.pipe()
        let client = MultiServerTransport(queue: queue, handoffs: handoffs)
        defer { queue.sync { client.close() } }
        let payload = Data((0..<(1024 * 1024 + 37)).map { UInt8(truncatingIfNeeded: $0) })
        let handoff = Data("handoff".utf8)
        let last = Data("wait".utf8)
        var order = [Int]()
        queue.sync {
            XCTAssertTrue(client.installWriter(taking: pipes.release(toServer)))
            client.send(payload, handoff: false) { ok in
                XCTAssertTrue(ok)
                order.append(1)
                client.send(last, handoff: false) { ok in
                    XCTAssertTrue(ok)
                    order.append(3)
                }
            }
            client.send(handoff, handoff: true) { ok in
                XCTAssertTrue(ok)
                order.append(2)
            }
            XCTAssertTrue(order.isEmpty)
        }
        let done = expectation(description: "handoff drained")
        XCTAssertTrue(handoffs.waitIfNeeded(deadline: .now() + 15) { drained in
            XCTAssertTrue(drained)
            done.fulfill()
        })
        let expected = payload + handoff + last
        let received = try drain(fromClient, count: expected.count)
        XCTAssertTrue(received == expected)
        wait(for: [done], timeout: 15)
        queue.sync { XCTAssertEqual(order, [1, 2, 3]) }
        XCTAssertFalse(handoffs.waitIfNeeded { _ in XCTFail("Already drained") })
    }

    @MainActor
    func testIdleHandoffCompletesInlineWithoutDeferringQuit() throws {
        let pipes = LaunchDescriptors()
        let (fromClient, toServer) = try pipes.pipe()
        let client = MultiServerTransport(queue: queue, handoffs: handoffs)
        queue.sync {
            XCTAssertTrue(client.installWriter(taking: pipes.release(toServer)))
            var result: Bool?
            client.send(Data([7]), handoff: true) { result = $0 }
            XCTAssertEqual(result, true)
            client.close()
        }
        XCTAssertFalse(handoffs.waitIfNeeded { _ in XCTFail("Already drained") })
        XCTAssertEqual(try drain(fromClient, count: 1), Data([7]))
    }

    @MainActor
    func testDisconnectFailsBlockedWritesExactlyOnceAndReleasesQuit() throws {
        let pipes = LaunchDescriptors()
        let (fromClient, toServer) = try pipes.pipe()
        let client = MultiServerTransport(queue: queue, handoffs: handoffs)
        let done = expectation(description: "write failure")
        done.expectedFulfillmentCount = 3
        done.assertForOverFulfill = true
        queue.sync {
            XCTAssertTrue(client.installWriter(taking: pipes.release(toServer)))
            for count in [1024 * 1024, 5, 6] {
                client.send(Data(repeating: 7, count: count), handoff: count == 5) { ok in
                    XCTAssertFalse(ok)
                    done.fulfill()
                }
            }
            close(pipes.release(fromClient))
        }
        wait(for: [done], timeout: 10)
        queue.sync {
            XCTAssertEqual(client.writeFD, -1)
            client.close()
            client.close()
        }
        XCTAssertFalse(handoffs.waitIfNeeded { _ in XCTFail("Failed request still pending") })
    }

    @MainActor
    func testClosingBothSourcesDuringPendingIOIsIdempotent() throws {
        let pipes = LaunchDescriptors()
        let (fromServer, _) = try pipes.pipe()
        let (_, toServer) = try pipes.pipe()
        let client = MultiServerTransport(queue: queue, handoffs: handoffs)
        queue.sync {
            XCTAssertTrue(client.installReader(taking: pipes.release(fromServer)))
            XCTAssertTrue(client.installWriter(taking: pipes.release(toServer)))
            var events = [String]()
            client.receive(MultiServerFrame()) { status in
                XCTAssertEqual(status, .closed)
                events.append("read")
                client.close()
            }
            client.send(Data(repeating: 8, count: 1024 * 1024), handoff: true) { ok in
                XCTAssertFalse(ok)
                events.append("write")
                client.send(Data([0]), handoff: true) { success in
                    XCTAssertFalse(success)
                    events.append("retry")
                }
            }
            client.close()
            client.close()
            XCTAssertEqual(events, ["write", "retry", "read"])
        }
        XCTAssertFalse(handoffs.waitIfNeeded { _ in XCTFail("Cancelled request still pending") })
    }

    @MainActor
    func testDeadlineRepliesOnceEvenWhenWritesFinishLater() {
        let ticket = handoffs.begin()
        let expired = expectation(description: "timed out")
        var replies = [Bool]()
        XCTAssertTrue(handoffs.waitIfNeeded(deadline: .now()) { drained in
            replies.append(drained)
            expired.fulfill()
        })
        wait(for: [expired], timeout: 5)
        let drained = expectation(description: "late completion")
        XCTAssertTrue(handoffs.waitIfNeeded { success in
            XCTAssertTrue(success)
            drained.fulfill()
        })
        ticket.finish()
        ticket.finish()
        wait(for: [drained], timeout: 5)
        XCTAssertEqual(replies, [false])
    }
}
