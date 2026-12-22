import Darwin
import Foundation
import Synchronization

@objc enum MultiServerWaitAction: Int {
    case send, joined, alreadyWaited, alreadyRemoving
}

/// One PTY borrowed from a job server. Reading the descriptor and observing
/// termination must never wait for the control queue. Only that queue sends
/// wait requests and routes replies to their original callers.
@objc final class MultiServerChild: NSObject {
    @objc let pid: pid_t
    @objc let launchID: UInt64
    @objc let tty: String
    @objc let replay: MultiServerReplay?
    private weak var client: iTermFileDescriptorMultiClient?
    private let descriptor: Synchronization.Atomic<Int32>
    private struct Exit {
        var terminated: Bool
        var status: Int32?
    }
    private let exit: Synchronization.Mutex<Exit>

    typealias Reply = (NSNumber?, NSError?) -> Void
    private let queue: DispatchQueue
    private var replies = [Reply]()
    private var deferredRemoval: Reply?
    private var removing = false

    @objc(initWithProcessID:launchID:tty:takingDescriptor:terminated:queue:client:replay:)
    init?(pid: pid_t, launchID: UInt64, tty: UnsafePointer<CChar>, taking fd: Int32, terminated: Bool,
          queue: DispatchQueue, client: iTermFileDescriptorMultiClient?, replay: MultiServerReplay?) {
        guard fd >= 0 else { return nil }
        let flags = fcntl(fd, F_GETFL)
        guard pid > 0, flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            close(fd)
            return nil
        }
        self.pid = pid
        self.launchID = launchID
        self.tty = String(validatingCString: tty) ?? ""
        self.replay = replay
        self.queue = queue
        self.client = client
        descriptor = Synchronization.Atomic(fd)
        exit = Synchronization.Mutex(Exit(terminated: terminated))
        super.init()
        replay?.onCompletion = { [weak self] in
            guard let self else { return }
            self.client?.handoffChild(self, keepReading: false)
        }
    }

    deinit { closeFileDescriptor() }

    override var description: String { "<MultiServerChild pid=\(pid) fd=\(fd)>" }
    @objc var fd: Int32 { descriptor.load(ordering: .acquiring) }
    @objc var hasTerminated: Bool { exit.withLock { $0.terminated } }
    @objc var terminationStatus: NSNumber? { exit.withLock { $0.status.map(NSNumber.init(value:)) } }

    @objc func prepareForHandoff() { client?.handoffChild(self, keepReading: true) }

    @objc func closeFileDescriptor() {
        let old = descriptor.exchange(-1, ordering: .acquiringAndReleasing)
        if old >= 0 { close(old) }
    }

    @objc func didTerminate() { exit.withLock { $0.terminated = true } }

    /// A wait response carries a PID, not a request ID. There may be only
    /// one in flight per child. A poll must not swallow a concurrent close.
    @objc(beginWaitRemoving:reply:)
    func beginWait(removing remove: Bool, reply: @escaping Reply) -> MultiServerWaitAction {
        dispatchPrecondition(condition: .onQueue(queue))
        if terminationStatus != nil { return .alreadyWaited }
        if remove {
            guard !removing else { return .alreadyRemoving }
            removing = true
            didTerminate()
            if !replies.isEmpty {
                deferredRemoval = reply
                return .joined
            }
        }
        replies.append(reply)
        return replies.count == 1 ? .send : .joined
    }

    /// If the job was still running, its queued removal now needs a new
    /// request. An exit or disconnect settles both sets of observers at once.
    @objc(finishWaitWithStatus:error:stillRunning:)
    func finishWait(status: NSNumber?, error: NSError?, stillRunning: Bool) -> Bool {
        dispatchPrecondition(condition: .onQueue(queue))
        if let status {
            exit.withLock { $0 = Exit(terminated: true, status: status.int32Value) }
        }
        let completed = replies
        let removal = deferredRemoval
        deferredRemoval = nil
        replies = []
        if stillRunning, let removal { replies = [removal] }
        for reply in completed { reply(status, error) }
        if !stillRunning { removal?(status, error) }
        return stillRunning && removal != nil
    }
}
