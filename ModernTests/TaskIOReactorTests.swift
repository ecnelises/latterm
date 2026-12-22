import XCTest
@testable import iTerm2SharedARC

final class TaskIOReactorTests: XCTestCase {
    private final class Job: NSObject, iTermTask {
        var onFileDescriptor: (() -> Int32)?
        var fd: Int32 { onFileDescriptor?() ?? descriptor }
        let descriptor: Int32
        let pid: pid_t = -1
        let pidToWaitOn: pid_t = -1
        var coprocess: Coprocess!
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
        let child = Coprocess()
        child.pid = 0 // No real process or signal target.
        child.inputFd = input
        child.outputFd = output
        task.coprocess = child
        task.writeBufferHasRoom = false
        loop.register(task)
        let block = Data(repeating: 0x5a, count: 1024)
        send(block, to: inputPeer)
        child.outputBuffer.append(Data([9, 8]))
        loop.runOnce(timeout: 0)
        XCTAssertTrue(task.received.isEmpty)
        var bytes: [UInt8] = [0, 0]
        XCTAssertEqual(Darwin.read(outputPeer, &bytes, 2), 2)
        XCTAssertEqual(bytes, [9, 8])
        task.writeBufferHasRoom = true
        loop.runOnce(timeout: 0)
        XCTAssertEqual(task.received, block)
        XCTAssertFalse(child.eof)
        XCTAssertEqual(child.inputBuffer.length, 0)
        // Readiness can disappear between poll and read. This must return
        // immediately even though the peer is still open.
        XCTAssertEqual(child.read(), 0)
        XCTAssertFalse(child.eof)
        shutdown(inputPeer, SHUT_WR)
        loop.runOnce(timeout: 0)
        XCTAssertNil(task.coprocess)
        loop.deregister(task)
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
