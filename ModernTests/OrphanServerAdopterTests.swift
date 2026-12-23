import Darwin
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class OrphanServerAdopterTests: XCTestCase {
    typealias Endpoint = OrphanServerAdopter.Endpoint
    typealias Job = OrphanServerAdopter.Job

    private func job(_ pid: pid_t) throws -> Job {
        .shared(try XCTUnwrap(MultiServerJobIdentity(socket: 1, pid: pid, launchID: UInt64(pid))))
    }

    func testRestoreWinsEvenWhenTheScanReturnsLater() {
        var resolved = [Endpoint]()
        let recovery = OrphanServerAdopter(scan: {
            XCTAssertFalse(Thread.isMainThread)
            return [.dedicated(11), .dedicated(12)]
        }, resolve: { endpoint, reply in
            resolved.append(endpoint)
            reply([])
        }, present: { _, _, _ in XCTFail("Nothing to present") })
        recovery.didRestore(serverPID: 11)
        let finished = expectation(description: "Both callers wait for one scan")
        finished.expectedFulfillmentCount = 2
        recovery.openWindow { finished.fulfill() }
        recovery.openWindow { finished.fulfill() }
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(resolved, [.dedicated(12)])
    }

    func testFinishingAnAlreadyRestoredLookupDoesNotOpenAnotherTab() throws {
        let found = try job(52)
        var respond: (([Job]) -> Void)?
        let requested = expectation(description: "Lookup running")
        let finished = expectation(description: "Late answer ignored")
        let recovery = OrphanServerAdopter(scan: { [.dedicated(52)] }, resolve: { _, reply in
            respond = reply
            requested.fulfill()
        }, present: { _, _, _ in XCTFail("The saved window already owns this process") })
        recovery.openWindow { finished.fulfill() }
        wait(for: [requested], timeout: 5)
        recovery.didRestore(serverPID: 52)
        respond?([found])
        respond = nil
        wait(for: [finished], timeout: 5)
    }

    func testConcurrentRepliesWaitForFirstWindowThenUseItsTabs() throws {
        let first = try job(17), second = try job(18)
        let host = try XCTUnwrap(PseudoTerminal())
        var finishFirst: ((PseudoTerminal?) -> Void)?
        var opened = [pid_t]()
        var resolved = 0
        let both = expectation(description: "Both servers answered")
        both.expectedFulfillmentCount = 2
        let done = expectation(description: "Opened all tabs")
        let recovery = OrphanServerAdopter(scan: { [.shared(1), .shared(2)] }, resolve: { _, reply in
            resolved += 1
            reply([resolved == 1 ? first : second])
            both.fulfill()
        }, present: { job, window, complete in
            guard case .shared(let identity) = job else { return XCTFail("Wrong job type") }
            opened.append(identity.pid)
            if identity.pid == 17 {
                XCTAssertNil(window)
                finishFirst = complete
            } else {
                XCTAssertTrue(window === host)
                complete(host)
            }
        })
        recovery.openWindow { done.fulfill() }
        wait(for: [both], timeout: 5)
        XCTAssertEqual(opened, [17])
        finishFirst?(host)
        finishFirst = nil
        wait(for: [done], timeout: 5)
        XCTAssertEqual(opened, [17, 18])
    }

    private final class Result: NSObject, iTermJobManagerPartialResult {
        let shouldRegister: Bool
        init(_ valid: Bool) { shouldRegister = valid }
    }

    func testFailedClaimedAndDuplicateLateRepliesDoNotCreateExtraTabs() {
        let manager = SingleJobManager(queue: .main, server: true)
        func attachment(_ valid: Bool) -> RestoredJobAttachment {
            RestoredJobAttachment(result: Result(valid), manager: manager, queue: .main)
        }
        let claimed = attachment(true)
        claimed.claimed = true
        let late = attachment(true)
        var presented = 0
        let recovery = OrphanServerAdopter(scan: { [] }, resolve: { _, _ in
            XCTFail("No servers")
        }, present: { job, _, complete in
            guard case .reserved(let found) = job else { return XCTFail("Expected a partial attachment") }
            XCTAssertTrue(found as? RestoredJobAttachment === late)
            presented += 1
            complete(nil)
        })
        recovery.adoptPartialAttachments([attachment(false), claimed, late, late])
        let done = expectation(description: "All late replies drained")
        recovery.openWindow { done.fulfill() }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(presented, 1)
    }

    func testCancelledLegacyReservationReleasesBothHandlesAndAllowsRetry() throws {
        let manager = SingleJobManager(queue: .main, server: true)
        for _ in 0..<2 {
            let handles = LaunchDescriptors()
            let (master, _) = try handles.pipe()
            let (socket, _) = try handles.socketPair()
            var connection = iTermFileDescriptorServerConnection()
            connection.ok = 1
            connection.childPid = 123
            connection.serverPid = 427
            connection.ptyMasterFd = handles.release(master)
            connection.socketFd = handles.release(socket)
            try autoreleasepool {
                let result = try XCTUnwrap(manager.reserve(connection))
                XCTAssertTrue(result.shouldRegister)
                XCTAssertTrue(manager.hasJob)
                XCTAssertEqual(manager.fd, -1)
            }
            XCTAssertFalse(manager.hasJob)
            XCTAssertEqual(fcntl(master, F_GETFD), -1)
            XCTAssertEqual(fcntl(socket, F_GETFD), -1)
        }
    }
}
