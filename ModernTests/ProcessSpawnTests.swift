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
        var manager: SingleJobManager?
        let task = PausedTask()
        defer {
            if manager?.closeFileDescriptor() == true { TaskNotifier.sharedInstance.deregister(task) }
        }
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
            let target = try XCTUnwrap(RestorationJob(in: [SESSION_ARRANGEMENT_SERVER_PID: pid]))
            let connected = expectation(description: "Received a reservation for the foreground job")
            var attachment: iTermPartialAttachment?
            target.open { results in
                XCTAssertTrue(Thread.isMainThread)
                attachment = results[target.key]
                connected.fulfill()
            }
            wait(for: [connected], timeout: 10)
            let restored = try XCTUnwrap(attachment?.jobManager as? SingleJobManager)
            manager = restored
            XCTAssertEqual(restored.fd, -1)
            let reservation = try XCTUnwrap(attachment?.partialResult)
            XCTAssertEqual(restored.finishAttaching(reservation, task: task), [.attached, .registered])
            XCTAssertTrue(restored.finishAttaching(reservation, task: task).isEmpty)
            XCTAssertEqual(restored.externallyVisiblePid, job)
            XCTAssertEqual(restored.pidToWaitOn, pid)
            XCTAssertEqual(restored.sessionRestorationIdentifier as? NSNumber, NSNumber(value: pid))
            XCTAssertGreaterThanOrEqual(restored.fd, 0)
        }
        let fd = manager?.fd ?? (server ? received : master)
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

extension ProcessSpawnTests {
    /// The test owns the real master descriptor. Keep notifier reads paused.
    private final class PausedTask: NSObject, iTermTask {
        let fd: Int32 = -1
        let pid: pid_t = -1
        let pidToWaitOn: pid_t = -1
        let hasCoprocess = false
        var coprocess: Coprocess!
        var pendingOutput: MultiServerReplay!
        let hasPendingOutput = false
        let wantsRead = false
        let wantsWrite = false
        let writeBufferHasRoom = true
        let hasBrokenPipe = false
        let sshIntegrationActive = false
        var didRegisterTask: (() -> Void)?
        func processRead() { XCTFail("Unexpected read") }
        func processWrite() { XCTFail("Unexpected write") }
        func brokenPipe() { XCTFail("Unexpected hangup") }
        func write(_ data: Data!, coprocess: Bool) { XCTFail("Unexpected coprocess") }
        func didRegister() { didRegisterTask?() }
    }

    private func launch(_ manager: iTermJobManager, task: PausedTask,
                        completion: @escaping (iTermJobManagerForkAndExecStatus) -> Void) {
        var tty = iTermTTYState()
        iTermTTYStateInit(&tty, iTermTTYCellSizeMake(80, 24), iTermTTYPixelSizeMake(640, 480), 1)
        let command = #"stty -echo; printf 'ready\n'; read line && printf 'received-%s\n' "$line"; read line"#
        manager.forkAndExec(with: tty, argpath: "/bin/bash", argv: ["/bin/bash", "-c", command],
                            initialPwd: "/", newEnviron: ["PATH=/bin:/usr/bin"], task: task) { status, _ in
            completion(status)
        }
    }

    func testDirectAndDedicatedManagersReportTheRightPIDAndRetireOnlyOnce() throws {
        for server in [false, true] {
            let queue = DispatchQueue(label: "test.manager.launch")
            let manager = SingleJobManager(queue: queue, server: server)
            let task = PausedTask()
            defer {
                manager.kill(with: .force)
                manager.kill(with: .brokenPipe)
                _ = manager.closeFileDescriptor()
                TaskNotifier.sharedInstance.deregister(task)
            }
            XCTAssertFalse(manager.hasJob)
            XCTAssertNil(manager.sessionRestorationIdentifier)
            let done = expectation(description: "Launch and registration")
            done.expectedFulfillmentCount = 2
            task.didRegisterTask = { done.fulfill() }
            launch(manager, task: task) { result in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(result, .success)
                done.fulfill()
            }
            wait(for: [done], timeout: 15)
            guard manager.fd >= 0 else { return XCTFail("No PTY for the job") }
            _ = try readUntil("ready", from: manager.fd)
            let pid = manager.externallyVisiblePid
            let parent = manager.pidToWaitOn
            XCTAssertGreaterThan(pid, 0)
            XCTAssertGreaterThan(parent, 0)
            XCTAssertEqual(pid != parent, server)
            XCTAssertEqual(tcgetpgrp(manager.fd), pid)
            XCTAssertEqual(manager.isSessionRestorationPossible, server)
            XCTAssertEqual(manager.sessionRestorationIdentifier as? NSNumber,
                           server ? NSNumber(value: parent) : nil)
            XCTAssertTrue(try XCTUnwrap(manager.tty).hasPrefix("/dev/"))
            manager.kill(with: .regular)
            manager.kill(with: .brokenPipe)
            XCTAssertFalse(manager.isSessionRestorationPossible)
            XCTAssertTrue(manager.closeFileDescriptor())
            XCTAssertFalse(manager.closeFileDescriptor())
            XCTAssertFalse(manager.hasJob)
            XCTAssertNil(manager.sessionRestorationIdentifier)
            XCTAssertEqual(manager.fd, -1)
            XCTAssertEqual(manager.externallyVisiblePid, -1)
        }
    }

    func testDirectAndDedicatedManagersCancelBeforeSpawning() {
        for server in [false, true] {
            let queue = DispatchQueue(label: "test.manager.cancel")
            queue.suspend()
            let task = PausedTask()
            task.didRegisterTask = { XCTFail("Registered after cancellation") }
            let manager = SingleJobManager(queue: queue, server: server)
            let done = expectation(description: "Cancelled job reported")
            launch(manager, task: task) { result in
                XCTAssertEqual(result, .taskDiedImmediately)
                done.fulfill()
            }
            XCTAssertTrue(manager.hasJob)
            XCTAssertFalse(manager.closeFileDescriptor())
            queue.resume()
            wait(for: [done], timeout: 5)
            XCTAssertFalse(manager.hasJob)
            XCTAssertEqual(manager.pidToWaitOn, -1)
        }
    }

    func testRefusedDedicatedConnectionClosesBothReceivedDescriptors() throws {
        let files = LaunchDescriptors()
        let (master, _) = try files.pipe()
        let (channel, _) = try files.socketPair()
        var connection = iTermGeneralServerConnection()
        connection.type = .mono
        connection.mono.ok = 1
        connection.mono.serverPid = 0
        connection.mono.childPid = 9
        connection.mono.ptyMasterFd = files.release(master)
        connection.mono.socketFd = files.release(channel)
        let manager = SingleJobManager(queue: .main, server: true)
        var reply: iTermJobManagerAttachResults?
        manager.attach(toServer: connection, withProcessID: nil, task: PausedTask()) { reply = $0 }
        XCTAssertEqual(reply, [])
        XCTAssertEqual(fcntl(master, F_GETFD), -1)
        XCTAssertEqual(fcntl(channel, F_GETFD), -1)
        XCTAssertFalse(manager.hasJob)
    }

    func testTwoManagedShellsShareAHelperAndClosingOneLeavesTheOtherInteractive() throws {
        let executable = try XCTUnwrap(Bundle(for: MultiServerClient.self).path(forAuxiliaryExecutable: "iTermServer"))
        let path = try socketPath()
        let pool = JobServerPool(canLaunch: { true }, makeClient: { number, _ in
            guard number == 1 else { return nil }
            return MultiServerClient(path: path, executable: executable, maximumVersion: 4, spawn: false)
        })
        let pairs = (1...2).map { index in
            (MultiServerJobManager(queue: DispatchQueue(label: "test.job.\(index)"), pool: pool), PausedTask())
        }
        defer {
            for (manager, task) in pairs {
                manager.kill(with: .force)
                _ = manager.closeFileDescriptor()
                TaskNotifier.sharedInstance.deregister(task)
            }
        }
        let ready = expectation(description: "Two launched and registered jobs")
        ready.expectedFulfillmentCount = 4
        for (manager, task) in pairs {
            task.didRegisterTask = { ready.fulfill() }
            launch(manager, task: task) { status in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertEqual(status, .success)
                ready.fulfill()
            }
        }
        wait(for: [ready], timeout: 15)
        var ids = Set<UInt64>()
        for (manager, _) in pairs {
            let fields = try XCTUnwrap(manager.sessionRestorationIdentifier as? [String: Any])
            let identity = try XCTUnwrap(MultiServerJobIdentity(restorationIdentifier: fields))
            XCTAssertEqual(identity.socket, 1)
            XCTAssertEqual(identity.pid, manager.externallyVisiblePid)
            XCTAssertGreaterThan(identity.launchID, 0)
            XCTAssertTrue(ids.insert(identity.launchID).inserted)
            XCTAssertTrue(manager.isSessionRestorationPossible)
            XCTAssertTrue(manager.ioAllowed)
            XCTAssertNotNil(manager.tty)
            _ = try readUntil("ready", from: manager.fd)
        }
        let first = pairs[0].0
        first.kill(with: .forceUnrestorable)
        first.kill(with: .brokenPipe)
        XCTAssertTrue(first.closeFileDescriptor())
        XCTAssertFalse(first.closeFileDescriptor())
        XCTAssertNil(first.sessionRestorationIdentifier)
        XCTAssertFalse(first.hasJob)
        let other = pairs[1].0
        let bytes = Data("peer\n".utf8)
        XCTAssertEqual(bytes.withUnsafeBytes { Darwin.write(other.fd, $0.baseAddress, $0.count) }, bytes.count)
        _ = try readUntil("received-peer", from: other.fd)
    }

    func testClosingDuringHandshakeDoesNotStartOrRegisterAJob() {
        let task = PausedTask()
        task.didRegisterTask = { XCTFail("Closed task was registered") }
        let pool = JobServerPool(canLaunch: { true }, makeClient: { _, _ in
            MultiServerClient(path: "/unused", executable: "/unused", maximumVersion: 4, spawn: false)
        }, open: { _, _, reply in DispatchQueue.main.async { reply(.local) } })
        let manager = MultiServerJobManager(queue: DispatchQueue(label: "test.job.cancel"), pool: pool)
        let done = expectation(description: "Closed request finished")
        launch(manager, task: task) { status in
            XCTAssertEqual(status, .serverLaunchFailed)
            done.fulfill()
        }
        XCTAssertFalse(manager.closeFileDescriptor())
        wait(for: [done], timeout: 5)
        XCTAssertEqual(manager.fd, -1)
        XCTAssertFalse(manager.hasJob)
        XCTAssertNil(manager.sessionRestorationIdentifier)
    }
}
