import XCTest
@testable import iTerm2SharedARC

final class JobServerPoolTests: XCTestCase {
    private struct Attempt {
        let connection: JobServerConnection
        let allowLaunch: Bool
        let reply: (JobServerPool.Ownership?) -> Void
        var number: Int32 { connection.number }
        func close() { connection.clientDidClose(connection.client) }
    }

    private func pool(allow: Bool = true, open: @escaping (Attempt) -> Void) -> JobServerPool {
        JobServerPool(canLaunch: { allow }, makeClient: { number, _ in
            MultiServerClient(path: "/test/\(number)", executable: "/unused", maximumVersion: 4, spawn: false)
        }, open: { connection, allowLaunch, reply in
            DispatchQueue.main.async {
                open(Attempt(connection: connection, allowLaunch: allowLaunch, reply: reply))
            }
        })
    }

    func testConcurrentLaunchesShareOneAttemptAndOneConnection() {
        var attempts = [Attempt]()
        let pool = pool { attempt in
            attempts.append(attempt)
            XCTAssertTrue(attempt.allowLaunch)
            attempt.reply(.local)
        }
        let jobs = expectation(description: "Each pane gets the same connection")
        jobs.expectedFulfillmentCount = 64
        jobs.assertForOverFulfill = true
        DispatchQueue.concurrentPerform(iterations: 64) { _ in
            pool.forNewJob(on: .main) { server in
                XCTAssertTrue(server === attempts.first?.connection)
                jobs.fulfill()
            }
        }
        wait(for: [jobs], timeout: 5)
        XCTAssertEqual(attempts.count, 1)
    }

    func testInheritedServersDoNotSpendTheLaunchFailureBudget() {
        var numbers = [Int32]()
        let pool = pool { attempt in
            numbers.append(attempt.number)
            switch attempt.number {
            case 1...9: attempt.reply(.inherited)
            case 10...14: attempt.reply(nil)
            default: attempt.reply(.local)
            }
        }
        let ready = expectation(description: "Only a local daemon gets new jobs")
        pool.forNewJob(on: .main) { connection in
            XCTAssertEqual(connection?.number, 15)
            ready.fulfill()
        }
        wait(for: [ready], timeout: 5)
        XCTAssertEqual(numbers, Array(1...15))
    }

    func testRepeatedFailureStopsAndTheNextRequestCanRetry() {
        var numbers = [Int32]()
        let pool = pool { attempt in
            numbers.append(attempt.number)
            attempt.reply(numbers.count <= 6 ? nil : .local)
        }
        let failed = expectation(description: "Failure reported")
        pool.forNewJob(on: .main) { connection in
            XCTAssertNil(connection)
            failed.fulfill()
        }
        wait(for: [failed], timeout: 5)
        let connected = expectation(description: "Later retry")
        pool.forNewJob(on: .main) { connection in
            XCTAssertEqual(connection?.number, 1)
            connected.fulfill()
        }
        wait(for: [connected], timeout: 5)
        XCTAssertEqual(numbers, [1, 2, 3, 4, 5, 6, 1])
    }

    func testRestoreCannotLaunchAndConcurrentNewJobRetriesFailedAttachment() {
        var attempts = [Attempt]()
        let pool = pool { attempt in
            attempts.append(attempt)
            attempt.reply(attempt.allowLaunch ? .local : nil)
        }
        let done = expectation(description: "Restore and launch resolved")
        done.expectedFulfillmentCount = 2
        pool.unclaimed(on: 1) { children in
            XCTAssertTrue(children.isEmpty)
            done.fulfill()
        }
        pool.forNewJob(on: .main) { connection in
            XCTAssertEqual(connection?.number, 1)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(attempts.map(\.number), [1, 1])
        XCTAssertEqual(attempts.map(\.allowLaunch), [false, true])
    }

    func testOldCloseAndHandshakeCannotEvictOrCompleteItsReplacement() throws {
        var attempts = [Attempt]()
        let pool = pool { attempt in
            attempts.append(attempt)
            if attempts.count == 2 {
                attempts[0].close()
                attempts[0].reply(nil)
            }
            attempt.reply(.local)
        }
        let initial = expectation(description: "First channel")
        pool.forNewJob(on: .main) { _ in initial.fulfill() }
        wait(for: [initial], timeout: 5)
        let first = try XCTUnwrap(attempts.first)
        first.close()
        let second = expectation(description: "Replacement channel")
        pool.forNewJob(on: .main) { server in
            XCTAssertNotNil(server)
            XCTAssertFalse(server === first.connection)
            second.fulfill()
        }
        wait(for: [second], timeout: 5)
        first.close()
        let last = expectation(description: "Still using replacement")
        pool.forNewJob(on: .main) { server in
            XCTAssertTrue(server === attempts[1].connection)
            last.fulfill()
        }
        wait(for: [last], timeout: 5)
        XCTAssertEqual(attempts.map(\.number), [1, 1])
    }

    func testCancelledRestoreReturnsAnUnregisteredDescriptorForAdoption() throws {
        let handles = LaunchDescriptors()
        let (reader, _) = try handles.pipe()
        let child = try XCTUnwrap(MultiServerChild(pid: 703, launchID: 702, tty: "/dev/job",
                                                  taking: handles.release(reader), terminated: true,
                                                  queue: .main, client: nil, replay: nil))
        let pool = pool { attempt in
            attempt.connection.client(attempt.connection.client, discovered: child)
            attempt.reply(.inherited)
        }
        let id = try XCTUnwrap(MultiServerJobIdentity(socket: 9, pid: child.pid, launchID: child.launchID))
        let serial = DispatchQueue(label: "test.manager.paused")
        serial.suspend()
        let owner = MultiServerJobManager(queue: serial, pool: pool)
        let cancelled = expectation(description: "Manager relinquished its reservation")
        owner.reserve(id) { result in
            XCTAssertNil(result)
            cancelled.fulfill()
        }
        let reserved = expectation(description: "The inventory no longer contains the reserved job")
        pool.unclaimed(on: 9) { list in
            XCTAssertTrue(list.isEmpty)
            reserved.fulfill()
        }
        wait(for: [reserved], timeout: 5)
        XCTAssertFalse(owner.closeFileDescriptor())
        serial.resume()
        wait(for: [cancelled], timeout: 5)

        let adopted = expectation(description: "A new manager claims the same job")
        let replacement = MultiServerJobManager(queue: serial, pool: pool)
        replacement.reserve(id) { result in
            XCTAssertEqual(result?.shouldRegister, true)
            XCTAssertEqual(replacement.fd, reader)
            XCTAssertFalse(replacement.isSessionRestorationPossible)
            adopted.fulfill()
        }
        wait(for: [adopted], timeout: 5)
        XCTAssertTrue(replacement.closeFileDescriptor())
        XCTAssertEqual(child.fd, -1)
    }

    @MainActor
    func testAbandonedPaneReturnsItsReservationAndOnlyOneAdopterCanClaimIt() throws {
        let handles = LaunchDescriptors()
        let (reader, _) = try handles.pipe()
        let child = try XCTUnwrap(MultiServerChild(pid: 87, launchID: 99, tty: "/dev/test",
                                                  taking: handles.release(reader), terminated: true,
                                                  queue: .main, client: nil, replay: nil))
        let pool = pool(allow: false) { attempt in
            attempt.connection.client(attempt.connection.client, discovered: child)
            attempt.reply(.inherited)
        }
        let identity = try XCTUnwrap(MultiServerJobIdentity(socket: 7, pid: 87, launchID: 99))
        let make = { (queue: DispatchQueue) -> MultiServerJobManager? in
            MultiServerJobManager(queue: queue, pool: pool)
        }
        var held: iTermPartialAttachment?
        func reserve() -> iTermPartialAttachment? {
            let done = expectation(description: "Resolved adoption")
            var received: iTermPartialAttachment?
            OrphanServerAdopter.reserve(.shared(identity), makeManager: make) { result in
                XCTAssertTrue(Thread.isMainThread)
                received = result
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
            return received
        }
        held = reserve()
        XCTAssertEqual(held?.jobManager.fd, reader)
        XCTAssertNil(reserve())
        held = nil
        XCTAssertEqual(child.fd, reader)
        let adopted = try XCTUnwrap(reserve())
        XCTAssertEqual(adopted.jobManager.fd, reader)
        XCTAssertNil(reserve())
        XCTAssertTrue(adopted.jobManager.closeFileDescriptor())
        XCTAssertEqual(child.fd, -1)
    }

    func testAStaleClaimLeavesExactlyOneWinnerAndNoOrphan() throws {
        let pipes = LaunchDescriptors()
        let (fd, _) = try pipes.pipe()
        let child = try XCTUnwrap(MultiServerChild(pid: 123, launchID: 45, tty: "/dev/test",
                                                  taking: pipes.release(fd), terminated: true,
                                                  queue: .main, client: nil, replay: nil))
        var attempts = 0
        let pool = pool(allow: false) { attempt in
            attempts += 1
            XCTAssertFalse(attempt.allowLaunch)
            let connection = attempt.connection
            connection.client(connection.client, discovered: child)
            attempt.reply(.inherited)
        }
        let correct = try XCTUnwrap(MultiServerJobIdentity(socket: 2, pid: 123, launchID: 45))
        let stale = try XCTUnwrap(MultiServerJobIdentity(socket: 2, pid: 123, launchID: 44))
        let checked = expectation(description: "All lookups finished")
        checked.expectedFulfillmentCount = 5
        pool.forNewJob(on: .main) { server in
            XCTAssertNil(server)
            checked.fulfill()
        }
        pool.claim(stale, on: .main) { _, received in
            XCTAssertNil(received)
            checked.fulfill()
        }
        pool.claim(correct, on: .main) { _, received in
            XCTAssertTrue(received === child)
            checked.fulfill()
        }
        pool.claim(correct, on: .main) { _, received in
            XCTAssertNil(received)
            checked.fulfill()
        }
        pool.unclaimed(on: 2) { remaining in
            XCTAssertTrue(remaining.isEmpty)
            checked.fulfill()
        }
        wait(for: [checked], timeout: 5)
        XCTAssertEqual(attempts, 1)
    }
}
