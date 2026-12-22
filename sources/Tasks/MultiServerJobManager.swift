import Darwin
import Foundation
import Synchronization

/// A partial attachment describes the exact job a pane reserved. Checking
/// the object at registration prevents a stale reply from attaching a
/// different job or handing two PTY readers the same descriptor.
private final class JobAttachment: NSObject, iTermJobManagerPartialResult {
    let child: MultiServerChild?
    let client: MultiServerClient?
    let identity: MultiServerJobIdentity?

    override init() {
        child = nil
        client = nil
        identity = nil
    }

    init(child: MultiServerChild, client: MultiServerClient, socket: Int32) {
        self.child = child
        self.client = client
        identity = MultiServerJobIdentity(socket: socket, pid: child.pid, launchID: child.launchID)
    }

    var shouldRegister: Bool {
        // An extended job that exited offline may have a saved prefix
        // and final bytes on the master. Read both before delivering EOF.
        guard let child, child.fd >= 0 else { return false }
        return child.launchID != 0 || !child.hasTerminated
    }
}

@objc(iTermMultiServerJobManager)
class MultiServerJobManager: NSObject, iTermJobManager {
    private struct State {
        enum Phase { case idle, opening, reserved, registered, stopping, handedOff, closed }
        var phase = Phase.idle
        var job: JobAttachment?
        var tracking = false
    }
    private let state = Synchronization.Mutex(State())
    private let serial: DispatchQueue
    private let pool: JobServerPool
    var queue: DispatchQueue! { serial }

    init(queue: DispatchQueue, pool: JobServerPool) {
        serial = queue
        self.pool = pool
    }

    private static var hasSocketDirectory: Bool {
        MultiServerSocketPaths.current.path(for: 1000, allowCreation: true) != nil
    }

    class func available() -> Bool {
        iTermAdvancedSettingsModel.multiserver() && hasSocketDirectory
    }

    required convenience init?(queue: DispatchQueue!) {
        guard let queue, Self.hasSocketDirectory else { return nil }
        self.init(queue: queue, pool: .shared)
    }

    // The notifier reads these on its hot path. Never wait on a manager
    // queue or keep an independently mutable cached copy of the child.
    private var job: JobAttachment? { state.withLock { $0.job } }
    var fd: Int32 {
        get { job?.child?.fd ?? -1 }
        set { it_assert(newValue == -1) }
    }
    var tty: String? {
        get { job?.child?.tty }
        set { it_assert(newValue == job?.child?.tty) }
    }
    var externallyVisiblePid: pid_t { job?.child?.pid ?? 0 }
    var hasJob: Bool { state.withLock { $0.phase == .opening || $0.job != nil } }
    var sessionRestorationIdentifier: Any? { job?.identity?.restorationIdentifier }
    var pidToWaitOn: pid_t { -1 }
    var isSessionRestorationPossible: Bool { job?.child?.hasTerminated == false }
    var ioAllowed: Bool { fd >= 0 }
    var isReadOnly: Bool { false }

    private func begin() -> Bool {
        state.withLock {
            guard $0.phase == .idle else { return false }
            $0.phase = .opening
            return true
        }
    }

    private func failed() {
        state.withLock { if $0.phase == .opening { $0.phase = .idle } }
    }

    @objc(claimChild:client:socketNumber:)
    func claim(_ child: MultiServerChild, client: MultiServerClient, socket: Int32) -> iTermJobManagerPartialResult? {
        let attachment = JobAttachment(child: child, client: client, socket: socket)
        guard attachment.identity != nil else { return nil }
        return state.withLock {
            guard $0.phase == .idle || $0.phase == .opening else { return nil }
            $0.phase = .reserved
            $0.job = attachment
            return attachment
        }
    }

    func forkAndExec(with ttyState: iTermTTYState, argpath: String?, argv: [String]?,
                     initialPwd: String?, newEnviron: [String]?, task: iTermTask?,
                     completion: ((iTermJobManagerForkAndExecStatus, NSNumber?) -> Void)?) {
        guard let argpath, let argv, let initialPwd, let newEnviron, let task,
              let request = MultiServerLaunch(executable: argpath, arguments: argv, environment: newEnviron,
                                              directory: initialPwd, ttyState: ttyState), begin() else {
            completion?(.serverError, nil)
            return
        }
        pool.forNewJob(on: serial) { connection in
            guard let connection, self.state.withLock({ $0.phase == .opening }) else {
                self.failed()
                completion?(.serverLaunchFailed, nil)
                return
            }
            let client = connection.client
            let socket = connection.number
            client.launch(request) { [weak client] child, error in
                let owner = client
                self.serial.async {
                    guard let child, let client = owner else {
                        self.failed()
                        if let error, error.domain == MultiServerClient.errorDomain,
                           error.code == MultiServerFailure.forkFailed.rawValue {
                            completion?(.failedToFork, error.userInfo["code"] as? NSNumber)
                        } else {
                            completion?(.serverError, nil)
                        }
                        return
                    }
                    DispatchQueue.main.async {
                        guard let result = self.claim(child, client: client, socket: socket) else {
                            // The pane was closed while the helper was launching its job.
                            Self.signal(child, for: .regular)
                            client.wait(for: child, removing: true)
                            child.closeFileDescriptor()
                            completion?(.serverError, nil)
                            return
                        }
                        let attached = self.finishAttaching(result, task: task)
                        completion?(attached.contains(.registered) ? .success : .serverError, nil)
                    }
                }
            }
        }
    }

    func attach(toServer connection: iTermGeneralServerConnection, withProcessID pid: NSNumber?,
                task: iTermTask?, completion: ((iTermJobManagerAttachResults) -> Void)?) {
        guard let task else {
            DispatchQueue.main.async { completion?([]) }
            return
        }
        restore(connection, pid: pid) { result in
            DispatchQueue.main.async { completion?(self.finishAttaching(result, task: task)) }
        }
    }

    func asyncPartialAttach(toServer connection: iTermGeneralServerConnection, withProcessID pid: NSNumber,
                            completion: @escaping (iTermJobManagerPartialResult) -> Void) {
        restore(connection, pid: pid, completion: completion)
    }

    private func restore(_ connection: iTermGeneralServerConnection, pid: NSNumber?,
                         completion: @escaping (iTermJobManagerPartialResult) -> Void) {
        guard connection.type == .multi,
              let identity = MultiServerJobIdentity(socket: connection.multi.number,
                                                    pid: connection.multi.pid,
                                                    launchID: connection.multi.launchID),
              pid == nil || pid == NSNumber(value: identity.pid), begin() else {
            serial.async { completion(JobAttachment()) }
            return
        }
        pool.claim(identity, on: serial) { server, child in
            guard let server, let child else {
                self.failed()
                completion(JobAttachment())
                return
            }
            guard let result = self.claim(child, client: server.client, socket: server.number) else {
                self.pool.returnUnclaimed(child, on: server)
                completion(JobAttachment())
                return
            }
            if child.hasTerminated, child.launchID == 0 {
                server.client.wait(for: child, removing: false) { _, _ in
                    self.serial.async { completion(result) }
                }
            } else {
                completion(result)
            }
        }
    }

    @discardableResult
    func finishAttaching(_ result: iTermJobManagerPartialResult!, task: iTermTask!) -> iTermJobManagerAttachResults {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let result = result as? JobAttachment, let child = result.child, let task,
              state.withLock({ state in
                  guard state.job === result, state.phase == .reserved else { return false }
                  state.phase = .registered
                  return true
              }) else { return [] }
        guard result.shouldRegister else {
            task.brokenPipe()
            return .attached
        }
        let track = !child.hasTerminated
        task.pendingOutput = child.replay
        if track { PTYTask.trackJobProcess(child.pid) }
        TaskNotifier.sharedInstance.register(task)
        let current = state.withLock {
            guard $0.job === result, $0.phase == .registered else { return false }
            $0.tracking = track
            return true
        }
        if !current {
            TaskNotifier.sharedInstance.deregister(task)
            if track { PTYTask.untrackJobProcess(child.pid) }
            return []
        }
        return [.attached, .registered]
    }

    @objc func prepareForHandoff() {
        let selected = state.withLock { state -> MultiServerChild? in
            guard state.phase == .registered || state.phase == .reserved else { return nil }
            state.phase = .handedOff
            return state.job?.child
        }
        selected?.prepareForHandoff()
    }

    func closeFileDescriptor() -> Bool {
        let (previous, tracking) = state.withLock { state in
            let previous = (state.job, state.tracking)
            state = State(phase: .closed)
            return previous
        }
        guard let child = previous?.child else { return false }
        if tracking { PTYTask.untrackJobProcess(child.pid) }
        child.closeFileDescriptor()
        return true
    }

    // A daemon can own jobs for many panes. Signal only the job's group
    // and ask the server to forget only that job on its next handshake.
    @objc(signalChild:forMode:)
    static func signal(_ child: MultiServerChild, for mode: iTermJobManagerKillingMode) {
        guard child.pid > 0, !child.hasTerminated else { return }
        let signal: Int32
        switch mode {
        case .regular, .forceUnrestorable, .processGroup: signal = SIGHUP
        case .force: signal = SIGKILL
        case .brokenPipe: return
        @unknown default: return
        }
        killpg(child.pid, signal)
    }

    func kill(with mode: iTermJobManagerKillingMode) {
        let (job, tracking) = state.withLock { state -> (JobAttachment?, Bool) in
            switch state.phase {
            case .handedOff, .stopping, .closed: return (nil, false)
            case .idle, .opening, .reserved, .registered: state.phase = .stopping
            }
            defer { state.tracking = false }
            return (state.job, state.tracking)
        }
        guard let child = job?.child else { return }
        if tracking { PTYTask.untrackJobProcess(child.pid) }
        Self.signal(child, for: mode)
        job?.client?.wait(for: child, removing: true)
    }
}
