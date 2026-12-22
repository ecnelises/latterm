import Darwin
import XCTest
@testable import iTerm2SharedARC

final class JobServerProcessTests: XCTestCase {
    private let processes = JobServerProcess.shared
    private let primary = "/test/iterm2-daemon-1.socket"
    private let alternate = "/other/1.socket"

    // A pipe holds the child open until the ownership checks finish.
    private func start() throws -> (pid_t, Int32) {
        let files = LaunchDescriptors()
        let (reader, writer) = try files.pipe()
        let output = try files.take(open("/dev/null", O_WRONLY))
        let pid = try ProcessSpawn.start(executable: "/bin/cat", arguments: [], environment: [],
                                         descriptors: [reader, output, output], newSession: true)
        return (pid, files.release(writer))
    }

    private func verifyReaped(_ pid: pid_t, at path: String) {
        let done = expectation(description: "Helper exited and was reaped")
        let timer = DispatchSource.makeTimerSource(queue: .main)
        var reaped = false
        timer.setEventHandler { [processes] in
            if !reaped, !processes.owns(pid, at: path) {
                reaped = true
                done.fulfill()
            }
        }
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.activate()
        wait(for: [done], timeout: 10)
        timer.cancel()
        XCTAssertEqual(waitpid(pid, nil, WNOHANG), -1)
        XCTAssertEqual(errno, ECHILD)
    }

    func testBothLiveProcessAndEndpointMustMatch() throws {
        let (pid, writer) = try start()
        XCTAssertFalse(processes.owns(pid, at: primary))
        processes.watch(pid, at: primary)
        XCTAssertTrue(processes.owns(pid, at: primary))
        XCTAssertFalse(processes.owns(pid, at: alternate))
        XCTAssertFalse(processes.owns(getpid(), at: primary))
        close(writer)
        verifyReaped(pid, at: primary)
    }

    func testSameSocketNumberInSeparateDirectoriesHasIndependentOwnership() throws {
        let (first, writer) = try start()
        processes.watch(first, at: primary)
        let second: pid_t, other: Int32
        do { (second, other) = try start() } catch {
            close(writer)
            throw error
        }
        processes.watch(second, at: alternate)
        close(writer)
        verifyReaped(first, at: primary)
        XCTAssertFalse(processes.owns(second, at: primary))
        XCTAssertTrue(processes.owns(second, at: alternate))
        close(other)
        verifyReaped(second, at: alternate)
    }

    func testImmediateExitAndRelaunchOnTheSameEndpoint() throws {
        for _ in 0..<2 {
            let (pid, writer) = try start()
            close(writer)
            processes.watch(pid, at: primary)
            verifyReaped(pid, at: primary)
            XCTAssertFalse(processes.owns(pid, at: primary))
        }
    }
}
