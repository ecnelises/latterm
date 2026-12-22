import Darwin
import Foundation
import Synchronization

@objc enum MultiServerFailure: Int {
    case connectionLost, noSuchChild, cannotWait, unknown, forkFailed, preemptiveWaitResponse
    case io, invalidMessage, cannotConnect, alreadyWaited

    func error(code: Int32? = nil) -> NSError {
        NSError(domain: MultiServerClient.errorDomain, code: rawValue,
                userInfo: code.map { ["code": NSNumber(value: $0)] })
    }
}

@objc protocol MultiServerClientDelegate: AnyObject {
    func client(_ client: MultiServerClient, discovered child: MultiServerChild)
    func client(_ client: MultiServerClient, childDidTerminate child: MultiServerChild)
    func clientDidClose(_ client: MultiServerClient)
}

/// One control channel, one reader and one ordered stream of requests.
/// The client publishes initial jobs only after *all* their descriptors and
/// detached bytes have arrived. A partial handshake is never adoptable.
@objc final class MultiServerClient: NSObject {
    typealias LaunchReply = (MultiServerChild?, NSError?) -> Void
    private enum Phase { case idle, hello, handshake, reports, ready, closed }
    private let path: String
    private let maximumVersion: Int32
    private let executable: () -> String?
    private let spawn: Bool
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<Void>()
    private let transport: MultiServerTransport
    private let inventory = MultiServerChildInventory()
    private var phase = Phase.idle
    private var opening: ((Bool) -> Void)?
    private var launches = [UInt64: LaunchReply]()
    private var remaining: Int32 = 0
    private var outputBudget = 0
    private let timeout: DispatchTimeInterval
    private var timer: DispatchSourceTimer?

    // These three values are also read by the connection pool.
    private let launched = Synchronization.Atomic(false)
    private let version = Synchronization.Atomic<Int32>(0)
    private let pid = Synchronization.Atomic<pid_t>(-1)

    @objc static let errorDomain = "iTermFileDescriptorMultiClientErrorDomain"
    @objc weak var delegate: MultiServerClientDelegate?
    @objc var serverPID: pid_t { pid.load(ordering: .acquiring) }
    @objc var protocolVersion: Int32 { version.load(ordering: .acquiring) }
    var belongsToCurrentProcess: Bool { JobServerProcess.shared.owns(serverPID, at: path) }
    @objc var didLaunchDaemon: Bool { launched.load(ordering: .acquiring) }

    @objc(initWithPath:)
    convenience init(path: String) {
        self.init(path: path, executable: JobServerProcess.installedExecutable,
                  maximumVersion: Int32(iTermMultiServerProtocolVersion4),
                  spawn: iTermAdvancedSettingsModel.usePosixSpawn())
    }

    @objc(initWithPath:executable:maximumVersion:spawn:)
    convenience init(path: String, executable: String, maximumVersion: Int32, spawn: Bool) {
        self.init(path: path, executable: { executable }, maximumVersion: maximumVersion, spawn: spawn)
    }

    init(path: String, executable: @escaping () -> String?, maximumVersion: Int32, spawn: Bool,
         timeout: DispatchTimeInterval = .seconds(15)) {
        self.path = path
        self.maximumVersion = maximumVersion
        self.executable = executable
        self.spawn = spawn
        self.timeout = timeout
        let queue = DispatchQueue(label: "app.latterm.job-server.client")
        self.queue = queue
        transport = MultiServerTransport(queue: queue)
        super.init()
        queue.setSpecific(key: queueKey, value: ())
    }

    @objc(connectAllowingLaunch:completion:)
    func connect(allowLaunch: Bool, completion: @escaping (Bool) -> Void) {
        queue.async {
            guard self.phase == .idle else { return completion(false) }
            self.opening = completion
            var readFD: Int32 = -1
            switch MultiServerEndpoint.connect(path: self.path, readFD: &readFD) {
            case .success:
                guard self.transport.installReader(taking: readFD) else { return self.close() }
                self.phase = .hello
                self.receive()
            case .connectFailed:
                guard allowLaunch, self.launchServer() else { return self.close() }
                self.handshake()
            case .fatalError:
                self.close()
            }
        }
    }

    private func launchServer() -> Bool {
        guard let executable = executable() else { return false }
        var readFD: Int32 = -1
        var writeFD: Int32 = -1
        let server = MultiServerEndpoint.launch(path: path, executable: executable, spawn: spawn,
                                               disclaim: iTermAdvancedSettingsModel.disclaimChildren(),
                                               readFD: &readFD, writeFD: &writeFD)
        guard server > 0 else { return false }
        launched.store(true, ordering: .releasing)
        JobServerProcess.shared.watch(server, at: path)
        // Take both descriptors even if configuring the first one fails.
        let reading = transport.installReader(taking: readFD)
        let writing = transport.installWriter(taking: writeFD)
        return reading && writing
    }

    private func handshake() {
        phase = .handshake
        guard let request = MultiServerRequest.handshake(maximumVersion: maximumVersion) else { return close() }
        armTimeout()
        transport.send(request, handoff: false) { [weak self] ok in
            guard let self, self.phase == .handshake else { return }
            if ok { self.receive() } else { self.close() }
        }
    }

    // A listening socket alone is no guarantee that its owner can answer.
    // Bound the time between handshake frames without timing out idle jobs.
    private func armTimeout() {
        if timer == nil {
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.setEventHandler { [weak self] in
                guard let self, self.opening != nil else { return }
                RLog("Job server handshake stalled in \(self.phase)")
                self.close()
            }
            timer = source
            source.activate()
        }
        timer?.schedule(deadline: .now() + timeout)
    }

    private func receive() {
        if phase != .ready { armTimeout() }
        let frame = MultiServerFrame(outputBudget: phase == .reports ? outputBudget : 0)
        transport.receive(frame) { [weak self] status in
            guard let self, self.phase != .closed else { return }
            guard status == .complete, let message = frame.decoded?.pointee else { return self.close() }
            self.consume(message, frame: frame)
        }
    }

    private func consume(_ message: iTermMultiServerServerOriginatedMessage, frame: MultiServerFrame) {
        switch phase {
        case .hello:
            guard message.type == iTermMultiServerRPCTypeHello,
                  transport.installWriter(taking: frame.takeFileDescriptor()) else { return close() }
            handshake()
        case .handshake:
            guard message.type == iTermMultiServerRPCTypeHandshake else { return close() }
            let reply = message.payload.handshake
            guard reply.pid > 0, reply.protocolVersion >= iTermMultiServerProtocolVersion2,
                  reply.protocolVersion <= maximumVersion else { return close() }
            pid.store(reply.pid, ordering: .releasing)
            version.store(reply.protocolVersion, ordering: .releasing)
            remaining = reply.numChildren
            outputBudget = extended ? Int(iTermMultiServerMaximumOutputPerServer) : 0
            phase = .reports
            continueHandshake()
        case .reports:
            guard message.type == iTermMultiServerRPCTypeReportChild else { return close() }
            let report = message.payload.reportChild
            guard (report.isLast != 0) == (remaining == 1),
                  (report.uniqueId != 0) == extended, let tty = report.tty,
                  Int(report.outputLength) == (frame.replay?.length ?? 0),
                  let child = MultiServerChild(pid: report.pid, launchID: report.uniqueId, tty: tty,
                                               taking: frame.takeFileDescriptor(), terminated: report.terminated != 0,
                                               queue: queue, client: self, replay: frame.replay) else { return close() }
            inventory.discover(child)
            remaining -= 1
            outputBudget -= Int(report.outputLength)
            continueHandshake()
        case .ready:
            guard dispatch(message, frame: frame) else { return close() }
            receive()
        case .idle, .closed:
            close()
        }
    }

    private var extended: Bool { protocolVersion >= iTermMultiServerProtocolVersion3 }
    private var identified: Bool { protocolVersion >= iTermMultiServerProtocolVersion4 }

    private func continueHandshake() {
        guard remaining == 0 else { return receive() }
        timer?.cancel()
        timer = nil
        phase = .ready
        for child in inventory.children { delegate?.client(self, discovered: child) }
        let completion = opening
        opening = nil
        completion?(true)
        receive()
    }

    private func dispatch(_ message: iTermMultiServerServerOriginatedMessage, frame: MultiServerFrame) -> Bool {
        switch message.type {
        case iTermMultiServerRPCTypeLaunch:
            launchedChild(message.payload.launch, frame: frame)
        case iTermMultiServerRPCTypeWait:
            let reply = message.payload.wait
            guard identified == (reply.uniqueId != 0) else { return false }
            waited(reply)
        case iTermMultiServerRPCTypeTermination:
            let event = message.payload.termination
            guard identified == (event.uniqueId != 0) else { return false }
            if let child = inventory.match(pid: event.pid, launchID: event.uniqueId) {
                child.didTerminate()
                delegate?.client(self, childDidTerminate: child)
            }
        case iTermMultiServerRPCTypeHandoff:
            let receipt = message.payload.handoff
            return identified && transport.receiveReceipt(pid: receipt.pid, launchID: receipt.uniqueId,
                                                          accepted: receipt.accepted != 0)
        default:
            return false
        }
        return true
    }

    @objc(launchChild:completion:)
    func launch(_ request: MultiServerLaunch, completion: @escaping LaunchReply) {
        queue.async {
            guard self.phase == .ready else { return completion(nil, MultiServerFailure.connectionLost.error()) }
            guard self.launches[request.launchID] == nil else {
                return completion(nil, MultiServerFailure.invalidMessage.error())
            }
            self.launches[request.launchID] = completion
            self.send(request.data)
        }
    }

    private func launchedChild(_ reply: iTermMultiServerResponseLaunch, frame: MultiServerFrame) {
        guard let completion = launches.removeValue(forKey: reply.uniqueId) else {
            // Leave any unclaimed descriptor with the frame.
            RLog("Ignoring a reply for unknown launch \(reply.uniqueId)")
            return
        }
        guard reply.status == 0 else { return completion(nil, MultiServerFailure.forkFailed.error(code: reply.status)) }
        guard let tty = reply.tty,
              let child = MultiServerChild(pid: reply.pid, launchID: extended ? reply.uniqueId : 0, tty: tty,
                                           taking: frame.takeFileDescriptor(), terminated: false,
                                           queue: queue, client: self, replay: nil) else {
            return completion(nil, MultiServerFailure.io.error())
        }
        inventory.discover(child)
        completion(child, nil)
    }

    @objc(waitForChild:removePreemptively:completion:)
    func wait(for child: MultiServerChild, removing: Bool, completion: MultiServerChild.Reply? = nil) {
        queue.async {
            guard self.phase == .ready else {
                completion?(nil, MultiServerFailure.connectionLost.error())
                return
            }
            guard self.inventory.contains(child) else {
                let reason: MultiServerFailure = child.terminationStatus == nil ? .noSuchChild : .alreadyWaited
                completion?(nil, reason.error())
                return
            }
            switch child.beginWait(removing: removing, reply: completion ?? { _, _ in }) {
            case .send:
                self.sendWait(for: child, removing: removing)
            case .joined:
                break
            case .alreadyWaited:
                completion?(nil, MultiServerFailure.alreadyWaited.error())
            case .alreadyRemoving:
                completion?(nil, MultiServerFailure.preemptiveWaitResponse.error())
            }
        }
    }

    private func sendWait(for child: MultiServerChild, removing: Bool) {
        guard let data = MultiServerRequest.wait(for: child.pid, launchID: identified ? child.launchID : 0,
                                                removePreemptively: removing) else { return close() }
        send(data)
    }

    private func waited(_ reply: iTermMultiServerResponseWait) {
        guard let child = inventory.match(pid: reply.pid, launchID: reply.uniqueId) else { return }
        let failure: MultiServerFailure?
        switch reply.resultType {
        case iTermMultiServerResponseWaitResultTypeStatusIsValid.rawValue: failure = nil
        case iTermMultiServerResponseWaitResultTypeNotTerminated.rawValue: failure = .cannotWait
        case iTermMultiServerResponseWaitResultTypePreemptive.rawValue: failure = .preemptiveWaitResponse
        case iTermMultiServerResponseWaitResultTypeNoSuchChild.rawValue: failure = .noSuchChild
        default: failure = .unknown
        }
        let running = failure == .cannotWait
        if !running { inventory.remove(child) }
        let status = failure == nil ? NSNumber(value: reply.status) : nil
        if child.finishWait(status: status, error: failure?.error(), stillRunning: running) {
            sendWait(for: child, removing: true)
        }
    }

    // The quit barrier takes its group snapshot as soon as this returns.
    // The write itself can finish later, but its ticket must exist now.
    func handoffChild(_ child: MultiServerChild, keepReading: Bool) {
        guard child.launchID != 0 else { return }
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            handoff(child, keepReading: keepReading)
        } else {
            queue.sync { handoff(child, keepReading: keepReading) }
        }
    }

    private func handoff(_ child: MultiServerChild, keepReading: Bool) {
        guard phase == .ready, inventory.contains(child),
              let data = MultiServerRequest.handoff(pid: child.pid, launchID: child.launchID,
                                                    consumed: child.replay?.consumed ?? 0,
                                                    keepReading: keepReading) else { return }
        let confirm = keepReading && identified
        if confirm && !transport.expectReceipt(pid: child.pid, launchID: child.launchID) { return }
        send(data, handoff: keepReading && !confirm)
    }

    private func send(_ data: Data, handoff: Bool = false) {
        transport.send(data, handoff: handoff) { [weak self] ok in
            if !ok { self?.close() }
        }
    }

    @objc func disconnect() { queue.async { self.close() } }

    private func close() {
        guard phase != .closed else { return }
        phase = .closed
        timer?.cancel()
        timer = nil
        transport.close()
        let connected = opening
        opening = nil
        let pending = launches
        launches.removeAll()
        let error = MultiServerFailure.connectionLost.error()
        for callback in pending.values { callback(nil, error) }
        for child in inventory.drain() {
            _ = child.finishWait(status: nil, error: error, stillRunning: false)
        }
        connected?(false)
        delegate?.clientDidClose(self)
    }
}
