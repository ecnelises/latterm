import XCTest
@testable import iTerm2SharedARC

final class CoprocessTests: XCTestCase {
    private final class Receiver: NSObject, iTermCoprocessDelegate {
        let receive: (Coprocess, String) -> Void
        init(_ receive: @escaping (Coprocess, String) -> Void) { self.receive = receive }

        func coprocess(_ coprocess: Coprocess, didTerminateWithErrorOutput errors: String) {
            XCTAssertTrue(Thread.isMainThread)
            receive(coprocess, errors)
        }
    }

    private func drain(_ child: Coprocess) throws -> Data {
        var output = Data()
        let deadline = ContinuousClock.now + .seconds(15)
        while !child.eof {
            var descriptor = pollfd(fd: child.readFileDescriptor, events: Int16(POLLIN), revents: 0)
            guard ContinuousClock.now < deadline else { throw POSIXError(.ETIMEDOUT) }
            let result = poll(&descriptor, 1, 1000)
            if result < 0 && errno != EINTR { throw ProcessSpawn.error(errno) }
            if result > 0, let bytes = child.read() { output.append(bytes) }
        }
        return output
    }

    func testPipesAndEnvironmentAreIndependentAndErrorsArriveOnce() throws {
        let command = #"IFS= read -r value; printf '%s|%s' "$TEST_COPROCESS" "$value"; printf 'π\n\377' >&2"#
        let child = try Coprocess.start(command: command, environment: ["TEST_COPROCESS": "a=b c"])
        defer { child.terminate() }
        let delivered = expectation(description: "final stderr")
        delivered.assertForOverFulfill = true
        let receiver = Receiver { reported, errors in
            XCTAssertEqual(reported.command, command)
            XCTAssertEqual(errors, "π\n\u{fffd}")
            delivered.fulfill()
        }
        child.delegate = receiver
        child.append(Data("  spaces\\\n".utf8))
        XCTAssertTrue(child.wantsWrite)
        child.write()
        XCTAssertFalse(child.wantsWrite)
        XCTAssertEqual(try drain(child), Data("a=b c|  spaces\\".utf8))
        child.terminate()
        child.terminate()
        XCTAssertEqual(child.pid, -1)
        XCTAssertEqual(child.readFileDescriptor, -1)
        XCTAssertEqual(child.writeFileDescriptor, -1)
        withExtendedLifetime(receiver) { wait(for: [delivered], timeout: 10) }
    }

    func testLargeUnterminatedErrorDrainsWithoutBlockingStandardOutput() throws {
        let command = #"/usr/bin/head -c 524288 /dev/zero | LC_ALL=C /usr/bin/tr '\000' Z >&2; printf done"#
        let child = try Coprocess.start(command: command, environment: [:])
        defer { child.terminate() }
        let delivered = expectation(description: "bounded stderr")
        let receiver = Receiver { _, errors in
            XCTAssertTrue(errors == String(repeating: "Z", count: 100_000) + "\n-- output truncated --\n")
            delivered.fulfill()
        }
        child.delegate = receiver
        XCTAssertEqual(try drain(child), Data("done".utf8))
        child.terminate()
        withExtendedLifetime(receiver) { wait(for: [delivered], timeout: 10) }
    }

    func testTmuxPaneDeliversDataThroughRealTaskAndRetiresCoprocess() throws {
        let task = try XCTUnwrap(PTYTask())
        let pipe = try PTYSessionTmuxPipe { task.readOnlyFileDescriptor = $0 }
        defer { task.stop() }
        task.registerTmuxTask()
        let child = try Coprocess.start(command: #"IFS= read -r value; printf '%s' "$value" >&2"#,
                                        environment: [:])
        let delivered = expectation(description: "pane data forwarded to filter")
        let receiver = Receiver { _, errors in
            XCTAssertEqual(errors, "tmux pane")
            delivered.fulfill()
        }
        child.delegate = receiver
        task.coprocess = child
        pipe.write(Data("tmux pane\n".utf8))
        withExtendedLifetime((pipe, receiver)) { wait(for: [delivered], timeout: 10) }
        XCTAssertNil(task.coprocess)
    }

    func testClosedInputStopsBufferingButLeavesOutputReadable() throws {
        let pipes = LaunchDescriptors()
        let (input, toChild) = try pipes.pipe()
        let (fromChild, output) = try pipes.pipe()
        close(pipes.release(input))
        let child = Coprocess(pid: 0, command: "fixture", reading: pipes.release(fromChild),
                              writing: pipes.release(toChild))
        child.append(Data([1]))
        child.write()
        XCTAssertEqual(child.writeFileDescriptor, -1)
        child.append(Data([2]))
        XCTAssertFalse(child.wantsWrite)
        var byte: UInt8 = 42
        XCTAssertEqual(Darwin.write(output, &byte, 1), 1)
        XCTAssertEqual(child.read(), Data([42]))
        child.terminate()
        XCTAssertFalse(child.wantsRead)
    }

    func testDelegateIsWeakAndInvalidCommandsFailBeforeLaunch() throws {
        let child = Coprocess(pid: 0, command: "fixture", reading: -1, writing: -1)
        autoreleasepool {
            let receiver = Receiver { _, _ in XCTFail("Unexpected output") }
            child.delegate = receiver
            XCTAssertTrue(child.delegate === receiver)
        }
        XCTAssertNil(child.delegate)
        XCTAssertThrowsError(try Coprocess.start(command: "false\0true", environment: [:]))
    }
}
