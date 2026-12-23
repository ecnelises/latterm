import Darwin
import Foundation
import Synchronization

/// A local PTY is either the application's direct child or the sole job
/// of a compatibility helper. Only the latter has a reconnectable socket.
@objc final class SingleJobManager: NSObject, iTermJobManager {
    private struct Job {
        var master: Int32 = -1
        var child: pid_t = -1
        var helper: pid_t = -1
        var socket: Int32 = -1
        var tty: String?

        var waitPID: pid_t { helper > 0 ? helper : child }

        mutating func takeSocket() -> Int32 {
            defer { socket = -1 }
            return socket
        }

        func closeDescriptors() {
            if socket >= 0 { Darwin.close(socket) }
            if master >= 0 { Darwin.close(master) }
        }

        func discardLaunch() {
            // The task was stopped before the main queue could register it.
            if child > 0 { Darwin.kill(child, SIGHUP) }
            if helper > 0 { Darwin.kill(helper, SIGUSR1) }
            closeDescriptors()
            TaskNotifier.sharedInstance.waitForProcess(waitPID)
        }
    }

    private struct State {
        enum Phase { case idle, launching, running, stopping, ended, closed }
        var job = Job()
        var phase = Phase.idle
        var tracked = false
    }

    private let state = Synchronization.Mutex(State())
    private let serial: DispatchQueue
    @objc let usesServer: Bool
    var queue: DispatchQueue! { serial }
    static func available() -> Bool { true }

    @objc(initWithQueue:server:)
    init(queue: DispatchQueue, server: Bool) {
        self.serial = queue
        self.usesServer = server
    }

    convenience init(queue: DispatchQueue!) {
        self.init(queue: queue, server: false)
    }

    deinit { _ = closeFileDescriptor() }

    var fd: Int32 {
        get { state.withLock { $0.job.master } }
        set {
            state.withLock {
                it_assert($0.job.master == -1 || $0.job.master == newValue)
                $0.job.master = newValue
            }
        }
    }
    var tty: String? {
        get { state.withLock { $0.job.tty } }
        set { state.withLock { $0.job.tty = newValue } }
    }
    var externallyVisiblePid: pid_t { state.withLock { $0.job.child } }
    var hasJob: Bool { state.withLock { $0.phase == .launching || $0.job.child > 0 } }
    var pidToWaitOn: pid_t { state.withLock { $0.job.waitPID } }
    var isSessionRestorationPossible: Bool {
        state.withLock { $0.phase == .running && $0.job.helper > 0 && $0.job.child > 0 }
    }
    var sessionRestorationIdentifier: Any? {
        state.withLock { $0.phase == .running && $0.job.helper > 0 ? NSNumber(value: $0.job.helper) : nil }
    }
    var ioAllowed: Bool { fd >= 0 }
    var isReadOnly: Bool { false }

    private func begin() -> Bool {
        state.withLock {
            guard $0.phase == .idle, $0.job.master < 0 else { return false }
            $0.phase = .launching
            return true
        }
    }

    private func fail() {
        state.withLock { if $0.phase == .launching { $0.phase = .idle } }
    }

    func forkAndExec(with ttyState: iTermTTYState, argpath: String?, argv: [String]?,
                     initialPwd: String?, newEnviron: [String]?, task: iTermTask?,
                     completion: ((iTermJobManagerForkAndExecStatus, NSNumber?) -> Void)?) {
        guard let argpath, let argv, let newEnviron, let task, begin() else {
            DispatchQueue.main.async { completion?(.failedToFork, NSNumber(value: EINVAL)) }
            return
        }
        serial.async {
            guard self.state.withLock({ $0.phase == .launching }) else {
                DispatchQueue.main.async { completion?(.taskDiedImmediately, nil) }
                return
            }
            var tty = ttyState
            do {
                let launch = try PTYProcessLaunch.start(command: argpath, arguments: argv, environment: newEnviron,
                                                        directory: initialPwd, state: &tty, server: self.usesServer)
                let job = self.receive(launch)
                DispatchQueue.main.async {
                    guard let job else {
                        self.fail()
                        completion?(.taskDiedImmediately, nil)
                        return
                    }
                    let installed = self.install(job, task: task)
                    completion?(installed ? .success : .taskDiedImmediately, nil)
                }
            } catch {
                self.fail()
                let code = NSNumber(value: (error as NSError).code)
                DispatchQueue.main.async { completion?(.failedToFork, code) }
            }
        }
    }

    private func receive(_ launch: PTYProcessLaunch) -> Job? {
        guard usesServer else {
            return Job(master: launch.takeMaster(), child: launch.pid, tty: launch.tty)
        }
        // A dedicated helper sends back its own copy of the PTY. The bounded
        // handshake runs on this task's queue. UI and notifier reads use state.
        Darwin.close(launch.takeMaster())
        let death = launch.takeDeathPipe()
        defer { Darwin.close(death) }
        var connection = iTermFileDescriptorClientRead(launch.takeConnection(), death)
        connection.serverPid = launch.pid
        guard var job = Self.receive(connection) else {
            Darwin.kill(launch.pid, SIGUSR1)
            TaskNotifier.sharedInstance.waitForProcess(launch.pid)
            return nil
        }
        job.tty = launch.tty
        return job
    }

    private static func receive(_ connection: iTermFileDescriptorServerConnection) -> Job? {
        guard connection.ok != 0 else { return nil }
        let job = Job(master: connection.ptyMasterFd, child: connection.childPid,
                      helper: connection.serverPid, socket: connection.socketFd)
        let flags = fcntl(job.master, F_GETFL)
        guard job.child > 0, job.helper > 0, job.socket >= 0, flags >= 0,
              fcntl(job.master, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(job.master, F_SETFL, flags | O_NONBLOCK) == 0 else {
            job.closeDescriptors()
            return nil
        }
        return job
    }

    // A reservation may outlive the window that requested it. Keep both
    // descriptors together until a single task actually claims them.
    private final class Reservation: NSObject, iTermJobManagerPartialResult {
        weak var owner: SingleJobManager?
        var job: Job?
        var shouldRegister: Bool { job != nil }

        init(job: Job, owner: SingleJobManager) {
            self.job = job
            self.owner = owner
        }

        deinit {
            if let job {
                job.closeDescriptors()
                owner?.fail()
            }
        }
    }

    func reserve(_ connection: iTermFileDescriptorServerConnection) -> iTermJobManagerPartialResult? {
        guard let job = Self.receive(connection) else { return nil }
        guard usesServer, begin() else {
            job.closeDescriptors()
            return nil
        }
        return Reservation(job: job, owner: self)
    }

    func finishAttaching(_ result: iTermJobManagerPartialResult!, task: iTermTask!) -> iTermJobManagerAttachResults {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let reservation = result as? Reservation, reservation.owner === self,
              let job = reservation.job, let task else { return [] }
        reservation.job = nil
        guard install(job, task: task, restoring: true) else { return [] }
        return [.attached, .registered]
    }

    // Saved legacy layouts complete synchronously after connecting the socket.
    func attach(toServer connection: iTermGeneralServerConnection, withProcessID pid: NSNumber?,
                task: iTermTask?, completion: ((iTermJobManagerAttachResults) -> Void)?) {
        guard connection.type == .mono, let reservation = reserve(connection.mono),
              pid == nil || pid == NSNumber(value: connection.mono.serverPid) else {
            completion?([])
            return
        }
        let result = finishAttaching(reservation, task: task)
        if let pid, result.contains(.registered) {
            MainActor.assumeIsolated { OrphanServerAdopter.shared?.didRestore(serverPID: pid.int32Value) }
        }
        completion?(result)
    }

    private func install(_ job: Job, task: iTermTask, restoring: Bool = false) -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        let claimed = state.withLock {
            guard $0.phase == .launching else { return false }
            $0.job = job
            $0.phase = .running
            return true
        }
        guard claimed else {
            if restoring { job.closeDescriptors() } else { job.discardLaunch() }
            return false
        }
        PTYTask.trackJobProcess(job.child)
        TaskNotifier.sharedInstance.register(task)
        let active = state.withLock {
            guard $0.phase == .running else { return false }
            $0.tracked = true
            return true
        }
        if !active {
            TaskNotifier.sharedInstance.deregister(task)
            PTYTask.untrackJobProcess(job.child)
        }
        return active
    }

    func kill(with mode: iTermJobManagerKillingMode) {
        let stop = state.withLock { state -> (job: Job, untrack: Bool, socket: Int32)? in
            switch state.phase {
            case .closed, .ended: return nil
            case .stopping where mode != .brokenPipe && mode != .force: return nil
            default: break
            }
            let finished = mode == .brokenPipe || (mode == .forceUnrestorable && usesServer)
            state.phase = finished ? .ended : .stopping
            let socket = finished ? state.job.takeSocket() : -1
            defer { state.tracked = false }
            return (state.job, state.tracked, socket)
        }
        guard let stop else { return }
        let job = stop.job
        if stop.untrack { PTYTask.untrackJobProcess(job.child) }
        if job.child > 0 {
            switch mode {
            case .regular, .forceUnrestorable: Darwin.kill(job.child, SIGHUP)
            case .force: Darwin.kill(job.child, SIGKILL)
            case .processGroup: killpg(job.child, SIGHUP)
            case .brokenPipe: break
            @unknown default: break
            }
        }
        if stop.socket >= 0 {
            // A helper owns only this job. SIGUSR1 breaks its accept loop
            // and unlinks its reconnect socket even if the shell has exited.
            Darwin.kill(job.helper, mode == .forceUnrestorable ? SIGKILL : SIGUSR1)
            Darwin.close(stop.socket)
            TaskNotifier.sharedInstance.waitForProcess(job.helper)
        }
    }

    func closeFileDescriptor() -> Bool {
        let previous = state.withLock { state in
            let previous = state
            state = State(phase: .closed)
            return previous
        }
        if previous.tracked { PTYTask.untrackJobProcess(previous.job.child) }
        previous.job.closeDescriptors()
        if previous.job.waitPID > 0 { TaskNotifier.sharedInstance.waitForProcess(previous.job.waitPID) }
        return previous.job.master >= 0
    }
}

@objc final class PTYJobManagers: NSObject {
    @objc(defaultManagerWithQueue:)
    static func defaultManager(queue: DispatchQueue) -> iTermJobManager {
        let server = iTermAdvancedSettingsModel.runJobsInServers()
        if server, iTermAdvancedSettingsModel.multiserver(), let manager = MultiServerJobManager(queue: queue) {
            return manager
        }
        return SingleJobManager(queue: queue, server: server)
    }

    @objc(managerForConnectionType:current:queue:)
    static func manager(for type: iTermGeneralServerConnectionType, current: iTermJobManager,
                        queue: DispatchQueue) -> iTermJobManager? {
        switch type {
        case .mono:
            if let manager = current as? SingleJobManager, manager.usesServer { return manager }
            return SingleJobManager(queue: queue, server: true)
        case .multi:
            return (current as? MultiServerJobManager) ?? MultiServerJobManager(queue: queue)
        @unknown default:
            return nil
        }
    }
}
