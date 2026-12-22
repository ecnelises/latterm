import AppKit
import Darwin

@objc protocol iTermCoprocessDelegate: AnyObject {
    @objc(coprocess:didTerminateWithErrorOutput:)
    func coprocess(_ coprocess: Coprocess, didTerminateWithErrorOutput errors: String)
}

/// The task monitor serializes changes to these handles. Standard error
/// drains independently so a noisy helper never blocks the PTY thread.
@objc final class Coprocess: NSObject {
    private static let recentKey = "Coprocess MRU"
    private static let ignoredKey = "NoSyncCoprocessCommandsToIgnoreErrorOutput"

    @objc weak var delegate: iTermCoprocessDelegate?
    @objc var mute = false
    @objc let command: String
    @objc private(set) var pid: pid_t
    private(set) var readFileDescriptor: Int32
    private(set) var writeFileDescriptor: Int32
    private(set) var eof = false
    private var output: PTYWriteBuffer? = PTYWriteBuffer()
    private var errors: CoprocessErrorStream?

    init(pid: pid_t, command: String, reading: Int32, writing: Int32, errorFD: Int32 = -1) {
        self.pid = pid
        self.command = command
        readFileDescriptor = reading
        writeFileDescriptor = writing
        if errorFD >= 0 { errors = CoprocessErrorStream(taking: errorFD) }
    }

    deinit { closePipesAndReap() }

    static func start(command: String, environment: [String: String]) throws -> Coprocess {
        let handles = LaunchDescriptors()
        let (stdin, toChild) = try handles.pipe()
        let (fromChild, stdout) = try handles.pipe()
        let (errorFD, stderr) = try handles.pipe()
        for fd in [toChild, fromChild, errorFD] {
            let flags = fcntl(fd, F_GETFL)
            guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
                throw ProcessSpawn.error(errno)
            }
        }
        // Share the PTY filters so diagnostics from the GUI’s malloc debugger
        // are never mistaken for errors printed by the child.
        let inherited = PTYTask.mutableEnvironmentDictionary() as? [String: String] ?? [:]
        let variables = inherited.merging(environment) { _, value in value }
        let child = try ProcessSpawn.start(executable: "/bin/sh", arguments: ["-c", command],
                                           environment: variables.map { "\($0.key)=\($0.value)" },
                                           descriptors: [stdin, stdout, stderr], newSession: false)
        return Coprocess(pid: child, command: command,
                         reading: handles.release(fromChild), writing: handles.release(toChild),
                         errorFD: handles.release(errorFD))
    }

    @MainActor
    @objc(launchedCoprocessWithCommand:environment:)
    static func launch(command: String, environment: [String: String]?) -> Coprocess? {
        do {
            let child = try start(command: command, environment: environment ?? [:])
            let commands = [command] + mostRecentlyUsedCommands().filter { $0 != command }.prefix(19)
            iTermUserDefaults.userDefaults().set(Array(commands), forKey: recentKey)
            return child
        } catch {
            RLog("Coprocess launch failed: \(error)")
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("Failed to launch coprocess.", comment: "Coprocess failed")
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return nil
        }
    }

    static func mostRecentlyUsedCommands() -> [String] {
        iTermUserDefaults.userDefaults().stringArray(forKey: recentKey) ?? []
    }

    static func setSilentlyIgnoreErrors(_ ignore: Bool, fromCommand command: String) {
        let defaults = iTermUserDefaults.userDefaults()
        var commands = defaults.stringArray(forKey: ignoredKey) ?? []
        commands.removeAll { $0 == command }
        if ignore { commands.append(command) }
        defaults.set(commands, forKey: ignoredKey)
    }

    static func shouldIgnoreErrors(fromCommand command: String) -> Bool {
        let commands = iTermUserDefaults.userDefaults().stringArray(forKey: ignoredKey)
        return commands?.contains(command) == true
    }

    var wantsRead: Bool { readFileDescriptor >= 0 && !eof }
    var wantsWrite: Bool { writeFileDescriptor >= 0 && !eof && output?.hasPendingBytes == true }

    func read() -> Data? {
        guard wantsRead else { return nil }
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 1024) { buffer in
            let n = Darwin.read(readFileDescriptor, buffer.baseAddress, buffer.count)
            if n > 0 { return Data(buffer.prefix(n)) }
            if n == 0 || (errno != EAGAIN && errno != EINTR) { eof = true }
            return nil
        }
    }

    @objc(appendData:)
    func append(_ data: Data) { output?.append(data) }

    func write() {
        guard wantsWrite, let output else { return }
        // A PTY read can produce 4 KiB per turn. Give a fast filter enough
        // capacity to catch up without monopolizing the notifier.
        if output.write(to: writeFileDescriptor, limit: 16 * 1024) < 0 {
            close(writeFileDescriptor)
            writeFileDescriptor = -1
            self.output = nil
        }
    }

    @objc func terminate() {
        closePipesAndReap()
        guard let errors else { return }
        self.errors = nil
        errors.finish { [self] message in
            if !message.isEmpty { delegate?.coprocess(self, didTerminateWithErrorOutput: message) }
        }
    }

    private func closePipesAndReap() {
        if pid > 0 {
            kill(pid, SIGTERM)
            TaskNotifier.sharedInstance.waitForProcess(pid)
        }
        pid = -1
        eof = true
        if readFileDescriptor >= 0 { close(readFileDescriptor) }
        if writeFileDescriptor >= 0 { close(writeFileDescriptor) }
        readFileDescriptor = -1
        writeFileDescriptor = -1
        output = nil
    }
}

/// Capture a bounded prefix, including output without a newline. Read and
/// discard excess bytes so that a full stderr pipe cannot deadlock the job.
private final class CoprocessErrorStream {
    private static let capacity = 100_000
    private let queue = DispatchQueue(label: "Latterm coprocess stderr", qos: .utility)
    private let source: DispatchSourceRead
    private let fd: Int32
    private var bytes = Data()
    private var truncated = false
    private var completion: (@MainActor (String) -> Void)?
    private var ended = false

    init(taking fd: Int32) {
        self.fd = fd
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.readAvailable() }
        source.setCancelHandler { close(fd) }
        source.activate()
    }

    deinit { source.cancel() }

    func finish(_ completion: @escaping @MainActor (String) -> Void) {
        queue.async { [self] in
            self.completion = completion
            if ended { return complete() }
            readAvailable()
            if !ended {
                // A descendant may have inherited stderr and outlive the
                // filter. Allow its final output, but never wait indefinitely.
                queue.asyncAfter(deadline: .now() + 2) { [self] in complete() }
            }
        }
    }

    private func readAvailable() {
        guard !ended else { return }
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 8192) { buffer in
            for _ in 0..<16 {
                let n = Darwin.read(fd, buffer.baseAddress, buffer.count)
                if n < 0, errno == EINTR { continue }
                if n < 0, errno == EAGAIN { return }
                guard n > 0 else { return complete() }
                let accepted = min(n, Self.capacity - bytes.count)
                if accepted < n { truncated = true }
                if accepted > 0 { bytes.append(contentsOf: buffer.prefix(accepted)) }
            }
        }
    }

    private func complete() {
        ended = true
        source.cancel()
        guard let completion else { return }
        self.completion = nil
        var message = String(decoding: bytes, as: UTF8.self)
        if truncated { message += "\n-- output truncated --\n" }
        let result = message
        DispatchQueue.main.async { completion(result) }
    }
}
