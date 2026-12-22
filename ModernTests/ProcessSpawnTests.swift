import XCTest
@testable import iTerm2SharedARC

final class ProcessSpawnTests: XCTestCase {
    private func socketPath() throws -> String {
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("latterm-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("job.socket").path
    }

    func testSpawnIsolatesTheSessionAndPreservesArgumentAndEnvironmentBoundaries() throws {
        let handles = LaunchDescriptors()
        let (reader, childOutput) = try handles.pipe()
        let (childInput, writer) = try handles.pipe()
        let command = #"read answer && printf '%s|%s|%s' "$1" "$PROBE" "$answer""#
        let pid = try ProcessSpawn.start(executable: "/bin/sh",
                                         arguments: ["-c", command, "probe", "two words $x"],
                                         environment: ["PROBE=λ=three words"],
                                         descriptors: [childInput, childOutput, childOutput],
                                         newSession: true)
        XCTAssertEqual(getpgid(pid), pid)
        XCTAssertNotEqual(getpgrp(), pid)
        let input = Data("ok\n".utf8)
        XCTAssertEqual(input.withUnsafeBytes { Darwin.write(writer, $0.baseAddress, $0.count) }, input.count)
        close(handles.release(writer))
        close(handles.release(childOutput))
        var status: Int32 = -1
        XCTAssertEqual(waitpid(pid, &status, 0), pid)
        XCTAssertEqual(status, 0)
        let result = FileHandle(fileDescriptor: handles.release(reader), closeOnDealloc: true)
        XCTAssertEqual(try result.readToEnd(), Data("two words $x|λ=three words|ok".utf8))
    }

    func testFailedExecLeavesNoListenerOrLockedDescriptor() throws {
        let path = try socketPath()
        for _ in 0..<8 {
            var reader: Int32 = 1
            var writer: Int32 = 1
            XCTAssertEqual(MultiServerEndpoint.launch(path: path, executable: path + ".missing",
                                                       readFD: &reader, writeFD: &writer), -1)
            XCTAssertEqual(reader, -1)
            XCTAssertEqual(writer, -1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: path))
            let lock = iTermAcquireAdvisoryLock(path + ".lock")
            XCTAssertGreaterThanOrEqual(lock, 0)
            if lock >= 0 { close(lock) }
        }
    }

    func testExistingFileAndBusyEndpointArePreserved() throws {
        let path = try socketPath()
        let contents = Data("unchanged".utf8)
        try contents.write(to: URL(fileURLWithPath: path))
        var reader: Int32 = -1
        var writer: Int32 = -1
        XCTAssertEqual(MultiServerEndpoint.launch(path: path, executable: path + ".missing",
                                                   readFD: &reader, writeFD: &writer), -1)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), contents)
        try FileManager.default.removeItem(atPath: path)
        let handles = LaunchDescriptors()
        _ = try handles.take(iTermAcquireAdvisoryLock(path + ".lock"))
        _ = try handles.take(iTermFileDescriptorServerSocketBindListen(path))
        defer { withExtendedLifetime(handles) {} }
        XCTAssertEqual(MultiServerEndpoint.launch(path: path, executable: path + ".missing",
                                                   readFD: &reader, writeFD: &writer), -1)
        XCTAssertEqual(MultiServerEndpoint.connect(path: path, readFD: &reader), .success)
        if reader >= 0 { close(reader) }
    }

    func testInvalidPathsAndEmbeddedNullsReturnErrors() throws {
        var descriptor: Int32 = 42
        for path in ["", "relative", "/" + String(repeating: "x", count: 128), "/tmp/a\0b"] {
            XCTAssertEqual(MultiServerEndpoint.connect(path: path, readFD: &descriptor), .fatalError)
            XCTAssertEqual(descriptor, -1)
        }
        XCTAssertThrowsError(try ProcessSpawn.start(executable: "/bin/echo", arguments: ["a\0b"],
                                                   environment: [], descriptors: [], newSession: false))
        XCTAssertThrowsError(try ProcessSpawn.start(executable: "/bin/echo", arguments: [],
                                                   environment: [], descriptors: [-1], newSession: false))
    }

    private func readUntil(_ marker: String, from fd: Int32) throws -> String {
        let deadline = DispatchTime.now() + 10
        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while DispatchTime.now() < deadline {
            var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&event, 1, 10000)
            if ready < 0, errno == EINTR { continue }
            if ready <= 0 { break }
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n < 0, errno == EINTR || errno == EAGAIN { continue }
            guard n > 0 else { break }
            bytes.append(contentsOf: buffer.prefix(n))
            let text = String(decoding: bytes, as: UTF8.self)
            if text.contains(marker) { return text }
        }
        XCTFail("Missing \(marker) in \(String(decoding: bytes, as: UTF8.self))")
        throw POSIXError(.EIO)
    }

    private func checkInteractiveLaunch(server: Bool, reconnect: Bool = false) throws {
        var state = iTermTTYState()
        iTermTTYStateInit(&state, iTermTTYCellSizeMake(96, 31), iTermTTYPixelSizeMake(960, 620), 1)
        let script = """
        test -t 0 && test -t 1 && test -t 2 || exit 11
        test -r /dev/tty && stty -echo -opost </dev/tty || exit 12
        trap 'printf "interrupted\\n"; read -rt 10 done; exit 23' INT
        printf '%s|%s|%s|%s|%s|ready\\n' "$$" "$PROBE" "$1" "$(stty size)" "$(pwd -P)"
        read -rt 15 answer
        """
        let launch = try XCTUnwrap(PTYProcessLaunch.start(
            command: "/bin/bash",
            arguments: ["/bin/bash", "--noprofile", "--norc", "-c", script, "shell", "two words"],
            environment: ["PATH=/usr/bin:/bin", "PROBE=one=two", "ITERM2_DISABLE_BOOTSTRAP=1"],
            directory: "/private/tmp", state: &state, server: server))
        XCTAssertTrue(launch.tty.hasPrefix("/dev/"))
        let master = launch.takeMaster()
        let pid = launch.pid
        var reaped = false
        defer {
            close(master)
            if !reaped && waitpid(pid, nil, WNOHANG) == 0 {
                kill(pid, SIGKILL)
                waitpid(pid, nil, 0)
            }
        }
        var job = pid
        var received: Int32 = -1
        var connection: Int32 = -1
        defer {
            if received >= 0 { close(received) }
            if connection >= 0 { close(connection) }
        }
        if server {
            let death = launch.takeDeathPipe()
            let response = iTermFileDescriptorClientRead(launch.takeConnection(), death)
            close(death)
            guard response.ok == 1 else { return XCTFail("No PTY in handshake") }
            received = response.ptyMasterFd
            connection = response.socketFd
            job = response.childPid
            XCTAssertNotEqual(job, pid)
            XCTAssertEqual(fcntl(received, F_GETFD) & FD_CLOEXEC, FD_CLOEXEC)
        }
        let initial = server ? received : master
        XCTAssertEqual(fcntl(initial, F_GETFL) & O_NONBLOCK, O_NONBLOCK)
        let greeting = try readUntil("ready", from: initial)
        XCTAssertTrue(greeting.contains("\(job)|one=two|two words|31 96|/private/tmp|ready"), greeting)
        if reconnect {
            close(received)
            close(connection)
            received = -1
            connection = -1
            var path = [CChar](repeating: 0, count: 1024)
            iTermFileDescriptorSocketPath(&path, path.count, pid)
            let name = String(cString: path)
            let socketReady = expectation(for: NSPredicate { _, _ in
                FileManager.default.fileExists(atPath: name)
            }, evaluatedWith: nil)
            wait(for: [socketReady], timeout: 5)
            let result = iTermFileDescriptorClientRun(pid)
            guard result.ok == 1 else { return XCTFail("Could not reconnect to single-job helper") }
            XCTAssertEqual(result.childPid, job)
            received = result.ptyMasterFd
            connection = result.socketFd
        }
        let fd = server ? received : master
        XCTAssertEqual(tcgetpgrp(fd), job)
        var interrupt = UInt8(3)
        XCTAssertEqual(Darwin.write(fd, &interrupt, 1), 1)
        _ = try readUntil("interrupted", from: fd)
        var newline = UInt8(10)
        XCTAssertEqual(Darwin.write(fd, &newline, 1), 1)
        var status: Int32 = -1
        reaped = waitpid(pid, &status, 0) == pid
        XCTAssertTrue(reaped)
        if !server { XCTAssertEqual(status, 23 << 8) }
    }

    func testDirectJobOwnsItsTerminalAndReceivesControlC() throws {
        try checkInteractiveLaunch(server: false)
    }

    func testSingleServerReportsFullForegroundPIDAndForwardsControlC() throws {
        try checkInteractiveLaunch(server: true)
    }

    func testSingleServerReconnectKeepsTheSameForegroundJob() throws {
        try checkInteractiveLaunch(server: true, reconnect: true)
    }

    func testProcessIDsInSocketNamesMustBePositiveAndRepresentable() {
        XCTAssertEqual(iTermFileDescriptorProcessIdFromPath("test.socket.32771"), 32771)
        for name in ["test.socket.", "test.socket.0", "test.socket.-1", "test.socket. 1",
                     "test.socket.2147483648", "test.socket.4294967338", "test.socket.1x"] {
            XCTAssertEqual(iTermFileDescriptorProcessIdFromPath(name), -1)
        }
    }

    func testTruncatedPIDRejectsAndReleasesTheReceivedDescriptor() throws {
        let handles = LaunchDescriptors()
        let (server, client) = try handles.socketPair()
        let (reader, writer) = try handles.pipe()
        var first: UInt8 = 13
        XCTAssertEqual(iTermFileDescriptorServerSendMessageAndFileDescriptor(server, &first, 1, writer), 1)
        close(handles.release(writer))
        close(handles.release(server))
        let reply = iTermFileDescriptorClientRead(handles.release(client), -1)
        XCTAssertEqual(reply.ok, 0)
        XCTAssertEqual(reply.ptyMasterFd, -1)
        XCTAssertEqual(fcntl(reader, F_SETFL, O_NONBLOCK), 0)
        XCTAssertEqual(Darwin.read(reader, &first, 1), 0)
    }
}
