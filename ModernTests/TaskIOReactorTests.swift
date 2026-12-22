import XCTest
@testable import iTerm2SharedARC

final class TaskIOReactorTests: XCTestCase {
    private final class Job: NSObject, iTermTask {
        var onFileDescriptor: (() -> Int32)?
        var fd: Int32 { onFileDescriptor?() ?? descriptor }
        let descriptor: Int32
        let pid: pid_t = -1
        let pidToWaitOn: pid_t = -1
        var coprocess: Coprocess! {
            didSet { if oldValue !== coprocess { oldValue?.terminate() } }
        }
        var hasCoprocess: Bool { coprocess != nil }
        var pendingOutput: MultiServerReplay!
        var hasPendingOutput = false
        var wantsRead = true
        var wantsWrite = false
        var writeBufferHasRoom = true
        var hasBrokenPipe = false
        var sshIntegrationActive = false
        var onRead: (() -> Void)?
        var readCount = 0
        var writeCount = 0
        var received = Data()

        init(_ fd: Int32) { self.descriptor = fd }
        func processRead() { readCount += 1; onRead?() }
        func processWrite() { writeCount += 1 }
        func brokenPipe() { hasBrokenPipe = true }
        func write(_ data: Data!, coprocess: Bool) { received.append(data) }
        func didRegister() {}
    }

    private func pair() throws -> (Int32, Int32) {
        var fds: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw POSIXError(.EMFILE) }
        for fd in fds {
            addTeardownBlock { close(fd) }
            XCTAssertEqual(fcntl(fd, F_SETFL, O_NONBLOCK), 0)
        }
        return (fds[0], fds[1])
    }

    private func send(_ data: Data, to fd: Int32) {
        XCTAssertEqual(data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }, data.count)
    }

    func testReplacementDoesNotReceiveReadinessFromThePreviousOwner() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (first, firstPeer) = try pair()
        let (oldFD, oldPeer) = try pair()
        let (newFD, newPeer) = try pair()
        let current = Job(first)
        let retired = Job(oldFD)
        let replacement = Job(oldFD)
        loop.register(current)
        loop.register(retired)
        current.onRead = { [unowned loop] in
            loop.deregister(retired)
            XCTAssertEqual(dup2(newFD, oldFD), oldFD)
            loop.register(replacement)
        }
        send(Data([1]), to: firstPeer)
        send(Data([2]), to: oldPeer)
        loop.runOnce(timeout: 0)
        XCTAssertEqual(current.readCount, 1)
        XCTAssertEqual(retired.readCount, 0)
        XCTAssertEqual(replacement.readCount, 0)
        loop.deregister(current)
        send(Data([3]), to: newPeer)
        loop.runOnce(timeout: 0)
        XCTAssertEqual(replacement.readCount, 1)
        loop.deregister(replacement)
    }

    func testStaleInvalidDescriptorDoesNotRemoveNewRegistrationForTheSameTask() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (fd, peer) = try pair()
        let task = Job(fd)
        loop.register(task)
        task.onFileDescriptor = { [unowned loop, unowned task] in
            task.onFileDescriptor = nil
            loop.deregister(task)
            loop.register(task)
            return -1
        }
        loop.runOnce(timeout: 0)
        send(Data([5]), to: peer)
        loop.runOnce(timeout: 0)
        XCTAssertEqual(task.readCount, 1)
        loop.deregister(task)
    }

    func testReadCanCancelItsOwnWriteAndDuplicateRegistration() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (fd, peer) = try pair()
        let task = Job(fd)
        task.wantsWrite = true
        task.onRead = { [unowned loop, unowned task] in loop.deregister(task) }
        loop.register(task)
        loop.register(task)
        send(Data([4]), to: peer)
        loop.runOnce(timeout: 0)
        loop.runOnce(timeout: 0)
        XCTAssertEqual(task.readCount, 1)
        XCTAssertEqual(task.writeCount, 0)
    }

    func testPausedReplayYieldsToLivePanesAndResumesBeforeItsWrites() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (first, _) = try pair()
        let (other, peer) = try pair()
        let replay = Job(first)
        replay.hasPendingOutput = true
        replay.wantsRead = false
        replay.wantsWrite = true
        let live = Job(other)
        loop.register(replay)
        loop.register(live)
        send(Data([7]), to: peer)
        loop.runOnce(timeout: 0)
        XCTAssertEqual(live.readCount, 1)
        XCTAssertEqual(replay.readCount, 0)
        replay.wantsRead = true
        loop.runOnce(timeout: 0)
        XCTAssertEqual(live.readCount, 2)
        XCTAssertEqual(replay.readCount, 1)
        XCTAssertEqual(replay.writeCount, 0)
        replay.hasPendingOutput = false
        loop.runOnce(timeout: 0)
        XCTAssertEqual(replay.writeCount, 1)
    }

    func testCoprocessYieldsAtExactBlockBoundaryAndRespectsBackpressure() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (terminal, _) = try pair()
        let (input, inputPeer) = try pair()
        let (output, outputPeer) = try pair()
        let task = Job(terminal)
        let child = Coprocess(pid: 0, command: "fixture", reading: dup(input), writing: dup(output))
        task.coprocess = child
        task.writeBufferHasRoom = false
        loop.register(task)
        let block = Data(repeating: 0x5a, count: 1024)
        send(block, to: inputPeer)
        child.append(Data([9, 8]))
        loop.runOnce(timeout: 0)
        XCTAssertTrue(task.received.isEmpty)
        var bytes: [UInt8] = [0, 0]
        XCTAssertEqual(Darwin.read(outputPeer, &bytes, 2), 2)
        XCTAssertEqual(bytes, [9, 8])
        task.writeBufferHasRoom = true
        loop.runOnce(timeout: 0)
        XCTAssertEqual(task.received, block)
        XCTAssertFalse(child.eof)
        XCTAssertTrue(child.wantsRead)
        // Readiness can disappear between poll and read. This must return
        // immediately even though the peer is still open.
        XCTAssertNil(child.read())
        XCTAssertFalse(child.eof)
        shutdown(inputPeer, SHUT_WR)
        loop.runOnce(timeout: 0)
        XCTAssertNil(task.coprocess)
        XCTAssertEqual(child.readFileDescriptor, -1)
        XCTAssertEqual(child.writeFileDescriptor, -1)
        loop.deregister(task)
    }

    @MainActor
    func testPauseRequestedInsideReadWaitsForTurnAndOnlyStopsTargetTasks() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (fd, peer) = try pair()
        let (otherFD, otherPeer) = try pair()
        let job = Job(fd)
        let other = Job(otherFD)
        job.wantsWrite = true
        loop.register(job)
        loop.register(other)
        let ready = expectation(description: "reader stopped")
        var pause: TaskNotifier.Pause?
        var completedTurn = false
        job.onRead = { [unowned loop, unowned job] in
            job.onRead = nil
            pause = loop.pause([ObjectIdentifier(job)]) {
                XCTAssertTrue(completedTurn)
                ready.fulfill()
            }
        }
        send(Data([1]), to: peer)
        send(Data([2]), to: otherPeer)
        loop.runOnce(timeout: 0)
        completedTurn = true
        XCTAssertEqual(job.writeCount, 1)
        let hold = try XCTUnwrap(pause)
        XCTAssertNil(loop.pause([ObjectIdentifier(other)]) { XCTFail("Nested pause") })
        loop.runOnce(timeout: 0)
        wait(for: [ready], timeout: 5)
        job.hasPendingOutput = true
        loop.runOnce(timeout: 0)
        XCTAssertEqual(job.readCount, 1)
        XCTAssertEqual(job.writeCount, 1)
        XCTAssertEqual(other.readCount, 3)
        hold.resume()
        XCTAssertFalse(hold.isCurrent)
        loop.runOnce(timeout: 0)
        XCTAssertEqual(job.readCount, 2)
    }

    @MainActor
    func testCanceledPauseCannotSignalOrReleaseItsReplacement() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (fd, _) = try pair()
        let job = Job(fd)
        let target: Set = [ObjectIdentifier(job)]
        XCTAssertNil(loop.pause(target) { XCTFail("Unregistered job") })
        loop.register(job)
        let old = try XCTUnwrap(loop.pause(target) { XCTFail("Canceled") })
        loop.runOnce(timeout: 0)
        old.resume()
        let ready = expectation(description: "new pause")
        let current = try XCTUnwrap(loop.pause(target) { ready.fulfill() })
        old.resume()
        loop.runOnce(timeout: 0)
        wait(for: [ready], timeout: 5)
        XCTAssertTrue(current.isCurrent)
        loop.deregister(job)
        loop.register(job)
        XCTAssertFalse(current.isCurrent)
        current.resume()
    }

    @MainActor
    func testCheckpointWaitsForEveryDrainAndFailureRestartsReadsBeforeReporting() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (a, peer) = try pair()
        let (b, _) = try pair()
        let jobs = [Job(a), Job(b)]
        jobs.forEach(loop.register)
        send(Data([1]), to: peer)
        var callbacks = [@MainActor (Bool) -> Void]()
        let draining = expectation(description: "both drains started")
        draining.expectedFulfillmentCount = 2
        let inputs = jobs.map { job in
            SessionHandoffBarrier.Input(task: ObjectIdentifier(job)) { callback in
                callbacks.append(callback)
                draining.fulfill()
            }
        }
        let barrier = SessionHandoffBarrier()
        var results = [Bool]()
        barrier.start(inputs: inputs, notifier: loop) { result in
            results.append(result)
            loop.runOnce(timeout: 0)
            XCTAssertEqual(jobs[0].readCount, 1)
        }
        loop.runOnce(timeout: 0)
        wait(for: [draining], timeout: 5)
        guard callbacks.count == 2 else { return XCTFail("Missing drains") }
        callbacks[0](true)
        callbacks[0](true)
        XCTAssertTrue(results.isEmpty)
        XCTAssertEqual(jobs[0].readCount, 0)
        barrier.expire()
        callbacks[1](true)
        XCTAssertEqual(results, [false])
        XCTAssertFalse(barrier.isCurrent)
    }

    @MainActor
    func testSuccessfulDrainKeepsIOStoppedUntilExplicitRelease() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (fd, peer) = try pair()
        let job = Job(fd)
        loop.register(job)
        let barrier = SessionHandoffBarrier()
        let ready = expectation(description: "input applied")
        let input = SessionHandoffBarrier.Input(task: ObjectIdentifier(job)) { $0(true) }
        barrier.start(inputs: [input], notifier: loop) { result in
            XCTAssertTrue(result)
            ready.fulfill()
        }
        send(Data([1]), to: peer)
        loop.runOnce(timeout: 0)
        wait(for: [ready], timeout: 5)
        barrier.expire()
        loop.runOnce(timeout: 0)
        XCTAssertTrue(barrier.isCurrent)
        XCTAssertEqual(job.readCount, 0)
        barrier.cancel()
        loop.runOnce(timeout: 0)
        XCTAssertEqual(job.readCount, 1)
    }

    @MainActor
    func testRejectedCheckpointReleasesReaderBeforeShowingTheAlert() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (fd, peer) = try pair()
        let job = Job(fd)
        loop.register(job)
        let identity = try XCTUnwrap(MultiServerJobIdentity(socket: 1, pid: 41, launchID: 17))
        let target = try XCTUnwrap(SessionHandoff([
            try XCTUnwrap(SessionHandoff.Job(guid: "a", identifier: identity.restorationIdentifier, window: "main"))
        ]))
        let input = SessionHandoffBarrier.Input(task: ObjectIdentifier(job)) { $0(true) }
        let request = SessionHandoffController()
        let reported = expectation(description: "save failed")
        request.begin(capture: { target }, confirm: { true }, save: { complete in
            request.prepare(inputs: [input], notifier: loop) { ready in
                XCTAssertTrue(ready)
                loop.runOnce(timeout: 0)
                XCTAssertEqual(job.readCount, 0)
                complete(nil)
            }
        }, terminate: { XCTFail("Checkpoint rejected") }, report: { failure in
            XCTAssertEqual(failure, .save)
            loop.runOnce(timeout: 0)
            XCTAssertEqual(job.readCount, 1)
            reported.fulfill()
        })
        send(Data([1]), to: peer)
        loop.runOnce(timeout: 0)
        wait(for: [reported], timeout: 5)
        XCTAssertFalse(request.active)
    }

    func testHangupWithQueuedWriteWaitsForReadCapacityAndKeepsTheTail() throws {
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let (fd, peer) = try pair()
        let job = Job(fd)
        job.wantsRead = false
        job.wantsWrite = true
        loop.register(job)
        send(Data([42]), to: peer)
        XCTAssertEqual(shutdown(peer, SHUT_RDWR), 0)
        loop.runOnce(timeout: 0)
        XCTAssertFalse(job.hasBrokenPipe)
        XCTAssertEqual(job.readCount, 0)
        job.wantsRead = true
        var tail: UInt8 = 0
        job.onRead = { XCTAssertEqual(Darwin.read(fd, &tail, 1), 1) }
        loop.runOnce(timeout: 0)
        XCTAssertEqual(tail, 42)
        XCTAssertEqual(job.readCount, 1)
    }

    func testDescriptorAboveSelectLimit() throws {
        let (fd, peer) = try pair()
        let high = fcntl(fd, F_DUPFD_CLOEXEC, 1100)
        guard high >= 0 else { throw XCTSkip("Process descriptor limit does not permit a high descriptor") }
        defer { close(high) }
        let loop = TaskNotifier(wakeup: -1, signal: {})
        let task = Job(high)
        loop.register(task)
        send(Data([0xa1]), to: peer)
        loop.runOnce(timeout: 0)
        XCTAssertEqual(task.readCount, 1)
        loop.deregister(task)
    }
}
