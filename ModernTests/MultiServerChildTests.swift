import XCTest
@testable import iTerm2SharedARC

final class MultiServerChildTests: XCTestCase {
    private let queue = DispatchQueue(label: "Latterm tests.child")

    private func makeChild(replay: MultiServerReplay? = nil, launchID: UInt64 = 15) throws -> MultiServerChild {
        let pipes = LaunchDescriptors()
        let (readFD, _) = try pipes.pipe()
        return try XCTUnwrap(MultiServerChild(pid: 42, launchID: launchID, tty: "/dev/test",
                                             taking: pipes.release(readFD), terminated: false,
                                             queue: queue, client: nil, replay: replay))
    }

    func testReusedPIDRequiresAUniqueLaunchForResponsesAndRestoration() throws {
        let old = try makeChild()
        let current = try makeChild(launchID: 16)
        old.didTerminate()
        let jobs = MultiServerChildInventory()
        jobs.discover(old)
        jobs.discover(current)
        XCTAssertNil(jobs.match(pid: 42, launchID: 0))
        XCTAssertNil(jobs.claim(pid: 42, launchID: 0))
        XCTAssertNil(jobs.match(pid: 42, launchID: 17))
        XCTAssertTrue(jobs.match(pid: 42, launchID: 16) === current)
        XCTAssertTrue(jobs.match(pid: 42, launchID: 15) === old)
        XCTAssertTrue(jobs.claim(pid: 42, launchID: 15) === old)
        XCTAssertTrue(jobs.claim(pid: 42, launchID: 0) === current)
        XCTAssertTrue(jobs.children.isEmpty)
    }

    func testSimultaneousWaitersShareTheFullExitStatus() throws {
        let child = try makeChild()
        let status = NSNumber(value: Int32(73 << 8))
        queue.sync {
            var received = [NSNumber]()
            let reply: MultiServerChild.Reply = { value, error in
                XCTAssertNil(error)
                if let value { received.append(value) }
            }
            XCTAssertEqual(child.beginWait(removing: false, reply: reply), .send)
            XCTAssertEqual(child.beginWait(removing: false, reply: reply), .joined)
            XCTAssertFalse(child.finishWait(status: status, error: nil, stillRunning: false))
            XCTAssertEqual(received, [status, status])
            XCTAssertEqual(child.beginWait(removing: false, reply: reply), .alreadyWaited)
        }
        XCTAssertEqual(child.terminationStatus, status)
        XCTAssertTrue(child.hasTerminated)
    }

    func testRemovalDuringPollWaitsForItsOwnResponse() throws {
        let child = try makeChild()
        queue.sync {
            var replies = [Int]()
            let reply: MultiServerChild.Reply = { _, error in replies.append(error?.code ?? 0) }
            XCTAssertEqual(child.beginWait(removing: false, reply: reply), .send)
            XCTAssertEqual(child.beginWait(removing: true, reply: reply), .joined)
            XCTAssertEqual(child.beginWait(removing: true, reply: reply), .alreadyRemoving)
            let busy = NSError(domain: "test", code: 1)
            XCTAssertTrue(child.finishWait(status: nil, error: busy, stillRunning: true))
            XCTAssertEqual(replies, [1])
            let removed = NSError(domain: "test", code: 2)
            XCTAssertFalse(child.finishWait(status: nil, error: removed, stillRunning: false))
            XCTAssertEqual(replies, [1, 2])
            XCTAssertNil(child.terminationStatus)
        }
    }

    func testTerminationOrDisconnectSettlesQueuedRemovalWithoutRetry() throws {
        for success in [true, false] {
            let child = try makeChild()
            queue.sync {
                let status: NSNumber? = success ? 0 : nil
                let error = success ? nil : NSError(domain: "test", code: 9)
                var count = 0
                let reply: MultiServerChild.Reply = { result, failure in
                    XCTAssertEqual(result, status)
                    XCTAssertEqual(failure, error)
                    count += 1
                }
                XCTAssertEqual(child.beginWait(removing: false, reply: reply), .send)
                XCTAssertEqual(child.beginWait(removing: true, reply: reply), .joined)
                XCTAssertFalse(child.finishWait(status: status, error: error, stillRunning: false))
                XCTAssertFalse(child.finishWait(status: nil, error: error, stillRunning: false))
                XCTAssertEqual(count, 2)
            }
        }
    }

    func testCloseIsIdempotentAndReplayDoesNotRetainTheChild() throws {
        let replay = MultiServerReplay(data: Data([42]))
        var child: MultiServerChild? = try makeChild(replay: replay)
        weak let weakChild = child
        let fd = try XCTUnwrap(child?.fd)
        XCTAssertNotEqual(fcntl(fd, F_GETFL) & O_NONBLOCK, 0)
        child?.closeFileDescriptor()
        XCTAssertEqual(child?.fd, -1)
        child?.closeFileDescriptor()
        child = nil
        XCTAssertNil(weakChild)
        var byte: UInt8 = 0
        XCTAssertTrue(replay.deliver(into: &byte, capacity: 1) { _ in })
        XCTAssertEqual(byte, 42)
    }
}
